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

public enum SnippetUsageEventKind: String, Codable, Sendable {
    case expanded
    case failed
}

public struct SnippetUsageEvent: Codable, Equatable, Sendable {
    public var snippetID: UUID
    public var kind: SnippetUsageEventKind
    public var focusedApplication: FocusedApplication?
    public var insertedCharacterCount: Int
    public var occurredAt: Date

    public init(
        snippetID: UUID,
        kind: SnippetUsageEventKind,
        focusedApplication: FocusedApplication? = nil,
        insertedCharacterCount: Int = 0,
        occurredAt: Date = Date()
    ) {
        self.snippetID = snippetID
        self.kind = kind
        self.focusedApplication = focusedApplication
        self.insertedCharacterCount = max(0, insertedCharacterCount)
        self.occurredAt = occurredAt
    }
}

public enum LibraryHealthIssueKind: String, Codable, CaseIterable, Sendable {
    case conflict
    case unusedSnippet
    case reviewRequired
    case failedExpansion
    case missingMetadata
    case staleSnippet
    case pendingReview
}

public struct LibraryHealthIssue: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var kind: LibraryHealthIssueKind
    public var snippetID: UUID?
    public var message: String
    public var severity: ExpansionDiagnosticSeverity

    /// Health reports are recomputed during view updates. Preserve row identity across reports
    /// so buttons and entrance animations aren't recreated on every store notification.
    public var presentationID: String {
        "\(kind.rawValue)|\(snippetID?.uuidString ?? "library")|\(message)"
    }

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

public struct LibraryUsageSummary: Codable, Equatable, Sendable {
    public var expansionCount: Int
    public var failedExpansionCount: Int
    public var estimatedSecondsSaved: Int
    public var trackedSnippetCount: Int

    public init(
        expansionCount: Int = 0,
        failedExpansionCount: Int = 0,
        estimatedSecondsSaved: Int = 0,
        trackedSnippetCount: Int = 0
    ) {
        self.expansionCount = expansionCount
        self.failedExpansionCount = failedExpansionCount
        self.estimatedSecondsSaved = estimatedSecondsSaved
        self.trackedSnippetCount = trackedSnippetCount
    }
}

public enum LibraryUsageService {
    public static func record(_ event: SnippetUsageEvent, metrics: inout [SnippetUsageMetric]) {
        let index = metrics.firstIndex { $0.snippetID == event.snippetID }
        var metric = index.map { metrics[$0] } ?? SnippetUsageMetric(snippetID: event.snippetID)

        switch event.kind {
        case .expanded:
            metric.expansionCount += 1
            metric.lastUsedAt = event.occurredAt
            metric.estimatedSecondsSaved += estimatedSecondsSaved(characterCount: event.insertedCharacterCount)
            if let app = event.focusedApplication {
                let key = app.bundleIdentifier ?? app.processName
                metric.appUsageSummary[key, default: 0] += 1
            }
        case .failed:
            metric.failedExpansionCount += 1
        }

        if let index {
            metrics[index] = metric
        } else {
            metrics.append(metric)
        }
    }

    public static func reset(metrics: inout [SnippetUsageMetric]) {
        metrics.removeAll()
    }

    public static func summary(metrics: [SnippetUsageMetric]) -> LibraryUsageSummary {
        LibraryUsageSummary(
            expansionCount: metrics.reduce(0) { $0 + $1.expansionCount },
            failedExpansionCount: metrics.reduce(0) { $0 + $1.failedExpansionCount },
            estimatedSecondsSaved: metrics.reduce(0) { $0 + $1.estimatedSecondsSaved },
            trackedSnippetCount: metrics.count
        )
    }

    private static func estimatedSecondsSaved(characterCount: Int) -> Int {
        max(1, characterCount / 8)
    }
}

public enum LibraryHealthService {
    public static func issues(
        for library: JanusLibrary,
        now: Date = Date(),
        staleAfterDays: Int = 90,
        conflictReport suppliedReport: ConflictReport? = nil
    ) -> [LibraryHealthIssue] {
        var issues: [LibraryHealthIssue] = []
        let conflictReport = suppliedReport ?? ConflictDetector.report(for: library)
        let metricsByID = Dictionary(library.usageMetrics.map { ($0.snippetID, $0) }, uniquingKeysWith: { a, _ in a })

        for conflict in conflictReport.triggerConflicts {
            for snippetID in conflict.snippetIDs {
                issues.append(LibraryHealthIssue(
                    kind: .conflict,
                    snippetID: snippetID,
                    message: "Trigger conflict on \(conflict.trigger).",
                    severity: conflict.severity == .blocking ? .error : .warning
                ))
            }
        }

        for record in SnippetReviewService.pendingRecords(in: library) {
            issues.append(LibraryHealthIssue(
                kind: .pendingReview,
                snippetID: record.snippetID,
                message: "\(record.title) is waiting for review.",
                severity: .info
            ))
        }

        for snippet in library.snippets {
            let metric = metricsByID[snippet.id]

            if snippet.trust == .packageReviewRequired {
                issues.append(LibraryHealthIssue(
                    kind: .reviewRequired,
                    snippetID: snippet.id,
                    message: "\(snippet.title) requires review before use.",
                    severity: .warning
                ))
            }

            if snippet.triggers.isEmpty || snippet.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                issues.append(LibraryHealthIssue(
                    kind: .missingMetadata,
                    snippetID: snippet.id,
                    message: "\(snippet.title.isEmpty ? "Untitled snippet" : snippet.title) is missing a title or trigger.",
                    severity: .info
                ))
            }

            if metric?.failedExpansionCount ?? 0 > 0 {
                issues.append(LibraryHealthIssue(
                    kind: .failedExpansion,
                    snippetID: snippet.id,
                    message: "\(snippet.title) has \(metric?.failedExpansionCount ?? 0) failed expansion attempts.",
                    severity: .warning
                ))
            }

            if metric == nil || metric?.expansionCount == 0 {
                issues.append(LibraryHealthIssue(
                    kind: .unusedSnippet,
                    snippetID: snippet.id,
                    message: "\(snippet.title) has not been used yet.",
                    severity: .info
                ))
            }

            if isStale(snippet: snippet, metric: metric, now: now, staleAfterDays: staleAfterDays) {
                issues.append(LibraryHealthIssue(
                    kind: .staleSnippet,
                    snippetID: snippet.id,
                    message: "\(snippet.title) has not been updated or used recently.",
                    severity: .info
                ))
            }
        }

        return issues
    }

    private static func isStale(
        snippet: Snippet,
        metric: SnippetUsageMetric?,
        now: Date,
        staleAfterDays: Int
    ) -> Bool {
        let cutoff = now.addingTimeInterval(TimeInterval(-max(1, staleAfterDays) * 24 * 60 * 60))
        let activityDate = metric?.lastUsedAt ?? snippet.updatedAt
        return activityDate < cutoff
    }
}
