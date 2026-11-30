import Foundation
import Testing
@testable import JanusCore

@Suite("Audit regressions")
struct AuditRegressionTests {
    @Test("missing libraries are distinct from unreadable or invalid libraries")
    func failedLoadPreservesOriginal() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("library.json")
        #expect(try LibraryFileReader.load(from: url) == nil)
        let broken = Data("{broken".utf8)
        try broken.write(to: url)
        #expect(throws: (any Error).self) { try LibraryFileReader.load(from: url) }
        #expect(try Data(contentsOf: url) == broken)
        #expect(throws: (any Error).self) { try LibraryFileReader.load(from: directory) }
        let valid = JanusLibrary(snippets: [Snippet(title: "Recovered", triggers: [], markdown: "safe")])
        try JSONEncoder().encode(valid).write(to: url)
        #expect(try LibraryFileReader.load(from: url) == valid)
    }

    @Test("sync completion preserves intervening edits deletions additions settings and usage")
    func syncCompletionReconcilesLiveChanges() {
        let edited = Snippet(title: "Edit", triggers: [], markdown: "before")
        let deleted = Snippet(title: "Delete", triggers: [], markdown: "before")
        let unchanged = Snippet(title: "Remote edit", triggers: [], markdown: "before")
        let base = JanusLibrary(snippets: [edited, deleted, unchanged])
        var current = base
        current.snippets[0].markdown = "local edit"
        current.snippets.removeAll { $0.id == deleted.id }
        let added = Snippet(title: "Added", triggers: [], markdown: "new")
        current.snippets.append(added)
        current.manifest.settings.defaultPrefix = ";"
        var remote = base
        remote.snippets[0].markdown = "stale result"
        remote.snippets[2].markdown = "remote edit"
        let merged = SyncCompletionReconciler.reconcile(base: base, current: current, result: remote)
        #expect(merged.snippets.first { $0.id == edited.id }?.markdown == "local edit")
        #expect(!merged.snippets.contains { $0.id == deleted.id })
        #expect(merged.snippets.contains(added))
        #expect(merged.snippets.first { $0.id == unchanged.id }?.markdown == "remote edit")
        #expect(merged.manifest.settings.defaultPrefix == ";")
        #expect(SyncCompletionReconciler.reconcile(base: base, current: base, result: remote) == remote)
    }
}

extension AuditRegressionTests {
    @Test("deletions survive round trips and stale remote copies, while explicit restores win")
    func deletionSyncAndRestore() throws {
        let date = Date(timeIntervalSince1970: 100)
        let snippet = Snippet(title: "Delete me", triggers: [], markdown: "body", updatedAt: date)
        let original = JanusLibrary(snippets: [snippet])
        var deleted = original
        deleted.snippets = []
        SnippetDeletionService.recordChanges(from: original, in: &deleted, now: date.addingTimeInterval(1))
        deleted = try JSONDecoder().decode(JanusLibrary.self, from: JSONEncoder().encode(deleted))
        #expect(LibraryTrustSanitizer.merge(local: deleted, remote: original, remoteURL: "test").snippets.isEmpty)
        #expect(LibraryTrustSanitizer.merge(local: original, remote: deleted, remoteURL: "test").snippets.isEmpty)
        let preview = GitHubSyncPlanner.preview(local: deleted, remote: original, remoteURL: "test", branch: "main")
        #expect(preview.changes.isEmpty)
        #expect(preview.warnings.contains { $0.contains("Delete me") })
        var restored = deleted
        restored.snippets = [snippet]
        SnippetDeletionService.recordChanges(from: deleted, in: &restored, now: date.addingTimeInterval(2))
        #expect(LibraryTrustSanitizer.merge(local: deleted, remote: restored, remoteURL: "test").snippets.count == 1)
        #expect(LibraryTrustSanitizer.merge(local: restored, remote: deleted, remoteURL: "test").snippets.count == 1)
        // Old JSON without the new field remains readable.
        #expect(try JSONDecoder().decode(JanusLibrary.self, from: Data("{}".utf8)).snippetDeletions.isEmpty)
    }

    @Test("allowlists restrict apps, deny rules win, deny-only scopes remain unrestricted elsewhere")
    func scopeSemantics() {
        let obsidian = FocusedApplication(bundleIdentifier: "md.obsidian", processName: "Obsidian")
        let notes = FocusedApplication(bundleIdentifier: "com.apple.Notes", processName: "Notes")
        var snippet = Snippet(title: "Task", triggers: [SnippetTrigger(kind: .exact, value: ":tsk")], appScopes: [AppScopeRule(bundleIdentifier: "md.obsidian")], markdown: "task")
        #expect(AppScopeEvaluationService.evaluate(snippet: snippet, focusedApplication: obsidian).isAllowed)
        #expect(!AppScopeEvaluationService.evaluate(snippet: snippet, focusedApplication: notes).isAllowed)
        snippet.appScopes.append(AppScopeRule(bundleIdentifier: "md.obsidian", isEnabled: false))
        #expect(!AppScopeEvaluationService.evaluate(snippet: snippet, focusedApplication: obsidian).isAllowed)
        snippet.appScopes.removeFirst()
        #expect(AppScopeEvaluationService.evaluate(snippet: snippet, focusedApplication: notes).isAllowed)
    }

    @Test("conflicts follow case modes and provably disjoint allowlists")
    func conflictSemantics() {
        var upper = Snippet(title: "Upper", triggers: [SnippetTrigger(kind: .exact, value: ":ABC")], markdown: "a")
        var lower = Snippet(title: "Lower", triggers: [SnippetTrigger(kind: .exact, value: ":abc")], markdown: "b")
        #expect(ConflictDetector.report(for: JanusLibrary(snippets: [upper, lower])).triggerConflicts.isEmpty)
        lower.triggers[0].caseMode = .ignore
        #expect(ConflictDetector.report(for: JanusLibrary(snippets: [upper, lower])).triggerConflicts.count == 1)
        upper.appScopes = [AppScopeRule(bundleIdentifier: "md.obsidian")]
        lower.appScopes = [AppScopeRule(bundleIdentifier: "com.apple.Notes")]
        #expect(ConflictDetector.report(for: JanusLibrary(snippets: [upper, lower])).triggerConflicts.isEmpty)
        lower.appScopes = [AppScopeRule(processNameRegex: ".*")]
        #expect(ConflictDetector.report(for: JanusLibrary(snippets: [upper, lower])).triggerConflicts.count == 1)
        var library = JanusLibrary(snippets: [upper, lower])
        let conflict = ConflictDetector.report(for: library).triggerConflicts[0]
        #expect(ConflictResolutionService.renameConflictingTrigger(snippetID: lower.id, conflictTrigger: conflict.trigger, in: &library) != nil)
        #expect(ConflictDetector.report(for: library).triggerConflicts.isEmpty)
    }

    @Test("Spotlight deltas ignore body and usage edits, update titles and remove distrusted items")
    func spotlightDelta() {
        var library = JanusLibrary(snippets: [Snippet(title: "Title", triggers: [], markdown: "body")])
        let before = SystemSearchMetadataService.searchableSnippets(in: library)
        library.snippets[0].markdown = "changed body"
        #expect(SearchMetadataDelta(previous: before, current: SystemSearchMetadataService.searchableSnippets(in: library)).changed.isEmpty)
        library.snippets[0].title = "Renamed"
        #expect(SearchMetadataDelta(previous: before, current: SystemSearchMetadataService.searchableSnippets(in: library)).changed.map(\.title) == ["Renamed"])
        library.snippets[0].trust = .disabled
        let delta = SearchMetadataDelta(previous: before, current: SystemSearchMetadataService.searchableSnippets(in: library))
        #expect(delta.removedIDs == [library.snippets[0].id])
        #expect(delta.changed.isEmpty)
    }

    @Test("delayed insertion cancels on focus changes before deletion or before paste")
    @MainActor
    func delayedFocusChanges() async {
        for changeAt in [1, 2, 3] {
            var focusMatches = true
            var sleeps = 0
            var events: [String] = []
            await VerifiedInsertionTransaction.perform(
                commitDelay: .milliseconds(75), settleDelay: .milliseconds(35),
                isTargetCurrent: { focusMatches },
                verifyAndDelete: { events.append("delete"); return true },
                insert: { events.append("paste") },
                cancel: { events.append("cancel") },
                sleep: { _ in
                    sleeps += 1
                    if sleeps == changeAt { focusMatches = false }
                }
            )
            #expect(events == (changeAt == 1 ? ["cancel"] : changeAt == 2 ? ["delete", "cancel"] : ["delete", "paste"]))
        }
    }

    @Test("unverifiable text and canceled delays never paste")
    @MainActor
    func failedInsertionVerification() async {
        var pasted = false
        var canceled = false
        await VerifiedInsertionTransaction.perform(commitDelay: .zero, settleDelay: .zero,
            isTargetCurrent: { true }, verifyAndDelete: { false },
            insert: { pasted = true }, cancel: { canceled = true })
        #expect(!pasted && canceled)
        canceled = false
        await VerifiedInsertionTransaction.perform(commitDelay: .milliseconds(1), settleDelay: .zero,
            isTargetCurrent: { true }, verifyAndDelete: { true },
            insert: { pasted = true }, cancel: { canceled = true }, sleep: { _ in throw CancellationError() })
        #expect(!pasted && canceled)
    }

    @Test("a late-settling editor gets a bounded re-check window before canceling")
    @MainActor
    func settleTimeoutPolling() async {
        // A fake clock that only moves when the transaction sleeps.
        let base = ContinuousClock.now
        var elapsed: Duration = .zero
        let now = { base.advanced(by: elapsed) }
        // Target verifies on the third check after deletion: within the window, so it pastes.
        var checks = 0
        var events: [String] = []
        await VerifiedInsertionTransaction.perform(
            commitDelay: .zero, settleDelay: .zero, settleTimeout: .milliseconds(100), pollInterval: .milliseconds(25),
            isTargetCurrent: { checks += 1; return checks == 1 || checks >= 4 },
            verifyAndDelete: { events.append("delete"); return true },
            insert: { events.append("paste") },
            cancel: { events.append("cancel") },
            sleep: { elapsed += $0 },
            now: now
        )
        #expect(events == ["delete", "paste"])

        // Target never verifies again: the window runs out and it cancels without pasting.
        checks = 0
        events = []
        var sleeps = 0
        await VerifiedInsertionTransaction.perform(
            commitDelay: .zero, settleDelay: .zero, settleTimeout: .milliseconds(100), pollInterval: .milliseconds(25),
            isTargetCurrent: { checks += 1; return checks == 1 },
            verifyAndDelete: { events.append("delete"); return true },
            insert: { events.append("paste") },
            cancel: { events.append("cancel") },
            sleep: { sleeps += 1; elapsed += $0 },
            now: now
        )
        #expect(events == ["delete", "cancel"])
        #expect(sleeps == 4)

        // The editor reports the typed trigger late: deletion waits for it instead of canceling.
        checks = 0
        events = []
        await VerifiedInsertionTransaction.perform(
            commitDelay: .zero, settleDelay: .zero, settleTimeout: .milliseconds(100), pollInterval: .milliseconds(25),
            isTargetCurrent: { checks += 1; return checks >= 3 },
            verifyAndDelete: { events.append("delete"); return true },
            insert: { events.append("paste") },
            cancel: { events.append("cancel") },
            sleep: { elapsed += $0 },
            now: now
        )
        #expect(events == ["delete", "paste"])

        // Slow checks count toward the window: with 50 ms per check, the 100 ms window ends after one sleep.
        checks = 0
        events = []
        sleeps = 0
        await VerifiedInsertionTransaction.perform(
            commitDelay: .zero, settleDelay: .zero, settleTimeout: .milliseconds(100), pollInterval: .milliseconds(25),
            isTargetCurrent: { checks += 1; elapsed += .milliseconds(50); return checks == 1 },
            verifyAndDelete: { events.append("delete"); return true },
            insert: { events.append("paste") },
            cancel: { events.append("cancel") },
            sleep: { sleeps += 1; elapsed += $0 },
            now: now
        )
        #expect(events == ["delete", "cancel"])
        #expect(sleeps == 1)

        // Without a window the old single check still applies.
        checks = 0
        events = []
        await VerifiedInsertionTransaction.perform(
            commitDelay: .zero, settleDelay: .zero,
            isTargetCurrent: { checks += 1; return checks == 1 },
            verifyAndDelete: { events.append("delete"); return true },
            insert: { events.append("paste") },
            cancel: { events.append("cancel") },
            sleep: { elapsed += $0 },
            now: now
        )
        #expect(events == ["delete", "cancel"])
    }

    @Test("query inference is asynchronous, cached, and invalidated on cancel")
    @MainActor
    func queryScheduler() async {
        var changes = 0
        let scheduler = QueryEmbeddingScheduler(delay: .zero, embed: { _ in [1, 2, 3] }, didChange: { changes += 1 })
        #expect(scheduler.value(for: "first") == nil)
        await scheduler.waitForCurrentRequest()
        #expect(scheduler.value(for: "first") == [1, 2, 3])
        #expect(changes == 1)
        _ = scheduler.value(for: "second")
        scheduler.cancel(clearCache: true)
        await scheduler.waitForCurrentRequest()
        #expect(changes == 1)
        #expect(scheduler.value(for: "first") == nil)
        await scheduler.waitForCurrentRequest()
        #expect(changes == 2)
    }
}

extension AuditRegressionTests {
    @Test("diagnostics show an escaped tail of the text before the caret")
    func diagnosticTail() {
        #expect(AccessibleEditorText.diagnosticTail(of: "ob") == "\"ob\"")
        #expect(AccessibleEditorText.diagnosticTail(of: "line\n\u{FFFC}tab\t", limit: 16) == "\"line\\n\\u{FFFC}tab\\t\"")
        #expect(AccessibleEditorText.diagnosticTail(of: "0123456789", limit: 4) == "\"…6789\"")
        #expect(AccessibleEditorText.diagnosticTail(of: "") == "\"\"")
    }

    @Test("editors without AXValue use a complete parameterized UTF-16 text range")
    func alternateAccessibleText() {
        let text = "😀 :tsk"
        #expect(AccessibleEditorText.read(value: { text }, characterCount: { nil }, textForRange: { _ in nil }) == text)
        var requested: NSRange?
        #expect(AccessibleEditorText.read(value: { nil }, characterCount: { text.utf16.count }, textForRange: { range in requested = range; return text }) == text)
        #expect(requested == NSRange(location: 0, length: text.utf16.count))
        #expect(AccessibleEditorText.read(value: { nil }, characterCount: { 10 }, textForRange: { _ in "short" }) == nil)
        #expect(AccessibleEditorText.read(value: { nil }, characterCount: { -1 }, textForRange: { _ in text }) == nil)
        #expect(AccessibleEditorText.read(value: { nil }, characterCount: { 1_000_001 }, textForRange: { _ in text }) == nil)
        #expect(AccessibleEditorText.read(value: { nil }, characterCount: { nil }, textForRange: { _ in nil }) == nil)
    }
}

private actor EmbeddingGate {
    private var pending: [String: CheckedContinuation<[Float]?, Never>] = [:]
    private var waiters: [String: CheckedContinuation<Void, Never>] = [:]
    func embed(_ query: String) async -> [Float]? {
        await withCheckedContinuation { continuation in
            pending[query] = continuation
            waiters.removeValue(forKey: query)?.resume()
        }
    }
    func waitForStart(_ query: String) async {
        if pending[query] != nil { return }
        await withCheckedContinuation { waiters[query] = $0 }
    }
    func finish(_ query: String, value: [Float]) {
        pending.removeValue(forKey: query)?.resume(returning: value)
    }
}

extension AuditRegressionTests {
    @Test("an old inference finishing after a new query cannot publish or populate the cache")
    @MainActor
    func staleQueryResult() async {
        let gate = EmbeddingGate()
        var publications = 0
        let scheduler = QueryEmbeddingScheduler(delay: .zero, embed: { await gate.embed($0) }, didChange: { publications += 1 })
        _ = scheduler.value(for: "old")
        let oldTask = scheduler.task
        await gate.waitForStart("old")
        _ = scheduler.value(for: "new")
        await gate.waitForStart("new")
        await gate.finish("new", value: [2])
        await scheduler.waitForCurrentRequest()
        #expect(scheduler.value(for: "new") == [2])
        await gate.finish("old", value: [1])
        await oldTask?.value
        #expect(publications == 1)
        #expect(scheduler.value(for: "old") == nil)
        scheduler.cancel()
    }
}

extension AuditRegressionTests {
    @Test("health reports with a thousand duplicate triggers avoid pairwise plain-scope work")
    func duplicateHealthPerformance() {
        let trigger = SnippetTrigger(kind: .exact, value: ":same")
        let library = JanusLibrary(snippets: (0..<1_000).map {
            Snippet(title: "Duplicate \($0)", triggers: [trigger], markdown: "body")
        })
        let start = ContinuousClock.now
        let report = ConflictDetector.report(for: library)
        let issues = LibraryHealthService.issues(for: library, conflictReport: report)
        let elapsed = start.duration(to: .now)
        print("HEALTH BENCHMARK: 1,000 duplicate snippets, one report: \(elapsed)")
        #expect(report.triggerConflicts.count == 1)
        #expect(issues.filter { $0.kind == .conflict }.count == 1_000)
        #expect(elapsed < .seconds(2))
    }
}
