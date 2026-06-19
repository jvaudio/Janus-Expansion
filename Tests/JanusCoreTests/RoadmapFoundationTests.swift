import Foundation
import Testing
@testable import JanusCore

@Suite("Roadmap foundation")
struct RoadmapFoundationTests {
    @Test("decodes old manifests with schema defaults")
    func decodesOldManifestDefaults() throws {
        let json = """
        {
          "settings": {
            "defaultPrefix": ":",
            "expansionEnabled": true
          },
          "folders": [],
          "tags": [],
          "packages": [],
          "appRules": []
        }
        """.data(using: .utf8)!

        let manifest = try JSONDecoder().decode(LibraryManifest.self, from: json)

        #expect(manifest.schemaVersion == 1)
        #expect(manifest.settings.defaultPrefix == ":")
        #expect(manifest.channels == [.personal])
        #expect(manifest.reviewRecords.isEmpty)
        #expect(manifest.aiDrafts.isEmpty)
    }

    @Test("renders existing markdown through expansion renderer")
    func rendersExistingMarkdown() {
        let snippet = Snippet(
            title: "Greeting",
            triggers: [SnippetTrigger(kind: .prefix, value: "gm", usesDefaultPrefix: true)],
            markdown: "Good morning $|$"
        )

        let rendered = ExpansionRenderer.render(snippet: snippet)

        #expect(rendered.text == "Good morning ")
        #expect(rendered.cursorOffset == 13)
    }

    @Test("diagnostic buffer stays bounded and clearable")
    func diagnosticBufferIsBounded() {
        var buffer = ExpansionDiagnosticBuffer(capacity: 2)
        buffer.append(ExpansionDiagnosticEvent(kind: .inputObserved, message: "one"))
        buffer.append(ExpansionDiagnosticEvent(kind: .matcherMiss, message: "two"))
        buffer.append(ExpansionDiagnosticEvent(kind: .matcherHit, message: "three"))

        #expect(buffer.events.count == 2)
        #expect(buffer.events.first?.message == "two")

        buffer.clear()

        #expect(buffer.events.isEmpty)
    }

    @Test("package update diff detects changed unsafe snippets")
    func packageUpdateDiffDetectsUnsafeChanges() {
        let id = UUID()
        let installed = Snippet(
            id: id,
            title: "Package",
            triggers: [SnippetTrigger(kind: .prefix, value: "pkg", usesDefaultPrefix: true)],
            markdown: "old",
            packageProvenance: PackageProvenance(packageID: UUID(), packageName: "pkg", sourcePath: "package.yml"),
            trust: .trusted
        )
        let imported = Snippet(
            id: id,
            title: "Package",
            triggers: [SnippetTrigger(kind: .regex, value: #":pkg(\d+)"#)],
            markdown: "{{result}}",
            insertionMode: .action,
            packageProvenance: installed.packageProvenance,
            trust: .packageReviewRequired,
            action: ActionDefinition(kind: .shell, source: "date", requestedCapabilities: [.shell])
        )

        let diff = PackageUpdateDiff.compare(installed: [installed], imported: [imported], defaultPrefix: ":")

        #expect(diff.changed.count == 1)
        #expect(diff.hasUnsafeChanges)
    }

    @Test("action policy denies ungranted capabilities")
    func actionPolicyDeniesCapabilities() {
        let snippet = Snippet(
            title: "Shell",
            triggers: [SnippetTrigger(kind: .prefix, value: "run", usesDefaultPrefix: true)],
            markdown: "{{result}}",
            insertionMode: .action,
            trust: .trusted,
            action: ActionDefinition(kind: .shell, source: "date", requestedCapabilities: [.shell])
        )

        let result = ActionExecutionService.validate(ActionExecutionRequest(snippet: snippet))

        #expect(result.status == .denied)
    }
}
