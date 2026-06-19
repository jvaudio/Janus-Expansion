import Foundation

public struct SnippetUsageMetric: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID { snippetID }
    public var snippetID: UUID
    public var expansionCount: Int
    public var failedExpansionCount: Int
    public var lastUsedAt: Date?
    public var appUsageSummary: [String: Int]
    public var estimatedSecondsSaved: Int

    public init(
        snippetID: UUID,
        expansionCount: Int = 0,
        failedExpansionCount: Int = 0,
        lastUsedAt: Date? = nil,
        appUsageSummary: [String: Int] = [:],
        estimatedSecondsSaved: Int = 0
    ) {
        self.snippetID = snippetID
        self.expansionCount = expansionCount
        self.failedExpansionCount = failedExpansionCount
        self.lastUsedAt = lastUsedAt
        self.appUsageSummary = appUsageSummary
        self.estimatedSecondsSaved = estimatedSecondsSaved
    }
}

public enum LibraryHealthIssueKind: String, Codable, CaseIterable, Sendable {
    case conflict
    case unusedSnippet
    case reviewRequired
    case failedExpansion
    case missingMetadata
    case staleSnippet
}

public struct LibraryHealthIssue: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var kind: LibraryHealthIssueKind
    public var snippetID: UUID?
    public var message: String
    public var severity: ExpansionDiagnosticSeverity

    public init(
        id: UUID = UUID(),
        kind: LibraryHealthIssueKind,
        snippetID: UUID? = nil,
        message: String,
        severity: ExpansionDiagnosticSeverity = .warning
    ) {
        self.id = id
        self.kind = kind
        self.snippetID = snippetID
        self.message = message
        self.severity = severity
    }
}

