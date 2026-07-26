---
name: delegate-to-cursor
description: Delegate bounded implementation work to Cursor CLI after Codex has investigated the codebase and prepared an Implementation Brief, including WPF UI work where Cursor owns visual design decisions within Codex-approved behavior and architecture constraints. Codex remains responsible for scope, safety, review, and final validation.
---

# Delegate to Cursor

Codex owns investigation, product intent, behavior contracts, architecture constraints, delegation boundaries, and review. For design-sensitive UI work, Cursor may own visual decisions within those constraints and must validate the result visually when the application can run. Cursor is a sequential implementation worker. Do not let Codex and Cursor edit the same checkout at the same time.

## Prerequisites

Use Cursor's dedicated `agent` command, not the desktop application's `cursor` launcher. Before delegation, confirm the CLI is available and authenticated:

```powershell
agent --version
agent status
```

If authentication is unavailable, ask the user to run `agent login` in their own terminal and complete the browser flow. Never request, display, or pass API keys, tokens, or browser credentials.

## Implementation Brief

After the repository investigation and the design are complete, create an `implementation-brief.md` under a new task directory in:

```text
%USERPROFILE%\.codex\delegations\<task-id>\
```

Do not default to creating `docs/implementation-plan.md` in the target repository. The Brief is a compact transfer of confirmed context, not a raw research dump. It must contain these headings:

```markdown
# Cursor Implementation Brief

## Objective
## Confirmed Findings
## Root Cause
## Design Decisions
## Visual Design Brief
## Relevant Files and Symbols
## Implementation Steps
## Constraints and Out-of-Scope Items
## Reference Code
## Visual Verification
## Must Verify Before Editing
## Do Not Re-investigate Unless Inconsistent
## Verification Commands
## Completion Criteria
```

Include only decisions, current facts, references, and checks that Cursor needs. If a material design decision remains open, resolve it with the user before delegation.

For UI work, keep product and engineering decisions separate from visual decisions. Codex must fix the user goal, primary workflow, behavior invariants, accessibility requirements, existing design-system boundaries, and explicit non-goals. Cursor may choose layout, spacing, typography, color treatment, component composition, and visual hierarchy within those boundaries. Do not delegate an unbounded redesign when the task only asks for local polish.

When the target is WPF, tell Cursor to load `wpf-polish` for screens and visual improvements, or `wpf-app-design` only for new application foundations. Include a `Visual Design Brief` with:

```markdown
## Visual Design Brief
- User and primary task:
- Existing comparable screens:
- Reference images or reference UI:
- Visual direction and hierarchy:
- States that must be clear:
- Cursor may decide:
- Must preserve:
- Explicitly avoid:
- Visual acceptance criteria:
```

Do not rely on adjectives such as “modern” or “いい感じ” alone. Reference concrete screens or images, identify what matters in them, and state how visual success will be judged. Use absolute paths for local reference images so Cursor can open them.

## Safe delegation workflow

1. Investigate the target repository and applicable `AGENTS.md` instructions. Use the repository's configured semantic analysis tools and verify uncertain external APIs before making the design decision.
2. For UI work, inspect the closest comparable screen and any supplied reference images before writing the Brief. Write and review the Implementation Brief in the task artifact directory. List every intended modified or added file and symbol in `Relevant Files and Symbols`.
3. Run `git status --short`. The primary workspace must be clean for the standard Git delegation path. The CLI records HEAD, branch, and status, rejects staged/unstaged/untracked changes, and does not stash, revert, or commit automatically.
4. Stop editing planned implementation files. The standard Git path creates `<artifact>\worktree` with `git worktree` and passes that directory to Cursor as `--workspace`; do not combine it with Cursor's own worktree generation. The primary workspace remains untouched while Cursor runs. Use `-IsolationMode InPlace` only as an explicit compatibility escape hatch. `-UseWorktree` remains accepted and maps to the standard Git worktree path.
5. Run the delegate script in the Codex App integrated terminal when live progress is required. The C# CLI streams readable lines there, starts a small always-on-top WPF progress viewer, persists raw JSONL and stderr, and returns Cursor's exit code. Execute-block rendering is supplementary and is not guaranteed to update live. Closing the viewer never interrupts Cursor.
5. Let Cursor implement, build, test, and correct only straightforward failures caused by its changes. For UI work, require it to inspect the existing visual system before editing, run the application when possible, inspect a screenshot or live screen, compare it with the visual acceptance criteria, and make up to three focused visual refinement passes. Do not ask Cursor to redefine requirements, make architectural decisions, commit, push, or edit the Brief.
6. If runtime or screenshot verification is unavailable, require Cursor to report the exact command, error, and verification state instead of claiming visual validation.
7. After Cursor exits, review `cursor-result.md`, `delegation-repository-state.json`, the baseline and after Git snapshots, the delegated worktree diff, and the reported verification evidence. Re-run relevant verification and repository analysis before accepting the change. Confirm that any visual changes preserve bindings, commands, keyboard behavior, accessibility, and workflow states.
   - If Cursor exits with a nonzero code or the result is otherwise incomplete, Codex must take over and classify the artifact as **repair/integrate**, **abandon**, or **pending review**. Codex may edit the delegated worktree only after Cursor has stopped.
   - **Repair/integrate**: fix issues in the delegated worktree, then run the finalizer when review passes.
   - **Abandon**: when changes must be discarded explicitly, use the audited abandon command after Codex review. It records status/diff metadata, removes only the delegated worktree with `git worktree remove --force`, leaves primary unchanged, and writes `integration-result.json` with status `Abandoned`.
   - **Pending review**: leave the artifact and worktree untouched when the outcome is unclear. Unresolved artifacts emit `[Cursor][PENDING_REVIEW]` during later delegations and are never deleted by age-based cleanup alone.
8. After Codex review passes, integrate only the approved paths with the finalizer. Cursor must not commit or push:

```powershell
& "$env:USERPROFILE\.codex\skills\delegate-to-cursor\scripts\Complete-CursorDelegation.ps1" `
  -ArtifactPath "$env:USERPROFILE\.codex\delegations\<task-id>" `
  -AllowedPath @('src/approved-file.cs', 'tests/approved-file.Tests.cs') `
  -CommitMessage 'codex delegation: <task-id>' `
  -Approve
```

The finalizer checks the primary workspace, conflicts, allowed paths, diff whitespace errors, stages only approved paths, creates a local checkpoint commit, records its SHA, cherry-picks it into the primary workspace, verifies cleanliness, and removes the delegated worktree only after successful integration. On review failure or integration conflict, it preserves the artifact and worktree. The local checkpoint is never pushed by this workflow; publish through a GitHub PR and squash/merge there if one public commit is desired.

To explicitly abandon a failed delegated worktree after Codex review:

```powershell
& "$env:USERPROFILE\.codex\skills\delegate-to-cursor\scripts\Abandon-CursorDelegation.ps1" `
  -ArtifactPath "$env:USERPROFILE\.codex\delegations\<task-id>" `
  -Reason 'codex delegation: <why abandoned>' `
  -ApproveDiscard
```

The abandon script validates Git repository kind, distinct primary/delegated paths, artifact-owned worktree location, and Git worktree registration. It writes audit metadata (`abandon-audit.json`, status, diff stat, reason, timestamp, worktree path) without archiving file contents, removes the delegated worktree with `git worktree remove --force`, does not prune or mutate primary history, and records `integration-result.json` with status `Abandoned`. Missing or inconsistent worktree registration fails with an actionable diagnostic and retains the artifact.
9. `-IdleTimeoutSeconds` defaults to 180 seconds. Until the first valid Cursor stdout/stderr output, the effective startup timeout is twice the configured value; afterward the configured value applies. A timeout is recorded as `StartupTimeout` or `Stalled` in `cursor-result.md`, and the worktree/artifact are retained.
10. For an incomplete result, create a new bounded Brief or correction request and delegate again. Keep all passes sequential.

SVN is intentionally unsupported in this workflow. Do not shelve, revert, overwrite, or mutate an SVN working copy automatically; the checkout/patch, branch/merge, and same-working-copy options are tracked in the repository TODO.

## Invoke Cursor

Run the bundled script from the Skill directory:

```powershell
& "$env:USERPROFILE\.codex\skills\delegate-to-cursor\scripts\Invoke-CursorDelegate.ps1" `
  -Workspace "C:\path\to\repository" `
  -BriefPath "$env:USERPROFILE\.codex\delegations\<task-id>\implementation-brief.md"
```

`-PlanPath` remains a compatibility alias for `-BriefPath`. The script defaults to `composer-2.5`, creates a unique artifact directory, and applies lifecycle-aware cleanup: resolved artifacts older than seven days are deleted only when their delegated worktree is gone; unresolved failed delegations are retained and reported as `[Cursor][PENDING_REVIEW]`. Use `-VerboseEvents` to include completed tool events. `-Mode plan` and `-Mode ask` are read-only Cursor modes intended for validation or investigation. Use `-Model "<available-model-id>"` only after `-ListModels` has confirmed the model. Use `-UseWorktree` only when the repository setup supports an isolated Cursor worktree.

Use `-ProgressTestMode` only for automated verification of the viewer. It does not change Cursor's `-Mode`: after a terminal Cursor event, the viewer shows the result for two seconds, closes itself, and the CLI waits up to ten seconds for that close. A successful Cursor run returns `0` only when the viewer close is confirmed; an unconfirmed viewer close returns `70`. Cursor failures retain their own nonzero exit code. The artifact directory contains `progress-test-result.json` with both outcomes.

The artifact directory contains:

```text
implementation-brief.md
cursor-raw.jsonl
cursor-stderr.log
cursor-command.txt
cursor-result.md
git-status-before.txt
git-status-after.txt
git-diff-before.stat.txt
git-diff-after.stat.txt
delegation-repository-state.json
integration-result.json (only after integration, conflict, or explicit abandon)
abandon-audit.json (only after explicit abandon)
progress-test-result.json (only with -ProgressTestMode)
```

## Review checklist

- Confirm the actual diff matches the Brief and repository rules.
- Compare Git state before and after delegation; identify changes outside the requested scope.
- Confirm build/test evidence and distinguish source failures from environment failures such as locked outputs.
- Check affected symbols with the repository's configured analysis tools after edits.
- For UI work, confirm the visual acceptance criteria, reference-image comparison, runtime/screenshot status, and any visual refinements reported by Cursor.
- Report the Cursor exit code, reviewed diff, validation commands and results, artifact path, and any unverified areas.
