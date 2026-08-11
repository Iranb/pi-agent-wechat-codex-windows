# Security

This repository intentionally excludes gateway tokens, Codex authentication caches, WeChat sessions, logs, and Pi conversation history.

Do not commit files from a live installation's `data`, `logs`, or `service/codex-home` directories. If a credential is committed accidentally, revoke it before rewriting Git history.

The Codex delegation tool supports only `read-only` and `workspace-write`. The tray broker accepts requests only through an ACL-protected local named pipe and rejects working directories outside the configured Pi workspace.
