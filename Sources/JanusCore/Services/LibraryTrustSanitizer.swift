import Foundation

public enum LibraryTrustSanitizer {
    public static func merge(local: JanusLibrary, remote: JanusLibrary, remoteURL: String) -> JanusLibrary {
        var merged = local
        OrganizationSync.merge(local: local, remote: remote, into: &merged)
        merged.snippetDeletions = SnippetDeletionService.merged(local.snippetDeletions, remote.snippetDeletions)
        merged.manifest.settings.githubRemote = remoteURL
        merged.manifest.folders = mergedByID(local.manifest.folders, remote.manifest.folders)
        merged.manifest.tags = mergedByID(local.manifest.tags, remote.manifest.tags)
        merged.manifest.packages = mergedByID(local.manifest.packages, remote.manifest.packages)
        merged.manifest.appRules = mergedByID(local.manifest.appRules, remote.manifest.appRules)
        merged.manifest.channels = mergedByID(local.manifest.channels, remote.manifest.channels)
        merged.manifest.reviewRecords = mergedByID(local.manifest.reviewRecords, remote.manifest.reviewRecords)
        merged.manifest.aiDrafts = mergedByID(local.manifest.aiDrafts, remote.manifest.aiDrafts)
        merged.manifest.packageRollbackSnapshots = mergedByID(local.manifest.packageRollbackSnapshots, remote.manifest.packageRollbackSnapshots)
        // Profiles shared with "Sync profiles": this Mac's copy wins; private values never arrive.
        merged.manifest.profiles = mergedByID(local.manifest.profiles, remote.manifest.profiles).map(\.withoutPrivateValues)

        let localByID = Dictionary(local.snippets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let remoteByID = Dictionary(remote.snippets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let allIDs = Set(localByID.keys).union(remoteByID.keys)
        merged.snippets = allIDs.compactMap { id in
            switch (localByID[id], remoteByID[id]) {
            case let (localSnippet?, remoteSnippet?):
                if localSnippet.updatedAt >= remoteSnippet.updatedAt {
                    return localSnippet
                }

                return sanitizedRemoteSnippet(remoteSnippet, matchingLocal: localSnippet)
            case let (localSnippet?, nil):
                return localSnippet
            case let (nil, remoteSnippet?):
                return sanitizedRemoteSnippet(remoteSnippet, matchingLocal: nil)
            case (nil, nil):
                return nil
            }
        }
        .sorted { $0.updatedAt > $1.updatedAt }

        SnippetDeletionService.apply(to: &merged)
        return merged
    }

    private static func sanitizedRemoteSnippet(_ remote: Snippet, matchingLocal local: Snippet?) -> Snippet {
        let reviewReasons = GitHubSyncPlanner.remoteReviewReasons(
            kind: .downloadRemote,
            local: local,
            remote: remote
        )
        if !reviewReasons.isEmpty {
            var sanitized = remote
            sanitized.trust = .packageReviewRequired
            return sanitized
        }

        return remote
    }

    private static func mergedByID<T: Identifiable>(_ local: [T], _ remote: [T]) -> [T] where T.ID: Hashable {
        var seen = Set<T.ID>()
        var merged: [T] = []
        for item in local + remote where !seen.contains(item.id) {
            seen.insert(item.id)
            merged.append(item)
        }
        return merged
    }
}
