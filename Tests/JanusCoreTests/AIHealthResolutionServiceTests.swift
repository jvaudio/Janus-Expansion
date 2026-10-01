import Foundation
import Testing
@testable import JanusCore

@Suite("AI health resolution")
struct AIHealthResolutionServiceTests {
    @Test("AI configuration requires enabled Apple Intelligence and an available model")
    func configurationStates() {
        #expect(AIHealthResolutionService.configurationState(
            settings: .disabled,
            isSystemModelAvailable: true
        ) == .disabled)

        let otherProvider = AIAssistanceSettings(
            isEnabled: true,
            providerName: "OpenAI",
            modelName: "model",
            apiKeyReference: "key-reference"
        )
        #expect(AIHealthResolutionService.configurationState(
            settings: otherProvider,
            isSystemModelAvailable: true
        ) == .appleIntelligenceRequired)

        let incompleteApple = AIAssistanceSettings(
            isEnabled: true,
            providerName: AIAssistanceSettings.appleFoundationModelsProviderName
        )
        #expect(AIHealthResolutionService.configurationState(
            settings: incompleteApple,
            isSystemModelAvailable: true
        ) == .incomplete)

        let configuredApple = AIAssistanceSettings(
            isEnabled: true,
            providerName: AIAssistanceSettings.appleFoundationModelsProviderName,
            modelName: "System Language Model"
        )
        #expect(AIHealthResolutionService.configurationState(
            settings: configuredApple,
            isSystemModelAvailable: false
        ) == .modelUnavailable)
        #expect(AIHealthResolutionService.configurationState(
            settings: configuredApple,
            isSystemModelAvailable: true
        ) == .ready)
    }

    @Test("conflict requests preserve the most-used shortcut owner")
    func conflictRequestPreservesMostUsedSnippet() throws {
        let fixture = conflictFixture()
        let request = try #require(AIHealthResolutionService.request(for: fixture.suggestion, in: fixture.library))

        #expect(request.kind == .triggerConflict)
        #expect(request.preservedSnippetID == fixture.first.id)
        #expect(request.originalConflictTrigger == ":dup")
        #expect(request.snippets.map(\.id).contains(fixture.second.id))
    }

    @Test("approved conflict proposal removes conflict without changing content")
    func appliesConflictProposalSafely() throws {
        let fixture = conflictFixture()
        var library = fixture.library
        let request = try #require(AIHealthResolutionService.request(for: fixture.suggestion, in: library))
        let proposal = AIHealthResolutionProposal(
            suggestionID: request.suggestionID,
            snapshotFingerprint: request.snapshotFingerprint,
            changes: [.replaceTrigger(
                snippetID: fixture.second.id,
                currentTrigger: ":dup",
                proposedTrigger: ":secondary"
            )],
            rationale: "Uses the snippet title."
        )

        _ = try AIHealthResolutionService.apply(
            proposal,
            for: request,
            to: &library,
            now: Date(timeIntervalSince1970: 900)
        )

        #expect(ConflictDetector.report(for: library).triggerConflicts.isEmpty)
        #expect(library.snippets.first { $0.id == fixture.first.id }?.markdown == fixture.first.markdown)
        #expect(library.snippets.first { $0.id == fixture.second.id }?.markdown == fixture.second.markdown)
        #expect(library.snippets.first { $0.id == fixture.second.id }?.title == fixture.second.title)
        #expect(library.snippets.first { $0.id == fixture.second.id }?.trust == fixture.second.trust)
    }

    @Test("validation rejects unknown IDs, incomplete output, and collisions")
    func rejectsMalformedConflictProposals() throws {
        let fixture = conflictFixture()
        let request = try #require(AIHealthResolutionService.request(for: fixture.suggestion, in: fixture.library))

        let unknown = proposal(
            request: request,
            change: .replaceTrigger(snippetID: UUID(), currentTrigger: ":dup", proposedTrigger: ":other")
        )
        #expect(throws: AIHealthResolutionValidationError.unknownSnippetID) {
            try AIHealthResolutionService.validate(unknown, for: request, in: fixture.library)
        }

        let incomplete = AIHealthResolutionProposal(
            suggestionID: request.suggestionID,
            snapshotFingerprint: request.snapshotFingerprint,
            changes: []
        )
        #expect(throws: AIHealthResolutionValidationError.incompleteProposal) {
            try AIHealthResolutionService.validate(incomplete, for: request, in: fixture.library)
        }

        let occupied = proposal(
            request: request,
            change: .replaceTrigger(snippetID: fixture.second.id, currentTrigger: ":dup", proposedTrigger: ":taken")
        )
        #expect(throws: AIHealthResolutionValidationError.triggerCollision) {
            try AIHealthResolutionService.validate(occupied, for: request, in: fixture.library)
        }

        let empty = proposal(
            request: request,
            change: .replaceTrigger(snippetID: fixture.second.id, currentTrigger: ":dup", proposedTrigger: " ")
        )
        #expect(throws: AIHealthResolutionValidationError.incompleteProposal) {
            try AIHealthResolutionService.validate(empty, for: request, in: fixture.library)
        }
    }

    @Test("conflict proposals require distinct shortcuts for every changed snippet")
    func rejectsDuplicateProposedTriggers() throws {
        let first = conflictSnippet(title: "First", body: "One")
        let second = conflictSnippet(title: "Second", body: "Two")
        let third = conflictSnippet(title: "Third", body: "Three")
        let library = JanusLibrary(
            snippets: [first, second, third],
            usageMetrics: [SnippetUsageMetric(snippetID: first.id, expansionCount: 10)]
        )
        let suggestion = try #require(
            SnippetSuggestionService.suggestions(for: library).first { $0.kind == .conflictWarning }
        )
        let request = try #require(AIHealthResolutionService.request(for: suggestion, in: library))
        let proposal = AIHealthResolutionProposal(
            suggestionID: request.suggestionID,
            snapshotFingerprint: request.snapshotFingerprint,
            changes: [
                .replaceTrigger(snippetID: second.id, currentTrigger: ":dup", proposedTrigger: ":same"),
                .replaceTrigger(snippetID: third.id, currentTrigger: ":dup", proposedTrigger: ":same")
            ]
        )

        #expect(throws: AIHealthResolutionValidationError.triggerCollision) {
            try AIHealthResolutionService.validate(proposal, for: request, in: library)
        }
    }

    @Test("validation rejects stale proposals and protected-field changes")
    func rejectsStaleProtectedContent() throws {
        let fixture = conflictFixture()
        var library = fixture.library
        let request = try #require(AIHealthResolutionService.request(for: fixture.suggestion, in: library))
        let proposal = self.proposal(
            request: request,
            change: .replaceTrigger(snippetID: fixture.second.id, currentTrigger: ":dup", proposedTrigger: ":other")
        )
        let index = try #require(library.snippets.firstIndex { $0.id == fixture.second.id })
        library.snippets[index].markdown = "Changed protected content"

        #expect(throws: AIHealthResolutionValidationError.staleLibrary) {
            try AIHealthResolutionService.validate(proposal, for: request, in: library)
        }

        let wrongSnapshot = AIHealthResolutionProposal(
            suggestionID: request.suggestionID,
            snapshotFingerprint: "model-controlled-value",
            changes: proposal.changes
        )
        #expect(throws: AIHealthResolutionValidationError.staleLibrary) {
            try AIHealthResolutionService.validate(wrongSnapshot, for: request, in: fixture.library)
        }
    }

    @Test("approved metadata proposal clears missing metadata without rewriting body")
    func appliesMetadataProposalSafely() throws {
        let originalBody = "Thank you for meeting with me today."
        let snippet = Snippet(title: "", triggers: [], markdown: originalBody)
        var library = JanusLibrary(snippets: [snippet])
        let suggestion = try #require(
            SnippetSuggestionService.suggestions(for: library).first { $0.kind == .missingMetadata }
        )
        let request = try #require(AIHealthResolutionService.request(for: suggestion, in: library))
        let proposal = AIHealthResolutionProposal(
            suggestionID: request.suggestionID,
            snapshotFingerprint: request.snapshotFingerprint,
            changes: [.setMetadata(
                snippetID: snippet.id,
                proposedTitle: "Meeting Follow-up",
                proposedTrigger: "meetingfollowup"
            )]
        )

        _ = try AIHealthResolutionService.apply(proposal, for: request, to: &library)

        let updated = try #require(library.snippets.first)
        #expect(updated.title == "Meeting Follow-up")
        #expect(updated.markdown == originalBody)
        #expect(updated.trust == .trusted)
        #expect(CompiledSnippetMatcher.effectiveTrigger(updated.triggers[0], defaultPrefix: ":") == ":meetingfollowup")
        #expect(!SnippetSuggestionService.suggestions(for: library).contains { $0.kind == .missingMetadata })
    }

    @Test("metadata validation rejects invalid title and shortcut collisions")
    func rejectsInvalidMetadataProposal() throws {
        let snippet = Snippet(title: "", triggers: [], markdown: "Reusable content")
        let occupied = Snippet(
            title: "Existing",
            triggers: [SnippetTrigger(kind: .prefix, value: "used", usesDefaultPrefix: true)],
            markdown: "Existing"
        )
        let library = JanusLibrary(snippets: [snippet, occupied])
        let suggestion = try #require(
            SnippetSuggestionService.suggestions(for: library).first {
                $0.kind == .missingMetadata && $0.snippetID == snippet.id
            }
        )
        let request = try #require(AIHealthResolutionService.request(for: suggestion, in: library))

        let invalidTitle = AIHealthResolutionProposal(
            suggestionID: request.suggestionID,
            snapshotFingerprint: request.snapshotFingerprint,
            changes: [.setMetadata(snippetID: snippet.id, proposedTitle: "\n", proposedTrigger: ":new")]
        )
        #expect(throws: AIHealthResolutionValidationError.invalidTitle) {
            try AIHealthResolutionService.validate(invalidTitle, for: request, in: library)
        }

        let collision = AIHealthResolutionProposal(
            suggestionID: request.suggestionID,
            snapshotFingerprint: request.snapshotFingerprint,
            changes: [.setMetadata(snippetID: snippet.id, proposedTitle: "Useful title", proposedTrigger: ":used")]
        )
        #expect(throws: AIHealthResolutionValidationError.triggerCollision) {
            try AIHealthResolutionService.validate(collision, for: request, in: library)
        }
    }

    @Test("validation checks the library as it is when the model answers")
    func validatesAgainstCurrentLibrary() throws {
        let snippet = Snippet(title: "", triggers: [], markdown: "Reusable content")
        var library = JanusLibrary(snippets: [snippet])
        let suggestion = try #require(
            SnippetSuggestionService.suggestions(for: library).first { $0.kind == .missingMetadata }
        )
        let request = try #require(AIHealthResolutionService.request(for: suggestion, in: library))
        let proposal = proposal(
            request: request,
            change: .setMetadata(snippetID: snippet.id, proposedTitle: "Useful title", proposedTrigger: ":fresh")
        )
        #expect(throws: Never.self) {
            try AIHealthResolutionService.validate(proposal, for: request, in: library)
        }

        // Another snippet takes the trigger while the model runs.
        library.snippets.append(Snippet(
            title: "Newer",
            triggers: [SnippetTrigger(kind: .prefix, value: "fresh", usesDefaultPrefix: true)],
            markdown: "Newer"
        ))
        #expect(throws: AIHealthResolutionValidationError.triggerCollision) {
            try AIHealthResolutionService.validate(proposal, for: request, in: library)
        }

        // A changed default prefix changes every effective trigger.
        library.snippets.removeLast()
        library.manifest.settings.defaultPrefix = ";"
        #expect(throws: AIHealthResolutionValidationError.staleLibrary) {
            try AIHealthResolutionService.validate(proposal, for: request, in: library)
        }
    }

    @Test("AI requests are limited to eligible conflicts and untitled snippets")
    func eligibilityIsNarrow() throws {
        let old = Snippet(
            title: "Old",
            triggers: [SnippetTrigger(kind: .prefix, value: "old", usesDefaultPrefix: true)],
            markdown: "Old",
            updatedAt: Date(timeIntervalSince1970: 0)
        )
        let library = JanusLibrary(snippets: [old])
        let stale = try #require(
            SnippetSuggestionService.suggestions(
                for: library,
                now: Date(timeIntervalSince1970: 20_000_000)
            ).first { $0.kind == .staleCleanup }
        )
        #expect(AIHealthResolutionService.request(for: stale, in: library) == nil)

        for kind in [
            SnippetSuggestionKind.exactDuplicate,
            .suggestedTrigger,
            .similarSnippet,
            .unusedCleanup,
            .staleCleanup,
            .reviewRequired
        ] {
            let ineligible = SnippetSuggestion(
                id: "ineligible-\(kind.rawValue)",
                kind: kind,
                snippetID: old.id,
                title: "Ineligible",
                message: "Ineligible",
                explanation: "Ineligible"
            )
            #expect(AIHealthResolutionService.request(for: ineligible, in: library) == nil)
        }

        let action = Snippet(
            title: "",
            triggers: [],
            markdown: "{{result}}",
            insertionMode: .action,
            action: ActionDefinition(kind: .shell, source: "date")
        )
        let actionLibrary = JanusLibrary(snippets: [action])
        #expect(SnippetSuggestionService.suggestions(for: actionLibrary).allSatisfy { $0.kind != .missingMetadata })
    }

    private func conflictFixture() -> (
        first: Snippet,
        second: Snippet,
        library: JanusLibrary,
        suggestion: SnippetSuggestion
    ) {
        let first = Snippet(
            title: "Primary greeting",
            triggers: [SnippetTrigger(kind: .prefix, value: "dup", usesDefaultPrefix: true)],
            markdown: "Hello there"
        )
        let second = Snippet(
            title: "Secondary greeting",
            triggers: [SnippetTrigger(kind: .prefix, value: "dup", usesDefaultPrefix: true)],
            markdown: "Good morning"
        )
        let occupied = Snippet(
            title: "Occupied",
            triggers: [SnippetTrigger(kind: .prefix, value: "taken", usesDefaultPrefix: true)],
            markdown: "Occupied"
        )
        let library = JanusLibrary(
            snippets: [first, second, occupied],
            usageMetrics: [
                SnippetUsageMetric(snippetID: first.id, expansionCount: 20),
                SnippetUsageMetric(snippetID: second.id, expansionCount: 2)
            ]
        )
        let suggestion = SnippetSuggestionService.suggestions(for: library)
            .first { $0.kind == .conflictWarning }!
        return (first, second, library, suggestion)
    }

    private func conflictSnippet(title: String, body: String) -> Snippet {
        Snippet(
            title: title,
            triggers: [SnippetTrigger(kind: .prefix, value: "dup", usesDefaultPrefix: true)],
            markdown: body
        )
    }

    private func proposal(
        request: AIHealthResolutionRequest,
        change: AIHealthResolutionChange
    ) -> AIHealthResolutionProposal {
        AIHealthResolutionProposal(
            suggestionID: request.suggestionID,
            snapshotFingerprint: request.snapshotFingerprint,
            changes: [change]
        )
    }
}
