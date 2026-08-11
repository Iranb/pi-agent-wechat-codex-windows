# macOS deployment

The macOS deployment keeps Pi, the WeChat bridge, and Codex in the same logged-in user session. A per-user `launchd` LaunchAgent runs a small supervisor that keeps Pi's RPC stdin open and restarts it after failures. The `codex_delegate` extension starts the locally authenticated Codex CLI directly, so the Windows tray broker and named pipe are not used.

## Requirements

- macOS 13 or newer on Apple Silicon or Intel
- Node.js 22.19 or newer, npm, and Git
- Codex CLI installed and signed in as the current macOS user
- the OpenAI-compatible gateway reachable from the Mac
- a local proxy listening on the configured ports, if proxy values are enabled

Do not run the installer with `sudo`. Codex authentication, the login Keychain, and the WeChat session belong to the interactive user.

## Install

```bash
git clone --branch agent/add-pi-wechat-codex-windows-stack \
  https://github.com/Iranb/pi-agent-wechat-codex-windows.git
cd pi-agent-wechat-codex-windows
chmod +x macos/*.sh macos/configure.mjs
./macos/bootstrap.sh
```

The defaults match the Windows deployment:

```text
gateway:     http://localhost:63345/v1
model:       gpt-5.6-luna
HTTP proxy:  http://127.0.0.1:18082
SOCKS proxy: socks5://127.0.0.1:18080
data root:   ~/Library/Application Support/PiAgent
```

Override them when the gateway or proxy is not running on the Mac itself:

```bash
./macos/bootstrap.sh \
  --gateway 'http://192.168.1.10:63345/v1' \
  --model 'gpt-5.6-luna' \
  --http-proxy '' \
  --socks-proxy ''
```

The installer stores the gateway token in the login Keychain under service `com.piagent.gateway`. It writes only non-secret settings to `config/config.json`.

## Connect WeChat

The initial QR login needs an interactive terminal. Run:

```bash
"$HOME/Library/Application Support/PiAgent/bin/manage.sh" console
```

Then enter these commands in Pi:

```text
/wechat login
/wechat start
/wechat autostart
```

Exit Pi after setup. The script automatically starts the background LaunchAgent again.

## Operate and test

```bash
PI_BIN="$HOME/Library/Application Support/PiAgent/bin"

"$PI_BIN/manage.sh" status
"$PI_BIN/manage.sh" restart
"$PI_BIN/manage.sh" logs
"$PI_BIN/manage.sh" sync-models
"$PI_BIN/manage.sh" test-codex
"$PI_BIN/manage.sh" test-pi-codex
"$PI_BIN/set-gateway-token.sh"
```

`test-codex` passes a Chinese prompt directly to Codex through raw UTF-8 stdin. `test-pi-codex` additionally verifies the complete Pi → plugin → Codex path. Both verify the generated file. Codex runs with `workspace-write`; the macOS-native Codex sandbox enforces the workspace boundary.

## Notes

- A user LaunchAgent starts after login and continues while the Mac is locked, but stops when the user logs out.
- `launchd` does not load shell startup files. The generated plist therefore contains absolute Node, Pi, and Codex paths and an explicit `PATH`.
- On macOS 13 and newer, System Settings may show a background-item notification after installation.
- If the workspace is moved into Desktop, Documents, iCloud Drive, or an external volume, macOS may request Files and Folders permission. Keeping it under the default Application Support directory avoids most prompts.
- The installer supports both `/opt/homebrew` and `/usr/local` layouts because it records the actual binaries returned by the current shell.

## Uninstall

```bash
"$HOME/Library/Application Support/PiAgent/bin/uninstall.sh"
```

Uninstalling removes the LaunchAgent but preserves the workspace, WeChat session, logs, configuration, and Keychain token.
