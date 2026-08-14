---
name: serena
description: Use Serena MCP for semantic code navigation, safe renames, and symbol-level edits. Initialize and activate the target repository before symbol investigation, then use the relevant Serena symbol tools. Do not use for library docs (Context7) or huge log analysis (Context Mode).
---

# Serena operation guide

## Initialize and activate

1. Before using any other Serena tool in a conversation, call `initial_instructions` once if the Serena Instructions Manual has not already been read.
2. Determine the target repository root from the task and current workspace. Do not substitute a different known project when the target is ambiguous.
3. From the repository root, check for `.serena/project.yml`.
4. If it is missing, run `serena project create --name <repository-folder-name> .` from the repository root, then run `serena project index` when indexing is needed.
5. If the project configuration exists but is invalid, do not delete or rename it automatically; report the exact validation error and stop relying on Serena until the configuration is regenerated or repaired.
6. When Serena is available, call `get_current_config` once for a new session, and re-check it when switching repositories in the same conversation.
7. If there is no active project, or the active project does not match the target repository root, call `activate_project` with that target root before searching.
8. After activation, continue to a relevant Serena query. Activation, configuration output, or a Dashboard window alone is not evidence that the code investigation used Serena.
9. In delegated mode, perform these checks only when additional Serena investigation is required.

## Navigate symbols

- Start class, method, property, or reference investigation with the relevant `find_symbol`, `get_symbols_overview`, or `find_referencing_symbols` call; use more than one when the question requires definitions and references.
- Prefer CodeGraph for repository-wide callers, callees, dependency relationships, and impact analysis when it is indexed, then use Serena for symbol-level details or safe reference updates.
- For PowerShell (`.ps1`, `.psm1`, `.psd1`), use Serena as the primary semantic tool. Do not wait for CodeGraph.
- Use Serena symbol operations for definitions, references, bounded safe renames, and symbol-level edits.
- Read only relevant Serena memories; treat current source and configuration as authoritative.
- Persist only confirmed, long-lived architecture, directory, naming, and build/test information.
- Never persist temporary status, unconfirmed assumptions, secrets, credentials, or personal information.

## Edit tool priority for Codex

- Prefer `apply_patch` as the primary local editing mechanism for partial edits, comments, JSX, tests, non-symbol code changes, and files containing unrelated user changes.
- Before changing an API, client contract, type, class, method, property, or referenced symbol, use Serena to confirm the declaration and relevant references. Use `find_symbol`, `get_symbols_overview`, or `find_referencing_symbols` as appropriate.
- Use Serena editing tools only when the requested operation is genuinely structural and the operation is safer as a symbol-aware change, such as a bounded `rename_symbol`, `safe_delete_symbol`, or complete symbol replacement after retrieving the symbol body.
- Do not replace an entire symbol with `replace_symbol_body` merely to make a small line-level change; use `apply_patch` for that case.
- After a local `apply_patch` edit, treat the current source and compiler/tests as authoritative if Serena's index or diagnostics are stale.

## Fallback

- If Serena is unavailable, activation fails, the target project is not indexed, or the active project cannot be matched to the target root, report the reason and use scoped local navigation for that operation.
- Use Context7 for external library documentation and Context Mode for large logs or outputs.
