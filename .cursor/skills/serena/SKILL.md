---
name: serena
description: Use Serena MCP for semantic code navigation, safe renames, and symbol-level edits. Initialize with serena project index when .serena is missing; activate the project at work start. Do not use for library docs (Context7) or huge log analysis (Context Mode).
---

# Serena operation guide

## Initialize and activate

1. From the repository root, check for `.serena/project.yml`.
2. If it is missing, run `serena project index` (or `serena project create --index`).
3. When Serena is available, call `get_current_config` once for a new session.
4. If the active project is `None`, call `activate_project` with the current workspace root.
5. In delegated mode, perform these checks only when additional Serena investigation is required.

## Navigate symbols

- Start class, method, property, or reference investigation with `find_symbol`, `get_symbols_overview`, or `find_referencing_symbols`.
- Use Serena symbol operations for definitions, references, bounded safe renames, and symbol-level edits.
- Read only relevant Serena memories; treat current source and configuration as authoritative.
- Persist only confirmed, long-lived architecture, directory, naming, and build/test information.
- Never persist temporary status, unconfirmed assumptions, secrets, credentials, or personal information.

## Fallback

- If Serena is unavailable, activation fails, or the project is not indexed, stop relying on Serena for that operation and use scoped local navigation.
- Use Context7 for external library documentation and Context Mode for large logs or outputs.
