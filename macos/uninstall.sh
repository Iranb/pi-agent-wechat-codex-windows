#!/bin/bash

set -euo pipefail

LABEL="com.piagent.wechat"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd -P)"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

/bin/launchctl bootout "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || true
rm -f -- "$PLIST"

printf 'LaunchAgent removed. Runtime data and credentials were preserved.\n'
printf 'Preserved data: %s\n' "$ROOT"
printf 'To remove the Keychain token manually: security delete-generic-password -a %q -s com.piagent.gateway\n' "$(id -un)"
