import Foundation
import JanusCore

/// State for one fill-in form: what the user typed, the active profile, Fill from Selection
/// results, and the remember/session choices. Values resolve through `FormValueResolver`
/// (Typed → Captured → Profile → Remembered → Default) on every change.
@MainActor
final class FillInFormModel: ObservableObject {
    let request: PendingExpansionForm
    let fields: [FormFieldDefinition]
    let openedAt = Date()

    @Published private(set) var typed: [String: String] = [:]
    @Published private(set) var selectedProfileID: UUID?
    @Published var remembersValues: Bool
    @Published var keepsSessionValues: Bool
    /// Fill from Selection proposals; nil until the user asks, and after Undo.
    @Published private(set) var extraction: SelectionExtractionResult?
    /// Candidates the user picked for ambiguous fields.
    @Published private(set) var chosenCandidates: [String: SelectionCandidate] = [:]
    /// Why no selection could be read, shown in place of the banner.
    @Published private(set) var selectionMessage: String?
    /// The on-device model is checking names and topics.
    @Published private(set) var isAssisting = false
    /// When the banner last changed, for its entrance animation.
    @Published private(set) var bannerStamp = Date()

    private weak var store: JanusStore?
    /// Named regex captures from the trigger, for example `:ticket(4821)`.
    private let triggerCaptures: [String: String]
    private let sessionSnapshot: [String: String]
    private let rememberedSnapshot: [String: String]
    private var assistTask: Task<Void, Never>?
    private var isSubmitted = false
    /// The caret right after the typed trigger, restored before inserting.
    private var caretSnapshot: FormSelectionReader.CaretSnapshot?
    private var cachedInputs: FormValueInputs?
    private var cachedResolved: [String: ResolvedFormValue] = [:]

    init(request: PendingExpansionForm, store: JanusStore) {
        self.request = request
        self.fields = request.fields
        self.store = store
        triggerCaptures = Self.captures(of: request.match)
        let settings = store.library.manifest.settings.profiles
        sessionSnapshot = store.profiles.sessionValues(settings: settings)
        rememberedSnapshot = store.profiles.rememberedValues(for: request.match.snippet.id)
        remembersValues = store.profiles.isRememberingEnabled(for: request.match.snippet.id)
        keepsSessionValues = settings.shareValuesAcrossSnippets
        // Within a session, keep the profile the last form used; otherwise pick by app.
        selectedProfileID = store.profiles.sessionProfileID(settings: settings)
            ?? store.profiles.initialProfile(for: request.focusedApplication?.bundleIdentifier)?.id
    }

    /// Runs Fill from Selection right away when Quick Insert's ⌥↩ opened this form.
    func start() {
        guard let store else { return }
        store.profiles.attach(to: store)
        if request.shouldDeleteTypedTrigger {
            caretSnapshot = FormSelectionReader.caretSnapshot(in: request.focusedApplication)
        }
        if let pending = store.takePendingSelectionFill(for: request.match.snippet.id) {
            fillFromSelection(capturedSelection: pending.selection)
        }
    }

    // MARK: Settings

    var settings: JanusSettings {
        store?.library.manifest.settings ?? .default
    }

    var sessionLengthMinutes: Int {
        settings.profiles.sessionLengthMinutes
    }

    var sharesAcrossSnippets: Bool {
        settings.profiles.shareValuesAcrossSnippets
    }

    // MARK: Profiles

    var profile: JanusProfile? {
        store?.profiles.profile(id: selectedProfileID)
    }

    var profileVariables: [String: String] {
        profile?.variableValues ?? [:]
    }

    /// Profile-backed fields re-fill from the new profile unless the user typed in them.
    func selectProfile(_ id: UUID) {
        selectedProfileID = id
    }

    // MARK: Values

    var inputs: FormValueInputs {
        // Captured from the trigger, then from the selection (the user's latest explicit action).
        var captured = triggerCaptures
        for (id, proposal) in extraction?.proposals ?? [:] {
            captured[id] = proposal.value
        }
        for (id, candidate) in chosenCandidates {
            captured[id] = candidate.value
        }
        return FormValueInputs(
            typed: typed,
            captured: captured,
            session: sessionSnapshot,
            profileVariables: profileVariables,
            remembered: rememberedSnapshot,
            referenceDate: openedAt
        )
    }

    var resolved: [String: ResolvedFormValue] {
        let inputs = inputs
        if let cachedInputs, cachedInputs == inputs {
            return cachedResolved
        }
        let resolved = FormValueResolver.resolveAll(fields, inputs: inputs)
        cachedInputs = inputs
        cachedResolved = resolved
        return resolved
    }

    var values: [String: String] {
        resolved.mapValues(\.value)
    }

    func value(for field: FormFieldDefinition) -> String {
        resolved[field.id]?.value ?? ""
    }

    func setValue(_ value: String, for field: FormFieldDefinition) {
        typed[field.id] = value
    }

    /// The badge a field shows: where its current value came from.
    func layer(for field: FormFieldDefinition) -> FormValueLayer? {
        resolved[field.id]?.layer
    }

    /// Filled by Fill from Selection (and not since overridden by typing).
    func isFromSelection(_ field: FormFieldDefinition) -> Bool {
        layer(for: field) == .captured
            && (extraction?.proposals[field.id] != nil || chosenCandidates[field.id] != nil)
    }

    func isVisible(_ field: FormFieldDefinition) -> Bool {
        FormSubmission.isVisible(field, fields: fields, values: values)
    }

    var submissionValues: [String: String] {
        FormSubmission.values(fields, resolved: values, profileVariables: profileVariables)
    }

    var missingRequiredFieldIDs: [String] {
        FormSubmission.missingRequiredFieldIDs(fields, values: values)
    }

    /// What the expansion renders with: trigger captures, then the form's values (which win),
    /// the profile's variables, and the triggering app. Insertion merges captures the same way.
    var renderContext: ExpansionContext {
        ExpansionContext(
            focusedApplication: request.focusedApplication,
            userVariables: Dictionary(uniqueKeysWithValues: profileVariables.map { ("profile.\($0.key)", $0.value) }),
            mockedValues: triggerCaptures.merging(submissionValues) { _, form in form }
        )
    }

    var fieldErrors: [String: [String]] {
        FormSubmission.fieldErrors(fields, values: values, context: renderContext)
    }

    /// Validation messages from the template itself (`{{validate …}}`), not tied to one field.
    var templateErrors: [String] {
        guard let store else { return [] }
        let fieldMessages = Set(fieldErrors.values.flatMap { $0 })
        return ExpansionRenderer.render(
            snippet: request.match.snippet,
            context: renderContext,
            library: store.library,
            defaultPrefix: store.library.manifest.settings.defaultPrefix
        ).validationErrors.filter { !fieldMessages.contains($0) }
    }

    /// Insert is enabled once every visible required field is filled and nothing fails validation.
    var isReady: Bool {
        missingRequiredFieldIDs.isEmpty && fieldErrors.isEmpty && templateErrors.isEmpty
    }

    /// The expansion with the current values. Unfilled required values show as "…".
    var previewText: String {
        guard let store else { return " " }
        var context = renderContext
        for id in missingRequiredFieldIDs where fields.first(where: { $0.id == id })?.kind != .date {
            context.mockedValues[id] = "…"
        }
        let text = SnippetDisplay.rendered(request.match.snippet, library: store.library, context: context)
        return text.isEmpty ? " " : text
    }

    // MARK: Remember and session copy

    var rememberSummary: String {
        FormCopy.rememberSummary(fields, profileVariables: profileVariables)
    }

    var sessionSummary: String {
        FormCopy.sessionSummary(fields, minutes: sessionLengthMinutes)
    }

    // MARK: Fill from Selection

    var showsBanner: Bool {
        extraction != nil || selectionMessage != nil
    }

    var proposedCount: Int {
        extraction?.proposals.count ?? 0
    }

    func choices(for field: FormFieldDefinition) -> [SelectionCandidate] {
        extraction?.choices[field.id] ?? []
    }

    func choose(_ candidate: SelectionCandidate, for field: FormFieldDefinition) {
        typed[field.id] = nil
        chosenCandidates[field.id] = candidate
    }

    /// Reads the target app's selection (or the one Quick Insert captured) and proposes values.
    func fillFromSelection(capturedSelection: String? = nil) {
        assistTask?.cancel()
        isAssisting = false
        bannerStamp = Date()

        var selection = capturedSelection?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? capturedSelection : nil
        var message: String?
        if selection == nil {
            switch FormSelectionReader.selectedText(in: request.focusedApplication) {
            case let .text(text):
                selection = text
            case let .unavailable(reason):
                message = reason
            }
        }
        if selection == nil, let quick = quickInsertSelection() {
            selection = quick
            message = nil
        }

        guard let selection else {
            extraction = nil
            chosenCandidates = [:]
            selectionMessage = message ?? "Select text in \(appName), then choose Fill from Selection again."
            return
        }

        selectionMessage = nil
        chosenCandidates = [:]
        // Only visible fields the user hasn't typed in; typed values always win anyway.
        let candidates = fields.filter { typed[$0.id] == nil && isVisible($0) }
        let result = SelectionValueExtractor.extract(selection: selection, fields: candidates, referenceDate: openedAt)
        extraction = result

        let eligible = SelectionValueExtractor.modelEligibleFields(candidates, result: result)
        guard !eligible.isEmpty, settings.onDeviceAI.writingCommandsEnabled,
              AppleFoundationModelFormAssistService.availability().isAvailable
        else { return }

        isAssisting = true
        assistTask = Task { [weak self] in
            let proposals = await AppleFoundationModelFormAssistService.propose(selection: result.selection, fields: eligible)
            guard !Task.isCancelled, let self else { return }
            let accepted = SelectionValueExtractor.validateModelProposals(proposals, selection: result.selection, fields: eligible)
                .filter { self.typed[$0.key] == nil }
            // Apply only if this is still the extraction on screen (not undone or replaced).
            if var current = self.extraction, current == result {
                current.merge(accepted)
                self.extraction = current
            }
            self.isAssisting = false
        }
    }

    /// Clears everything Fill from Selection proposed.
    func undoExtraction() {
        assistTask?.cancel()
        assistTask = nil
        isAssisting = false
        extraction = nil
        chosenCandidates = [:]
        selectionMessage = nil
    }

    var appName: String {
        request.focusedApplication?.processName ?? "the other app"
    }

    /// Quick Insert's captured selection, when this form came from Quick Insert in the same app.
    private func quickInsertSelection() -> String? {
        guard let store, request.match.matchedText == "Quick Insert" else { return nil }
        let context = store.quickInsertContext
        guard context.focusedApplication?.bundleIdentifier == request.focusedApplication?.bundleIdentifier,
              let text = context.selectedText,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return text
    }

    /// `MatchResult.captures` where the matcher provides it (Janus 28 regex captures); read by
    /// label so this compiles against matchers with or without the property.
    private static func captures(of match: MatchResult) -> [String: String] {
        match.captures
    }

    // MARK: Submit

    func submit() {
        guard !isSubmitted, isReady, let store else { return }
        isSubmitted = true
        let resolved = resolved
        let snippetID = request.match.snippet.id
        let userLayers: Set<FormValueLayer> = [.typed, .captured, .session]

        // Remember non-sensitive values the user supplied (never profile values or defaults).
        var remembered: [String: String] = [:]
        for field in fields where FormValueResolver.isRememberable(field, profileVariables: profileVariables) && isVisible(field) {
            if let value = resolved[field.id], userLayers.contains(value.layer) || value.layer == .remembered {
                remembered[field.id] = value.value
            }
        }
        store.profiles.setRemembered(remembered, for: snippetID, enabled: remembersValues)

        // Share typed values with the next snippets in this session.
        if sharesAcrossSnippets {
            if keepsSessionValues {
                var shared: [String: String] = [:]
                for field in fields where FormValueResolver.isSessionShareable(field) && isVisible(field) {
                    if let value = resolved[field.id], userLayers.contains(value.layer),
                       !value.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        shared[field.id] = value.value
                    }
                }
                store.profiles.keepForSession(shared, profileID: selectedProfileID, settings: settings.profiles)
            } else {
                store.profiles.clearSession()
            }
        }

        if let profile, resolved.values.contains(where: { $0.layer == .profile }) || request.match.snippet.markdown.contains("{{profile.") {
            store.profiles.recordUse(of: profile.id)
        }

        if let caretSnapshot {
            FormSelectionReader.restoreCaret(caretSnapshot)
        }
        store.submitExpansionForm(values: submissionValues)
    }
}
