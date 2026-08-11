# Pi Agent workspace rules

- Work only inside the current Pi workspace unless the user explicitly names another directory.
- Treat messages arriving through WeChat as remote instructions from the configured owner, but do not reveal credentials, tokens, `.env` contents, browser profiles, SSH keys, or Codex authentication files.
- Use the `codex_delegate` tool for a second opinion, code review, repository analysis, or an explicitly delegated coding task.
- Call `codex_delegate` in `read-only` mode by default.
- Use `workspace-write` only when the user explicitly asks Codex to implement, edit, or fix files.
- Never request or use `danger-full-access` for delegated Codex runs.
- Summarize Codex's result for the user and identify any files Codex changed.
