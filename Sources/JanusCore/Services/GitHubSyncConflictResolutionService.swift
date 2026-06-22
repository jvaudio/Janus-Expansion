import Foundation

public enum GitHubSyncConflictResolutionChoice: String, Codable, CaseIterable, Sendable {
    case keepLocal
    case acceptRemoteReviewRequired
    case duplicateRemote
    case renameLocalTrigger
    case disableLocal
    case manualMerge
}

public struct GitHubSyncConflictResolution: Codable, Equatable, Sendable {
    public var snippetID: UUID
    public var choice: GitHubSyncConflictResolutionChoice
    public var mergedTitle: String?
    public var mergedMarkdown: String?
    public var resolvedAt: Date

    public init(
        snippetID: UUID,
        choice: GitHubSyncConflictResolutionChoice,
        mergedTitle: String? = nil,
        mergedMarkdown: String? = nil,
        resolvedAt: Date = Date()
    ) {
        self.snippetID = snippetID
        self.choice = choice
        self.mergedTitle = mergedTitle
        self.mergedMarkdown = mergedMarkdown
        self.resolvedAt = resolvedAt
    }
}

public struct GitHubSyncConflictResolutionResult: Equatable, Sendable {
    public var library: JanusLibrary
    public var previewChange: GitHubSyncSnippetChange
    public var timelineEvent: GitHubSyncTimelineEvent

    public init(
        library: JanusLibrary,
        previewChange: GitHubSyncSnippetChange,
        timelineEvent: GitHubSyncTimelineEvent
    ) {
        self.library = library
        self.previewChange = previewChange
        self.timelineEvent = timelineEvent
    }
}

public enum GitHubSyncConflictResolutionService {
    public static func resolve(
        change: GitHubSyncSnippetChange,
        resolution: GitHubSyncConflictResolution,
        in library: JanusLibrary,
        defaultPrefix: String = ":"
    ) -> GitHubSyncConflictResolutionResult? {
        guard change.kind == .conflict,
              change.snippetID == resolution.snippetID,
              let local = change.localSnippet,
              let remote = change.remoteSnippet
        else {
            return nil
        }

        var resolvedLibrary = library
        let reviewReasons = GitHubSyncPlanner.remoteReviewReasons(kind: .conflict, local: local, remote: remote)
        let message: String
        let previewChange: GitHubSyncSnippetChange

        switch resolution.choice {
        case .keepLocal:
            upsert(local, in: &resolvedLibrary)
            message = "Kept local \(local.title) for sync conflict."
            previewChange = resolvedPreviewChange(
                change: change,
                kind: .uploadLocal,
                title: local.title,
                local: local,
                remote: remote,
                reviewReasons: []
            )

        case .acceptRemoteReviewRequired:
            let accepted = reviewProtectedRemote(remote, local: local, reviewReasons: reviewReasons, now: resolution.resolvedAt)
            upsert(accepted, in: &resolvedLibrary)
            message = "Accepted remote \(remote.title) for sync conflict."
            previewChange = resolvedPreviewChange(
                change: change,
                kind: .downloadRemote,
                title: accepted.title,
                local: local,
                remote: accepted,
                reviewReasons: reviewReasons
            )

        case .duplicateRemote:
            var duplicate = reviewProtectedRemote(remote, local: nil, reviewReasons: reviewReasons, now: resolution.resolvedAt)
            duplicate.id = UUID()
            duplicate.title = "\(remote.title) (Remote)"
            upsert(local, in: &resolvedLibrary)
            resolvedLibrary.snippets.append(duplicate)
            message = "Duplicated remote \(remote.title) and kept local \(local.title)."
            previewChange = resolvedPreviewChange(
                change: change,
                kind: .uploadLocal,
                title: duplicate.title,
                local: local,
                remote: duplicate,
                reviewReasons: reviewReasons
            )

        case .renameLocalTrigger:
            upsert(local, in: &resolvedLibrary)
            let trigger = commonTrigger(local: local, remote: remote, defaultPrefix: defaultPrefix)
                ?? local.triggers.first.map { CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: defaultPrefix) }
                ?? ""
            _ = ConflictResolutionService.renameConflictingTrigger(
                snippetID: local.id,
                conflictTrigger: trigger,
                in: &resolvedLibrary,
                now: resolution.resolvedAt
            )
            let renamed = resolvedLibrary.snippets.first { $0.id == local.id } ?? local
            message = "Renamed local trigger for \(local.title)."
            previewChange = resolvedPreviewChange(
                change: change,
                kind: .uploadLocal,
                title: renamed.title,
                local: renamed,
                remote: remote,
                reviewReasons: []
            )

        case .disableLocal:
            upsert(local, in: &resolvedLibrary)
            _ = ConflictResolutionService.disableSnippet(
                snippetID: local.id,
                in: &resolvedLibrary,
                now: resolution.resolvedAt
            )
            let disabled = resolvedLibrary.snippets.first { $0.id == local.id } ?? local
            message = "Disabled local \(local.title) for sync conflict."
            previewChange = resolvedPreviewChange(
                change: change,
                kind: .uploadLocal,
                title: disabled.title,
                local: disabled,
                remote: remote,
                reviewReasons: []
            )

        case .manualMerge:
            var merged = local
            merged.title = resolution.mergedTitle?.isEmpty == false ? resolution.mergedTitle! : local.title
            merged.markdown = resolution.mergedMarkdown ?? local.markdown
            if !reviewReasons.isEmpty {
                merged.trust = .packageReviewRequired
            }
            merged.updatedAt = resolution.resolvedAt
            upsert(merged, in: &resolvedLibrary)
            message = "Manually merged \(local.title) with remote conflict."
            previewChange = resolvedPreviewChange(
                change: change,
                kind: .uploadLocal,
                title: merged.title,
                local: merged,
                remote: remote,
                reviewReasons: reviewReasons
            )
        }

        resolvedLibrary.snippets.sort { $0.updatedAt > $1.updatedAt }
        return GitHubSyncConflictResolutionResult(
            library: resolvedLibrary,
            previewChange: previewChange,
            timelineEvent: GitHubSyncTimelineEvent(
                phase: .mergedLibrary,
                status: .succeeded,
                message: message,
                occurredAt: resolution.resolvedAt
            )
        )
    }

    private static func reviewProtectedRemote(
        _ remote: Snippet,
        local: Snippet?,
        reviewReasons: [String],
        now: Date
    ) -> Snippet {
        var accepted = remote
        if !reviewReasons.isEmpty {
            accepted.trust = .packageReviewRequired
        }
        accepted.updatedAt = now
        return accepted
    }

    private static func upsert(_ snippet: Snippet, in library: inout JanusLibrary) {
        if let index = library.snippets.firstIndex(where: { $0.id == snippet.id }) {
            library.snippets[index] = snippet
        } else {
            library.snippets.append(snippet)
        }
    }

    private static func resolvedPreviewChange(
        change: GitHubSyncSnippetChange,
        kind: GitHubSyncChangeKind,
        title: String,
        local: Snippet?,
        remote: Snippet?,
        reviewReasons: [String]
    ) -> GitHubSyncSnippetChange {
        GitHubSyncSnippetChange(
            snippetID: change.snippetID,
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
            localTriggerSummary: change.localTriggerSummary,
            remoteTriggerSummary: change.remoteTriggerSummary,
            requiresReview: !reviewReasons.isEmpty,
            reviewReasons: reviewReasons
        )
    }

    private static func commonTrigger(local: Snippet, remote: Snippet, defaultPrefix: String) -> String? {
        let localTriggers = Set(local.triggers.map { CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: defaultPrefix) })
        return remote.triggers
            .map { CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: defaultPrefix) }
            .first { localTriggers.contains($0) }
    }
}
