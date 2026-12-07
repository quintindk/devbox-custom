#!/usr/bin/env bash
# Phase 2 WSL2 provisioning: runtimes, cloud CLIs, Kubernetes, Node, Rust, AI tools, PowerShell, Neovim, OpenCode.
# Designed for unattended, repeatable execution on x86_64 and arm64 Ubuntu (24.04 / 26.04+).

set -Eeuo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info()    { echo -e "${BLUE}[INFO]${NC} $*"; }
log_success() { echo -e "${GREEN}[OK]${NC} $*"; }
log_warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }
log_section() {
  echo ""
  echo -e "${BLUE}========================================${NC}"
  echo -e "${BLUE}$*${NC}"
  echo -e "${BLUE}========================================${NC}"
}

trap 'log_error "phase-2.sh failed at line $LINENO"' ERR

export DEBIAN_FRONTEND=noninteractive

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TASK_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
FILES_DIR="$TASK_ROOT/files"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

USERNAME="${1:-$USER}"
USER_HOME="$(getent passwd "$USERNAME" | cut -d: -f6 || true)"
USER_HOME="${USER_HOME:-/home/$USERNAME}"

export HOME="$USER_HOME"
export PATH="$USER_HOME/.local/bin:$USER_HOME/.cargo/bin:/home/linuxbrew/.linuxbrew/bin:$PATH"

resolve_github_latest_tag() {
  local repo="$1"
  local effective
  effective="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/${repo}/releases/latest")"
  local tag="${effective##*/}"
  if [[ -z "$tag" || "$tag" == "latest" ]]; then
    log_error "Failed to resolve latest release tag for $repo (got: $effective)"
    return 1
  fi
  printf '%s' "$tag"
}

DEB_ARCH="$(dpkg --print-architecture)"
case "$DEB_ARCH" in
  amd64) PWSH_ARCH="x64" ;;
  arm64) PWSH_ARCH="arm64" ;;
  *)
    log_error "Unsupported Debian architecture: $DEB_ARCH"
    exit 1
    ;;
esac

log_section "WSL2 Phase 2: Runtimes, CLIs and Developer Tooling"
log_info "User:         $USERNAME ($USER_HOME)"
log_info "Architecture: $DEB_ARCH"
log_info "Task root:    $TASK_ROOT"

# 1. Enable systemd linger (allows user services to stay up)
if command -v loginctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
  sudo loginctl enable-linger "$USERNAME" || log_warn "Could not enable linger for $USERNAME"
  log_success "Enabled linger for $USERNAME"
else
  log_warn "systemd not active yet; skipping loginctl enable-linger"
fi

# 2. Base utilities
log_section "Installing Base Utilities"
sudo apt-get -qq update
sudo apt-get -qq install -y \
  unzip \
  uidmap \
  jq \
  ffmpeg \
  traceroute \
  xclip \
  dnsutils \
  htop
log_success "Base utilities installed"

# 3. Third-party APT repositories (wslu + Microsoft)
log_section "Configuring Third-Party APT Repositories"
# shellcheck source=/dev/null
source /etc/os-release

if ! compgen -G "/etc/apt/sources.list.d/wslutilities-ubuntu-wslu-*" >/dev/null; then
  sudo add-apt-repository -y ppa:wslutilities/wslu
fi
# Pin wslu PPA to noble only when the current Ubuntu codename has no Release file yet.
if [[ -n "${VERSION_CODENAME:-}" ]]; then
  wslu_check_url="https://ppa.launchpadcontent.net/wslutilities/wslu/ubuntu/dists/${VERSION_CODENAME}/InRelease"
  if ! curl -fsSLI "$wslu_check_url" >/dev/null 2>&1; then
    log_info "wslu PPA has no ${VERSION_CODENAME} suite yet; pinning to noble"
    for src in /etc/apt/sources.list.d/wslutilities-ubuntu-wslu-*.sources; do
      [[ -f "$src" ]] && sudo sed -i 's/^Suites: .*/Suites: noble/' "$src"
    done
    for src in /etc/apt/sources.list.d/wslutilities-ubuntu-wslu-*.list; do
      [[ -f "$src" ]] && sudo sed -i "s/${VERSION_CODENAME}/noble/g" "$src"
    done
  fi
fi
log_success "wslu repository configured"

if [[ ! -f /etc/apt/sources.list.d/microsoft-prod.list && ! -f /etc/apt/sources.list.d/microsoft-prod.sources ]]; then
  MS_PROD_URL="https://packages.microsoft.com/config/${ID}/${VERSION_ID}/packages-microsoft-prod.deb"
  if curl -fsSLI "$MS_PROD_URL" >/dev/null 2>&1; then
    curl -fsSL "$MS_PROD_URL" -o "${TMP_DIR}/packages-microsoft-prod.deb"
    sudo dpkg -i "${TMP_DIR}/packages-microsoft-prod.deb"
    log_success "Microsoft APT repository added"
  else
    log_warn "No Microsoft APT package for ${ID} ${VERSION_ID}; relying on native distro packages"
  fi
else
  log_info "Microsoft APT repository already configured"
fi

# 4. Runtimes and document/media utilities
log_section "Installing Runtimes and Document Tools"
sudo apt-get -qq update
APT_PACKAGES=(
  dotnet-sdk-10.0
  python3
  python3-dev
  python3-venv
  python3-pip
  sqlite3
  libnotify4
  libnspr4
  libnss3
  libsecret-1-0
  libsecret-common
  xdg-utils
  wslu
  pandoc
  poppler-utils
  tesseract-ocr
  libreoffice-impress
  libreoffice-writer
  libheif-examples
)
if apt-cache show rust-coreutils >/dev/null 2>&1; then
  APT_PACKAGES+=(rust-coreutils)
fi
sudo apt-get -qq install -y "${APT_PACKAGES[@]}"
log_success "Runtimes and document tools installed"

# 5. Azure CLI and completion
log_section "Installing Azure CLI"
if ! command -v az >/dev/null 2>&1; then
  curl -fsSL https://aka.ms/InstallAzureCLIDeb | sudo bash
fi
az config set extension.use_dynamic_install=yes_without_prompt >/dev/null
sudo mkdir -p /etc/bash_completion.d
sudo curl -fsSL https://raw.githubusercontent.com/Azure/azure-cli/dev/az.completion \
  -o /etc/bash_completion.d/az.completion
log_success "Azure CLI ready"

# 6. draw.io Desktop (.deb via GitHub release redirect)
log_section "Installing draw.io Desktop"
DRAWIO_TAG="$(resolve_github_latest_tag jgraph/drawio-desktop)"
DRAWIO_VER="${DRAWIO_TAG#v}"
CURRENT_DRAWIO="$(dpkg-query -W -f='${Version}' drawio 2>/dev/null || true)"
if [[ "$CURRENT_DRAWIO" != "${DRAWIO_VER}"* ]]; then
  DRAWIO_DEB="${TMP_DIR}/drawio-${DEB_ARCH}-${DRAWIO_VER}.deb"
  log_info "Installing draw.io ${DRAWIO_VER} (${DEB_ARCH})..."
  curl -fsSL "https://github.com/jgraph/drawio-desktop/releases/download/v${DRAWIO_VER}/drawio-${DEB_ARCH}-${DRAWIO_VER}.deb" \
    -o "$DRAWIO_DEB"
  sudo dpkg -i "$DRAWIO_DEB" || sudo apt-get -qq install -f -y
  log_success "draw.io Desktop ${DRAWIO_VER} installed"
else
  log_info "draw.io Desktop ${CURRENT_DRAWIO} already current"
fi

# 7. Kubernetes tools (kubectl + helm)
log_section "Installing Kubernetes Tools"
KUBECTL_VER="$(curl -fsSL https://dl.k8s.io/release/stable.txt)"
curl -fsSL "https://dl.k8s.io/release/${KUBECTL_VER}/bin/linux/${DEB_ARCH}/kubectl" -o "${TMP_DIR}/kubectl"
sudo install -o root -g root -m 0755 "${TMP_DIR}/kubectl" /usr/local/bin/kubectl
mkdir -p "$USER_HOME/.zsh/completions"
kubectl completion zsh > "$USER_HOME/.zsh/completions/_kubectl"
log_success "kubectl ${KUBECTL_VER} installed"

if ! command -v helm >/dev/null 2>&1; then
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
  log_success "helm installed"
else
  log_info "helm already installed"
fi

# 8. NVM, Node.js LTS and npm CLIs
log_section "Installing NVM, Node.js LTS and npm CLIs"
export NVM_DIR="$USER_HOME/.nvm"
if [[ ! -s "$NVM_DIR/nvm.sh" ]]; then
  NVM_TAG="$(resolve_github_latest_tag nvm-sh/nvm)"
  log_info "Installing nvm ${NVM_TAG}..."
  PROFILE=/dev/null curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_TAG}/install.sh" | bash
fi

# nvm.sh is not nounset-safe; relax -u around nvm calls only.
set +u
# shellcheck source=/dev/null
source "$NVM_DIR/nvm.sh"
nvm install --lts
nvm alias default 'lts/*'
nvm use default
NODE_BIN_PATH="$(nvm which default)"
set -u

NODE_VERSION_ROOT="$(dirname "$(dirname "$NODE_BIN_PATH")")"
ln -sfn "$NODE_VERSION_ROOT" "$NVM_DIR/current"
export PATH="$NVM_DIR/current/bin:$PATH"
log_success "Node.js $(node --version) active (linked at $NVM_DIR/current)"

npm install -g yarn @microsoft/workiq
# Both packages own the opencode executable. Remove v1 before installing v2.
if npm list -g --depth=0 opencode-ai >/dev/null 2>&1; then
  npm uninstall -g opencode-ai
fi
npm install -g @opencode/cli@2
log_success "npm global CLIs installed"

# 9. GitHub CLI
log_section "Installing GitHub CLI"
if ! command -v gh >/dev/null 2>&1; then
  curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg -o "${TMP_DIR}/gh.gpg"
  sudo install -o root -g root -m 0644 "${TMP_DIR}/gh.gpg" /usr/share/keyrings/githubcli-archive-keyring.gpg
  echo "deb [arch=${DEB_ARCH} signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
    | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null
  sudo apt-get -qq update
  sudo apt-get -qq install -y gh
  log_success "GitHub CLI installed"
else
  log_info "GitHub CLI already installed"
fi

# 9b. cloudflared (official Cloudflare APT repository — installs to /usr/bin/cloudflared; no service started)
log_section "Installing cloudflared"
if command -v brew >/dev/null 2>&1 && brew list --formula cloudflared >/dev/null 2>&1; then
  brew uninstall cloudflared
fi
if ! dpkg -s cloudflared >/dev/null 2>&1; then
  sudo mkdir -p --mode=0755 /usr/share/keyrings
  curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg -o "${TMP_DIR}/cloudflare-main.gpg"
  sudo install -o root -g root -m 0644 "${TMP_DIR}/cloudflare-main.gpg" /usr/share/keyrings/cloudflare-main.gpg
  echo 'deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main' \
    | sudo tee /etc/apt/sources.list.d/cloudflared.list >/dev/null
  sudo apt-get -qq update
  sudo apt-get -qq install -y cloudflared
  log_success "cloudflared installed"
else
  log_info "cloudflared already installed"
fi

# 9c. OpenSSH Server hardened with post-quantum hybrid key exchange
log_section "Installing and Hardening OpenSSH Server (Post-Quantum)"
SSH_PORT="${SSH_PORT:-22}"
if [[ ! "$SSH_PORT" =~ ^[0-9]+$ ]] || (( SSH_PORT < 1 || SSH_PORT > 65535 )); then
  log_error "Invalid SSH_PORT: $SSH_PORT"
  exit 1
fi

if ! dpkg -s openssh-server >/dev/null 2>&1; then
  sudo apt-get -qq install -y openssh-server
fi

if ! sudo test -f /etc/ssh/ssh_host_ed25519_key; then
  sudo ssh-keygen -t ed25519 -N '' -f /etc/ssh/ssh_host_ed25519_key
fi

# Select only post-quantum hybrid KEX algorithms supported by the installed OpenSSH build
# (OpenSSH 10+ provides mlkem768x25519-sha256; OpenSSH 9.x provides sntrup761x25519-sha512).
SUPPORTED_KEX="$(ssh -Q kex)"
PQ_KEX_LIST=()
for alg in mlkem768x25519-sha256 sntrup761x25519-sha512 sntrup761x25519-sha512@openssh.com; do
  if printf '%s\n' "$SUPPORTED_KEX" | grep -qx "$alg"; then
    PQ_KEX_LIST+=("$alg")
  fi
done
if (( ${#PQ_KEX_LIST[@]} == 0 )); then
  log_error "Installed OpenSSH ($(ssh -V 2>&1)) does not support any post-quantum hybrid KEX algorithms"
  exit 1
fi
PQ_KEX="$(IFS=,; printf '%s' "${PQ_KEX_LIST[*]}")"

sudo mkdir -p /etc/ssh/sshd_config.d
sudo install -d -m 0755 /run/sshd
sudo tee /etc/ssh/sshd_config.d/10-pq-hardening.conf >/dev/null <<EOF
# Hardened post-quantum OpenSSH Server configuration (managed by devbox-custom).
Port ${SSH_PORT}
ListenAddress 127.0.0.1
ListenAddress ::1

HostKey /etc/ssh/ssh_host_ed25519_key

# Post-quantum hybrid key exchange only (no classical-only fallback)
KexAlgorithms ${PQ_KEX}

# 256-bit AEAD symmetric ciphers (128-bit post-quantum margin)
Ciphers chacha20-poly1305@openssh.com,aes256-gcm@openssh.com
MACs hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com

HostKeyAlgorithms ssh-ed25519
PubkeyAcceptedAlgorithms ssh-ed25519,sk-ssh-ed25519@openssh.com,rsa-sha2-512,rsa-sha2-256

PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitEmptyPasswords no
PubkeyAuthentication yes
AuthenticationMethods publickey
MaxAuthTries 3
LoginGraceTime 30
X11Forwarding no
AllowAgentForwarding no
AllowTcpForwarding yes
AllowUsers ${USERNAME}
EOF
sudo chmod 0644 /etc/ssh/sshd_config.d/10-pq-hardening.conf

# Validate sshd configuration before restarting the daemon.
sudo sshd -t

# Prepare ~/.ssh with strict permissions without pre-authorising any keys.
install -d -m 0700 "$USER_HOME/.ssh"
if [[ ! -f "$USER_HOME/.ssh/authorized_keys" ]]; then
  install -m 0600 /dev/null "$USER_HOME/.ssh/authorized_keys"
fi

if command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
  # Ubuntu 24.04+ ships ssh.socket by default, which overrides ListenAddress/Port in sshd_config.d.
  if systemctl list-unit-files ssh.socket >/dev/null 2>&1; then
    sudo systemctl disable --now ssh.socket >/dev/null 2>&1 || true
  fi
  sudo systemctl enable --now ssh.service
  sudo systemctl restart ssh.service
  log_success "OpenSSH Server active on 127.0.0.1:${SSH_PORT} with PQ KEX (${PQ_KEX})"
else
  log_warn "systemd not active; sshd configured and validated but not started"
fi

# 10. uv, Spider Agent and graphifyy
log_section "Installing uv, Spider Agent and graphifyy"
if ! command -v uv >/dev/null 2>&1; then
  curl -LsSf https://astral.sh/uv/install.sh | sh
  log_success "uv installed"
else
  log_info "uv already installed"
fi

if ! command -v spider-agent >/dev/null 2>&1; then
  curl -fsSL https://spider.cloud/install/spider-agent.sh -o "${TMP_DIR}/spider-agent.sh"
  SPIDER_AGENT_INSTALL_DIR="$USER_HOME/.local/bin" sh "${TMP_DIR}/spider-agent.sh"
  log_success "Spider Agent installed"
else
  log_info "Spider Agent already installed"
fi

uv tool install --upgrade graphifyy
log_success "graphifyy installed"

# 11. Rust toolchain
log_section "Installing Rust Toolchain"
export CARGO_HOME="${CARGO_HOME:-$USER_HOME/.cargo}"
export RUSTUP_HOME="${RUSTUP_HOME:-$USER_HOME/.rustup}"
export PATH="$CARGO_HOME/bin:$PATH"

if command -v rustup >/dev/null 2>&1; then
  rustup update stable
else
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
    | sh -s -- -y --no-modify-path --default-toolchain stable --profile default
fi
rustup default stable
rustup component add rustfmt clippy rust-analyzer
if ! command -v cargo-binstall >/dev/null 2>&1; then
  curl -L --proto '=https' --tlsv1.2 -sSf \
    https://raw.githubusercontent.com/cargo-bins/cargo-binstall/main/install-from-binstall-release.sh | bash
fi
cargo binstall --no-confirm cargo-edit cargo-watch cargo-nextest cargo-audit \
  || log_warn "One or more cargo helper tools failed to install"
rustup completions zsh > "$USER_HOME/.zsh/completions/_rustup"
rustup completions zsh cargo > "$USER_HOME/.zsh/completions/_cargo"
log_success "Rust $(rustc --version) ready"

# 12. OpenCode safe restore (non-destructive)
log_section "Restoring OpenCode Configuration"
python3 "$FILES_DIR/opencode/install.py" \
  --config-dir "$USER_HOME/.config/opencode" \
  --bin-dir "$USER_HOME/.local/bin"
log_success "OpenCode configuration restored"

# 13. herdr + OpenCode integration + One Dark theme
log_section "Installing herdr and Wiring Integrations"
if ! command -v herdr >/dev/null 2>&1; then
  curl -fsSL https://herdr.dev/install.sh | sh
fi
herdr integration install opencode

mkdir -p "$USER_HOME/.config/herdr"
HERDR_CONFIG="$USER_HOME/.config/herdr/config.toml"
if [[ ! -f "$HERDR_CONFIG" ]]; then
  cat > "$HERDR_CONFIG" <<'EOF'
# herdr configuration

[theme]
name = "one-dark"
EOF
elif ! grep -qE '^[[:space:]]*\[theme\][[:space:]]*$' "$HERDR_CONFIG"; then
  printf '\n[theme]\nname = "one-dark"\n' >> "$HERDR_CONFIG"
else
  awk -v val='name = "one-dark"' '
    /^[[:space:]]*\[/ {
      in_theme = ($0 ~ /^[[:space:]]*\[theme\][[:space:]]*$/)
      print
      if (in_theme && !done) { print val; done = 1 }
      next
    }
    in_theme && /^[[:space:]]*name[[:space:]]*=/ { next }
    { print }
  ' "$HERDR_CONFIG" > "${TMP_DIR}/herdr-config.toml"
  cat "${TMP_DIR}/herdr-config.toml" > "$HERDR_CONFIG"
fi
log_success "herdr installed and themed"

if command -v hermes >/dev/null 2>&1; then
  HERMES_ROOT="$USER_HOME/.hermes"
  mkdir -p "$HERMES_ROOT/skins"
  install -m 0644 "$FILES_DIR/themes/hermes-one-dark.yaml" "$HERMES_ROOT/skins/one-dark.yaml"
  HERMES_HOME="$HERMES_ROOT" hermes config set display.skin one-dark >/dev/null \
    || log_warn "Could not set Hermes display.skin"
fi

if command -v graphify >/dev/null 2>&1; then
  graphify install -d --platform opencode \
    || log_warn "'graphify install -d --platform opencode' failed; run manually after setup"
fi

# 14. PowerShell 7 on Linux (tar.gz works cleanly on both x64 and arm64)
log_section "Installing PowerShell 7 for Linux"
PWSH_TAG="$(resolve_github_latest_tag PowerShell/PowerShell)"
PWSH_VER="${PWSH_TAG#v}"
# shellcheck disable=SC2016 # $PSVersionTable must be evaluated by PowerShell, not bash.
CURRENT_PWSH="$(pwsh -NoProfile -Command '$PSVersionTable.PSVersion.ToString()' 2>/dev/null || true)"
if [[ "$CURRENT_PWSH" != "$PWSH_VER" ]]; then
  PWSH_TGZ="${TMP_DIR}/powershell-${PWSH_VER}-linux-${PWSH_ARCH}.tar.gz"
  log_info "Installing PowerShell ${PWSH_VER} (${PWSH_ARCH})..."
  curl -fsSL "https://github.com/PowerShell/PowerShell/releases/download/v${PWSH_VER}/powershell-${PWSH_VER}-linux-${PWSH_ARCH}.tar.gz" \
    -o "$PWSH_TGZ"
  sudo mkdir -p /opt/microsoft/powershell/7
  sudo tar -xzf "$PWSH_TGZ" -C /opt/microsoft/powershell/7
  sudo chmod +x /opt/microsoft/powershell/7/pwsh
  sudo ln -sf /opt/microsoft/powershell/7/pwsh /usr/local/bin/pwsh
  log_success "PowerShell ${PWSH_VER} installed"
else
  log_info "PowerShell ${CURRENT_PWSH} already current"
fi

mkdir -p "$USER_HOME/.config/powershell"
for profile_name in Microsoft.PowerShell_profile.ps1 Microsoft.VSCode_profile.ps1; do
  profile_path="$USER_HOME/.config/powershell/${profile_name}"
  if [[ ! -f "$profile_path" ]]; then
    cat > "$profile_path" <<'EOF'
if (Get-Command oh-my-posh -ErrorAction SilentlyContinue) {
  oh-my-posh init pwsh --config ~/.config/oh-my-posh/one-dark.omp.json | Invoke-Expression
}
EOF
  fi
done
log_success "Linux PowerShell profiles ready"

# 15. Neovim + tree-sitter + lazy.nvim config
log_section "Installing Neovim"
bash "$SCRIPT_DIR/install-nvim.sh"

log_section "Phase 2 Complete"
log_success "WSL2 development environment is ready"
