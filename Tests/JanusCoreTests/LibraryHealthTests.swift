import Foundation
import Testing
@testable import JanusCore

@Suite("Library health and usage")
struct LibraryHealthTests {
    @Test("records local usage metrics without raw content")
    func recordsUsageMetrics() {
        let snippetID = UUID()
        let app = FocusedApplication(bundleIdentifier: "com.example.Notes", processName: "Notes")
        var metrics: [SnippetUsageMetric] = []

        LibraryUsageService.record(
            SnippetUsageEvent(
                snippetID: snippetID,
                kind: .expanded,
                focusedApplication: app,
                insertedCharacterCount: 80,
                occurredAt: Date(timeIntervalSince1970: 1_800_000_000)
            ),
            metrics: &metrics
        )
        LibraryUsageService.record(
            SnippetUsageEvent(snippetID: snippetID, kind: .failed, focusedApplication: app),
            metrics: &metrics
        )

        #expect(metrics.count == 1)
        #expect(metrics.first?.expansionCount == 1)
        #expect(metrics.first?.failedExpansionCount == 1)
        #expect(metrics.first?.appUsageSummary["com.example.Notes"] == 1)
        #expect(metrics.first?.estimatedSecondsSaved == 10)
    }

    @Test("summarizes and resets usage metrics")
    func summarizesAndResetsUsageMetrics() {
        var metrics = [
            SnippetUsageMetric(snippetID: UUID(), expansionCount: 2, failedExpansionCount: 1, estimatedSecondsSaved: 12),
            SnippetUsageMetric(snippetID: UUID(), expansionCount: 3, failedExpansionCount: 0, estimatedSecondsSaved: 8)
        ]

        let summary = LibraryUsageService.summary(metrics: metrics)

        #expect(summary.expansionCount == 5)
        #expect(summary.failedExpansionCount == 1)
        #expect(summary.estimatedSecondsSaved == 20)
        #expect(summary.trackedSnippetCount == 2)

        LibraryUsageService.reset(metrics: &metrics)

        #expect(metrics.isEmpty)
    }

    @Test("reports library health issues")
    func reportsLibraryHealthIssues() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let staleDate = now.addingTimeInterval(-120 * 24 * 60 * 60)
        let first = Snippet(
            title: "First",
            triggers: [SnippetTrigger(kind: .prefix, value: "same", usesDefaultPrefix: true)],
            markdown: "One",
            updatedAt: staleDate
        )
        let second = Snippet(
            title: "Second",
            triggers: [SnippetTrigger(kind: .prefix, value: "same", usesDefaultPrefix: true)],
            markdown: "Two",
            trust: .packageReviewRequired,
            updatedAt: now
        )
        let library = JanusLibrary(
            snippets: [first, second],
            usageMetrics: [SnippetUsageMetric(snippetID: second.id, failedExpansionCount: 2)]
        )

        let issues = LibraryHealthService.issues(for: library, now: now)

        #expect(issues.contains { $0.kind == .conflict && $0.snippetID == first.id })
        #expect(issues.contains { $0.kind == .reviewRequired && $0.snippetID == second.id })
        #expect(issues.contains { $0.kind == .failedExpansion && $0.snippetID == second.id })
        #expect(issues.contains { $0.kind == .unusedSnippet && $0.snippetID == first.id })
        #expect(issues.contains { $0.kind == .staleSnippet && $0.snippetID == first.id })
    }
}
