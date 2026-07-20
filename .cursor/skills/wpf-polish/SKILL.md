---
name: wpf-polish
description: Add, audit, design, implement, and verify WPF XAML screens and visual interaction improvements in an established WPF application, including windows, pages, dialogs, user controls, custom controls, settings screens, dense forms, data grids, and loading, empty, error, or success states. Use when creating a new screen within an existing WPF project, or when reviewing or editing WPF .xaml or UI-related .xaml.cs files for polish, consistency, accessibility, maintainability, or performance. Preserve existing MVVM, bindings, commands, validation, navigation, ResourceDictionary structure, and UI framework conventions. Do not use for WinUI, MAUI, Avalonia, web UI, or architecture-only work with no WPF UI impact.
---

# WPF Polish

Improve WPF visual quality and interaction clarity without breaking behavior, bindings, MVVM boundaries, theme structure, accessibility, or performance.

This skill is optimized for improving an existing WPF application. It is not a general project scaffolder and must not rewrite the application's architecture merely to match a preferred framework pattern.

## Applicability and Scope

Apply only the guidance relevant to the requested screen or UI change. Do not add unnecessary foundations, dependencies, abstractions, global styles, screens, or verification steps. Preserve the existing architecture and make the smallest coherent change that fulfills the request.

## Operating Modes

Infer the mode from the request.

### audit

Inspect the relevant UI and return prioritized findings without editing files.

Use when the user asks to:

- review, audit, assess, critique, or inspect a WPF screen
- identify visual, usability, accessibility, consistency, or performance problems
- recommend the next polish stage
- review a screenshot together with XAML

### plan

Inspect the implementation and propose a concrete, file-specific improvement plan without editing files.

Use when the user asks for:

- a polish plan
- an implementation brief
- phased P0, P1, or P2 changes
- a list of files and exact changes for another agent

### create-screen

Add a new Window, Page, UserControl, dialog, or major UI surface to an established WPF application while following its existing architecture and visual system.

Use when the user asks to:

- add a new screen to an existing WPF application
- create a new dialog, page, user control, or major workflow surface
- implement a screen from requirements or an implementation brief
- extend an existing navigation shell with a new destination

Before implementation:

1. Inspect the nearest comparable existing screen.
2. Identify the established:
   - View and ViewModel naming and folder conventions
   - View–ViewModel composition mechanism
   - dependency injection registration
   - navigation registration and parameter passing
   - dialog mechanism
   - validation approach
   - loading, empty, error, and success-state patterns
   - ResourceDictionary and design-token usage
   - localization, automation, and test conventions
3. Define the screen's primary user task.
4. Identify primary, secondary, cancel, and destructive actions.
5. Define applicable workflow states:
   - initial
   - loading
   - populated
   - empty
   - validation error
   - operation failure
   - cached or partial data
   - success
6. Reuse existing controls, styles, converters, behaviors, icons, and services before creating new ones.
7. Add only the files and registrations required by the new screen.
8. Implement one coherent vertical slice before optional refinements.

Do not use `create-screen` to establish an application's initial architecture. Use `wpf-app-design` skill when MVVM composition, DI, navigation, dialogs, or the design-system foundation are not yet established.

### implement

Apply focused UI improvements and verify them.

Use when the user asks to:

- polish, redesign, modernize, improve, or fix a WPF screen
- implement findings from a prior audit
- improve a dialog, settings screen, form, grid, navigation shell, or state screen

### verify

Review already-applied changes for regressions, consistency, bindings, accessibility, and build health.

## Priority Order

When goals conflict, use this order:

1. Preserve functional correctness and user data.
2. Preserve bindings, commands, validation, navigation, and MVVM boundaries.
3. Preserve existing project conventions and UI framework usage.
4. Improve usability, information hierarchy, and state clarity.
5. Improve visual consistency and polish.
6. Improve maintainability and performance.
7. Avoid broad refactors unrelated to the requested screen.

Do not trade correctness for visual novelty.

## Initial Inspection

Before proposing or applying changes:

1. Read applicable Cursor Project Rules, the nearest `AGENTS.md` if present, and repository instructions.
2. Identify the solution, target project, target framework, and WPF UI library.
3. Inspect the relevant View, ViewModel, code-behind, converters, behaviors, and tests.
4. Locate existing theme and resource files:
   - `App.xaml`
   - `Themes/Generic.xaml`
   - merged ResourceDictionaries
   - color, brush, typography, spacing, control, and icon resources
5. Identify existing conventions for:
   - MVVM framework and View–ViewModel wiring
   - commands and validation
   - dialogs and navigation
   - localization
   - icons
   - light, dark, or high-contrast themes
6. Search for reusable styles before introducing new values or controls.
7. Note bindings, element names, automation properties, command parameters, and event handlers that must remain intact.

Do not assume the application uses CommunityToolkit.Mvvm, Prism, WPF UI, MaterialDesignInXaml, Syncfusion, or any other library. Follow the project that exists.

## Scope Discipline

- Change only files needed for the requested UI improvement.
- Do not add a new UI framework or NuGet package unless explicitly requested or technically necessary.
- Do not replace existing controls solely because another library looks newer.
- Do not rewrite ViewModel composition, dependency injection, or navigation unless the UI task requires it.
- Do not change domain rules, persistence, API calls, or data models as part of cosmetic polish.
- Do not silently remove functionality, columns, commands, shortcuts, validation, or status information.
- Prefer incremental improvement over full-screen replacement.

## New Screen Implementation

When adding a screen to an established application:

- Treat the existing application as the design system and architecture specification.
- Find and follow the closest comparable screen.
- Preserve naming, folders, namespaces, View–ViewModel composition, DI registration, navigation, dialogs, validation, and test conventions.
- Do not introduce a second View–ViewModel wiring pattern, navigation framework, dialog framework, or visual framework.
- Define the primary task and applicable workflow states before laying out controls.
- Reuse existing design tokens, controls, styles, converters, behaviors, icons, and services.
- Keep presentation state and workflow orchestration in the ViewModel. Keep business rules, domain logic, and data access in the existing application, domain, or service layer.
- Include keyboard access, focus behavior, loading, empty, error, disabled, and validation behavior from the beginning where applicable.
- Register the screen through established composition and navigation mechanisms.
- Add or update tests using the project's existing conventions.
- Keep the first implementation focused on a complete vertical slice rather than disconnected visual scaffolding.

For `create-screen` mode, the implementation report must also identify:

- the comparable screen followed
- registrations added or changed
- new workflow states implemented
- reusable resources adopted or introduced

## Design Audit

Evaluate the screen using the following dimensions.

### 1. Information Hierarchy

- The screen has one clear purpose.
- The primary title, context, and primary action are easy to identify.
- Primary, secondary, and destructive actions are visually distinct.
- Related controls are grouped.
- Advanced or infrequent options do not compete with core tasks.
- Repeated cards, borders, or headings do not create unnecessary visual noise.
- Important status and errors appear near the affected task or control.

### 2. Layout Rhythm

- Use a small, consistent spacing scale.
- Prefer existing spacing tokens. If none exist, introduce a restrained scale such as 4, 8, 12, 16, 24, and 32 device-independent pixels.
- Align labels, inputs, buttons, headers, and grid columns.
- Avoid arbitrary one-off margins and padding.
- Avoid unnecessary nested `Grid`, `Border`, and `StackPanel` layers.
- Use `Grid` for structured forms and alignment.
- Use `StackPanel` only when one-dimensional measurement behavior is appropriate.
- Avoid placing a vertically growing item control inside an unconstrained outer `ScrollViewer`.

### 3. Density

Choose density based on the task.

- Dense business screens may remain compact.
- Do not convert every section into a large card.
- Preserve scanability for data-heavy work.
- Increase whitespace where it clarifies grouping, not merely to appear modern.
- Ensure touch-sized targets only when touch is a real requirement.
- Prefer efficient keyboard workflows for desktop business applications.

### 4. Typography

- Reuse existing font families and text styles.
- Define semantic roles such as window title, section title, body, caption, status, and numeric emphasis.
- Avoid many nearly identical font sizes.
- Avoid using bold for every label.
- Use weight, size, and spacing together to express hierarchy.
- Keep long explanatory text readable and appropriately wrapped.
- Align numeric values consistently and consider tabular numerals when supported.

### 5. Color and Surface

- Reuse semantic resources rather than hard-coded colors.
- Prefer names based on purpose:
  - `SurfaceBrush`
  - `SurfaceMutedBrush`
  - `TextPrimaryBrush`
  - `TextSecondaryBrush`
  - `BorderBrush`
  - `AccentBrush`
  - `DangerBrush`
  - `WarningBrush`
  - `SuccessBrush`
- Do not encode meaning by color alone.
- Maintain sufficient contrast in normal, disabled, selected, focused, and validation states.
- Avoid decorative gradients, shadows, glow, or transparency that reduce readability.
- Use borders and elevation sparingly.
- Respect light, dark, and high-contrast behavior already supported by the project.

### 6. Interaction States

For interactive controls, verify the relevant states:

- normal
- pointer over
- pressed
- keyboard focus
- disabled
- selected
- checked
- read-only
- validation error
- loading or busy

Focus must remain visible for keyboard users. Do not remove focus visuals without replacing them with an equally clear alternative.

### 7. Workflow States

A complete task surface should handle applicable states:

- initial
- loading
- populated
- empty
- no search results
- validation error
- operation failure
- partial or cached data
- success or completion
- permission or availability restriction

Each state should explain:

- what happened
- what data or operation is affected
- whether existing data is still valid
- the safest next action

Do not show raw exception text, stack traces, secrets, connection strings, or internal paths to end users.

### 8. Accessibility and Keyboard Use

- Preserve or add labels for inputs.
- Use `Label.Target` or suitable `AutomationProperties.Name` where needed.
- Preserve access keys and keyboard shortcuts.
- Ensure logical tab order.
- Avoid positive `TabIndex` unless the natural visual order cannot work.
- Provide a visible focus state.
- Ensure disabled and read-only states are distinguishable.
- Do not rely only on placeholder text as a label.
- Provide tooltips or accessible names for icon-only buttons.
- Use `IsDefault` and `IsCancel` appropriately in dialogs.
- Verify that Escape, Enter, arrow keys, and common control-specific keyboard behavior still work.
- Do not suppress standard WPF automation behavior without a reason.

## WPF Resource Rules

### Reuse Before Creating

Before adding a new brush, thickness, style, template, converter, or icon:

1. Search existing resources.
2. Reuse the nearest semantic resource.
3. Extend a shared resource only when the meaning is genuinely shared.
4. Keep screen-specific values local when they are not reusable.
5. Avoid duplicating equivalent values across pages.

### ResourceDictionary Organization

For application resources:

- Keep shared colors, brushes, typography, spacing, and control styles in appropriately named dictionaries.
- Merge dictionaries in a stable dependency order.
- Define named resources before styles that reference them.
- Prefer small cohesive dictionaries over one unstructured file.
- Do not split resources so aggressively that tracing a style becomes difficult.

For custom-control libraries:

- Use `Themes/Generic.xaml` as a merged-dictionary hub when the project already follows that structure.
- Place each substantial custom-control style or template in its own dictionary.
- Keep shared colors and brushes separate from control templates.
- Do not move ordinary application page styles into `Generic.xaml`.

### StaticResource and DynamicResource

- Prefer `StaticResource` for resources fixed at load time.
- Use `DynamicResource` only when runtime replacement, theme switching, or later dictionary resolution requires it.
- Do not convert all resources to `DynamicResource` as a precaution.
- Inside a `ControlTemplate`, use `TemplateBinding` for straightforward one-way forwarding from the templated parent.
- Use a full `Binding` with `RelativeSource TemplatedParent` only when conversion, multi-binding, fallback behavior, or two-way behavior is required.

## Choosing the WPF Mechanism

Use the least complex mechanism that satisfies the requirement.

### Style

Use a `Style` when changing:

- default property values
- spacing
- typography
- brushes
- alignment
- simple property-triggered appearance

### DataTemplate

Use a `DataTemplate` when changing how a data item is displayed.

Do not create a new control merely to render a model or ViewModel differently.

### ControlTemplate

Use a `ControlTemplate` when the visual tree of an existing control must change while preserving the control's behavior and contract.

A template should:

- forward public properties
- include a `ContentPresenter` or `ItemsPresenter` where applicable
- preserve keyboard, focus, validation, and automation behavior
- use named parts only when code requires them
- express visual states with triggers or `VisualStateManager`
- avoid unnecessary visual-tree depth

### UserControl

Use a `UserControl` for an application-specific composition of existing controls when:

- the component is not intended for broad theming
- fixed internal composition is acceptable
- rapid reuse within the same application is the main goal

Do not use a `UserControl` as a substitute for a reusable themeable control.

### CustomControl

Create or modify a custom control only when reusable behavior, themeability, template replacement, or a distinct control contract is required.

When working with a custom control:

- inherit from the nearest suitable WPF control class
- choose `Control`, `ContentControl`, `ItemsControl`, or an existing derived control deliberately
- set `DefaultStyleKeyProperty` when required
- expose styleable values through dependency properties
- use appropriate dependency-property metadata
- declare template parts and visual states when code depends on them
- call `base.OnApplyTemplate()`
- detach handlers from old template parts before attaching to new ones
- tolerate missing optional template parts
- keep visual-state names consistent between C# and XAML
- register the default style in the project's existing theme structure

Do not create a dependency property for a value that is purely internal and does not require styling, binding, animation, inheritance, or metadata behavior.

## MVVM and Binding Preservation

### Preserve the Existing MVVM Path

- Follow the project's current View–ViewModel composition mechanism.
- Do not introduce a second composition mechanism.
- Do not add `DataContext = new ViewModel()` or inline XAML ViewModel construction when the project uses dependency injection, implicit DataTemplates, navigation registration, or another established pattern.
- Do not replace the project's framework merely to align with this skill.
- Keep business logic, data access, and workflow orchestration out of code-behind.
- UI-only code-behind is acceptable when it is tightly coupled to view behavior and a command or behavior would add unnecessary complexity.

### ViewModel Boundaries

- Do not expose `Brush`, `Visibility`, `Thickness`, `ImageSource`, `Window`, or controls from ViewModels unless the existing architecture explicitly adopts that compromise.
- Prefer domain and BCL types in ViewModels.
- Map UI appearance with styles, triggers, templates, or converters.
- Use dialog, clipboard, file-picker, and navigation abstractions already present in the project.

### Binding Safety

When editing XAML:

- preserve binding paths, modes, update triggers, validation rules, fallback values, target-null values, and command parameters unless the change is intentional
- preserve `ElementName`, `RelativeSource`, and ancestor bindings
- do not change `OneWay` to `TwoWay` without confirming source setters and expected behavior
- do not replace a command with a click handler
- avoid binding to unstable visual-tree ancestors when a clearer source exists
- verify bindings inside `ContextMenu`, `Popup`, behaviors, and non-visual collections because they may not inherit `DataContext`
- use the project's existing binding-proxy pattern when required
- avoid creating a new converter when a trigger, `StringFormat`, `TargetNullValue`, or existing converter is sufficient

### Converter Rules

Converters should:

- be stateless and deterministic
- have no service or ViewModel side effects
- handle `null` and `DependencyProperty.UnsetValue`
- return a safe fallback or `DependencyProperty.UnsetValue`
- throw for unsupported `ConvertBack` only when the binding is not two-way
- reuse the project's converter registration pattern

Do not force a MarkupExtension-based converter pattern into a project that already uses shared converter resources consistently.

## Control and Screen Guidance

### Forms and Settings

- Align labels and editors.
- Keep help text near the relevant field.
- Mark required fields consistently.
- Show validation near the field and provide a useful summary only when needed.
- Group settings by user task rather than implementation subsystem.
- Keep destructive or irreversible actions separate.
- Avoid hiding essential settings behind hover-only affordances.
- Preserve efficient keyboard movement.

### Dialogs

- Use a clear title and one primary decision.
- Put primary, secondary, cancel, and destructive actions in a consistent order.
- Set `IsDefault` and `IsCancel` appropriately.
- Prevent accidental destructive defaults.
- Keep the dialog compact enough to understand without scrolling when practical.
- Return focus sensibly after closing nested dialogs or popups.

### Navigation Shells

- Clearly distinguish selected, hover, focus, and disabled items.
- Keep navigation labels stable and concise.
- Do not use color alone for selection.
- Preserve back, forward, refresh, and deep-link behavior where present.
- Avoid changing navigation structure as part of surface polish unless explicitly requested.

### DataGrid and Dense Data Views

- Preserve virtualization.
- Avoid wrapping a `DataGrid`, `ListView`, or large `ItemsControl` in an unconstrained `ScrollViewer`.
- Use recycling virtualization for large collections where compatible with the control and project.
- Keep headers, sort indicators, selection, current cell, keyboard focus, validation, and read-only states visible.
- Align text, dates, durations, counts, and currency appropriately.
- Use consistent number and date formats.
- Freeze identity or context columns only when it improves horizontal scanning.
- Keep row height dense but readable.
- Avoid placing several interactive controls in every row without a clear workflow need.
- Show totals and summaries with stronger separation than ordinary rows.
- Do not sacrifice copy, selection, sorting, resizing, or keyboard navigation for styling.

### Loading, Empty, and Error States

- Keep the layout stable while state changes.
- Prefer a progress indicator plus a specific action label over a generic spinner.
- Empty states should distinguish:
  - no data exists
  - filters removed all results
  - data could not be loaded
- Failure states should identify the failed operation and provide the safest relevant retry or recovery action.
- When cached or stale data remains visible, state that clearly.
- Do not present every failure as a full-screen fatal error.

## Visual Effects and Animation

- Use motion to communicate state, continuity, or feedback.
- Keep durations short and restrained.
- Respect system animation settings where the project supports them.
- Avoid continuous decorative animation.
- Avoid animating layout-heavy properties when opacity or transforms can communicate the same effect.
- Do not add blur, drop shadow, bitmap cache, or transparency without considering rendering cost and text clarity.
- Avoid creating brushes, pens, geometries, or storyboards repeatedly during rendering.

## Performance Guardrails

- Preserve UI virtualization for large item collections.
- Prefer container recycling when supported.
- Do not disable virtualization accidentally through an outer `ScrollViewer` or unconstrained measurement.
- Avoid excessive visual-tree depth.
- Avoid repeated `DynamicResource` where static lookup is sufficient.
- Freeze programmatically created immutable `Freezable` objects when safe.
- Do not create brushes, pens, or geometries inside a high-frequency `OnRender` loop.
- Batch visual invalidation rather than calling `InvalidateVisual()` repeatedly in a loop.
- Use `DrawingContext` or `DrawingVisual` only for genuinely high-volume custom rendering, not normal form layout.
- Use `BitmapCache` only after measuring a suitable mostly-static visual.
- Keep synchronous file, network, database, and expensive computation work off the UI thread.
- Marshal only the minimal UI update through the Dispatcher.
- Measure before broad performance refactoring.

## Create-Screen Workflow

For `create-screen` mode:

1. Inspect the application shell, nearest comparable View, its ViewModel, registrations, resources, and tests.
2. Record conventions and behavior contracts that must be followed.
3. Define the primary user task, information hierarchy, actions, fields, and applicable states.
4. Create the smallest required View, ViewModel, registrations, and tests.
5. Reuse existing resources and controls before adding new shared resources.
6. Implement loading, populated, empty, validation, failure, disabled, and success states as applicable.
7. Establish initial focus, tab order, default and cancel actions, and accessible names.
8. Build and run relevant tests.
9. Launch and smoke-test navigation, state transitions, focus, and resizing when the environment supports WPF.
10. Review the diff for duplicate resources, inconsistent composition, and unrelated changes.

## Implementation Workflow

For `implement` mode:

1. Establish the current visual system and behavior contract.
2. Record the bindings, commands, states, automation properties, and navigation behavior that must remain.
3. Identify the smallest coherent improvement set.
4. Reuse or introduce semantic tokens before adding repeated literal values.
5. Improve hierarchy and layout before decorative details.
6. Update shared styles only when multiple surfaces genuinely need the change.
7. Keep screen-specific styling local when it should not affect the whole application.
8. Cover focus, disabled, selected, read-only, validation, loading, empty, and error states as applicable.
9. Build the affected solution or project.
10. Run relevant tests and UI smoke checks available in the repository.
11. Search changed XAML for accidental hard-coded duplicates and broken resource keys.
12. Review the diff for unrelated changes.

Do not claim visual verification from source inspection alone. State whether the result was:

- source-reviewed only
- build-verified
- test-verified
- runtime-smoke-tested
- visually inspected from a screenshot or running application

## Verification

Use repository-documented commands first.

At minimum, when the environment supports it:

1. Build the affected solution or project.
2. Run relevant unit or UI tests.
3. Check compiler warnings introduced by the change.
4. Inspect output for XAML parse errors and resource-resolution failures.
5. Check runtime binding errors when the application can be launched.
6. Exercise keyboard navigation and major workflow states.
7. Verify light, dark, high-contrast, DPI, or localization variants only when the project supports them or the request requires them.

WPF runtime verification may require Windows. If the current environment cannot run the application, report that limitation and do not imply that runtime visuals were verified.

## Audit Output Format

Use this format for `audit` mode:

## WPF UI Audit

### Summary

- Screen or scope:
- Overall assessment:
- Main usability risk:
- Main maintainability risk:

### P0 — Functional or Accessibility Defects

1. **Finding title** — `path/to/file.xaml:line`
   - Evidence:
   - User impact:
   - Recommended correction:

### P1 — High-Value Polish

1. **Finding title** — `path/to/file.xaml:line`
   - Evidence:
   - User impact:
   - Recommended correction:

### P2 — Optional Refinement

1. **Finding title** — `path/to/file.xaml:line`
   - Evidence:
   - Benefit:
   - Recommended correction:

### Good Practices Already Present

- Preserve these choices.

### Proposed Implementation Order

1. First coherent change set.
2. Second coherent change set.
3. Optional final refinement.

### Verification Notes

- What was inspected:
- What could not be verified:

Do not create findings merely to fill every priority level.

## Plan Output Format

Use this format for `plan` mode:

# WPF Polish Implementation Brief

## Objective

State the observable improvement and the boundaries.

## Confirmed Findings

List evidence with file and line references.

## Design Decisions

State hierarchy, layout, style, state, accessibility, and WPF implementation decisions.

## Files to Change

For each file:

- purpose
- exact changes
- bindings, commands, and behaviors to preserve

## Files Not to Change

Identify related files deliberately excluded from scope.

## Verification

List build, tests, runtime checks, keyboard checks, and supported theme or DPI checks.

## Completion Criteria

Use observable, testable conditions.

## Implementation Report Format

After editing, report:

## Implemented

- concise description of the visible and interaction changes

## Changed Files

- `path` — purpose of change

## Behavior Preserved

- bindings
- commands
- validation
- navigation
- accessibility or keyboard behavior

## Verification

- build:
- tests:
- runtime:
- visual inspection:

## Remaining Risks or Follow-Up

Only include actual remaining items.

## Prohibited Behavior

Do not:

- redesign a screen without first inspecting its bindings and workflow
- introduce a second MVVM composition path
- add broad global styles for a single local problem
- duplicate shared brush, spacing, typography, icon, or converter resources
- hard-code theme colors throughout a View
- remove focus visuals
- rely only on color for status or selection
- replace commands with event handlers
- move business logic into code-behind
- create a custom control when a Style, DataTemplate, ControlTemplate, or UserControl is sufficient
- put ordinary application-page styles into `Themes/Generic.xaml`
- disable virtualization through nested scrolling
- show raw exception details to users
- add decorative animation or effects without a usability purpose
- modify unrelated architecture or domain behavior
- claim runtime or visual verification that was not performed

## Completion Standard

A polished result or newly added screen must be:

- functionally unchanged except for requested behavior
- visually coherent with the existing application
- clear in normal and exceptional states
- keyboard usable
- accessible within the project's practical scope
- maintainable through shared semantic resources
- consistent with WPF templating, binding, and resource rules
- buildable and verified to the extent supported by the environment

## Attribution

This focused skill is an original adaptation informed by WPF Dev Pack by christian289, especially its guidance on XAML styles and templates, custom controls, ResourceDictionary organization, MVVM boundaries, binding safety, virtualization, and rendering performance.

Source repository:
https://github.com/christian289/dotnet-with-claudecode

WPF Dev Pack is distributed under the MIT License. This skill does not require the WPF Dev Pack repository or MCP servers at runtime.
