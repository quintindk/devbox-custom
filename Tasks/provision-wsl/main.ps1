<#
.SYNOPSIS
    Dev Box task: unattended WSL2 + Ubuntu provisioning orchestrator.
.DESCRIPTION
    Runs in user context (WSL distributions are per-user and cannot be registered under LocalSystem).
    Self-contained inside Tasks/provision-wsl/ so it works both as an attached Dev Center catalog task
    and when invoked directly from a local repository clone.
#>

[CmdletBinding()]
param(
    [string]$Distro = 'Ubuntu-26.04',
    [string]$InstanceName = '',
    [string]$Username = '',
    [string]$GitName = '',
    [string]$GitEmail = '',
    [string]$CertSourceDir = 'C:\ProgramData\DevBoxCustom\certs',
    [string]$ForceZshrc = 'false'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$TaskRoot = $PSScriptRoot
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function ConvertTo-Bool {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return $false }
    switch ($Value.Trim().ToLowerInvariant()) {
        'true'  { return $true }
        '1'     { return $true }
        'yes'   { return $true }
        'false' { return $false }
        '0'     { return $false }
        'no'    { return $false }
        default { throw "Invalid boolean value: '$Value'" }
    }
}

$DoForceZshrc = ConvertTo-Bool $ForceZshrc

function Write-Info    { param([string]$Message) Write-Host "[INFO] $Message" -ForegroundColor Cyan }
function Write-Ok      { param([string]$Message) Write-Host "[OK]   $Message" -ForegroundColor Green }
function Write-Warn    { param([string]$Message) Write-Host "[WARN] $Message" -ForegroundColor Yellow }
function Write-Section {
    param([string]$Message)
    Write-Host ''
    Write-Host '========================================' -ForegroundColor Cyan
    Write-Host $Message -ForegroundColor Cyan
    Write-Host '========================================' -ForegroundColor Cyan
}

function Assert-ExitCode {
    param([string]$StepName)
    if ($LASTEXITCODE -ne 0) {
        throw "$StepName failed with exit code $LASTEXITCODE"
    }
}

function Escape-BashSingleQuote {
    param([string]$Value)
    return ($Value -replace "'", "'\\''")
}

function Convert-ToWslPath {
    param([string]$WindowsPath)
    $full = [System.IO.Path]::GetFullPath($WindowsPath)
    $drive = $full.Substring(0, 1).ToLowerInvariant()
    $rest = $full.Substring(2).Replace('\', '/')
    return "/mnt/$drive$rest"
}

function Update-SessionPath {
    $machinePath = [System.Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [System.Environment]::GetEnvironmentVariable('Path', 'User')
    $extras = @(
        (Join-Path $env:SystemRoot 'System32'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'),
        (Join-Path $env:ProgramFiles 'Git\cmd')
    )
    $parts = @()
    foreach ($chunk in @($machinePath, $userPath) + $extras) {
        if (-not [string]::IsNullOrWhiteSpace($chunk)) {
            $parts += ($chunk -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        }
    }
    $env:Path = (($parts | Select-Object -Unique) -join ';')
}

function Get-InstalledWslDistros {
    $raw = & wsl.exe --list --quiet 2>$null
    if ($LASTEXITCODE -ne 0) {
        return @()
    }
    return @(
        $raw |
        ForEach-Object { ($_ -replace "`0", '').Trim() } |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    )
}

function Test-WslReady {
    if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
        throw 'wsl.exe not found on PATH. Ensure Microsoft.WSL is installed first.'
    }
    $statusOut = (& wsl.exe --status 2>&1 | Out-String) -replace "`0", ''
    if ($LASTEXITCODE -ne 0 -and $statusOut -match 'reboot|restart|0x80370102|VirtualMachinePlatform|optional component') {
        throw "WSL2 optional features require a Windows reboot before installing Linux distributions. Reboot this Dev Box and rerun Tasks\provision-wsl\main.ps1.`nDetails: $statusOut"
    }
}

function Export-FallbackPemCerts {
    param([string]$TargetDir)
    if (-not (Test-Path $TargetDir)) {
        New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
    }
    $certs = @()
    $certs += Get-ChildItem -Path 'Cert:\LocalMachine\Root' -ErrorAction SilentlyContinue
    $certs += Get-ChildItem -Path 'Cert:\LocalMachine\CA' -ErrorAction SilentlyContinue |
        Where-Object { $_.Subject -ne $_.Issuer }

    $seen = @{}
    $count = 0
    foreach ($cert in $certs) {
        if (-not $cert.Thumbprint -or $seen.ContainsKey($cert.Thumbprint)) { continue }
        $seen[$cert.Thumbprint] = $true
        $b64 = [System.Convert]::ToBase64String($cert.RawData, [System.Base64FormattingOptions]::InsertLineBreaks)
        $pem = "-----BEGIN CERTIFICATE-----`n$b64`n-----END CERTIFICATE-----`n"
        [System.IO.File]::WriteAllText((Join-Path $TargetDir "$($cert.Thumbprint).crt"), $pem, $Utf8NoBom)
        $count++
    }
    return $count
}

Update-SessionPath

if ([string]::IsNullOrWhiteSpace($InstanceName)) {
    $InstanceName = $Distro
}

if ([string]::IsNullOrWhiteSpace($Username)) {
    $clean = ($env:USERNAME.ToLowerInvariant() -replace '[^a-z0-9_-]', '')
    $clean = $clean -replace '^[^a-z_]+', ''
    if ([string]::IsNullOrWhiteSpace($clean)) { $clean = 'devuser' }
    $Username = $clean
}
if ($Username -notmatch '^[a-z_][a-z0-9_-]*$') {
    throw "Invalid Linux username '$Username'. Must match ^[a-z_][a-z0-9_-]*$"
}

if ([string]::IsNullOrWhiteSpace($GitName) -and (Get-Command git -ErrorAction SilentlyContinue)) {
    $GitName = (& git config --global user.name 2>$null | Select-Object -First 1)
}
if ([string]::IsNullOrWhiteSpace($GitEmail) -and (Get-Command git -ErrorAction SilentlyContinue)) {
    $GitEmail = (& git config --global user.email 2>$null | Select-Object -First 1)
}

$hostnameTarget = ($InstanceName.ToLowerInvariant() -replace '[^a-z0-9-]', '-') -replace '^-+|-+$', ''
if ([string]::IsNullOrWhiteSpace($hostnameTarget)) { $hostnameTarget = 'wsl-devbox' }

Write-Section 'WSL2 Unattended Setup'
Write-Info "Task root:     $TaskRoot"
Write-Info "Distro:        $Distro (instance: $InstanceName)"
Write-Info "Linux user:    $Username"
Write-Info "Windows user:  $env:USERNAME"
Write-Info "Hostname:      $hostnameTarget"

Test-WslReady

# 1. Seed ~/.wslconfig only if absent
$wslConfigDst = Join-Path $env:USERPROFILE '.wslconfig'
$wslConfigSrc = Join-Path $TaskRoot 'files\wslconfig'
if (-not (Test-Path $wslConfigDst) -and (Test-Path $wslConfigSrc)) {
    $wslCfgText = [System.IO.File]::ReadAllText($wslConfigSrc)
    [System.IO.File]::WriteAllText($wslConfigDst, $wslCfgText, $Utf8NoBom)
    Write-Ok "Created $wslConfigDst"
} elseif (Test-Path $wslConfigDst) {
    Write-Info "Existing $wslConfigDst preserved"
}

# 2. Ensure WSL2 default version and install distro unattended
& wsl.exe --set-default-version 2 2>$null | Out-Null

$installed = Get-InstalledWslDistros
if ($installed -contains $InstanceName) {
    Write-Ok "WSL instance '$InstanceName' is already installed"
} else {
    Write-Section "Installing $Distro ($InstanceName)"
    $installArgs = @('--install', $Distro, '--no-launch', '--web-download')
    if ($InstanceName -ne $Distro) {
        $installArgs += @('--name', $InstanceName)
    }
    & wsl.exe @installArgs
    Assert-ExitCode "wsl --install $Distro"
    Write-Ok "Installed $InstanceName"
}

# 3. Bootstrap Linux user, passwordless sudo and /etc/wsl.conf as root (no OOBE prompt)
Write-Section "Bootstrapping Default User '$Username'"
$escUser = Escape-BashSingleQuote $Username
$escHost = Escape-BashSingleQuote $hostnameTarget
$bootstrapCmd = @"
set -euo pipefail
if ! id -u '$escUser' >/dev/null 2>&1; then
  useradd --create-home --shell /bin/bash --user-group --groups adm,cdrom,sudo,dip,plugdev '$escUser'
  usermod -p '*' '$escUser'
fi
tmp_sudo=`$(mktemp)
printf '%s ALL=(ALL) NOPASSWD:ALL\n' '$escUser' > "`$tmp_sudo"
visudo -cf "`$tmp_sudo"
install -o root -g root -m 0440 "`$tmp_sudo" "/etc/sudoers.d/$escUser"
rm -f "`$tmp_sudo"
cat > /etc/wsl.conf <<'WSLCONF'
[boot]
systemd=true

[interop]
enabled=true
appendWindowsPath=false

[network]
hostname=$hostnameTarget

[user]
default=$Username
WSLCONF
"@
$bootstrapCmd = $bootstrapCmd -replace "`r`n", "`n"
& wsl.exe -d $InstanceName -u root -- bash -c $bootstrapCmd
Assert-ExitCode 'Bootstrap Linux user and wsl.conf'

& wsl.exe --manage $InstanceName --set-default-user $Username 2>$null | Out-Null
Write-Ok "Default user '$Username' configured"

# 4. Enable sparse VHD (best effort; requires shutdown)
Write-Section 'Configuring Sparse VHD'
& wsl.exe --shutdown 2>$null | Out-Null
Start-Sleep -Seconds 3
& wsl.exe --manage $InstanceName --set-sparse true --allow-unsafe 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) {
    & wsl.exe --manage $InstanceName --set-sparse true 2>$null | Out-Null
}
if ($LASTEXITCODE -eq 0) {
    Write-Ok "Sparse VHD enabled for $InstanceName"
} else {
    Write-Warn "Could not set sparse VHD on $InstanceName (continuing)"
}

# 5. Configure Git inside WSL with dynamic Windows Git Credential Manager path
Write-Section 'Configuring Git Inside WSL'
$gcmWin = Get-ChildItem -Path 'C:\Program Files\Git\*\bin\git-credential-manager.exe' -ErrorAction SilentlyContinue |
    Select-Object -First 1 -ExpandProperty FullName

$gitCmds = @('git config --global init.defaultBranch main')
if (-not [string]::IsNullOrWhiteSpace($GitName)) {
    $gitCmds += "git config --global user.name '$(Escape-BashSingleQuote $GitName)'"
} else {
    Write-Warn 'GitName not supplied and not found in Windows git config; skipping user.name'
}
if (-not [string]::IsNullOrWhiteSpace($GitEmail)) {
    $gitCmds += "git config --global user.email '$(Escape-BashSingleQuote $GitEmail)'"
} else {
    Write-Warn 'GitEmail not supplied and not found in Windows git config; skipping user.email'
}
if ($gcmWin) {
    $gcmWsl = (Convert-ToWslPath $gcmWin) -replace ' ', '\ '
    $gitCmds += "git config --global credential.helper '$(Escape-BashSingleQuote $gcmWsl)'"
    $gitCmds += 'git config --global credential.useHttpPath true'
} else {
    Write-Warn 'git-credential-manager.exe not found under C:\Program Files\Git; skipping credential.helper'
}

& wsl.exe -d $InstanceName -u $Username -- bash -c ($gitCmds -join ' && ')
Assert-ExitCode 'Configure Git inside WSL'
Write-Ok 'Git configured inside WSL'

# 6. Sync task scripts/ and files/ plus staged Windows CA certs into ~/devbox-custom
Write-Section 'Syncing Provisioning Payload into WSL'
$tempCertDir = $null
$effectiveCertDir = $CertSourceDir
if (-not (Test-Path $effectiveCertDir) -or (@(Get-ChildItem -Path $effectiveCertDir -Filter '*.crt' -ErrorAction SilentlyContinue).Count -eq 0)) {
    $tempCertDir = Join-Path $env:TEMP ('devbox-certs-' + [System.Guid]::NewGuid().ToString('N'))
    $exportedCount = Export-FallbackPemCerts -TargetDir $tempCertDir
    Write-Info "Exported $exportedCount Windows CA certificate(s) to temporary staging dir"
    $effectiveCertDir = $tempCertDir
}

$wslTaskPath = Escape-BashSingleQuote (Convert-ToWslPath $TaskRoot)
$wslCertPath = Escape-BashSingleQuote (Convert-ToWslPath $effectiveCertDir)

try {
    $syncCmd = @"
set -euo pipefail
rm -rf ~/devbox-custom
mkdir -p ~/devbox-custom/.certs
cp -r '$wslTaskPath/scripts' ~/devbox-custom/scripts
cp -r '$wslTaskPath/files' ~/devbox-custom/files
if [ -d '$wslCertPath' ]; then
  cp '$wslCertPath'/*.crt ~/devbox-custom/.certs/ 2>/dev/null || true
fi
find ~/devbox-custom -type f \( -name '*.sh' -o -name '*.py' -o -name '*.lua' -o -name '*.json' -o -name '*.yaml' -o -name '*.yml' -o -name '*.md' -o -name '*.txt' -o -name 'zshrc' -o -name 'cua-driver-mcp-proxy' \) -exec sed -i 's/\r$//' {} +
chmod +x ~/devbox-custom/scripts/*.sh ~/devbox-custom/files/opencode/install.py ~/devbox-custom/files/opencode/wrappers/*
"@
    $syncCmd = $syncCmd -replace "`r`n", "`n"
    & wsl.exe -d $InstanceName -u $Username -- bash -c $syncCmd
    Assert-ExitCode 'Sync files into WSL'
    Write-Ok 'Provisioning payload synced to ~/devbox-custom'
} finally {
    if ($tempCertDir -and (Test-Path $tempCertDir)) {
        Remove-Item -Path $tempCertDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 7. Run Phase 1 inside WSL
Write-Section 'Running WSL Phase 1 (Base Packages, Homebrew, Zsh)'
$escWinUser = Escape-BashSingleQuote $env:USERNAME
$forceArg = if ($DoForceZshrc) { '--force ' } else { '' }
& wsl.exe -d $InstanceName -u $Username -- bash -c "cd ~/devbox-custom && ./scripts/phase-1.sh ${forceArg}'$escUser' '$escHost' '$escWinUser'"
Assert-ExitCode 'WSL Phase 1 (phase-1.sh)'
Write-Ok 'WSL Phase 1 complete'

# 8. Restart WSL instance so systemd and /etc/wsl.conf take effect
Write-Section "Restarting '$InstanceName' to Apply Systemd and wsl.conf"
& wsl.exe --terminate $InstanceName
Assert-ExitCode "Terminate $InstanceName"
Start-Sleep -Seconds 2
Write-Ok "Restarted $InstanceName"

# 9. Run Phase 2 inside WSL
Write-Section 'Running WSL Phase 2 (Runtimes, Cloud CLIs, Rust, Neovim, OpenCode)'
& wsl.exe -d $InstanceName -u $Username -- bash -c "cd ~/devbox-custom && ./scripts/phase-2.sh '$escUser'"
Assert-ExitCode 'WSL Phase 2 (phase-2.sh)'
Write-Ok 'WSL Phase 2 complete'

# 10. Set default WSL distribution
& wsl.exe --set-default $InstanceName 2>$null | Out-Null
Write-Section 'WSL2 Setup Complete'
Write-Ok "$InstanceName is provisioned and set as the default WSL distribution"
