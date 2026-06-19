# Janus Roadmap

Janus should become the native, local-first, trust-aware text expansion workspace for macOS power users.

This roadmap is a builder reference. It translates competitor research into a phased implementation guide for a robust text expansion app while preserving Janus's current identity: native macOS, local-first storage, explicit trust, provenance-aware imports, safe expansion, and core semantics in `JanusCore` before UI or runtime behavior in `JanusApp`.

## Product Principles

- Native macOS first: prioritize reliable global expansion, menu bar workflows, keyboard-driven UI, system permissions, and focused app awareness over broad cross-platform reach.
- Local-first by default: libraries, usage insights, package metadata, and diagnostics should work without a hosted service.
- Explicit trust: imported packages, remote changes, dynamic content, and action snippets must never become executable silently.
- Provenance-aware libraries: snippets should retain source, package, owner, version, and trust metadata when they come from imports or shared channels.
- Deterministic expansion: plain snippets and approved macros should produce predictable output. AI and scripts should be optional, visible, and reviewable.
- Safe automation: higher-risk capabilities such as shell, JavaScript, AppleScript, network access, file access, and key events must be capability-scoped.
- Diagnosable behavior: users should be able to understand why an expansion did or did not happen.

## Current Foundation

Janus already has enough structure to build from rather than restart:

- `JanusCore` defines the library model, snippets, triggers, app scopes, trust states, insertion modes, package records, action definitions, focused app metadata, and document encoding.
- `CompiledSnippetMatcher` handles trusted snippets, trigger prefixing, exact and regex triggers, word boundaries, cursor hints, and app-scope checks.
- `ConflictDetector` reports duplicate trigger collisions, invalid tag colors, and best-effort shortcut warnings.
- `ActionExecutionService` validates that action snippets require explicit trust before execution, but it does not execute actions yet.
- `EspansoImporter` and the app import flow support Espanso YAML, package folders, Git package sources, Espanso Hub packages, package metadata, warnings, provenance, and `packageReviewRequired` trust.
- `ExpansionService` monitors global keyboard input, tracks permission state, matches triggers, deletes typed triggers, pastes expansions, restores the pasteboard, and reports current monitor status.
- Settings already cover expansion enablement, rich paste preference, GitHub remote configuration, package action trust, appearance, and package management.
- GitHub sync has a planning foundation for item-level upload, download, unchanged, and conflict decisions.

## P0: Core Reliability And Trust Polish

P0 makes Janus dependable for everyday expansion and review. These features turn existing foundations into user-facing workflows.

### Expansion Diagnostics Console

Goal: make expansion failures understandable without digging through code or logs.

Implementation direction:

- Add a diagnostics surface in `JanusApp` fed by typed diagnostic records from `JanusCore` or a small shared service.
- Track permission state, monitor source, focused app, last attempted trigger, matcher result, trust denial, app-scope miss, pasteboard restore status, and expansion latency.
- Keep captured keystrokes redacted by default. Diagnostics should explain behavior without storing sensitive typed content.

Acceptance criteria:

- A user can see whether Accessibility, Input Monitoring, and Post Events are granted.
- A failed expansion shows a concrete reason such as no match, disabled expansion, untrusted snippet, app-scope mismatch, conflict, action execution disabled, or paste failure.
- The console distinguishes CGEvent tap monitoring from fallback monitoring.
- Diagnostics can be cleared without changing the snippet library.

### Conflict Resolution Workflow

Goal: make trigger conflicts visible and fixable before they create surprising expansions.

Implementation direction:

- Promote `ConflictDetector` output into a dedicated conflict view.
- Group conflicts by duplicate triggers, regex overlaps where feasible, app-scope collisions, package conflicts, and shortcut-like triggers.
- Offer safe fixes such as prefix changes, trigger rename, disabling one snippet, scoping one snippet to an app, or keeping local trusted snippets ahead of untrusted imports.

Acceptance criteria:

- Users can jump from a conflict to each affected snippet.
- Imported package conflicts clearly show local versus package provenance.
- The UI never auto-resolves conflicts that would change trust or execution behavior.

### App-Scope Editor

Goal: make app-aware expansion usable and predictable.

Implementation direction:

- Add editor controls for bundle identifier, process name match, optional window title match, and enabled/disabled scope behavior.
- Let users capture the current focused app as a scope rule.
- Show app-scope effects in preview and diagnostics.

Acceptance criteria:

- A snippet can be limited to a specific app without hand-editing model data.
- Users can disable expansion in a particular app while allowing it elsewhere.
- A mismatch appears in diagnostics when a snippet trigger is typed in the wrong app.

### Quick Insert Palette

Goal: let users insert snippets they do not remember by trigger.

Implementation direction:

- Add a global hotkey palette for searching by title, trigger, tag, body text, folder, package, and provenance.
- Show preview, trust state, insertion mode, package source, and app-scope hints.
- Insert selected snippets intentionally without relying on typed triggers.

Acceptance criteria:

- Rare or long-form snippets can be found and inserted without memorizing abbreviations.
- Action or untrusted snippets cannot execute from the palette without explicit review.
- The palette works with imported packages and local snippets.

### Snippet Test Harness

Goal: let users verify complex snippets before enabling them globally.

Implementation direction:

- Add a preview/test panel that can simulate current app, trigger input, form values, date/time, clipboard text, selected text, trust state, and paste mode.
- Run the same core rendering pipeline the expansion runtime will use.

Acceptance criteria:

- A user can test a snippet without typing in another app.
- Mocked clipboard, selection, and date values are visible and resettable.
- The preview reports trust and action restrictions instead of silently skipping them.

### Package Update Diffing

Goal: complete the provenance and trust story for imported packages.

Implementation direction:

- Add package update checks for supported sources.
- Show added, removed, and changed snippets before install.
- Highlight trust deltas, new actions, new scripts, new regex triggers, and changed app scopes.
- Support pinning a package version and rolling back to the prior installed package state.

Acceptance criteria:

- Package updates are reviewable before they change the active library.
- New or changed dynamic content remains review-required by default.
- Rollback restores snippet content, triggers, provenance, and trust state.

## P1: Dynamic Snippets

P1 adds first-class template semantics. These should live in `JanusCore` before becoming editor controls or runtime prompts.

### Typed Template Layer

Goal: move beyond plain Markdown plus cursor hints into structured, testable snippet semantics.

Illustrative model names:

- `SnippetToken`
- `FormFieldDefinition`
- `DateTokenDefinition`
- `ClipboardTokenDefinition`
- `SelectionTokenDefinition`
- `NestedSnippetReference`
- `OptionalSectionDefinition`
- `RenderedInsertion`

Implementation direction:

- Parse snippets into typed tokens while preserving plain text and Markdown authoring.
- Keep current plain snippets fast and instant.
- Trigger a transient form sheet only when a snippet actually needs user input.
- Maintain compatibility with existing snippet documents by treating raw Markdown as a plain text token stream plus cursor hint metadata.

Acceptance criteria:

- Existing snippets still expand without migration work from the user.
- Complex snippets can be rendered and tested in `JanusCore` without launching the app UI.
- Invalid tokens produce reviewable validation errors, not runtime crashes.

### Fill-In Forms

Goal: make high-value templates easy to personalize at expansion time.

Initial field types:

- Single-line text
- Multi-line text
- Dropdown
- Multi-select
- Date picker
- Optional section toggle
- Repeated variable

Implementation direction:

- Use one entry for a repeated variable and reuse it throughout the rendered snippet.
- Store field definitions in snippet semantics, not only in SwiftUI state.
- Keep form UI transient and keyboard-friendly.

Acceptance criteria:

- A form snippet prompts for missing fields, renders the final output, and pastes it into the target app.
- Required fields block expansion until completed or canceled.
- Canceling a form does not delete typed user content from the target app.

### Built-In Tokens

Goal: support common dynamic content without unsafe scripting.

Initial tokens:

- Cursor position
- Current date and time with custom format and relative offsets
- Clipboard text
- Selected text
- Focused app name and bundle identifier
- User-defined variables
- Nested snippet references
- Random choice
- Counter

Implementation direction:

- Render tokens from an explicit `ExpansionContext`.
- For clipboard and selection tokens, show permission and privacy implications in preview and diagnostics.
- Detect recursive nested snippets and fail safely.

Acceptance criteria:

- Date, clipboard, selection, and nested snippet tokens render deterministically in tests.
- Recursive references are denied with a clear diagnostic.
- Missing context, such as unavailable selected text, produces a visible fallback or prompt.

### Rich Paste From Markdown

Goal: let Markdown-authored snippets paste as useful rich content while retaining plain-text fallback.

Implementation direction:

- Support plain text, Markdown source, rich paste from Markdown, HTML paste, and RTF paste in priority order.
- Keep image snippets and file snippets as later additions after text and rich text behavior are stable.
- Respect the existing rich paste preference.

Acceptance criteria:

- Users can choose or preview plain, Markdown, and rich output.
- Rich paste falls back to plain text when the destination app cannot accept richer types.
- Pasteboard restore remains reliable and diagnosable.

## P2: Safe Automation

P2 makes Janus powerful without turning it into an unrestricted automation runtime.

### Capability-Scoped Action Runtime

Goal: execute approved actions with explicit capabilities and auditability.

Illustrative model names:

- `ActionCapability`
- `ActionPermissionGrant`
- `ActionExecutionPolicy`
- `ActionExecutionLog`
- `ActionReviewSummary`

Implementation direction:

- Expand the current action validation foundation into a constrained execution pipeline.
- Keep imported actions review-required until explicitly trusted.
- Require separate capability grants for shell, AppleScript, JavaScript, file access, clipboard, selection, network, and key events.
- Record execution status, duration, denial reason, timeout, and redacted errors.

Acceptance criteria:

- Untrusted action snippets never execute from global expansion.
- Trusted actions execute only with the capabilities granted to that snippet.
- Timeouts and failures are reported in diagnostics and action logs.

### Sandboxed JavaScript Snippets

Goal: provide a safer first scripting path for transformations and dynamic text.

Implementation direction:

- Prefer a sandboxed JavaScript context with no filesystem and no network by default.
- Provide explicit host APIs only for approved capabilities such as date, clipboard read, selection read, and simple text transforms.
- Enforce short timeouts and bounded memory.

Acceptance criteria:

- JavaScript snippets cannot access network, filesystem, or environment by default.
- Users review source and requested capabilities before trusting.
- Script output is deterministic for a provided test context.

### Selection Transformations

Goal: let Janus operate intentionally on selected text in another app.

Initial transformations:

- Wrap in quotes, code block, or Markdown link
- Sort lines ascending or descending
- Change case
- Normalize Markdown bullets and headings
- Pretty-print or minify JSON
- URL encode or decode
- Reformat dates

Implementation direction:

- Invoke transformations from the quick palette or a dedicated hotkey.
- Start with deterministic transforms before any AI-assisted rewrite.
- Treat replacement of selected text as an explicit action with clear cancel behavior.

Acceptance criteria:

- Transformations can be previewed before replacing selected text.
- If selected text is unavailable, Janus explains the failure.
- Original selected text is not sent to external services.

### Special Key And Tab Macros

Goal: support form-filling workflows without hiding risky automation.

Implementation direction:

- Treat Tab as low risk for trusted snippets.
- Treat Enter, Escape, command-key combinations, and arbitrary key sequences as action behavior that requires review.
- Represent key macros semantically in `JanusCore`; emit events only from the app runtime.

Acceptance criteria:

- Key macros are visible in preview and review screens.
- Multiple Enter presses or command-key sequences show warnings before trust.
- Imported packages cannot silently gain key-event capability.

## P3: Library Intelligence And Collaboration

P3 improves library maintenance and lightweight team workflows while preserving local-first behavior.

### Local Usage Insights

Goal: help users maintain their library without surveillance.

Implementation direction:

- Track local-only counts, last used time, failed expansions, app-specific usage, snippets never used, conflicts, review-required snippets, and estimated time saved.
- Expose a Library Health view.
- Let users disable or delete usage tracking.

Acceptance criteria:

- Insights work offline and do not require an account.
- Users can reset usage data independently from snippet content.
- Health suggestions link to concrete snippets or conflicts.

### Deterministic Snippet Suggestions

Goal: help users discover opportunities before adding optional AI.

Initial suggestions:

- Frequently typed phrase
- Repeated clipboard text
- Similar existing snippets
- Suggested trigger from title
- Conflict warning before save
- Stale or never-used snippet cleanup

Implementation direction:

- Keep suggestions local and explainable.
- Do not store raw keystroke logs.
- Require user approval before creating or modifying snippets.

Acceptance criteria:

- Suggestions are dismissible and can be disabled.
- No suggestion changes the library automatically.
- Suggestions show why they appeared.

### GitHub Sync Diff And Merge UX

Goal: make existing GitHub sync approachable and safe.

Implementation direction:

- Build a sync status timeline with last pull, merge, commit, and push.
- Show diff before pull or push.
- Provide conflict resolution for local versus remote snippets.
- Support branch selection, commit history, dry run, and remote trust review.

Acceptance criteria:

- Users can preview remote changes before they apply.
- Sync conflicts require explicit resolution.
- Remote content that introduces actions or dynamic capabilities remains review-required.

### Shared Library Channels

Goal: support small teams without becoming enterprise SaaS.

Implementation direction:

- Model libraries as channels such as Personal, Team Support, Team Engineering, and Package Medical Terms.
- Track source, trust policy, edit rights, update policy, scope defaults, owner metadata, and provenance.
- Support read-only shared libraries before multi-user editing.

Acceptance criteria:

- Users can subscribe to a shared channel without merging it into personal snippets.
- Channel trust policy affects imported snippets visibly.
- Local personal snippets remain independent from shared updates.

### Snippet Requests And Review

Goal: borrow the useful parts of team snippet governance without an admin console.

Implementation direction:

- Add workflows to request a new snippet, flag an outdated snippet, review imported snippets, approve or reject changes, add review notes, and promote local snippets to shared libraries.
- Keep review metadata local or Git-backed first.

Acceptance criteria:

- Review state is visible in library health and package/channel views.
- Review notes travel with Git-backed libraries where appropriate.
- Approval does not bypass action trust requirements.

### Optional AI-Assisted Drafting

Goal: make AI useful without making it the product identity.

Implementation direction:

- Support optional, user-invoked AI for drafting snippets, rewriting selected text, summarizing selected text, generating variants, and suggesting trigger names.
- Require explicit provider setup and visible review before saving or inserting output.
- Never send every keystroke, silently expand with AI, or make cloud AI a hard dependency.

Acceptance criteria:

- AI features are off by default.
- Users review AI output before saving or inserting.
- Diagnostics and settings clearly distinguish deterministic expansion from AI-assisted generation.

## Future Interfaces And Contracts

These names are implementation guides, not final API commitments.

### Template Semantics

- `SnippetToken`: text, cursor, variable, form field, optional section, date, clipboard, selection, nested snippet, random choice, counter.
- `TemplateParser`: turns snippet Markdown plus metadata into a typed token stream.
- `TemplateRenderer`: renders tokens against an `ExpansionContext`.
- `RenderedInsertion`: contains text, rich representations, cursor placement, prompts needed, warnings, and diagnostics.

### Expansion Context

- `ExpansionContext`: focused app, clipboard text, selected text, current date, locale, user variables, paste mode, mocked preview values, trust state, package provenance.
- `ExpansionContextProvider`: gathers real runtime context in `JanusApp`.
- `MockExpansionContext`: powers previews and tests in `JanusCore`.

### Action Capabilities

- `ActionCapability`: shell, AppleScript, JavaScript, file read, file write, clipboard read, clipboard write, selection read, network, key events.
- `ActionExecutionPolicy`: timeout, allowed capabilities, import trust requirement, package trust requirement, and logging behavior.
- `ActionExecutionLog`: status, denial reason, redacted output, redacted error, duration, timestamp, and focused app metadata.

### Diagnostics

- `ExpansionDiagnosticEvent`: permission changed, monitor started, monitor failed, input observed, matcher miss, matcher hit, app-scope miss, trust denial, conflict selected, paste started, paste completed, pasteboard restored, action denied, action completed.
- `ExpansionHealthSnapshot`: current permissions, monitor source, last status, recent events, active trigger count, conflict count, review-required count.

### Package Updates

- `PackageUpdateCheck`: source, current version, available version, fetched metadata, warnings.
- `PackageUpdateDiff`: added snippets, removed snippets, changed snippets, trust deltas, new capabilities, regex changes, app-scope changes.
- `PackageRollbackSnapshot`: enough metadata and snippet content to restore the previous installed package state.

### Usage Insights

- `SnippetUsageMetric`: expansion count, last used, failed expansion count, app-specific usage summary, estimated time saved.
- `LibraryHealthIssue`: conflict, unused snippet, review required, failed expansion, missing metadata, stale snippet.
- Usage data must be local-first, resettable, and disabled by user preference.

## Deferred Or Avoided

- Full cross-platform expansion: defer Windows, mobile, Chrome extension, and browser-first workflows until the macOS app is excellent.
- Enterprise SaaS admin console: defer SSO, SCIM, org-wide analytics, compliance reporting, and admin dashboards. These change the product into a different business.
- Unrestricted automation: avoid becoming an unrestricted AutoHotkey-style runtime by default. Broad automation must stay capability-scoped and reviewable.
- Silent package action execution: never allow imported Espanso packages, remote sync content, shell snippets, scripts, or key macros to become executable silently.
- AI as the main product identity: AI can assist drafting and transformations, but Janus should remain deterministic, local-first, and trustworthy at its core.

## Build Order Summary

1. Productize reliability: diagnostics, conflicts, app scopes, quick insert, test harness, package diffs.
2. Add typed dynamic snippets: form fields, built-in tokens, nested snippets, rich paste from Markdown.
3. Enable safe automation: capability-scoped actions, sandboxed JavaScript, selection transforms, reviewed key macros.
4. Improve library maintenance: local insights, deterministic suggestions, GitHub sync UX, shared channels, review workflows, optional AI.

Each phase should ship with focused `JanusCore` tests for semantics and safety, plus app-level verification for permissions, paste behavior, review flows, and diagnostics.
