import Foundation
import Testing
@testable import JanusCore

@Suite("Library identity integrity")
struct LibraryIdentityIntegrityTests {
    @Test("decoding keeps the first record for duplicate identities")
    func decodingDeduplicatesIdentities() throws {
        let snippetID = UUID()
        let folderID = UUID()
        let firstSnippet = Snippet(id: snippetID, title: "First", triggers: [], markdown: "first")
        let secondSnippet = Snippet(id: snippetID, title: "Second", triggers: [], markdown: "second")
        let firstFolder = SnippetFolder(id: folderID, name: "First")
        let secondFolder = SnippetFolder(id: folderID, name: "Second")
        let library = JanusLibrary(
            manifest: LibraryManifest(folders: [firstFolder, secondFolder]),
            snippets: [firstSnippet, secondSnippet],
            usageMetrics: [SnippetUsageMetric(snippetID: snippetID), SnippetUsageMetric(snippetID: snippetID)]
        )

        let decoded = try JSONDecoder().decode(JanusLibrary.self, from: JSONEncoder().encode(library))

        #expect(decoded.snippets.map(\.title) == ["First"])
        #expect(decoded.manifest.folders.map(\.name) == ["First"])
        #expect(decoded.usageMetrics.count == 1)
    }

    @Test("services tolerate duplicate identities from in-memory callers")
    func servicesTolerateDuplicates() {
        let id = UUID()
        let first = Snippet(id: id, title: "First", triggers: [], markdown: "first")
        let duplicate = Snippet(id: id, title: "Duplicate", triggers: [], markdown: "second")
        let library = JanusLibrary(
            snippets: [first, duplicate],
            usageMetrics: [SnippetUsageMetric(snippetID: id), SnippetUsageMetric(snippetID: id)]
        )

        #expect(GitHubSyncPlanner.preview(local: library, remote: JanusLibrary(), remoteURL: "https://example.com/repo.git", branch: "main").changes.count == 1)
        #expect(SnippetRecommendationService.recommendations(library: library, context: RecommendationContext()).count == 2)
        #expect(LibraryTrustSanitizer.merge(local: library, remote: JanusLibrary(), remoteURL: "https://example.com/repo.git").snippets.count == 1)
    }
}
