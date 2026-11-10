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

    public init(snippet: Snippet) {
        self.init(
            id: snippet.id,
            updatedAt: snippet.updatedAt,
            checksum: GitHubSyncPlanner.checksum(for: snippet)
        )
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

public enum GitHubSyncChangeKind: String, Codable, Equatable, Sendable {
    case uploadLocal
    case downloadRemote
    case unchanged
    case conflict
}

public struct GitHubSyncSnippetChange: Equatable, Identifiable, Sendable {
    public var id: String
    public var snippetID: UUID
    public var kind: GitHubSyncChangeKind
    public var title: String
    public var localSnippet: Snippet?
    public var remoteSnippet: Snippet?
    public var localTitle: String?
    public var remoteTitle: String?
    public var localUpdatedAt: Date?
    public var remoteUpdatedAt: Date?
    public var localTrust: TrustState?
    public var remoteTrust: TrustState?
    public var localTriggerSummary: [String]
    public var remoteTriggerSummary: [String]
    public var requiresReview: Bool
    public var reviewReasons: [String]

    public init(
        snippetID: UUID,
        kind: GitHubSyncChangeKind,
        title: String,
        localSnippet: Snippet? = nil,
        remoteSnippet: Snippet? = nil,
        localTitle: String? = nil,
        remoteTitle: String? = nil,
        localUpdatedAt: Date? = nil,
        remoteUpdatedAt: Date? = nil,
        localTrust: TrustState? = nil,
        remoteTrust: TrustState? = nil,
        localTriggerSummary: [String] = [],
        remoteTriggerSummary: [String] = [],
        requiresReview: Bool = false,
        reviewReasons: [String] = []
    ) {
        self.id = "\(kind.rawValue)-\(snippetID.uuidString)"
        self.snippetID = snippetID
        self.kind = kind
        self.title = title
        self.localSnippet = localSnippet
        self.remoteSnippet = remoteSnippet
        self.localTitle = localTitle
        self.remoteTitle = remoteTitle
        self.localUpdatedAt = localUpdatedAt
        self.remoteUpdatedAt = remoteUpdatedAt
        self.localTrust = localTrust
        self.remoteTrust = remoteTrust
        self.localTriggerSummary = localTriggerSummary
        self.remoteTriggerSummary = remoteTriggerSummary
        self.requiresReview = requiresReview
        self.reviewReasons = reviewReasons
    }
}

public struct GitHubSyncPreview: Equatable, Sendable {
    public var remoteURL: String
    public var branch: String
    public var localSnippetCount: Int
    public var remoteSnippetCount: Int
    public var changes: [GitHubSyncSnippetChange]
    public var warnings: [String]
    public var generatedAt: Date

    public init(
        remoteURL: String,
        branch: String,
        localSnippetCount: Int,
        remoteSnippetCount: Int,
        changes: [GitHubSyncSnippetChange],
        warnings: [String] = [],
        generatedAt: Date = Date()
    ) {
        self.remoteURL = remoteURL
        self.branch = branch
        self.localSnippetCount = localSnippetCount
        self.remoteSnippetCount = remoteSnippetCount
        self.changes = changes
        self.warnings = warnings
        self.generatedAt = generatedAt
    }

    public var uploadCount: Int {
        changes.filter { $0.kind == .uploadLocal }.count
    }

    public var downloadCount: Int {
        changes.filter { $0.kind == .downloadRemote }.count
    }

    public var conflictCount: Int {
        changes.filter { $0.kind == .conflict }.count
    }

    public var reviewRequiredCount: Int {
        changes.filter(\.requiresReview).count
    }

    public var hasBlockingConflicts: Bool {
        conflictCount > 0
    }

    public var hasRemoteTrustChanges: Bool {
        reviewRequiredCount > 0
    }
}

public enum GitHubSyncPlanner {
    public static func plan(local: [SnippetRevision], remote: [SnippetRevision]) -> SyncPlan {
        let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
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

    public static func preview(
        local: JanusLibrary,
        remote: JanusLibrary,
        remoteURL: String,
        branch: String,
        generatedAt: Date = Date()
    ) -> GitHubSyncPreview {
        var local = local
        var remote = remote
        let deletions = SnippetDeletionService.merged(local.snippetDeletions, remote.snippetDeletions)
        local.snippetDeletions = deletions
        remote.snippetDeletions = deletions
        let before = local.snippets + remote.snippets
        SnippetDeletionService.apply(to: &local)
        SnippetDeletionService.apply(to: &remote)
        let removed = Set(before.filter { snippet in
            deletions[snippet.id.uuidString].map { $0 >= snippet.updatedAt } ?? false
        }.map(\.title)).sorted()
        let localRevisions = local.snippets.map(SnippetRevision.init(snippet:))
        let remoteRevisions = remote.snippets.map(SnippetRevision.init(snippet:))
        let plan = plan(local: localRevisions, remote: remoteRevisions)
        let localByID = Dictionary(local.snippets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let remoteByID = Dictionary(remote.snippets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var warnings: [String] = removed.map { "Sync will preserve deletion of \($0)." }
        let changes = plan.decisions.compactMap { decision -> GitHubSyncSnippetChange? in
            switch decision {
            case let .unchanged(id):
                return makeChange(
                    id: id,
                    kind: .unchanged,
                    local: localByID[id],
                    remote: remoteByID[id],
                    defaultPrefix: local.manifest.settings.defaultPrefix
                )
            case let .uploadLocal(id):
                return makeChange(
                    id: id,
                    kind: .uploadLocal,
                    local: localByID[id],
                    remote: remoteByID[id],
                    defaultPrefix: local.manifest.settings.defaultPrefix
                )
            case let .downloadRemote(id):
                return makeChange(
                    id: id,
                    kind: .downloadRemote,
                    local: localByID[id],
                    remote: remoteByID[id],
                    defaultPrefix: local.manifest.settings.defaultPrefix
                )
            case let .conflict(id):
                if let local = localByID[id], let remote = remoteByID[id] {
                    warnings.append("Both \(local.title) and \(remote.title) changed at the same time. Resolve before applying sync.")
                }
                return makeChange(
                    id: id,
                    kind: .conflict,
                    local: localByID[id],
                    remote: remoteByID[id],
                    defaultPrefix: local.manifest.settings.defaultPrefix
                )
            }
        }

        return GitHubSyncPreview(
            remoteURL: remoteURL,
            branch: branch,
            localSnippetCount: local.snippets.count,
            remoteSnippetCount: remote.snippets.count,
            changes: changes,
            warnings: warnings,
            generatedAt: generatedAt
        )
    }

    public static func checksum(for snippet: Snippet) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        guard let data = try? encoder.encode(snippet) else {
            return "\(snippet.id.uuidString)-\(snippet.updatedAt.timeIntervalSince1970)"
        }

        return String(data: data, encoding: .utf8) ?? "\(snippet.id.uuidString)-\(data.count)"
    }

    private static func makeChange(
        id: UUID,
        kind: GitHubSyncChangeKind,
        local: Snippet?,
        remote: Snippet?,
        defaultPrefix: String
    ) -> GitHubSyncSnippetChange? {
        guard local != nil || remote != nil else { return nil }

        let reviewReasons = remoteReviewReasons(kind: kind, local: local, remote: remote)
        let title = remote?.title ?? local?.title ?? "Snippet"
        return GitHubSyncSnippetChange(
            snippetID: id,
            kind: kind,
            title: title,
            localSnippet: local,
            remoteSnippet: remote,
            localTitle: local?.title,
            remoteTitle: remote?.title,
            localUpdatedAt: local?.updatedAt,
            remoteUpdatedAt: remote?.updatedAt,
            localTrust: local?.trust,
            remoteTrust: remote?.trust,
            localTriggerSummary: local?.triggers.map { CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: defaultPrefix) } ?? [],
            remoteTriggerSummary: remote?.triggers.map { CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: defaultPrefix) } ?? [],
            requiresReview: !reviewReasons.isEmpty,
            reviewReasons: reviewReasons
        )
    }

    public static func remoteReviewReasons(kind: GitHubSyncChangeKind, local: Snippet?, remote: Snippet?) -> [String] {
        guard kind == .downloadRemote || kind == .conflict else { return [] }
        guard let remote else { return [] }

        var reasons: [String] = []
        if remote.action != nil || remote.insertionMode == .action {
            reasons.append("Remote change introduces action execution.")
        }
        if remote.packageProvenance != nil {
            reasons.append("Remote change comes from package provenance.")
        }
        if remote.trust != .trusted {
            reasons.append("Remote snippet is not trusted.")
        }
        if let local, local.trust != remote.trust {
            reasons.append("Remote change modifies trust state.")
        }
        let localDynamicMarkers = local.map { PackageUpdateDiff.dynamicMarkers(in: $0.markdown) } ?? []
        let remoteDynamicMarkers = PackageUpdateDiff.dynamicMarkers(in: remote.markdown)
        if !remoteDynamicMarkers.isEmpty, localDynamicMarkers != remoteDynamicMarkers {
            reasons.append("Remote change introduces or changes dynamic template content.")
        }
        if let local, local.triggers.contains(where: { $0.kind == .regex }) != remote.triggers.contains(where: { $0.kind == .regex }) {
            reasons.append("Remote change modifies regex trigger usage.")
        } else if local == nil, remote.triggers.contains(where: { $0.kind == .regex }) {
            reasons.append("Remote change introduces regex trigger usage.")
        }
        if let local, local.appScopes != remote.appScopes {
            reasons.append("Remote change modifies app scope.")
        } else if local == nil, !remote.appScopes.isEmpty {
            reasons.append("Remote change introduces app scope.")
        }

        return reasons
    }
}

public enum SecretRedactor {
    public static func redactedForStorage(_ value: String) -> String {
        guard !value.isEmpty else { return "" }
        return "••••••••"
    }
}
