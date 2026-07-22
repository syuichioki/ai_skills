---
name: codegraph
description: Use CodeGraph MCP for callers/callees, impact analysis, and symbol exploration. Run codegraph init when .codegraph is missing; run codegraph sync after substantive edits. Prefer before broad multi-file greps.
---

# CodeGraph

Actively use CodeGraph for callers/callees, impact analysis, and symbol exploration via the local code graph. Prefer it before broad multi-file greps.

## Project lifecycle

1. If the repo has no `.codegraph` directory, run `codegraph init` before relying on CodeGraph tools.
2. After finishing substantive code work, run `codegraph sync` so the graph matches the latest edits.

## Use when

- Finding callers, callees, or impact of a change
- Exploring symbols via the local knowledge graph
- Preparing safe renames with relationship context

## Do not use when

- Init/sync fails (fall back to Serena or scoped local search)
- You only need third-party docs (Context7)
