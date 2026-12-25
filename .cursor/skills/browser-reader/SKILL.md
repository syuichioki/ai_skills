---
name: browser-reader
description: Read-only access to a small number of specific pages (typically 1-3) in the user's real Chrome/Edge browser via Browser Reader MCP, including Cloudflare-gated or live-DOM pages. Never use for bulk or exhaustive data collection.
---

# Browser Reader operation guide

## Strict scope limit

- **NEVER use this MCP for broad, bulk, or exhaustive data collection, site crawling, or multi-page scraping.**
- Use it only for a small number of specific pages (typically 1-3 pages) when standard HTTP/fetch tools are blocked (for example, Cloudflare human checks) or when inspecting the live DOM of an authenticated or extension-modified page.

## Workflow and available tools

1. Check connection status with `browser_status` when unsure whether the Chrome/Edge extension is connected.
2. List explicitly shared or awaiting tabs with `browser_list_tabs`. Unshared personal tabs are never visible.
3. Open a specific URL with `browser_open_url` (only `http:` / `https:`). Already-shared tabs with the same URL are reused; otherwise a new tab opens without touching unshared tabs. The concurrent AI-opened tab limit defaults to 3.
4. Read approved tabs with read-only tools:
   - `browser_inspect_dom`: lightweight DOM tree summary (`tag`, `id`, `class`, text preview) for structure investigation.
   - `browser_query_elements`: CSS selector query returning text, requested attributes, and optional truncated `outerHTML`.
   - `browser_get_text`: extract Markdown or plain text with `offset` / `max_chars` chunking.
5. Close tabs you opened with `browser_close_tab` when finished. User-opened tabs cannot be closed by this tool.

## Human-in-the-loop stop rule

- If `browser_open_url` or any read tool returns `status: "needs_human_verification"`, stop immediately and ask the user to complete the Cloudflare/human check in the browser window. Never loop, retry automatically, or attempt to bypass challenges.
- If it returns `status: "awaiting_user_consent"`, stop immediately and ask the user to choose one of the consent bar options in the browser (`このタブだけ許可` / `このドメインを今後自動許可` / `拒否`).
- After the user confirms completion, resume reading that same `tab_id`.

## Setup note

- Install via `Manage-Skills.ps1 -Action Install -SkillId mcp.browser-reader -Target <Codex|Cursor|Antigravity>`.
- On first install only, load the unpacked extension from `%USERPROFILE%\.ai-skills\browser-reader\extension` in `chrome://extensions/` (or `edge://extensions/`) with Developer Mode enabled. The bridge port and shared token are pre-configured automatically via `config.local.json`.
