#!/usr/bin/env bash
# Root-level WSL bootstrap: creates default Linux user, validated passwordless sudoers drop-in, and /etc/wsl.conf.
# Invoked via `wsl.exe -d <distro> -u root --exec /bin/bash .../bootstrap-root.sh <username> <hostname>`.

set -Eeuo pipefail

if [[ $# -lt 2 ]]; then
  echo "Usage: $0 <username> <hostname>" >&2
  exit 2
fi

USERNAME="$1"
HOSTNAME_TARGET="$2"

if [[ ! "$USERNAME" =~ ^[a-z_][a-z0-9_-]*$ ]]; then
  echo "Invalid Linux username: $USERNAME" >&2
  exit 2
fi

if ! id -u "$USERNAME" >/dev/null 2>&1; then
  useradd --create-home --shell /bin/bash --user-group --groups adm,cdrom,sudo,dip,plugdev "$USERNAME"
  usermod -p '*' "$USERNAME"
fi

TMP_SUDO="$(mktemp)"
trap 'rm -f "$TMP_SUDO"' EXIT
printf '%s ALL=(ALL) NOPASSWD:ALL\n' "$USERNAME" > "$TMP_SUDO"
visudo -cf "$TMP_SUDO"
install -o root -g root -m 0440 "$TMP_SUDO" "/etc/sudoers.d/$USERNAME"

cat > /etc/wsl.conf <<EOF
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
