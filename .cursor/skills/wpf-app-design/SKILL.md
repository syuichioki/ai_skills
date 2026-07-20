---
name: wpf-app-design
description: Design, scaffold, or assess the foundation of a new WPF application, or a major foundational WPF architecture change. Use for solution and project structure, target framework decisions, MVVM composition, dependency injection, application lifecycle, shell and navigation, dialogs, configuration, logging, exception handling, ResourceDictionary and design-token foundations, accessibility, localization, testing, packaging, and the first representative vertical slice. Preserve established architecture when used in an existing application. Do not use for ordinary screen additions or visual polish after the application foundation exists; use wpf-polish for those tasks.
---

# WPF App Design

Design a coherent WPF application foundation before multiplying screens and patterns. Produce the smallest architecture that supports the application's actual scale, lifecycle, maintainability, deployment, and user experience requirements.

This skill covers the initial WPF application foundation. It does not replace domain analysis, database design, API design, or security review.

## Applicability and Scope

Apply only the sections relevant to the requested foundation work. Do not add dependency injection, hosting, navigation, dialogs, logging, packaging, tests, abstractions, or other foundations unless the requirements, project scale, or existing architecture justify them. Do not add unrelated screens or verification steps merely because this skill describes them.

## Operating Modes

Infer the mode from the request.

### assess

Inspect an existing or partially created WPF solution and identify missing, conflicting, or premature foundational decisions without editing files.

Use when the user asks whether a WPF foundation, architecture, or project structure is sound.

### plan

Create a file-specific application-foundation plan or implementation brief without editing files.

Use when the user asks for architecture, project layout, technology choices, staged implementation, or a handoff brief.

### scaffold

Create or revise the WPF application foundation and implement one representative vertical slice.

Use when the user asks to create a new WPF application, establish the initial structure, or implement agreed foundational architecture.

### verify

Review an implemented foundation for architectural consistency, build health, lifecycle correctness, testability, and readiness for additional screens.

## Priority Order

When goals conflict, use this order:

1. Functional correctness, user data, and safe lifecycle behavior.
2. Explicit requirements and deployment constraints.
3. Simplicity appropriate to the application's scale.
4. Consistent View–ViewModel composition and dependency direction.
5. Maintainable UI resources and reusable conventions.
6. Accessibility, keyboard use, performance, and testability.
7. Optional framework convenience and visual novelty.

Do not build an enterprise framework for a small utility. Do not build an unstructured prototype for an application expected to grow.

## Initial Discovery

Before making foundational changes:

1. Read applicable Cursor Project Rules, the nearest `AGENTS.md` if present, repository documentation, existing solution files, and build instructions.
2. Identify whether the task is truly greenfield, partially scaffolded, or an architectural change to an established application.
3. Determine or infer:
   - application purpose and primary users
   - expected screen and workflow count
   - data source and offline requirements
   - target Windows environments
   - deployment, update, and installation constraints
   - startup, shutdown, and single-instance requirements
   - authentication and authorization boundaries
   - localization, accessibility, DPI, and theme requirements
   - performance and data-volume expectations
   - testing and support expectations
4. Inspect existing organization-wide or repository-wide conventions that should be reused.
5. Record material assumptions when requirements are absent.

For an existing application, preserve compatible architecture. Do not interpret this skill as permission to replace working patterns.

## Decision Discipline

For each meaningful architectural choice:

- state the problem being solved
- list the simplest viable options
- choose based on project requirements rather than popularity
- note maintenance, licensing, deployment, and migration consequences
- avoid adding a dependency when standard WPF is sufficient
- avoid writing a custom framework when a small established library materially reduces risk

Prefer reversible choices early. Validate the foundation with one representative screen before scaling it across the application.

## Target Framework and Project Shape

- Use an SDK-style WPF project supported by the repository's toolchain.
- Prefer a currently supported .NET release permitted by organizational and dependency constraints.
- Pin versions deliberately according to repository policy; do not silently upgrade unrelated packages.
- Set nullable reference types and implicit usings according to project conventions.
- Decide platform target only when native dependencies, deployment, or memory requirements justify it.
- Keep project count proportional to application complexity.

A small application may need only:

- one WPF application project
- one test project

A larger application may separate:

- presentation/application shell
- application or use-case layer
- domain model
- infrastructure and integration
- shared UI control library, only when genuine cross-application reuse exists
- unit and integration tests

Do not split projects only to mimic a diagram. Each project boundary must have a clear dependency and ownership reason.

## Recommended Dependency Direction

When layered separation is warranted:

- presentation depends on application contracts and domain types
- infrastructure implements application-facing contracts
- domain does not depend on WPF
- ViewModels avoid direct dependency on Views, `Window`, or controls
- composition occurs at the application entry point

Do not expose presentation concerns through domain or application services.

## Application Startup and Lifecycle

Choose one clear startup and composition path.

Possible approaches include:

- direct `Application` startup for a small application
- a host-based startup when the application materially benefits from dependency injection, configuration, logging, service lifetimes, or hosted services

When a host is used:

- build and start it once during application startup
- resolve the shell through the container
- stop and dispose it during application shutdown
- avoid a static service locator
- define service lifetimes intentionally
- keep UI objects on the UI thread

Also decide applicable lifecycle behavior:

- startup validation and migration
- splash or loading experience
- unhandled UI-thread exception policy
- background-task exception handling
- graceful cancellation and shutdown
- session or window-state restoration
- single-instance behavior and activation
- tray residency

Do not swallow unhandled exceptions merely to keep the process alive. Log safely, present an appropriate user message, and fail or recover deliberately.

## MVVM Composition

Choose and document one View–ViewModel composition mechanism, such as:

- constructor injection of ViewModels into Views
- navigation or dialog services resolving ViewModels and Views
- DataTemplates mapping ViewModel types to Views
- a framework-specific mechanism already selected for the project

Rules:

- do not mix multiple composition mechanisms without a clear reason
- avoid `DataContext = new ...` when dependency injection or navigation owns composition
- do not construct Views from ViewModels
- keep commands and presentation state in ViewModels
- keep business rules and persistence in application or domain services
- permit narrowly scoped view behavior in code-behind when it is inherently visual
- use testable abstractions for dialogs, clipboard, file pickers, browser launch, notifications, and navigation when those operations affect workflows

Select an MVVM library only when it materially reduces boilerplate or establishes conventions needed by the project. Do not add one solely because WPF applications commonly use it.

## Shell and Navigation

Decide whether the application needs:

- one main window with replaceable content
- multiple top-level windows
- document or tab navigation
- wizard flow
- modal and modeless dialogs
- tray-first interaction

Navigation should:

- have one ownership model
- preserve back, forward, refresh, and deep-link semantics when required
- keep ViewModels independent of concrete Views
- support parameter passing without global mutable state
- define lifetime and disposal of navigated ViewModels
- prevent duplicate or stale screens where relevant
- provide clear loading, failure, and permission states

Do not introduce a navigation framework for a two-dialog utility. Do not hand-roll scattered navigation when many workflows require consistent history and lifetime management.

## Dialogs and User Interaction Services

Establish one dialog pattern for:

- confirmation
- validation or correction
- file and folder selection
- error and warning presentation
- progress and cancellation
- application-specific modal content

Rules:

- ViewModels should request a user decision through an abstraction when the decision is workflow logic
- Views may own purely visual popup behavior
- destructive confirmation must be explicit
- dialogs should set default and cancel behavior safely
- raw exception details, secrets, connection strings, and internal paths must not be shown to end users
- owner and focus restoration behavior must be consistent

## Configuration, Secrets, and Settings

Separate:

- build-time defaults
- machine-wide configuration
- user preferences
- environment-specific endpoints
- credentials and secrets

Rules:

- never commit secrets
- do not store credentials in ordinary user settings without an approved secure-storage mechanism
- validate configuration at startup or first use
- provide actionable, non-sensitive error messages
- version persisted settings when schema changes are plausible
- use atomic writes or safe replacement for important local state
- define migration and reset behavior

## Logging and Diagnostics

Establish structured, supportable diagnostics appropriate to application scale.

- log startup, shutdown, major operations, failures, and recovery paths
- include correlation or operation context where useful
- do not log passwords, tokens, personal data, or sensitive payloads
- separate developer diagnostics from user-facing messages
- define log location, retention, and access expectations
- avoid excessive UI-event logging
- make failure reports actionable without requiring raw stack traces on screen

## ResourceDictionary and Design-System Foundation

Create a small semantic design system before implementing many screens.

Recommended resource categories:

- colors
- brushes
- typography
- spacing and sizing
- control styles
- icons
- screen- or feature-specific resources

Rules:

- name resources by semantic purpose rather than literal appearance
- define shared values once
- keep colors separate from brushes where theme replacement is expected
- use a restrained spacing and typography scale
- establish primary, secondary, destructive, disabled, focus, selection, validation, success, warning, and error states
- choose `StaticResource` by default and `DynamicResource` only for runtime replacement or theme behavior
- do not put ordinary application screen styles into `Themes/Generic.xaml`
- use `Generic.xaml` for themeable custom controls when appropriate
- keep merged-dictionary ordering explicit and stable

The initial design system should be demonstrated on one representative screen, not only declared in unused dictionaries.

## UI Library Selection

First decide whether standard WPF controls and local styles are sufficient.

Evaluate a third-party UI library only when it provides material value such as:

- a needed complex control
- consistent modern theming
- accessibility or virtualization behavior difficult to reproduce safely
- support and maintenance required by the organization

Evaluate:

- license and redistribution terms
- long-term maintenance and release cadence
- supported .NET and Windows versions
- accessibility and keyboard behavior
- styling and theme integration
- package size and transitive dependencies
- migration and vendor-lock-in cost
- whether only a small subset of controls is actually needed

Do not mix multiple visual frameworks without a deliberate integration plan.

## First Representative Vertical Slice

Before creating many screens, implement one realistic end-to-end slice containing applicable elements:

- shell or navigation entry
- View and ViewModel composition
- service call or representative data source
- loading state
- populated state
- empty state
- validation
- operation failure and retry
- cancellation where useful
- logging
- keyboard and focus behavior
- tests

Choose a screen representative of normal application complexity, not a trivial welcome page.

Use the result to validate naming, folders, DI registration, navigation, resources, error handling, and tests. Revise conventions before copying them across the application.

After the foundation and representative slice are established, use `wpf-polish` skill for routine screen addition and UI refinement.

## Accessibility, Keyboard, DPI, and Localization

Define baseline expectations at foundation time:

- visible keyboard focus
- logical tab order
- labels or accessible names for inputs and icon-only buttons
- appropriate access keys and shortcuts
- no status conveyed only through color
- high-contrast compatibility when required
- layout that tolerates DPI scaling and longer localized strings
- culture-aware number, date, time, and currency formatting
- resource-based user-facing text when localization is in scope
- no fixed layout assumptions that clip common text expansion

Do not postpone foundational accessibility decisions until every screen already exists.

## Threading, Async Work, and Cancellation

- keep blocking I/O and expensive work off the UI thread
- expose busy state and cancellation when operations are perceptibly long
- marshal only minimal UI updates through the Dispatcher
- prevent duplicate operation execution where harmful
- make command availability reflect operation state
- define shutdown behavior for active tasks
- avoid `async void` except event handlers or framework-required callbacks
- observe background-task exceptions

## Data Volume and Rendering Foundation

For data-heavy applications:

- choose controls that preserve virtualization
- define paging, incremental loading, or filtering when data volume requires it
- avoid unconstrained outer scrolling around virtualized item controls
- keep expensive formatting and converters out of high-frequency paths
- use collection synchronization and UI-thread updates safely
- measure before adding custom rendering or caching complexity

## Testing Strategy

Establish tests proportional to risk:

- ViewModel and command unit tests
- application-service tests
- configuration and settings migration tests
- navigation and dialog contract tests where valuable
- integration tests for data or service boundaries
- UI automation or smoke tests for critical workflows when the environment supports them

Keep domain and application logic testable without constructing WPF controls.

For the representative slice, test at least:

- successful loading or operation
- empty result
- validation failure
- service failure
- command enablement and cancellation where applicable

## Packaging, Deployment, and Update Boundaries

Capture deployment constraints before choosing features that affect packaging.

Consider:

- framework-dependent versus self-contained deployment
- installer or package technology
- per-user versus per-machine installation
- code signing requirements
- native dependencies and architecture
- settings and data locations
- update mechanism and rollback expectations
- offline or restricted-network environments
- prerequisite installation and enterprise software distribution

Do not implement an updater or installer without explicit requirements, but avoid architectural choices that conflict with known deployment constraints.

## Security Boundaries

This skill does not replace a security review. At minimum:

- do not embed secrets in source, XAML, settings, or logs
- validate and encode data at external boundaries
- use least privilege for files, registry, network, and process launch
- avoid executing arbitrary user-controlled commands or paths
- confirm update, plugin, and package trust requirements
- keep authentication and authorization decisions outside presentation-only logic

## Scaffold Workflow

For `scaffold` mode:

1. Confirm or record assumptions and constraints.
2. Select the smallest viable project structure.
3. Establish one application startup and composition path.
4. Establish MVVM, navigation, dialogs, configuration, logging, and exception boundaries as required.
5. Create semantic resource dictionaries and baseline control styles.
6. Implement the shell and one representative vertical slice.
7. Add tests for the slice and foundation services.
8. Build and run the affected solution where the environment supports WPF.
9. Review the structure before adding more screens.
10. Document conventions in Cursor Project Rules, `AGENTS.md`, or repository documentation.

## Verification

Use repository-documented commands first.

Verify as applicable:

1. Solution restore and build.
2. Unit and integration tests.
3. Startup and clean shutdown.
4. Dependency injection resolution and service lifetimes.
5. Navigation and dialog ownership.
6. Configuration validation and safe error behavior.
7. Logging without sensitive data.
8. Loading, populated, empty, validation, failure, and cancellation states in the representative slice.
9. Keyboard navigation and visible focus.
10. Supported DPI, theme, high-contrast, and localization behavior.
11. Packaging or publish output when requested.

WPF runtime verification normally requires Windows. Distinguish source review, build verification, tests, runtime smoke testing, and visual inspection.

## Assessment Output Format

Use this format for `assess` mode:

# WPF Application Foundation Assessment

## Summary

- Application scope:
- Current foundation:
- Readiness for additional screens:
- Main architectural risk:

## P0 — Correctness or Lifecycle Defects

1. **Finding** — `path:line`
   - Evidence:
   - Impact:
   - Recommendation:

## P1 — Foundational Gaps

1. **Finding** — `path:line`
   - Evidence:
   - Impact:
   - Recommendation:

## P2 — Optional Improvements

1. **Finding** — `path:line`
   - Benefit:
   - Recommendation:

## Good Foundations Already Present

- Preserve these choices.

## Recommended Implementation Order

1. First coherent foundation change.
2. Representative vertical slice.
3. Optional refinements.

Do not create findings merely to fill every priority level.

## Plan Output Format

Use this format for `plan` mode:

# WPF Application Foundation Brief

## Objective

State the application outcome and boundaries.

## Constraints and Assumptions

List confirmed constraints and explicit assumptions.

## Architecture Decisions

For each decision, state the choice, rationale, alternatives rejected, and consequences.

## Project and Folder Structure

Show the proposed structure and dependency direction.

## Application Lifecycle

Describe startup, composition, shutdown, exception, and background-task behavior.

## UI Foundation

Describe shell, navigation, dialogs, design tokens, resources, accessibility, and representative screen.

## Files to Create or Change

For each file:

- purpose
- exact responsibility
- dependencies and registrations

## Verification

List build, tests, runtime checks, keyboard checks, and deployment checks.

## Completion Criteria

Use observable, testable conditions.

## Implementation Report Format

After editing, report:

## Implemented

- application foundation and representative slice created or changed

## Architecture Decisions Applied

- concise decisions and rationale

## Changed Files

- `path` — purpose

## Verification

- restore/build:
- tests:
- startup/shutdown:
- runtime:
- visual inspection:
- publish/package, if requested:

## Ready for Screen Development

State whether `wpf-polish` skill in `create-screen` mode can now be used consistently and list any remaining foundation gaps.

## Prohibited Behavior

Do not:

- introduce multiple MVVM, DI, navigation, or dialog patterns without a clear requirement
- use a service locator as the default composition approach
- construct Views from ViewModels
- put business logic or data access in code-behind
- add many projects, packages, or abstractions without concrete value
- add a UI framework solely for appearance
- mix visual frameworks casually
- commit secrets or expose them in logs or error messages
- create many screens before validating one representative vertical slice
- claim runtime, visual, packaging, or deployment verification that was not performed

## Completion Standard

A sound WPF application foundation must be:

- appropriate to the application's actual scale
- built around one clear startup and composition path
- consistent in MVVM, DI, navigation, dialogs, resources, and error handling
- testable without constructing unnecessary WPF objects
- accessible and keyboard-aware from the start
- safe for async work, shutdown, settings, logs, and user data
- validated by one representative vertical slice
- ready for routine screen addition through `wpf-polish` skill

## Attribution

This focused skill is an original adaptation informed by WPF Dev Pack by christian289, particularly its guidance on WPF architecture, MVVM, dependency injection, navigation, XAML resources, custom controls, performance, testing, and deployment.

Source repository:
https://github.com/christian289/dotnet-with-claudecode

WPF Dev Pack is distributed under the MIT License. This skill does not require the WPF Dev Pack repository or MCP servers at runtime.
