# devbox-custom

Configuration-as-code customisation for a Microsoft Dev Box covering Windows and an unattended Ubuntu 26.04 WSL2 environment.

Built for Microsoft Dev Box **user customisations** (`workload.yaml`) and local application via the Dev Box CLI or VS Code Dev Box extension on a Local Administrator Dev Box. Every script is idempotent and safe to rerun.

## Layout

| Path | Role |
| --- | --- |
| `workload.yaml` | Root Microsoft Dev Box user customisation manifest (`tasks` + `userTasks` using built-in `~/winget` and `~/powershell` primitives). |
| `scripts/windows/enable-wsl-features.ps1` | Standalone equivalent of the elevated WSL feature + PEM CA certificate export task. |
| `scripts/windows/configure-windows.ps1` | User-context Windows setup: MesloLGM Nerd Font, Windows Terminal One Dark, Oh My Posh theme, PowerShell 5.1/7 profiles, global npm CLIs, VS Code extensions, Ubuntu Insights opt-out. |
| `scripts/windows/setup-wsl.ps1` | User-context unattended WSL2 orchestrator: `.wslconfig`, Ubuntu 26.04 install, non-interactive Linux user + sudoers + `/etc/wsl.conf`, sparse VHD, Git + Windows GCM, PEM CA cert staging, Phase 1 + restart + Phase 2. |
| `scripts/wsl/phase-1.sh` | Linux Phase 1: passwordless sudo drop-in, Windows CA cert import (`.crt`/`.cer`), `/etc/wsl.conf`, IPv4 preference, base apt packages, Homebrew + core CLIs, Zsh plugins, Oh My Posh theme, `.zshrc`, default shell. |
| `scripts/wsl/phase-2.sh` | Linux Phase 2: `loginctl` linger, `wslu` + Microsoft apt repos, `.NET 10`, Python 3, document tooling, Azure CLI, draw.io Desktop, `kubectl` + `helm`, `nvm` + Node LTS (`~/.nvm/current`) + `yarn` + `@microsoft/workiq` + `@opencode/cli@2`, `gh`, `uv`, `spider-agent`, Rust toolchain + cargo helpers, `graphifyy`, OpenCode non-destructive restore, `herdr` + One Dark theme, PowerShell 7, Neovim. |
| `scripts/wsl/install-nvim.sh` | Standalone Neovim + `tree-sitter` CLI + `lazy.nvim` installer (`x86_64` and `arm64`). |
| `config/` | Shared prompt theme, PowerShell profile, `.wslconfig`, curated VS Code extensions, `.zshrc`, Neovim `init.lua`, Hermes skin, and lightweight OpenCode restore bundle. |
| `tests/` | Offline validation suite for `workload.yaml`, PowerShell AST, Bash syntax, and OpenCode restore behaviour. |

## What Gets Installed

### Windows (System Context — `tasks`)

- WSL2 Windows optional features (`Microsoft-Windows-Subsystem-Linux`, `VirtualMachinePlatform`) and PEM export of Windows Root + Intermediate CAs to `C:\ProgramData\DevBoxCustom\certs`
- WinGet (machine-wide): `Git.Git`, `GitHub.cli`, `Microsoft.AzureCLI`, `Microsoft.Azd`, `Microsoft.Azure.StorageExplorer`, `Docker.DockerDesktop`, `OpenJS.NodeJS.LTS`, `Microsoft.DotNet.SDK.10`, `Python.Launcher`, `7zip.7zip`, `JohnMacFarlane.Pandoc`, `GnuWin32.Grep`, `GnuWin32.Make`, `JGraph.Draw`

### Windows (User Context — `userTasks`)

- WinGet (MSIX / user-scoped / portable shims): `Microsoft.PowerShell`, `Microsoft.WindowsTerminal`, `Microsoft.WSL`, `JanDeDobbeleer.OhMyPosh`, `Microsoft.VisualStudioCode`, `Python.Python.3.12`, `Microsoft.PowerToys`, `GitHub.Copilot`, `Microsoft.Sysinternals.PsTools`
- MesloLGM Nerd Font (`MesloLGM Nerd Font`)
- Windows Terminal One Dark colour scheme (`#0A0A0A` background) and default font
- Oh My Posh theme at `%USERPROFILE%\.config\oh-my-posh\one-dark.omp.json` and PowerShell 5.1 / 7 profiles
- Global npm tools: `@opencode/cli@2`, `@github/copilot` (removes legacy `opencode-ai` if present)
- Curated VS Code extensions from `config/vscode-extensions.txt` (including `DevCenter.ms-devbox` and Remote WSL / Containers / SSH)

### WSL2 (`Ubuntu-26.04`)

- Unattended distro creation (`wsl --install Ubuntu-26.04 --no-launch --web-download`) with no OOBE username or Canonical telemetry prompts
- Windows CA certificates imported as PEM `.crt` into `/usr/local/share/ca-certificates/win/`
- Homebrew CLIs: `go`, `k9s`, `kind`, `go-task`, `yq`, `expat`, `oh-my-posh`, `codeburn`, `zlib`, `eza`, `bat`, `direnv`, `ripgrep`, `sops`, `age`, `azure-dev`, `cloudflared` (CLI only)
- Runtimes & tools: `.NET SDK 10.0`, Python 3 + `uv`, Node.js LTS via `nvm` (linked at `~/.nvm/current`), Rust (`rustup`, `rustfmt`, `clippy`, `rust-analyzer`, `cargo-binstall`, `cargo-edit`, `cargo-watch`, `cargo-nextest`, `cargo-audit`), PowerShell 7, Neovim + `tree-sitter`
- Cloud & K8s: Azure CLI, `gh`, `kubectl`, `helm`, `draw.io` Desktop, `pandoc`, `poppler-utils`, `tesseract-ocr`, LibreOffice Impress/Writer
- AI & agent stack: `@opencode/cli@2`, `@microsoft/workiq`, `spider-agent`, `graphifyy`, `herdr` (One Dark theme + OpenCode integration), plus non-destructive OpenCode config/agents/skills/wrappers restore

## Usage

### 1. Apply on an existing Dev Box (CLI or VS Code)

Clone this repo to `C:\Workspaces\devbox-custom` (or `%USERPROFILE%\devbox-custom`).

Check which tasks your Dev Center exposes:

```powershell
devbox customizations list-tasks
```

Run from an **elevated** terminal (or VS Code running as Administrator, required for system-context `tasks`):

```powershell
cd C:\Workspaces\devbox-custom
devbox customizations apply-tasks --filePath .\workload.yaml
```

Alternatively, open the folder in VS Code (as Administrator) with the [Microsoft Dev Box extension](https://marketplace.visualstudio.com/items?itemName=DevCenter.ms-devbox) installed and run **Dev Box: Apply Customizations Tasks** from the Command Palette.

### 2. Apply when creating a new Dev Box in the Developer Portal

1. Push this repository to GitHub (or Azure Repos). Update `$repoUrl` in `workload.yaml` if your remote URL differs from `https://github.com/quintindk/devbox-custom.git`.
2. In the [Microsoft Dev Box Developer Portal](https://devportal.microsoft.com/), select **New** -> **New dev box** -> **Apply customizations**.
3. Either:
   - Select **Choose a customization file from a repository** and paste this repository's clone URL (Dev Box reads root `workload.yaml`), or
   - Select **Add customizations from file** and upload `workload.yaml`.
4. Click **Validate**, then **Create**.

> **Note:** If you host this repo privately, Dev Box cannot clone it during `userTasks` without GitHub authentication. Make `devbox-custom` public (it contains no secrets), or switch the clone step to `~/gitclone` with an Azure Key Vault PAT reference (`{{KV_SECRET_URI}}`).

### 3. Run standalone scripts directly

If you only want to rerun one layer without the Dev Box agent:

```powershell
# Elevated PowerShell (optional features + CA cert export)
.\scripts\windows\enable-wsl-features.ps1

# Normal user PowerShell (Windows Terminal, font, profiles, npm CLIs, VS Code extensions)
.\scripts\windows\configure-windows.ps1

# Normal user PowerShell (WSL2 distro + Phase 1 + Phase 2)
.\scripts\windows\setup-wsl.ps1 -Distro Ubuntu-26.04 -GitName "Quintin de Kok" -GitEmail "quintindekok@microsoft.com"
```

## WSL2 Reboot Caveat

If the Dev Box base image does not already have `Microsoft-Windows-Subsystem-Linux` and `VirtualMachinePlatform` enabled, the first system task enables both with `-NoRestart`. `setup-wsl.ps1` detects a pending reboot and exits with an explicit message rather than leaving a broken install. Reboot the Dev Box once and rerun:

```powershell
.\scripts\windows\setup-wsl.ps1 -GitName "Quintin de Kok" -GitEmail "quintindekok@microsoft.com"
```

## Post-Provisioning Manual Steps

Credentials and machine-local tokens are never stored in Git:

- Authenticate CLIs in WSL: `az login`, `gh auth login`, `spider-agent login`
- Authenticate GitHub Copilot in OpenCode on first launch
- If using the Playwright MCP Edge extension, export `PLAYWRIGHT_MCP_EXTENSION_TOKEN` in `~/.env.local` (sourced automatically by `~/.zshrc`)
- If using the `cua-driver` MCP proxy, install `cua-driver.exe` at `%LOCALAPPDATA%\Programs\Cua\cua-driver\bin\cua-driver.exe` (or set `CUA_PROXY_DRIVER`)
- The 28 MB `drawio-diagram` icon bundle from private `quintindk/settings` is deliberately omitted to keep this repo lean; copy `opencode/skills/drawio-diagram` into `~/.config/opencode/skills/` after authenticating `gh` if you need offline Microsoft SVG packs

## Troubleshooting

Dev Box customisation logs live at:

```text
C:\ProgramData\Microsoft\DevBoxAgent\Logs\customizations\<timestamp>\tasks\<task-name>\
```

Check `stderr.log` in each task subfolder (empty means the task succeeded).

## Local Checks

```bash
shellcheck scripts/wsl/*.sh config/opencode/wrappers/playwright-mcp-win.sh
python3 -m unittest discover -s tests -v
```
