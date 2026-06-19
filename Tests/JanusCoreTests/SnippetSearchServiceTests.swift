import Foundation
import Testing
@testable import JanusCore

@Suite("Snippet search service")
struct SnippetSearchServiceTests {
    @Test("searches title body trigger tag folder package and provenance fields")
    func searchesIndexedFields() {
        let folderID = UUID()
        let tagID = UUID()
        let packageID = UUID()
        let channelID = UUID()
        let folder = SnippetFolder(id: folderID, name: "Customer Ops")
        let tag = SnippetTag(id: tagID, name: "Clinic", colorHex: "#2E90FA")
        let package = PackageRecord(
            id: packageID,
            channelID: channelID,
            name: "support-kit",
            title: "Support Kit",
            packageDescription: "Patient response snippets",
            source: .git(url: "https://example.com/support-kit.git"),
            tags: ["triage"]
        )
        let channel = LibraryChannel(
            id: channelID,
            name: "Shared Support",
            kind: .team,
            source: .local(path: "/Libraries/support"),
            provenanceNote: "Team maintained"
        )
        let snippet = Snippet(
            title: "Refill Follow Up",
            folderID: folderID,
            tagIDs: [tagID],
            triggers: [SnippetTrigger(kind: .prefix, value: "rfu", usesDefaultPrefix: true)],
            channelID: channelID,
            markdown: "Thanks for checking on your prescription.",
            packageProvenance: PackageProvenance(
                packageID: packageID,
                channelID: channelID,
                packageName: "support-kit",
                sourcePath: "packs/customer/refill.yml"
            )
        )
        let library = JanusLibrary(
            manifest: LibraryManifest(
                folders: [folder],
                tags: [tag],
                packages: [package],
                channels: [channel]
            ),
            snippets: [snippet]
        )

        #expect(SnippetSearchService.search(library: library, query: "refill").map(\.id) == [snippet.id])
        #expect(SnippetSearchService.search(library: library, query: ":rfu").map(\.id) == [snippet.id])
        #expect(SnippetSearchService.search(library: library, query: "prescription").map(\.id) == [snippet.id])
        #expect(SnippetSearchService.search(library: library, query: "clinic").map(\.id) == [snippet.id])
        #expect(SnippetSearchService.search(library: library, query: "customer ops").map(\.id) == [snippet.id])
        #expect(SnippetSearchService.search(library: library, query: "support kit").map(\.id) == [snippet.id])
        #expect(SnippetSearchService.search(library: library, query: "refill.yml").map(\.id) == [snippet.id])
        #expect(SnippetSearchService.search(library: library, query: "shared support").map(\.id) == [snippet.id])
    }

    @Test("keeps review gated and action snippets discoverable")
    func keepsRiskySnippetsDiscoverable() {
        let action = Snippet(
            title: "Restart Server",
            triggers: [SnippetTrigger(kind: .prefix, value: "restart", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .packageReviewRequired,
            action: ActionDefinition(kind: .shell, source: "launchctl kickstart")
        )
        let blocked = Snippet(
            title: "Sensitive Admin URL",
            triggers: [SnippetTrigger(kind: .prefix, value: "admin", usesDefaultPrefix: true)],
            markdown: "https://admin.example.com",
            trust: .untrusted
        )
        let library = JanusLibrary(snippets: [action, blocked])

        #expect(SnippetSearchService.search(library: library, query: "restart").map(\.id) == [action.id])
        #expect(SnippetSearchService.search(library: library, query: "admin").map(\.id) == [blocked.id])
    }

    @Test("orders empty palette results by trusted non-action safety then recency")
    func ordersEmptyResultsBySafetyAndRecency() {
        let olderTrusted = Snippet(
            title: "Older Trusted",
            triggers: [SnippetTrigger(kind: .prefix, value: "old", usesDefaultPrefix: true)],
            markdown: "Old",
            updatedAt: Date(timeIntervalSince1970: 10)
        )
        let newerAction = Snippet(
            title: "Newer Action",
            triggers: [SnippetTrigger(kind: .prefix, value: "act", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(kind: .shell, source: "date"),
            updatedAt: Date(timeIntervalSince1970: 30)
        )
        let newestReview = Snippet(
            title: "Newest Review",
            triggers: [SnippetTrigger(kind: .prefix, value: "rev", usesDefaultPrefix: true)],
            markdown: "Review",
            trust: .packageReviewRequired,
            updatedAt: Date(timeIntervalSince1970: 40)
        )
        let newestTrusted = Snippet(
            title: "Newest Trusted",
            triggers: [SnippetTrigger(kind: .prefix, value: "new", usesDefaultPrefix: true)],
            markdown: "New",
            updatedAt: Date(timeIntervalSince1970: 50)
        )
        let library = JanusLibrary(snippets: [olderTrusted, newerAction, newestReview, newestTrusted])

        let resultIDs = SnippetSearchService.search(library: library, query: "").map(\.id)

        #expect(resultIDs == [newestTrusted.id, olderTrusted.id, newerAction.id, newestReview.id])
    }
}
