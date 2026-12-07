<#
.SYNOPSIS
    System-context Dev Box setup: enables WSL2 optional features and exports Windows CA certificates.
.DESCRIPTION
    Intended to run elevated (LocalSystem during Dev Box provisioning or an Administrator shell).
    Safe to run repeatedly.
#>

[CmdletBinding()]
param(
    [string]$CertExportDir = 'C:\ProgramData\DevBoxCustom\certs'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

function Write-Step {
    param([string]$Message)
    Write-Host "[INFO] $Message" -ForegroundColor Cyan
}

function Export-PemCertificate {
    param(
        [System.Security.Cryptography.X509Certificates.X509Certificate2]$Cert,
        [string]$DestinationPath
    )
    $base64 = [System.Convert]::ToBase64String(
        $Cert.RawData,
        [System.Base64FormattingOptions]::InsertLineBreaks
    )
    $pem = "-----BEGIN CERTIFICATE-----`n$base64`n-----END CERTIFICATE-----`n"
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($DestinationPath, $pem, $utf8NoBom)
}

Write-Step 'Checking Windows optional features for WSL2...'
$features = @('Microsoft-Windows-Subsystem-Linux', 'VirtualMachinePlatform')
$rebootNeeded = $false

foreach ($featureName in $features) {
    $feature = Get-WindowsOptionalFeature -Online -FeatureName $featureName
    if ($feature.State -eq 'Enabled') {
        Write-Host "[OK] Feature already enabled: $featureName" -ForegroundColor Green
        continue
    }
    if ($feature.State -eq 'EnablePending') {
        Write-Warning "Feature is pending reboot: $featureName"
        $rebootNeeded = $true
        continue
    }
    Write-Step "Enabling feature: $featureName"
    $result = Enable-WindowsOptionalFeature -Online -FeatureName $featureName -All -NoRestart
    if ($result.RestartNeeded) {
        $rebootNeeded = $true
    }
}

Write-Step "Exporting Windows Root and Intermediate CA certificates (PEM) to $CertExportDir..."
if (-not (Test-Path $CertExportDir)) {
    New-Item -ItemType Directory -Path $CertExportDir -Force | Out-Null
}
Get-ChildItem -Path $CertExportDir -Filter '*.crt' -ErrorAction SilentlyContinue | Remove-Item -Force

$certs = @()
$certs += Get-ChildItem -Path 'Cert:\LocalMachine\Root' -ErrorAction SilentlyContinue
$certs += Get-ChildItem -Path 'Cert:\LocalMachine\CA' -ErrorAction SilentlyContinue |
    Where-Object { $_.Subject -ne $_.Issuer }

$exported = 0
$seen = @{}
foreach ($cert in $certs) {
    if (-not $cert.Thumbprint -or $seen.ContainsKey($cert.Thumbprint)) {
        continue
    }
    $seen[$cert.Thumbprint] = $true
    $dest = Join-Path $CertExportDir ("$($cert.Thumbprint).crt")
    Export-PemCertificate -Cert $cert -DestinationPath $dest
    $exported++
}
Write-Host "[OK] Exported $exported CA certificate(s) to $CertExportDir" -ForegroundColor Green

if ($rebootNeeded) {
    Write-Warning 'WSL2 features require a Windows reboot before installing or starting a Linux distribution.'
}
