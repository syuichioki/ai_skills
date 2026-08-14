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

## Edit tool priority for Cursor

- Prefer Serena's structure-aware editing tools over `apply_patch` when the requested source change maps to a named symbol or repeated references.
- Use `rename_symbol` for reference-aware renames and `safe_delete_symbol` for deletions that must be checked for remaining references.
- For a complete symbol implementation, first retrieve its body with `find_symbol` and `include_body=True`, then use `replace_symbol_body`. For new top-level code, use `insert_before_symbol` or `insert_after_symbol`.
- For repeated small edits across files, use `replace_in_files` with `dry_run=True` first, then apply only the reviewed occurrence IDs or an explicitly guarded expected count.
- Use `apply_patch` as a fallback for non-code files, edits that do not map cleanly to a symbol, and small line-level changes where structure-aware editing would add risk or unnecessary scope.
- Preserve existing user changes and verify the resulting diff after any Serena edit.

## Fallback

- If Serena is unavailable, activation fails, the target project is not indexed, or the active project cannot be matched to the target root, report the reason and use scoped local navigation for that operation.
- Use Context7 for external library documentation and Context Mode for large logs or outputs.
