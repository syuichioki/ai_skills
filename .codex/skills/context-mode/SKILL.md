---
name: context-mode
description: Actively use Context Mode MCP (ctx_execute, ctx_batch_execute, ctx_search) for multi-file analysis and large outputs. Do not force it for small single-file reads.
---

# Context Mode

Actively use Context Mode as the default path for multi-file analysis, log/dump inspection, and any tool output that would flood the context window. Prefer sandbox analysis (`ctx_execute`, `ctx_batch_execute`, `ctx_search`, `ctx_index`, `ctx_fetch_and_index`) and return a summary instead of bulk Read/Grep dumps.

## Use when

- Tool output, logs, or fetched content would flood the context window
- Batch analysis across many files should run in a sandbox
- Follow-up retrieval from indexed session data is needed (`ctx_search`)

## Do not use when

- A small single-file read or trivial one-shot grep is enough
- You need library documentation (Context7) or repository symbol graphs (CodeGraph/Serena) without large payloads
