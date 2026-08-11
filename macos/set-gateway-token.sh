#!/bin/bash

set -euo pipefail

KEYCHAIN_SERVICE="com.piagent.gateway"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd -P)"
CURRENT_USER="$(id -un)"

read -r -s -p 'New gateway token: ' TOKEN
printf '\n'
if [[ -z "$TOKEN" ]]; then
  printf 'Token cannot be empty.\n' >&2
  exit 1
fi
/usr/bin/security add-generic-password -U -a "$CURRENT_USER" -s "$KEYCHAIN_SERVICE" -w "$TOKEN" >/dev/null
TOKEN=""
node "$SCRIPT_DIR/configure.mjs" --root "$ROOT" --sync-only
"$SCRIPT_DIR/manage.sh" restart
printf 'Gateway token updated and LaunchAgent restarted.\n'
