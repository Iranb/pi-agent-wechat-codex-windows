# Security

This repository intentionally excludes gateway tokens, Codex authentication caches, WeChat sessions, logs, and Pi conversation history.

Do not commit files from a live installation's `data`, `logs`, or `service/codex-home` directories. If a credential is committed accidentally, revoke it before rewriting Git history.

The Codex delegation tool supports only `read-only` and `workspace-write`.

On Windows, the tray broker accepts requests only through an ACL-protected local named pipe and rejects working directories outside the configured Pi workspace. Gateway credentials are protected with DPAPI and Windows ACLs.

On macOS, Pi and Codex run as the same logged-in user under a per-user LaunchAgent. The gateway token is stored in the login Keychain, and Codex uses the platform-native workspace sandbox. Do not install the macOS LaunchAgent with `sudo` or convert it to a root LaunchDaemon without adding a separate, authenticated user-session boundary.
