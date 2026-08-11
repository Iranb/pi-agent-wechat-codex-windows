#!/bin/bash

set -euo pipefail

LABEL="com.piagent.wechat"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd -P)"
CONFIG="$ROOT/config/config.json"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"

if [[ ! -f "$CONFIG" ]]; then
  printf 'PiAgent configuration not found: %s\n' "$CONFIG" >&2
  exit 1
fi

config_value() {
  node -e 'const c=require(process.argv[1]); const v=c[process.argv[2]]; if(v!==undefined) process.stdout.write(String(v));' "$CONFIG" "$1"
}

start_agent() {
  if /bin/launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
    /bin/launchctl kickstart -k "$DOMAIN/$LABEL"
  else
    /bin/launchctl bootstrap "$DOMAIN" "$PLIST"
  fi
}

stop_agent() {
  /bin/launchctl bootout "$DOMAIN/$LABEL" >/dev/null 2>&1 || true
}

action="${1:-status}"
case "$action" in
  status)
    /bin/launchctl print "$DOMAIN/$LABEL"
    ;;
  start)
    start_agent
    ;;
  stop)
    stop_agent
    ;;
  restart)
    stop_agent
    start_agent
    ;;
  logs)
    touch "$ROOT/logs/pi.stdout.log" "$ROOT/logs/pi.stderr.log" "$ROOT/logs/wechat-debug.log"
    tail -n 200 -f "$ROOT/logs/pi.stdout.log" "$ROOT/logs/pi.stderr.log" "$ROOT/logs/wechat-debug.log"
    ;;
  sync-models)
    node "$SCRIPT_DIR/configure.mjs" --root "$ROOT" --sync-only
    ;;
  console|wechat-login)
    stop_agent
    trap 'start_agent' EXIT INT TERM
    NODE_BIN="$(config_value nodeBin)"
    PI_CLI="$(config_value piCli)"
    WORKSPACE="$(config_value workspace)"
    AGENT_DIR="$(config_value agentDir)"
    CODEX_BIN="$(config_value codexBin)"
    MODEL="$(config_value defaultModel)"
    HTTP_PROXY_URL="$(config_value httpProxy)"
    SOCKS_PROXY_URL="$(config_value socksProxy)"
    export PI_AGENT_ROOT="$ROOT" PI_CODING_AGENT_DIR="$AGENT_DIR" PI_CODEX_BIN="$CODEX_BIN"
    export NO_PROXY="localhost,127.0.0.1,::1" no_proxy="localhost,127.0.0.1,::1"
    unset HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy
    if [[ -n "$HTTP_PROXY_URL" ]]; then export HTTP_PROXY="$HTTP_PROXY_URL" HTTPS_PROXY="$HTTP_PROXY_URL" http_proxy="$HTTP_PROXY_URL" https_proxy="$HTTP_PROXY_URL"; fi
    if [[ -n "$SOCKS_PROXY_URL" ]]; then export ALL_PROXY="$SOCKS_PROXY_URL" all_proxy="$SOCKS_PROXY_URL"; fi
    cd -- "$WORKSPACE"
    printf '%s\n' 'Pi background agent is temporarily stopped.' 'Run /wechat login, /wechat start, and /wechat autostart. Exit Pi when finished; LaunchAgent will restart automatically.'
    "$NODE_BIN" "$PI_CLI" --provider local-codex --model "$MODEL" --thinking max --tools read,grep,find,ls,codex_delegate
    ;;
  test-codex)
    CODEX_BIN="$(config_value codexBin)"
    WORKSPACE="$(config_value workspace)"
    HTTP_PROXY_URL="$(config_value httpProxy)"
    SOCKS_PROXY_URL="$(config_value socksProxy)"
    export NO_PROXY="localhost,127.0.0.1,::1" no_proxy="localhost,127.0.0.1,::1"
    unset HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy
    if [[ -n "$HTTP_PROXY_URL" ]]; then export HTTP_PROXY="$HTTP_PROXY_URL" HTTPS_PROXY="$HTTP_PROXY_URL" http_proxy="$HTTP_PROXY_URL" https_proxy="$HTTP_PROXY_URL"; fi
    if [[ -n "$SOCKS_PROXY_URL" ]]; then export ALL_PROXY="$SOCKS_PROXY_URL" all_proxy="$SOCKS_PROXY_URL"; fi
    TEST_FILE="$WORKSPACE/codex-macos-utf8-test.txt"
    rm -f -- "$TEST_FILE"
    printf '%s' '在当前工作区创建 codex-macos-utf8-test.txt，文件内容必须恰好为“中文编码正常”，验证文件内容，不要修改其他文件。' | \
      "$CODEX_BIN" --ask-for-approval never --sandbox workspace-write --cd "$WORKSPACE" exec --json --color never --ephemeral --ignore-user-config - \
      | tee "$ROOT/logs/codex-selftest.jsonl"
    if [[ ! -f "$TEST_FILE" ]] || [[ "$(cat "$TEST_FILE")" != "中文编码正常" ]]; then
      printf 'Codex UTF-8 self-test failed.\n' >&2
      exit 1
    fi
    printf 'Codex UTF-8 self-test passed: %s\n' "$TEST_FILE"
    ;;
  test-pi-codex)
    stop_agent
    trap 'start_agent' EXIT INT TERM
    NODE_BIN="$(config_value nodeBin)"
    PI_CLI="$(config_value piCli)"
    WORKSPACE="$(config_value workspace)"
    AGENT_DIR="$(config_value agentDir)"
    CODEX_BIN="$(config_value codexBin)"
    MODEL="$(config_value defaultModel)"
    HTTP_PROXY_URL="$(config_value httpProxy)"
    SOCKS_PROXY_URL="$(config_value socksProxy)"
    export PI_AGENT_ROOT="$ROOT" PI_CODING_AGENT_DIR="$AGENT_DIR" PI_CODEX_BIN="$CODEX_BIN"
    export NO_PROXY="localhost,127.0.0.1,::1" no_proxy="localhost,127.0.0.1,::1"
    unset HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy
    if [[ -n "$HTTP_PROXY_URL" ]]; then export HTTP_PROXY="$HTTP_PROXY_URL" HTTPS_PROXY="$HTTP_PROXY_URL" http_proxy="$HTTP_PROXY_URL" https_proxy="$HTTP_PROXY_URL"; fi
    if [[ -n "$SOCKS_PROXY_URL" ]]; then export ALL_PROXY="$SOCKS_PROXY_URL" all_proxy="$SOCKS_PROXY_URL"; fi
    TEST_FILE="$WORKSPACE/pi-codex-macos-utf8-test.txt"
    rm -f -- "$TEST_FILE"
    cd -- "$WORKSPACE"
    "$NODE_BIN" "$PI_CLI" --provider local-codex --model "$MODEL" --thinking max \
      --tools read,grep,find,ls,codex_delegate --approve --no-session --print \
      'You MUST call codex_delegate exactly once in workspace-write mode. Give Codex this Chinese task: 在当前工作区创建 pi-codex-macos-utf8-test.txt，文件内容必须恰好为“Pi到Codex中文正常”，验证内容，不要修改其他文件。 After the tool succeeds, reply with exactly PI_CODEX_MACOS_UTF8_OK.' \
      | tee "$ROOT/logs/pi-codex-selftest.log"
    if [[ ! -f "$TEST_FILE" ]] || [[ "$(cat "$TEST_FILE")" != "Pi到Codex中文正常" ]]; then
      printf 'Pi-to-Codex UTF-8 self-test failed. Review %s/logs/pi-codex-selftest.log.\n' "$ROOT" >&2
      exit 1
    fi
    printf 'Pi-to-Codex UTF-8 self-test passed: %s\n' "$TEST_FILE"
    ;;
  *)
    printf 'Usage: %s {status|start|stop|restart|logs|sync-models|console|wechat-login|test-codex|test-pi-codex}\n' "$0" >&2
    exit 2
    ;;
esac
