---
name: wpf-visual-check
description: Verify an established WPF application's actual rendered screens after UI changes using available desktop or screenshot tooling. Use as an optional companion to wpf-polish when runtime visual verification is required.
---

# WPF Visual Check

Use this skill as an optional runtime companion to `wpf-polish`. A clean build and passing unit tests do not catch WPF layout stretching, `DatePickerTextBox` clipping, mismatched focus colors, or cramped data grids.

## Build, Launch, and File-Lock Safety

- Build the affected WPF project before launching it.
- If a running user instance locks the output `.exe`/`.dll` (e.g., `MSB3026`), **do not terminate the user's process**. Build to an isolated directory (e.g., `-p:OutDir=<temp>\verify_bin\`) or ask the user to close the app.
- Prefer Computer Use or another available desktop/screenshot tool when it is available.
- **Open the actual modified surfaces**—not only the main window. If you edited a dialog, sub-window, popup, or secondary tab, navigate to and inspect every changed surface.
- Close only the test instance you launched after verification.

## Views and States to Capture

Inspect these three views for each changed window or dialog when applicable:

1. **Default size with representative data**: Avoid judging layout only from an empty state; confirm headers, rows, columns, and totals with realistic content.
2. **Minimum / narrow width** (and maximized if applicable): Confirm toolbars wrap cleanly, buttons never clip or overlap, and horizontal scrolling behaves sensibly.
3. **Interactive states**:
   - Keyboard focus inside inputs and search boxes
   - Expanded `ComboBox`, `DatePicker`, and column-filter popups
   - Selected rows / checked items
   - Validation error or progress/busy dialogs when touched

## Visual Defect Checklist (Screenshot Review)

Check every captured screen against these concrete WPF failure modes:

### Control Sizing & Template Traps
- Single-line `TextBox`, `ComboBox`, `DatePicker`, and `Button` heights are consistent and aligned on a shared vertical center.
- No `ComboBox`, `DatePicker`, or `TextBox` stretches awkwardly tall inside `Grid`, `WrapPanel`, or `GroupBox`.
- `DatePicker` text sits vertically centered (not pinned to the top edge by the default `DatePickerTextBox` template).
- Custom input controls do not flash jarring focus backgrounds (e.g., legacy bright yellow) against modern surfaces.

### Hierarchy & Viewport Balance
- Top filter/header cards are compact (no stacked 2–3 card layers starving the primary `DataGrid` viewport).
- Controls follow the user's thought-flow order (e.g., *Target → Period/Filter → Execute*).
- Dialog buttons follow the app's single consistent order (e.g., *Primary left, Cancel right*) and are never cut off.

### DataGrid & Popup Quality
- Column headers are legible without ugly wrapping or clipped text; compact date headers (`MM/dd (ddd)`) fit cleanly.
- Numeric columns are right-aligned with aligned digits (tabular numerals).
- Total/summary rows are clearly separated visually and remain intact at the bottom after sorting.
- Column-filter popups match the app theme, stay inside window/screen bounds, and display active-filter indicators.

### States, Contrast & Accessibility
- Keyboard focus visuals are clearly visible and logical when tabbing.
- Enabled, disabled, selected, warning, and error states are distinguishable with readable contrast (never color alone).
- No raw exception text, stack traces, or internal paths appear in the UI.

## Fallback When Runtime Visual Inspection Is Unavailable

- Never claim visual verification from XAML source inspection or build success alone.
- Explicitly report: `visual inspection: not performed (<reason>)`.
- Provide a concise, surface-specific **3–5 item manual verification checklist** tailored to the exact windows, dialogs, and states you changed so the user can inspect quickly or share screenshots.

## Repeatable Interaction

When the application exposes stable `AutomationProperties.AutomationId` values, use them for repeatable navigation and input. Do not add automation IDs solely for cosmetic changes, and do not replace existing bindings or commands to make a screen easier to automate.

## Safety

Keep test data and credentials scoped to the task. Do not approve unrelated dialogs, administrative prompts, payments, account changes, or destructive actions. If desktop control would take over an active Windows session, state that limitation before continuing.
