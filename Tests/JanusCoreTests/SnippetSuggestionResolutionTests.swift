import Foundation
import Testing
@testable import JanusCore

@Suite("Snippet suggestion resolution")
struct SnippetSuggestionResolutionTests {
    @Test("suggested trigger resolution rechecks uniqueness")
    func suggestedTriggerRechecksUniqueness() throws {
        let snippet = Snippet(
            title: "Customer Follow Up",
            triggers: [SnippetTrigger(kind: .prefix, value: "new", usesDefaultPrefix: true)],
            markdown: "Thanks"
        )
        var library = JanusLibrary(snippets: [snippet])
        let suggestion = try #require(
            SnippetSuggestionService.suggestions(for: library).first { $0.kind == .suggestedTrigger }
        )
        let plan = try #require(SnippetSuggestionResolutionService.plan(for: suggestion, in: library))

        _ = try SnippetSuggestionResolutionService.apply(plan, to: &library)
        #expect(library.snippets[0].triggers.contains { trigger in
            CompiledSnippetMatcher.effectiveTrigger(trigger, defaultPrefix: ":") == ":cfu"
        })

        var staleLibrary = JanusLibrary(snippets: [snippet, Snippet(
            title: "Occupied",
            triggers: [SnippetTrigger(kind: .prefix, value: "cfu", usesDefaultPrefix: true)],
            markdown: "Occupied"
        )])
        #expect(throws: SnippetSuggestionResolutionError.noLongerApplicable) {
            try SnippetSuggestionResolutionService.apply(plan, to: &staleLibrary)
        }
    }

    @Test("suggested trigger cards are omitted when the proposed shortcut is already occupied")
    func suggestedTriggerRequiresInitialUniqueness() {
        let placeholder = Snippet(
            title: "Customer Follow Up",
            triggers: [SnippetTrigger(kind: .prefix, value: "new", usesDefaultPrefix: true)],
            markdown: "Thanks"
        )
        let occupied = Snippet(
            title: "Existing",
            triggers: [SnippetTrigger(kind: .prefix, value: "cfu", usesDefaultPrefix: true)],
            markdown: "Existing"
        )
        let suggestions = SnippetSuggestionService.suggestions(
            for: JanusLibrary(snippets: [placeholder, occupied])
        )

        #expect(!suggestions.contains { $0.kind == .suggestedTrigger && $0.snippetID == placeholder.id })
    }

    @Test("exact duplicates ignore identity and usage while preserving semantic fields")
    func exactDuplicateClassificationIsStrict() {
        let folderID = UUID()
        let tagID = UUID()
        let channelID = UUID()
        let oldDate = Date(timeIntervalSince1970: 100)
        let asset = SnippetAsset(
            contentHash: "hash",
            mediaType: "image/png",
            originalFilename: "image.png",
            byteSize: 12,
            pixelWidth: 2,
            pixelHeight: 3,
            accessibilityDescription: "Image"
        )
        let first = Snippet(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            title: "Greeting",
            folderID: folderID,
            tagIDs: [tagID],
            triggers: [SnippetTrigger(kind: .prefix, value: "hi", usesDefaultPrefix: true, wordBoundary: true)],
            appScopes: [AppScopeRule(bundleIdentifier: "com.example.app")],
            channelID: channelID,
            markdown: "Hello ![image](asset://hash)",
            insertionMode: .markdown,
            trust: .trusted,
            updatedAt: oldDate,
            assets: [asset]
        )
        var second = first
        second.id = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        second.updatedAt = oldDate.addingTimeInterval(100)
        second.triggers[0].id = UUID()
        second.assets[0].id = UUID()

        let library = JanusLibrary(
            snippets: [first, second],
            usageMetrics: [SnippetUsageMetric(snippetID: second.id, expansionCount: 4)]
        )
        #expect(SnippetSuggestionResolutionService.exactDuplicateGroups(in: library) == [[first.id, second.id]])
        #expect(SnippetSuggestionResolutionService.canonicalSurvivor(in: [first.id, second.id], library: library) == second.id)

        var variants: [Snippet] = []
        var changed = second; changed.title = "Different"; variants.append(changed)
        changed = second; changed.markdown = "Different"; variants.append(changed)
        changed = second; changed.folderID = UUID(); variants.append(changed)
        changed = second; changed.tagIDs = [UUID()]; variants.append(changed)
        changed = second; changed.triggers[0].value = "bye"; variants.append(changed)
        changed = second; changed.appScopes = [AppScopeRule(bundleIdentifier: "com.other")]; variants.append(changed)
        changed = second; changed.insertionMode = .richText; variants.append(changed)
        changed = second; changed.trust = .untrusted; variants.append(changed)
        changed = second; changed.channelID = UUID(); variants.append(changed)
        changed = second; changed.assets[0].contentHash = "other"; variants.append(changed)

        for variant in variants {
            #expect(SnippetSuggestionResolutionService.exactDuplicateGroups(
                in: JanusLibrary(snippets: [first, variant])
            ).isEmpty)
        }

        changed = second
        changed.packageProvenance = PackageProvenance(packageName: "package")
        #expect(SnippetSuggestionResolutionService.exactDuplicateGroups(
            in: JanusLibrary(snippets: [first, changed])
        ).isEmpty)

        changed = second
        changed.action = ActionDefinition(kind: .shell, source: "date")
        changed.insertionMode = .action
        #expect(SnippetSuggestionResolutionService.exactDuplicateGroups(
            in: JanusLibrary(snippets: [first, changed])
        ).isEmpty)

        changed = second
        changed.builtInKind = .date
        #expect(SnippetSuggestionResolutionService.exactDuplicateGroups(
            in: JanusLibrary(snippets: [first, changed])
        ).isEmpty)
    }

    @Test("duplicate resolution aggregates metrics and deletes only redundant copies")
    func duplicateResolutionAggregatesMetrics() throws {
        let firstID = UUID(uuidString: "00000000-0000-0000-0000-000000000010")!
        let secondID = UUID(uuidString: "00000000-0000-0000-0000-000000000020")!
        let first = duplicateSnippet(id: firstID, updatedAt: Date(timeIntervalSince1970: 100))
        let second = duplicateSnippet(id: secondID, updatedAt: Date(timeIntervalSince1970: 200))
        var library = JanusLibrary(
            snippets: [first, second],
            usageMetrics: [
                SnippetUsageMetric(
                    snippetID: firstID,
                    expansionCount: 8,
                    failedExpansionCount: 1,
                    lastUsedAt: Date(timeIntervalSince1970: 300),
                    appUsageSummary: ["app.one": 3],
                    estimatedSecondsSaved: 20
                ),
                SnippetUsageMetric(
                    snippetID: secondID,
                    expansionCount: 2,
                    failedExpansionCount: 4,
                    lastUsedAt: Date(timeIntervalSince1970: 400),
                    appUsageSummary: ["app.one": 1, "app.two": 2],
                    estimatedSecondsSaved: 10
                )
            ]
        )
        let suggestion = try #require(
            SnippetSuggestionService.suggestions(for: library).first { $0.kind == .exactDuplicate }
        )
        let plan = try #require(SnippetSuggestionResolutionService.plan(for: suggestion, in: library))
        let outcome = try SnippetSuggestionResolutionService.apply(plan, to: &library, now: Date(timeIntervalSince1970: 500))

        #expect(outcome.selectedSnippetID == firstID)
        #expect(outcome.removedSnippetIDs == [secondID])
        #expect(library.snippets.map(\.id) == [firstID])
        let metric = try #require(library.usageMetrics.first)
        #expect(metric.snippetID == firstID)
        #expect(metric.expansionCount == 10)
        #expect(metric.failedExpansionCount == 5)
        #expect(metric.lastUsedAt == Date(timeIntervalSince1970: 400))
        #expect(metric.appUsageSummary == ["app.one": 4, "app.two": 2])
        #expect(metric.estimatedSecondsSaved == 30)
    }

    @Test("duplicate planning leaves the library unchanged until confirmation")
    func duplicatePlanningDoesNotMutate() throws {
        let first = duplicateSnippet(id: UUID(), updatedAt: Date(timeIntervalSince1970: 100))
        let second = duplicateSnippet(id: UUID(), updatedAt: Date(timeIntervalSince1970: 200))
        let library = JanusLibrary(snippets: [first, second])
        let original = library
        let suggestion = try #require(
            SnippetSuggestionService.suggestions(for: library).first { $0.kind == .exactDuplicate }
        )

        _ = try #require(SnippetSuggestionResolutionService.plan(for: suggestion, in: library))

        #expect(library == original)
    }

    @Test("divergent conflicts never receive deterministic deletion plans")
    func divergentConflictHasNoPlan() throws {
        let first = Snippet(
            title: "First",
            triggers: [SnippetTrigger(kind: .prefix, value: "dup", usesDefaultPrefix: true)],
            markdown: "One"
        )
        let second = Snippet(
            title: "Second",
            triggers: [SnippetTrigger(kind: .prefix, value: "dup", usesDefaultPrefix: true)],
            markdown: "Two"
        )
        let library = JanusLibrary(snippets: [first, second])
        let suggestion = try #require(
            SnippetSuggestionService.suggestions(for: library).first { $0.kind == .conflictWarning }
        )
        #expect(SnippetSuggestionResolutionService.plan(for: suggestion, in: library) == nil)
    }

    private func duplicateSnippet(id: UUID, updatedAt: Date) -> Snippet {
        Snippet(
            id: id,
            title: "Greeting",
            triggers: [SnippetTrigger(kind: .prefix, value: "hi", usesDefaultPrefix: true)],
            markdown: "Hello",
            updatedAt: updatedAt
        )
    }
}
