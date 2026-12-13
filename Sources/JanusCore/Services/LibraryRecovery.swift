import Foundation

/// Missing is the only condition that permits creating a new library. A failed read must
/// propagate to the recovery UI; callers must not replace an unreadable existing file.
public enum LibraryFileReader {
    public static func load(from url: URL) throws -> JanusLibrary? {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
        return try JSONDecoder().decode(JanusLibrary.self, from: data)
    }
}

public enum SyncCompletionReconciler {
    /// Preserve every local change made while a remote operation was suspended. Apply the
    /// result only where the live value still equals the original snapshot.
    public static func reconcile(base: JanusLibrary, current: JanusLibrary, result: JanusLibrary) -> JanusLibrary {
        var merged = result
        let baseByID = Dictionary(base.snippets.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let currentByID = Dictionary(current.snippets.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let changedIDs = Set(baseByID.keys).union(currentByID.keys).filter { baseByID[$0] != currentByID[$0] }
        merged.snippets.removeAll { changedIDs.contains($0.id) }
        merged.snippets += current.snippets.filter { changedIDs.contains($0.id) }
        if current.manifest.settings != base.manifest.settings { merged.manifest.settings = current.manifest.settings }
        merged.manifest.folders = reconcileItems(base.manifest.folders, current.manifest.folders, result.manifest.folders)
        merged.manifest.tags = reconcileItems(base.manifest.tags, current.manifest.tags, result.manifest.tags)
        merged.manifest.packages = reconcileItems(base.manifest.packages, current.manifest.packages, result.manifest.packages)
        merged.manifest.appRules = reconcileItems(base.manifest.appRules, current.manifest.appRules, result.manifest.appRules)
        merged.manifest.channels = reconcileItems(base.manifest.channels, current.manifest.channels, result.manifest.channels)
        merged.manifest.reviewRecords = reconcileItems(base.manifest.reviewRecords, current.manifest.reviewRecords, result.manifest.reviewRecords)
        merged.manifest.aiDrafts = reconcileItems(base.manifest.aiDrafts, current.manifest.aiDrafts, result.manifest.aiDrafts)
        merged.manifest.packageRollbackSnapshots = reconcileItems(base.manifest.packageRollbackSnapshots, current.manifest.packageRollbackSnapshots, result.manifest.packageRollbackSnapshots)
        merged.organizationRevisions = merged.organizationRevisions.merging(current.organizationRevisions, uniquingKeysWith: max)
        merged.manifest.smartCollections = reconcileItems(base.manifest.smartCollections, current.manifest.smartCollections, result.manifest.smartCollections)
        merged.manifest.choiceGroups = reconcileItems(base.manifest.choiceGroups, current.manifest.choiceGroups, result.manifest.choiceGroups)
        OrganizationSync.recordChanges(from: result, in: &merged, now: Date())
        merged.manifest.profiles = reconcileItems(base.manifest.profiles, current.manifest.profiles, result.manifest.profiles)

        if current.manifest.actionPermissionGrants != base.manifest.actionPermissionGrants {
            merged.manifest.actionPermissionGrants = current.manifest.actionPermissionGrants
        }
        merged.snippetDeletions = SnippetDeletionService.merged(merged.snippetDeletions, current.snippetDeletions)
        for index in merged.snippets.indices where changedIDs.contains(merged.snippets[index].id) {
            if let deletion = merged.snippetDeletions[merged.snippets[index].id.uuidString],
               merged.snippets[index].updatedAt <= deletion {
                merged.snippets[index].updatedAt = deletion.addingTimeInterval(0.001)
            }
        }
        SnippetDeletionService.apply(to: &merged)
        merged.usageMetrics = current.usageMetrics
        return merged
    }
    private static func reconcileItems<T: Identifiable & Equatable>(_ base: [T], _ current: [T], _ result: [T]) -> [T] where T.ID: Hashable {
        let before = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let now = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let changed = Set(before.keys).union(now.keys).filter { before[$0] != now[$0] }
        return result.filter { !changed.contains($0.id) } + current.filter { changed.contains($0.id) }
    }

}
