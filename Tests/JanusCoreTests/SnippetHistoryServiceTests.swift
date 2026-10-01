import Foundation
import Testing
@testable import JanusCore

@Suite("Snippet history")
struct SnippetHistoryServiceTests {
    private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func snippet(
        id: UUID = UUID(),
        title: String = "Good Morning",
        body: String = "Good morning Jerry",
        triggers: [String] = ["gm"],
        tagIDs: [UUID] = [],
        folderID: UUID? = nil
    ) -> Snippet {
        Snippet(
            id: id,
            title: title,
            folderID: folderID,
            tagIDs: tagIDs,
            triggers: triggers.map { SnippetTrigger(kind: .prefix, value: $0, usesDefaultPrefix: true) },
            markdown: body,
            updatedAt: base
        )
    }

    // MARK: Change detection

    @Test("updatedAt and an action's last result are not edits")
    func normalizedIgnoresBookkeeping() {
        var old = snippet()
        old.action = ActionDefinition(kind: .shell, source: "echo hi")
        var new = old
        new.updatedAt = base.addingTimeInterval(500)
        new.action?.lastResult = ActionExecutionResult(status: .succeeded, message: "hi")

        #expect(!SnippetHistoryService.hasMeaningfulChanges(from: old, to: new))
        new.markdown = "Changed"
        #expect(SnippetHistoryService.hasMeaningfulChanges(from: old, to: new))
    }

    @Test("library changes: aligned edits, additions, removals, and bookkeeping-only changes")
    func libraryChanges() {
        let a = snippet(title: "A")
        let b = snippet(title: "B")
        var editedB = b
        editedB.markdown = "New body"
        var touchedA = a
        touchedA.updatedAt = base.addingTimeInterval(9)

        let aligned = SnippetHistoryService.snippetChanges(from: [a, b], to: [touchedA, editedB])
        #expect(aligned.changed.map(\.after.id) == [b.id])
        #expect(aligned.removed.isEmpty)

        let c = snippet(title: "C")
        let reshaped = SnippetHistoryService.snippetChanges(from: [a, b], to: [c, editedB])
        #expect(reshaped.changed.count == 2)
        #expect(reshaped.changed.contains { $0.before == nil && $0.after.id == c.id })
        #expect(reshaped.removed.map(\.id) == [a.id])
    }

    // MARK: Summaries

    @Test("plain-language summaries")
    func summaries() {
        let old = snippet()
        #expect(SnippetHistoryService.summary(from: nil, to: old) == "Created")

        var renamed = old
        renamed.title = "Morning"
        #expect(SnippetHistoryService.summary(from: old, to: renamed) == "Renamed")

        var edited = old
        edited.markdown = "Good morning, Jerry!"
        #expect(SnippetHistoryService.summary(from: old, to: edited) == "Edited body text")

        var secondTrigger = old
        secondTrigger.triggers.append(SnippetTrigger(kind: .prefix, value: "gm2", usesDefaultPrefix: true))
        #expect(SnippetHistoryService.summary(from: old, to: secondTrigger) == "Added a second trigger")
        #expect(SnippetHistoryService.summary(from: secondTrigger, to: old) == "Removed a trigger")

        var tagged = old
        tagged.tagIDs = [UUID()]
        #expect(SnippetHistoryService.summary(from: old, to: tagged) == "Changed tags")

        var moved = old
        moved.folderID = UUID()
        #expect(SnippetHistoryService.summary(from: old, to: moved) == "Changed folder")

        var behavior = old
        behavior.triggers[0].caseMode = .propagate
        #expect(SnippetHistoryService.summary(from: old, to: behavior) == "Changed trigger behavior")

        var several = old
        several.title = "Morning"
        several.markdown = "Morning!"
        several.tagIDs = [UUID()]
        #expect(SnippetHistoryService.summary(from: old, to: several) == "Edited title, body text, and tags")
    }

    // MARK: Diff lines

    @Test("diff lines use padded field labels like the prototype")
    func diffLineFormat() {
        let tagID = UUID()
        let context = SnippetHistoryContext(defaultPrefix: ":", tagNames: [tagID: "greetings"])
        let current = snippet(triggers: ["gm", "gm2"], tagIDs: [tagID])

        var olderBody = current
        olderBody.markdown = "Good morning Jerry!"
        #expect(SnippetHistoryService.diffLines(from: olderBody, to: current, context: context) == [
            SnippetDiffLine(.context, "Title    Good Morning"),
            SnippetDiffLine(.removed, "Body     Good morning Jerry!"),
            SnippetDiffLine(.added, "Body     Good morning Jerry")
        ])

        var oneTrigger = current
        oneTrigger.triggers.removeLast()
        #expect(SnippetHistoryService.diffLines(from: oneTrigger, to: current, context: context) == [
            SnippetDiffLine(.context, "Body     Good morning Jerry"),
            SnippetDiffLine(.removed, "Triggers :gm"),
            SnippetDiffLine(.added, "Triggers :gm, :gm2")
        ])

        var untagged = current
        untagged.tagIDs = []
        #expect(SnippetHistoryService.diffLines(from: untagged, to: current, context: context) == [
            SnippetDiffLine(.context, "Body     Good morning Jerry"),
            SnippetDiffLine(.removed, "Tags     none"),
            SnippetDiffLine(.added, "Tags     greetings")
        ])

        var untitled = current
        untitled.title = "Untitled"
        #expect(SnippetHistoryService.diffLines(from: untitled, to: current, context: context) == [
            SnippetDiffLine(.removed, "Title    Untitled"),
            SnippetDiffLine(.added, "Title    Good Morning"),
            SnippetDiffLine(.context, "Body     Good morning Jerry")
        ])

        let created = SnippetHistoryService.diffLines(from: nil, to: snippet(), context: context)
        #expect(created == [
            SnippetDiffLine(.added, "Title    Good Morning"),
            SnippetDiffLine(.added, "Body     Good morning Jerry"),
            SnippetDiffLine(.added, "Triggers :gm")
        ])
    }

    @Test("long bodies show changed lines with one line of context")
    func bodyLineDiff() {
        let oldBody = (1...10).map { "line \($0)" }.joined(separator: "\n")
        var lines = (1...10).map { "line \($0)" }
        lines[7] = "line eight"
        let old = snippet(body: oldBody)
        let new = snippet(id: old.id, body: lines.joined(separator: "\n"))

        let diff = SnippetHistoryService.diffLines(from: old, to: new, context: SnippetHistoryContext())
        #expect(diff == [
            SnippetDiffLine(.context, "Title    Good Morning"),
            SnippetDiffLine(.context, "Body     line 7"),
            SnippetDiffLine(.removed, "         line 8"),
            SnippetDiffLine(.added, "         line eight"),
            SnippetDiffLine(.context, "         line 9")
        ])
    }

    // MARK: Recording

    @Test("the first edit keeps the earliest saved version, then records the edit")
    func recordsBaselineAndEdit() {
        let before = snippet()
        var after = before
        after.markdown = "Good morning, team"
        var versions: [SnippetVersion] = []

        let recorded = SnippetHistoryService.record(
            SnippetHistoryChange(before: before, after: after, date: base.addingTimeInterval(100)),
            into: &versions,
            limit: 50
        )

        #expect(versions.count == 2)
        #expect(versions[0].id == recorded?.id)
        #expect(versions[0].summary == "Edited body text")
        #expect(versions[0].snapshot == after)
        #expect(versions[1].summary == SnippetHistoryService.earliestVersionSummary)
        #expect(versions[1].snapshot == before)
    }

    @Test("edits coalesce into the newest version and a reverted burst is dropped")
    func coalescing() {
        let created = snippet()
        var versions: [SnippetVersion] = []
        SnippetHistoryService.record(SnippetHistoryChange(before: nil, after: created, date: base, change: .created), into: &versions, limit: nil)
        var edit = created
        edit.markdown = "First draft"
        let first = SnippetHistoryService.record(SnippetHistoryChange(before: created, after: edit, date: base.addingTimeInterval(120)), into: &versions, limit: nil)
        #expect(versions.count == 2)

        var more = edit
        more.markdown = "First draft, longer"
        let coalesced = SnippetHistoryService.record(
            SnippetHistoryChange(before: edit, after: more, date: base.addingTimeInterval(150)),
            into: &versions,
            coalescingWith: first?.id,
            limit: nil
        )
        #expect(versions.count == 2)
        #expect(coalesced?.id == first?.id)
        #expect(versions[0].snapshot.markdown == "First draft, longer")
        #expect(versions[0].date == base.addingTimeInterval(150))

        // Typing back to the previous version cancels the burst.
        let reverted = SnippetHistoryService.record(
            SnippetHistoryChange(before: more, after: created, date: base.addingTimeInterval(160)),
            into: &versions,
            coalescingWith: first?.id,
            limit: nil
        )
        #expect(reverted == nil)
        #expect(versions.count == 1)
        #expect(versions[0].change == .created)
    }

    @Test("coalescing needs a recent local edit and a bounded session")
    func coalescingRules() {
        let version = SnippetVersion(snippetID: UUID(), date: base, source: .thisMac, change: .edited, summary: "Edited body text", snapshot: snippet())
        #expect(SnippetHistoryService.canCoalesce(latest: version, sessionStartedAt: base, editStartedAt: base.addingTimeInterval(30), editEndedAt: base.addingTimeInterval(40)))
        #expect(!SnippetHistoryService.canCoalesce(latest: version, sessionStartedAt: base, editStartedAt: base.addingTimeInterval(90), editEndedAt: base.addingTimeInterval(95)))
        #expect(!SnippetHistoryService.canCoalesce(latest: version, sessionStartedAt: base.addingTimeInterval(-700), editStartedAt: base.addingTimeInterval(10), editEndedAt: base.addingTimeInterval(20)))
        var synced = version
        synced.source = .synced(deviceName: "GitHub")
        synced.change = .synced
        #expect(!SnippetHistoryService.canCoalesce(latest: synced, sessionStartedAt: base, editStartedAt: base.addingTimeInterval(5), editEndedAt: base.addingTimeInterval(6)))
    }

    @Test("unchanged content isn't recorded and old versions are pruned")
    func pruningAndDuplicates() {
        var current = snippet()
        var versions: [SnippetVersion] = []
        SnippetHistoryService.record(SnippetHistoryChange(before: nil, after: current, date: base, change: .created), into: &versions, limit: 3)
        for index in 1...5 {
            let before = current
            current.markdown = "Draft \(index)"
            SnippetHistoryService.record(SnippetHistoryChange(before: before, after: current, date: base.addingTimeInterval(Double(index) * 1_000)), into: &versions, limit: 3)
        }
        #expect(versions.count == 3)
        #expect(versions.map(\.snapshot.markdown) == ["Draft 5", "Draft 4", "Draft 3"])

        let duplicate = SnippetHistoryService.record(
            SnippetHistoryChange(before: current, after: current, date: base.addingTimeInterval(9_000), source: .synced(deviceName: "GitHub"), change: .synced),
            into: &versions,
            limit: 3
        )
        #expect(duplicate == nil)
        #expect(versions.count == 3)

        // An explicit restore is noted even when the content matches.
        let restored = SnippetHistoryService.record(
            SnippetHistoryChange(before: nil, after: current, date: base.addingTimeInterval(9_500), change: .restored, summary: "Restored from Recently Deleted"),
            into: &versions,
            limit: 3
        )
        #expect(restored?.summary == "Restored from Recently Deleted")
        #expect(versions.first?.change == .restored)
        #expect(versions.count == 3)
    }

    @Test("sources are labelled honestly")
    func sourceLabels() {
        #expect(SnippetVersionSource.thisMac.label == "This Mac")
        #expect(SnippetVersionSource.synced(deviceName: "GitHub").label == "Synced from GitHub")
        let package = PackageRecord(name: "basic-emojis", source: .espansoHub(name: "basic-emojis"))
        let provenance = PackageProvenance(packageID: package.id, packageName: "basic-emojis")
        #expect(SnippetHistoryService.importSourceName(for: provenance, packages: [package]) == "Espanso")
        let textExpander = PackageProvenance(packageName: "TextExpander Group: Support")
        #expect(SnippetHistoryService.importSourceName(for: textExpander, packages: []) == "TextExpander")
    }

    // MARK: Recently Deleted

    @Test("Recently Deleted expires after the retention setting")
    func trashRetention() {
        let now = base.addingTimeInterval(10 * 86_400)
        let old = DeletedSnippet(snippet: snippet(title: "Old"), deletedAt: base, originName: "Personal")
        let recent = DeletedSnippet(snippet: snippet(title: "Recent"), deletedAt: now.addingTimeInterval(-2.5 * 86_400), originName: "Work")

        #expect(SnippetHistoryService.expiredDeletedSnippets([old, recent], retentionDays: 7, now: now).map(\.id) == [old.id])
        #expect(SnippetHistoryService.expiredDeletedSnippets([old, recent], retentionDays: nil, now: now).isEmpty)
        #expect(SnippetHistoryService.daysLeft(for: recent, retentionDays: 30, now: now) == 28)
        #expect(HistoryFormatting.deletedMeta(recent, retentionDays: 30, now: now) == "Deleted 2 days ago · from Work · 28 days left")
        #expect(HistoryFormatting.deletedMeta(recent, retentionDays: nil, now: now) == "Deleted 2 days ago · from Work")
        #expect(HistoryFormatting.trashFooter(retentionDays: 30) == "Items are removed permanently after 30 days. Change this in Settings → Backups.")
        #expect(HistoryFormatting.trashFooter(retentionDays: nil).hasPrefix("Items stay here until you delete them."))
    }

    // MARK: Restoring

    @Test("restoring a deleted snippet keeps its id, drops stale references, and never restores grants")
    func restoreDeletedSnippet() {
        let folder = SnippetFolder(name: "Work")
        var library = JanusLibrary(manifest: LibraryManifest(folders: [folder], tags: []))
        var action = snippet(title: "Deploy", folderID: UUID())
        action.insertionMode = .action
        action.action = ActionDefinition(kind: .shell, source: "deploy.sh")
        action.trust = .trusted
        action.tagIDs = [UUID()]
        library.manifest.actionPermissionGrants = [ActionPermissionGrant(snippetID: action.id, capabilities: [.shell])]

        let restored = SnippetRestoreService.restoreDeleted(DeletedSnippet(snippet: action, deletedAt: base), into: &library, now: base)

        #expect(restored.id == action.id)
        #expect(restored.folderID == nil)
        #expect(restored.tagIDs.isEmpty)
        #expect(restored.trust == .packageReviewRequired)
        #expect(library.manifest.actionPermissionGrants.isEmpty)
        #expect(library.snippets.map(\.id) == [action.id])

        // The same id is taken now, so a second restore gets a fresh one.
        let again = SnippetRestoreService.restoreDeleted(DeletedSnippet(snippet: action, deletedAt: base), into: &library, now: base)
        #expect(again.id != action.id)
        #expect(library.snippets.count == 2)
    }

    @Test("restoring a version replaces content, fields, assets, and tags and sends actions to review")
    func restoreVersion() {
        let tag = SnippetTag(name: "greetings", colorHex: "#5E5CE6")
        var library = JanusLibrary(manifest: LibraryManifest(tags: [tag]))
        var old = snippet(title: "Old Title", body: "Hello {{field:name|label=Name}}", tagIDs: [tag.id])
        old.assets = [SnippetAsset(contentHash: "abc", mediaType: "image/png", originalFilename: "logo.png", byteSize: 10, accessibilityDescription: "Logo")]
        old.insertionMode = .action
        old.action = ActionDefinition(kind: .javaScript, source: "return 1")
        var current = old
        current.title = "New Title"
        current.markdown = "Hi"
        current.tagIDs = []
        current.assets = []
        current.trust = .trusted
        library.snippets = [current]
        library.manifest.actionPermissionGrants = [ActionPermissionGrant(snippetID: current.id, capabilities: [.javaScript])]
        let version = SnippetVersion(snippetID: current.id, date: base, summary: "Earliest saved version", snapshot: old)

        let restored = SnippetRestoreService.restoreVersion(version, into: &library, now: base.addingTimeInterval(5))

        #expect(restored.id == current.id)
        #expect(restored.title == "Old Title")
        #expect(restored.markdown == "Hello {{field:name|label=Name}}")
        #expect(restored.tagIDs == [tag.id])
        #expect(restored.assets.map(\.contentHash) == ["abc"])
        #expect(restored.trust == .packageReviewRequired)
        #expect(library.manifest.actionPermissionGrants.isEmpty)
        #expect(library.snippets == [restored])
    }
}
