---
name: context-mode
description: Actively use Context Mode MCP (ctx_execute, ctx_batch_execute, ctx_search) for multi-file analysis and large outputs. Do not force it for small single-file reads.
---

# Context Mode operation guide

## Choose the execution surface

- Use `ctx_execute` when code should derive a compact answer from large or unpredictable command output.
- Use `ctx_batch_execute` for three or more related I/O-bound commands, with `concurrency` only when commands do not share mutable state.
- Use `ctx_execute_file` when a single large file must be analyzed without returning its full contents.
- Use `ctx_index` when durable, searchable context is needed from a file, directory, or document.
- Use `ctx_search` to retrieve relevant sections from indexed content; batch related queries in one call.
- Use `ctx_fetch_and_index` for multiple web documents that should be cached and searched later.

## Execution rules

- Print only the derived answer or compact evidence; keep raw large inputs inside the sandbox.
- Keep CPU-bound, stateful, build, test, lint, and port-binding commands at concurrency 1.
- Use direct shell commands for navigation, file mutation, and small predictable reads.
- Use `background: true` only for a process that must remain alive after the command timeout.
- Do not force Context Mode for a small single-file read or trivial search.

## Boundaries

- Use CodeGraph or Serena for repository symbols and relationships.
- Use Context7 for external library documentation.
