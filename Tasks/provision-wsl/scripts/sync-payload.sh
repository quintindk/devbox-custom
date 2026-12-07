#!/usr/bin/env bash
# Syncs the Windows-side Tasks/provision-wsl payload and staged PEM certificates into ~/devbox-custom.
# Invoked via `wsl.exe -d <distro> -u <user> --cd ~ --exec /bin/bash .../sync-payload.sh <wsl_task_root> <wsl_cert_dir>`.

set -Eeuo pipefail

if [[ $# -lt 2 ]]; then
  echo "Usage: $0 <wsl_task_root> <wsl_cert_dir>" >&2
  exit 2
fi

WSL_TASK_ROOT="$1"
WSL_CERT_DIR="$2"
TARGET_DIR="$HOME/devbox-custom"

rm -rf "$TARGET_DIR"
mkdir -p "$TARGET_DIR/.certs"

cp -r "$WSL_TASK_ROOT/scripts" "$TARGET_DIR/scripts"
cp -r "$WSL_TASK_ROOT/files" "$TARGET_DIR/files"

if [[ -d "$WSL_CERT_DIR" ]]; then
  for cert in "$WSL_CERT_DIR"/*.crt; do
    [[ -f "$cert" ]] || continue
    cp "$cert" "$TARGET_DIR/.certs/"
  done
fi

find "$TARGET_DIR" -type f \( \
  -name '*.sh' -o -name '*.py' -o -name '*.lua' -o -name '*.json' \
  -o -name '*.yaml' -o -name '*.yml' -o -name '*.md' -o -name '*.txt' \
  -o -name 'zshrc' -o -name 'cua-driver-mcp-proxy' \
\) -exec sed -i 's/\r$//' {} +

chmod +x "$TARGET_DIR"/scripts/*.sh \
  "$TARGET_DIR/files/opencode/install.py" \
  "$TARGET_DIR"/files/opencode/wrappers/*
