---
name: context-mode
description: Use the Context Mode MCP server (ctx_execute, ctx_batch, ctx_index, ctx_search) for multi-file analysis, large logs, and large command output. Keep derived results compact.
---

# Context Mode operation guide

Use Context Mode v2 when a task needs analysis across many files or when command output would be too large to inspect directly.

- Use `ctx_execute` (with its `file` argument for a single large file) to derive concise answers rather than returning raw output.
- Use `ctx_batch` to run related commands and search their indexed output in one call.
- Use `ctx_index` and `ctx_search` when searchable context is needed across files, directories, text, or URLs.
- Use focused local reads for small predictable files.
- Use Serena or CodeGraph for code-symbol navigation, and Context7 for external library documentation.
- If the server is unavailable (or reports degraded mode because Node.js is older than 24.15.0), use a scoped local fallback and state the limitation.
