import Foundation
import Testing
@testable import JanusCore

@Suite("Conflicts and sync")
struct ConflictAndSyncTests {
    @Test("detects trigger collisions and invalid tag colors")
    func detectsConflicts() {
        let trigger = SnippetTrigger(kind: .prefix, value: "gm", usesDefaultPrefix: true)
        let library = JanusLibrary(
            manifest: LibraryManifest(tags: [SnippetTag(name: "Bad", colorHex: "green")]),
            snippets: [
                Snippet(title: "One", triggers: [trigger], markdown: "one"),
                Snippet(title: "Two", triggers: [trigger], markdown: "two")
            ]
        )

        let report = ConflictDetector.report(for: library)

        #expect(report.triggerConflicts.count == 1)
        #expect(report.triggerConflicts.first?.trigger == ":gm")
        #expect(report.tagColorIssues.count == 1)
    }

    @Test("plans item-level sync decisions")
    func plansSync() {
        let shared = UUID()
        let localOnly = UUID()
        let remoteOnly = UUID()
        let date = Date(timeIntervalSince1970: 100)

        let plan = GitHubSyncPlanner.plan(
            local: [
                SnippetRevision(id: shared, updatedAt: date.addingTimeInterval(10), checksum: "local"),
                SnippetRevision(id: localOnly, updatedAt: date, checksum: "local-only")
            ],
            remote: [
                SnippetRevision(id: shared, updatedAt: date, checksum: "remote"),
                SnippetRevision(id: remoteOnly, updatedAt: date, checksum: "remote-only")
            ]
        )

        #expect(plan.decisions.contains(.uploadLocal(shared)))
        #expect(plan.decisions.contains(.uploadLocal(localOnly)))
        #expect(plan.decisions.contains(.downloadRemote(remoteOnly)))
    }
}
