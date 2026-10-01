import Foundation

// MARK: - Telemetry (C7)

/// Why an insertion failed. Only causes Janus observed are recorded.
public enum InsertionFailureCause: String, Codable, CaseIterable, Sendable {
    /// Secure event input was on when Janus pasted, and the field did not change.
    case secureInput
    /// The field did not change after the paste shortcut.
    case pasteIgnored
    /// The field did not change after Janus typed the characters.
    case typingIgnored

    /// The cause as Expansion Diagnostics words it after "Recorded cause: ".
    public var recordedCause: String {
        switch self {
        case .secureInput: "secure input was active"
        case .pasteIgnored: "the app didn’t accept the pasted text"
        case .typingIgnored: "the app didn’t accept typed characters"
        }
    }

    /// Paste failures that typing characters works around.
    public var suggestsTypingCharacters: Bool {
        self == .secureInput || self == .pasteIgnored
    }
}

public enum InsertionTelemetrySource: String, Codable, Sendable {
    case expansion
    case compatibilityTest
}

/// One observed insertion result for an app, kept locally on this Mac.
public struct InsertionTelemetryRecord: Codable, Equatable, Identifiable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        case succeeded
        case failed
    }

    public var id: UUID
    public var date: Date
    public var bundleIdentifier: String
    public var appName: String
    public var method: AppInsertionMethod
    public var outcome: Outcome
    public var cause: InsertionFailureCause?
    public var source: InsertionTelemetrySource

    public init(
        id: UUID = UUID(),
        date: Date = Date(),
        bundleIdentifier: String,
        appName: String,
        method: AppInsertionMethod,
        outcome: Outcome,
        cause: InsertionFailureCause? = nil,
        source: InsertionTelemetrySource = .expansion
    ) {
        self.id = id
        self.date = date
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.method = method
        self.outcome = outcome
        self.cause = cause
        self.source = source
    }
}

/// A one-click fix Expansion Diagnostics offers, built only from recorded failures.
public struct InsertionFixSuggestion: Equatable, Identifiable, Sendable {
    public var bundleIdentifier: String
    public var appName: String
    /// Failures with the app's current method in the last seven days.
    public var failureCount: Int
    /// The most recent recorded cause.
    public var cause: InsertionFailureCause
    public var currentMethod: AppInsertionMethod
    public var suggestedMethod: AppInsertionMethod
    /// True when typing characters has a recorded success in this app.
    public var suggestedMethodVerified: Bool

    public var id: String { bundleIdentifier.lowercased() }

    /// "1Password rejected paste 3 times this week".
    public var title: String {
        let times = failureCount == 1 ? "once" : "\(failureCount) times"
        return "\(appName) rejected paste \(times) this week"
    }

    /// "Recorded cause: secure input was active. Typing characters instead of pasting works in this app."
    public var detail: String {
        let fix = suggestedMethodVerified
            ? "Typing characters instead of pasting works in this app."
            : "Typing characters instead of pasting may work in this app."
        return "Recorded cause: \(cause.recordedCause). \(fix)"
    }
}

public enum InsertionTelemetry {
    public static let retentionInterval: TimeInterval = 30 * 24 * 60 * 60
    public static let maximumRecordCount = 400
    public static let suggestionWindow: TimeInterval = 7 * 24 * 60 * 60

    /// Records kept after dropping old ones: at most 30 days and 400 records.
    public static func pruned(_ records: [InsertionTelemetryRecord], now: Date = Date()) -> [InsertionTelemetryRecord] {
        let cutoff = now.addingTimeInterval(-retentionInterval)
        let recent = records.filter { $0.date >= cutoff && $0.date <= now.addingTimeInterval(60) }
        return Array(recent.sorted { $0.date < $1.date }.suffix(maximumRecordCount))
    }

    /// The method Janus uses for an app: its profile's method, otherwise paste.
    public static func currentMethod(
        for bundleIdentifier: String,
        settings: InsertionSettings,
        prefersRichPaste: Bool
    ) -> AppInsertionMethod {
        settings.appProfile(for: bundleIdentifier)?.method
            ?? (prefersRichPaste ? .pasteRichText : .pastePlainText)
    }

    /// Failures in the last seven days for an app, optionally only with `method`.
    public static func recentFailures(
        in records: [InsertionTelemetryRecord],
        bundleIdentifier: String,
        method: AppInsertionMethod? = nil,
        now: Date = Date()
    ) -> [InsertionTelemetryRecord] {
        let cutoff = now.addingTimeInterval(-suggestionWindow)
        return records.filter {
            $0.outcome == .failed
                && $0.date >= cutoff
                && $0.bundleIdentifier.caseInsensitiveCompare(bundleIdentifier) == .orderedSame
                && (method == nil || $0.method == method)
        }
    }

    /// Failures in the last seven days with `method` that came after its most recent success,
    /// so a passing compatibility test clears older failures.
    public static func outstandingFailures(
        in records: [InsertionTelemetryRecord],
        bundleIdentifier: String,
        method: AppInsertionMethod,
        now: Date = Date()
    ) -> [InsertionTelemetryRecord] {
        let lastSuccess = records
            .filter {
                $0.outcome == .succeeded
                    && $0.method == method
                    && $0.bundleIdentifier.caseInsensitiveCompare(bundleIdentifier) == .orderedSame
            }
            .map(\.date)
            .max()
        return recentFailures(in: records, bundleIdentifier: bundleIdentifier, method: method, now: now)
            .filter { failure in lastSuccess.map { failure.date > $0 } ?? true }
    }

    /// The status Settings → Insertion shows for an app: outstanding failures from telemetry,
    /// Tested after a recorded success, otherwise the profile's stored status.
    public static func status(
        for profile: AppInsertionProfile,
        records: [InsertionTelemetryRecord],
        now: Date = Date()
    ) -> AppInsertionTestStatus {
        let failures = outstandingFailures(
            in: records,
            bundleIdentifier: profile.bundleIdentifier,
            method: profile.method,
            now: now
        )
        if !failures.isEmpty {
            return .failures(failures.count)
        }
        let succeeded = records.contains {
            $0.outcome == .succeeded
                && $0.method == profile.method
                && $0.bundleIdentifier.caseInsensitiveCompare(profile.bundleIdentifier) == .orderedSame
        }
        if succeeded {
            return .tested
        }
        if case .failures = profile.status {
            // Failures older than the telemetry window no longer count.
            return .untested
        }
        return profile.status
    }

    /// True when typing characters has a recorded success in the app.
    public static func typingVerified(in records: [InsertionTelemetryRecord], bundleIdentifier: String) -> Bool {
        records.contains {
            $0.outcome == .succeeded
                && $0.method == .typeCharacters
                && $0.bundleIdentifier.caseInsensitiveCompare(bundleIdentifier) == .orderedSame
        }
    }

    /// One suggestion per app whose current paste method failed this week with a cause that
    /// typing characters works around. Secure input suggests a fix after one failure; an
    /// ignored paste after two, so a single slow app doesn't trigger it.
    public static func suggestions(
        records: [InsertionTelemetryRecord],
        settings: InsertionSettings,
        prefersRichPaste: Bool,
        now: Date = Date()
    ) -> [InsertionFixSuggestion] {
        let cutoff = now.addingTimeInterval(-suggestionWindow)
        var byApp: [String: [InsertionTelemetryRecord]] = [:]
        for record in records where record.outcome == .failed && record.date >= cutoff {
            byApp[record.bundleIdentifier.lowercased(), default: []].append(record)
        }

        var suggestions: [InsertionFixSuggestion] = []
        for (_, appRecords) in byApp {
            guard let latest = appRecords.max(by: { $0.date < $1.date }) else { continue }
            let method = currentMethod(for: latest.bundleIdentifier, settings: settings, prefersRichPaste: prefersRichPaste)
            guard method != .typeCharacters else { continue }
            let failures = outstandingFailures(
                in: records,
                bundleIdentifier: latest.bundleIdentifier,
                method: method,
                now: now
            )
            .filter { $0.cause?.suggestsTypingCharacters == true }
            guard let newest = failures.max(by: { $0.date < $1.date }), let cause = newest.cause else { continue }
            let threshold = cause == .secureInput ? 1 : 2
            guard failures.count >= threshold else { continue }
            suggestions.append(InsertionFixSuggestion(
                bundleIdentifier: newest.bundleIdentifier,
                appName: settings.appProfile(for: newest.bundleIdentifier)?.appName ?? newest.appName,
                failureCount: failures.count,
                cause: cause,
                currentMethod: method,
                suggestedMethod: .typeCharacters,
                suggestedMethodVerified: typingVerified(in: records, bundleIdentifier: newest.bundleIdentifier)
            ))
        }
        return suggestions.sorted {
            if $0.failureCount != $1.failureCount { return $0.failureCount > $1.failureCount }
            return $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending
        }
    }
}

// MARK: - Paste verification

public enum PasteVerification {
    /// True when the focused field is exactly as it was before the paste: nothing, or only the
    /// retyped delimiter, arrived. `caretLocation` is the UTF-16 caret offset before pasting.
    public static func fieldUnchanged(
        before: String,
        after: String,
        caretLocation: Int,
        retypedDelimiter: String?
    ) -> Bool {
        if before == after {
            return true
        }
        guard let retypedDelimiter, !retypedDelimiter.isEmpty else { return false }
        let nsBefore = before as NSString
        guard caretLocation >= 0, caretLocation <= nsBefore.length else { return false }
        let withDelimiter = nsBefore.replacingCharacters(
            in: NSRange(location: caretLocation, length: 0),
            with: retypedDelimiter
        )
        return InsertionTextTransform.normalizedLineBreaks(withDelimiter)
            == InsertionTextTransform.normalizedLineBreaks(after)
    }
}

// MARK: - Last expansion and undo

/// The most recent typed-trigger expansion, kept in memory so it can be undone.
public struct LastExpansionRecord: Equatable, Identifiable, Sendable {
    public enum State: Equatable, Sendable {
        case inserted
        case undone
    }

    public var id: UUID
    public var date: Date
    public var snippetID: UUID
    public var snippetTitle: String
    /// The trigger as typed, for example `:gm`.
    public var trigger: String
    /// Everything that was removed before inserting: the trigger and its delimiter.
    public var typedText: String
    /// Everything that was inserted, including a retyped delimiter.
    public var insertedText: String
    /// Where the caret was left, in characters from the start of `insertedText`.
    public var caretOffset: Int
    public var appName: String
    public var bundleIdentifier: String?
    public var processIdentifier: Int32
    public var method: AppInsertionMethod
    public var state: State

    public init(
        id: UUID = UUID(),
        date: Date = Date(),
        snippetID: UUID,
        snippetTitle: String,
        trigger: String,
        typedText: String,
        insertedText: String,
        caretOffset: Int? = nil,
        appName: String,
        bundleIdentifier: String?,
        processIdentifier: Int32,
        method: AppInsertionMethod,
        state: State = .inserted
    ) {
        self.id = id
        self.date = date
        self.snippetID = snippetID
        self.snippetTitle = snippetTitle
        self.trigger = trigger
        self.typedText = typedText
        self.insertedText = insertedText
        self.caretOffset = min(max(0, caretOffset ?? insertedText.count), insertedText.count)
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.processIdentifier = processIdentifier
        self.method = method
        self.state = state
    }

    /// Inserted text before the caret, which undo removes with Delete.
    public var insertedBeforeCaret: String {
        String(insertedText.prefix(caretOffset))
    }

    /// Inserted text after the caret, which undo removes with Forward Delete.
    public var insertedAfterCaret: String {
        String(insertedText.dropFirst(caretOffset))
    }

    /// "Removed “Good morning Jerry” and restored “:gm”."
    public var undoneNote: String {
        let removed = insertedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let shortened = removed.count > 60 ? String(removed.prefix(59)) + "…" : removed
        let singleLine = shortened.replacingOccurrences(of: "\n", with: " ")
        return "Removed “\(singleLine)” and restored “\(trigger)”."
    }
}

public enum ExpansionUndoVerifier {
    /// True only when the inserted text sits exactly around the caret with nothing selected,
    /// so removing it can't delete anything else.
    public static func canUndo(
        _ record: LastExpansionRecord,
        textBeforeCaret: String,
        textAfterCaret: String,
        selectedLength: Int
    ) -> Bool {
        guard record.state == .inserted, selectedLength == 0, !record.insertedText.isEmpty else { return false }
        let before = InsertionTextTransform.normalizedLineBreaks(textBeforeCaret)
        let after = InsertionTextTransform.normalizedLineBreaks(textAfterCaret)
        let insertedBefore = InsertionTextTransform.normalizedLineBreaks(record.insertedBeforeCaret)
        let insertedAfter = InsertionTextTransform.normalizedLineBreaks(record.insertedAfterCaret)
        return before.hasSuffix(insertedBefore) && after.hasPrefix(insertedAfter)
    }
}

public extension AppInsertionMethod {
    /// The delay a new profile starts with: the paste settle delay, or the per-character delay.
    var defaultDelayMilliseconds: Int {
        self == .typeCharacters ? 5 : 40
    }

    /// "40 ms", or "5 ms / char" when typing characters.
    func delayLabel(milliseconds: Int) -> String {
        self == .typeCharacters ? "\(milliseconds) ms / char" : "\(milliseconds) ms"
    }
}
