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
    // Leave time for a following cursor key or field switch before a destructive edit.
    var removalDelay: TimeInterval { max(commitDelay, 0.035) }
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
