import Foundation
import JanusCore
import Testing
@testable import JanusApp

@MainActor
struct ExpansionRecoveryTests {
    private let granted = ExpansionAccess(accessibility: true, inputMonitoring: true, postEvents: true)

    @Test func deniedLaunchGrantRevokeAndRegrantKeepASingleSource() {
        for denied in [
            ExpansionAccess(accessibility: false, inputMonitoring: true, postEvents: true),
            ExpansionAccess(accessibility: true, inputMonitoring: false, postEvents: true),
            ExpansionAccess(accessibility: true, inputMonitoring: true, postEvents: false)
        ] {
            var state = ExpansionMonitorState.awaitingPermission
            var actions: [String] = []
            var tapAvailable = false
            func refresh(_ access: ExpansionAccess) {
                state = state.reconciled(
                    access: access,
                    installTap: { actions.append("tap"); return tapAvailable },
                    installFallback: { actions.append("fallback"); return true },
                    removeFallback: { actions.append("remove fallback") },
                    detach: { actions.append("detach") }
                )
            }
            refresh(denied)
            #expect(actions.isEmpty && !state.isRunning)
            refresh(granted)
            refresh(granted)
            #expect(state == .fallback)
            #expect(actions == ["tap", "fallback", "tap"])
            tapAvailable = true
            refresh(granted)
            refresh(granted)
            #expect(state == .eventTap)
            #expect(actions.suffix(2) == ["tap", "remove fallback"])
            actions = []
            refresh(denied)
            refresh(denied)
            #expect(state == .awaitingPermission && actions == ["detach"])
            refresh(granted)
            refresh(granted)
            #expect(state == .eventTap && actions == ["detach", "tap"])
            state = .stopped
            refresh(granted)
            #expect(state == .stopped && actions == ["detach", "tap"])
        }
    }

    @Test func failedMonitorSetupAndFallbackRevocationAreRecoverable() {
        var detached = 0
        var state = ExpansionMonitorState.awaitingPermission
        func refresh(_ access: ExpansionAccess, fallback: Bool) {
            state = state.reconciled(access: access, installTap: { false }, installFallback: { fallback },
                                     removeFallback: {}, detach: { detached += 1 })
        }
        refresh(granted, fallback: false)
        #expect(!state.isRunning && state.shouldRetryTap)
        refresh(granted, fallback: true)
        #expect(state == .fallback)
        refresh(.init(accessibility: true, inputMonitoring: false, postEvents: true), fallback: true)
        #expect(detached == 1 && state == .awaitingPermission)
    }

    @Test func verifiedSelectionUsesEditorOffsetsAndRejectsOtherText() throws {
        let prefix = "🙂 café "
        let typed = "pr7qaz\r\n"
        let text = prefix + typed + " END"
        let caret = (prefix + typed).utf16.count
        let replacement = try #require(TriggerSelection(value: text, caret: caret, trigger: "pr7qaz\n"))
        #expect(replacement.range == NSRange(location: prefix.utf16.count, length: typed.utf16.count))
        #expect(replacement.canSelect(value: text, caret: caret, selectedLength: 0))
        #expect(!replacement.canSelect(value: text, caret: caret - 1, selectedLength: 0))
        #expect(!replacement.canSelect(value: text, caret: caret, selectedLength: 1))
        #expect(!replacement.canSelect(value: text + "!", caret: caret, selectedLength: 0))
        #expect(replacement.matches(value: text, selection: replacement.range))
        #expect(!replacement.matches(value: text + "!", selection: replacement.range))
        #expect(!replacement.matches(value: text, selection: NSRange(location: caret, length: 0)))
        #expect(TriggerSelection(value: text, caret: caret - 2, trigger: "pr7qpz") == nil)
        #expect(TriggerSelection(value: text, caret: Int.max, trigger: "pr7qaz") == nil)
        #expect(TriggerSelection(value: text, caret: caret, trigger: "") == nil)
    }

    @Test func editorPolicyWaitsForLateTriggerAndDeletionBeforeOpeningChoices() async {
        for bundle in ["com.apple.TextEdit", "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "md.obsidian"] {
            let policy = EditorInsertionPolicy(.init(bundleIdentifier: bundle, processName: "Editor"))
            #expect(policy.asynchronous == (bundle != "com.apple.TextEdit"))
            var clock = ContinuousClock.now
            var events: [String] = []
            var reads = 0
            await VerifiedInsertionTransaction.perform(
                commitDelay: .seconds(policy.removalDelay), settleDelay: .milliseconds(35),
                settleTimeout: policy.verificationTimeout,
                targetDecision: {
                    reads += 1
                    let observed = reads < 3 ? "WAIT [ pr7qp" : reads < 8 ? "WAIT [ pr7qpz" : "WAIT [ "
                    return .verify(trigger: "pr7qpz", beforeCaret: observed, selectedLength: 0,
                                   expectedPrefix: events.isEmpty ? nil : "WAIT [ ", sameElement: true)
                },
                verifyAndDelete: { events.append("delete"); return true },
                insert: { events.append("picker") }, cancel: { events.append("cancel") },
                sleep: { clock += $0 }, now: { clock }
            )
            #expect(events == ["delete", "picker"])
        }
    }

    @Test func permissionGuidanceDistinguishesMissingStoppedPausedAndReady() {
        let partial = ExpansionAccess(accessibility: true, inputMonitoring: false, postEvents: false)
        let help = partial.guidance(monitoring: false, enabled: true)
        #expect(help.contains("Refresh Permissions"))
        #expect(help.contains("quit and reopen Janus"))
        #expect(granted.guidance(monitoring: false, enabled: true).contains("stopped"))
        #expect(granted.guidance(monitoring: true, enabled: false).contains("Turn on expansion"))
        #expect(granted.guidance(monitoring: true, enabled: true).contains("monitor is running"))
    }

    @Test func caretMovementCannotMasqueradeAsDeletion() throws {
        let prefix = "🙂 LEFT ["
        let trigger = "pr7qpz"
        let original = prefix + trigger + "] RIGHT"
        let start = prefix.utf16.count
        let end = start + trigger.utf16.count
        let span = try #require(TriggerSelection(value: original, caret: end, trigger: trigger))
        let removed = prefix + "] RIGHT"
        #expect(span.removalDecision(value: removed, caret: start, selectedLength: 0) == .ready)
        #expect(span.removalDecision(value: original, caret: start, selectedLength: 0) != .ready)
        #expect(span.removalDecision(value: original, caret: start, selectedLength: end - start) != .ready)
        #expect(span.removalDecision(value: removed, caret: start - 1, selectedLength: 0) != .ready)
        #expect(span.removalDecision(value: removed, caret: start, selectedLength: 1) != .ready)
        #expect(span.removalDecision(value: prefix + "] OTHER", caret: start, selectedLength: 0) != .ready)
    }

    @Test func movingBeforeCommitPreservesBothFieldsAndSuppressesPicker() async throws {
        for bundle in ["com.apple.TextEdit", "com.microsoft.VSCode", "md.obsidian"] {
            let policy = EditorInsertionPolicy(.init(bundleIdentifier: bundle, processName: "Editor"))
            for switchField in [false, true] {
                let original = "LEFT [pr7qpz] RIGHT"
                let caret = "LEFT [pr7qpz".utf16.count
                let span = try #require(TriggerSelection(value: original, caret: caret, trigger: "pr7qpz"))
                var moved = false
                var events: [String] = []
                await VerifiedInsertionTransaction.perform(
                    commitDelay: .seconds(policy.removalDelay), settleDelay: .milliseconds(35),
                    targetDecision: {
                        if switchField && moved { return .cancel("focus changed") }
                        let position = !switchField && moved ? caret - 1 : caret
                        return span.canSelect(value: original, caret: position, selectedLength: 0)
                            ? .ready : .cancel("caret moved")
                    },
                    verifyAndDelete: { events.append("delete"); return true },
                    insert: { events.append("picker") }, cancel: { events.append("cancel") },
                    sleep: { _ in moved = true }
                )
                #expect(events == ["cancel"])
            }
        }
    }

    @Test func unconfirmedPasteNeverAuthorizesDelimiterOrCaretMovement() {
        let target = PasteFollowUp(prefix: "LEFT [QAPASS7", suffix: "] RIGHT")
        #expect(!target.confirmed(beforeCaret: "LEFT [", afterCaret: "] RIGHT", selectedLength: 7))
        #expect(!target.confirmed(beforeCaret: "LEFT [pr7qaz ", afterCaret: "] RIGHT", selectedLength: 0))
        #expect(!target.confirmed(beforeCaret: "LEFT [QAPASS7", afterCaret: "] OTHER", selectedLength: 0))
        #expect(target.confirmed(beforeCaret: "LEFT [QAPASS7", afterCaret: "] RIGHT", selectedLength: 0))
    }

    @Test func splitEditorReadsRequireCompleteUTF16Ranges() {
        let source = "🙂 [pr7qpz] RIGHT" as NSString
        let caret = "🙂 [pr7qpz".utf16.count
        for offset in [0, caret, source.length] {
            let result = AccessibleEditorText.readAroundCaret(caret: offset, count: source.length) { range in
                guard range.length < source.length else { return nil }
                return source.substring(with: range)
            }
            #expect(result == source as String)
        }
        #expect(AccessibleEditorText.readAroundCaret(caret: caret, count: source.length) { _ in "?" } == nil)
        #expect(AccessibleEditorText.readAroundCaret(caret: -1, count: source.length) { _ in "?" } == nil)
        #expect(AccessibleEditorText.readAroundCaret(caret: caret, count: Int.max) { _ in "?" } == nil)
    }

    @Test func alternateRangeReadSkipsPlaceholdersAndRejectsPartialText() {
        let text = "🙂 WAIT [ pr7qpz] END"
        for placeholder in ["", "editor content unavailable"] {
            let result = AccessibleEditorText.read(
                preferRange: !placeholder.isEmpty, value: { placeholder }, characterCount: { text.utf16.count },
                textForRange: { ($0 == NSRange(location: 0, length: text.utf16.count)) ? text : nil })
            #expect(result == text)
        }
        #expect(AccessibleEditorText.read(preferRange: true, value: { text },
                                         characterCount: { 0 }, textForRange: { _ in nil }) == nil)
        #expect(AccessibleEditorText.read(preferRange: true, value: { "pr7qpz" },
                                         characterCount: { 80 }, textForRange: { _ in "pr7qpz" }) == nil)
        #expect(AccessibleEditorText.read(preferRange: true, value: { text },
                                         characterCount: { text.utf16.count }, textForRange: { _ in nil }) == text)
    }
}
