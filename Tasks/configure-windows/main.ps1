<#
.SYNOPSIS
    Dev Box task: configures Windows user environment (MesloLGM Nerd Font, Windows Terminal One Dark,
    Oh My Posh theme, PowerShell 5.1/7 profiles, global npm CLIs, VS Code extensions, Ubuntu opt-out).
.DESCRIPTION
    Self-contained inside Tasks/configure-windows/ so it works both when downloaded individually by
    Microsoft Dev Box from a custom catalog and when invoked directly from a local clone.
    Compatible with Windows PowerShell 5.1 and PowerShell 7+.
#>

[CmdletBinding()]
param(
    [string]$SkipExtensions = 'false',
    [string]$SkipNpmTools = 'false',
    [string]$SkipCuaDriver = 'false',
    [string]$Force = 'false'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$TaskFilesDir = Join-Path $PSScriptRoot 'files'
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

$DoSkipExtensions = ConvertTo-Bool $SkipExtensions
$DoSkipNpmTools   = ConvertTo-Bool $SkipNpmTools
$DoSkipCuaDriver  = ConvertTo-Bool $SkipCuaDriver
$DoForce          = ConvertTo-Bool $Force

function Write-Info { param([string]$Message) Write-Host "[INFO] $Message" -ForegroundColor Cyan }
function Write-Ok   { param([string]$Message) Write-Host "[OK]   $Message" -ForegroundColor Green }
function Write-Warn { param([string]$Message) Write-Host "[WARN] $Message" -ForegroundColor Yellow }

function Update-SessionPath {
    $machinePath = [System.Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [System.Environment]::GetEnvironmentVariable('Path', 'User')
    $extras = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\Microsoft VS Code\bin'),
        (Join-Path $env:ProgramFiles 'Microsoft VS Code\bin'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'),
        (Join-Path $env:APPDATA 'npm')
    )
    $parts = @()
    foreach ($chunk in @($machinePath, $userPath) + $extras) {
        if (-not [string]::IsNullOrWhiteSpace($chunk)) {
            $parts += ($chunk -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        }
    }
    $deduped = [System.Collections.Generic.List[string]]::new()
    $seen = @{}
    foreach ($p in $parts) {
        $key = $p.TrimEnd('\').ToLowerInvariant()
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            $deduped.Add($p)
        }
    }
    $env:Path = ($deduped -join ';')
}

function Install-MesloNerdFont {
    $fontFace = 'MesloLGM Nerd Font'
    $fontsDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
    $sentinel = Join-Path $fontsDir 'MesloLGMNerdFont-Regular.ttf'
    $regKey = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'

    if ((Test-Path $sentinel) -and (-not $DoForce)) {
        Write-Ok "$fontFace already installed"
        return $fontFace
    }

    Write-Info "Installing $fontFace..."
    if (-not (Test-Path $fontsDir)) {
        New-Item -ItemType Directory -Path $fontsDir -Force | Out-Null
    }
    if (-not (Test-Path $regKey)) {
        New-Item -Path $regKey -Force | Out-Null
    }

    $tempDir = Join-Path $env:TEMP ('meslo-font-' + [System.Guid]::NewGuid().ToString('N'))
    $zipPath = Join-Path $tempDir 'Meslo.zip'
    $extractDir = Join-Path $tempDir 'extract'
    New-Item -ItemType Directory -Path $extractDir -Force | Out-Null

    try {
        # Direct latest-release download avoids unauthenticated GitHub API rate limits.
        $url = 'https://github.com/ryanoasis/nerd-fonts/releases/latest/download/Meslo.zip'
        Invoke-WebRequest -Uri $url -OutFile $zipPath -UseBasicParsing
        Expand-Archive -Path $zipPath -DestinationPath $extractDir -Force

        $ttfFiles = Get-ChildItem -Path $extractDir -Filter '*.ttf' -Recurse
        $installed = 0
        foreach ($font in $ttfFiles) {
            $dest = Join-Path $fontsDir $font.Name
            try {
                Copy-Item -Path $font.FullName -Destination $dest -Force
                $regName = ($font.BaseName) + ' (TrueType)'
                Set-ItemProperty -Path $regKey -Name $regName -Value $dest
                $installed++
            } catch {
                Write-Warn "Skipped $($font.Name): $($_.Exception.Message)"
            }
        }
        Write-Ok "Installed $installed Meslo Nerd Font file(s)"
    } finally {
        Remove-Item -Path $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    return $fontFace
}

function Install-OhMyPoshTheme {
    $src = Join-Path $TaskFilesDir 'one-dark.omp.json'
    if (-not (Test-Path $src)) {
        Write-Warn "Oh My Posh theme not found at $src"
        return
    }
    $dstDir = Join-Path $env:USERPROFILE '.config\oh-my-posh'
    if (-not (Test-Path $dstDir)) {
        New-Item -ItemType Directory -Path $dstDir -Force | Out-Null
    }
    $dst = Join-Path $dstDir 'one-dark.omp.json'
    Copy-Item -Path $src -Destination $dst -Force
    Write-Ok "Oh My Posh theme copied to $dst"
}

function Set-WindowsTerminalConfig {
    param([string]$FontFace)

    $candidates = @(
        (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'),
        (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json')
    )

    $settingsPath = $null
    foreach ($candidate in $candidates) {
        if (Test-Path $candidate) {
            $settingsPath = $candidate
            break
        }
    }

    if (-not $settingsPath) {
        $settingsPath = $candidates[0]
        $parent = Split-Path -Parent $settingsPath
        if (-not (Test-Path $parent)) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
        $json = [PSCustomObject]@{
            '$schema' = 'https://aka.ms/terminal-profiles-schema'
            profiles  = [PSCustomObject]@{
                defaults = [PSCustomObject]@{}
                list     = @()
            }
            schemes   = @()
        }
        Write-Info "Creating initial Windows Terminal settings at $settingsPath"
    } else {
        Write-Info "Updating Windows Terminal settings at $settingsPath"
        $raw = Get-Content -Path $settingsPath -Raw
        if ([string]::IsNullOrWhiteSpace($raw)) {
            $json = [PSCustomObject]@{}
        } else {
            $json = $raw | ConvertFrom-Json
        }
    }

    if (-not ($json.PSObject.Properties.Name -contains 'profiles') -or $null -eq $json.profiles) {
        $json | Add-Member -MemberType NoteProperty -Name 'profiles' -Value ([PSCustomObject]@{ defaults = [PSCustomObject]@{} }) -Force
    }
    if (-not ($json.profiles.PSObject.Properties.Name -contains 'defaults') -or $null -eq $json.profiles.defaults) {
        $json.profiles | Add-Member -MemberType NoteProperty -Name 'defaults' -Value ([PSCustomObject]@{}) -Force
    }

    $defaults = $json.profiles.defaults
    if (-not ($defaults.PSObject.Properties.Name -contains 'font') -or $null -eq $defaults.font) {
        $defaults | Add-Member -MemberType NoteProperty -Name 'font' -Value ([PSCustomObject]@{ face = $FontFace }) -Force
    } else {
        $defaults.font | Add-Member -MemberType NoteProperty -Name 'face' -Value $FontFace -Force
    }

    $oneDark = [PSCustomObject]@{
        name                = 'One Dark'
        background          = '#0A0A0A'
        foreground          = '#ABB2BF'
        cursorColor         = '#528BFF'
        selectionBackground = '#3E4451'
        black               = '#282C34'
        red                 = '#E06C75'
        green               = '#98C379'
        yellow              = '#E5C07B'
        blue                = '#61AFEF'
        purple              = '#C678DD'
        cyan                = '#56B6C2'
        white               = '#ABB2BF'
        brightBlack         = '#5C6370'
        brightRed           = '#E06C75'
        brightGreen         = '#98C379'
        brightYellow        = '#E5C07B'
        brightBlue          = '#61AFEF'
        brightPurple        = '#C678DD'
        brightCyan          = '#56B6C2'
        brightWhite         = '#FFFFFF'
    }

    if (-not ($json.PSObject.Properties.Name -contains 'schemes') -or $null -eq $json.schemes) {
        $json | Add-Member -MemberType NoteProperty -Name 'schemes' -Value @() -Force
    }
    $existingSchemes = @($json.schemes | Where-Object { $_.name -ne 'One Dark' })
    $json.schemes = @($existingSchemes + $oneDark)
    $defaults | Add-Member -MemberType NoteProperty -Name 'colorScheme' -Value 'One Dark' -Force

    $rendered = ($json | ConvertTo-Json -Depth 12) + "`n"
    [System.IO.File]::WriteAllText($settingsPath, $rendered, $Utf8NoBom)
    Write-Ok 'Windows Terminal configured with MesloLGM Nerd Font and One Dark scheme'
}

function Set-PowerShellProfiles {
    $src = Join-Path $TaskFilesDir 'profile.ps1'
    if (-not (Test-Path $src)) {
        Write-Warn "Source profile not found at $src"
        return
    }
    $desired = [System.IO.File]::ReadAllText($src)
    $documents = [Environment]::GetFolderPath('MyDocuments')

    $targets = @(
        @{ Label = 'Windows PowerShell 5.1'; Path = (Join-Path $documents 'WindowsPowerShell\Microsoft.PowerShell_profile.ps1') },
        @{ Label = 'PowerShell 7+';          Path = (Join-Path $documents 'PowerShell\Microsoft.PowerShell_profile.ps1') }
    )

    foreach ($t in $targets) {
        $dir = Split-Path -Parent $t.Path
        if (-not (Test-Path $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }

        if (Test-Path $t.Path) {
            $current = [System.IO.File]::ReadAllText($t.Path)
            if ($current -eq $desired) {
                Write-Ok "$($t.Label) profile already up to date"
                continue
            }
            if (-not $DoForce) {
                Write-Warn "Existing $($t.Label) profile differs at $($t.Path); preserving (pass -Force true to replace)"
                continue
            }
            Copy-Item -Path $t.Path -Destination ($t.Path + '.bak') -Force
            Write-Info "Backed up existing $($t.Label) profile to $($t.Path).bak"
        }

        [System.IO.File]::WriteAllText($t.Path, $desired, $Utf8NoBom)
        Write-Ok "Installed $($t.Label) profile -> $($t.Path)"
    }
}

function Install-NpmCodingTools {
    if ($DoSkipNpmTools) {
        Write-Info 'Skipping npm coding tools (SkipNpmTools=true)'
        return
    }
    if (-not (Get-Command npm -ErrorAction SilentlyContinue)) {
        Write-Warn 'npm not found on PATH; skipping global npm CLI tools'
        return
    }

    Write-Info 'Installing global npm coding CLIs (@opencode/cli@2, @github/copilot)...'
    cmd.exe /c 'npm list -g --depth=0 opencode-ai >nul 2>&1'
    if ($LASTEXITCODE -eq 0) {
        cmd.exe /c 'npm uninstall -g opencode-ai'
        if ($LASTEXITCODE -ne 0) { throw 'Failed to uninstall legacy opencode-ai package.' }
    }

    foreach ($pkg in @('@opencode/cli@2', '@github/copilot')) {
        Write-Info "Installing $pkg..."
        cmd.exe /c "npm install -g $pkg"
        if ($LASTEXITCODE -ne 0) { throw "Failed to install npm package $pkg." }
    }
    Write-Ok 'Global npm CLIs installed'
}

function Install-VSCodeExtensions {
    if ($DoSkipExtensions) {
        Write-Info 'Skipping VS Code extensions (SkipExtensions=true)'
        return
    }
    if (-not (Get-Command code -ErrorAction SilentlyContinue)) {
        Write-Warn 'VS Code CLI (code) not found on PATH; skipping extensions'
        return
    }

    $extFile = Join-Path $TaskFilesDir 'vscode-extensions.txt'
    if (-not (Test-Path $extFile)) {
        Write-Warn "Extension list not found at $extFile"
        return
    }

    $desired = Get-Content -Path $extFile |
        ForEach-Object { $_.Trim() } |
        Where-Object { $_ -and (-not $_.StartsWith('#')) }

    $installedRaw = cmd.exe /c 'code --list-extensions' 2>$null
    $installedSet = @{}
    foreach ($line in $installedRaw) {
        if (-not [string]::IsNullOrWhiteSpace($line)) {
            $installedSet[$line.Trim().ToLowerInvariant()] = $true
        }
    }

    $missing = @($desired | Where-Object { -not $installedSet.ContainsKey($_.ToLowerInvariant()) })
    if ($missing.Count -eq 0) {
        Write-Ok "All $($desired.Count) VS Code extensions already installed"
        return
    }

    Write-Info "Installing $($missing.Count) missing VS Code extension(s)..."
    $idx = 0
    foreach ($ext in $missing) {
        $idx++
        Write-Info "[$idx/$($missing.Count)] $ext"
        cmd.exe /c "code --install-extension $ext"
        if ($LASTEXITCODE -ne 0) {
            Write-Warn "Extension install failed for $ext (continuing)"
        }
    }
    Write-Ok 'VS Code extension pass complete'
}

function Install-CuaDriver {
    if ($DoSkipCuaDriver) {
        Write-Info 'Skipping Cua Driver (SkipCuaDriver=true)'
        return
    }
    $driverExe = Join-Path $env:LOCALAPPDATA 'Programs\Cua\cua-driver\bin\cua-driver.exe'
    if ((Test-Path $driverExe) -and (-not $DoForce)) {
        Write-Ok "Cua Driver already installed at $driverExe"
        return
    }

    Write-Info 'Installing Cua Driver via official installer (https://cua.ai/driver/install.ps1)...'
    $tempScript = Join-Path $env:TEMP ('cua-driver-install-' + [System.Guid]::NewGuid().ToString('N') + '.ps1')
    try {
        Invoke-WebRequest -Uri 'https://cua.ai/driver/install.ps1' -OutFile $tempScript -UseBasicParsing
        & $tempScript -NoConnect -NoTest
        if (-not (Test-Path $driverExe)) {
            throw "Cua Driver installer finished but $driverExe was not found."
        }
        Write-Ok "Cua Driver installed at $driverExe"
    } finally {
        Remove-Item -Path $tempScript -Force -ErrorAction SilentlyContinue
    }
}

function Set-UbuntuInsightsOptOut {
    $regPath = 'HKCU:\Software\Canonical\Ubuntu'
    if (-not (Test-Path $regPath)) {
        New-Item -Path $regPath -Force | Out-Null
    }
    $existing = Get-ItemProperty -Path $regPath -Name 'UbuntuInsightsConsent' -ErrorAction SilentlyContinue
    if ($null -eq $existing) {
        New-ItemProperty -Path $regPath -Name 'UbuntuInsightsConsent' -Value 0 -PropertyType DWord -Force | Out-Null
        Write-Ok 'Set Ubuntu WSL telemetry consent default (opt-out) to keep OOBE unattended'
    }
}

Write-Info "Configuring Windows environment from $PSScriptRoot"
Update-SessionPath
$fontFace = Install-MesloNerdFont
Install-OhMyPoshTheme
Set-WindowsTerminalConfig -FontFace $fontFace
Set-PowerShellProfiles
Install-NpmCodingTools
Install-CuaDriver
Install-VSCodeExtensions
Set-UbuntuInsightsOptOut
Write-Ok 'Windows user configuration complete'
