$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$requiredCertificates = @(
    @{ Name = 'GE Enterprise Root CA 2.1'; File = 'GEEnterpriseRootCA21.cer' }
    @{ Name = 'GE External Root CA 2.1'; File = 'GEExternalCA21.cer' }
    @{ Name = 'GE HealthCare Root CA 1'; File = 'GEHCRootCA1.cer' }
    @{ Name = 'GE HealthCare Root CA 2'; File = 'GEHCRootCA2.cer' }
)

if ((Get-Location).Provider.Name -ne 'FileSystem') {
    throw 'Change to a filesystem directory before running this script.'
}
$outputDirectory = (Get-Location).ProviderPath
$storePaths = @('Cert:\CurrentUser\Root', 'Cert:\LocalMachine\Root')
$certificates = @(foreach ($storePath in $storePaths) {
    Get-ChildItem -Path $storePath -ErrorAction Stop
})
$sha256 = [System.Security.Cryptography.SHA256]::Create()

try {
    $exports = @(
        foreach ($required in $requiredCertificates) {
            $matches = @($certificates | Where-Object {
                $_.GetNameInfo(
                    [System.Security.Cryptography.X509Certificates.X509NameType]::SimpleName,
                    $false
                ) -eq $required.Name
            })
            if ($matches.Count -eq 0) {
                throw "Certificate not found in either Windows Root store: $($required.Name). Contact your IT team."
            }

            $unique = @{}
            foreach ($cert in $matches) {
                $fingerprint = [BitConverter]::ToString($sha256.ComputeHash($cert.RawData)).Replace('-', '')
                $unique[$fingerprint] = $cert
            }
            if ($unique.Count -ne 1) {
                $fingerprints = ($unique.Keys | Sort-Object) -join ', '
                throw "Multiple different certificates named '$($required.Name)' found (SHA-256: $fingerprints). Ask IT which is correct."
            }

            $fingerprint = @($unique.Keys)[0]
            $cert = $unique[$fingerprint]
            $constraints = @($cert.Extensions | Where-Object {
                $_ -is [System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension] -and
                $_.CertificateAuthority
            })
            if ($cert.Subject -ne $cert.Issuer -or $constraints.Count -eq 0) {
                throw "Certificate is not a self-issued CA: $($required.Name). Ask IT to verify it."
            }

            $path = Join-Path $outputDirectory $required.File
            $exists = Test-Path -LiteralPath $path
            if ($exists) {
                if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
                    throw "Output path is not a file: $path"
                }
                $existingBytes = [System.IO.File]::ReadAllBytes($path)
                $existingHash = [BitConverter]::ToString($sha256.ComputeHash($existingBytes)).Replace('-', '')
                if ($existingHash -ne $fingerprint) {
                    $text = [System.Text.Encoding]::ASCII.GetString($existingBytes)
                    if ($text -match '(?s)^\s*-----BEGIN CERTIFICATE-----\s*([A-Za-z0-9+/=\s]+?)\s*-----END CERTIFICATE-----\s*$') {
                        $existingBytes = [Convert]::FromBase64String($Matches[1])
                        $existingHash = [BitConverter]::ToString($sha256.ComputeHash($existingBytes)).Replace('-', '')
                    }
                }
                if ($existingHash -ne $fingerprint) {
                    throw "Output file already exists with different contents: $path. Use an empty folder or verify it manually."
                }
            }

            [PSCustomObject]@{
                Name = $required.Name
                Path = $path
                Fingerprint = $fingerprint
                Certificate = $cert
                Exists = $exists
            }
        }
    )

    foreach ($item in $exports) {
        Write-Host "`n$($item.Name)"
        Write-Host "  SHA-256: $($item.Fingerprint)"
        Write-Host "  Expires: $($item.Certificate.NotAfter)"
        Write-Host "  Output:  $($item.Path)"
    }
    Write-Host "`nOnly public DER certificates will be exported. No private keys are exported."
    Write-Host 'Verify the SHA-256 fingerprints with your organization before trusting these certificates.'
    $answer = Read-Host 'Export these certificates? [y/N]'
    if ($answer -notin @('y', 'Y')) {
        Write-Host 'Cancelled; no files were written.'
        exit 1
    }

    foreach ($item in $exports) {
        if ($item.Exists) {
            Write-Host "Already present: $($item.Path)"
            continue
        }
        $bytes = $item.Certificate.Export(
            [System.Security.Cryptography.X509Certificates.X509ContentType]::Cert
        )
        $stream = [System.IO.File]::Open(
            $item.Path,
            [System.IO.FileMode]::CreateNew,
            [System.IO.FileAccess]::Write
        )
        try {
            $stream.Write($bytes, 0, $bytes.Length)
        }
        finally {
            $stream.Dispose()
        }
        Write-Host "Exported: $($item.Path)"
    }
    Write-Host "`nCopy these .cer files and install-ca.sh to the same folder in SUSE."
}
finally {
    $sha256.Dispose()
}
