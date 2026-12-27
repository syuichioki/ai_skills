---
name: context7
description: Use Context7 MCP for up-to-date third-party library and framework docs. Do not use for in-repo code exploration.
---

# Context7 operation guide

## Setup

- This repository configures Context7 as a Remote HTTP MCP server (`https://mcp.context7.com/mcp`). It works anonymously with default rate limits.
- For higher rate limits with API key authentication, set `CONTEXT7_API_KEY` in the user environment and pass it via client configuration (for example, `bearer_token_env_var = "CONTEXT7_API_KEY"` in Codex or an `Authorization` / `CONTEXT7_API_KEY` header in HTTP MCP clients), then restart the client.
- For an existing Context7 OAuth integration, sign in through the client. This setup does not need an API key.
- Never place the key in the repository, AGENTS, Skill files, templates, logs, or test fixtures.

## Query external documentation

1. Resolve the external library or framework with `resolve-library-id`.
2. Query the selected library with the server's documentation tool (for example, `query-docs` or `get_library_docs`) using the exact API, version, or migration topic.
3. Prefer official primary documentation and preserve version uncertainty when the requested version is unavailable.
4. Use the returned documentation only for external APIs; verify repository behavior against current source and tests.

## Boundaries

- Do not use Context7 to explore this repository's own source; use CodeGraph or Serena.
- Do not use it for large local logs or dumps; use Context Mode.
- If Context7 is unavailable, use an authoritative official source only when required and cite the limitation.
