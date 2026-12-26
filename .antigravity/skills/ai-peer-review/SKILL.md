---
name: ai-peer-review
description: On explicit /ai-peer-review invocation, request a code review of local Git changes from the configured external AI, fix verified findings, and re-review once if fixes were made.
---

Run only when the user explicitly invokes this skill or explicitly requests an external AI review. If this skill was discovered automatically during an ordinary edit or review request, stop without running the review tool.

Use the workflow in `$env:USERPROFILE/.codex/tools/ai-peer-review/workflow.md` with source `Antigravity` and skill directory `$env:USERPROFILE/.gemini/config/skills/ai-peer-review`.
