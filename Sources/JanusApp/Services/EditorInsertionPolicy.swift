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
}
