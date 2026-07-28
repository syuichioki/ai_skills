---
name: wpf-visual-check
description: Verify an established WPF application's actual rendered screens after UI changes using available desktop or screenshot tooling. Use as an optional companion to wpf-polish when runtime visual verification is required.
---

# WPF Visual Check

Use this skill as an optional runtime companion to `wpf-polish`.

## Verification contract

- Build the affected WPF project before launching it.
- Open the actual target window or workflow, not only the XAML source.
- Prefer Computer Use or another available desktop/screenshot tool when it is available.
- Check the initial state, target state, a reduced window size, and a maximized window when applicable.
- Inspect text clipping, overlap, spacing, alignment, column widths, focus visibility, scrolling, contrast, and state transitions.
- Close the test application after verification.
- Report visual verification as not performed when no runtime or screenshot capability is available.

## Repeatable interaction

When the application exposes stable `AutomationProperties.AutomationId` values, use them for repeatable navigation and input. Do not add automation IDs solely for cosmetic changes, and do not replace existing bindings or commands to make a screen easier to automate.

## Safety

Keep test data and credentials scoped to the task. Do not approve unrelated dialogs, administrative prompts, payments, account changes, or destructive actions. If desktop control would take over an active Windows session, state that limitation before continuing.
