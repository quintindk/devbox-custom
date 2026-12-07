#!/usr/bin/env bash
# Phase 1 WSL2 provisioning: certificates, wsl.conf, base packages, Homebrew, Zsh and prompt theme.
# Safe to run repeatedly; preserves existing ~/.zshrc unless --force is passed.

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

trap 'log_error "phase-1.sh failed at line $LINENO"' ERR

export DEBIAN_FRONTEND=noninteractive

FORCE_ZSHRC=0
POSITIONAL=()
for arg in "$@"; do
  case "$arg" in
    --force) FORCE_ZSHRC=1 ;;
    *) POSITIONAL+=("$arg") ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TASK_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
FILES_DIR="$TASK_ROOT/files"

USERNAME="${POSITIONAL[0]:-$USER}"
HOSTNAME_TARGET="${POSITIONAL[1]:-$(hostname)}"
WIN_USER="${POSITIONAL[2]:-$USERNAME}"
USER_HOME="$(getent passwd "$USERNAME" | cut -d: -f6 || true)"
USER_HOME="${USER_HOME:-/home/$USERNAME}"

log_section "WSL2 Phase 1: Base System, Homebrew and Zsh"
log_info "Linux user:   $USERNAME ($USER_HOME)"
log_info "Windows user: $WIN_USER"
log_info "Hostname:     $HOSTNAME_TARGET"
log_info "Task root:    $TASK_ROOT"

# 1. Passwordless sudo drop-in (idempotent and validated via visudo)
log_section "Configuring Passwordless Sudo"
SUDOERS_FILE="/etc/sudoers.d/$USERNAME"
if ! sudo test -f "$SUDOERS_FILE"; then
  TMP_SUDOERS="$(mktemp)"
  printf '%s ALL=(ALL) NOPASSWD:ALL\n' "$USERNAME" > "$TMP_SUDOERS"
  sudo visudo -cf "$TMP_SUDOERS"
  sudo install -o root -g root -m 0440 "$TMP_SUDOERS" "$SUDOERS_FILE"
  rm -f "$TMP_SUDOERS"
  log_success "Installed $SUDOERS_FILE"
else
  log_info "$SUDOERS_FILE already exists, skipping"
fi

# 2. Import exported Windows CA certificates (supports PEM .crt and DER/PEM .cer)
log_section "Importing Windows CA Certificates"
CERT_DIR="$TASK_ROOT/.certs"
if [[ -d "$CERT_DIR" ]] && compgen -G "$CERT_DIR/*" >/dev/null; then
  sudo mkdir -p /usr/local/share/ca-certificates/win
  imported=0
  for cert in "$CERT_DIR"/*.crt "$CERT_DIR"/*.cer; do
    [[ -f "$cert" ]] || continue
    base="$(basename "$cert")"
    stem="${base%.*}"
    dest="/usr/local/share/ca-certificates/win/${stem}.crt"
    if grep -q "BEGIN CERTIFICATE" "$cert" 2>/dev/null; then
      sudo install -m 0644 "$cert" "$dest"
      imported=$((imported + 1))
    elif command -v openssl >/dev/null 2>&1; then
      if openssl x509 -inform der -in "$cert" -outform pem 2>/dev/null | sudo tee "$dest" >/dev/null; then
        sudo chmod 0644 "$dest"
        imported=$((imported + 1))
      else
        log_warn "Skipping unreadable certificate: $base"
        sudo rm -f "$dest"
      fi
    fi
  done
  if (( imported > 0 )); then
    sudo update-ca-certificates
    log_success "Imported $imported Windows CA certificate(s)"
  else
    log_warn "No valid certificates found in $CERT_DIR"
  fi
  rm -rf "$CERT_DIR"
else
  log_info "No staged Windows CA certificates found, skipping"
fi

# 3. Configure /etc/wsl.conf cleanly
log_section "Configuring /etc/wsl.conf"
sudo tee /etc/wsl.conf >/dev/null <<EOF
[boot]
systemd=true

[interop]
enabled=true
appendWindowsPath=false

[network]
hostname=$HOSTNAME_TARGET

[user]
default=$USERNAME
EOF
log_success "/etc/wsl.conf written"

# 4. Prefer IPv4 over IPv6 in /etc/gai.conf
log_section "Configuring IPv4 Preference"
if [[ -f /etc/gai.conf ]]; then
  sudo sed -i 's/^#precedence ::ffff:0:0\/96  100/precedence ::ffff:0:0\/96  100/' /etc/gai.conf
  log_success "Configured /etc/gai.conf to prefer IPv4"
fi

# 5. Base system packages
log_section "Installing Base System Packages"
sudo apt-get -qq update
sudo apt-get -qq upgrade -y
sudo apt-get -qq install -y \
  ca-certificates \
  curl \
  apt-transport-https \
  lsb-release \
  gnupg \
  build-essential \
  software-properties-common \
  git \
  openssl \
  zsh \
  shellcheck \
  tree
log_success "Base system packages installed"

# 6. Homebrew for Linux (unattended)
log_section "Installing Homebrew and CLI Tools"
export NONINTERACTIVE=1
if [[ ! -x /home/linuxbrew/.linuxbrew/bin/brew ]]; then
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  log_success "Homebrew installed"
else
  log_info "Homebrew already installed"
fi
eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"

# Do NOT run 'brew tap jandedobbeleer/oh-my-posh' — the fully qualified formula
# below avoids auditing the tap's broken cask.
brew tap getagentseal/codeburn
# cloudflared is CLI-only here; do not register or start its service.
brew install \
  go \
  k9s \
  kind \
  go-task \
  yq \
  expat \
  jandedobbeleer/oh-my-posh/oh-my-posh \
  getagentseal/codeburn/codeburn \
  zlib \
  eza \
  bat \
  direnv \
  ripgrep \
  sops \
  age \
  azure-dev \
  cloudflared
log_success "Homebrew CLI tools installed"

# 7. Zsh plugins (no oh-my-zsh overhead)
log_section "Installing Zsh Plugins"
mkdir -p "$USER_HOME/.zsh/plugins" "$USER_HOME/.zsh/completions"
for plugin in zsh-completions zsh-autosuggestions zsh-syntax-highlighting; do
  target="$USER_HOME/.zsh/plugins/$plugin"
  if [[ -d "$target/.git" ]]; then
    git -C "$target" pull --ff-only --quiet || log_warn "Could not fast-forward $plugin; keeping existing checkout"
  else
    git clone --depth 1 "https://github.com/zsh-users/${plugin}.git" "$target"
  fi
done
log_success "Zsh plugins ready"

# 8. Oh My Posh theme
log_section "Configuring Oh My Posh Theme"
mkdir -p "$USER_HOME/.config/oh-my-posh"
install -m 0644 "$FILES_DIR/one-dark.omp.json" "$USER_HOME/.config/oh-my-posh/one-dark.omp.json"
log_success "Oh My Posh theme installed"

# 9. .zshrc (preserve existing customisations unless --force)
log_section "Configuring .zshrc"
ZSHRC_TARGET="$USER_HOME/.zshrc"
ESCAPED_WIN_USER="$(printf '%s' "$WIN_USER" | sed 's/[&|\\]/\\&/g')"
if [[ ! -f "$ZSHRC_TARGET" ]] || (( FORCE_ZSHRC )); then
  if [[ -f "$ZSHRC_TARGET" ]]; then
    cp "$ZSHRC_TARGET" "${ZSHRC_TARGET}.bak"
    log_info "Backed up existing .zshrc to ${ZSHRC_TARGET}.bak"
  fi
  sed "s|%WINUSER%|${ESCAPED_WIN_USER}|g" "$FILES_DIR/zshrc" > "$ZSHRC_TARGET"
  chmod 0644 "$ZSHRC_TARGET"
  log_success ".zshrc installed"
else
  log_info "Existing $ZSHRC_TARGET preserved (pass --force to replace)"
fi

# 10. Default shell -> zsh
log_section "Setting Default Shell to Zsh"
ZSH_BIN="$(command -v zsh)"
CURRENT_SHELL="$(getent passwd "$USERNAME" | cut -d: -f7 || true)"
if [[ "$CURRENT_SHELL" != "$ZSH_BIN" ]]; then
  sudo chsh -s "$ZSH_BIN" "$USERNAME"
  log_success "Default shell set to $ZSH_BIN"
else
  log_info "Default shell is already $ZSH_BIN"
fi

log_section "Phase 1 Complete"
log_success "Restart the WSL instance (wsl --terminate <distro>) before running phase-2.sh"
