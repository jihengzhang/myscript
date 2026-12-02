#!/usr/bin/env bash
# Run on the Ubuntu Desktop where the USB Wi-Fi adapter already works.
if [ -z "${BASH_VERSION:-}" ] || shopt -oq posix; then
    printf 'ERROR: Bash is required. Run: bash wifi-driver-packages.sh -h\n' >&2
    return 2 2>/dev/null || exit 2
fi
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
    printf 'ERROR: do not source this script (with "." or "source"). Run: bash wifi-driver-packages.sh -h\n' >&2
    return 2
fi

set -euo pipefail
export LC_ALL=C

usage() {
    cat <<'EOF'
Usage: bash wifi-driver-packages.sh [options]
  --target-kernel VERSION   Server kernel (default: 5.15.0-119-generic)
  --target-arch ARCH        Server architecture (default: amd64)
  --target-release VERSION  Server Ubuntu VERSION_ID, e.g. 22.04
  --interface NAME         Inspect only this wireless interface
  -h, --help               Show this help

No arguments: show this help without inspecting the system.
Examples:
  bash wifi-driver-packages.sh -h
  bash wifi-driver-packages.sh --target-kernel 5.15.0-119-generic --target-arch amd64
  bash wifi-driver-packages.sh --interface wlan0 --target-release 22.04

Read-only: does not install, download, load modules, or change networking.
Run on the working Desktop, with the adapter plugged in.
Run with bash, NOT with "." / "source" or sh. No sudo is needed.
Without --target-release, download commands remain conditional suggestions.
EOF
}

if (($# == 0)); then
    usage
    exit 0
fi

target_kernel=5.15.0-119-generic
target_arch=amd64
target_release=
interface=
while (($#)); do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --target-kernel|--target-arch|--target-release|--interface)
            if (($# < 2)) || [[ -z "$2" || "$2" == -* ]]; then
                printf 'ERROR: %s requires a value.\n' "$1" >&2
                usage >&2
                exit 2
            fi
            case "$1" in
                --target-kernel) target_kernel=$2 ;;
                --target-arch) target_arch=$2 ;;
                --target-release) target_release=$2 ;;
                --interface) interface=$2 ;;
            esac
            shift 2 ;;
        *) printf 'ERROR: unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
done
if [[ ! "$target_kernel" =~ ^[[:alnum:]][[:alnum:].+_-]*$ ||
      ! "$target_arch" =~ ^[[:alnum:]][[:alnum:]-]*$ ||
      ( -n "$target_release" && ! "$target_release" =~ ^[0-9]+\.[0-9]+$ ) ||
      ( -n "$interface" && ! "$interface" =~ ^[[:alnum:]_.:-]+$ ) ]]; then
    printf 'ERROR: invalid kernel, architecture, release, or interface.\n' >&2
    usage >&2
    exit 2
fi

for cmd in uname dpkg-query dpkg readlink modinfo sort; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        printf 'ERROR: missing command: %s (modinfo is provided by kmod).\n' "$cmd" >&2
        exit 1
    fi
done
if [[ ! -r /etc/os-release ]]; then
    printf 'ERROR: /etc/os-release is unavailable; run on Ubuntu Desktop.\n' >&2
    exit 1
fi
. /etc/os-release
if [[ "${ID:-}" != ubuntu ]]; then
    printf 'ERROR: this script supports Ubuntu; detected %s.\n' "${ID:-unknown}" >&2
    exit 1
fi
source_arch=$(dpkg --print-architecture)
printf '=== Working Desktop ===\nOS: %s\nKernel: %s\nArchitecture: %s\n' \
    "${PRETTY_NAME:-unknown}" "$(uname -r)" "$source_arch"
printf '\n=== Target Server ===\nKernel: %s\nArchitecture: %s\nUbuntu release: %s\n' \
    "$target_kernel" "$target_arch" "${target_release:-NOT PROVIDED}"
if [[ -n "$target_release" && "$target_release" != "${VERSION_ID:-}" ]]; then
    printf 'WARNING: different Ubuntu releases; do not download from Desktop repositories.\n'
fi
if [[ "$source_arch" != "$target_arch" ]]; then
    printf 'WARNING: different architectures; do not copy Desktop binary modules.\n'
fi
if command -v lsusb >/dev/null 2>&1; then
    printf '\n=== USB IDs ===\n'
    lsusb
else
    printf '\nWARNING: lsusb unavailable (usbutils); USB IDs omitted.\n'
fi

declare -A packages=() seen=()
declare -a queue=()
incomplete=0
found=0
shopt -s nullglob
for net in /sys/class/net/*; do
    name=${net##*/}
    [[ -z "$interface" || "$interface" == "$name" ]] || continue
    [[ -d "$net/wireless" || -e "$net/phy80211" ]] || continue
    found=1
    printf '\n=== Wireless interface: %s ===\n' "$name"
    readlink -f "$net/device"
    if [[ -e "$net/device/modalias" ]]; then
        printf 'Device alias: %s\n' "$(< "$net/device/modalias")"
    fi
    if [[ ! -e "$net/device/driver/module" ]]; then
        printf 'WARNING: no loadable driver module found; inspect built-in/vendor driver manually.\n'
        incomplete=1
        continue
    fi
    module_path=$(readlink -f "$net/device/driver/module")
    printf 'Active driver: %s\n' "${module_path##*/}"
    queue+=("${module_path##*/}")
done
if ((found == 0)); then
    printf 'ERROR: no matching wireless interface. Plug in the working adapter; check ip -br link.\n' >&2
    exit 1
fi

for ((index=0; index<${#queue[@]}; index++)); do
    module=${queue[index]}
    [[ -z "${seen[$module]+yes}" ]] || continue
    seen[$module]=1
    printf '\n--- Module: %s ---\n' "$module"
    if ! file=$(modinfo -n "$module"); then
        printf 'WARNING: cannot inspect module %s; recommendations are incomplete.\n' "$module"
        incomplete=1
        continue
    fi
    printf 'Desktop module file: %s\n' "$file"
    if [[ "$file" != '(builtin)' ]]; then
        if owners=$(dpkg-query -S "$file" 2>/dev/null); then
            printf 'Desktop package ownership:\n%s\n' "$owners"
            while IFS= read -r owner_line; do
                owner=${owner_line%%: /*}
                owner=${owner%:"$source_arch"}
                case "$owner" in
                    linux-modules-extra-*) packages["linux-modules-extra-$target_kernel"]=1 ;;
                    linux-modules-*) packages["linux-modules-$target_kernel"]=1 ;;
                    linux-image-*)
                        printf 'WARNING: module belongs to an image package; target package layout must be checked.\n'
                        incomplete=1 ;;
                    *)
                        printf 'WARNING: nonstandard module package %s; verify target-compatible packaging manually.\n' "$owner"
                        incomplete=1 ;;
                esac
            done <<< "$owners"
        else
            printf 'WARNING: no dpkg owner for this module (often DKMS or a manual install).\n'
            incomplete=1
        fi
    fi
    if [[ "$file" == */updates/dkms/* ]]; then
        printf 'DKMS: obtain this driver source/package for the target; do not copy this .ko.\n'
        printf 'Target build prerequisites (not the driver itself): dkms build-essential linux-headers-%s\n' "$target_kernel"
        incomplete=1
    fi
    if ! firmware_list=$(modinfo -F firmware "$module"); then
        printf 'ERROR: cannot read firmware metadata for %s.\n' "$module" >&2
        exit 1
    fi
    while IFS= read -r firmware; do
        [[ -n "$firmware" ]] || continue
        printf 'Declared firmware (may include other chip variants): %s\n' "$firmware"
        packages[linux-firmware]=1
        matched=0
        # Firmware names can contain glob patterns and files can be compressed.
        for root in /lib/firmware /usr/lib/firmware; do
            while IFS= read -r firmware_file; do
                [[ -f "$firmware_file" ]] || continue
                matched=1
                printf '  Available file: %s\n' "$firmware_file"
                if firmware_owner=$(dpkg-query -S "$firmware_file" 2>/dev/null); then
                    printf '  Package owner: %s\n' "$firmware_owner"
                    if [[ "$firmware_owner" != linux-firmware:* ]]; then
                        printf '  WARNING: nonstandard firmware package; resolve it for the target release.\n'
                        incomplete=1
                    fi
                else
                    printf '  WARNING: unowned firmware; linux-firmware may not contain this vendor file.\n'
                    incomplete=1
                fi
            done < <(compgen -G "$root/$firmware"; compgen -G "$root/$firmware.xz"; compgen -G "$root/$firmware.zst")
            ((matched == 0)) || break
        done
        if ((matched == 0)); then
            printf '  NOTE: not found locally; may be unused by this chip. Check kernel logs if loading fails.\n'
        fi
    done <<< "$firmware_list"
    if ! dependencies=$(modinfo -F depends "$module"); then
        printf 'ERROR: cannot read dependencies for %s.\n' "$module" >&2
        exit 1
    fi
    IFS=',' read -r -a dependency_array <<< "$dependencies"
    for dependency in "${dependency_array[@]}"; do
        [[ -z "$dependency" ]] || queue+=("$dependency")
    done
done

printf '\n=== Installed DKMS status (may include unrelated drivers) ===\n'
if command -v dkms >/dev/null 2>&1; then
    dkms status
else
    printf 'dkms is not installed.\n'
fi
printf '\n=== Target package candidates inferred from Desktop ===\n'
if ((${#packages[@]})); then
    mapfile -t sorted_packages < <(printf '%s\n' "${!packages[@]}" | sort)
    printf '%s\n' "${sorted_packages[@]}"
    printf '\nRun the following ONLY on an online Ubuntu environment matching the SERVER release\n'
    printf 'and architecture, with repositories providing its kernel. These are suggestions, NOT executed:\n\n'
    printf 'apt-cache policy'
    printf ' %q' "${sorted_packages[@]}"
    printf '\napt download'
    for package in "${sorted_packages[@]}"; do
        printf ' %q' "$package:$target_arch"
    done
    printf '\n'
else
    printf 'No official package could be inferred. Resolve the vendor/DKMS driver first.\n'
    incomplete=1
fi
printf '\nIMPORTANT:\n'
printf -- '- This maps Desktop package ownership; it does NOT prove target-kernel chip support.\n'
printf -- '- Newer Desktop kernels may support chips that the target kernel does not.\n'
printf -- '- Missing apt candidates: check repositories or a supported newer target kernel; do not mix releases.\n'
printf -- '- apt download does NOT fetch dependencies. Prepare them for the target installed state.\n'
printf -- '- Vendor/DKMS drivers may need Secure Boot signing/enrollment.\n'
if [[ -z "$target_release" ]]; then
    printf -- '- Server Ubuntu release is unknown. On Server run: cat /etc/os-release\n'
fi
if ((incomplete)); then
    printf '\nRESULT: MANUAL REVIEW REQUIRED; package list is not a complete driver solution.\n'
    exit 3
fi
printf '\nRESULT: official package candidates identified; verify target availability and chip support.\n'
