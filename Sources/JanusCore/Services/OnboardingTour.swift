import Foundation

public enum OnboardingTarget: String, Codable, CaseIterable, Hashable, Sendable {
    case welcome
    case toolbar
    case sidebar
    case search
    case snippetList
    case newSnippet
    case editor
    case insertionMode
    case wysiwygEditor
    case triggers
    case tags
    case appScope
    case packageTrust
    case snippetTest
    case importEspanso
    case libraryHealth
    case quickInsert
    case selectionTransform
    case aiDrafting
    case expansionControls
    case settings
    case menuBar
    case finish
}

public struct OnboardingStep: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var body: String
    public var target: OnboardingTarget

    public init(id: String, title: String, body: String, target: OnboardingTarget) {
        self.id = id
        self.title = title
        self.body = body
        self.target = target
    }
}

public struct OnboardingState: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var currentStepID: String?
    public var skippedStepIDs: [String]
    public var completedStepIDs: [String]
    public var temporarilyDismissedForLaunch: Bool
    public var permanentlyDismissed: Bool
    public var completedTour: Bool

    public init(
        schemaVersion: Int = OnboardingState.currentSchemaVersion,
        currentStepID: String? = nil,
        skippedStepIDs: [String] = [],
        completedStepIDs: [String] = [],
        temporarilyDismissedForLaunch: Bool = false,
        permanentlyDismissed: Bool = false,
        completedTour: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.currentStepID = currentStepID
        self.skippedStepIDs = skippedStepIDs
        self.completedStepIDs = completedStepIDs
        self.temporarilyDismissedForLaunch = temporarilyDismissedForLaunch
        self.permanentlyDismissed = permanentlyDismissed
        self.completedTour = completedTour
    }

    public static let empty = OnboardingState()

    public func launchScopedState() -> OnboardingState {
        var copy = normalized()
        copy.temporarilyDismissedForLaunch = false
        return copy
    }

    public func normalized() -> OnboardingState {
        guard schemaVersion == Self.currentSchemaVersion else {
            return .empty
        }

        return self
    }
}

public enum OnboardingStepCatalog {
    public static let steps: [OnboardingStep] = [
        OnboardingStep(
            id: "welcome",
            title: "Welcome to Janus",
            body: "Janus keeps a local snippet library, expands trusted triggers across apps, and asks you to review risky package or action content before it can run.",
            target: .welcome
        ),
        OnboardingStep(
            id: "main-layout",
            title: "The Main Workspace",
            body: "The toolbar holds global actions. The library sidebar filters your collection, the snippet list chooses an item, the editor changes content, and the inspector manages behavior.",
            target: .toolbar
        ),
        OnboardingStep(
            id: "search-filtering",
            title: "Search and Filter",
            body: "Search covers titles, snippet text, triggers, tags, folders, packages, and provenance. Sidebar sections narrow the list by folder, channel, package, or health state.",
            target: .search
        ),
        OnboardingStep(
            id: "create-snippets",
            title: "Create Snippets",
            body: "Use New to create a snippet, give it a clear title, write the content, and assign one or more triggers. The default trigger prefix is configured in Settings.",
            target: .newSnippet
        ),
        OnboardingStep(
            id: "insertion-modes",
            title: "Choose an Insertion Mode",
            body: "Plain inserts simple text, Markdown preserves Markdown intent, Rich tries rich paste where possible, and Action snippets execute reviewed automation instead of inserting static text.",
            target: .insertionMode
        ),
        OnboardingStep(
            id: "wysiwyg-editing",
            title: "Format as You Write",
            body: "Markdown and Rich snippets use the WYSIWYG editor so you can format selected text without leaving the snippet editing flow.",
            target: .wysiwygEditor
        ),
        OnboardingStep(
            id: "triggers",
            title: "Tune Triggers",
            body: "Triggers can use the default prefix, match exact text, use regex, require word boundaries, or propagate typed case. Conflicts are surfaced in Library Health.",
            target: .triggers
        ),
        OnboardingStep(
            id: "tags-organization",
            title: "Organize the Library",
            body: "Command-click or Shift-click snippets to select several, then right-click or drag them into folders and tags. Folders move snippets; tags add cross-cutting labels.",
            target: .tags
        ),
        OnboardingStep(
            id: "app-scope",
            title: "Limit Where Snippets Work",
            body: "App scope rules let a snippet apply everywhere, only in the current app, or only when app and window patterns match. Capture Current App to build rules faster.",
            target: .appScope
        ),
        OnboardingStep(
            id: "trust-package-safety",
            title: "Trust and Package Safety",
            body: "Trusted snippets can expand. Blocked, disabled, and review-required snippets pause insertion until you inspect package provenance, action source, and requested capabilities.",
            target: .packageTrust
        ),
        OnboardingStep(
            id: "test-harness",
            title: "Test Before You Rely on It",
            body: "The test harness previews rendering, trigger matches, trust, app scope, variables, forms, rich output, action review, and warning messages without typing into another app.",
            target: .snippetTest
        ),
        OnboardingStep(
            id: "import-espanso",
            title: "Import Espanso Content",
            body: "Import local YAML or package folders, Git packages, and Espanso Hub packages. Janus builds a preview with snippets, actions, warnings, diffs, README text, and review requirements before import.",
            target: .importEspanso
        ),
        OnboardingStep(
            id: "library-health",
            title: "Watch Library Health",
            body: "Library Health tracks usage, failures, conflicts, local suggestions, snippet requests, outdated flags, import reviews, and promotion workflows.",
            target: .libraryHealth
        ),
        OnboardingStep(
            id: "quick-insert",
            title: "Use Quick Insert",
            body: "Quick Insert searches your library from anywhere in Janus. Trusted non-action snippets can insert immediately; risky snippets open for review first.",
            target: .quickInsert
        ),
        OnboardingStep(
            id: "transform-selection",
            title: "Transform Selected Text",
            body: "Transform Selection captures text from the focused app, previews a deterministic transform, then replaces the selection only after you confirm.",
            target: .selectionTransform
        ),
        OnboardingStep(
            id: "ai-drafting",
            title: "Draft with AI, Review by Hand",
            body: "AI assistance needs provider setup in Settings. Drafts can create snippets, rewrites, summaries, variants, or triggers, but every output stays review-required before save or insert.",
            target: .aiDrafting
        ),
        OnboardingStep(
            id: "expansion-controls",
            title: "Control Expansion",
            body: "Pause or resume expansion from the toolbar, check permissions in Settings, and open Diagnostics to inspect monitor state, recent events, and action logs.",
            target: .expansionControls
        ),
        OnboardingStep(
            id: "settings",
            title: "Configure Janus",
            body: "Settings covers the default prefix, expansion, rich paste, permissions, GitHub sync, theme, channels, AI provider details, packages, trust, and rollback snapshots.",
            target: .settings
        ),
        OnboardingStep(
            id: "menu-bar-keyboard",
            title: "Menu Bar and Shortcuts",
            body: "The menu bar extra exposes quick actions and recent snippets. The Snippets menu includes keyboard shortcuts for new snippets, Quick Insert, transforms, AI drafting, and expansion pause.",
            target: .menuBar
        ),
        OnboardingStep(
            id: "finish",
            title: "You Are Ready",
            body: "You can reopen this tour from Help > Onboarding Tour. If expansion ever feels off, start with Library Health, Diagnostics, and the Permissions tab in Settings.",
            target: .finish
        )
    ]
}

public struct OnboardingTourController: Equatable, Sendable {
    public private(set) var state: OnboardingState
    public let steps: [OnboardingStep]
    public private(set) var visitedStepIDs: [String]
    public private(set) var isActive: Bool

    public init(
        state: OnboardingState = .empty,
        steps: [OnboardingStep] = OnboardingStepCatalog.steps,
        visitedStepIDs: [String] = [],
        isActive: Bool = false
    ) {
        self.state = state.normalized()
        self.steps = steps
        self.visitedStepIDs = visitedStepIDs
        self.isActive = isActive
    }

    public var currentStep: OnboardingStep? {
        guard isActive else { return nil }
        guard let currentStepID = state.currentStepID else { return steps.first }
        return steps.first { $0.id == currentStepID }
    }

    public var currentStepIndex: Int? {
        guard let currentStep else { return nil }
        return steps.firstIndex { $0.id == currentStep.id }
    }

    public var canGoBack: Bool {
        !visitedStepIDs.isEmpty
    }

    public var shouldAutoStart: Bool {
        !state.completedTour
            && !state.permanentlyDismissed
            && !state.temporarilyDismissedForLaunch
            && !steps.isEmpty
    }

    public mutating func startIfNeeded() {
        guard shouldAutoStart else { return }
        start(resetSkippedSteps: false)
    }

    public mutating func start(resetSkippedSteps: Bool) {
        if resetSkippedSteps {
            state.skippedStepIDs = []
        }
        state.completedTour = false
        state.permanentlyDismissed = false
        state.temporarilyDismissedForLaunch = false
        state.currentStepID = steps.first?.id
        visitedStepIDs = []
        isActive = steps.first != nil
    }

    public mutating func reset() {
        state = .empty
        visitedStepIDs = []
        isActive = false
    }

    public mutating func next() {
        guard let currentStep, let currentIndex = currentStepIndex else {
            start(resetSkippedSteps: false)
            return
        }

        markCompleted(currentStep.id)
        let nextIndex = nextAvailableIndex(after: currentIndex)
        guard let nextIndex else {
            finishTour()
            return
        }

        visitedStepIDs.append(currentStep.id)
        state.currentStepID = steps[nextIndex].id
        isActive = true
    }

    public mutating func back() {
        guard let previousStepID = visitedStepIDs.popLast(),
              steps.contains(where: { $0.id == previousStepID })
        else { return }

        state.currentStepID = previousStepID
        isActive = true
    }

    public mutating func skipCurrentStep() {
        guard let currentStep, let currentIndex = currentStepIndex else { return }
        insertUnique(currentStep.id, into: &state.skippedStepIDs)
        let nextIndex = nextAvailableIndex(after: currentIndex)
        guard let nextIndex else {
            finishTour()
            return
        }

        visitedStepIDs.append(currentStep.id)
        state.currentStepID = steps[nextIndex].id
        isActive = true
    }

    public mutating func dismissTemporarily() {
        state.temporarilyDismissedForLaunch = true
        isActive = false
    }

    public mutating func dismissPermanently() {
        state.permanentlyDismissed = true
        isActive = false
    }

    private mutating func finishTour() {
        state.completedTour = true
        state.currentStepID = nil
        visitedStepIDs = []
        isActive = false
    }

    private mutating func markCompleted(_ stepID: String) {
        insertUnique(stepID, into: &state.completedStepIDs)
    }

    private func nextAvailableIndex(after currentIndex: Int) -> Int? {
        let skipped = Set(state.skippedStepIDs)
        return steps.indices.first { index in
            index > currentIndex && !skipped.contains(steps[index].id)
        }
    }

    private func insertUnique(_ value: String, into values: inout [String]) {
        guard !values.contains(value) else { return }
        values.append(value)
    }
}
