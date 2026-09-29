import Foundation
import Testing
@testable import JanusCore

@Suite("Snippet suggestions")
struct SnippetSuggestionTests {
    @Test("suggests trigger from title for placeholder snippets")
    func suggestsTriggerFromTitle() {
        let snippet = Snippet(
            title: "Customer Follow Up",
            triggers: [SnippetTrigger(kind: .prefix, value: "new", usesDefaultPrefix: true)],
            markdown: "Thanks"
        )
        let library = JanusLibrary(snippets: [snippet])

        let suggestions = SnippetSuggestionService.suggestions(for: library)

        #expect(suggestions.contains { $0.kind == .suggestedTrigger && $0.proposedTrigger == ":cfu" })
        #expect(suggestions.first { $0.kind == .suggestedTrigger }?.explanation.contains("deterministic") == true)
    }

    @Test("suggests conflict review and similar snippet review")
    func suggestsConflictsAndSimilarSnippets() {
        let first = Snippet(
            title: "Greeting A",
            triggers: [SnippetTrigger(kind: .prefix, value: "gm", usesDefaultPrefix: true)],
            markdown: "Good morning"
        )
        let second = Snippet(
            title: "Greeting B",
            triggers: [SnippetTrigger(kind: .prefix, value: "gm", usesDefaultPrefix: true)],
            markdown: " Good   morning "
        )
        let library = JanusLibrary(snippets: [first, second])

        let suggestions = SnippetSuggestionService.suggestions(for: library)

        #expect(suggestions.contains { $0.kind == .conflictWarning })
        #expect(suggestions.contains { $0.kind == .similarSnippet && $0.relatedSnippetIDs.count == 2 })
    }

    @Test("exact duplicates replace redundant conflict and similar suggestions")
    func exactDuplicatesSuppressRedundantCards() {
        let first = Snippet(
            title: "Greeting",
            triggers: [SnippetTrigger(kind: .prefix, value: "gm", usesDefaultPrefix: true)],
            markdown: "Good morning"
        )
        var second = first
        second.id = UUID()
        second.triggers[0].id = UUID()
        let suggestions = SnippetSuggestionService.suggestions(for: JanusLibrary(snippets: [first, second]))

        #expect(suggestions.filter { $0.kind == .exactDuplicate }.count == 1)
        #expect(!suggestions.contains { $0.kind == .conflictWarning })
        #expect(!suggestions.contains { $0.kind == .similarSnippet })
    }

    @Test("untitled local text snippets receive a missing metadata suggestion")
    func suggestsMissingMetadata() {
        let untitled = Snippet(
            title: "   ",
            triggers: [],
            markdown: "Thanks for following up."
        )
        let suggestions = SnippetSuggestionService.suggestions(for: JanusLibrary(snippets: [untitled]))

        #expect(suggestions.contains { $0.kind == .missingMetadata && $0.snippetID == untitled.id })
    }

    @Test("suggests cleanup from local metrics and health")
    func suggestsCleanup() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let stale = Snippet(
            title: "Old",
            triggers: [SnippetTrigger(kind: .prefix, value: "old", usesDefaultPrefix: true)],
            markdown: "Old",
            updatedAt: now.addingTimeInterval(-120 * 24 * 60 * 60)
        )
        let review = Snippet(
            title: "Review",
            triggers: [SnippetTrigger(kind: .prefix, value: "rev", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .packageReviewRequired,
            action: ActionDefinition(kind: .shell, source: "date")
        )
        let library = JanusLibrary(snippets: [stale, review])

        let suggestions = SnippetSuggestionService.suggestions(for: library, now: now)

        #expect(suggestions.contains { $0.kind == .unusedCleanup && $0.snippetID == stale.id })
        #expect(suggestions.contains { $0.kind == .staleCleanup && $0.snippetID == stale.id })
        #expect(suggestions.contains { $0.kind == .reviewRequired && $0.snippetID == review.id })
    }

    @Test("respects disabled and dismissed suggestions")
    func respectsDisabledAndDismissedSuggestions() {
        let snippet = Snippet(
            title: "Customer Follow Up",
            triggers: [SnippetTrigger(kind: .prefix, value: "new", usesDefaultPrefix: true)],
            markdown: "Thanks"
        )
        let enabledLibrary = JanusLibrary(snippets: [snippet])
        let triggerSuggestion = SnippetSuggestionService.suggestions(for: enabledLibrary)
            .first { $0.kind == .suggestedTrigger }

        var dismissedSettings = JanusSettings(dismissedSuggestionIDs: [triggerSuggestion?.id ?? ""])
        var dismissedManifest = LibraryManifest(settings: dismissedSettings)
        let dismissedLibrary = JanusLibrary(manifest: dismissedManifest, snippets: [snippet])

        #expect(SnippetSuggestionService.suggestions(for: dismissedLibrary).allSatisfy { $0.kind != .suggestedTrigger })

        dismissedSettings.snippetSuggestionsEnabled = false
        dismissedManifest = LibraryManifest(settings: dismissedSettings)
        let disabledLibrary = JanusLibrary(manifest: dismissedManifest, snippets: [snippet])

        #expect(SnippetSuggestionService.suggestions(for: disabledLibrary).isEmpty)
    }
}
