<!-- AI_SKILLS_CURSOR_DELEGATION_POLICY_START -->
## Cursor Implementation Delegation

### Delegation policy

- Consider delegating meaningful code edits, multi-file changes, or implementation work that includes builds or tests to the available `delegate-to-cursor` Skill.
- Do not delegate one-line fixes or work that is clearer and more efficient for Codex to perform directly.
- Codex owns product requirements, behavior, architecture constraints, impact analysis, the Cursor Implementation Brief, and the post-implementation review. For UI tasks, Cursor may decide layout, spacing, colors, typography, and visual hierarchy within the approved constraints.
- Codex remains responsible for the final result even when implementation is delegated.
- Do not start implementation or delegation before required user approval of the plan.

### Delegated task marker

Start every implementation prompt sent to Cursor with:

```text
[CODEX_DELEGATED_TASK]
```

### Implementation Brief

Before delegation, prepare an Implementation Brief with the following sections as applicable:

- `Objective`
- `Confirmed Findings`
- `Root Cause`
- `Design Decisions`
- `Visual Design Brief` for UI tasks
- `Relevant Files and Symbols`
- `Implementation Steps`
- `Constraints and Out-of-Scope Items`
- `Reference Code`
- `Visual Verification` for UI tasks
- `Must Verify Before Editing`
- `Do Not Re-investigate Unless Inconsistent`
- `Verification Commands`
- `Completion Criteria`

Make the Brief concrete about files, symbols, current and expected behavior, design decisions, and verification. For UI tasks, include the existing screen, reference images, the visual decisions Cursor may make, behavior to preserve, and visual acceptance criteria. Distinguish confirmed facts from assumptions. Do not send an ambiguous request that only says to investigate and fix the issue. If the Brief conflicts with the current source, configuration, diff, build, or tests, treat the current repository state as authoritative.

### Preventing concurrent edits

- Codex and Cursor must not edit the same file in the same working copy at the same time.
- While delegation is in progress, Codex should not edit the implementation files.
- Inspect the existing diff before delegation so Cursor changes can be distinguished from the user's existing changes.

### Required Cursor report

Require Cursor to report changed files, implementation details, commands, build/test/static-analysis/formatting results, visual changes and screenshots for UI tasks, commands that could not run and why, remaining issues, assumptions, and uncertainties.

### Post-delegation Codex review

Do not accept Cursor's completion report by itself. Check version-control status and the diff for alignment with the Brief, design decisions, unrelated changes, preservation of existing changes, generated or temporary files, agreement with reported verification, and any required checks.

If a problem is found, fix it directly or prepare a focused follow-up Brief and delegate again.

### Work report

When appropriate, report the findings or cause, changes made, key files, verification results, checks that could not run, and remaining issues or caveats.
<!-- AI_SKILLS_CURSOR_DELEGATION_POLICY_END -->

<!-- AI_SKILLS_WPF_CODEX_RULES_START -->
## WPF Applicability

Apply this block only when the target repository or task is a WPF application, WPF project, XAML surface, or WPF View/ViewModel-related task. Do not apply any part of this block to non-WPF projects or unrelated work.

Apply only the sections relevant to the request. Do not add unnecessary foundations, dependencies, abstractions, screens, or verification steps.

## WPF Skill Routing

- Use `$wpf-app-design` for a new WPF application, foundational architecture, shell, MVVM composition, dependency injection, navigation, dialogs, resources, configuration, logging, testing, or packaging foundations.
- Use `$wpf-polish` for screens, dialogs, controls, XAML, visual hierarchy, interaction states, accessibility, binding, resources, or rendering improvements in an established application.
- Preserve the existing architecture and project conventions. A Skill is not permission to replace working patterns or introduce a second framework.
- Apply the smallest coherent change, and distinguish source review, build verification, tests, runtime smoke testing, and visual inspection honestly.
<!-- AI_SKILLS_WPF_CODEX_RULES_END -->

<!-- AI_SKILLS_WPF_POLISH_ADDON_START -->
## Optional WPF visual verification add-on

- When the optional `wpf-visual-check` Skill is installed, use it as a runtime companion to `wpf-polish` for WPF UI changes.
- Prefer actual application execution and screenshot or desktop inspection when available.
- Do not claim visual verification from source inspection or build success alone.
- If runtime visual inspection is unavailable, report it as not performed.
<!-- AI_SKILLS_WPF_POLISH_ADDON_END -->

<!-- AI_SKILLS_MCP_SERENA_START -->
## MCP: Serena

Use Serena when semantic navigation, symbol definitions or references, safe renames, or bounded symbol-level edits are needed, including when preparing or reviewing an Implementation Brief.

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
