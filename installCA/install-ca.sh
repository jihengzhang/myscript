#!/usr/bin/env bash
set -euo pipefail

if [[ ${EUID} -eq 0 ]]; then
    echo "Run this script as the desktop user, not as root or with sudo." >&2
    exit 1
fi

for command in openssl certutil sudo update-ca-certificates; do
    if ! command -v "$command" >/dev/null 2>&1; then
        echo "Missing command: $command. Install the required SUSE packages first." >&2
        exit 1
    fi
done

tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

files=(
    GEEnterpriseRootCA21.cer GEExternalCA21.cer
    GEHCRootCA1.cer GEHCRootCA2.cer
    GEHCRootCA1.pem gehealthcarerootca1.pem gehealthcarerootca2.pem
)
declare -A seen
certs=()
fingerprints=()

for file in "${files[@]}"; do
    [[ -f "$file" ]] || continue
    if grep -q 'PRIVATE KEY-----' "$file"; then
        echo "Private key found in $file; refusing to import it." >&2
        exit 1
    fi
    count=$(grep -c -- '-----BEGIN CERTIFICATE-----' "$file" || true)
    if (( count > 1 )); then
        echo "$file contains multiple certificates; use one root certificate per file." >&2
        exit 1
    fi
    normalized="$tmp/cert.pem"
    if ! openssl x509 -in "$file" -out "$normalized" 2>/dev/null; then
        if ! openssl x509 -inform DER -in "$file" -out "$normalized" 2>/dev/null; then
            echo "Cannot read certificate: $file" >&2
            exit 1
        fi
    fi
    if ! openssl x509 -in "$normalized" -noout -text | grep -q 'CA:TRUE'; then
        echo "$file is not marked as a CA certificate." >&2
        exit 1
    fi
    if ! openssl verify -check_ss_sig -CAfile "$normalized" "$normalized" >/dev/null; then
        echo "$file is not a valid, self-signed root certificate." >&2
        exit 1
    fi
    fingerprint=$(openssl x509 -in "$normalized" -noout -fingerprint -sha256)
    fingerprint=${fingerprint#*=}
    fingerprint=${fingerprint//:/}
    if [[ -n ${seen[$fingerprint]+x} ]]; then
        echo "Duplicate: $file (same as ${seen[$fingerprint]})"
        continue
    fi
    seen[$fingerprint]=$file
    mv -- "$normalized" "$tmp/$fingerprint.pem"
    certs+=("$tmp/$fingerprint.pem")
    fingerprints+=("$fingerprint")
    echo
    echo "File: $file"
    openssl x509 -in "$tmp/$fingerprint.pem" -noout -subject -issuer -dates -fingerprint -sha256
done

if (( ${#certs[@]} == 0 )); then
    echo "No supported CA files found in the current directory." >&2
    exit 1
fi

if [[ -d "$HOME/.pki/nssdb" ]]; then
    nssdb="$HOME/.pki/nssdb"
elif [[ -d "$HOME/.local/share/pki/nssdb" ]]; then
    nssdb="$HOME/.local/share/pki/nssdb"
else
    echo "No Chromium NSS directory found. Start and exit Chrome first, then retry." >&2
    echo "Alternatively, create the NSS directory appropriate for your Chrome version." >&2
    exit 1
fi

echo
echo "System trust: /etc/pki/trust/anchors"
echo "Chromium NSS database: $nssdb"
echo "Trusting a root allows it to authenticate websites."
echo "Verify each SHA-256 fingerprint with your organization's IT team first."
read -r -p "Trust these ${#certs[@]} root certificate(s)? [y/N] " answer
if [[ "$answer" != y && "$answer" != Y ]]; then
    echo "Cancelled; no trust stores changed."
    exit 1
fi

if [[ ! -e "$nssdb/cert9.db" && ! -e "$nssdb/cert8.db" && ! -e "$nssdb/key4.db" && ! -e "$nssdb/key3.db" && ! -e "$nssdb/pkcs11.txt" ]]; then
    certutil -d "sql:$nssdb" -N --empty-password
fi
certutil -d "sql:$nssdb" -L > "$tmp/nss-list"

for i in "${!certs[@]}"; do
    existing_name=''
    existing_flags=''
    while IFS= read -r line; do
        if [[ $line =~ ^(.*[^[:space:]])[[:space:]]+([[:alpha:]]*,[[:alpha:]]*,[[:alpha:]]*)[[:space:]]*$ ]]; then
            name=${BASH_REMATCH[1]}
            flags=${BASH_REMATCH[2]}
            if ! certutil -d "sql:$nssdb" -L -n "$name" -a > "$tmp/existing.pem"; then
                echo "Cannot read NSS certificate: $name" >&2
                exit 1
            fi
            existing=$(openssl x509 -in "$tmp/existing.pem" -noout -fingerprint -sha256)
            existing=${existing#*=}
            existing=${existing//:/}
            if [[ "$existing" == "${fingerprints[$i]}" ]]; then
                existing_name=$name
                existing_flags=$flags
                break
            fi
        fi
    done < "$tmp/nss-list"
    if [[ -n "$existing_name" ]]; then
        ssl_flags=${existing_flags%%,*}
        if [[ "$ssl_flags" != *C* ]]; then
            certutil -d "sql:$nssdb" -M -n "$existing_name" -t "${ssl_flags}C,${existing_flags#*,}"
            echo "Enabled SSL CA trust for existing NSS certificate: $existing_name"
        else
            echo "Already trusted in NSS: $existing_name"
        fi
    else
        name="GE root ${fingerprints[$i]}"
        if certutil -d "sql:$nssdb" -L -n "$name" >/dev/null 2>&1; then
            echo "NSS nickname already exists for a different certificate: $name" >&2
            exit 1
        fi
        certutil -d "sql:$nssdb" -A -t "C,," -n "$name" -i "${certs[$i]}"
        echo "Imported into NSS: $name"
    fi
done

sudo -v
for i in "${!certs[@]}"; do
    sudo install -m 0644 -- "${certs[$i]}" "/etc/pki/trust/anchors/ge-root-${fingerprints[$i]}.pem"
done
sudo update-ca-certificates

echo
echo "Done. Completely exit and restart Chrome, then test your sites."
echo "NSS database: $nssdb"
