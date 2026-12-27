---
name: codegraph
description: Use CodeGraph MCP for callers/callees, impact analysis, and symbol exploration. Run codegraph init when .codegraph is missing; run codegraph sync after substantive edits. Prefer before broad multi-file greps.
---

# CodeGraph operation guide

## Initialize and synchronize

1. From the repository root, check for `.codegraph`.
2. If it is missing, run `codegraph init` before relying on the graph.
3. After substantive code edits, run `codegraph sync` (or `codegraph index` after upgrading CodeGraph to refresh newly supported properties and symbols).
4. If initialization or synchronization fails, use Serena or scoped local search.

## Explore

- Use `codegraph_explore` for callers, callees, impact analysis, symbol paths, and repository structure.
- Query the relevant symbols or files together when reconstructing a flow.
- Treat returned source as current unless the tool reports pending index synchronization.
- When files are pending synchronization, read those files directly before editing.
- Use compiler and test results as authoritative if they conflict with the graph.

## Boundaries

- Do not use CodeGraph for PowerShell (`.ps1`, `.psm1`, `.psd1`); it has no PowerShell language. Use Serena instead.
- Do not use CodeGraph for third-party library documentation; use Context7.
- Do not use it as a substitute for large-output processing; use Context Mode.
