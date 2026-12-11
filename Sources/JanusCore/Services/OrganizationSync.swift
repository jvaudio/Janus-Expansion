import Foundation

/// Revisions travel with the library. A revision whose item is absent records a deletion.
/// Unversioned libraries contribute their items without treating missing IDs as deletions.
enum OrganizationSync {
    static func recordChanges(from old: JanusLibrary, in library: inout JanusLibrary, now: Date) {
        var revisions = old.organizationRevisions.merging(library.organizationRevisions, uniquingKeysWith: max)
        record(old.manifest.smartCollections, library.manifest.smartCollections, kind: "collection", now: now, revisions: &revisions)
        record(old.manifest.choiceGroups, library.manifest.choiceGroups, kind: "group", now: now, revisions: &revisions)
        library.organizationRevisions = revisions
    }

    private static func record<T: Identifiable & Equatable>(_ old: [T], _ new: [T], kind: String, now: Date,
                                                            revisions: inout [String: Date]) where T.ID == UUID {
        guard old != new else { return }
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let after = Dictionary(new.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in Set(before.keys).union(after.keys) where before[id] != after[id] {
            let key = "\(kind)/\(id.uuidString)"
            revisions[key] = max(now, (revisions[key] ?? .distantPast).addingTimeInterval(0.001))
        }
    }

    static func merge(local: JanusLibrary, remote: JanusLibrary, into result: inout JanusLibrary) {
        result.organizationRevisions = local.organizationRevisions.merging(remote.organizationRevisions, uniquingKeysWith: max)
        func items<T: Identifiable>(_ lhs: [T], _ rhs: [T], kind: String) -> [T] where T.ID == UUID {
            let left = Dictionary(lhs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let right = Dictionary(rhs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var seen = Set<UUID>()
            return (lhs + rhs).compactMap { item in
                let id = item.id
                guard seen.insert(id).inserted else { return nil }
                let key = "\(kind)/\(id.uuidString)"
                let a = local.organizationRevisions[key]
                let b = remote.organizationRevisions[key]
                if a == nil && b == nil { return left[id] ?? right[id] }
                if a == b {
                    // Deletion wins ties. Preserve the already published edit when both revisions match.
                    return left[id] == nil ? nil : right[id]
                }
                return (a ?? .distantPast) > (b ?? .distantPast) ? left[id] : right[id]
            }
        }
        result.manifest.smartCollections = items(local.manifest.smartCollections, remote.manifest.smartCollections, kind: "collection")
        result.manifest.choiceGroups = items(local.manifest.choiceGroups, remote.manifest.choiceGroups, kind: "group")
    }
}
