import Foundation

public enum SnippetDeletionService {
    public static func merged(_ local: [String: Date], _ remote: [String: Date]) -> [String: Date] {
        local.merging(remote, uniquingKeysWith: max)
    }

    public static func recordChanges(from previous: JanusLibrary, in current: inout JanusLibrary, now: Date = Date()) {
        OrganizationSync.recordChanges(from: previous, in: &current, now: now)
        current.snippetDeletions = merged(previous.snippetDeletions, current.snippetDeletions)
        guard previous.snippets != current.snippets else { return }
        let remaining = Set(current.snippets.map(\.id))
        for snippet in previous.snippets where !remaining.contains(snippet.id) {
            let key = snippet.id.uuidString
            current.snippetDeletions[key] = max(current.snippetDeletions[key] ?? .distantPast, max(now, snippet.updatedAt))
        }
        let previousIDs = Set(previous.snippets.map(\.id))
        for index in current.snippets.indices where !previousIDs.contains(current.snippets[index].id) {
            if let deletion = current.snippetDeletions[current.snippets[index].id.uuidString] {
                // An explicit local restore is a new revision, not a stale remote resurrection.
                current.snippets[index].updatedAt = max(now, deletion.addingTimeInterval(0.001))
            }
        }
    }

    public static func apply(to library: inout JanusLibrary) {
        library.snippets.removeAll { snippet in
            library.snippetDeletions[snippet.id.uuidString].map { $0 >= snippet.updatedAt } ?? false
        }
        let ids = Set(library.snippets.map(\.id))
        library.manifest.choiceGroups = library.manifest.choiceGroups.compactMap { group in
            var group = group
            group.memberIDs.removeAll { !ids.contains($0) }
            return group.memberIDs.isEmpty ? nil : group
        }
    }
}
