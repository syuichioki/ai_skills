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

<!-- AI_SKILLS_WPF_POLISH_ADDON_START -->
## Optional WPF visual verification add-on

- When the optional `wpf-visual-check` Skill is installed, use it as a runtime companion to `wpf-polish` for WPF UI changes.
- Prefer actual application execution and screenshot or desktop inspection when available.
- Do not claim visual verification from source inspection or build success alone.
- If runtime visual inspection is unavailable, report it as not performed.
<!-- AI_SKILLS_WPF_POLISH_ADDON_END -->

<!-- AI_SKILLS_MCP_SERENA_START -->
## MCP: Serena

Use Serena when semantic navigation, symbol definitions or references, safe renames, or bounded symbol-level edits are needed, including when an Implementation Brief disagrees with the current structure.

- Prefer CodeGraph for repository-wide callers, callees, dependency relationships, and impact analysis when it is indexed.
- For PowerShell (`.ps1`, `.psm1`, `.psd1`), use Serena as the primary semantic tool. Do not wait for CodeGraph.
- Use Serena alongside CodeGraph when symbol-level context or safe reference updates are needed.
- For additions or changes to API/client contracts, types, or referenced symbols, before editing use Serena to confirm the relevant declaration and references. In the work report, state the actual Serena operations and findings; if no semantic query succeeds, report the reason and the scoped fallback.
- If Serena is unavailable or fails, use scoped local navigation and preserve the current source as authoritative.
- Use Context7 for third-party library documentation and Context Mode for large logs or outputs.
<!-- AI_SKILLS_MCP_SERENA_END -->

<!-- AI_SKILLS_MCP_CONTEXT_MODE_START -->
## MCP: Context Mode

Use Context Mode when multi-file analysis, large logs or dumps, fetched content, or tool output would otherwise flood the context window.

- Prefer it for bounded batch analysis and summarized derivation from large inputs.
- Use direct file reads or scoped searches for small, predictable inputs.
- If Context Mode is unavailable, use a scoped local fallback and avoid returning unnecessary bulk output.
- Do not use it as a substitute for CodeGraph, Serena, or Context7 when those tools own the task.
<!-- AI_SKILLS_MCP_CONTEXT_MODE_END -->

<!-- AI_SKILLS_MCP_CONTEXT7_START -->
## MCP: Context7

Use Context7 when current, version-specific documentation for an external library, framework, SDK, or API is needed.

- Do not use it to explore this repository's own source; use CodeGraph or Serena instead.
- Do not use it for large local logs or dumps; use Context Mode instead.
- If Context7 is unavailable, use an authoritative official source only when required and preserve version uncertainty explicitly.
<!-- AI_SKILLS_MCP_CONTEXT7_END -->

<!-- AI_SKILLS_MCP_CODEGRAPH_START -->
## MCP: CodeGraph

Use CodeGraph first when repository-wide structure, dependency relationships, callers, callees, symbol paths, or impact analysis need to be understood and the project is indexed.

- From the repository root, check for `.codegraph` before relying on CodeGraph.
- If `.codegraph` is missing, run `codegraph init` before using CodeGraph.
- After substantive code edits, run `codegraph sync`.
- Prefer it before broad multi-file searches for repository structure and call-flow questions.
- Do not use CodeGraph for PowerShell (`.ps1`, `.psm1`, `.psd1`); it has no PowerShell language. Use Serena instead.
- Use Serena alongside it when symbol-level navigation or safe reference updates are needed.
- If CodeGraph is unavailable, stale, or fails, fall back to Serena or scoped local search.
- Do not use it for third-party documentation; use Context7 instead.
<!-- AI_SKILLS_MCP_CODEGRAPH_END -->

<!-- AI_SKILLS_MCP_BROWSER_READER_START -->
## MCP: Browser Reader

Use Browser Reader only when reading a small number of specific pages (typically 1-3) in the user's real Chrome or Edge browser is required, such as Cloudflare-gated pages or live authenticated/extension-modified DOM inspection.

- Never use Browser Reader for broad, bulk, or exhaustive data collection, site crawling, or multi-page scraping.
- It is strictly read-only for page content; do not expect click or form-input actions.
- When human verification or a first-time domain consent bar is reported, stop immediately and ask the user to complete the action in the browser. Never loop or attempt to bypass challenges.
- Prefer standard HTTP/fetch tools or Context7 when the page is freely accessible without a real browser.
<!-- AI_SKILLS_MCP_BROWSER_READER_END -->
