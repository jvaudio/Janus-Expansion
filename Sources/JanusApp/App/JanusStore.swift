import AppKit
import Foundation
import JanusCore
import UniformTypeIdentifiers

struct HealthAIResolutionAvailability {
    var isEligible: Bool
    var isEnabled: Bool
    var message: String
}

@MainActor
final class JanusStore: ObservableObject {
    @Published var library: JanusLibrary {
        didSet {
            guard !isRecordingDeletion else { return }
            let snippetsChanged = oldValue.snippets != library.snippets
            let old = oldValue.manifest
            let new = library.manifest
            let usageChanged = oldValue.usageMetrics != library.usageMetrics
            let reviewChanged = old.reviewRecords != new.reviewRecords
            let triggerSettingsChanged = old.settings.defaultPrefix != new.settings.defaultPrefix || old.settings.insertion != new.settings.insertion
            let conflictInputsChanged = snippetsChanged || triggerSettingsChanged || old.choiceGroups != new.choiceGroups || old.tags != new.tags
            if conflictInputsChanged {
                cachedConflictReport = nil
                cachedConflictsBySnippet = [:]
            }
            if conflictInputsChanged || usageChanged || reviewChanged { cachedHealthIssues = nil }
            if snippetsChanged || triggerSettingsChanged || old.appRules != new.appRules || old.smartCollections != new.smartCollections
                || SmartCollectionService.matcherDependsOnUsageOrReview(in: new.smartCollections, usageChanged: usageChanged, reviewChanged: reviewChanged) {
                expansionService.libraryDidChange()
            }
            if snippetsChanged || old.channels != new.channels || old.settings.onDeviceAI != new.settings.onDeviceAI {
                semanticRevision &+= 1
            }
            guard persistenceEnabled else { return }
            if !isApplyingSyncedLibrary && (snippetsChanged || old.choiceGroups != new.choiceGroups || old.smartCollections != new.smartCollections) {
                var revised = library
                SnippetDeletionService.recordChanges(from: oldValue, in: &revised)
                if revised != library {
                    isRecordingDeletion = true
                    library = revised
                    isRecordingDeletion = false
                }
            }
            if startServices && (snippetsChanged || old.settings.backup != new.settings.backup) { history.libraryDidChange(from: oldValue, to: library, isSyncedChange: isApplyingSyncedLibrary) }
            scheduleLibrarySave()
            if startServices && (snippetsChanged || old.settings.spotlightIndexingEnabled != new.settings.spotlightIndexingEnabled) { spotlightIndexer.update(with: library) }
            if startServices && (old.settings.systemDiagnosticsEnabled != new.settings.systemDiagnosticsEnabled || old.settings.expansionEnabled != new.settings.expansionEnabled) {
                metricsService.configure(
                    enabled: library.manifest.settings.systemDiagnosticsEnabled,
                    expansionEnabled: library.manifest.settings.expansionEnabled
                )
            }
            if isApplyingSyncedLibrary || isRecordingUsageMetric {
                return
            }
            markUnsyncedAfterLocalChange()
        }
    }
    @Published var selectedFolderID: UUID?
    @Published var selectedTagID: UUID?
    @Published var selectedPackageID: UUID?
    @Published var selectedChannelID: UUID?
    @Published var selectedSnippetID: UUID? {
        didSet {
            synchronizeSelectionWithPrimary()
        }
    }
    @Published var selectedSnippetIDs: Set<UUID> = []
    @Published var snippetSortOption: SnippetSortOption = .updatedNewest
    @Published var searchText = ""
    @Published var syncStatus = "Not connected"
    @Published var permissionStatus = PermissionStatus()
    @Published var importWarnings: [String] = []
    @Published var isImportSheetPresented = false
    @Published var isImportingPackage = false
    @Published var packageImportStatus = ""
    @Published var pendingImportResult: EspansoImportResult?
    @Published var pendingImportSourceLabel = ""
    @Published var pendingPackageUpdateDiff: PackageUpdateDiff?
    @Published var pendingGitHubSyncPreview: GitHubSyncPreview?
    @Published var gitHubSyncTimeline: [GitHubSyncTimelineEvent] = []
    @Published var isPreviewingGitHubSync = false
    @Published var expansionStatus = "Expansion monitor is idle"
    @Published var syncState: GitHubSyncState = .notConfigured
    @Published var isDiagnosticsPresented = false
    @Published var isLibraryHealthPresented = false
    @Published var isQuickInsertPresented = false
    @Published var isSnippetTestPresented = false
    @Published var isExpansionFormPresented = false
    @Published var isSelectionTransformPresented = false
    @Published var isAIDraftingPresented = false
    @Published var quickInsertSearch = ""
    @Published var quickInsertContext = RecommendationContext()
    @Published var selectionTransformSourceText = ""
    @Published var selectionTransformStatus = "No selection captured"
    @Published var aiDraftPrompt = ""
    @Published var aiDraftInput = ""
    @Published var aiDraftKind: AIDraftKind = .snippetDraft
    @Published var aiDraftStatus = "AI assistance is off"
    @Published private(set) var isCreatingAIDraft = false
    @Published var aiDraftSourceSnippetID: UUID?
    @Published private(set) var healthAIResolvingSuggestionID: String?
    @Published private(set) var healthAIRequest: AIHealthResolutionRequest?
    @Published private(set) var healthAIProposal: AIHealthResolutionProposal?
    @Published private(set) var healthAIStatusBySuggestionID: [String: String] = [:]
    @Published var assetStatus = ""
    // Janus 28 sheets and navigation.
    @Published var isCapturePresented = false
    @Published var isTemplateBuilderPresented = false
    @Published var isRewritePresented = false
    @Published var isHistoryPresented = false
    @Published var historyInitialTab: HistoryTab = .versions
    /// The snippet the History sheet opens on; nil scopes it to the whole library.
    @Published var historySnippetID: UUID?
    @Published var captureRequest: CaptureRequest?
    @Published var rewriteRequest: RewriteRequest?
    /// The snippet the Template Builder edits.
    @Published var templateBuilderSnippetID: UUID?
    @Published var selectedSmartCollectionID: UUID?
    /// Set when a choice-group trigger opens Quick Insert as a picker.
    @Published var quickInsertChoiceGroupID: UUID?

    lazy var discoveryServices = DiscoveryServices(store: self)
    lazy var semanticIndex = SemanticIndexController(store: self)
    @Published private(set) var semanticRevision = 0
    let expansionService = ExpansionService()
    /// Versions, Recently Deleted, and local backups. Kept on this Mac, outside the synced library.
    let history = LibraryHistoryStore()
    /// Profiles live in their own store; private values never sync.
    let profiles = ProfileStore()
    private let spotlightIndexer = SnippetSpotlightIndexer()
    private let metricsService = JanusMetricsService()
    private var persistenceEnabled = false
    private var isApplyingSyncedLibrary = false
    private var isRecordingUsageMetric = false
    private var isRecordingDeletion = false
    private var syncStatusPollingTask: Task<Void, Never>?
    private var aiDraftTask: Task<Void, Never>?
    private var healthAIResolutionTask: Task<Void, Never>?
    private var pendingUpdatePackageID: UUID?
    private var selectionTransformFocusedApplication: FocusedApplication?
    private var selectionAnchorSnippetID: UUID?
    private var isSynchronizingSelection = false
    private let persistenceQueue = DispatchQueue(label: "com.janusapp.library-persistence", qos: .utility)
    private var pendingLibrarySave: DispatchWorkItem?
    private var cachedConflictReport: ConflictReport?
    private var cachedConflictsBySnippet: [UUID: TriggerConflict] = [:]
    private var cachedHealthIssues: (minute: Int, issues: [LibraryHealthIssue])?
    private var persistenceGeneration = 0
    @Published private(set) var libraryLoadError: String?
    private var syncOperationInFlight = false
    private var previewGeneration: UInt64 = 0
    private var syncOperationTask: Task<Void, Never>?
    var syncExecutor: @Sendable (JanusLibrary, String, String, @escaping @Sendable (GitHubSyncTimelineEvent) -> Void) async throws -> GitHubSyncRunResult = {
        try await GitHubSyncService.syncWithTimeline(library: $0, remoteURL: $1, branch: $2, onEvent: $3)
    }

    func waitForSyncOperation() async { await syncOperationTask?.value }

    private let libraryFileURL: URL
    private let startServices: Bool

    init(library: JanusLibrary? = nil, libraryFileURL: URL = LibraryPersistence.libraryURL, startServices: Bool = true) {
        self.libraryFileURL = libraryFileURL
        self.startServices = startServices
        let loaded: JanusLibrary
        do {
            loaded = try library ?? LibraryPersistence.load(at: libraryFileURL) ?? SampleLibrary.make()
        } catch {
            var unavailable = JanusLibrary()
            unavailable.manifest.settings.expansionEnabled = false
            self.library = unavailable
            self.libraryLoadError = error.localizedDescription
            self.syncStatus = "Library recovery required"
            return
        }
        self.library = loaded
        finishLibraryLoad(loaded)
    }

    private func finishLibraryLoad(_ loaded: JanusLibrary) {
        var initialLibrary = LibraryChannelService.normalizedLibrary(loaded)
        initialLibrary.manifest.schemaVersion = max(initialLibrary.manifest.schemaVersion, 3)
        BuiltInSnippetCatalog.installIfNeeded(in: &initialLibrary)
        normalizeTriggers(in: &initialLibrary)
        initialLibrary.manifest.aiDrafts = AIDraftRetentionPolicy.retainedDrafts(
            initialLibrary.manifest.aiDrafts, settings: initialLibrary.manifest.settings.onDeviceAI, now: Date()
        )
        library = initialLibrary
        persistenceEnabled = true
        flushLibraryPersistence()
        if startServices {
            history.attach(to: self)
            profiles.attach(to: self)
            spotlightIndexer.update(with: self.library)
            metricsService.configure(
                enabled: self.library.manifest.settings.systemDiagnosticsEnabled,
                expansionEnabled: self.library.manifest.settings.expansionEnabled
            )
        }
        self.selectedFolderID = nil
        self.selectedTagID = nil
        self.selectedSnippetID = self.library.snippets.first?.id
        if let selectedSnippetID = self.selectedSnippetID {
            self.selectedSnippetIDs = [selectedSnippetID]
            self.selectionAnchorSnippetID = selectedSnippetID
        }
        if startServices {
            JanusAppIntentBridge.shared.store = self
            startSyncStatusPolling()
        }
    }

    func retryLibraryLoad() {
        do {
            guard let recovered = try LibraryPersistence.load(at: libraryFileURL) else {
                libraryLoadError = "The library file is missing. Restore it from a backup, then retry."
                return
            }
            libraryLoadError = nil
            finishLibraryLoad(recovered)
            if startServices { startExpansionMonitoring() }
            if !syncStatus.hasPrefix("Local save failed:") { syncStatus = "Library recovered" }
        } catch {
            libraryLoadError = error.localizedDescription
        }
    }

    deinit {
        syncOperationTask?.cancel()
        syncStatusPollingTask?.cancel()
        aiDraftTask?.cancel()
        healthAIResolutionTask?.cancel()
    }

    func startExpansionMonitoring() {
        guard libraryLoadError == nil else { return }
        normalizeTriggers()
        expansionService.onPendingFormRequestChanged = { [weak self] in
            self?.isExpansionFormPresented = self?.expansionService.pendingFormRequest != nil
        }
        expansionService.onUsageEvent = { [weak self] event in
            self?.recordUsageEvent(event)
        }
        expansionService.profileVariablesProvider = { [weak self] application in
            self?.profiles.initialProfile(for: application?.bundleIdentifier)?.templateVariables ?? [:]
        }
        expansionService.choiceGroupCompletion = { [weak self] match, application in
            self?.choiceGroupCompletion(for: match, focusedApplication: application)
        }
        expansionService.start { [weak self] in
            self?.library ?? JanusLibrary()
        }
        syncExpansionServiceStatus()
    }

    var selectedSnippet: Snippet? {
        get {
            guard let selectedSnippetID else { return nil }
            return library.snippets.first { $0.id == selectedSnippetID }
        }
        set {
            guard let newValue,
                  let index = library.snippets.firstIndex(where: { $0.id == newValue.id })
            else { return }
            library.snippets[index] = newValue
        }
    }

    func selectSnippet(
        _ snippetID: UUID,
        allowingMultiple: Bool = false,
        selectingRange: Bool = false,
        visibleSnippetIDs: [UUID]? = nil
    ) {
        let visibleIDs = visibleSnippetIDs ?? visibleSnippets.map(\.id)

        if selectingRange,
           let anchorID = selectionAnchorSnippetID ?? selectedSnippetID,
           let anchorIndex = visibleIDs.firstIndex(of: anchorID),
           let targetIndex = visibleIDs.firstIndex(of: snippetID) {
            let bounds = anchorIndex <= targetIndex ? anchorIndex...targetIndex : targetIndex...anchorIndex
            let rangeIDs = Set(visibleIDs[bounds])
            setSelectedSnippets(
                allowingMultiple ? selectedSnippetIDs.union(rangeIDs) : rangeIDs,
                primary: snippetID,
                anchor: anchorID,
                visibleSnippetIDs: visibleIDs
            )
            return
        }

        if allowingMultiple {
            var nextSelection = selectedSnippetIDs
            if nextSelection.contains(snippetID), nextSelection.count > 1 {
                nextSelection.remove(snippetID)
                let nextPrimary = selectedSnippetID == snippetID
                    ? visibleIDs.first { nextSelection.contains($0) }
                    : selectedSnippetID
                setSelectedSnippets(nextSelection, primary: nextPrimary, anchor: snippetID, visibleSnippetIDs: visibleIDs)
            } else {
                nextSelection.insert(snippetID)
                setSelectedSnippets(nextSelection, primary: snippetID, anchor: snippetID, visibleSnippetIDs: visibleIDs)
            }
            return
        }

        setSelectedSnippets([snippetID], primary: snippetID, anchor: snippetID, visibleSnippetIDs: visibleIDs)
    }

    func activeSnippetIDs(for snippetID: UUID? = nil) -> Set<UUID> {
        if let snippetID {
            return selectedSnippetIDs.contains(snippetID) ? selectedSnippetIDs : [snippetID]
        }

        if !selectedSnippetIDs.isEmpty {
            return selectedSnippetIDs
        }

        if let selectedSnippetID {
            return [selectedSnippetID]
        }

        return []
    }

    func snippetDragPayload(for snippetID: UUID) -> String {
        let ids = activeSnippetIDs(for: snippetID)
            .map(\.uuidString)
            .sorted()
            .joined(separator: ",")
        return "snippets:\(ids)"
    }

    func folderDragPayload(for folderID: UUID) -> String {
        "folder:\(folderID.uuidString)"
    }

    func snippetIDs(fromDragPayload payload: String) -> Set<UUID> {
        if payload.hasPrefix("snippet:"),
           let id = UUID(uuidString: String(payload.dropFirst("snippet:".count))) {
            return [id]
        }

        guard payload.hasPrefix("snippets:") else { return [] }
        return Set(payload
            .dropFirst("snippets:".count)
            .split(separator: ",")
            .compactMap { UUID(uuidString: String($0)) })
    }

    func folderID(fromDragPayload payload: String) -> UUID? {
        guard payload.hasPrefix("folder:") else { return nil }
        return UUID(uuidString: String(payload.dropFirst("folder:".count)))
    }

    private func setSelectedSnippets(
        _ snippetIDs: Set<UUID>,
        primary primaryID: UUID?,
        anchor anchorID: UUID?,
        visibleSnippetIDs: [UUID]? = nil
    ) {
        let existingIDs = Set(library.snippets.map(\.id))
        let filteredIDs = snippetIDs.intersection(existingIDs)
        let visibleIDs = visibleSnippetIDs ?? visibleSnippets.map(\.id)
        let nextPrimary = primaryID.flatMap { filteredIDs.contains($0) ? $0 : nil }
            ?? selectedSnippetID.flatMap { filteredIDs.contains($0) ? $0 : nil }
            ?? visibleIDs.first { filteredIDs.contains($0) }
            ?? filteredIDs.first

        isSynchronizingSelection = true
        selectedSnippetIDs = filteredIDs
        selectedSnippetID = nextPrimary
        selectionAnchorSnippetID = anchorID.flatMap { existingIDs.contains($0) ? $0 : nil } ?? nextPrimary
        isSynchronizingSelection = false
    }

    private func synchronizeSelectionWithPrimary() {
        guard !isSynchronizingSelection else { return }

        if let selectedSnippetID {
            selectedSnippetIDs = [selectedSnippetID]
            selectionAnchorSnippetID = selectedSnippetID
        } else {
            selectedSnippetIDs = []
            selectionAnchorSnippetID = nil
        }
    }

    private func pruneSelectionToExistingSnippets() {
        let existingIDs = Set(library.snippets.map(\.id))
        let nextSelection = selectedSnippetIDs.intersection(existingIDs)
        let nextPrimary = selectedSnippetID.flatMap { existingIDs.contains($0) ? $0 : nil }
            ?? library.snippets.first?.id
        let fallbackSelection: Set<UUID> = nextPrimary.map { Set([$0]) } ?? []
        setSelectedSnippets(nextSelection.isEmpty ? fallbackSelection : nextSelection, primary: nextPrimary, anchor: nextPrimary)
    }

    private func pruneSelectionToVisibleSnippets() {
        let visibleIDs = visibleSnippets.map(\.id)
        let visibleIDSet = Set(visibleIDs)
        let nextSelection = selectedSnippetIDs.intersection(visibleIDSet)
        let nextPrimary = selectedSnippetID.flatMap { visibleIDSet.contains($0) ? $0 : nil }
            ?? visibleIDs.first
        let fallbackSelection: Set<UUID> = nextPrimary.map { Set([$0]) } ?? []
        setSelectedSnippets(nextSelection.isEmpty ? fallbackSelection : nextSelection, primary: nextPrimary, anchor: nextPrimary, visibleSnippetIDs: visibleIDs)
    }

    var visibleSnippets: [Snippet] {
        let candidates = selectedSmartCollection.map { SmartCollectionService.snippets(in: $0, library: library) } ?? library.snippets
        let filtered = candidates.filter { snippet in
            let folderMatches = selectedFolderID == nil || snippet.folderID == selectedFolderID
            let tagMatches = selectedTagID.map { snippet.tagIDs.contains($0) } ?? true
            let packageMatches = selectedPackageID == nil || snippet.packageProvenance?.packageID == selectedPackageID
            let channelMatches = selectedChannelID == nil || LibraryChannelService.channelID(for: snippet) == selectedChannelID
            let queryMatches = searchText.isEmpty
                || snippet.title.localizedCaseInsensitiveContains(searchText)
                || snippet.markdown.localizedCaseInsensitiveContains(searchText)
                || snippet.triggers.contains { $0.value.localizedCaseInsensitiveContains(searchText) }
            return folderMatches && tagMatches && packageMatches && channelMatches && queryMatches
        }

        return SnippetOrganizationService.sortedSnippets(filtered, in: library, by: snippetSortOption)
    }

    var recentSnippets: [Snippet] {
        library.snippets.sorted { $0.updatedAt > $1.updatedAt }
    }

    var channelSummaries: [LibraryChannelSummary] {
        LibraryChannelService.summaries(for: library)
    }

    var selectedChannel: LibraryChannel? {
        guard let selectedChannelID else { return nil }
        return library.manifest.channels.first { $0.id == selectedChannelID }
    }

    var selectedSmartCollection: SmartCollection? {
        guard let selectedSmartCollectionID else { return nil }
        return library.manifest.smartCollections.first { $0.id == selectedSmartCollectionID }
    }

    var selectedTag: SnippetTag? {
        guard let selectedTagID else { return nil }
        return library.manifest.tags.first { $0.id == selectedTagID }
    }

    var selectedSnippetCount: Int {
        selectedSnippetIDs.count
    }

    var quickInsertResults: [Snippet] {
        SnippetSearchService.search(library: library, query: quickInsertSearch)
    }

    var quickInsertRecommendations: [SnippetRecommendation] {
        var context = quickInsertContext
        context.query = quickInsertSearch
        return SnippetRecommendationService.recommendations(library: library, context: context)
    }

    func quickInsertSnippet(for recommendation: SnippetRecommendation) -> Snippet? {
        library.snippets.first { $0.id == recommendation.snippetID }
    }

    var quickInsertRecent: [Snippet] {
        library.usageMetrics.sorted { ($0.lastUsedAt ?? .distantPast) > ($1.lastUsedAt ?? .distantPast) }
            .prefix(8).compactMap { metric in library.snippets.first { $0.id == metric.snippetID } }
    }

    var conflictReport: ConflictReport {
        if let cachedConflictReport { return cachedConflictReport }
        let report = ConflictDetector.report(for: library)
        cachedConflictReport = report
        for conflict in report.triggerConflicts {
            for id in conflict.snippetIDs where cachedConflictsBySnippet[id] == nil {
                cachedConflictsBySnippet[id] = conflict
            }
        }
        return report
    }

    var expansionHealthSnapshot: ExpansionHealthSnapshot {
        expansionService.healthSnapshot(library: library)
    }

    var libraryUsageSummary: LibraryUsageSummary {
        LibraryUsageService.summary(metrics: library.usageMetrics)
    }

    var libraryHealthIssues: [LibraryHealthIssue] {
        let minute = Int(Date().timeIntervalSince1970 / 60)
        if let cachedHealthIssues, cachedHealthIssues.minute == minute { return cachedHealthIssues.issues }
        let issues = LibraryHealthService.issues(for: library, conflictReport: conflictReport)
        cachedHealthIssues = (minute, issues)
        return issues
    }

    var snippetSuggestions: [SnippetSuggestion] {
        SnippetSuggestionService.suggestions(for: library)
    }

    var pendingReviewRecords: [SnippetReviewRecord] {
        SnippetReviewService.pendingRecords(in: library)
    }

    var pendingAIDrafts: [AIDraftRecord] {
        AIDraftRetentionPolicy.retainedDrafts(library.manifest.aiDrafts, settings: library.manifest.settings.onDeviceAI)
            .filter { $0.status == .reviewRequired }
            .sorted { $0.createdAt > $1.createdAt }
    }

    var activeTriggerSummary: String {
        let triggers = library.snippets
            .flatMap(\.triggers)
            .map {
                CompiledSnippetMatcher.effectiveTrigger(
                    $0,
                    defaultPrefix: library.manifest.settings.defaultPrefix
                )
            }
            .filter { !$0.isEmpty }

        let preview = triggers.prefix(6).joined(separator: ", ")
        if triggers.count > 6 {
            return "\(preview), +\(triggers.count - 6) more"
        }

        return preview.isEmpty ? "None" : preview
    }

    func createSnippet() {
        let snippet = Snippet(
            title: "Untitled Snippet",
            folderID: selectedFolderID,
            triggers: [SnippetTrigger(kind: .prefix, value: "new", usesDefaultPrefix: true)],
            markdown: "New snippet"
        )
        library.snippets.insert(snippet, at: 0)
        setSelectedSnippets([snippet.id], primary: snippet.id, anchor: snippet.id)
    }

    func selectAllSnippets() {
        selectedFolderID = nil
        selectedSmartCollectionID = nil
        selectedTagID = nil
        selectedPackageID = nil
        selectedChannelID = nil
        pruneSelectionToVisibleSnippets()
    }

    func selectFolder(_ folderID: UUID) {
        selectedFolderID = folderID
        selectedSmartCollectionID = nil
        selectedTagID = nil
        selectedPackageID = nil
        selectedChannelID = nil
        pruneSelectionToVisibleSnippets()
    }

    func selectTag(_ tagID: UUID) {
        selectedTagID = tagID
        selectedSmartCollectionID = nil
        selectedFolderID = nil
        selectedPackageID = nil
        selectedChannelID = nil
        pruneSelectionToVisibleSnippets()
    }

    func selectPackage(_ packageID: UUID) {
        selectedPackageID = packageID
        selectedSmartCollectionID = nil
        selectedFolderID = nil
        selectedTagID = nil
        selectedChannelID = nil
        pruneSelectionToVisibleSnippets()
    }

    func selectChannel(_ channelID: UUID) {
        selectedChannelID = channelID
        selectedSmartCollectionID = nil
        selectedPackageID = nil
        selectedFolderID = nil
        selectedTagID = nil
        pruneSelectionToVisibleSnippets()
    }

    func selectSmartCollection(_ collectionID: UUID) {
        selectedSmartCollectionID = collectionID
        selectedFolderID = nil
        selectedTagID = nil
        selectedPackageID = nil
        selectedChannelID = nil
        pruneSelectionToVisibleSnippets()
    }

    func deleteSelectedSnippet() {
        deleteSnippetIDs(activeSnippetIDs())
    }

    func toggleExpansion() {
        setExpansionEnabled(!library.manifest.settings.expansionEnabled)
    }

    func setExpansionEnabled(_ isEnabled: Bool) {
        guard library.manifest.settings.expansionEnabled != isEnabled else { return }
        library.manifest.settings.expansionEnabled = isEnabled
        expansionService.reconfigure()
        syncExpansionServiceStatus()
    }

    func handleDeepLink(_ url: URL) {
        guard url.scheme == "janus",
              url.host == "snippet",
              let snippetID = UUID(uuidString: url.lastPathComponent),
              library.snippets.contains(where: { $0.id == snippetID })
        else {
            return
        }
        setSelectedSnippets([snippetID], primary: snippetID, anchor: snippetID)
        selectedFolderID = nil
        selectedTagID = nil
        selectedPackageID = nil
        selectedChannelID = nil
        NSApp.activate(ignoringOtherApps: true)
    }

    private func invalidateSyncPreview() {
        previewGeneration &+= 1
        pendingGitHubSyncPreview = nil
        gitHubSyncTimeline = []
        if isPreviewingGitHubSync {
            // An obsolete preview still owns the checkout until its task returns.
            syncState = .unsynced
            syncStatus = "Sync settings changed. The previous preview will be discarded."
        }
    }

    func updateGitHubRemote(_ remote: String) {
        guard !PackageSourcePolicy.containsURLCredentials(remote) else {
            invalidateSyncPreview()
            library.manifest.settings.githubRemote = nil
            syncStatus = "Use a credential helper or SSH key for this repository."
            syncState = .error(syncStatus)
            return
        }
        let trimmed = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed.isEmpty ? nil : trimmed
        guard library.manifest.settings.githubRemote != value else { return }
        invalidateSyncPreview()
        library.manifest.settings.githubRemote = value
    }

    func updateGitHubBranch(_ branch: String) {
        let trimmed = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed.isEmpty ? "main" : trimmed
        guard library.manifest.settings.githubBranch != value else { return }
        invalidateSyncPreview()
        library.manifest.settings.githubBranch = value
    }

    func updateAppearanceMode(_ mode: AppearanceMode) {
        library.manifest.settings.appearanceMode = mode
    }

    func updateAccentColorHex(_ value: String) -> Bool {
        guard let normalized = ThemeColorValidator.normalizedHex(value) else {
            return false
        }

        library.manifest.settings.accentColorHex = normalized
        library.manifest.settings.accentName = JanusAccentName.nearest(toHex: normalized)
        return true
    }

    func updateAccentName(_ name: JanusAccentName) {
        library.manifest.settings.accentName = name
        library.manifest.settings.accentColorHex = name.swatchHex
    }

    func updateTextScale(_ scale: Double) {
        let normalized = UITextScale.normalized(scale)
        guard library.manifest.settings.uiTextScale != normalized else { return }
        library.manifest.settings.uiTextScale = normalized
    }

    func increaseTextScale() {
        updateTextScale(UITextScale.larger(than: library.manifest.settings.uiTextScale))
    }

    func decreaseTextScale() {
        updateTextScale(UITextScale.smaller(than: library.manifest.settings.uiTextScale))
    }

    func resetTextScale() {
        updateTextScale(UITextScale.defaultValue)
    }

    func updateEditorFontFamily(_ family: EditorFontFamily) {
        library.manifest.settings.editorFontFamily = family
    }

    func updateEditorFontSize(_ size: Double) {
        library.manifest.settings.editorFontSize = EditorFontSizeValidator.clamped(size)
    }

    func updateEditorFontAffectsPreview(_ affectsPreview: Bool) {
        library.manifest.settings.editorFontAffectsPreview = affectsPreview
    }

    func updateUIFontSize(_ size: Double) {
        library.manifest.settings.uiFontSize = UIFontSizeValidator.clamped(size)
    }

    func updateUIFontFamily(_ family: EditorFontFamily) {
        library.manifest.settings.uiFontFamily = family
    }

    func startGitHubSync() {
        guard libraryLoadError == nil, !syncOperationInFlight else { return }
        syncOperationInFlight = true
        let remoteURL = library.manifest.settings.githubRemote ?? ""
        let branch = library.manifest.settings.githubBranch
        let localLibrary = library
        gitHubSyncTimeline = []
        syncStatus = "Syncing..."
        syncState = .syncing

        let execute = syncExecutor
        syncOperationTask = Task { [weak self, localLibrary, remoteURL, branch] in
            defer { self?.syncOperationInFlight = false }
            do {
                let result = try await execute(
                    localLibrary,
                    remoteURL,
                    branch, { [weak self] event in
                        Task { @MainActor [weak self] in
                            self?.recordGitHubSyncEvent(event)
                        }
                    }
                )
                await MainActor.run {
                    guard let self else { return }
                    self.isApplyingSyncedLibrary = true
                    let changedDuringSync = self.library != localLibrary
                    self.library = SyncCompletionReconciler.reconcile(base: localLibrary, current: self.library, result: result.library)
                    self.isApplyingSyncedLibrary = false
                    self.pendingGitHubSyncPreview = nil
                    self.gitHubSyncTimeline = result.timeline
                    self.syncStatus = changedDuringSync ? "Sync completed; newer local changes still need syncing" : "Synced with GitHub"
                    self.syncState = changedDuringSync ? .unsynced : .synced
                }
            } catch {
                await MainActor.run {
                    self?.recordGitHubSyncEvent(GitHubSyncTimelineEvent(
                        phase: .pushed,
                        status: .failed,
                        message: error.localizedDescription
                    ))
                    self?.syncStatus = error.localizedDescription
                    self?.syncState = .error(error.localizedDescription)
                }
            }
        }
    }

    func previewGitHubSync() {
        guard libraryLoadError == nil, !syncOperationInFlight else { return }
        syncOperationInFlight = true
        let remoteURL = library.manifest.settings.githubRemote ?? ""
        let branch = library.manifest.settings.githubBranch
        let localLibrary = library
        previewGeneration &+= 1
        let generation = previewGeneration
        gitHubSyncTimeline = []
        isPreviewingGitHubSync = true
        syncStatus = "Building sync preview..."
        syncState = .checking

        syncOperationTask = Task { [weak self, localLibrary, remoteURL, branch] in
            defer {
                self?.syncOperationInFlight = false
                self?.isPreviewingGitHubSync = false
            }
            guard self?.previewGeneration == generation else { return }
            do {
                let result = try await GitHubSyncService.previewWithTimeline(
                    library: localLibrary,
                    remoteURL: remoteURL,
                    branch: branch,
                    onEvent: { [weak self] event in
                        Task { @MainActor [weak self] in
                            guard self?.previewGeneration == generation, self?.isPreviewingGitHubSync == true else { return }
                            self?.recordGitHubSyncEvent(event)
                        }
                    }
                )
                await MainActor.run {
                    guard self?.previewGeneration == generation else { return }
                    self?.pendingGitHubSyncPreview = result.preview
                    self?.gitHubSyncTimeline = result.timeline
                    self?.syncStatus = result.preview.hasBlockingConflicts ? "Resolve sync conflicts before applying" : "Sync preview ready"
                    self?.syncState = result.preview.hasBlockingConflicts ? .error("Resolve sync conflicts before applying") : .unsynced
                }
            } catch {
                await MainActor.run {
                    guard self?.previewGeneration == generation else { return }
                    self?.pendingGitHubSyncPreview = nil
                    self?.recordGitHubSyncEvent(GitHubSyncTimelineEvent(
                        phase: .previewBuilt,
                        status: .failed,
                        message: error.localizedDescription
                    ))
                    self?.syncStatus = error.localizedDescription
                    self?.syncState = .error(error.localizedDescription)
                }
            }
        }
    }

    func resolveGitHubSyncConflict(
        snippetID: UUID,
        choice: GitHubSyncConflictResolutionChoice
    ) {
        guard var preview = pendingGitHubSyncPreview,
              let index = preview.changes.firstIndex(where: { $0.snippetID == snippetID && $0.kind == .conflict })
        else { return }

        let change = preview.changes[index]
        let resolution = GitHubSyncConflictResolution(
            snippetID: snippetID,
            choice: choice,
            mergedTitle: mergedConflictTitle(for: change, choice: choice),
            mergedMarkdown: mergedConflictMarkdown(for: change, choice: choice)
        )
        guard let result = GitHubSyncConflictResolutionService.resolve(
            change: change,
            resolution: resolution,
            in: library,
            defaultPrefix: library.manifest.settings.defaultPrefix
        )
        else { return }

        isApplyingSyncedLibrary = true
        library = result.library
        isApplyingSyncedLibrary = false
        preview.changes[index] = result.previewChange
        preview.warnings.removeAll { $0.contains(change.localTitle ?? change.title) || $0.contains(change.remoteTitle ?? change.title) }
        pendingGitHubSyncPreview = preview
        recordGitHubSyncEvent(result.timelineEvent)

        if preview.hasBlockingConflicts {
            syncStatus = "Resolve remaining sync conflicts before applying"
            syncState = .error("Resolve remaining sync conflicts before applying")
        } else {
            syncStatus = "Sync conflicts resolved; reviewed sync ready"
            syncState = .unsynced
        }
    }

    func updateSelectedSnippet(_ update: (inout Snippet) -> Void) {
        guard let selectedSnippetID,
              let index = library.snippets.firstIndex(where: { $0.id == selectedSnippetID })
        else { return }

        update(&library.snippets[index])
        library.snippets[index].updatedAt = Date()
    }

    func chooseImageForSelectedSnippet(completion: @escaping (SnippetAsset) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .gif, .heic, .tiff]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let imported = try SnippetAssetStore.importImage(from: url, accessibilityDescription: url.deletingPathExtension().lastPathComponent)
            let asset = selectedSnippet?.assets.first(where: { $0.contentHash == imported.contentHash }) ?? imported
            updateSelectedSnippet { snippet in if !snippet.assets.contains(where: { $0.id == asset.id }) { snippet.assets.append(asset) } }
            assetStatus = "Imported \(asset.originalFilename)"
            completion(asset)
        } catch { assetStatus = error.localizedDescription }
    }

    func updateAssetDescription(_ assetID: UUID, description: String) {
        updateSelectedSnippet { snippet in
            guard let index = snippet.assets.firstIndex(where: { $0.id == assetID }) else { return }
            snippet.assets[index].accessibilityDescription = description
        }
    }

    func removeAsset(_ assetID: UUID) {
        updateSelectedSnippet { snippet in
            snippet.assets.removeAll { $0.id == assetID }
            snippet.markdown = snippet.markdown.replacingOccurrences(of: "{{image:\(assetID.uuidString)}}", with: "")
        }
    }

    func updateBuiltInDateFormat(_ format: String) {
        let normalized = format.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }
        library.manifest.settings.builtInDateFormat = normalized
        BuiltInSnippetCatalog.refreshTemplates(in: &library)
    }

    func updateBuiltInTimeFormat(_ format: String) {
        let normalized = format.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }
        library.manifest.settings.builtInTimeFormat = normalized
        BuiltInSnippetCatalog.refreshTemplates(in: &library)
    }

    func updateBuiltInTrigger(_ kind: BuiltInSnippetKind, value: String) {
        guard let snippetIndex = library.snippets.firstIndex(where: { $0.builtInKind == kind }),
              let triggerIndex = library.snippets[snippetIndex].triggers.indices.first
        else { return }

        let defaultPrefix = library.manifest.settings.defaultPrefix
        var normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !defaultPrefix.isEmpty, normalized.hasPrefix(defaultPrefix) {
            normalized.removeFirst(defaultPrefix.count)
        }
        guard !normalized.isEmpty else { return }
        library.snippets[snippetIndex].triggers[triggerIndex].kind = .prefix
        library.snippets[snippetIndex].triggers[triggerIndex].usesDefaultPrefix = true
        library.snippets[snippetIndex].triggers[triggerIndex].value = normalized
        library.snippets[snippetIndex].updatedAt = Date()
    }

    func restoreBuiltInSnippetDefaults() {
        library.manifest.settings.builtInDateFormat = BuiltInSnippetCatalog.defaultDateFormat
        library.manifest.settings.builtInTimeFormat = BuiltInSnippetCatalog.defaultTimeFormat
        for kind in BuiltInSnippetKind.allCases {
            guard let snippetIndex = library.snippets.firstIndex(where: { $0.builtInKind == kind }),
                  let triggerIndex = library.snippets[snippetIndex].triggers.indices.first
            else { continue }
            library.snippets[snippetIndex].triggers[triggerIndex] = SnippetTrigger(
                kind: .prefix,
                value: BuiltInSnippetCatalog.defaultTrigger(for: kind),
                usesDefaultPrefix: true
            )
        }
        BuiltInSnippetCatalog.refreshTemplates(in: &library)
    }

    func addEspansoSampleImport() {
        let yaml = """
        matches:
          - trigger: ":ship"
            replace: "Shipping update sent."
          - trigger: ":sum"
            replace: "{{result}}"
            vars:
              - name: result
                type: shell
                params:
                  cmd: "expr 1 + 1"
        """
        let result = EspansoImporter.importMatches(from: yaml, packageName: "Sample Espanso Package")
        library.snippets.append(contentsOf: result.snippets)
        importWarnings = result.warnings
    }

    func showImportSheet() {
        pendingImportResult = nil
        pendingImportSourceLabel = ""
        pendingPackageUpdateDiff = nil
        pendingUpdatePackageID = nil
        packageImportStatus = ""
        isImportSheetPresented = true
    }

    func previewLocalEspansoImport() {
        let panel = NSOpenPanel()
        panel.title = "Import Espanso YAML or Package"
        panel.message = "Choose an Espanso .yml/.yaml file or a package folder containing package.yml."
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "yml"),
            UTType(filenameExtension: "yaml"),
            .folder
        ].compactMap { $0 }

        guard panel.runModal() == .OK, let url = panel.url else { return }
        isImportingPackage = true
        packageImportStatus = "Reading \(url.lastPathComponent)..."

        do {
            let result = try EspansoPackageInstallService.importLocal(
                url: url,
                defaultPrefix: library.manifest.settings.defaultPrefix
            )
            pendingImportResult = result
            pendingImportSourceLabel = url.lastPathComponent
            importWarnings = result.warnings
            packageImportStatus = "Preview ready"
        } catch {
            packageImportStatus = error.localizedDescription
            pendingImportResult = nil
        }

        isImportingPackage = false
    }

    func previewGitEspansoPackage(url: String, packageName: String?) {
        isImportingPackage = true
        packageImportStatus = "Fetching Git package..."
        pendingImportResult = nil

        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await EspansoPackageInstallService.importGit(
                    url: url,
                    packageName: packageName,
                    defaultPrefix: library.manifest.settings.defaultPrefix
                )
                await MainActor.run {
                    self.pendingImportResult = result
                    self.pendingPackageUpdateDiff = self.packageUpdateDiffForPendingPackage(imported: result)
                    self.pendingImportSourceLabel = packageName?.isEmpty == false ? packageName ?? url : url
                    self.importWarnings = result.warnings
                    self.packageImportStatus = "Preview ready"
                    self.isImportingPackage = false
                }
            } catch {
                await MainActor.run {
                    self.packageImportStatus = error.localizedDescription
                    self.isImportingPackage = false
                }
            }
        }
    }

    func previewHubEspansoPackage(name: String, version: String?) {
        isImportingPackage = true
        packageImportStatus = "Fetching Espanso Hub package..."
        pendingImportResult = nil

        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await EspansoPackageInstallService.importHub(
                    name: name,
                    version: version,
                    defaultPrefix: library.manifest.settings.defaultPrefix
                )
                await MainActor.run {
                    self.pendingImportResult = result
                    self.pendingPackageUpdateDiff = self.packageUpdateDiffForPendingPackage(imported: result)
                    self.pendingImportSourceLabel = name
                    self.importWarnings = result.warnings
                    self.packageImportStatus = "Preview ready"
                    self.isImportingPackage = false
                }
            } catch {
                await MainActor.run {
                    self.packageImportStatus = error.localizedDescription
                    self.isImportingPackage = false
                }
            }
        }
    }

    func commitPendingEspansoImport() {
        guard var result = pendingImportResult else { return }

        if var package = result.packageRecord {
            let existing = library.manifest.packages.first { $0.name == package.name && $0.source == package.source }
            let channelID = existing?.channelID ?? UUID()
            if let existing = library.manifest.packages.first(where: { $0.name == package.name && $0.source == package.source }) {
                captureRollbackSnapshot(for: existing.id)
                package.id = existing.id
                package.isPinned = existing.isPinned
                package.pinnedVersion = existing.isPinned ? (existing.pinnedVersion ?? existing.version) : nil
                library.snippets.removeAll { $0.packageProvenance?.packageID == existing.id }
                library.manifest.packages.removeAll { $0.id == existing.id }
                if let existingChannelID = existing.channelID {
                    library.manifest.channels.removeAll { $0.id == existingChannelID }
                }
                result.warnings.insert("Replaced existing package \(existing.name).", at: 0)
            }

            package.channelID = channelID
            if package.isPinned, package.pinnedVersion == nil {
                package.pinnedVersion = package.version
            }
            package.warnings = result.warnings
            let channel = LibraryChannelService.packageChannel(for: package)
            library.manifest.channels.removeAll { $0.id == channel.id }
            library.manifest.channels.append(channel)
            library.manifest.packages.append(package)
            result.snippets = result.snippets.map { snippet in
                var copy = LibraryChannelService.applyTrustPolicy(channel, to: snippet)
                copy.channelID = channel.id
                if var provenance = copy.packageProvenance {
                    provenance.packageID = package.id
                    provenance.channelID = channel.id
                    copy.packageProvenance = provenance
                }
                return copy
            }
            selectedPackageID = package.id
            selectedFolderID = nil
            selectedTagID = nil
            selectedChannelID = nil
        }

        library.snippets.append(contentsOf: result.snippets)
        if let importedSnippetID = result.snippets.first?.id {
            setSelectedSnippets([importedSnippetID], primary: importedSnippetID, anchor: importedSnippetID)
        }
        importWarnings = result.warnings
        pendingImportResult = nil
        pendingImportSourceLabel = ""
        pendingPackageUpdateDiff = nil
        pendingUpdatePackageID = nil
        packageImportStatus = "Imported \(result.snippets.count) snippets"
        isImportSheetPresented = false
        expansionService.reconfigure()
    }

    func previewPackageUpdate(_ package: PackageRecord) {
        isImportSheetPresented = true
        pendingImportResult = nil
        pendingPackageUpdateDiff = nil
        pendingUpdatePackageID = package.id
        pendingImportSourceLabel = package.name
        importWarnings = []

        guard !package.isPinned else {
            isImportingPackage = false
            packageImportStatus = "Package is pinned at \(package.pinnedVersion ?? package.version ?? "the installed version"). Unpin it before checking for updates."
            return
        }

        switch package.source {
        case let .local(path):
            let url = URL(fileURLWithPath: path)
            isImportingPackage = true
            packageImportStatus = "Reading \(url.lastPathComponent)..."
            do {
                pendingImportResult = try EspansoPackageInstallService.importLocal(
                    url: url,
                    defaultPrefix: library.manifest.settings.defaultPrefix
                )
                pendingPackageUpdateDiff = packageUpdateDiff(for: package, imported: pendingImportResult)
                importWarnings = pendingImportResult?.warnings ?? []
                packageImportStatus = "Preview ready"
            } catch {
                packageImportStatus = error.localizedDescription
            }
            isImportingPackage = false
        case let .git(url):
            previewGitEspansoPackage(url: url, packageName: package.name)
        case let .espansoHub(name):
            previewHubEspansoPackage(name: name, version: nil)
        }
    }

    func uninstallPackage(_ packageID: UUID) {
        let package = library.manifest.packages.first { $0.id == packageID }
        captureRollbackSnapshot(for: packageID)
        library.manifest.packages.removeAll { $0.id == packageID }
        library.snippets.removeAll { $0.packageProvenance?.packageID == packageID }
        if let channelID = package?.channelID {
            library.manifest.channels.removeAll { $0.id == channelID }
            if selectedChannelID == channelID {
                selectedChannelID = nil
            }
        }
        if selectedPackageID == packageID {
            selectedPackageID = nil
        }
        pruneSelectionToExistingSnippets()
        expansionService.reconfigure()
    }

    func setPackagePinned(_ packageID: UUID, isPinned: Bool) {
        guard let index = library.manifest.packages.firstIndex(where: { $0.id == packageID }) else { return }
        library.manifest.packages[index].isPinned = isPinned
        library.manifest.packages[index].pinnedVersion = isPinned ? library.manifest.packages[index].version : nil

        if let channelID = library.manifest.packages[index].channelID,
           let channelIndex = library.manifest.channels.firstIndex(where: { $0.id == channelID }) {
            library.manifest.channels[channelIndex].updatePolicy = isPinned ? .pinned : .manual
        }
    }

    func packageRollbackSnapshot(for packageID: UUID) -> PackageRollbackSnapshot? {
        PackageRollbackService.latestSnapshot(
            for: packageID,
            in: library.manifest.packageRollbackSnapshots
        )
    }

    func rollbackPackage(_ packageID: UUID) {
        guard let snapshot = packageRollbackSnapshot(for: packageID) else { return }
        restorePackage(from: snapshot)
    }

    func rollbackPackage(snapshotID: UUID) {
        guard let snapshot = library.manifest.packageRollbackSnapshots.first(where: { $0.id == snapshotID }) else { return }
        restorePackage(from: snapshot)
    }

    private func restorePackage(from snapshot: PackageRollbackSnapshot) {
        let restoredIDs = Set(snapshot.snippets.map(\.id))
        guard restoredIDs.count == snapshot.snippets.count,
              snapshot.snippets.allSatisfy({ $0.packageProvenance?.packageID == snapshot.package.id }),
              snapshot.channel == nil || snapshot.channel?.id == snapshot.package.channelID,
              !library.manifest.packages.contains(where: {
                  $0.id != snapshot.package.id && $0.channelID != nil && $0.channelID == snapshot.package.channelID
              }),
              !library.snippets.contains(where: { restoredIDs.contains($0.id) && $0.packageProvenance?.packageID != snapshot.package.id })
        else {
            packageImportStatus = "This rollback snapshot does not match the installed package."
            return
        }
        captureRollbackSnapshot(for: snapshot.package.id)
        var updated = library
        let previousIDs = Set(updated.snippets.filter { $0.packageProvenance?.packageID == snapshot.package.id }.map(\.id))
        updated.manifest.actionPermissionGrants.removeAll { previousIDs.contains($0.snippetID) || restoredIDs.contains($0.snippetID) }
        var package = snapshot.package
        if package.trust == .trusted { package.trust = .packageReviewRequired }
        updated.manifest.packages.removeAll { $0.id == package.id }
        updated.manifest.packages.append(package)
        if var channel = snapshot.channel {
            if channel.trustPolicy == .inheritSnippetTrust { channel.trustPolicy = .reviewRequired }
            updated.manifest.channels.removeAll { $0.id == channel.id }
            updated.manifest.channels.append(channel)
        }
        updated.snippets.removeAll { $0.packageProvenance?.packageID == package.id }
        updated.snippets += snapshot.snippets.map { snippet in
            var restored = snippet
            if restored.trust == .trusted { restored.trust = .packageReviewRequired }
            restored.action?.lastResult = nil
            return restored
        }
        library = updated
        selectedPackageID = snapshot.package.id
        selectedFolderID = nil
        selectedTagID = nil
        selectedChannelID = nil
        if let restoredSnippetID = snapshot.snippets.first?.id ?? library.snippets.first?.id {
            setSelectedSnippets([restoredSnippetID], primary: restoredSnippetID, anchor: restoredSnippetID)
        }
        packageImportStatus = "Restored \(snapshot.package.title) from rollback snapshot."
        expansionService.reconfigure()
    }

    func trustPackage(_ packageID: UUID) {
        guard let index = library.manifest.packages.firstIndex(where: { $0.id == packageID }) else { return }
        library.manifest.packages[index].trust = .trusted
        if let channelID = library.manifest.packages[index].channelID,
           let channelIndex = library.manifest.channels.firstIndex(where: { $0.id == channelID }) {
            library.manifest.channels[channelIndex].trustPolicy = .inheritSnippetTrust
        }
        for snippetIndex in library.snippets.indices where library.snippets[snippetIndex].packageProvenance?.packageID == packageID {
            if library.snippets[snippetIndex].trust == .packageReviewRequired {
                library.snippets[snippetIndex].trust = .trusted
            }
        }
        expansionService.reconfigure()
    }

    /// The reverse of `trustPackage`: the package and its trusted snippets go back to review-required.
    func revokePackageTrust(_ packageID: UUID) {
        guard let index = library.manifest.packages.firstIndex(where: { $0.id == packageID }) else { return }
        library.manifest.packages[index].trust = .packageReviewRequired
        if let channelID = library.manifest.packages[index].channelID,
           let channelIndex = library.manifest.channels.firstIndex(where: { $0.id == channelID }) {
            library.manifest.channels[channelIndex].trustPolicy = .reviewRequired
        }
        for snippetIndex in library.snippets.indices where library.snippets[snippetIndex].packageProvenance?.packageID == packageID {
            if library.snippets[snippetIndex].trust == .trusted {
                library.snippets[snippetIndex].trust = .packageReviewRequired
            }
        }
        expansionService.reconfigure()
    }

    func addTeamChannelSubscription() {
        let base = "Team Library"
        let existingNames = Set(library.manifest.channels.map(\.name))
        var name = base
        var suffix = 2
        while existingNames.contains(name) {
            name = "\(base) \(suffix)"
            suffix += 1
        }

        let channel = LibraryChannel(
            name: name,
            kind: .team,
            trustPolicy: .reviewRequired,
            editRights: .readOnly,
            updatePolicy: .manual,
            owner: LibraryChannelOwner(name: "Team"),
            provenanceNote: "Read-only shared channel subscription."
        )
        library.manifest.channels.append(channel)
        selectedChannelID = channel.id
        selectedPackageID = nil
        selectedFolderID = nil
        selectedTagID = nil
    }

    func unsubscribeChannel(_ channelID: UUID) {
        guard channelID != LibraryChannelService.personalChannelID else { return }
        library.manifest.channels.removeAll { $0.id == channelID }
        library.manifest.packages.removeAll { $0.channelID == channelID }
        library.snippets.removeAll { LibraryChannelService.channelID(for: $0) == channelID }
        if selectedChannelID == channelID {
            selectedChannelID = nil
        }
        pruneSelectionToExistingSnippets()
        expansionService.reconfigure()
    }

    func trustSelectedAction() {
        updateSelectedSnippet { snippet in
            snippet.trust = .trusted
        }
    }

    func requestNewSnippet() {
        let channelID = selectedChannelID ?? LibraryChannelService.personalChannelID
        _ = SnippetReviewService.requestSnippet(
            title: "New snippet request",
            body: "Describe the snippet text, trigger, and intended app scope.",
            channelID: channelID,
            requester: "Local user",
            records: &library.manifest.reviewRecords
        )
    }

    func flagSelectedSnippetOutdated() {
        guard let snippet = selectedSnippet else { return }
        let channelID = LibraryChannelService.channelID(for: snippet)
        _ = SnippetReviewService.flagOutdated(
            snippet: snippet,
            channelID: channelID,
            note: "Marked outdated from Janus.",
            requester: "Local user",
            records: &library.manifest.reviewRecords
        )
    }

    func requestSelectedSnippetPromotion() {
        guard let snippet = selectedSnippet else { return }
        let channelID = selectedChannelID ?? LibraryChannelService.channelID(for: snippet)
        _ = SnippetReviewService.requestPromotion(
            snippet: snippet,
            channelID: channelID,
            note: "Promote this local snippet to the selected shared channel.",
            requester: "Local user",
            records: &library.manifest.reviewRecords
        )
    }

    func createReviewForSelectedSnippet() {
        guard let snippet = selectedSnippet else { return }
        _ = SnippetReviewService.reviewImportedSnippet(
            snippet: snippet,
            channelID: LibraryChannelService.channelID(for: snippet),
            note: "Review imported snippet before use.",
            records: &library.manifest.reviewRecords
        )
    }

    func approveReview(_ recordID: UUID) {
        SnippetReviewService.approve(
            recordID,
            reviewer: "Local reviewer",
            note: "Approved review record. Snippet trust remains controlled separately.",
            records: &library.manifest.reviewRecords
        )
    }

    func rejectReview(_ recordID: UUID) {
        SnippetReviewService.reject(
            recordID,
            reviewer: "Local reviewer",
            note: "Rejected review record.",
            records: &library.manifest.reviewRecords
        )
    }

    func addReviewNote(_ recordID: UUID, note: String) {
        SnippetReviewService.addNote(recordID, note: note, records: &library.manifest.reviewRecords)
    }

    func reviewRecords(for snippetID: UUID) -> [SnippetReviewRecord] {
        SnippetReviewService.records(for: snippetID, in: library)
    }

    func pendingReviewCount(for channelID: UUID) -> Int {
        SnippetReviewService.records(in: channelID, library: library)
            .filter { $0.status == .pending }
            .count
    }

    func pendingReviewCount(for package: PackageRecord) -> Int {
        guard let channelID = package.channelID else { return 0 }
        return pendingReviewCount(for: channelID)
    }

    func rollbackSnapshotCount(for packageID: UUID) -> Int {
        library.manifest.packageRollbackSnapshots.filter { $0.package.id == packageID }.count
    }

    func showDiagnostics() {
        isDiagnosticsPresented = true
        syncExpansionServiceStatus()
    }

    func showLibraryHealth() {
        isLibraryHealthPresented = true
    }

    func showQuickInsert() {
        quickInsertSearch = ""
        let settings = library.manifest.settings
        quickInsertContext = RecommendationContext(
            focusedApplication: FocusedApplication.current(),
            clipboardText: settings.clipboardRecommendationsEnabled ? NSPasteboard.general.string(forType: .string) : nil
        )
        isQuickInsertPresented = true
    }

    func useSelectionForQuickInsert() {
        expansionService.captureSelectedText(from: quickInsertContext.focusedApplication) { [weak self] text, application, _ in
            guard let self else { return }
            self.quickInsertContext.selectedText = text
            self.quickInsertContext.focusedApplication = application ?? self.quickInsertContext.focusedApplication
        }
    }

    func showSnippetTestHarness() {
        isSnippetTestPresented = true
    }

    func showSelectionTransform() {
        selectionTransformStatus = "Capturing selected text..."
        selectionTransformSourceText = ""
        expansionService.captureSelectedText { [weak self] text, application, message in
            guard let self else { return }
            self.selectionTransformFocusedApplication = application
            self.selectionTransformSourceText = text ?? ""
            self.selectionTransformStatus = message ?? "Selection transform ready"
            self.isSelectionTransformPresented = true
            self.syncExpansionServiceStatus()
        }
    }

    func showAIDrafting() {
        aiDraftStatus = library.manifest.settings.aiAssistance.isEnabled
            ? "Review AI output before saving or inserting"
            : "AI assistance is off"
        aiDraftKind = .snippetDraft
        aiDraftSourceSnippetID = selectedSnippetID
        if let snippet = selectedSnippet {
            aiDraftInput = snippet.markdown
        }
        isAIDraftingPresented = true
    }

    func showAIDraftingFromSelection(kind: AIDraftKind) {
        aiDraftStatus = "Capturing selected text for AI review..."
        aiDraftKind = kind
        aiDraftPrompt = defaultAIPrompt(for: kind)
        aiDraftInput = ""
        aiDraftSourceSnippetID = nil
        expansionService.captureSelectedText { [weak self] text, _, message in
            guard let self else { return }
            self.aiDraftInput = text ?? ""
            self.aiDraftStatus = text?.isEmpty == false
                ? "Selected text captured. Review before creating a draft."
                : (message ?? "No selected text captured.")
            self.isAIDraftingPresented = true
            self.syncExpansionServiceStatus()
        }
    }

    func setAIAssistanceEnabled(_ enabled: Bool) {
        library.manifest.settings.aiAssistance.isEnabled = enabled
        aiDraftStatus = enabled ? aiProviderAvailabilityDescription : "AI assistance is off"
    }

    func updateAIProviderName(_ value: String) {
        let provider = value.trimmingCharacters(in: .whitespacesAndNewlines)
        library.manifest.settings.aiAssistance.providerName = provider
        if provider == AIAssistanceSettings.appleFoundationModelsProviderName {
            library.manifest.settings.aiAssistance.modelName = AppleFoundationModelDraftingService.modelName
            library.manifest.settings.aiAssistance.endpointDescription = "On device"
            library.manifest.settings.aiAssistance.apiKeyReference = nil
        }
        aiDraftStatus = aiProviderAvailabilityDescription
    }

    func updateAIModelName(_ value: String) {
        library.manifest.settings.aiAssistance.modelName = value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func updateAIEndpointDescription(_ value: String) {
        library.manifest.settings.aiAssistance.endpointDescription = value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func updateAIKeyReference(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        library.manifest.settings.aiAssistance.apiKeyReference = trimmed.isEmpty ? nil : trimmed
    }

    func createAIDraft() {
        guard !isCreatingAIDraft else { return }
        let request = AIDraftRequest(
            kind: aiDraftKind,
            prompt: aiDraftPrompt,
            inputText: aiDraftInput,
            sourceSnippetID: aiDraftSourceSnippetID,
            defaultPrefix: library.manifest.settings.defaultPrefix
        )
        let settings = library.manifest.settings.aiAssistance

        if settings.usesAppleFoundationModels {
#if canImport(FoundationModels)
            guard settings.isEnabled else {
                aiDraftStatus = "AI assistance is disabled."
                return
            }
            guard settings.isConfigured else {
                aiDraftStatus = "Select the Apple Intelligence system model before creating a draft."
                return
            }
            isCreatingAIDraft = true
            aiDraftStatus = "Creating an on-device draft for review..."
            aiDraftTask = Task { [weak self, request] in
                let result = await AppleFoundationModelDraftingService.createDraft(request: request)
                guard let self, !Task.isCancelled else { return }
                self.isCreatingAIDraft = false
                self.aiDraftTask = nil
                self.applyAIDraftGenerationResult(result)
            }
#else
            aiDraftStatus = "Apple Intelligence drafting is unavailable in this build."
#endif
            return
        }

        applyAIDraftGenerationResult(AIAssistanceService.createDraft(request: request, settings: settings))
    }

    func cancelAIDraftGeneration() {
        guard isCreatingAIDraft else { return }
        aiDraftTask?.cancel()
        aiDraftTask = nil
        isCreatingAIDraft = false
        aiDraftStatus = "On-device draft generation canceled."
    }

    var aiProviderAvailabilityDescription: String {
        let settings = library.manifest.settings.aiAssistance
        if settings.usesAppleFoundationModels {
#if canImport(FoundationModels)
            return AppleFoundationModelDraftingService.availabilityDescription()
#else
            return "Apple Intelligence drafting is unavailable in this build."
#endif
        }
        return settings.isConfigured
            ? "Configuration is complete. Drafts still require review."
            : "AI assistance requires provider setup."
    }

    private func applyAIDraftGenerationResult(_ result: AIDraftGenerationStatus) {
        switch result {
        case let .ready(draft):
            library.manifest.aiDrafts.insert(retainedAIDraft(draft), at: 0)
            aiDraftStatus = "Draft ready for review"
        case let .blocked(message):
            aiDraftStatus = message
        }
    }

    func dismissAIDraft(_ draftID: UUID) {
        updateAIDraft(draftID, status: .dismissed)
    }

    func saveAIDraftAsSnippet(_ draftID: UUID) {
        guard let draft = library.manifest.aiDrafts.first(where: { $0.id == draftID }) else { return }
        let snippet = AIAssistanceService.snippet(from: draft, defaultPrefix: library.manifest.settings.defaultPrefix)
        library.snippets.insert(snippet, at: 0)
        setSelectedSnippets([snippet.id], primary: snippet.id, anchor: snippet.id)
        updateAIDraft(draftID, status: .saved)
        aiDraftStatus = "Saved AI draft as snippet"
        expansionService.reconfigure()
    }

    func insertAIDraft(_ draftID: UUID) {
        guard let draft = library.manifest.aiDrafts.first(where: { $0.id == draftID }) else { return }
        let snippet = AIAssistanceService.snippet(from: draft, defaultPrefix: library.manifest.settings.defaultPrefix)
        expansionService.insertSnippet(snippet, prefersRichPaste: library.manifest.settings.richPasteEnabled)
        updateAIDraft(draftID, status: .inserted)
        aiDraftStatus = "Inserted reviewed AI draft"
        syncExpansionServiceStatus()
    }

    private func updateAIDraft(_ draftID: UUID, status: AIDraftStatus) {
        guard let index = library.manifest.aiDrafts.firstIndex(where: { $0.id == draftID }) else { return }
        library.manifest.aiDrafts[index] = AIAssistanceService.mark(library.manifest.aiDrafts[index], status: status)
    }

    private func defaultAIPrompt(for kind: AIDraftKind) -> String {
        switch kind {
        case .snippetDraft:
            return "Draft a reusable snippet"
        case .rewriteSelection:
            return "Rewrite the selected text clearly while preserving meaning"
        case .summarizeSelection:
            return "Summarize the selected text"
        case .variants:
            return "Create concise variants of the selected text"
        case .triggerSuggestions:
            return "Suggest short trigger names for this text"
        }
    }

    func insertQuickSnippet(_ snippet: Snippet) {
        isQuickInsertPresented = false
        selectedSnippetID = snippet.id
        expansionService.insertSnippet(
            snippet,
            prefersRichPaste: library.manifest.settings.richPasteEnabled,
            focusedApplication: quickInsertContext.focusedApplication
        )
        isExpansionFormPresented = expansionService.pendingFormRequest != nil
        syncExpansionServiceStatus()
    }

    func replaceSelectionWithTransform(_ kind: TextTransformKind, sourceText: String) throws {
        let result = try TextTransformService.apply(kind, to: sourceText)
        isSelectionTransformPresented = false
        expansionService.replaceSelection(with: result.text, focusedApplication: selectionTransformFocusedApplication)
        syncExpansionServiceStatus()
    }

    func submitExpansionForm(values: [String: String]) {
        expansionService.submitPendingForm(values: values)
        isExpansionFormPresented = expansionService.pendingFormRequest != nil
        syncExpansionServiceStatus()
    }

    func cancelExpansionForm() {
        expansionService.cancelPendingForm()
        isExpansionFormPresented = false
        syncExpansionServiceStatus()
    }

    func clearDiagnostics() {
        expansionService.clearDiagnostics()
        syncExpansionServiceStatus()
    }

    func resetUsageMetrics() {
        LibraryUsageService.reset(metrics: &library.usageMetrics)
    }

    func setUsageTrackingEnabled(_ isEnabled: Bool) {
        library.manifest.settings.usageTrackingEnabled = isEnabled
    }

    func setSnippetSuggestionsEnabled(_ isEnabled: Bool) {
        library.manifest.settings.snippetSuggestionsEnabled = isEnabled
    }

    func dismissSuggestion(_ suggestion: SnippetSuggestion) {
        guard !library.manifest.settings.dismissedSuggestionIDs.contains(suggestion.id) else { return }
        library.manifest.settings.dismissedSuggestionIDs.append(suggestion.id)
    }

    func resolutionPlan(for suggestion: SnippetSuggestion) -> SnippetSuggestionResolutionPlan? {
        SnippetSuggestionResolutionService.plan(for: suggestion, in: library)
    }

    func aiHealthResolutionAvailability(
        for suggestion: SnippetSuggestion
    ) -> HealthAIResolutionAvailability {
        guard AIHealthResolutionService.request(for: suggestion, in: library) != nil else {
            return HealthAIResolutionAvailability(isEligible: false, isEnabled: false, message: "")
        }

        let settings = library.manifest.settings.aiAssistance
        let modelAvailability = AppleFoundationModelHealthResolutionService.availability()
        switch AIHealthResolutionService.configurationState(
            settings: settings,
            isSystemModelAvailable: modelAvailability.isAvailable
        ) {
        case .disabled:
            return HealthAIResolutionAvailability(
                isEligible: true,
                isEnabled: false,
                message: "Turn on AI-assisted drafting in Settings to use Resolve with AI."
            )
        case .appleIntelligenceRequired:
            return HealthAIResolutionAvailability(
                isEligible: true,
                isEnabled: false,
                message: "Select Apple Intelligence in AI Settings to use Resolve with AI."
            )
        case .incomplete:
            return HealthAIResolutionAvailability(
                isEligible: true,
                isEnabled: false,
                message: "Finish Apple Intelligence setup in AI Settings."
            )
        case .modelUnavailable:
            return HealthAIResolutionAvailability(
                isEligible: true,
                isEnabled: false,
                message: modelAvailability.message
            )
        case .ready:
            return HealthAIResolutionAvailability(
                isEligible: true,
                isEnabled: true,
                message: modelAvailability.message
            )
        }
    }

    func generateAIHealthResolution(for suggestion: SnippetSuggestion) {
        guard healthAIResolutionTask == nil,
              let request = AIHealthResolutionService.request(for: suggestion, in: library)
        else {
            return
        }
        let availability = aiHealthResolutionAvailability(for: suggestion)
        guard availability.isEnabled else {
            healthAIStatusBySuggestionID[suggestion.id] = availability.message
            return
        }

        healthAIRequest = nil
        healthAIProposal = nil
        healthAIStatusBySuggestionID[suggestion.id] = nil
        healthAIResolvingSuggestionID = suggestion.id
        healthAIResolutionTask = Task { [weak self, request] in
            let result = await AppleFoundationModelHealthResolutionService.generate(request: request)
            guard let self, !Task.isCancelled else { return }
            self.healthAIResolutionTask = nil
            self.healthAIResolvingSuggestionID = nil

            switch result {
            case let .ready(proposal):
                do {
                    _ = try AIHealthResolutionService.validate(proposal, for: request, in: self.library)
                    self.healthAIRequest = request
                    self.healthAIProposal = proposal
                } catch {
                    self.healthAIStatusBySuggestionID[suggestion.id] = self.healthAIValidationMessage(for: error)
                }
            case let .blocked(message):
                self.healthAIStatusBySuggestionID[suggestion.id] = message
            }
        }
    }

    func cancelAIHealthResolution() {
        healthAIResolutionTask?.cancel()
        healthAIResolutionTask = nil
        healthAIResolvingSuggestionID = nil
        healthAIRequest = nil
        healthAIProposal = nil
    }

    func cancelAIHealthProposal(for suggestionID: String) {
        if healthAIResolvingSuggestionID == suggestionID {
            cancelAIHealthResolution()
        } else if healthAIProposal?.suggestionID == suggestionID {
            healthAIRequest = nil
            healthAIProposal = nil
        }
        healthAIStatusBySuggestionID[suggestionID] = nil
    }

    func applyAIHealthProposal(for suggestionID: String) {
        guard let request = healthAIRequest,
              let proposal = healthAIProposal,
              request.suggestionID == suggestionID,
              proposal.suggestionID == suggestionID
        else {
            return
        }

        do {
            _ = try AIHealthResolutionService.apply(proposal, for: request, to: &library)
            healthAIRequest = nil
            healthAIProposal = nil
            healthAIStatusBySuggestionID[suggestionID] = nil
            expansionService.reconfigure()
        } catch {
            healthAIRequest = nil
            healthAIProposal = nil
            healthAIStatusBySuggestionID[suggestionID] = healthAIValidationMessage(for: error)
        }
    }

    @discardableResult
    func applySuggestionResolution(
        _ plan: SnippetSuggestionResolutionPlan
    ) throws -> SnippetSuggestionResolutionOutcome {
        let outcome = try SnippetSuggestionResolutionService.apply(plan, to: &library)
        setSelectedSnippets(
            [outcome.selectedSnippetID],
            primary: outcome.selectedSnippetID,
            anchor: outcome.selectedSnippetID
        )
        expansionService.reconfigure()
        return outcome
    }

    func applySuggestion(_ suggestion: SnippetSuggestion) {
        if let snippetID = suggestion.snippetID {
            setSelectedSnippets([snippetID], primary: snippetID, anchor: snippetID)
            selectedFolderID = nil
            selectedTagID = nil
            selectedPackageID = nil
            isLibraryHealthPresented = false
        }
    }

    private func healthAIValidationMessage(for error: Error) -> String {
        guard let validationError = error as? AIHealthResolutionValidationError else {
            return "Janus could not validate this AI proposal. Nothing was changed."
        }
        switch validationError {
        case .staleLibrary:
            return "The affected snippets changed while the proposal was being prepared. Generate a new proposal."
        case .unknownSnippetID, .incompleteProposal, .invalidTitle, .invalidTrigger, .triggerCollision, .protectedSnippet:
            return "Apple Intelligence returned a proposal that did not pass Janus safety checks. Nothing was changed."
        }
    }

    func selectHealthIssue(_ issue: LibraryHealthIssue) {
        guard let snippetID = issue.snippetID else { return }
        setSelectedSnippets([snippetID], primary: snippetID, anchor: snippetID)
        selectedFolderID = nil
        selectedTagID = nil
        selectedPackageID = nil
        isLibraryHealthPresented = false
    }

    func conflict(containing snippetID: UUID) -> TriggerConflict? {
        _ = conflictReport
        return cachedConflictsBySnippet[snippetID]
    }

    func renameConflictingTrigger(snippetID: UUID) {
        guard let conflict = conflict(containing: snippetID),
              ConflictResolutionService.renameConflictingTrigger(
                snippetID: snippetID,
                conflictTrigger: conflict.trigger,
                in: &library
              ) != nil
        else { return }

        selectedSnippetID = snippetID
        expansionService.reconfigure()
    }

    func disableConflictSnippet(snippetID: UUID) {
        guard ConflictResolutionService.disableSnippet(snippetID: snippetID, in: &library) else { return }
        selectedSnippetID = snippetID
        expansionService.reconfigure()
    }

    func scopeConflictSnippetToCurrentApp(snippetID: UUID) {
        guard let app = chooseScopeApplication(),
              ConflictResolutionService.scopeSnippetToFocusedApp(
                snippetID: snippetID,
                focusedApplication: app,
                in: &library
              )
        else { return }

        selectedSnippetID = snippetID
        expansionService.reconfigure()
    }

    func keepTrustedLocalForConflict(snippetID: UUID) {
        guard let conflict = conflict(containing: snippetID),
              !ConflictResolutionService.keepTrustedLocal(conflict: conflict, in: &library).isEmpty
        else { return }

        selectedSnippetID = snippetID
        expansionService.reconfigure()
    }

    func currentAppScopeEvaluation(for snippet: Snippet) -> AppScopeEvaluation {
        AppScopeEvaluationService.evaluate(
            snippet: snippet,
            focusedApplication: currentFocusedApplication()
        )
    }

    func actionPermissionGrant(for snippet: Snippet) -> ActionPermissionGrant? {
        ActionPermissionGrantService.grant(
            for: snippet.id,
            grants: library.manifest.actionPermissionGrants
        )
    }

    func actionExecutionPolicy(for snippet: Snippet) -> ActionExecutionPolicy {
        ActionPermissionGrantService.policy(
            for: snippet,
            grants: library.manifest.actionPermissionGrants
        )
    }

    func recentActionLogs(for snippetID: UUID, limit: Int = 3) -> [ActionExecutionLog] {
        Array(expansionService.actionExecutionLogs
            .filter { $0.snippetID == snippetID }
            .suffix(limit)
            .reversed())
    }

    func grantActionCapabilities(for snippet: Snippet) {
        let requested = ActionExecutionService.requestedCapabilities(for: snippet)
        let keyMacroAnalysis = snippet.action
            .flatMap(KeyMacroSemantics.definition(for:))
            .map(KeyMacroSemantics.analyze)
        let allowsHighRiskMacro = keyMacroAnalysis?.risk == .reviewRequired
        ActionPermissionGrantService.grant(
            snippetID: snippet.id,
            capabilities: requested,
            allowsReviewedHighRiskKeyMacros: allowsHighRiskMacro,
            grants: &library.manifest.actionPermissionGrants
        )
    }

    func revokeActionCapabilities(for snippetID: UUID) {
        ActionPermissionGrantService.revoke(
            snippetID: snippetID,
            grants: &library.manifest.actionPermissionGrants
        )
    }

    private func recordUsageEvent(_ event: SnippetUsageEvent) {
        guard library.manifest.settings.usageTrackingEnabled else { return }
        isRecordingUsageMetric = true
        LibraryUsageService.record(event, metrics: &library.usageMetrics)
        isRecordingUsageMetric = false
    }

    private func currentFocusedApplication() -> FocusedApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return FocusedApplication(
            bundleIdentifier: app.bundleIdentifier,
            processName: app.localizedName ?? app.executableURL?.lastPathComponent ?? "Unknown"
        )
    }

    func addBlankAppScope() {
        updateSelectedSnippet { snippet in
            snippet.appScopes.append(AppScopeRule(processNameRegex: ".*", isEnabled: true))
        }
    }

    private func chooseScopeApplication() -> FocusedApplication? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Allow App"
        panel.message = "Limit this snippet to the selected app. Deny rules take precedence."
        guard panel.runModal() == .OK, let url = panel.url,
              let identifier = Bundle(url: url)?.bundleIdentifier else { return nil }
        return FocusedApplication(bundleIdentifier: identifier, processName: url.deletingPathExtension().lastPathComponent)
    }

    func captureCurrentAppScope() {
        guard let snippetID = selectedSnippetID, let app = chooseScopeApplication() else { return }
        _ = ConflictResolutionService.scopeSnippetToFocusedApp(snippetID: snippetID, focusedApplication: app, in: &library)
    }

    func updateAppScope(_ scope: AppScopeRule, update: (inout AppScopeRule) -> Void) {
        updateSelectedSnippet { snippet in
            guard let index = snippet.appScopes.firstIndex(of: scope) else { return }
            update(&snippet.appScopes[index])
        }
    }

    func deleteAppScope(_ scope: AppScopeRule) {
        updateSelectedSnippet { snippet in
            snippet.appScopes.removeAll { $0 == scope }
        }
    }

    func moveSelectedSnippet(to folder: SnippetFolder) {
        moveSnippetIDs(activeSnippetIDs(), toFolderID: folder.id)
    }

    func moveSnippetIDs(_ snippetIDs: Set<UUID>, toFolderID folderID: UUID?) {
        let changed = SnippetOrganizationService.moveSnippets(snippetIDs, toFolder: folderID, in: &library)
        if changed > 0 {
            pruneSelectionToVisibleSnippets()
        }
    }

    func addTag(_ tagID: UUID, to snippetIDs: Set<UUID>) {
        let changed = SnippetOrganizationService.addTag(tagID, to: snippetIDs, in: &library)
        if changed > 0 {
            pruneSelectionToVisibleSnippets()
        }
    }

    func removeTag(_ tagID: UUID, from snippetIDs: Set<UUID>) {
        let changed = SnippetOrganizationService.removeTag(tagID, from: snippetIDs, in: &library)
        if changed > 0 {
            pruneSelectionToVisibleSnippets()
        }
    }

    func deleteSnippetIDs(_ snippetIDs: Set<UUID>) {
        // Deleted snippets go to Recently Deleted first, so they can be restored.
        history.moveToTrash(library.snippets.filter { snippetIDs.contains($0.id) }, library: library)
        let changed = SnippetOrganizationService.deleteSnippets(snippetIDs, in: &library)
        guard changed > 0 else { return }
        pruneSelectionToExistingSnippets()
        expansionService.reconfigure()
    }

    func createFolder(parentID: UUID? = nil) {
        let folder = SnippetFolder(
            name: parentID == nil ? "New Folder" : "New Subfolder",
            parentID: parentID,
            sortOrder: nextFolderSortOrder(parentID: parentID)
        )
        library.manifest.folders.append(folder)
        selectFolder(folder.id)
    }

    func createTag() {
        let existingNames = Set(library.manifest.tags.map(\.name))
        var name = "New Tag"
        var suffix = 2
        while existingNames.contains(name) {
            name = "New Tag \(suffix)"
            suffix += 1
        }

        let tag = SnippetTag(name: name, colorHex: nextTagColorHex())
        library.manifest.tags.append(tag)
        selectTag(tag.id)
    }

    func renameFolder(_ folderID: UUID, to name: String) {
        guard let index = library.manifest.folders.firstIndex(where: { $0.id == folderID }) else { return }
        library.manifest.folders[index].name = name
    }

    func renameTag(_ tagID: UUID, to name: String) {
        guard let index = library.manifest.tags.firstIndex(where: { $0.id == tagID }) else { return }
        library.manifest.tags[index].name = name
    }

    func deleteTag(_ tagID: UUID) {
        SnippetOrganizationService.deleteTag(tagID, in: &library)
        if selectedTagID == tagID {
            selectedTagID = nil
        }
        pruneSelectionToVisibleSnippets()
    }

    func deleteFolder(_ folderID: UUID) {
        let childIDs = descendantFolderIDs(of: folderID)
        let deletedIDs = Set(childIDs + [folderID])
        SnippetOrganizationService.deleteFolder(folderID, in: &library)
        if selectedFolderID.map(deletedIDs.contains) == true {
            selectedFolderID = nil
        }
        pruneSelectionToVisibleSnippets()
    }

    func childFolders(of parentID: UUID?) -> [SnippetFolder] {
        library.manifest.folders
            .filter { $0.parentID == parentID }
            .sorted {
                if $0.sortOrder == $1.sortOrder {
                    return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                }
                return $0.sortOrder < $1.sortOrder
            }
    }

    func moveFolder(_ folderID: UUID, toParent parentID: UUID?) {
        guard folderID != parentID,
              !descendantFolderIDs(of: folderID).contains(parentID ?? UUID()),
              let index = library.manifest.folders.firstIndex(where: { $0.id == folderID })
        else { return }

        library.manifest.folders[index].parentID = parentID
        library.manifest.folders[index].sortOrder = nextFolderSortOrder(parentID: parentID)
        selectedFolderID = folderID
    }

    private func descendantFolderIDs(of folderID: UUID) -> [UUID] {
        let children = library.manifest.folders.filter { $0.parentID == folderID }.map(\.id)
        return children + children.flatMap(descendantFolderIDs)
    }

    private func nextFolderSortOrder(parentID: UUID?) -> Int {
        (library.manifest.folders
            .filter { $0.parentID == parentID }
            .map(\.sortOrder)
            .max() ?? -1) + 1
    }

    private func nextTagColorHex() -> String {
        let colors = ["#D92D20", "#F79009", "#FEC84B", "#12B76A", "#15B8A6", "#2E90FA", "#6172F3", "#EE46BC"]
        return colors[library.manifest.tags.count % colors.count]
    }

    func updateTrigger(_ triggerID: UUID, update: (inout SnippetTrigger) -> Void) {
        updateSelectedSnippet { snippet in
            guard let index = snippet.triggers.firstIndex(where: { $0.id == triggerID }) else { return }
            update(&snippet.triggers[index])
            normalize(&snippet.triggers[index], defaultPrefix: library.manifest.settings.defaultPrefix)
        }
    }

    func deleteTrigger(_ triggerID: UUID) {
        updateSelectedSnippet { snippet in
            snippet.triggers.removeAll { $0.id == triggerID }
            if snippet.triggers.isEmpty {
                snippet.triggers.append(SnippetTrigger(kind: .prefix, value: "shortcut", usesDefaultPrefix: true))
            }
        }
    }

    func refreshExpansionPermission(prompt: Bool = true) {
        expansionService.refreshPermissionStatus(prompt: prompt)
        syncExpansionServiceStatus()
    }

    func requestExpansionPermission(_ permission: MacPermission) {
        expansionService.requestPermission(permission)
        syncExpansionServiceStatus()
    }

    func openSystemSettings(for permission: MacPermission) {
        expansionService.openSystemSettings(for: permission)
    }

    func runManualExpansionTest() {
        normalizeTriggers()
        expansionService.runManualExpansionTest(library: library)
        syncExpansionServiceStatus()
    }

    private func syncExpansionServiceStatus() {
        permissionStatus.accessibility = expansionService.isAccessibilityTrusted
        permissionStatus.inputMonitoring = expansionService.isInputMonitoringTrusted
        permissionStatus.postEvent = expansionService.isPostEventTrusted
        expansionStatus = expansionService.lastExpansionStatus
    }

    private func packageUpdateDiff(for package: PackageRecord, imported: EspansoImportResult?) -> PackageUpdateDiff? {
        guard let imported else { return nil }
        let installed = library.snippets.filter { $0.packageProvenance?.packageID == package.id }
        return PackageUpdateDiff.compare(
            installed: installed,
            imported: imported.snippets,
            defaultPrefix: library.manifest.settings.defaultPrefix
        )
    }

    private func packageUpdateDiffForPendingPackage(imported: EspansoImportResult) -> PackageUpdateDiff? {
        guard let pendingUpdatePackageID,
              let package = library.manifest.packages.first(where: { $0.id == pendingUpdatePackageID })
        else {
            return nil
        }
        return packageUpdateDiff(for: package, imported: imported)
    }

    private func captureRollbackSnapshot(for packageID: UUID) {
        guard let package = library.manifest.packages.first(where: { $0.id == packageID }) else { return }
        let channel = package.channelID.flatMap { channelID in
            library.manifest.channels.first { $0.id == channelID }
        }
        let snippets = library.snippets.filter { $0.packageProvenance?.packageID == packageID }
        guard !snippets.isEmpty else { return }

        let snapshot = PackageRollbackService.snapshot(
            package: package,
            channel: channel,
            snippets: snippets
        )
        PackageRollbackService.upsert(snapshot, into: &library.manifest.packageRollbackSnapshots)
    }

    private func scheduleLibrarySave() {
        pendingLibrarySave?.cancel()
        persistenceGeneration &+= 1
        let generation = persistenceGeneration
        let snapshot = library
        let fileURL = libraryFileURL
        let workItem = DispatchWorkItem { @Sendable [weak self] in
            let errorMessage = LibraryPersistence.saveErrorDescription(snapshot, to: fileURL)
            Task { @MainActor [weak self] in
                guard let self, generation == self.persistenceGeneration else { return }
                self.pendingLibrarySave = nil
                if let errorMessage {
                    self.syncStatus = "Local save failed: \(errorMessage)"
                } else if self.syncStatus.hasPrefix("Local save failed:") {
                    self.syncStatus = self.library.manifest.settings.githubRemote?.isEmpty == false
                        ? "Unsynced local changes"
                        : "Not configured"
                }
            }
        }
        pendingLibrarySave = workItem
        persistenceQueue.asyncAfter(deadline: .now() + .milliseconds(200), execute: workItem)
    }

    func flushLibraryPersistence() {
        guard persistenceEnabled else { return }
        pendingLibrarySave?.cancel()
        pendingLibrarySave = nil
        persistenceGeneration &+= 1
        let snapshot = library
        let fileURL = libraryFileURL
        let errorMessage = persistenceQueue.sync { @Sendable in
            LibraryPersistence.saveErrorDescription(snapshot, to: fileURL)
        }
        if let errorMessage {
            syncStatus = "Local save failed: \(errorMessage)"
        } else if syncStatus.hasPrefix("Local save failed:") {
            syncStatus = library.manifest.settings.githubRemote?.isEmpty == false
                ? "Unsynced local changes"
                : "Not configured"
        }
    }

    private func markUnsyncedAfterLocalChange() {
        guard library.manifest.settings.githubRemote?.isEmpty == false else {
            syncState = .notConfigured
            if syncStatus == "Not connected" || syncStatus == "Synced with GitHub" {
                syncStatus = "Not configured"
            }
            return
        }

        guard syncState != .syncing else { return }
        syncState = .unsynced
        syncStatus = "Unsynced local changes"
    }

    private func recordGitHubSyncEvent(_ event: GitHubSyncTimelineEvent) {
        gitHubSyncTimeline.append(event)
        if gitHubSyncTimeline.count > 24 {
            gitHubSyncTimeline.removeFirst(gitHubSyncTimeline.count - 24)
        }
    }

    private func mergedConflictTitle(
        for change: GitHubSyncSnippetChange,
        choice: GitHubSyncConflictResolutionChoice
    ) -> String? {
        guard choice == .manualMerge else { return nil }
        let local = change.localTitle ?? change.title
        let remote = change.remoteTitle ?? change.title
        return local == remote ? local : "\(local) / \(remote)"
    }

    private func mergedConflictMarkdown(
        for change: GitHubSyncSnippetChange,
        choice: GitHubSyncConflictResolutionChoice
    ) -> String? {
        guard choice == .manualMerge else { return nil }
        let local = change.localSnippet?.markdown ?? ""
        let remote = change.remoteSnippet?.markdown ?? ""
        if local.isEmpty { return remote }
        if remote.isEmpty || local == remote { return local }
        return """
        \(local)

        ---

        \(remote)
        """
    }

    private func startSyncStatusPolling() {
        syncStatusPollingTask?.cancel()
        syncStatusPollingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshGitHubSyncState()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    func refreshGitHubSyncState() async {
        guard libraryLoadError == nil, !syncOperationInFlight else { return }
        guard library.manifest.settings.githubRemote?.isEmpty == false else {
            syncState = .notConfigured
            if syncStatus == "Not connected" || syncStatus == "Synced with GitHub" {
                syncStatus = "Not configured"
            }
            return
        }

        guard syncState != .syncing else { return }
        syncState = .checking

        do {
            let snapshot = library
            let hasUnsyncedChanges = try await GitHubSyncService.hasUnsyncedChanges(library: snapshot)
            guard !syncOperationInFlight, library == snapshot else { return }
            syncState = hasUnsyncedChanges ? .unsynced : .synced
            syncStatus = hasUnsyncedChanges ? "Unsynced local changes" : "Synced with GitHub"
        } catch {
            syncState = .error(error.localizedDescription)
            syncStatus = error.localizedDescription
        }
    }

    private func normalizeTriggers() {
        var revised = library
        normalizeTriggers(in: &revised)
        if revised.snippets != library.snippets { library = revised }
    }

    private func normalizeTriggers(in library: inout JanusLibrary) {
        let defaultPrefix = library.manifest.settings.defaultPrefix

        for snippetIndex in library.snippets.indices {
            for triggerIndex in library.snippets[snippetIndex].triggers.indices {
                normalize(&library.snippets[snippetIndex].triggers[triggerIndex], defaultPrefix: defaultPrefix)
            }

            if library.snippets[snippetIndex].title == "Good Morning" {
                let hasGM = library.snippets[snippetIndex].triggers.contains {
                    CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: defaultPrefix) == ":gm"
                }

                if !hasGM {
                    library.snippets[snippetIndex].triggers.append(SnippetTrigger(kind: .prefix, value: "gm", usesDefaultPrefix: true))
                }
            }
        }
    }

    private func normalize(_ trigger: inout SnippetTrigger, defaultPrefix: String) {
        guard trigger.kind == .prefix, trigger.usesDefaultPrefix, trigger.value.hasPrefix(defaultPrefix) else {
            return
        }

        trigger.value = String(trigger.value.dropFirst(defaultPrefix.count))
    }
}

struct PermissionStatus {
    var accessibility = false
    var inputMonitoring = false
    var postEvent = false
    var githubKeychain = false
}

enum GitHubSyncState: Equatable {
    case notConfigured
    case checking
    case syncing
    case synced
    case unsynced
    case error(String)

    var label: String {
        switch self {
        case .notConfigured:
            return "Sync not configured"
        case .checking:
            return "Checking sync"
        case .syncing:
            return "Syncing"
        case .synced:
            return "Synced"
        case .unsynced:
            return "Unsynced changes"
        case .error:
            return "Sync needs attention"
        }
    }
}
