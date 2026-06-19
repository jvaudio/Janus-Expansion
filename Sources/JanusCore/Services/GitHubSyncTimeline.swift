import Foundation

public enum GitHubSyncTimelinePhase: String, Codable, CaseIterable, Sendable {
    case repositoryPrepared
    case remoteConfigured
    case remoteFetched
    case previewBuilt
    case mergedLibrary
    case libraryWritten
    case committed
    case pushed
}

public enum GitHubSyncTimelineStatus: String, Codable, CaseIterable, Sendable {
    case started
    case succeeded
    case skipped
    case failed
}

public struct GitHubSyncTimelineEvent: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var phase: GitHubSyncTimelinePhase
    public var status: GitHubSyncTimelineStatus
    public var message: String
    public var command: String?
    public var occurredAt: Date

    public init(
        id: UUID = UUID(),
        phase: GitHubSyncTimelinePhase,
        status: GitHubSyncTimelineStatus,
        message: String,
        command: String? = nil,
        occurredAt: Date = Date()
    ) {
        self.id = id
        self.phase = phase
        self.status = status
        self.message = message
        self.command = command
        self.occurredAt = occurredAt
    }
}

public struct GitHubSyncRunResult: Equatable, Sendable {
    public var library: JanusLibrary
    public var timeline: [GitHubSyncTimelineEvent]

    public init(library: JanusLibrary, timeline: [GitHubSyncTimelineEvent]) {
        self.library = library
        self.timeline = timeline
    }
}

public struct GitHubSyncPreviewResult: Equatable, Sendable {
    public var preview: GitHubSyncPreview
    public var timeline: [GitHubSyncTimelineEvent]

    public init(preview: GitHubSyncPreview, timeline: [GitHubSyncTimelineEvent]) {
        self.preview = preview
        self.timeline = timeline
    }
}
