import Foundation
import JanusCore

struct EditorInsertionPolicy {
    let asynchronous: Bool

    init(_ application: FocusedApplication?) {
        let bundle = application?.bundleIdentifier?.lowercased() ?? ""
        let name = application?.processName.lowercased() ?? ""
        let code = InsertionTextTransform.isCodeEditor(bundleIdentifier: bundle) && bundle != "com.apple.dt.xcode"
        asynchronous = code || ["obsidian", "electron", "chromium", "chrome"].contains {
            bundle.contains($0) || name.contains($0)
        }
    }

    var commitDelay: TimeInterval { asynchronous ? 0.075 : 0 }
    // Give an immediate navigation key a chance to cancel before the first
    // destructive edit. A paste already waits for its configured settle delay.
    var removalDelay: TimeInterval { 0.10 }
    func verificationDelay(replacingSelection: Bool, settleDelay: TimeInterval) -> TimeInterval {
        replacingSelection ? max(commitDelay, removalDelay - settleDelay) : removalDelay
    }
    // A timeout is a retry budget, not a delay on the successful path. Native editors
    // can also expose stale text while processing the last key or a run of deletes.
    var verificationTimeout: Duration { .milliseconds(asynchronous ? 500 : 250) }
}

/// Select the exact original UTF-16 span so one native paste replaces it. An aborted
/// transaction must never backspace a trigger just because selection failed.
struct TriggerSelection {
    let range: NSRange
    private let original: String

    init?(value: String, caret: Int, trigger: String) {
        let text = value as NSString
        guard !trigger.isEmpty, (0...text.length).contains(caret) else { return nil }
        let before = text.substring(to: caret)
        let tail = before.suffix(trigger.count)
        guard InsertionTextTransform.normalizedLineBreaks(String(tail)) == trigger else { return nil }
        range = NSRange(location: caret - tail.utf16.count, length: tail.utf16.count)
        original = value
    }

    func canSelect(value: String, caret: Int, selectedLength: Int) -> Bool {
        selectedLength == 0 && caret == NSMaxRange(range) && value.utf16.elementsEqual(original.utf16)
    }

    func matches(value: String, selection: NSRange) -> Bool {
        selection == range && value.utf16.elementsEqual(original.utf16)
    }

    /// A caret moved to the beginning of an intact trigger has the right prefix too.
    /// Require the complete edit, including the text on the other side of the caret.
    func removalDecision(value: String, caret: Int, selectedLength: Int) -> InsertionTargetDecision {
        if value.utf16.elementsEqual(original.utf16) {
            if (caret == NSMaxRange(range) && selectedLength == 0)
                || (caret == range.location && selectedLength == range.length) {
                return .wait("the editor has not removed the trigger yet")
            }
            return .cancel("the caret moved before trigger removal")
        }
        guard selectedLength == 0 else { return .cancel("text is selected") }
        let expected = (original as NSString).replacingCharacters(in: range, with: "")
        guard value.utf16.elementsEqual(expected.utf16) else {
            return .wait("the editor did not confirm exact trigger removal")
        }
        return caret == range.location ? .ready : .cancel("the caret moved after trigger removal")
    }
}

/// Delimiters and cursor movement are separate key events. Only send them once
/// the editor reports the expected replacement and a collapsed caret at its end.
struct PasteFollowUp {
    let prefix: String
    let suffix: String

    func confirmed(beforeCaret: String, afterCaret: String, selectedLength: Int) -> Bool {
        selectedLength == 0 &&
        InsertionTextTransform.normalizedLineBreaks(beforeCaret) == InsertionTextTransform.normalizedLineBreaks(prefix) &&
        InsertionTextTransform.normalizedLineBreaks(afterCaret) == InsertionTextTransform.normalizedLineBreaks(suffix)
    }
}

/// Coordinates for editors that expose ranges near the caret but virtualize
/// the rest of their document. Keep the same absolute start through removal.
struct EditorTextWindow: Equatable {
    let range: NSRange
    let documentLength: Int

    init?(caret: Int, documentLength: Int, triggerLength: Int) {
        guard triggerLength > 0, triggerLength <= 512, caret >= triggerLength,
              caret <= documentLength, documentLength <= Int(Int32.max) else { return nil }
        let start = max(0, caret - triggerLength - 16)
        let end = min(documentLength, caret + 16)
        self.range = NSRange(location: start, length: end - start)
        self.documentLength = documentLength
    }

    private init(range: NSRange, documentLength: Int) {
        self.range = range
        self.documentLength = documentLength
    }

    func removing(_ length: Int) -> Self? {
        guard length > 0 else { return nil }
        return replacing(length, with: 0)
    }

    /// A selection replacement changes both lengths by the same UTF-16 delta.
    /// The absolute start and the context on either side stay fixed.
    func replacing(_ selected: Int, with inserted: Int) -> Self? {
        guard (0...range.length).contains(selected), inserted >= 0,
              inserted <= Int(Int32.max) - (documentLength - selected) else { return nil }
        let delta = inserted - selected
        return Self(range: NSRange(location: range.location, length: range.length + delta),
                    documentLength: documentLength + delta)
    }

    func read(selection: NSRange, count: () -> Int?, selected: () -> NSRange?,
              text: (NSRange) -> String?) -> String? {
        guard selection.location >= range.location, selection.location <= NSMaxRange(range),
              selection.length >= 0, selection.length <= NSMaxRange(range) - selection.location,
              count() == documentLength else { return nil }
        let result = range.length == 0 ? "" : text(range)
        guard let result, result.utf16.count == range.length, count() == documentLength,
              selected() == selection else { return nil }
        return result
    }
}
