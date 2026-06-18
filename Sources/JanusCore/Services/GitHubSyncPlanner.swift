import Foundation

public struct SnippetRevision: Equatable, Sendable {
    public var id: UUID
    public var updatedAt: Date
    public var checksum: String

    public init(id: UUID, updatedAt: Date, checksum: String) {
        self.id = id
        self.updatedAt = updatedAt
        self.checksum = checksum
    }
}

public enum SyncDecision: Equatable, Sendable {
    case uploadLocal(UUID)
    case downloadRemote(UUID)
    case unchanged(UUID)
    case conflict(UUID)
}

public struct SyncPlan: Equatable, Sendable {
    public var decisions: [SyncDecision]

    public init(decisions: [SyncDecision]) {
        self.decisions = decisions
    }
}

public enum GitHubSyncPlanner {
    public static func plan(local: [SnippetRevision], remote: [SnippetRevision]) -> SyncPlan {
        let localByID = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) })
        let remoteByID = Dictionary(uniqueKeysWithValues: remote.map { ($0.id, $0) })
        let allIDs = Set(localByID.keys).union(remoteByID.keys)

        let decisions = allIDs.sorted { $0.uuidString < $1.uuidString }.map { id -> SyncDecision in
            switch (localByID[id], remoteByID[id]) {
            case let (local?, remote?):
                if local.checksum == remote.checksum {
                    return .unchanged(id)
                }
                if local.updatedAt > remote.updatedAt {
                    return .uploadLocal(id)
                }
                if remote.updatedAt > local.updatedAt {
                    return .downloadRemote(id)
                }
                return .conflict(id)
            case (_?, nil):
                return .uploadLocal(id)
            case (nil, _?):
                return .downloadRemote(id)
            case (nil, nil):
                return .unchanged(id)
            }
        }

        return SyncPlan(decisions: decisions)
    }
}

public enum SecretRedactor {
    public static func redactedForStorage(_ value: String) -> String {
        guard !value.isEmpty else { return "" }
        return "••••••••"
    }
}
