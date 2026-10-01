import AppKit
import Foundation
import JanusCore

/// Snippet versions, Recently Deleted, and local backups. Stored on this Mac in Application
/// Support, outside the synced library. Restoring never re-grants action capabilities.
///
/// `libraryDidChange` runs on every library mutation, so it only compares snippets and queues
/// the change; versions are written about a second after edits settle, off the main thread.
@MainActor
final class LibraryHistoryStore: ObservableObject {
    /// Each snippet's versions, newest first.
    @Published private(set) var versionsBySnippet: [UUID: [SnippetVersion]] = [:]
    /// Recently Deleted, newest first.
    @Published private(set) var deleted: [DeletedSnippet] = []
    /// Local backups, newest first.
    @Published private(set) var backups: [BackupRecord] = []
    @Published private(set) var isBackingUp = false
    @Published private(set) var backupError: String?
    @Published private(set) var isLoaded = false

    let paths: HistoryPaths
    private weak var store: JanusStore?
    private var settings = BackupSettings.default
    private let ioQueue = DispatchQueue(label: "com.janusapp.history", qos: .utility)
    private var pending: [UUID: PendingChange] = [:]
    private var commitTask: Task<Void, Never>?
    private var sessions: [UUID: CoalescingSession] = [:]
    private var restoreSummaries: [UUID: String] = [:]
    private var backupTask: Task<Void, Never>?
    private var terminationObserver: NSObjectProtocol?

    /// Edits are written once they have settled this long.
    private static let commitDelay: Duration = .seconds(1.2)
    /// A burst of edits is written at least this often.
    private static let maximumPendingAge: TimeInterval = 30
    /// The first automatic backup after launch waits this long, so launch stays quick.
    private static let launchBackupDelay: TimeInterval = 60
    private static let failedBackupRetryDelay: TimeInterval = 3_600
    /// Changes that arrive from GitHub sync. The device that made them isn't known.
    private static let syncSource = SnippetVersionSource.synced(deviceName: "GitHub")

    init(paths: HistoryPaths = .standard) {
        self.paths = paths
    }

    /// All versions across the library, newest first.
    var versions: [SnippetVersion] {
        versionsBySnippet.values.flatMap { $0 }.sorted { $0.date > $1.date }
    }

    func versions(for snippetID: UUID) -> [SnippetVersion] {
        versionsBySnippet[snippetID] ?? []
    }

    var latestBackup: BackupRecord? {
        backups.first
    }

    var currentSettings: BackupSettings {
        settings
    }

    // MARK: Lifecycle

    /// Loads history from disk and starts the backup schedule. Called once by `JanusStore`.
    func attach(to store: JanusStore) {
        guard self.store == nil else { return }
        self.store = store
        settings = store.library.manifest.settings.backup
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushForTermination()
            }
        }
        let paths = paths
        Task.detached(priority: .utility) { [weak self] in
            let loaded = HistoryDisk.load(paths)
            await self?.finishLoading(loaded)
        }
    }

    private func finishLoading(_ loaded: HistoryDisk.Loaded) {
        versionsBySnippet = loaded.versions
        // Items trashed before loading finished come first; they are the newest. Anything that
        // is back in the library (for example synced back) is no longer deleted.
        let libraryIDs = Set(store?.library.snippets.map(\.id) ?? [])
        let earlyIDs = Set(deleted.map(\.id))
        let loadedTrash = loaded.deleted.filter { !earlyIDs.contains($0.id) }
        let keptTrash = loadedTrash.filter { !libraryIDs.contains($0.id) }
        let trashChanged = !deleted.isEmpty || keptTrash.count != loadedTrash.count
        deleted += keptTrash
        backups = loaded.backups
        isLoaded = true
        if trashChanged { persistTrash() }
        pruneAllVersions(limit: settings.versionsPerSnippet)
        if !pending.isEmpty { commitPending() }
        purgeExpiredTrash()
        pruneExpiredBackups()
        scheduleAutomaticBackup()
    }

    private func flushForTermination() {
        commitTask?.cancel()
        commitPending()
        ioQueue.sync {}
    }

    // MARK: Library changes

    /// Called on every library change; records coalesced snippet versions.
    func libraryDidChange(from oldLibrary: JanusLibrary, to newLibrary: JanusLibrary, isSyncedChange: Bool) {
        let newSettings = newLibrary.manifest.settings.backup
        if newSettings != settings {
            let oldSettings = settings
            settings = newSettings
            applySettingsChange(from: oldSettings, to: newSettings)
        }
        guard oldLibrary.snippets != newLibrary.snippets else { return }

        let now = Date()
        let changes = SnippetHistoryService.snippetChanges(from: oldLibrary.snippets, to: newLibrary.snippets)
        var commitsNow = false
        for pair in changes.changed {
            commitsNow = enqueue(pair, library: newLibrary, isSyncedChange: isSyncedChange, now: now) || commitsNow
        }
        if !changes.removed.isEmpty {
            handleRemoved(changes.removed, oldLibrary: oldLibrary, now: now)
        }
        if commitsNow || pending.values.contains(where: { now.timeIntervalSince($0.firstDate) > Self.maximumPendingAge }) {
            commitTask?.cancel()
            commitPending()
        } else if !pending.isEmpty {
            scheduleCommit()
        }
    }

    /// Keeps deleted snippets in Recently Deleted until they are restored or purged.
    func moveToTrash(_ snippets: [Snippet], library: JanusLibrary) {
        guard !snippets.isEmpty else { return }
        let ids = Set(snippets.map(\.id))
        // Record the last edit before the snippet goes away.
        let pendingIDs = ids.intersection(pending.keys)
        if !pendingIDs.isEmpty { commitPending(ids: pendingIDs) }
        let now = Date()
        let items = snippets.map {
            DeletedSnippet(snippet: $0, deletedAt: now, originName: SnippetHistoryService.originName(for: $0, in: library))
        }
        deleted.removeAll { ids.contains($0.id) }
        deleted.insert(contentsOf: items, at: 0)
        persistTrash()
    }

    /// Runs `body` (which replaces the library) so its changes are recorded as restores.
    func performRestore(summaries: [UUID: String], _ body: () -> Void) {
        restoreSummaries = summaries
        for id in summaries.keys {
            sessions[id] = nil
        }
        body()
        restoreSummaries = [:]
    }

    /// Returns true when the change should be written right away.
    private func enqueue(_ pair: SnippetChangePair, library: JanusLibrary, isSyncedChange: Bool, now: Date) -> Bool {
        let after = pair.after
        let importSource = after.packageProvenance.map {
            SnippetVersionSource.imported(sourceName: SnippetHistoryService.importSourceName(for: $0, packages: library.manifest.packages))
        }
        let restoreSummary = restoreSummaries[after.id]

        let source: SnippetVersionSource
        let change: SnippetVersionChange
        if restoreSummary != nil {
            (source, change) = (.thisMac, .restored)
        } else if isSyncedChange {
            (source, change) = (Self.syncSource, .synced)
        } else if pair.before == nil {
            (source, change) = (importSource ?? .thisMac, .created)
        } else {
            (source, change) = (.thisMac, .edited)
        }

        if pair.before == nil, deleted.contains(where: { $0.id == after.id }) {
            // The snippet is back (synced back, or restored some other way).
            removeFromTrash([after.id])
        }

        if var existing = pending[after.id] {
            let mergesLocalEdit = change == .edited && existing.source == .thisMac
                && (existing.change == .edited || existing.change == .created)
            if mergesLocalEdit || (change == .synced && existing.change == .synced) {
                existing.after = after
                existing.lastDate = now
                pending[after.id] = existing
                return false
            }
            commitPending(ids: [after.id])
        }

        pending[after.id] = PendingChange(
            before: pair.before,
            after: after,
            source: source,
            change: change,
            summary: restoreSummary,
            baselineSource: importSource ?? .thisMac,
            firstDate: now,
            lastDate: now
        )
        return change == .restored
    }

    private func handleRemoved(_ removed: [Snippet], oldLibrary: JanusLibrary, now: Date) {
        let removedIDs = Set(removed.map(\.id))
        let pendingIDs = removedIDs.intersection(pending.keys)
        if !pendingIDs.isEmpty { commitPending(ids: pendingIDs) }

        // Your own snippets removed some other way (a sync, a backup restore) also go to
        // Recently Deleted, so the removal can be undone. Built-ins come back from Settings, and
        // package and team-channel snippets from their package rollback or subscription.
        let trashedIDs = Set(deleted.map(\.id))
        let untracked = removed.filter { !trashedIDs.contains($0.id) }
        let ownSnippets = untracked.filter {
            $0.builtInKind == nil
                && $0.packageProvenance == nil
                && LibraryChannelService.channelID(for: $0) == LibraryChannelService.personalChannelID
        }
        let items = ownSnippets.map {
            DeletedSnippet(snippet: $0, deletedAt: now, originName: SnippetHistoryService.originName(for: $0, in: oldLibrary))
        }
        if !items.isEmpty {
            deleted.insert(contentsOf: items, at: 0)
            persistTrash()
        }
        let ownIDs = Set(ownSnippets.map(\.id))
        let dropped = Set(untracked.map(\.id)).subtracting(ownIDs)
        if !dropped.isEmpty { dropVersions(dropped) }
    }

    private func scheduleCommit() {
        commitTask?.cancel()
        commitTask = Task { [weak self] in
            try? await Task.sleep(for: Self.commitDelay)
            guard !Task.isCancelled else { return }
            self?.commitPending()
        }
    }

    private func commitPending(ids: Set<UUID>? = nil) {
        guard isLoaded else { return }
        let items = pending
            .filter { ids?.contains($0.key) ?? true }
            .sorted { $0.value.firstDate < $1.value.firstDate }
        guard !items.isEmpty else { return }

        var all = versionsBySnippet
        var dirty: [UUID: [SnippetVersion]] = [:]
        for (id, item) in items {
            var list = all[id] ?? []
            var coalesceID: UUID?
            if item.change == .edited, let latest = list.first, let session = sessions[id], session.versionID == latest.id,
               SnippetHistoryService.canCoalesce(
                   latest: latest,
                   sessionStartedAt: session.startedAt,
                   editStartedAt: item.firstDate,
                   editEndedAt: item.lastDate
               ) {
                coalesceID = latest.id
            }
            let recorded = SnippetHistoryService.record(
                SnippetHistoryChange(
                    before: item.before,
                    after: item.after,
                    date: item.lastDate,
                    source: item.source,
                    change: item.change,
                    summary: item.summary,
                    baselineSource: item.baselineSource
                ),
                into: &list,
                coalescingWith: coalesceID,
                limit: settings.versionsPerSnippet
            )
            if item.source == .thisMac, item.change == .edited || item.change == .created {
                if let recorded, coalesceID == nil {
                    sessions[id] = CoalescingSession(versionID: recorded.id, startedAt: item.firstDate)
                } else if recorded == nil, coalesceID != nil {
                    sessions[id] = nil
                }
            } else {
                sessions[id] = nil
            }
            all[id] = list.isEmpty ? nil : list
            dirty[id] = list
            pending[id] = nil
        }
        versionsBySnippet = all
        persistVersions(dirty)
    }

    // MARK: Recently Deleted

    /// Removes items from Recently Deleted without deleting their history, for a restore.
    func removeFromTrash(_ ids: Set<UUID>) {
        let before = deleted.count
        deleted.removeAll { ids.contains($0.id) }
        if deleted.count != before { persistTrash() }
    }

    /// Deletes items from Recently Deleted for good, with their version history.
    func deletePermanently(_ ids: Set<UUID>) {
        removeFromTrash(ids)
        let libraryIDs = Set(store?.library.snippets.map(\.id) ?? [])
        dropVersions(ids.subtracting(libraryIDs))
    }

    /// Purges items older than Settings → Backups → Empty Recently Deleted after.
    func purgeExpiredTrash() {
        guard isLoaded else { return }
        let expired = SnippetHistoryService.expiredDeletedSnippets(deleted, retentionDays: settings.trashRetentionDays, now: Date())
        guard !expired.isEmpty else { return }
        deletePermanently(Set(expired.map(\.id)))
    }

    private func dropVersions(_ ids: Set<UUID>) {
        guard !ids.isEmpty, isLoaded else { return }
        var all = versionsBySnippet
        for id in ids {
            all[id] = nil
            sessions[id] = nil
            pending[id] = nil
        }
        versionsBySnippet = all
        persistVersions(Dictionary(uniqueKeysWithValues: ids.map { ($0, []) }))
    }

    // MARK: Settings

    private func applySettingsChange(from old: BackupSettings, to new: BackupSettings) {
        guard isLoaded else { return }
        if new.versionsPerSnippet != old.versionsPerSnippet {
            pruneAllVersions(limit: new.versionsPerSnippet)
        }
        if new.trashRetentionDays != old.trashRetentionDays {
            purgeExpiredTrash()
        }
        if new.keepDays != old.keepDays {
            pruneExpiredBackups()
        }
        if new.automaticBackups != old.automaticBackups || new.frequency != old.frequency {
            scheduleAutomaticBackup()
        }
    }

    /// Applies Settings → Backups → Versions kept per snippet to every snippet's history.
    private func pruneAllVersions(limit: Int?) {
        guard let limit else { return }
        var all = versionsBySnippet
        var dirty: [UUID: [SnippetVersion]] = [:]
        for (id, list) in all where list.count > limit {
            var pruned = list
            SnippetHistoryService.prune(&pruned, limit: limit)
            all[id] = pruned
            dirty[id] = pruned
        }
        guard !dirty.isEmpty else { return }
        versionsBySnippet = all
        persistVersions(dirty)
    }

    // MARK: Backups

    /// Backs up the library now. The button stays disabled while a backup runs.
    func backUpNow() {
        Task {
            _ = try? await performBackup(kind: .manual)
        }
    }

    /// Writes a backup of the current library, its assets, and profiles (private values blanked).
    @discardableResult
    func performBackup(kind: BackupKind) async throws -> BackupRecord {
        guard let store, isLoaded else { throw HistoryError.unavailable }
        guard !isBackingUp else { throw HistoryError.backupInProgress }
        let library = store.library
        let profiles = LibraryBackupService.sanitizedProfiles(store.profiles.profiles)
        let paths = paths
        let date = Date()
        isBackingUp = true
        defer { isBackingUp = false }
        do {
            let record = try await Task.detached(priority: .utility) {
                try HistoryDisk.createBackup(library: library, profiles: profiles, kind: kind, date: date, paths: paths)
            }.value
            backups.insert(record, at: 0)
            backups.sort { $0.date > $1.date }
            backupError = nil
            pruneExpiredBackups()
            scheduleAutomaticBackup()
            return record
        } catch {
            backupError = error.localizedDescription
            throw error
        }
    }

    /// Reads a backup's library and profiles off the main thread.
    func loadBackupContents(_ record: BackupRecord) async throws -> HistoryDisk.BackupContents {
        let paths = paths
        return try await Task.detached(priority: .userInitiated) {
            try HistoryDisk.loadBackup(record, paths: paths)
        }.value
    }

    /// Compares a backup with the current library.
    func restorePreview(for record: BackupRecord) async throws -> BackupRestorePreview {
        let contents = try await loadBackupContents(record)
        guard let store else { throw HistoryError.unavailable }
        return LibraryBackupService.preview(current: store.library, backup: contents.library)
    }

    /// Copies back asset files the snippets need that are missing on this Mac, from `record`
    /// or, when nil, from the newest backup that has them.
    func recoverMissingAssets(_ assets: [SnippetAsset], preferring record: BackupRecord? = nil) async -> Int {
        guard !assets.isEmpty else { return 0 }
        let backupPaths = ([record].compactMap { $0 } + backups).map(\.path)
        return await Task.detached(priority: .utility) {
            HistoryDisk.recoverMissingAssets(assets, backupPaths: backupPaths)
        }.value
    }

    /// Reveals the backups folder in Finder, creating it first when needed.
    func revealBackupsInFinder() {
        let url = paths.backupsURL
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: url.path)
    }

    private func pruneExpiredBackups() {
        guard isLoaded else { return }
        let expired = LibraryBackupService.expiredBackups(backups, keepDays: settings.keepDays, now: Date())
        guard !expired.isEmpty else { return }
        let ids = Set(expired.map(\.id))
        backups.removeAll { ids.contains($0.id) }
        let paths = paths
        let folders = expired.map(\.path)
        ioQueue.async {
            for folder in folders {
                HistoryDisk.deleteBackup(atPath: folder, paths: paths)
            }
        }
    }

    private func scheduleAutomaticBackup() {
        backupTask?.cancel()
        backupTask = nil
        guard isLoaded,
              let next = LibraryBackupService.nextAutomaticBackupDate(latestBackup: backups.first?.date, settings: settings, now: Date())
        else { return }
        startBackupTimer(delay: max(next.timeIntervalSinceNow, Self.launchBackupDelay))
    }

    private func startBackupTimer(delay: TimeInterval) {
        backupTask?.cancel()
        backupTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, delay)))
            guard !Task.isCancelled else { return }
            await self?.runAutomaticBackup()
        }
    }

    private func runAutomaticBackup() async {
        guard settings.automaticBackups else { return }
        purgeExpiredTrash()
        guard !isBackingUp else {
            startBackupTimer(delay: Self.launchBackupDelay)
            return
        }
        do {
            try await performBackup(kind: .automatic)
        } catch {
            startBackupTimer(delay: Self.failedBackupRetryDelay)
        }
    }

    // MARK: Persistence

    private func persistVersions(_ lists: [UUID: [SnippetVersion]]) {
        guard isLoaded, !lists.isEmpty else { return }
        let paths = paths
        ioQueue.async {
            for (id, list) in lists {
                HistoryDisk.writeVersions(list, for: id, paths: paths)
            }
        }
    }

    private func persistTrash() {
        // Until loading finishes, the file holds items not in memory yet; write after merging.
        guard isLoaded else { return }
        let snapshot = deleted
        let paths = paths
        ioQueue.async {
            HistoryDisk.writeTrash(snapshot, paths: paths)
        }
    }

    // MARK: Types

    private struct PendingChange {
        var before: Snippet?
        var after: Snippet
        var source: SnippetVersionSource
        var change: SnippetVersionChange
        var summary: String?
        var baselineSource: SnippetVersionSource
        var firstDate: Date
        var lastDate: Date
    }

    private struct CoalescingSession {
        var versionID: UUID
        var startedAt: Date
    }

    enum HistoryError: LocalizedError {
        case unavailable
        case backupInProgress

        var errorDescription: String? {
            switch self {
            case .unavailable: "History isn’t ready yet. Try again in a moment."
            case .backupInProgress: "A backup is already running."
            }
        }
    }
}

// MARK: - Disk

/// Where history and backups live: `~/Library/Application Support/Janus/History` and `…/Backups`.
struct HistoryPaths: Sendable {
    var root: URL
    var assetsURL: URL

    var historyURL: URL { root.appendingPathComponent("History", isDirectory: true) }
    var backupsURL: URL { root.appendingPathComponent("Backups", isDirectory: true) }

    var folders: HistoryArchive.Folders {
        HistoryArchive.Folders(history: historyURL, backups: backupsURL, assets: assetsURL)
    }

    static var standard: HistoryPaths {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Janus", isDirectory: true)
        return HistoryPaths(root: root, assetsURL: SnippetAssetStore.directoryURL)
    }

    /// The backups folder as shown in Settings, with the home folder abbreviated to `~`.
    var displayBackupsPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = backupsURL.path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}

/// File I/O for history and backups (see `HistoryArchive`), plus asset recovery, which needs
/// the app's image validation.
enum HistoryDisk {
    typealias Loaded = HistoryArchive.Loaded
    typealias BackupContents = HistoryArchive.BackupContents

    static func load(_ paths: HistoryPaths) -> Loaded {
        HistoryArchive.load(paths.folders)
    }

    static func writeVersions(_ versions: [SnippetVersion], for snippetID: UUID, paths: HistoryPaths) {
        do {
            try HistoryArchive.writeVersions(versions, for: snippetID, in: paths.folders.versions)
        } catch {
            NSLog("Janus could not save snippet history: \(error.localizedDescription)")
        }
    }

    static func writeTrash(_ deleted: [DeletedSnippet], paths: HistoryPaths) {
        do {
            try HistoryArchive.writeTrash(deleted, to: paths.folders.trashFile)
        } catch {
            NSLog("Janus could not save Recently Deleted: \(error.localizedDescription)")
        }
    }

    static func createBackup(
        library: JanusLibrary,
        profiles: [JanusProfile],
        kind: BackupKind,
        date: Date,
        paths: HistoryPaths
    ) throws -> BackupRecord {
        try HistoryArchive.createBackup(library: library, profiles: profiles, kind: kind, date: date, folders: paths.folders)
    }

    static func loadBackup(_ record: BackupRecord, paths: HistoryPaths) throws -> BackupContents {
        try HistoryArchive.loadBackup(record, backupsFolder: paths.backupsURL)
    }

    static func deleteBackup(atPath path: String, paths: HistoryPaths) {
        HistoryArchive.deleteBackup(atPath: path, backupsFolder: paths.backupsURL)
    }

    /// Imports asset files that are missing from the asset store, checking each against its
    /// recorded hash and image type. Returns how many were recovered.
    static func recoverMissingAssets(_ assets: [SnippetAsset], backupPaths: [String]) -> Int {
        var seen = Set<String>()
        var recovered = 0
        for asset in assets where seen.insert(asset.contentHash).inserted {
            guard SnippetAssetStore.data(for: asset) == nil else { continue }
            for path in backupPaths {
                if let file = HistoryArchive.assetFile(contentHash: asset.contentHash, inBackupAt: path),
                   (try? SnippetAssetStore.importSyncedAsset(asset, from: file)) != nil {
                    recovered += 1
                    break
                }
            }
        }
        return recovered
    }
}
