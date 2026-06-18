import Foundation
import JanusCore

@MainActor
final class JanusStore: ObservableObject {
    @Published var library: JanusLibrary {
        didSet {
            guard persistenceEnabled else { return }
            saveLibrary()
            if isApplyingSyncedLibrary {
                return
            }
            markUnsyncedAfterLocalChange()
        }
    }
    @Published var selectedFolderID: UUID?
    @Published var selectedSnippetID: UUID?
    @Published var searchText = ""
    @Published var syncStatus = "Not connected"
    @Published var permissionStatus = PermissionStatus()
    @Published var importWarnings: [String] = []
    @Published var expansionStatus = "Expansion monitor is idle"
    @Published var syncState: GitHubSyncState = .notConfigured

    let expansionService = ExpansionService()
    private var persistenceEnabled = false
    private var isApplyingSyncedLibrary = false
    private var syncStatusPollingTask: Task<Void, Never>?

    init(library: JanusLibrary? = nil) {
        self.library = library ?? LibraryPersistence.load() ?? SampleLibrary.make()
        normalizeTriggers()
        persistenceEnabled = true
        saveLibrary()
        self.selectedFolderID = nil
        self.selectedSnippetID = self.library.snippets.first?.id
        startSyncStatusPolling()
    }

    deinit {
        syncStatusPollingTask?.cancel()
    }

    func startExpansionMonitoring() {
        normalizeTriggers()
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

    var visibleSnippets: [Snippet] {
        library.snippets.filter { snippet in
            let folderMatches = selectedFolderID == nil || snippet.folderID == selectedFolderID
            let queryMatches = searchText.isEmpty
                || snippet.title.localizedCaseInsensitiveContains(searchText)
                || snippet.markdown.localizedCaseInsensitiveContains(searchText)
                || snippet.triggers.contains { $0.value.localizedCaseInsensitiveContains(searchText) }
            return folderMatches && queryMatches
        }
        .sorted { $0.updatedAt > $1.updatedAt }
    }

    var recentSnippets: [Snippet] {
        library.snippets.sorted { $0.updatedAt > $1.updatedAt }
    }

    var conflictReport: ConflictReport {
        ConflictDetector.report(for: library)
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
        selectedSnippetID = snippet.id
    }

    func deleteSelectedSnippet() {
        guard let selectedSnippetID else { return }
        library.snippets.removeAll { $0.id == selectedSnippetID }
        self.selectedSnippetID = library.snippets.first?.id
    }

    func toggleExpansion() {
        library.manifest.settings.expansionEnabled.toggle()
        expansionService.reconfigure()
        syncExpansionServiceStatus()
    }

    func updateGitHubRemote(_ remote: String) {
        library.manifest.settings.githubRemote = remote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil
            : remote.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func updateAppearanceMode(_ mode: AppearanceMode) {
        library.manifest.settings.appearanceMode = mode
    }

    func updateAccentColorHex(_ value: String) -> Bool {
        guard let normalized = ThemeColorValidator.normalizedHex(value) else {
            return false
        }

        library.manifest.settings.accentColorHex = normalized
        return true
    }

    func startGitHubSync() {
        let remoteURL = library.manifest.settings.githubRemote ?? ""
        let localLibrary = library
        syncStatus = "Syncing..."
        syncState = .syncing

        Task { [weak self, localLibrary, remoteURL] in
            do {
                let syncedLibrary = try await GitHubSyncService.sync(library: localLibrary, remoteURL: remoteURL)
                await MainActor.run {
                    guard let self else { return }
                    self.isApplyingSyncedLibrary = true
                    self.library = syncedLibrary
                    self.isApplyingSyncedLibrary = false
                    self.syncStatus = "Synced with GitHub"
                    self.syncState = .synced
                }
            } catch {
                await MainActor.run {
                    self?.syncStatus = error.localizedDescription
                    self?.syncState = .error(error.localizedDescription)
                }
            }
        }
    }

    func updateSelectedSnippet(_ update: (inout Snippet) -> Void) {
        guard let selectedSnippetID,
              let index = library.snippets.firstIndex(where: { $0.id == selectedSnippetID })
        else { return }

        update(&library.snippets[index])
        library.snippets[index].updatedAt = Date()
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

    func trustSelectedAction() {
        updateSelectedSnippet { snippet in
            snippet.trust = .trusted
        }
    }

    func moveSelectedSnippet(to folder: SnippetFolder) {
        updateSelectedSnippet { snippet in
            snippet.folderID = folder.id
        }
    }

    func createFolder(parentID: UUID? = nil) {
        let folder = SnippetFolder(
            name: parentID == nil ? "New Folder" : "New Subfolder",
            parentID: parentID,
            sortOrder: nextFolderSortOrder(parentID: parentID)
        )
        library.manifest.folders.append(folder)
        selectedFolderID = folder.id
    }

    func renameFolder(_ folderID: UUID, to name: String) {
        guard let index = library.manifest.folders.firstIndex(where: { $0.id == folderID }) else { return }
        library.manifest.folders[index].name = name
    }

    func renameTag(_ tagID: UUID, to name: String) {
        guard let index = library.manifest.tags.firstIndex(where: { $0.id == tagID }) else { return }
        library.manifest.tags[index].name = name
    }

    func deleteFolder(_ folderID: UUID) {
        let childIDs = descendantFolderIDs(of: folderID)
        let deletedIDs = Set(childIDs + [folderID])
        library.manifest.folders.removeAll { deletedIDs.contains($0.id) }
        for index in library.snippets.indices where library.snippets[index].folderID.map(deletedIDs.contains) == true {
            library.snippets[index].folderID = nil
        }
        if selectedFolderID.map(deletedIDs.contains) == true {
            selectedFolderID = nil
        }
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

    private func saveLibrary() {
        do {
            try LibraryPersistence.save(library)
        } catch {
            syncStatus = "Local save failed: \(error.localizedDescription)"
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
            let hasUnsyncedChanges = try await GitHubSyncService.hasUnsyncedChanges(library: library)
            syncState = hasUnsyncedChanges ? .unsynced : .synced
            syncStatus = hasUnsyncedChanges ? "Unsynced local changes" : "Synced with GitHub"
        } catch {
            syncState = .error(error.localizedDescription)
            syncStatus = error.localizedDescription
        }
    }

    private func normalizeTriggers() {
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
