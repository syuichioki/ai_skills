<!-- AI_SKILLS_MCP_SERENA_START -->
## MCP: Serena

Use Serena for semantic code navigation, symbol definitions or references, safe renames, and bounded structural edits.

- Activate the current repository before symbol investigation.
- For PowerShell (`.ps1`, `.psm1`, `.psd1`), use Serena as the primary semantic tool. Do not wait for CodeGraph.
- Prefer Serena for symbol-level context; use CodeGraph for repository-wide call paths and impact analysis when an index is available.
- Prefer the current source and compiler or test results if semantic indexes are stale.
- Fall back to focused local navigation when Serena is unavailable or cannot index the language.
<!-- AI_SKILLS_MCP_SERENA_END -->

<!-- AI_SKILLS_MCP_CONTEXT_MODE_START -->
## MCP: Context Mode

Use Context Mode for multi-file analysis, large logs or dumps, fetched content, and command output that would otherwise flood the context window.

- Prefer bounded batch analysis and concise derived results over raw output.
- Use focused local reads for small predictable inputs.
- Do not use it as a substitute for Serena, CodeGraph, or Context7 when those tools are the better match.
- If it is unavailable, use a scoped local fallback and state the limitation.
<!-- AI_SKILLS_MCP_CONTEXT_MODE_END -->

<!-- AI_SKILLS_MCP_CONTEXT7_START -->
## MCP: Context7

Use Context7 for current, version-specific documentation of external libraries, frameworks, SDKs, and APIs.

- Do not use Context7 to explore the current repository's own source.
- Prefer the requested library version when available.
- If it is unavailable, use the vendor's official documentation and state any version uncertainty.
<!-- AI_SKILLS_MCP_CONTEXT7_END -->

<!-- AI_SKILLS_MCP_CODEGRAPH_START -->
## MCP: CodeGraph

Use CodeGraph for repository-wide structure, dependency relationships, callers, callees, symbol paths, and impact analysis when the target repository is indexed.

- Check for an existing `.codegraph` index before using CodeGraph.
- Do not use CodeGraph for PowerShell (`.ps1`, `.psm1`, `.psd1`); it has no PowerShell language. Use Serena instead.
- Use Serena alongside CodeGraph when symbol-level navigation or safe reference updates are needed.
- Do not initialize a missing index without user approval; use Serena or focused local search instead.
- After substantive edits, synchronize an existing index when the project workflow permits it.
<!-- AI_SKILLS_MCP_CODEGRAPH_END -->

<!-- AI_SKILLS_MCP_BROWSER_READER_START -->
## MCP: Browser Reader

Use Browser Reader only when reading a small number of specific pages (typically 1-3) in the user's real Chrome or Edge browser is required, such as Cloudflare-gated pages or live authenticated/extension-modified DOM inspection.

- Never use Browser Reader for broad, bulk, or exhaustive data collection, site crawling, or multi-page scraping.
- It is strictly read-only for page content; do not expect click or form-input actions.
- When human verification or a first-time domain consent bar is reported, stop immediately and ask the user to complete the action in the browser. Never loop or attempt to bypass challenges.
- Prefer standard HTTP/fetch tools or Context7 when the page is freely accessible without a real browser.
<!-- AI_SKILLS_MCP_BROWSER_READER_END -->
