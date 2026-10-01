import AppKit
import Foundation
import JanusCore

extension JanusStore {
    /// Opens History & Recovery on `tab`. Versions are scoped to `snippetID` (default: the selection).
    func showHistory(tab: HistoryTab = .versions, snippetID: UUID? = nil) {
        history.purgeExpiredTrash()
        historyInitialTab = tab
        historySnippetID = snippetID ?? selectedSnippetID
        isHistoryPresented = true
    }

    /// Tag, folder, and prefix names for history diffs.
    var historyContext: SnippetHistoryContext {
        SnippetHistoryContext(library: library)
    }

    // MARK: Versions

    /// Restores a version's content, fields, assets, and tags. The snippet keeps its id; its
    /// action grants are removed and a restored action must be reviewed and trusted again.
    func restoreVersion(_ version: SnippetVersion) {
        var updated = library
        let restored = SnippetRestoreService.restoreVersion(version, into: &updated)
        let summary = "Restored the version from \(HistoryFormatting.inlineTime(version.date, now: Date()))"
        history.removeFromTrash([version.snippetID, restored.id])
        history.performRestore(summaries: [restored.id: summary]) {
            library = updated
        }
        expansionService.reconfigure()
        recoverMissingAssets(for: restored)
    }

    /// Copies a version's body text.
    func copyVersionText(_ version: SnippetVersion) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(version.snapshot.markdown, forType: .string)
    }

    // MARK: Recently Deleted

    /// Puts a deleted snippet back, under its own id when that is still free.
    func restoreDeletedSnippet(_ id: UUID) {
        guard let item = history.deleted.first(where: { $0.id == id }) else { return }
        var updated = library
        let restored = SnippetRestoreService.restoreDeleted(item, into: &updated)
        history.removeFromTrash([id])
        history.performRestore(summaries: [restored.id: "Restored from Recently Deleted"]) {
            library = updated
        }
        expansionService.reconfigure()
        recoverMissingAssets(for: restored)
        if visibleSnippets.contains(where: { $0.id == restored.id }) {
            selectSnippet(restored.id)
        }
    }

    /// Deletes a snippet in Recently Deleted for good, with its version history.
    func deleteSnippetPermanently(_ id: UUID) {
        history.deletePermanently([id])
    }

    // MARK: Backups

    func backUpNow() {
        history.backUpNow()
    }

    func revealBackupsInFinder() {
        history.revealBackupsInFinder()
    }

    /// Changes Settings → Backups.
    func updateBackupSettings(_ update: (inout BackupSettings) -> Void) {
        var settings = library.manifest.settings.backup
        update(&settings)
        guard settings != library.manifest.settings.backup else { return }
        library.manifest.settings.backup = settings
    }

    /// Restores a backup after the person confirmed its preview. The current library is backed
    /// up first; snippets the backup doesn't have move to Recently Deleted. Settings, private
    /// profile values, and action grants are not restored. Returns a status line.
    func restoreBackup(_ record: BackupRecord) async throws -> String {
        let contents = try await history.loadBackupContents(record)
        try await history.performBackup(kind: .beforeRestore)
        _ = await history.recoverMissingAssets(contents.library.snippets.flatMap(\.assets), preferring: record)

        let current = library
        let preview = LibraryBackupService.preview(current: current, backup: contents.library)
        let restored = LibraryChannelService.normalizedLibrary(
            LibraryBackupService.restoredLibrary(current: current, backup: contents.library)
        )
        let touchedIDs = Set(preview.changed.map(\.id) + preview.addedBack.map(\.id))
        history.removeFromTrash(Set(preview.addedBack.map(\.id)))
        history.performRestore(summaries: Dictionary(uniqueKeysWithValues: touchedIDs.map { ($0, "Restored from a backup") })) {
            library = restored
        }
        profiles.profiles = LibraryBackupService.restoredProfiles(backup: contents.profiles, current: profiles.profiles)
        expansionService.reconfigure()
        if let selectedSnippetID, !library.snippets.contains(where: { $0.id == selectedSnippetID }) {
            self.selectedSnippetID = visibleSnippets.first?.id
        }
        return "Restored the backup from \(HistoryFormatting.inlineTime(record.date, now: Date())). Your library was backed up first."
    }

    private func recoverMissingAssets(for snippet: Snippet) {
        guard !snippet.assets.isEmpty else { return }
        let assets = snippet.assets
        Task { [history] in
            _ = await history.recoverMissingAssets(assets)
        }
    }
}
