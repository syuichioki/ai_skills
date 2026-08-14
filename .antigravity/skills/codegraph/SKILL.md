---
name: codegraph
description: Use the CodeGraph MCP server for callers, callees, impact analysis, and repository structure when a CodeGraph index is available.
---

# CodeGraph operation guide

Use CodeGraph for repository-wide call paths, callers, callees, and impact analysis when the target project is indexed.

1. Check whether the target repository already has a `.codegraph` index.
2. Do not use CodeGraph for PowerShell (`.ps1`, `.psm1`, `.psd1`); it has no PowerShell language. Use Serena instead.
3. Query relevant symbols or files together for the needed call path.
4. After substantive edits, synchronize the existing index when the project workflow permits it.
5. Fall back to Serena or focused local search when no index is available; do not initialize one without user approval.
