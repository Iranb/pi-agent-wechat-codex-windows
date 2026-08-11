# Pi Agent + WeChat + Codex on Windows and macOS

A local deployment that runs Pi in the background, connects it to WeChat, and delegates coding work to the locally authenticated Codex CLI through a bounded plugin tool.

- Windows uses a LocalSystem service plus a hidden user-session Codex broker.
- macOS uses a per-user LaunchAgent and starts Codex directly in the same login session.

See [macos/README.md](macos/README.md) for the macOS installer and test instructions.

## Architecture

### Windows

```text
WeChat
  -> pi-wechat-assistant
  -> Pi RPC process (Windows service / LocalSystem)
  -> codex_delegate plugin
  -> ACL-protected local named pipe
  -> hidden tray broker (interactive Windows user)
  -> Codex CLI (read-only or workspace-write)
  -> F:\PiAgent\workspace
```

The tray broker exists because the Windows `unelevated` Codex sandbox requires an interactive logon token. A LocalSystem service does not have a logon SID. Keeping Pi in the service and Codex in the hidden user-session broker preserves automatic background startup without using `danger-full-access`.

The broker sends prompts and receives JSONL as raw UTF-8 bytes. This avoids Windows/.NET legacy code pages corrupting Chinese prompts.

### macOS

```text
WeChat
  -> pi-wechat-assistant
  -> Pi RPC process (per-user LaunchAgent)
  -> codex_delegate plugin
  -> Codex CLI (native macOS sandbox)
  -> ~/Library/Application Support/PiAgent/workspace
```

Pi and Codex run as the same logged-in macOS user, so macOS does not need the Windows named-pipe broker. Gateway credentials are read from the login Keychain.

## Included components

- Windows service host with restart recovery and JSON state files
- hidden notification-area tray application
- WeChat bridge package installation and background state patch
- `codex_delegate` Pi extension with `read-only` and `workspace-write` modes
- UTF-8 named-pipe broker restricted to the owner, Administrators, and LocalSystem
- OpenAI-compatible local gateway model discovery
- DPAPI-protected gateway token storage
- English and Chinese Pi-to-Codex self-tests
- proxy defaults for `127.0.0.1:18082` (HTTP) and `127.0.0.1:18080` (SOCKS)
- macOS LaunchAgent installer, Keychain integration, management commands, and UTF-8 Codex self-test

## Windows prerequisites

- Windows 11 recommended
- Administrator access
- Node.js, npm, and Git
- Codex CLI installed and signed in
- an OpenAI-compatible local gateway available at `http://localhost:63345/v1`
- a gateway token with access to `gpt-5.6-luna`
- an active interactive Windows login for the hidden Codex tray broker

No credential is stored in this repository.

## Windows install

Clone the repository, open an elevated Windows PowerShell window, then run:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\bootstrap.ps1
```

The installer defaults to `F:\PiAgent`, prompts for the gateway token as a secure string, installs `pi-wechat-assistant`, discovers models, compiles the service and tray application, and registers both for automatic startup.

Parameters are available for other gateway, model, proxy, and installation values:

```powershell
.\bootstrap.ps1 `
  -InstallRoot 'F:\PiAgent' `
  -GatewayBaseUrl 'http://localhost:63345/v1' `
  -DefaultModel 'gpt-5.6-luna' `
  -HttpProxy 'http://127.0.0.1:18082' `
  -SocksProxy 'socks5://127.0.0.1:18080'
```

After installation, open Pi and run:

```text
/wechat login
/wechat start
/wechat autostart
```

## Operate and test

```powershell
# Service and WeChat process status
F:\PiAgent\service\manage-pi-service.ps1 -Action status

# Recent logs
F:\PiAgent\service\manage-pi-service.ps1 -Action logs

# Full Pi -> Chinese prompt -> Codex -> UTF-8 file self-test
F:\PiAgent\service\manage-pi-service.ps1 -Action test-pi-codex
```

Example WeChat message:

```text
调用本地 Codex 创建 test-cn.txt，文件内容为“中文编码测试成功”，完成后读取文件并确认内容。
```

## Security model

- Analysis and review default to Codex `read-only`.
- File changes require an explicit Pi tool call using `workspace-write`.
- The plugin and broker do not expose `danger-full-access`.
- The broker rejects working directories outside the configured workspace.
- The named pipe ACL permits only the current user, Administrators, and LocalSystem.
- Gateway tokens are encrypted with Windows DPAPI and ACL-protected.
- On macOS, the gateway token is stored in the current user's login Keychain and Codex uses its normal per-user authentication state.
- Codex auth, Pi sessions, WeChat state, logs, and generated files are excluded by `.gitignore`.

Review [SECURITY.md](SECURITY.md) before adapting the deployment for multiple Windows users.

## Uninstall the service

```powershell
F:\PiAgent\service\uninstall-pi-service.ps1
```

This removes the Windows service but preserves configuration, credentials, sessions, workspace files, and logs.
