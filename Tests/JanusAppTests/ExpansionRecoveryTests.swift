import Foundation
import JanusCore
import Testing
@testable import JanusApp

@MainActor
struct ExpansionRecoveryTests {
    private let granted = ExpansionAccess(accessibility: true, inputMonitoring: true, postEvents: true)

    @Test func staleGrantsDropInputAndDetachBothSourcesUntilAccessReturns() {
        let staleAX = ExpansionAccess.checked(trusted: true, listening: true, canListen: true, canPost: true,
                                              focusedApplicationAvailable: { false })
        let staleListen = ExpansionAccess.checked(trusted: true, listening: true, canListen: false, canPost: true,
                                                  focusedApplicationAvailable: { true })
        #expect(!staleAX.accessibility && !staleListen.inputMonitoring)
        for source in [ExpansionMonitorState.eventTap, .fallback] {
            for missing in [staleAX, staleListen, ExpansionAccess(accessibility: true, inputMonitoring: true, postEvents: false)] {
                var state = source
                var generation: UInt64 = 7
                var detached = 0
                var reads = 0
                var checks = 0
                func receive(_ eventGeneration: UInt64, _ access: ExpansionAccess) {
                    let accepted = state.admit(from: source, generation: eventGeneration, currentGeneration: generation,
                                               access: { checks += 1; return access }, denied: { snapshot in
                        state = state.reconciled(access: snapshot, installTap: { false }, installFallback: { false },
                                                 removeFallback: {}, detach: { detached += 1; generation += 1 })
                    })
                    if accepted { reads += 1 }
                }
                receive(7, missing)
                receive(7, granted)
                #expect(state == .awaitingPermission && detached == 1 && reads == 0 && checks == 1)
                state = state.reconciled(access: granted, installTap: { source == .eventTap },
                                         installFallback: { true }, removeFallback: {}, detach: {})
                receive(7, granted)
                receive(8, granted)
                #expect(state == source && reads == 1 && checks == 2)
            }
        }
    }

    @Test func windowBindsUTF16OffsetsAndConfirmsOnlyExactRemoval() throws {
        let prefix = String(repeating: "a", count: 120) + "🙂 LEFT [ "
        let trigger = "pr7qpz"
        let suffix = "] RIGHT " + String(repeating: "b", count: 120)
        let original = (prefix + trigger + suffix) as NSString
        let caret = (prefix + trigger).utf16.count
        let window = try #require(EditorTextWindow(caret: caret, documentLength: original.length,
                                                   triggerLength: trigger.utf16.count))
        let cursor = NSRange(location: caret, length: 0)
        let value = try #require(window.read(selection: cursor, count: { original.length }, selected: { cursor },
                                             text: { $0.length <= 40 ? original.substring(with: $0) : nil }))
        let span = try #require(TriggerSelection(value: value, caret: caret - window.range.location, trigger: trigger))
        #expect(span.range.location + window.range.location == prefix.utf16.count)
        let selected = NSRange(location: prefix.utf16.count, length: span.range.length)
        #expect(window.read(selection: selected, count: { original.length }, selected: { selected },
                            text: { original.substring(with: $0) }) == value)
        let after = try #require(window.removing(span.range.length))
        let result = (prefix + suffix) as NSString
        let newCaret = NSRange(location: prefix.utf16.count, length: 0)
        let removed = try #require(after.read(selection: newCaret, count: { result.length }, selected: { newCaret },
                                              text: { result.substring(with: $0) }))
        let localCaret = newCaret.location - after.range.location
        #expect(span.removalDecision(value: removed, caret: localCaret, selectedLength: 0) == .ready)
        #expect(span.removalDecision(value: removed + "!", caret: localCaret, selectedLength: 0) != .ready)
        #expect(after.read(selection: newCaret, count: { original.length }, selected: { newCaret },
                           text: { _ in removed }) == nil)
    }

    @Test func boundedPasteConfirmsReplacementThenDelimiterBeforeMovingCaret() throws {
        let prefix = String(repeating: "L", count: 80)
        let suffix = String(repeating: "R", count: 80)
        let trigger = "pr7qaz"
        let inserted = "hi🙂"
        let before = try #require(EditorTextWindow(caret: (prefix + trigger).utf16.count,
                                                   documentLength: (prefix + trigger + suffix).utf16.count,
                                                   triggerLength: trigger.utf16.count))
        let after = try #require(before.replacing(trigger.utf16.count, with: inserted.utf16.count))
        let deleted = try #require(before.removing(trigger.utf16.count))
        #expect(deleted.replacing(0, with: inserted.utf16.count) == after)
        #expect(before.replacing(0, with: Int.max) == nil)
        #expect(before.replacing(-1, with: 0) == nil)
        for delimiter in ["", " "] {
            let target = try #require(after.replacing(0, with: delimiter.utf16.count))
            let doc = (prefix + inserted + delimiter + suffix) as NSString
            let caret = NSRange(location: (prefix + inserted + delimiter).utf16.count, length: 0)
            #expect(target.range.location == before.range.location)
            #expect(target.read(selection: caret, count: { before.documentLength },
                                selected: { caret }, text: { _ in nil }) == nil)
            let local = try #require(target.read(selection: caret, count: { doc.length }, selected: { caret },
                                                  text: { $0.length < 40 ? doc.substring(with: $0) : nil })) as NSString
            let offset = caret.location - target.range.location
            let expected = PasteFollowUp(prefix: String(prefix.suffix(16)) + inserted + delimiter,
                                         suffix: String(suffix.prefix(16)))
            #expect(expected.confirmed(beforeCaret: local.substring(to: offset),
                                       afterCaret: local.substring(from: offset), selectedLength: 0))
            #expect(!expected.confirmed(beforeCaret: local.substring(to: offset),
                                        afterCaret: "different", selectedLength: 0))
        }
    }

    @Test func ignoredPasteUsesTheOriginalBoundedSelectionForRejection() throws {
        let prefix = String(repeating: "L", count: 90)
        let trigger = "pr7qaz"
        let field = (prefix + trigger + String(repeating: "R", count: 80)) as NSString
        let selection = NSRange(location: prefix.utf16.count, length: trigger.utf16.count)
        let window = try #require(EditorTextWindow(caret: NSMaxRange(selection), documentLength: field.length,
                                                   triggerLength: selection.length))
        let before = try #require(window.read(selection: selection, count: { field.length }, selected: { selection },
                                              text: { field.substring(with: $0) }))
        let caret = selection.location - window.range.location
        #expect(!PasteVerification.fieldUnchanged(before: before, after: field as String, caretLocation: caret,
                                                 retypedDelimiter: nil))
        let after = try #require(window.read(selection: selection, count: { field.length }, selected: { selection },
                                             text: { field.substring(with: $0) }))
        #expect(PasteVerification.fieldUnchanged(before: before, after: after, caretLocation: caret, retypedDelimiter: nil))
        let changed = after.replacingOccurrences(of: trigger, with: "edited")
        #expect(!PasteVerification.fieldUnchanged(before: before, after: changed, caretLocation: caret, retypedDelimiter: nil))
    }

    @Test func windowRejectsTruncationOutOfBoundsAndMovingTargets() throws {
        let caret = NSRange(location: 80, length: 0)
        let window = try #require(EditorTextWindow(caret: 80, documentLength: 200, triggerLength: 6))
        let sample = String(repeating: "x", count: window.range.length)
        #expect(window.read(selection: caret, count: { 200 }, selected: { caret }, text: { _ in "pr7qaz" }) == nil)
        #expect(window.read(selection: caret, count: { 200 }, selected: { NSRange(location: 79, length: 0) },
                            text: { _ in sample }) == nil)
        var checks = 0
        #expect(window.read(selection: caret, count: { checks += 1; return checks == 1 ? 200 : 201 },
                            selected: { caret }, text: { _ in sample }) == nil)
        #expect(window.read(selection: NSRange(location: 80, length: Int.max), count: { 200 },
                            selected: { caret }, text: { _ in sample }) == nil)
        #expect(EditorTextWindow(caret: 5, documentLength: 20, triggerLength: 6) == nil)
        #expect(EditorTextWindow(caret: Int.max, documentLength: Int.max, triggerLength: 6) == nil)
        #expect(window.removing(Int.max) == nil)
    }

    @Test func immediateNavigationCancelsBeforeAnyEdit() async {
        for bundle in ["com.apple.TextEdit", "com.microsoft.VSCode", "md.obsidian"] {
            let policy = EditorInsertionPolicy(.init(bundleIdentifier: bundle, processName: "Editor"))
            for replace in [true, false] {
                var elapsed = Duration.zero
                var events: [String] = []
                await VerifiedInsertionTransaction.perform(
                    commitDelay: .seconds(policy.verificationDelay(replacingSelection: replace, settleDelay: 0.035)),
                    settleDelay: .milliseconds(35),
                    targetDecision: { elapsed >= .milliseconds(50) ? .cancel("input changed") : .ready },
                    verifyAndDelete: { events.append("edit"); return true },
                    insert: { events.append("insert") }, cancel: { events.append("cancel") },
                    sleep: { elapsed += $0 }
                )
                #expect(events == ["cancel"])
            }
        }
    }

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
