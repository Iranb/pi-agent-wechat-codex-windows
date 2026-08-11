#!/bin/bash

set -euo pipefail

LABEL="com.piagent.wechat"
KEYCHAIN_SERVICE="com.piagent.gateway"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd -P)"

INSTALL_ROOT="$HOME/Library/Application Support/PiAgent"
GATEWAY_BASE_URL="http://localhost:63345/v1"
DEFAULT_MODEL="gpt-5.6-luna"
HTTP_PROXY_URL="http://127.0.0.1:18082"
SOCKS_PROXY_URL="socks5://127.0.0.1:18080"

usage() {
  printf '%s\n' \
    "Usage: ./macos/bootstrap.sh [options]" \
    "" \
    "  --root PATH             Data root (default: ~/Library/Application Support/PiAgent)" \
    "  --gateway URL           OpenAI-compatible base URL" \
    "  --model ID              Required gateway model (default: gpt-5.6-luna)" \
    "  --http-proxy URL        HTTP/HTTPS proxy; pass an empty string to disable" \
    "  --socks-proxy URL       ALL_PROXY value; pass an empty string to disable" \
    "  -h, --help              Show this help"
}

while (($#)); do
  case "$1" in
    --root) INSTALL_ROOT="${2:?--root requires a path}"; shift 2 ;;
    --gateway) GATEWAY_BASE_URL="${2:?--gateway requires a URL}"; shift 2 ;;
    --model) DEFAULT_MODEL="${2:?--model requires an ID}"; shift 2 ;;
    --http-proxy) HTTP_PROXY_URL="${2-}"; shift 2 ;;
    --socks-proxy) SOCKS_PROXY_URL="${2-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  printf 'This installer must run on macOS.\n' >&2
  exit 1
fi
if [[ "$EUID" -eq 0 ]]; then
  printf 'Do not run this installer with sudo. It installs a per-user LaunchAgent and Keychain item.\n' >&2
  exit 1
fi

for command_name in node npm git security launchctl plutil; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    printf 'Missing required command: %s\n' "$command_name" >&2
    exit 1
  fi
done
if ! command -v codex >/dev/null 2>&1; then
  printf '%s\n' \
    'Codex CLI is not installed.' \
    'Install it using the official installer, sign in, and rerun this script:' \
    '  curl -fsSL https://chatgpt.com/codex/install.sh | sh' >&2
  exit 1
fi

NODE_BIN="$(command -v node)"
NPM_BIN="$(command -v npm)"
CODEX_BIN="$(command -v codex)"
NODE_VERSION="$($NODE_BIN -p 'process.versions.node')"
if ! "$NODE_BIN" -e 'const [a,b]=process.versions.node.split(".").map(Number); process.exit(a>22 || (a===22 && b>=19) ? 0 : 1)'; then
  printf 'Pi requires Node.js >= 22.19.0; found %s.\n' "$NODE_VERSION" >&2
  exit 1
fi

NPM_ROOT="$($NPM_BIN root -g)"
PI_CLI="$NPM_ROOT/@earendil-works/pi-coding-agent/dist/cli.js"
if [[ ! -f "$PI_CLI" ]]; then
  printf 'Installing Pi coding agent globally...\n'
  "$NPM_BIN" install -g '@earendil-works/pi-coding-agent'
fi

if ! "$CODEX_BIN" login status >/dev/null 2>&1; then
  printf '%s\n' 'Warning: Codex does not report an active login. Run `codex login` before testing Pi delegation.' >&2
fi
if [[ ! -f "$PI_CLI" ]]; then
  printf 'Pi CLI was not found after npm installation: %s\n' "$PI_CLI" >&2
  exit 1
fi

INSTALL_ROOT="$(mkdir -p "$INSTALL_ROOT" && cd -- "$INSTALL_ROOT" && pwd -P)"
AGENT_DIR="$INSTALL_ROOT/agent"
WORKSPACE="$INSTALL_ROOT/workspace"
LOGS_DIR="$INSTALL_ROOT/logs"
BIN_DIR="$INSTALL_ROOT/bin"
mkdir -p "$AGENT_DIR" "$WORKSPACE" "$LOGS_DIR" "$BIN_DIR" "$INSTALL_ROOT/config"
chmod 700 "$INSTALL_ROOT" "$AGENT_DIR" "$WORKSPACE" "$LOGS_DIR" "$BIN_DIR" "$INSTALL_ROOT/config"

cp -R "$REPO_ROOT/workspace/." "$WORKSPACE/"
cp "$SCRIPT_DIR/configure.mjs" "$SCRIPT_DIR/supervisor.mjs" "$SCRIPT_DIR/manage.sh" "$SCRIPT_DIR/set-gateway-token.sh" "$SCRIPT_DIR/uninstall.sh" "$BIN_DIR/"
chmod 700 "$BIN_DIR/configure.mjs" "$BIN_DIR/supervisor.mjs" "$BIN_DIR/manage.sh" "$BIN_DIR/set-gateway-token.sh" "$BIN_DIR/uninstall.sh"

export PI_CODING_AGENT_DIR="$AGENT_DIR"
printf 'Installing pi-wechat-assistant into the isolated Pi data directory...\n'
"$NODE_BIN" "$PI_CLI" install 'npm:pi-wechat-assistant'

CURRENT_USER="$(id -un)"
if [[ -n "${PI_GATEWAY_TOKEN:-}" ]]; then
  GATEWAY_TOKEN="$PI_GATEWAY_TOKEN"
elif /usr/bin/security find-generic-password -a "$CURRENT_USER" -s "$KEYCHAIN_SERVICE" -w >/dev/null 2>&1; then
  printf 'Reusing the existing Pi gateway token from macOS Keychain.\n'
  GATEWAY_TOKEN=""
else
  read -r -s -p 'Gateway token: ' GATEWAY_TOKEN
  printf '\n'
  if [[ -z "$GATEWAY_TOKEN" ]]; then
    printf 'Gateway token cannot be empty.\n' >&2
    exit 1
  fi
fi
if [[ -n "$GATEWAY_TOKEN" ]]; then
  /usr/bin/security add-generic-password -U -a "$CURRENT_USER" -s "$KEYCHAIN_SERVICE" -w "$GATEWAY_TOKEN" >/dev/null
  GATEWAY_TOKEN=""
  unset PI_GATEWAY_TOKEN
fi

export PI_AGENT_ROOT="$INSTALL_ROOT"
export PI_AGENT_USER="$CURRENT_USER"
export PI_AGENT_UID="$(id -u)"
export PI_AGENT_HOME="$HOME"
export PI_AGENT_WORKSPACE="$WORKSPACE"
export PI_AGENT_LOGS="$LOGS_DIR"
export PI_NODE_BIN="$NODE_BIN"
export PI_CLI
export PI_CODEX_BIN="$CODEX_BIN"
export PI_GATEWAY_BASE_URL="${GATEWAY_BASE_URL%/}"
export PI_DEFAULT_MODEL="$DEFAULT_MODEL"
export PI_HTTP_PROXY="$HTTP_PROXY_URL"
export PI_SOCKS_PROXY="$SOCKS_PROXY_URL"

"$NODE_BIN" "$BIN_DIR/configure.mjs"

PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
/usr/bin/plutil -lint "$PLIST"
/bin/launchctl bootout "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || true
/bin/launchctl bootstrap "gui/$(id -u)" "$PLIST"
/bin/launchctl kickstart -k "gui/$(id -u)/$LABEL"

printf '\nInstallation complete.\n'
printf 'Root: %s\n' "$INSTALL_ROOT"
printf 'Status: %s/manage.sh status\n' "$BIN_DIR"
printf 'Next: run %s/manage.sh console, then enter /wechat login, /wechat start, and /wechat autostart.\n' "$BIN_DIR"
