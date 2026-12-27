---
name: context7
description: Use the Context7 MCP server to retrieve current, version-specific third-party library and framework documentation.
---

# Context7 operation guide

Use Context7 via its Remote HTTP MCP endpoint (`https://mcp.context7.com/mcp`) for current documentation of external libraries, frameworks, SDKs, and APIs.

- Anonymous access works with default rate limits; set `CONTEXT7_API_KEY` only if higher rate limits are needed, and never store keys in the repository.
- Do not use it to explore the current repository's own source.
- Prefer the requested library version when available.
- If it is unavailable, use the vendor's official documentation and state any version uncertainty.
