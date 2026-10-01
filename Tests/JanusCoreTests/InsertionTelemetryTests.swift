import Foundation
import Testing
@testable import JanusCore

@Suite("Insertion telemetry and undo")
struct InsertionTelemetryTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let onePassword = "com.1password.1password"

    private func failure(
        daysAgo: Double = 1,
        method: AppInsertionMethod = .pastePlainText,
        cause: InsertionFailureCause = .secureInput,
        bundleIdentifier: String? = nil
    ) -> InsertionTelemetryRecord {
        InsertionTelemetryRecord(
            date: now.addingTimeInterval(-daysAgo * 86_400),
            bundleIdentifier: bundleIdentifier ?? onePassword,
            appName: "1Password",
            method: method,
            outcome: .failed,
            cause: cause
        )
    }

    private var settingsWithPlainProfile: InsertionSettings {
        var settings = InsertionSettings()
        settings.appProfiles = [AppInsertionProfile(bundleIdentifier: onePassword, appName: "1Password", method: .pastePlainText)]
        return settings
    }

    @Test("a recorded secure-input failure suggests typing characters")
    func secureInputSuggestion() {
        let records = [failure(daysAgo: 1), failure(daysAgo: 2), failure(daysAgo: 3)]
        let suggestions = InsertionTelemetry.suggestions(
            records: records,
            settings: settingsWithPlainProfile,
            prefersRichPaste: true,
            now: now
        )

        #expect(suggestions.count == 1)
        #expect(suggestions.first?.title == "1Password rejected paste 3 times this week")
        #expect(suggestions.first?.detail == "Recorded cause: secure input was active. Typing characters instead of pasting may work in this app.")
        #expect(suggestions.first?.suggestedMethod == .typeCharacters)
        #expect(suggestions.first?.currentMethod == .pastePlainText)
    }

    @Test("the fix claims typing works only after a recorded success")
    func verifiedTyping() {
        let success = InsertionTelemetryRecord(
            date: now,
            bundleIdentifier: onePassword,
            appName: "1Password",
            method: .typeCharacters,
            outcome: .succeeded,
            source: .compatibilityTest
        )
        let suggestion = InsertionTelemetry.suggestions(
            records: [failure(), success],
            settings: settingsWithPlainProfile,
            prefersRichPaste: true,
            now: now
        ).first

        #expect(suggestion?.title == "1Password rejected paste once this week")
        #expect(suggestion?.detail == "Recorded cause: secure input was active. Typing characters instead of pasting works in this app.")
    }

    @Test("no suggestion without a recent failure for the current method")
    func noInventedSuggestions() {
        let settings = settingsWithPlainProfile
        #expect(InsertionTelemetry.suggestions(records: [], settings: settings, prefersRichPaste: true, now: now).isEmpty)
        // Older than a week.
        #expect(InsertionTelemetry.suggestions(records: [failure(daysAgo: 8)], settings: settings, prefersRichPaste: true, now: now).isEmpty)
        // Failures with a method the app no longer uses.
        #expect(InsertionTelemetry.suggestions(records: [failure(method: .pasteRichText)], settings: settings, prefersRichPaste: true, now: now).isEmpty)
        // Already typing characters.
        var typing = settings
        typing.appProfiles[0].method = .typeCharacters
        #expect(InsertionTelemetry.suggestions(records: [failure(method: .typeCharacters)], settings: typing, prefersRichPaste: true, now: now).isEmpty)
        // Typing failures don't suggest typing.
        #expect(InsertionTelemetry.suggestions(records: [failure(cause: .typingIgnored)], settings: settings, prefersRichPaste: true, now: now).isEmpty)
    }

    @Test("an ignored paste needs two failures before a suggestion")
    func ignoredPasteThreshold() {
        let settings = InsertionSettings()
        let slack = "com.tinyspeck.slackmacgap"
        let one = [failure(method: .pasteRichText, cause: .pasteIgnored, bundleIdentifier: slack)]
        let two = one + [failure(daysAgo: 2, method: .pasteRichText, cause: .pasteIgnored, bundleIdentifier: slack)]

        #expect(InsertionTelemetry.suggestions(records: one, settings: settings, prefersRichPaste: true, now: now).isEmpty)
        let suggestion = InsertionTelemetry.suggestions(records: two, settings: settings, prefersRichPaste: true, now: now).first
        #expect(suggestion?.failureCount == 2)
        #expect(suggestion?.detail.hasPrefix("Recorded cause: the app didn’t accept the pasted text.") == true)
        // Without a profile the method follows the rich paste setting.
        #expect(InsertionTelemetry.suggestions(records: two, settings: settings, prefersRichPaste: false, now: now).isEmpty)
    }

    @Test("telemetry keeps thirty days and at most 400 records")
    func pruning() {
        let old = failure(daysAgo: 31)
        let recent = failure(daysAgo: 2)
        #expect(InsertionTelemetry.pruned([old, recent], now: now) == [recent])

        let many = (0..<450).map { index in failure(daysAgo: Double(index) / 100) }
        let pruned = InsertionTelemetry.pruned(many, now: now)
        #expect(pruned.count == 400)
        #expect(pruned.last?.date == now)
        #expect(InsertionTelemetry.recentFailures(in: many, bundleIdentifier: "COM.1PASSWORD.1PASSWORD", now: now).count == 450)
    }

    @Test("telemetry records decode what they encode")
    func codable() throws {
        let record = failure()
        let data = try JSONEncoder().encode([record])
        #expect(try JSONDecoder().decode([InsertionTelemetryRecord].self, from: data) == [record])
    }

    // MARK: Paste verification

    @Test("an unchanged field means the paste didn't arrive")
    func pasteVerification() {
        #expect(PasteVerification.fieldUnchanged(before: "Hi ", after: "Hi ", caretLocation: 3, retypedDelimiter: nil))
        #expect(!PasteVerification.fieldUnchanged(before: "Hi ", after: "Hi Good morning", caretLocation: 3, retypedDelimiter: nil))
        // Only the retyped delimiter arrived.
        #expect(PasteVerification.fieldUnchanged(before: "Hi ", after: "Hi  ", caretLocation: 3, retypedDelimiter: " "))
        #expect(PasteVerification.fieldUnchanged(before: "ab", after: "a\nb", caretLocation: 1, retypedDelimiter: "\r"))
        #expect(!PasteVerification.fieldUnchanged(before: "Hi ", after: "Hi Good morning ", caretLocation: 3, retypedDelimiter: " "))
    }

    // MARK: Undo

    private func record(inserted: String = "Good morning Jerry", caret: Int? = nil) -> LastExpansionRecord {
        LastExpansionRecord(
            snippetID: UUID(),
            snippetTitle: "Good Morning",
            trigger: ":gm",
            typedText: ":gm ",
            insertedText: inserted,
            caretOffset: caret,
            appName: "Mail",
            bundleIdentifier: "com.apple.mail",
            processIdentifier: 42,
            method: .pasteRichText
        )
    }

    @Test("undo is verified only when the inserted text surrounds the caret")
    func undoVerification() {
        let atEnd = record()
        #expect(ExpansionUndoVerifier.canUndo(atEnd, textBeforeCaret: "Hi Good morning Jerry", textAfterCaret: "", selectedLength: 0))
        #expect(!ExpansionUndoVerifier.canUndo(atEnd, textBeforeCaret: "Hi Good morning Jerry!", textAfterCaret: "", selectedLength: 0))
        #expect(!ExpansionUndoVerifier.canUndo(atEnd, textBeforeCaret: "Hi Good morning Jerry", textAfterCaret: "", selectedLength: 2))

        let inside = record(inserted: "Dear ,\nThanks", caret: 5)
        #expect(inside.insertedBeforeCaret == "Dear ")
        #expect(inside.insertedAfterCaret == ",\nThanks")
        #expect(ExpansionUndoVerifier.canUndo(inside, textBeforeCaret: "x Dear ", textAfterCaret: ",\r\nThanks more", selectedLength: 0))
        #expect(!ExpansionUndoVerifier.canUndo(inside, textBeforeCaret: "x Dear ", textAfterCaret: ", Thanks", selectedLength: 0))

        var undone = atEnd
        undone.state = .undone
        #expect(!ExpansionUndoVerifier.canUndo(undone, textBeforeCaret: "Good morning Jerry", textAfterCaret: "", selectedLength: 0))
    }

    @Test("the undone note names what was removed and restored")
    func undoneNote() {
        #expect(record().undoneNote == "Removed “Good morning Jerry” and restored “:gm”.")
        #expect(record(caret: 99).caretOffset == 18)
    }
}

@Suite("Insertion profile status")
struct InsertionProfileStatusTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let profile = AppInsertionProfile(bundleIdentifier: "com.apple.mail", appName: "Mail", method: .pasteRichText)

    private func record(_ outcome: InsertionTelemetryRecord.Outcome, hoursAgo: Double, method: AppInsertionMethod = .pasteRichText) -> InsertionTelemetryRecord {
        InsertionTelemetryRecord(
            date: now.addingTimeInterval(-hoursAgo * 3_600),
            bundleIdentifier: "com.apple.mail",
            appName: "Mail",
            method: method,
            outcome: outcome,
            cause: outcome == .failed ? .pasteIgnored : nil
        )
    }

    @Test("status follows the latest recorded evidence for the app's method")
    func status() {
        #expect(InsertionTelemetry.status(for: profile, records: [], now: now) == .untested)
        #expect(InsertionTelemetry.status(for: profile, records: [record(.succeeded, hoursAgo: 1)], now: now) == .tested)
        let failing = [record(.succeeded, hoursAgo: 5), record(.failed, hoursAgo: 3), record(.failed, hoursAgo: 2)]
        #expect(InsertionTelemetry.status(for: profile, records: failing, now: now) == .failures(2))
        // A newer success clears the failures.
        #expect(InsertionTelemetry.status(for: profile, records: failing + [record(.succeeded, hoursAgo: 1)], now: now) == .tested)
        // Failures with another method don't count.
        #expect(InsertionTelemetry.status(for: profile, records: [record(.failed, hoursAgo: 1, method: .pastePlainText)], now: now) == .untested)
        var stored = profile
        stored.status = .tested
        #expect(InsertionTelemetry.status(for: stored, records: [], now: now) == .tested)
    }

    @Test("a passing test clears an outstanding suggestion")
    func successClearsSuggestion() {
        let failures = [record(.failed, hoursAgo: 3), record(.failed, hoursAgo: 2)]
        var settings = InsertionSettings()
        settings.appProfiles = [profile]

        #expect(InsertionTelemetry.suggestions(records: failures, settings: settings, prefersRichPaste: true, now: now).count == 1)
        #expect(InsertionTelemetry.suggestions(records: failures + [record(.succeeded, hoursAgo: 1)], settings: settings, prefersRichPaste: true, now: now).isEmpty)
    }
}
