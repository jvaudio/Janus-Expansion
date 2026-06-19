import Foundation

public enum LibraryTrustSanitizer {
    public static func merge(local: JanusLibrary, remote: JanusLibrary, remoteURL: String) -> JanusLibrary {
        var merged = local
        merged.manifest.settings.githubRemote = remoteURL
        merged.manifest.folders = mergedByID(local.manifest.folders, remote.manifest.folders)
        merged.manifest.tags = mergedByID(local.manifest.tags, remote.manifest.tags)
        merged.manifest.packages = mergedByID(local.manifest.packages, remote.manifest.packages)
        merged.manifest.appRules = mergedByID(local.manifest.appRules, remote.manifest.appRules)
        merged.manifest.channels = mergedByID(local.manifest.channels, remote.manifest.channels)
        merged.manifest.reviewRecords = mergedByID(local.manifest.reviewRecords, remote.manifest.reviewRecords)
        merged.manifest.aiDrafts = mergedByID(local.manifest.aiDrafts, remote.manifest.aiDrafts)
        merged.manifest.packageRollbackSnapshots = mergedByID(local.manifest.packageRollbackSnapshots, remote.manifest.packageRollbackSnapshots)

        let localByID = Dictionary(uniqueKeysWithValues: local.snippets.map { ($0.id, $0) })
        let remoteByID = Dictionary(uniqueKeysWithValues: remote.snippets.map { ($0.id, $0) })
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

        return merged
    }

    private static func sanitizedRemoteSnippet(_ remote: Snippet, matchingLocal local: Snippet?) -> Snippet {
        if let local, local.trust != remote.trust {
            var sanitized = remote
            sanitized.trust = .packageReviewRequired
            return sanitized
        }

        guard requiresTrustBoundary(remote) else {
            return remote
        }

        guard let local, local.trust == .trusted, local == remote else {
            var sanitized = remote
            sanitized.trust = .packageReviewRequired
            return sanitized
        }

        return remote
    }

    private static func requiresTrustBoundary(_ snippet: Snippet) -> Bool {
        snippet.action != nil || snippet.packageProvenance != nil || snippet.insertionMode == .action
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
