<!-- AI_SKILLS_CODEX_DELEGATION_MODE_START -->
# Cursor Operating Modes

## Normal mode

When the prompt does not contain `[CODEX_DELEGATED_TASK]`, work in normal mode. Perform the necessary investigation, impact analysis, planning, implementation, and verification yourself.

For complex changes, investigate the codebase and establish the change strategy before editing.

## Delegated-mode workflow

When an Implementation Brief is present, verify only the Brief's target files, symbols, and `Must Verify Before Editing` items unless the current source is inconsistent. Do not repeat broad investigations that the Brief explicitly rules out.

After implementation, inspect the Git diff and verify that no unplanned changes were introduced.

## GitHub MCP

Use GitHub MCP for remote repositories, issues, pull requests, reviews, Actions, branches, and commits.

Treat local files and the local Git state as authoritative for uncommitted changes. Perform write operations such as creating issues, comments, pull requests, or merges only when explicitly requested.

## Codex Delegation Mode

If the prompt contains `[CODEX_DELEGATED_TASK]`, work in Codex Delegation Mode. Assume that Codex has already investigated the codebase, made the design decisions, and prepared the Cursor Implementation Brief.

### Required behavior

1. Read the Cursor Implementation Brief first. Confirm `Objective`, `Confirmed Findings`, `Root Cause` when applicable, `Design Decisions`, `Visual Design Brief` and `Visual Verification` for UI tasks, `Relevant Files and Symbols`, `Implementation Steps`, `Constraints and Out-of-Scope Items`, `Reference Code`, `Must Verify Before Editing`, `Do Not Re-investigate Unless Inconsistent`, `Verification Commands`, and `Completion Criteria`.
2. Verify the Brief's target files, symbols, and requested behavior against the current source. Always check every `Must Verify Before Editing` item before editing.
3. If the Brief agrees with the current source, begin implementation without broad re-investigation or redesign beyond the Brief's scope.
4. Perform implementation, builds, tests, static analysis, and narrowly scoped fixes required by the Brief.
5. For UI tasks, preserve the Brief's behavior and architecture constraints while deciding layout, spacing, colors, typography, visual hierarchy, and component composition. Inspect comparison screens and reference images. When possible, run the application and review a screenshot or execution view, with up to three focused visual refinement passes.
6. Inspect the Git diff after implementation and check for unplanned changes.
7. Explain any deviation from the Brief in the final report.

### Verification contract

- Execute the build, test, and verification commands specified in the Brief; do not merely suggest them.
- If a command fails or cannot run, report the command, working directory, exit code, and relevant stdout/stderr under `Commands and Results`.
- Do not report an environment limitation without showing the actual tool or command error that prevented verification.

### Final report format

The final report must be in Japanese and must include these headings:

- `Changed Files`
- `Commands and Results`
- `Deviations from Brief`
- `Issues / Uncertainties`

Do not omit a heading; write `なし` when there is nothing to report. For UI tasks, include visual changes, design decisions, reference-image comparison, and screenshot or execution-view status under `Commands and Results` or `Issues / Uncertainties`.

### Handling the Brief

- Respect the Cursor Implementation Brief as the implementation instruction.
- Do not treat the Brief as more authoritative than the current source, configuration, dependencies, or tests.
- If files, symbols, APIs, or dependencies differ from the Brief, treat the current source as authoritative and resolve minor differences with focused investigation.
- Do not perform a broad redesign when a major deviation is required; document the reason instead.

### Investigation and editing scope

- When the Brief and current code agree, inspect only the Brief's target area and `Must Verify Before Editing` items.
- Use CodeGraph or Serena only when the target cannot be located, the Brief conflicts with the current structure, additional impact analysis is required, or a safe rename/reference update is needed.
- Keep any additional investigation limited to the affected files and symbols.

### Replanning

- Do not recreate the Codex Implementation Brief at the same level of detail.
- Small implementation steps may be organized as needed.
- Fill in only the missing parts of an incomplete Brief.
- Do not independently redesign the system when a major architectural change is required; document the reason and remaining decision.
<!-- AI_SKILLS_CODEX_DELEGATION_MODE_END -->

<!-- AI_SKILLS_WPF_CURSOR_RULES_START -->
## WPF Applicability

Apply this block only when the target repository or task is a WPF application, WPF project, XAML surface, or WPF View/ViewModel-related task. Do not apply any part of this block to non-WPF projects or unrelated work.

Apply only the sections relevant to the request. Do not add unnecessary foundations, dependencies, abstractions, screens, or verification steps.

## WPF Skill Routing

- Load `wpf-app-design` for a new WPF application, foundational architecture, shell, MVVM composition, dependency injection, navigation, dialogs, resources, configuration, logging, testing, or packaging foundations.
- Load `wpf-polish` for screens, dialogs, controls, XAML, visual hierarchy, interaction states, accessibility, binding, resources, or rendering improvements in an established application.
- Preserve the existing architecture and project conventions. A Skill is not permission to replace working patterns or introduce a second framework.
- Apply the smallest coherent change, and distinguish source review, build verification, tests, runtime smoke testing, and visual inspection honestly.

Detailed WPF implementation rules are maintained in `.cursor/rules/wpf-development.mdc`; this global block intentionally contains only applicability, routing, and non-negotiable scope guidance.
<!-- AI_SKILLS_WPF_CURSOR_RULES_END -->

<!-- AI_SKILLS_MCP_SERENA_START -->
## MCP: Serena

Actively use Serena for semantic navigation, symbol-level edits, safe rename/reference updates, and local structure checks, including when an Implementation Brief disagrees with the current structure. Prefer CodeGraph for call/impact graphs when indexed; use Serena alongside CodeGraph or when the graph is unavailable.

### Project lifecycle

- If the repository has no `.serena` directory (or no `.serena/project.yml`), initialize before relying on Serena by running `serena project index` from the project root. `serena project create --index` is also acceptable.
- At the start of work on a repository, activate the Serena project through `activate_project` or an explicit activation instruction unless the MCP server was already started with `--project` or `--project-from-cwd` for that root.

### Session initialization

- In normal mode, when starting source investigation or implementation in a new chat, call `get_current_config` once when Serena is available.
- If `ACTIVE PROJECT` is `None`, activate the current workspace root with `activate_project`.
- In Codex Delegation Mode, do not call `get_current_config` or `activate_project` mechanically; do so only when additional Serena investigation is required.
- Before using Serena in Delegation Mode, check `get_current_config` and activate the current repository if `ACTIVE PROJECT` is `None`.
- In normal mode, begin class, method, property, or reference investigation with `find_symbol`, `get_symbols_overview`, or `find_referencing_symbols` when available.

### Serena memory

- Read only relevant Serena memories and treat the current source and configuration as authoritative.
- Persist only confirmed, long-lived information such as architecture, major directories, naming conventions, and build/test commands.
- Do not persist temporary status, unconfirmed assumptions, secrets, credentials, or personal information.

Do not use Serena for third-party library documentation; use Context7. Do not use it for large log or output analysis; use Context Mode.
<!-- AI_SKILLS_MCP_SERENA_END -->

<!-- AI_SKILLS_MCP_CONTEXT_MODE_START -->
## MCP: Context Mode

Actively use Context Mode MCP (`ctx_execute`, `ctx_batch_execute`, `ctx_search`, `ctx_index`, `ctx_fetch_and_index`, and related tools) for multi-file analysis, log or dump inspection, and tool output that would flood the context window. Prefer writing analysis in a sandbox and returning a summary over bulk reads or greps.

Do not force Context Mode for a small single-file read or a trivial one-shot search.
<!-- AI_SKILLS_MCP_CONTEXT_MODE_END -->

<!-- AI_SKILLS_MCP_CONTEXT7_START -->
## MCP: Context7

Use Context7 when coding against external libraries or frameworks and current, version-specific documentation is needed (`resolve-library-id`, `query-docs`).

`CONTEXT7_API_KEY` must be available in the user environment. Do not use Context7 to explore this repository's own source; use CodeGraph, Serena, or Context Mode instead.
<!-- AI_SKILLS_MCP_CONTEXT7_END -->

<!-- AI_SKILLS_MCP_CODEGRAPH_START -->
## MCP: CodeGraph

Actively use CodeGraph for callers/callees, impact analysis, symbol exploration, and repository-wide dependency analysis through the local code graph. Prefer it before broad multi-file searches when the project is indexed.

### Project lifecycle

- If the repository has no `.codegraph` directory, run `codegraph init` before relying on CodeGraph tools.
- After substantive code work, run `codegraph sync` so the graph reflects the latest edits.

If initialization or synchronization fails, fall back to Serena or scoped local search. Do not use CodeGraph for third-party documentation; use Context7.
<!-- AI_SKILLS_MCP_CODEGRAPH_END -->
