import Foundation
import Testing
@testable import JanusCore

@Suite("Snippet review service")
struct SnippetReviewServiceTests {
    @Test("creates requests flags imported reviews promotions and notes")
    func createsReviewRecords() {
        let channelID = UUID()
        let snippet = Snippet(
            title: "Shared",
            triggers: [SnippetTrigger(kind: .prefix, value: "shared", usesDefaultPrefix: true)],
            channelID: channelID,
            markdown: "shared",
            trust: .packageReviewRequired
        )
        var records: [SnippetReviewRecord] = []
        let now = Date(timeIntervalSince1970: 100)

        let request = SnippetReviewService.requestSnippet(
            title: "Add discharge instructions",
            body: "Need a standard discharge snippet.",
            channelID: channelID,
            requester: "Jerry",
            now: now,
            records: &records
        )
        let outdated = SnippetReviewService.flagOutdated(
            snippet: snippet,
            channelID: channelID,
            note: "The wording changed.",
            requester: "Jerry",
            now: now,
            records: &records
        )
        let imported = SnippetReviewService.reviewImportedSnippet(
            snippet: snippet,
            channelID: channelID,
            now: now,
            records: &records
        )
        let promotion = SnippetReviewService.requestPromotion(
            snippet: snippet,
            channelID: channelID,
            note: "Useful for the whole team.",
            requester: "Jerry",
            now: now,
            records: &records
        )

        SnippetReviewService.addNote(outdated.id, note: "Confirmed in source docs.", author: "Reviewer", now: now, records: &records)

        #expect(records.count == 4)
        #expect(request.kind == .snippetRequest)
        #expect(outdated.kind == .outdatedFlag)
        #expect(imported.kind == .importedSnippetReview)
        #expect(promotion.kind == .promotionRequest)
        #expect(records.first(where: { $0.id == outdated.id })?.notes.first?.body == "Confirmed in source docs.")
    }

    @Test("approval resolves metadata without changing snippet trust")
    func approvalDoesNotBypassActionTrust() {
        let snippet = Snippet(
            title: "Shell",
            triggers: [SnippetTrigger(kind: .prefix, value: "shell", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            packageProvenance: PackageProvenance(packageName: "pkg"),
            trust: .packageReviewRequired,
            action: ActionDefinition(kind: .shell, source: "date", requestedCapabilities: [.shell])
        )
        var records: [SnippetReviewRecord] = []
        let record = SnippetReviewService.reviewImportedSnippet(
            snippet: snippet,
            channelID: LibraryChannelService.personalChannelID,
            records: &records
        )

        SnippetReviewService.approve(record.id, reviewer: "Reviewer", note: "Looks fine.", records: &records)

        #expect(records.first?.status == .approved)
        #expect(records.first?.notes.first?.body == "Looks fine.")
        #expect(snippet.trust == .packageReviewRequired)
        #expect(SnippetReviewService.approvalPreservesTrust(snippet: snippet))
    }

    @Test("pending review records appear in library health")
    func pendingReviewsAppearInHealth() {
        let snippet = Snippet(
            title: "Candidate",
            triggers: [SnippetTrigger(kind: .prefix, value: "candidate", usesDefaultPrefix: true)],
            markdown: "candidate"
        )
        var records: [SnippetReviewRecord] = []
        _ = SnippetReviewService.flagOutdated(
            snippet: snippet,
            channelID: LibraryChannelService.personalChannelID,
            note: "Needs updated copy.",
            records: &records
        )
        let library = JanusLibrary(
            manifest: LibraryManifest(reviewRecords: records),
            snippets: [snippet]
        )

        let issues = LibraryHealthService.issues(for: library)

        #expect(issues.contains { $0.kind == .pendingReview && $0.snippetID == snippet.id })
    }
}
