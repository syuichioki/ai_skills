---
name: context7
description: Use Context7 MCP for up-to-date third-party library and framework docs. Requires CONTEXT7_API_KEY. Do not use for in-repo code exploration.
---

# Context7

## Use when

- Implementing or fixing code that depends on external library/framework APIs
- Version-specific documentation or examples are required

## Do not use when

- Exploring this repository's own symbols or call graph (CodeGraph/Serena)
- Processing large local logs or dumps (Context Mode)

## Setup note

Set `CONTEXT7_API_KEY` in the user environment before starting Codex/Cursor.
