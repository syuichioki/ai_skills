---
name: serena
description: Use the Serena MCP server for semantic code navigation, symbol references, and safe structural edits. Activate the current repository before symbol investigation.
---

# Serena operation guide

Use Serena when symbol definitions, references, or a safe structural operation are needed.

1. Read the Serena instructions and activate the current repository before a symbol query.
2. For PowerShell (`.ps1`, `.psm1`, `.psd1`), use Serena as the primary semantic tool. Do not wait for CodeGraph.
3. Use symbol overview, definition, and reference operations before structural changes.
4. Prefer the current source and compiler or test results if semantic indexes are stale.
5. Fall back to focused local navigation when Serena is unavailable or cannot index the language.

Do not use Serena for third-party documentation or large log processing.
