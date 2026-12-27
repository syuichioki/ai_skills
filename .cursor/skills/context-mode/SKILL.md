---
name: context-mode
description: Actively use Context Mode MCP (ctx_execute, ctx_batch, ctx_search) for multi-file analysis and large outputs. Do not force it for small single-file reads.
---

# Context Mode operation guide

## Choose the execution surface

- Use `ctx_execute` when code should derive a compact answer from large or unpredictable command output.
- Use `ctx_batch` to run related shell commands and search their indexed output in one call.
- Use `ctx_execute` with its `file` argument when a single large file must be analyzed without returning its full contents.
- Use `ctx_index` when searchable context is needed from a file, directory, text, or URL.
- Use `ctx_search` to retrieve relevant sections from indexed content; batch related queries in one call.

## Execution rules

- Print only the derived answer or compact evidence; keep raw large inputs inside the sandbox.
- Run dependent or stateful commands sequentially.
- Use direct shell commands for navigation, file mutation, and small predictable reads.
- Use `background: true` only for a process that must remain alive after the command timeout.
- Do not force Context Mode for a small single-file read or trivial search.

## Boundaries

- Use CodeGraph or Serena for repository symbols and relationships.
- Use Context7 for external library documentation.
