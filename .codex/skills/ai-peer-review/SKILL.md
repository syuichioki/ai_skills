---
name: ai-peer-review
description: Request a code review of local Git changes from the external AI selected during installation, fix verified findings, and re-review once if fixes were made.
---

Run only when the user explicitly invokes this skill or explicitly requests an external AI review. Ordinary requests to edit or review code do not authorize sending a diff to another service.

Use the workflow in `$env:USERPROFILE/.codex/tools/ai-peer-review/workflow.md` with source `Codex` and skill directory `$env:USERPROFILE/.codex/skills/ai-peer-review`.
