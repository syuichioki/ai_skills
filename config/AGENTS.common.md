<!-- AI_SKILLS_COMMON_GUIDANCE_START -->
# Common Agent Guidance

## Language

- Keep instruction text in English.
- Write user-facing answers, work reports, and review results in Japanese.

## Working principles

- Produce maintainable code and make the smallest coherent change.
- Preserve the existing architecture and project conventions.
- Avoid unnecessary refactoring and duplicate investigations with tools that serve the same purpose.
- Treat the current source, configuration, Git diff, build results, and test results as the final sources of truth.
- Do not rely on a plan, MCP result, cached index, or previous investigation when it conflicts with the current repository state.

## MCP and tool routing

Use an available MCP actively when the task matches its purpose. Do not invoke an unavailable MCP, and use a scoped local fallback when the preferred tool is unavailable or fails.

- Use CodeGraph for repository-wide structure, dependency relationships, execution paths, callers/callees, and impact analysis when the repository is indexed.
- For PowerShell (`.ps1`, `.psm1`, `.psd1`), use Serena as the primary semantic tool. CodeGraph has no PowerShell language and cannot index those files via configuration.
- Use Serena for semantic navigation, symbol definitions and references, safe renames, and symbol-level edits.
- Use Context Mode for multi-file analysis, large logs, large tool outputs, or fetch results that would otherwise flood the context.
- Use Context7 for current, version-specific documentation for external libraries, frameworks, SDKs, and APIs. Do not use it to explore this repository's own source.
- Use Web Search only when the relevant MCP is unavailable, when an official web source is required, or when the task explicitly asks for web research.

Prefer one appropriate tool over multiple tools that answer the same question. Use the preferred tool first, then fall back only when its result is unavailable, stale, or insufficient.

Edit-tool priority is defined by the client-specific Skill. Do not impose one editing mechanism globally when the Codex and Cursor Skills intentionally choose different safe-editing workflows.

When a semantic tool reports that files are pending index synchronization, wait briefly and re-query the affected symbols before relying on its result. Check semantic-tool diagnostics, but treat compiler and test results as authoritative when they conflict with a stale language-server or index cache.

Use scoped local search and shell commands for configuration, SQL, templates, exact strings, untracked or generated files, Git diffs, builds, tests, formatting, static analysis, and runtime logs.

## Verification

- Before broad changes, understand the affected architecture, symbols, and dependencies.
- After editing, check compile errors, broken references, unused imports, formatting, and relevant tests.
- Treat compiler and test results as the source of truth when they conflict with semantic-tool caches.
- Distinguish source-quality failures from external-state issues such as a running process locking an output file.
- Do not terminate the user's process to resolve a file lock; use a separate verification output path when appropriate.
- Report the verification commands, results, and any cache, file-lock, or environment limitations.
<!-- AI_SKILLS_COMMON_GUIDANCE_END -->
