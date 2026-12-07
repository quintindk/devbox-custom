# devbox-custom

Configuration-as-code customisation for a Microsoft Dev Box covering Windows and an unattended Ubuntu 26.04 WSL2 environment.

Structured around the Microsoft Dev Box configuration-as-code model:

- **WinGet Configuration DSC (`.config/*.dsc.yaml`)** for declarative Windows packages and Developer Mode
- **Dev Center Custom Task Catalog (`Tasks/<task>/task.yaml`)** matching `microsoft/devcenter-catalog/Tasks`
- **Root `workload.yaml`** using built-in `~/winget` and `~/powershell` primitives so it runs without Dev Center admin access
- **Companion `devbox-catalog.yaml`** invoking the `Tasks/` catalog directly with zero inline PowerShell once `/Tasks` is attached to a Dev Center

Every script and DSC unit is idempotent and safe to rerun.

## Layout

| Path | Role |
| --- | --- |
| `workload.yaml` | Default Dev Box user customisation (built-in `~/winget` DSC + `~/powershell`). Works for Dev Portal repo/upload and local `devbox customizations apply-tasks`. |
| `devbox-catalog.yaml` | Catalog-backed Dev Box customisation calling `devbox-custom/enable-wsl`, `devbox-custom/configure-windows` and `devbox-custom/provision-wsl`. |
| `.config/windows-system.dsc.yaml` | System-context WinGet DSC: OS assertion (`10.0.22000`), Developer Mode, and 14 machine-wide `WinGetPackage` resources. |
| `.config/windows-user.dsc.yaml` | User-context WinGet DSC: OS assertion and 9 MSIX, per-user and portable-shim `WinGetPackage` resources. |
| `Tasks/enable-wsl/` | Custom task (`task.yaml` + `main.ps1`, `rebootRequired: true`): enables WSL2 optional features and exports Windows Root/Intermediate CAs as PEM `.crt` files. |
| `Tasks/configure-windows/` | Self-contained custom task (`task.yaml` + `main.ps1` + `files/`): MesloLGM Nerd Font, Windows Terminal One Dark, Oh My Posh theme, PowerShell 5.1/7 profiles, global `@opencode/cli@2` + `@github/copilot`, curated VS Code extensions, Ubuntu Insights opt-out. |
| `Tasks/provision-wsl/` | Self-contained custom task (`task.yaml` + `main.ps1` + `scripts/` + `files/`): `.wslconfig`, unattended Ubuntu 26.04 install, Linux user + `/etc/sudoers.d/<user>` + `/etc/wsl.conf`, sparse VHD, Git + Windows GCM, PEM cert import, Phase 1 + restart + Phase 2 (Homebrew, Zsh, `.NET 10`, Python 3, Azure CLI, `cloudflared`, hardened post-quantum `sshd`, draw.io, `kubectl`/`helm`, `nvm` + Node LTS, Rust, `uv`, `spider-agent`, `graphifyy`, `herdr`, PowerShell 7, Neovim, OpenCode safe restore). |
| `tests/` | Offline validation suite for `workload.yaml`, `devbox-catalog.yaml`, `Tasks/*/task.yaml`, `.config/*.dsc.yaml`, PowerShell 5.1/7 AST, ShellCheck and OpenCode restore. |

## Usage

### 1. Apply on an existing Dev Box (built-in tasks — no Dev Center admin required)

Push this repository to GitHub (public, because it contains no secrets and `~/winget`'s `downloadUrl` fetches `.config/*.dsc.yaml` over raw HTTPS). Update the URLs in `workload.yaml` if hosted under a different org or branch.

From an **elevated** PowerShell terminal (or VS Code running as Administrator with the [Microsoft Dev Box extension](https://marketplace.visualstudio.com/items?itemName=DevCenter.ms-devbox)):

```powershell
git clone https://github.com/quintindk/devbox-custom.git C:\Workspaces\devbox-custom
cd C:\Workspaces\devbox-custom
devbox customizations list-tasks
devbox customizations apply-tasks --filePath .\workload.yaml
```

### 2. Apply when creating a new Dev Box (Developer Portal)

1. Open the [Microsoft Dev Box Developer Portal](https://devportal.microsoft.com/) and select **New** -> **New dev box** -> **Apply customizations**.
2. Choose **Choose a customization file from a repository** and paste this repository's clone URL (Dev Box reads root `workload.yaml`), or upload `workload.yaml` directly.
3. Click **Validate**, then **Create**.

### 3. Attach `Tasks/` as a Dev Center Catalog (optional)

If you have Dev Center admin access:

1. In Azure Portal -> your Dev Center -> **Environment configuration** -> **Catalogs** -> **Add**.
2. Name the catalog `devbox-custom`, point it at this repository, branch `main`, folder path `/Tasks`.
3. Upload or apply `devbox-catalog.yaml` (zero inline PowerShell, full parameter validation and `rebootRequired` metadata).

### 4. Run standalone without Dev Box Agent

```powershell
# Elevated PowerShell: WSL features, CA certs and machine-wide WinGet DSC
.\Tasks\enable-wsl\main.ps1
winget configure -f .\.config\windows-system.dsc.yaml --accept-configuration-agreements

# Normal user PowerShell: user WinGet DSC, Windows config and unattended WSL2
winget configure -f .\.config\windows-user.dsc.yaml --accept-configuration-agreements
.\Tasks\configure-windows\main.ps1
.\Tasks\provision-wsl\main.ps1 -Distro Ubuntu-26.04 -GitName "Quintin de Kok" -GitEmail "quintindekok@microsoft.com"
```

## WSL2 Reboot Caveat

If the Dev Box base image does not already have `Microsoft-Windows-Subsystem-Linux` and `VirtualMachinePlatform` enabled:

- With `devbox-catalog.yaml`, `enable-wsl` declares `rebootRequired: true`.
- With `workload.yaml`, `Tasks/provision-wsl/main.ps1` detects a pending reboot and exits cleanly with an actionable message. Reboot once and rerun `.\Tasks\provision-wsl\main.ps1 -GitName "Quintin de Kok" -GitEmail "quintindekok@microsoft.com"`.

## Post-Provisioning Manual Steps

Credentials and machine-local tokens are never stored in Git:

- Authenticate CLIs inside WSL: `az login`, `gh auth login`, `spider-agent login`
- Add your SSH public key(s) to `~/.ssh/authorized_keys` (`sshd` listens on `127.0.0.1:22` / `[::1]:22` with key-only auth and post-quantum hybrid KEX `mlkem768x25519-sha256` / `sntrup761x25519-sha512`; verify with `ssh -vv localhost` and check `kex: algorithm:`)
- Register your Cloudflare Tunnel if needed: `sudo cloudflared service install <token>`
- Authenticate GitHub Copilot in OpenCode on first launch
- Export `PLAYWRIGHT_MCP_EXTENSION_TOKEN` in `~/.env.local` if using Playwright MCP with Edge
- Install `cua-driver.exe` at `%LOCALAPPDATA%\Programs\Cua\cua-driver\bin\cua-driver.exe` (or set `CUA_PROXY_DRIVER`) if using `cua-driver`
- Copy `opencode/skills/drawio-diagram` from private `quintindk/settings` into `~/.config/opencode/skills/` if you need the 28 MB offline Microsoft SVG pack

## Troubleshooting

Dev Box customisation logs live at:

```text
C:\ProgramData\Microsoft\DevBoxAgent\Logs\customizations\<timestamp>\tasks\<task-name>\
```

Check `stderr.log` inside each task directory (empty means success).

## Local Checks

```bash
shellcheck Tasks/provision-wsl/scripts/*.sh Tasks/provision-wsl/files/opencode/wrappers/playwright-mcp-win.sh
python3 -m unittest discover -s tests -v
```
