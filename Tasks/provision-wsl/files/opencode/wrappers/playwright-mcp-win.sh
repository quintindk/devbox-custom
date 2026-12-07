#!/usr/bin/env bash
# Runs @playwright/mcp on the WINDOWS side so it can see Windows Edge and the
# Playwright extension. Stdio is piped over WSL interop.
# NOTE: Chrome is not installed on this machine; the extension lives in the
# Edge Default profile, hence --browser msedge.
# Pin the MCP release: npm mirrors can expose an incorrect latest dist-tag.
set -euo pipefail

if (( $# )); then
  printf '%s\n' 'playwright-mcp-win.sh: extra arguments are not supported' >&2
  exit 2
fi

# Forward the token once, removing flags that could block or transform it.
IFS=: read -r -a entries <<< "${WSLENV:-}"
forwarded=()
for entry in "${entries[@]}"; do
  if [[ -n "$entry" && "${entry%%/*}" != PLAYWRIGHT_MCP_EXTENSION_TOKEN ]]; then
    forwarded+=("$entry")
  fi
done
forwarded+=(PLAYWRIGHT_MCP_EXTENSION_TOKEN)
WSLENV=$(IFS=:; printf '%s' "${forwarded[*]}")
export WSLENV

# cd to a Windows-native path: cmd.exe cannot use UNC (\\wsl.localhost\...) cwd.
c_drive=$(wslpath -u "C:\\")
cd "$c_drive"
windows_cmd="$c_drive/Windows/System32/cmd.exe"
# Change directory in Bash: WSL escapes quotes inside CMD command strings.
# Keep the profile probe away from the MCP client's stdin.
windows_home=$("$windows_cmd" /d /c 'echo %USERPROFILE%' </dev/null)
windows_home=${windows_home%$'\r'}
if [[ -z "$windows_home" || "$windows_home" == '%USERPROFILE%' ]]; then
  printf '%s\n' 'playwright-mcp-win.sh: could not resolve Windows user profile' >&2
  exit 1
fi
cd "$(wslpath -u "$windows_home")"
exec "$windows_cmd" /d /c \
  'npx -y @playwright/mcp@0.0.83 --extension --browser msedge'
