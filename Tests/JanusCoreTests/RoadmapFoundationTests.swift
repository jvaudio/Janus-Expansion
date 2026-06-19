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
        #expect(manifest.packageRollbackSnapshots.isEmpty)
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

    @Test("package rollback snapshots preserve package channel and snippets")
    func packageRollbackSnapshotPreservesState() {
        let packageID = UUID()
        let channelID = UUID()
        let package = PackageRecord(
            id: packageID,
            channelID: channelID,
            name: "medical",
            source: .espansoHub(name: "medical"),
            version: "1.0.0",
            trust: .trusted,
            isPinned: true,
            pinnedVersion: "1.0.0"
        )
        let channel = LibraryChannel(
            id: channelID,
            name: "Medical",
            kind: .package,
            source: package.source,
            trustPolicy: .inheritSnippetTrust,
            editRights: .readOnly,
            updatePolicy: .pinned
        )
        let snippet = Snippet(
            title: "Dose",
            triggers: [SnippetTrigger(kind: .prefix, value: "dose", usesDefaultPrefix: true)],
            markdown: "Take as directed.",
            packageProvenance: PackageProvenance(packageID: packageID, channelID: channelID, packageName: package.name)
        )
        let older = PackageRollbackService.snapshot(
            package: package,
            channel: channel,
            snippets: [snippet],
            capturedAt: Date(timeIntervalSince1970: 100)
        )
        var snapshots: [PackageRollbackSnapshot] = []

        PackageRollbackService.upsert(older, into: &snapshots)

        #expect(snapshots.count == 1)
        #expect(PackageRollbackService.latestSnapshot(for: packageID, in: snapshots)?.package.isPinned == true)
        #expect(PackageRollbackService.latestSnapshot(for: packageID, in: snapshots)?.channel?.updatePolicy == .pinned)
        #expect(PackageRollbackService.latestSnapshot(for: packageID, in: snapshots)?.snippets.first?.markdown == "Take as directed.")
    }

    @Test("pinned package channels use pinned update policy")
    func pinnedPackageChannelsUsePinnedPolicy() {
        let package = PackageRecord(
            name: "medical",
            source: .espansoHub(name: "medical"),
            version: "1.0.0",
            isPinned: true,
            pinnedVersion: "1.0.0"
        )

        let channel = LibraryChannelService.packageChannel(for: package)

        #expect(channel.updatePolicy == .pinned)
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
