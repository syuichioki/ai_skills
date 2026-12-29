---
name: wpf-polish
description: Add, audit, design, implement, and verify WPF XAML screens and visual interaction improvements in an established WPF application, including windows, pages, dialogs, user controls, custom controls, settings screens, dense forms, data grids, and loading, empty, error, or success states. Use when creating a new screen within an existing WPF project, or when reviewing or editing WPF .xaml or UI-related .xaml.cs files for polish, consistency, usability, accessibility, maintainability, or performance. Preserve existing MVVM, bindings, commands, validation, navigation, ResourceDictionary structure, and UI framework conventions—without blindly preserving poor ergonomics. Do not use for WinUI, MAUI, Avalonia, web UI, or architecture-only work with no WPF UI impact.
---

# WPF Polish

Improve WPF visual quality, interaction clarity, and day-to-day desktop ergonomics without breaking behavior, bindings, MVVM boundaries, theme structure, accessibility, or performance.

**Core principle**: *Preserve architecture and bindings, not poor ergonomics.* Do not clone broken spacing, awkward control heights, inconsistent dialog buttons, or clunky list workflows merely because an older screen already has them.

## Operating Modes

Infer the mode from the request:

- **audit**: Inspect the relevant UI and return prioritized findings without editing files.
- **plan**: Inspect and propose a concrete, file-specific improvement plan without editing files.
- **create-screen**: Add a Window, Page, UserControl, dialog, or major surface inside an established WPF app following its architecture and design system. Before writing XAML, sketch a 3-line flow (*Primary Task → Control Order → Workflow States*).
- **implement**: Apply focused UI/UX improvements and verify them.
- **verify**: Review already-applied changes for regressions, layout traps, bindings, accessibility, and build health.

Do not use `create-screen` to establish an application's initial architecture; use `wpf-app-design` skill when MVVM composition, DI, navigation, dialogs, or design tokens are not yet established.

## Priority Order

1. Functional correctness and user data safety.
2. Bindings, commands, validation, navigation, and MVVM boundaries.
3. Existing architectural and UI-framework conventions.
4. **Usability, task flow order, and interaction efficiency.**
5. **Visual consistency, concrete layout hygiene, and state clarity.**
6. Maintainability and virtualization/rendering performance.
7. Minimal unrelated churn (do not rewrite working business logic or domain models).

## Initial Inspection

1. Read applicable Cursor Project Rules, the nearest `AGENTS.md` if present, and repository instructions.
2. Identify the solution, target project, target framework, and UI library (do not assume CommunityToolkit.Mvvm, WPF UI, MaterialDesignInXaml, etc.).
3. Inspect the target View, ViewModel, code-behind, converters, behaviors, and related tests.
4. Locate `App.xaml`, merged ResourceDictionaries, semantic tokens, and reusable styles/controls before adding new values.
5. Note bindings, `x:Name`, `AutomationProperties`, command parameters, and event handlers that must stay intact.

## Concrete WPF Layout & Rendering Guardrails

Watch for these real-world WPF pitfalls that compile cleanly but break visually at runtime:

- **Unified control heights & vertical centering**: Keep single-line input/action controls (`TextBox`, `ComboBox`, `DatePicker`, `PasswordBox`, `Button`) at consistent heights (typical baseline: `32px` standard, `28px` compact). Inside `Grid`, `WrapPanel`, `StackPanel`, and `GroupBox`, set `VerticalAlignment="Center"` and `VerticalContentAlignment="Center"` so controls do not stretch vertically to fill taller rows or header bands.
- **`DatePickerTextBox` vertical alignment trap**: WPF's default `DatePicker` template sets `VerticalContentAlignment="Stretch"` inline on `PART_TextBox`, overriding ordinary `Style` setters and pinning text to the top edge. Provide a lightweight `DatePickerTextBox` `ControlTemplate` that sets `VerticalAlignment="Center"` on both `PART_ContentHost` and `PART_Watermark`.
- **Custom input focus backgrounds**: Check whether existing custom controls (e.g., proprietary `TextBox` subclasses) apply loud hard-coded focus backgrounds (such as bright yellow) that clash in search bars or light toolbars; override with a semantic surface/focus token (e.g., `Brush.Surface`).
- **Strict `TargetType` matching**: Never apply a `TextBlock` style to a `Label` (or vice versa); mismatched `TargetType` causes runtime `XamlParseException` even when the build passes.
- **No hard-coded colors or localized-text triggers**: Replace literal hex colors with semantic brushes (`Surface`, `TextSecondary`, `Border`, `Selection`, `Warning`, `Danger`, `Success`). Drive row styling (such as total/summary rows) from typed properties/flags (e.g., `IsTotalRow`), never from fragile display text comparisons (e.g., `"[Total]"`).

## Desktop Business-App Ergonomics

Apply the rules relevant to the screen type instead of settling for generic abstractions:

### Information Hierarchy & Layout Rhythm
- **User thought-flow order**: Order controls top-to-bottom and left-to-right matching the user's decision flow (e.g., *Select target → Choose period/filter → Run*), not implementation order.
- **Slim single header & card-nesting cap**: Avoid stacking 2–3 nested `Border`/`GroupBox` cards above a primary `DataGrid` or list. Keep filter headers to at most one framed card so data remains the focal point.
- **Responsive toolbars**: Use `WrapPanel` for dense toolbars so buttons wrap cleanly at narrower window widths rather than clipping off-screen.
- **Spacing scale**: Reuse existing spacing tokens (fallback scale: `4, 8, 12, 16, 24, 32` DIP). Use `Grid` for aligned forms, `StackPanel` only for genuine 1D stacking.

### Dialogs & Sub-Windows
- **Consistent button order**: Standardize across the entire app (recommended Windows business default: **Primary action on the left, Cancel on the right**). Set `IsDefault` and `IsCancel` appropriately; never set `IsDefault="True"` on destructive actions.
- **Modeless vs. modal**: Open reference/detail sub-windows that users compare alongside the parent screen as **modeless (`Show()`)**. Reserve **modal (`ShowDialog()`)** for blocking selections, settings, confirmations, and wizards.
- **Inline validation**: Show validation errors next to the offending field rather than relying only on a distant banner or popup.

### CheckBox Lists & Selection Grids
- **Double-click & `Space` toggle**: In lists or grids with row selection checkboxes, allow toggling via row **double-click** and **`Space`**. Walk the visual tree and ignore events originating from `CheckBox`, `ButtonBase`, `DataGridColumnHeader`, or `ScrollBar` to avoid double-toggling.
- **Bulk actions**: Filterable multi-select lists should expose *Select visible* / *Clear selection* actions.

### List Management, Shortcuts & State Persistence
- **`Delete` + Undo**: Allow removing selected removable list items via unmodified **`Delete`** in addition to a button. Prefer a non-destructive **Undo banner** over modal confirmation dialogs for reversible removals.
- **Inline filtering**: For lists that can grow past ~10 items, provide an inline search box with a clear (`×`) button.
- **Expected keyboard shortcuts**: Wire common shortcuts where appropriate (`F5` refresh, `Ctrl+F` focus filter, `Enter` open detail, `Esc` close/cancel).
- **UI state persistence**: When a settings store already exists, persist non-domain conveniences such as window bounds, pane widths, active tab, and display basis.

### Dense `DataGrid` & Summary Tables
- **Numeric readability**: Right-align numeric, duration, currency, and percentage columns and enable tabular numerals (`Typography.NumeralAlignment="Tabular"`). Dim zero values subtly while preserving readability.
- **Pinned totals**: Visually separate total/summary rows (top border + distinct subtle background) and keep them **pinned at the bottom (or fixed position) during column sorting**.
- **Excel-friendly copy**: Provide a 1-click **TSV copy** action on summary/report grids.
- **Period helpers & compact date headers**: Offer common period presets (e.g., *Last 3 months / 6 months / All*) where applicable, and compact column headers (e.g., `MM/dd (ddd)` with subtle weekend shading) for dense date matrices.
- **Themed column filter popups**: Match popup styling to the app theme, include incremental search and visible *Select/Clear all*, and indicate active filters clearly on column headers (e.g., `▼*`).

### Expensive Remote Queries & Large Data
- Avoid triggering full remote scans on every filter keystroke or checkbox toggle. Prefer local cached evaluation when available, show cache freshness clearly, and perform a lightweight preflight count/confirmation before large fetches (e.g., ≥ 1,000 items).

### Workflow & Interaction States
- Cover relevant states: `normal`, `hover`, `pressed`, `focus`, `disabled`, `selected`, `read-only`, `loading/busy`, `empty` (no data vs. filtered out vs. load failure), `validation error`, `cached/stale`, and `success`.
- State what happened, what is affected, whether existing data remains valid, and the safest next action. Never expose raw exception text, stack traces, secrets, or internal paths.

## WPF Resources, MVVM & Performance Rules

- **Reuse before creating**: Search existing styles, brushes, converters, and controls first. Keep screen-specific resources local; put ordinary app styles in app dictionaries, never `Themes/Generic.xaml`.
- **`StaticResource` vs `DynamicResource`**: Default to `StaticResource`; use `DynamicResource` only for runtime theme replacement. Inside `ControlTemplate`, use `TemplateBinding` for simple one-way forwarding.
- **Pick the simplest mechanism**: `Style` → `DataTemplate` → `ControlTemplate` → `UserControl` → `CustomControl` (only when genuinely themeable/reusable with a distinct contract).
- **MVVM & binding safety**: Keep business logic, persistence, and I/O out of code-behind (thin UI-only interaction code is fine). Do not expose WPF controls or `Brush`/`Visibility`/`Thickness` from ViewModels unless the repo explicitly does so. Preserve binding paths, modes, `UpdateSourceTrigger`, validation rules, and commands; verify bindings inside `Popup`/`ContextMenu` (which may not inherit `DataContext`).
- **Converters**: Stateless, deterministic, safe for `null`/`UnsetValue`, no side effects.
- **Virtualization & responsiveness**: Never wrap a `DataGrid`/`ListView`/large `ItemsControl` in an unconstrained outer `ScrollViewer`. Keep container recycling enabled where compatible. Avoid deep visual trees and unnecessary effects (blur, heavy shadows, continuous animations). Keep file/network/DB work off the UI thread.
- **Accessibility**: Visible keyboard focus, logical tab order (avoid positive `TabIndex`), `Label.Target` or `AutomationProperties.Name` for inputs and icon-only buttons, never convey meaning by color alone, and preserve contrast in normal/selected/disabled/error states.

## Verification

Use repository-documented commands first:

1. Build the affected project/solution (prefer checking warnings on changed UI projects).
2. Run relevant unit, ViewModel, and UI/STA tests.
3. Inspect XAML for resource-key typos, `TargetType` mismatches, hard-coded color duplicates, and accidental unrelated diffs.
4. When `wpf-visual-check` is installed or desktop/screenshot tooling is available, launch and visually inspect the actual rendered windows, dialogs, and states.

Always report verification honestly using these exact categories:
- `source-reviewed only`
- `build-verified`
- `test-verified`
- `runtime-smoke-tested`
- `visually inspected` (or `not performed (<reason>)`)

## Output Formats

- **audit**: Summary (`Screen`, `Assessment`, `Main usability risk`, `Main maintainability risk`), then findings grouped as **P0 (Functional/Accessibility/Broken UI)**, **P1 (High-Value UX/Polish)**, and **P2 (Optional)** with `path:line`, evidence, impact, and recommendation; plus good practices to keep, proposed order, and verification notes.
- **plan**: Objective, Confirmed Findings, Design Decisions, Files to Change (with bindings/behaviors to preserve), Files Not to Change, Verification, Completion Criteria.
- **create-screen / implement**: Implemented (visible & behavioral changes; for `create-screen`, note comparable screen followed, registrations, states, and reused resources), Changed Files, Behavior Preserved, Verification (all 5 categories as applicable), Remaining Risks.

## Prohibited Behavior

Do not:
- clone poor layout/ergonomics from older screens under the guise of "consistency"
- introduce a second MVVM, navigation, dialog, or UI framework casually
- add broad global styles to fix a single local issue
- mix `TargetType` (e.g., `TextBlock` style on `Label`) or leave hard-coded literal colors in Views
- remove focus visuals, commands, shortcuts, or accessibility names
- disable virtualization with an outer `ScrollViewer`
- leave raw exception details visible to end users
- claim runtime or visual verification that was not actually performed

## Attribution

This focused skill is an original adaptation informed by WPF Dev Pack by christian289, especially its guidance on XAML styles and templates, custom controls, ResourceDictionary organization, MVVM boundaries, binding safety, virtualization, and rendering performance.

Source repository:
https://github.com/christian289/dotnet-with-claudecode

WPF Dev Pack is distributed under the MIT License. This skill does not require the WPF Dev Pack repository or MCP servers at runtime.
