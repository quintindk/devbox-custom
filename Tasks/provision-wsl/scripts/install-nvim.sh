#!/usr/bin/env bash
# Idempotent Neovim + tree-sitter CLI + lazy.nvim config installer (x86_64 and arm64).

set -Eeuo pipefail

FORCE_INIT=0
for arg in "$@"; do
  case "$arg" in
    --force) FORCE_INIT=1 ;;
    *) echo "Unknown argument: $arg" >&2; exit 2 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TASK_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
FILES_DIR="$TASK_ROOT/files"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

export DEBIAN_FRONTEND=noninteractive

case "$(uname -m)" in
  x86_64|amd64)
    NVIM_ARCH="x86_64"
    TS_ARCH="linux-x64"
    ;;
  aarch64|arm64)
    NVIM_ARCH="arm64"
    TS_ARCH="linux-arm64"
    ;;
  *)
    echo "Unsupported architecture: $(uname -m)" >&2
    exit 1
    ;;
esac

echo "[INFO] Ensuring Neovim build dependencies..."
sudo apt-get -qq update
sudo apt-get -qq install -y build-essential git curl unzip

NVIM_DIR="nvim-linux-${NVIM_ARCH}"
echo "[INFO] Installing latest Neovim (${NVIM_DIR})..."
curl -fsSL "https://github.com/neovim/neovim/releases/latest/download/${NVIM_DIR}.tar.gz" \
  -o "${TMP_DIR}/${NVIM_DIR}.tar.gz"
sudo rm -rf "/opt/${NVIM_DIR}"
sudo tar -C /opt -xzf "${TMP_DIR}/${NVIM_DIR}.tar.gz"
sudo ln -sf "/opt/${NVIM_DIR}/bin/nvim" /usr/local/bin/nvim

# Resolve latest tree-sitter tag via redirect URL (avoids unauthenticated GitHub API rate limits).
echo "[INFO] Installing tree-sitter CLI (${TS_ARCH})..."
TS_URL="$(curl -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/tree-sitter/tree-sitter/releases/latest)"
TS_VER="${TS_URL##*/}"
if [[ -z "$TS_VER" || "$TS_VER" == "latest" ]]; then
  echo "Failed to resolve tree-sitter release tag from $TS_URL" >&2
  exit 1
fi
mkdir -p "$HOME/.local/bin"
curl -fsSL "https://github.com/tree-sitter/tree-sitter/releases/download/${TS_VER}/tree-sitter-${TS_ARCH}.gz" \
  | gunzip > "${TMP_DIR}/tree-sitter"
install -m 0755 "${TMP_DIR}/tree-sitter" "$HOME/.local/bin/tree-sitter"

echo "[INFO] Installing Neovim configuration..."
mkdir -p "$HOME/.config/nvim"
INIT_DST="$HOME/.config/nvim/init.lua"
if [[ ! -f "$INIT_DST" ]] || (( FORCE_INIT )); then
  install -m 0644 "$FILES_DIR/nvim-init.lua" "$INIT_DST"
  echo "[OK] Installed $INIT_DST"
else
  echo "[INFO] Preserved existing $INIT_DST (pass --force to replace)"
fi

echo "[OK] Neovim $(nvim --version | head -n 1) ready"
