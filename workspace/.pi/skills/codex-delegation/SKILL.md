---
name: codex-delegation
description: Delegate coding analysis, review, and explicitly authorized implementation work to the local Codex CLI through the codex_delegate tool.
---

# Codex delegation

Use `codex_delegate` when the user asks Pi to let Codex inspect, review, plan, debug, or implement a coding task.

## Safety

- Default to `read-only` for analysis, planning, explanation, and review.
- Choose `workspace-write` only when the user explicitly asks Codex to change files.
- The delegated process is restricted to Pi's current working directory.
- Never ask Codex to expose authentication files, credentials, or unrelated user data.

## Handoff

Give Codex a self-contained task containing the objective, relevant constraints, and requested verification. After it returns, check the result before presenting it as complete.
