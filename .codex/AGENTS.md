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

<!-- AI_SKILLS_MCP_SERENA_START -->
## MCP: Serena

Actively use Serena for semantic navigation, symbol-level edits, safe rename/reference updates, and local structure checks, including when preparing or verifying an Implementation Brief. Prefer CodeGraph for call/impact graphs when indexed; use Serena alongside CodeGraph or when the graph is unavailable.

### Project lifecycle

- If the repository has no `.serena` directory (or no `.serena/project.yml`), initialize before relying on Serena by running `serena project index` from the project root. `serena project create --index` is also acceptable.
- At the start of work on a repository, activate the Serena project through `activate_project` or an explicit activation instruction unless the MCP server was already started with `--project` or `--project-from-cwd` for that root.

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
