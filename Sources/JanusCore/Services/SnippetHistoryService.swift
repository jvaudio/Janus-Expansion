import Foundation

// MARK: - Diff lines

/// One line of a field-level snippet diff, as shown in History's "Compared with current version" well.
public struct SnippetDiffLine: Equatable, Sendable {
    public enum Sign: String, Equatable, Sendable {
        case context
        case added
        case removed
    }

    public var sign: Sign
    public var text: String

    public init(_ sign: Sign, _ text: String) {
        self.sign = sign
        self.text = text
    }
}

/// The names a diff needs to show tags, folders, and triggers the way people see them.
public struct SnippetHistoryContext: Sendable {
    public var defaultPrefix: String
    public var tagNames: [UUID: String]
    public var folderNames: [UUID: String]

    public init(defaultPrefix: String = ";", tagNames: [UUID: String] = [:], folderNames: [UUID: String] = [:]) {
        self.defaultPrefix = defaultPrefix
        self.tagNames = tagNames
        self.folderNames = folderNames
    }

    public init(library: JanusLibrary) {
        self.init(
            defaultPrefix: library.manifest.settings.defaultPrefix,
            tagNames: Dictionary(library.manifest.tags.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }),
            folderNames: Dictionary(library.manifest.folders.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        )
    }
}

// MARK: - Changes

/// The kinds of edits a version can record, used for plain-language summaries.
public struct SnippetChangeSet: OptionSet, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let title = SnippetChangeSet(rawValue: 1 << 0)
    public static let body = SnippetChangeSet(rawValue: 1 << 1)
    public static let triggers = SnippetChangeSet(rawValue: 1 << 2)
    public static let triggerBehavior = SnippetChangeSet(rawValue: 1 << 3)
    public static let tags = SnippetChangeSet(rawValue: 1 << 4)
    public static let folder = SnippetChangeSet(rawValue: 1 << 5)
    public static let assets = SnippetChangeSet(rawValue: 1 << 6)
    public static let appScope = SnippetChangeSet(rawValue: 1 << 7)
    public static let format = SnippetChangeSet(rawValue: 1 << 8)
    public static let action = SnippetChangeSet(rawValue: 1 << 9)
    public static let trust = SnippetChangeSet(rawValue: 1 << 10)
    public static let channel = SnippetChangeSet(rawValue: 1 << 11)
    public static let other = SnippetChangeSet(rawValue: 1 << 12)

    /// Every flag in summary order, with its noun for combined summaries.
    static let ordered: [(SnippetChangeSet, String)] = [
        (.title, "title"),
        (.body, "body text"),
        (.triggers, "triggers"),
        (.triggerBehavior, "trigger behavior"),
        (.tags, "tags"),
        (.folder, "folder"),
        (.assets, "images"),
        (.appScope, "app scope"),
        (.format, "format"),
        (.action, "action"),
        (.trust, "trust"),
        (.channel, "channel"),
        (.other, "details")
    ]
}

/// One snippet's state before and after a library change; `before` is nil for a new snippet.
public struct SnippetChangePair: Sendable {
    public var before: Snippet?
    public var after: Snippet

    public init(before: Snippet?, after: Snippet) {
        self.before = before
        self.after = after
    }
}

/// The snippet-level difference between two library states.
public struct LibrarySnippetChanges: Sendable {
    public var changed: [SnippetChangePair] = []
    public var removed: [Snippet] = []

    public init(changed: [SnippetChangePair] = [], removed: [Snippet] = []) {
        self.changed = changed
        self.removed = removed
    }
}

/// A change to record as a snippet version.
public struct SnippetHistoryChange: Sendable {
    /// The snippet before the change, or nil when it was just created.
    public var before: Snippet?
    public var after: Snippet
    public var date: Date
    public var source: SnippetVersionSource
    public var change: SnippetVersionChange
    /// Overrides the computed summary, for example "Restored from Recently Deleted".
    public var summary: String?
    /// The source of the earliest-version entry recorded when a snippet has no history yet.
    public var baselineSource: SnippetVersionSource

    public init(
        before: Snippet?,
        after: Snippet,
        date: Date = Date(),
        source: SnippetVersionSource = .thisMac,
        change: SnippetVersionChange = .edited,
        summary: String? = nil,
        baselineSource: SnippetVersionSource = .thisMac
    ) {
        self.before = before
        self.after = after
        self.date = date
        self.source = source
        self.change = change
        self.summary = summary
        self.baselineSource = baselineSource
    }
}

/// Snippet version history: change detection, plain-language summaries, field-level diffs,
/// coalescing, pruning, and Recently Deleted retention. Pure and deterministic.
public enum SnippetHistoryService {
    /// Edits to the same snippet closer together than this become one version.
    public static let coalescingInterval: TimeInterval = 60
    /// A coalesced version never spans more than this, so long sessions still leave checkpoints.
    public static let maximumCoalescedSpan: TimeInterval = 600
    /// The summary of the version recorded from a snippet's state before its first tracked edit.
    public static let earliestVersionSummary = "Earliest saved version"
    /// The field labels are padded to this width, like "Triggers ".
    static let labelWidth = 9
    /// The longest body the line diff compares; longer bodies are shown as replaced.
    static let maximumDiffedBodyLines = 2_000

    // MARK: Fingerprints

    /// The snippet without the fields that change on their own: `updatedAt` and an action's last result.
    public static func normalized(_ snippet: Snippet) -> Snippet {
        var copy = snippet
        copy.updatedAt = Date(timeIntervalSinceReferenceDate: 0)
        copy.action?.lastResult = nil
        return copy
    }

    /// Whether two states of a snippet differ in anything a person would call an edit.
    public static func hasMeaningfulChanges(from old: Snippet, to new: Snippet) -> Bool {
        normalized(old) != normalized(new)
    }

    /// The snippets that differ between two library states, found cheaply: when the ids line up
    /// (the usual single edit) it is one pass of equality checks; otherwise a lookup by id.
    /// Changes that only touch `updatedAt` or an action's last result are left out.
    public static func snippetChanges(from old: [Snippet], to new: [Snippet]) -> LibrarySnippetChanges {
        var result = LibrarySnippetChanges()
        if old.count == new.count {
            var aligned = true
            for index in new.indices {
                let before = old[index]
                let after = new[index]
                guard before.id == after.id else {
                    aligned = false
                    break
                }
                if before != after, hasMeaningfulChanges(from: before, to: after) {
                    result.changed.append(SnippetChangePair(before: before, after: after))
                }
            }
            if aligned { return result }
            result.changed.removeAll()
        }

        let oldByID = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<UUID>()
        for after in new where seen.insert(after.id).inserted {
            if let before = oldByID[after.id] {
                if before != after, hasMeaningfulChanges(from: before, to: after) {
                    result.changed.append(SnippetChangePair(before: before, after: after))
                }
            } else {
                result.changed.append(SnippetChangePair(before: nil, after: after))
            }
        }
        result.removed = old.filter { !seen.contains($0.id) }
        return result
    }

    /// What changed between two states of a snippet.
    public static func changes(from old: Snippet, to new: Snippet) -> SnippetChangeSet {
        var changes: SnippetChangeSet = []
        if old.title != new.title { changes.insert(.title) }
        if old.markdown != new.markdown { changes.insert(.body) }
        if old.triggers != new.triggers {
            if old.triggers.map(triggerKey) == new.triggers.map(triggerKey) {
                changes.insert(.triggerBehavior)
            } else {
                changes.insert(.triggers)
            }
        }
        if old.tagIDs != new.tagIDs { changes.insert(.tags) }
        if old.folderID != new.folderID { changes.insert(.folder) }
        if old.assets != new.assets { changes.insert(.assets) }
        if old.appScopes != new.appScopes { changes.insert(.appScope) }
        if old.insertionMode != new.insertionMode { changes.insert(.format) }
        if normalized(old).action != normalized(new).action { changes.insert(.action) }
        if old.trust != new.trust { changes.insert(.trust) }
        if old.channelID != new.channelID { changes.insert(.channel) }
        if changes.isEmpty, hasMeaningfulChanges(from: old, to: new) { changes.insert(.other) }
        return changes
    }

    // MARK: Summaries

    /// A plain-language summary, like "Edited body text", "Added a second trigger", or "Created".
    public static func summary(from old: Snippet?, to new: Snippet) -> String {
        guard let old else { return "Created" }
        let changes = changes(from: old, to: new)
        let flags = SnippetChangeSet.ordered.filter { changes.contains($0.0) }
        guard !flags.isEmpty else { return "No changes" }
        if flags.count == 1 {
            return phrase(for: flags[0].0, old: old, new: new)
        }
        return "Edited " + joinedList(flags.map(\.1))
    }

    private static func phrase(for change: SnippetChangeSet, old: Snippet, new: Snippet) -> String {
        switch change {
        case .title: return "Renamed"
        case .body: return "Edited body text"
        case .triggers: return triggerPhrase(old: old.triggers, new: new.triggers)
        case .triggerBehavior: return "Changed trigger behavior"
        case .tags: return "Changed tags"
        case .folder: return "Changed folder"
        case .assets: return assetPhrase(old: old.assets, new: new.assets)
        case .appScope: return "Changed app scope"
        case .format: return "Changed format"
        case .action: return "Edited the action"
        case .trust: return "Changed trust"
        case .channel: return "Changed channel"
        default: return "Edited details"
        }
    }

    private static func triggerPhrase(old: [SnippetTrigger], new: [SnippetTrigger]) -> String {
        let oldKeys = old.map(triggerKey)
        let newKeys = new.map(triggerKey)
        let added = newKeys.filter { !oldKeys.contains($0) }.count
        let removed = oldKeys.filter { !newKeys.contains($0) }.count
        if removed == 0, added == 1 {
            switch new.count {
            case 2: return "Added a second trigger"
            case 3: return "Added a third trigger"
            default: return "Added a trigger"
            }
        }
        if removed == 0, added > 1 { return "Added \(added) triggers" }
        if added == 0, removed == 1 { return "Removed a trigger" }
        if added == 0, removed > 1 { return "Removed \(removed) triggers" }
        if added == 0, removed == 0 { return "Reordered triggers" }
        if added == 1, removed == 1, old.count == 1, new.count == 1 { return "Changed the trigger" }
        return "Changed triggers"
    }

    private static func assetPhrase(old: [SnippetAsset], new: [SnippetAsset]) -> String {
        let oldIDs = Set(old.map(\.id))
        let newIDs = Set(new.map(\.id))
        let added = newIDs.subtracting(oldIDs).count
        let removed = oldIDs.subtracting(newIDs).count
        if removed == 0, added == 1 { return "Added an image" }
        if removed == 0, added > 1 { return "Added \(added) images" }
        if added == 0, removed == 1 { return "Removed an image" }
        if added == 0, removed > 1 { return "Removed \(removed) images" }
        return "Changed images"
    }

    private static func joinedList(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return "\(items[0]) and \(items[1])"
        default: return items.dropLast().joined(separator: ", ") + ", and " + items[items.count - 1]
        }
    }

    private static func triggerKey(_ trigger: SnippetTrigger) -> String {
        "\(trigger.kind.rawValue)|\(trigger.usesDefaultPrefix)|\(trigger.value)"
    }

    // MARK: Diff lines

    /// Field-level diff lines from `old` (the `−` side) to `new` (the `+` side): Title, Body,
    /// Triggers, and Tags, plus Folder, Images, Scope, Format, and Action when those differ.
    /// Unchanged Body (or, when the body changed, Title) is shown as a context line.
    public static func diffLines(
        from old: Snippet?,
        to new: Snippet,
        context: SnippetHistoryContext,
        maximumBodyLines: Int = 12
    ) -> [SnippetDiffLine] {
        guard let old else {
            var lines = [SnippetDiffLine(.added, label("Title") + new.title)]
            lines += bodyLines(bodyLinesOf(new.markdown), sign: .added, maximum: maximumBodyLines)
            if !new.triggers.isEmpty {
                lines.append(SnippetDiffLine(.added, label("Triggers") + triggersText(new.triggers, context: context, verbose: false)))
            }
            if !new.tagIDs.isEmpty {
                lines.append(SnippetDiffLine(.added, label("Tags") + tagsText(new.tagIDs, context: context)))
            }
            return lines
        }

        var lines: [SnippetDiffLine] = []
        let titleChanged = old.title != new.title
        let bodyChanged = old.markdown != new.markdown

        if titleChanged {
            lines.append(SnippetDiffLine(.removed, label("Title") + old.title))
            lines.append(SnippetDiffLine(.added, label("Title") + new.title))
        } else if bodyChanged {
            lines.append(SnippetDiffLine(.context, label("Title") + new.title))
        }

        if bodyChanged {
            lines += bodyDiff(old: old.markdown, new: new.markdown, maximum: maximumBodyLines)
        } else {
            lines.append(SnippetDiffLine(.context, label("Body") + firstLine(of: new.markdown)))
        }

        if old.triggers != new.triggers {
            var oldText = triggersText(old.triggers, context: context, verbose: false)
            var newText = triggersText(new.triggers, context: context, verbose: false)
            if oldText == newText {
                oldText = triggersText(old.triggers, context: context, verbose: true)
                newText = triggersText(new.triggers, context: context, verbose: true)
            }
            if oldText != newText {
                lines.append(SnippetDiffLine(.removed, label("Triggers") + oldText))
                lines.append(SnippetDiffLine(.added, label("Triggers") + newText))
            }
        }

        let oldTags = tagsText(old.tagIDs, context: context)
        let newTags = tagsText(new.tagIDs, context: context)
        if oldTags != newTags {
            lines.append(SnippetDiffLine(.removed, label("Tags") + oldTags))
            lines.append(SnippetDiffLine(.added, label("Tags") + newTags))
        }

        appendPair(&lines, "Folder", folderText(old.folderID, context: context), folderText(new.folderID, context: context))
        appendPair(&lines, "Images", assetsText(old.assets), assetsText(new.assets))
        appendPair(&lines, "Scope", scopeText(old.appScopes), scopeText(new.appScopes))
        appendPair(&lines, "Format", formatText(old.insertionMode), formatText(new.insertionMode))
        let (oldAction, newAction) = actionTexts(old.action, new.action)
        appendPair(&lines, "Action", oldAction, newAction)
        return lines
    }

    private static func appendPair(_ lines: inout [SnippetDiffLine], _ name: String, _ old: String, _ new: String) {
        guard old != new else { return }
        lines.append(SnippetDiffLine(.removed, label(name) + old))
        lines.append(SnippetDiffLine(.added, label(name) + new))
    }

    static func label(_ name: String) -> String {
        name.count >= labelWidth ? name + " " : name.padding(toLength: labelWidth, withPad: " ", startingAt: 0)
    }

    private static var continuation: String {
        String(repeating: " ", count: labelWidth)
    }

    private static func bodyLinesOf(_ markdown: String) -> [String] {
        markdown.components(separatedBy: "\n").map { $0.replacingOccurrences(of: "\r", with: "") }
    }

    /// The first non-empty line of a body, for context lines.
    public static func firstLine(of markdown: String) -> String {
        bodyLinesOf(markdown).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
    }

    private static func bodyLines(_ lines: [String], sign: SnippetDiffLine.Sign, maximum: Int) -> [SnippetDiffLine] {
        var result: [SnippetDiffLine] = []
        for (index, line) in lines.prefix(maximum).enumerated() {
            result.append(SnippetDiffLine(sign, (index == 0 ? label("Body") : continuation) + line))
        }
        if lines.count > maximum {
            result.append(SnippetDiffLine(.context, continuation + moreLinesText(lines.count - maximum)))
        }
        return result
    }

    private static func moreLinesText(_ count: Int) -> String {
        count == 1 ? "… 1 more line" : "… \(count) more lines"
    }

    /// A line-level diff of two bodies: changed lines with one line of context around each change.
    private static func bodyDiff(old: String, new: String, maximum: Int) -> [SnippetDiffLine] {
        let oldLines = bodyLinesOf(old)
        let newLines = bodyLinesOf(new)
        guard oldLines.count <= maximumDiffedBodyLines, newLines.count <= maximumDiffedBodyLines else {
            return bodyLines(oldLines, sign: .removed, maximum: maximum / 2) + bodyLines(newLines, sign: .added, maximum: maximum / 2)
        }

        let operations = lineOperations(old: oldLines, new: newLines)
        // Keep changes plus one line of context on each side; collapse the rest into "…".
        var keep = [Bool](repeating: false, count: operations.count)
        for (index, operation) in operations.enumerated() where operation.sign != .context {
            for neighbor in max(0, index - 1)...min(operations.count - 1, index + 1) {
                keep[neighbor] = true
            }
        }

        var result: [SnippetDiffLine] = []
        var emitted = 0
        var skipped = false
        var remainingChanges = 0
        for (index, operation) in operations.enumerated() {
            guard keep[index] else {
                skipped = true
                continue
            }
            if emitted >= maximum {
                if operation.sign != .context { remainingChanges += 1 }
                continue
            }
            if skipped, !result.isEmpty {
                result.append(SnippetDiffLine(.context, continuation + "…"))
            }
            skipped = false
            // "Body" labels the first line, and also the first added line when the diff opens
            // with a removal, so a one-line replacement reads "− Body old / + Body new".
            let labelsLine = result.isEmpty
                || (operation.sign == .added && result.first?.sign == .removed && !result.contains { $0.sign == .added })
            result.append(SnippetDiffLine(operation.sign, (labelsLine ? label("Body") : continuation) + operation.text))
            emitted += 1
        }
        if remainingChanges > 0 {
            let noun = remainingChanges == 1 ? "1 more changed line" : "\(remainingChanges) more changed lines"
            result.append(SnippetDiffLine(.context, continuation + "… " + noun))
        }
        return result
    }

    private static func lineOperations(old: [String], new: [String]) -> [SnippetDiffLine] {
        // Trim the common prefix and suffix, then run an LCS over the middle.
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix,
              old[old.count - 1 - suffix] == new[new.count - 1 - suffix] {
            suffix += 1
        }
        let oldMiddle = Array(old[prefix..<(old.count - suffix)])
        let newMiddle = Array(new[prefix..<(new.count - suffix)])

        var operations = old.prefix(prefix).map { SnippetDiffLine(.context, $0) }
        let n = oldMiddle.count
        let m = newMiddle.count
        if n == 0 || m == 0 {
            operations += oldMiddle.map { SnippetDiffLine(.removed, $0) }
            operations += newMiddle.map { SnippetDiffLine(.added, $0) }
        } else {
            var table = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    table[i][j] = oldMiddle[i] == newMiddle[j]
                        ? table[i + 1][j + 1] + 1
                        : max(table[i + 1][j], table[i][j + 1])
                }
            }
            var i = 0
            var j = 0
            while i < n, j < m {
                if oldMiddle[i] == newMiddle[j] {
                    operations.append(SnippetDiffLine(.context, oldMiddle[i]))
                    i += 1
                    j += 1
                } else if table[i + 1][j] >= table[i][j + 1] {
                    operations.append(SnippetDiffLine(.removed, oldMiddle[i]))
                    i += 1
                } else {
                    operations.append(SnippetDiffLine(.added, newMiddle[j]))
                    j += 1
                }
            }
            while i < n {
                operations.append(SnippetDiffLine(.removed, oldMiddle[i]))
                i += 1
            }
            while j < m {
                operations.append(SnippetDiffLine(.added, newMiddle[j]))
                j += 1
            }
        }
        operations += old.suffix(suffix).map { SnippetDiffLine(.context, $0) }
        return operations
    }

    // MARK: Field text

    /// Triggers as typed, for example ":gm, :gm2".
    public static func triggersText(_ triggers: [SnippetTrigger], context: SnippetHistoryContext, verbose: Bool) -> String {
        guard !triggers.isEmpty else { return "none" }
        return triggers.map { trigger in
            let effective = CompiledSnippetMatcher.effectiveTrigger(trigger, defaultPrefix: context.defaultPrefix)
            guard verbose else { return effective }
            var details: [String] = []
            if let mode = trigger.expandMode {
                details.append(mode == .immediately ? "immediately" : "after delimiter")
            }
            if let caseMode = trigger.caseMode {
                details.append("\(caseMode.rawValue) case")
            }
            if let keep = trigger.keepDelimiter {
                details.append(keep ? "keeps delimiter" : "drops delimiter")
            }
            if trigger.wordBoundary { details.append("whole word") }
            if !trigger.allowsLiteralBypass { details.append("no bypass") }
            return details.isEmpty ? effective : "\(effective) (\(details.joined(separator: ", ")))"
        }
        .joined(separator: ", ")
    }

    private static func tagsText(_ tagIDs: [UUID], context: SnippetHistoryContext) -> String {
        let names = tagIDs.map { context.tagNames[$0] ?? "Removed tag" }
        return names.isEmpty ? "none" : names.joined(separator: ", ")
    }

    private static func folderText(_ folderID: UUID?, context: SnippetHistoryContext) -> String {
        guard let folderID else { return "none" }
        return context.folderNames[folderID] ?? "Removed folder"
    }

    private static func assetsText(_ assets: [SnippetAsset]) -> String {
        guard !assets.isEmpty else { return "none" }
        return assets.map(\.originalFilename).joined(separator: ", ")
    }

    private static func scopeText(_ scopes: [AppScopeRule]) -> String {
        let enabled = scopes.filter(\.isEnabled)
        guard !enabled.isEmpty else { return "All apps" }
        return enabled.map { $0.bundleIdentifier ?? $0.processNameRegex ?? $0.windowTitleRegex ?? "Rule" }
            .joined(separator: ", ")
    }

    private static func formatText(_ mode: InsertionMode) -> String {
        switch mode {
        case .plainText: "Plain"
        case .markdown: "Markdown"
        case .richText: "Rich"
        case .action: "Action"
        }
    }

    /// The action on each side, down to the first source line that differs.
    private static func actionTexts(_ old: ActionDefinition?, _ new: ActionDefinition?) -> (String, String) {
        var old = old
        var new = new
        old?.lastResult = nil
        new?.lastResult = nil
        guard old != new else { return ("", "") }
        guard let old, let new else {
            return (old.map(actionHeadline) ?? "none", new.map(actionHeadline) ?? "none")
        }
        let oldHeadline = actionHeadline(old)
        let newHeadline = actionHeadline(new)
        guard oldHeadline == newHeadline else { return (oldHeadline, newHeadline) }
        let oldLines = old.source.components(separatedBy: "\n")
        let newLines = new.source.components(separatedBy: "\n")
        let index = zip(oldLines, newLines).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(oldLines.count, newLines.count)
        let oldLine = index < oldLines.count ? oldLines[index] : "(no line)"
        let newLine = index < newLines.count ? newLines[index] : "(no line)"
        guard oldLine != newLine else { return ("\(old.kind.rawValue) · settings", "\(new.kind.rawValue) · settings changed") }
        return ("line \(index + 1): \(oldLine)", "line \(index + 1): \(newLine)")
    }

    private static func actionHeadline(_ action: ActionDefinition) -> String {
        let firstSourceLine = action.source.components(separatedBy: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        return "\(action.kind.rawValue) · \(firstSourceLine)"
    }

    // MARK: Recording

    /// Records `change` into `versions` (newest first) and returns the version it wrote, or nil
    /// when nothing needed recording.
    ///
    /// - When the snippet has no history yet and `change.before` exists, its prior state is kept
    ///   as the "Earliest saved version" so the first edit can be undone.
    /// - When `coalescedVersionID` names the newest version, the change updates that version
    ///   instead of adding one. If the edits cancelled out, that version is dropped.
    /// - A change identical to the newest version is skipped, unless it is an explicit restore.
    /// - Versions beyond `limit` (nil = unlimited) are pruned, oldest first.
    @discardableResult
    public static func record(
        _ change: SnippetHistoryChange,
        into versions: inout [SnippetVersion],
        coalescingWith coalescedVersionID: UUID? = nil,
        limit: Int?
    ) -> SnippetVersion? {
        let snippetID = change.after.id

        if let coalescedVersionID, let latest = versions.first, latest.id == coalescedVersionID {
            let previous = versions.count > 1 ? versions[1].snapshot : nil
            if latest.change != .created, let previous, !hasMeaningfulChanges(from: previous, to: change.after) {
                versions.removeFirst()
                return nil
            }
            var updated = latest
            updated.snapshot = change.after
            updated.date = max(latest.date, change.date)
            if latest.change != .created {
                updated.summary = change.summary ?? summary(from: previous ?? change.before, to: change.after)
            }
            versions[0] = updated
            return updated
        }

        if versions.isEmpty, let before = change.before, hasMeaningfulChanges(from: before, to: change.after) {
            versions.append(SnippetVersion(
                snippetID: snippetID,
                date: min(before.updatedAt, change.date),
                source: change.baselineSource,
                change: .edited,
                summary: earliestVersionSummary,
                snapshot: before
            ))
        }

        // An unchanged snapshot adds nothing, except that an explicit restore is always noted.
        if change.change != .restored, let latest = versions.first, !hasMeaningfulChanges(from: latest.snapshot, to: change.after) {
            return nil
        }

        let summary = change.summary ?? summary(from: change.change == .created ? nil : (versions.first?.snapshot ?? change.before), to: change.after)
        let version = SnippetVersion(
            snippetID: snippetID,
            date: change.date,
            source: change.source,
            change: change.change,
            summary: summary,
            snapshot: change.after
        )
        versions.insert(version, at: 0)
        prune(&versions, limit: limit)
        return version
    }

    /// Keeps the newest `limit` versions (nil = unlimited).
    public static func prune(_ versions: inout [SnippetVersion], limit: Int?) {
        guard let limit, limit > 0, versions.count > limit else { return }
        versions.removeLast(versions.count - limit)
    }

    /// Whether a new burst of local edits may update the newest version instead of adding one.
    public static func canCoalesce(
        latest: SnippetVersion,
        sessionStartedAt: Date,
        editStartedAt: Date,
        editEndedAt: Date
    ) -> Bool {
        guard latest.source == .thisMac, latest.change == .edited || latest.change == .created else { return false }
        return editStartedAt.timeIntervalSince(latest.date) < coalescingInterval
            && editEndedAt.timeIntervalSince(sessionStartedAt) < maximumCoalescedSpan
    }

    // MARK: Sources

    /// The app a package-provenance snippet came from, for "Imported from Espanso".
    public static func importSourceName(for provenance: PackageProvenance, packages: [PackageRecord]) -> String {
        let package = packages.first { $0.id == provenance.packageID }
        let haystack = ([provenance.packageName, package?.name, package?.title] + (package?.tags ?? []))
            .compactMap { $0?.lowercased() }
            .joined(separator: " ")
        let knownSources = ["TextExpander", "Alfred", "Raycast", "Typinator", "aText", "Keyboard Maestro", "Espanso"]
        return knownSources.first { haystack.contains($0.lowercased()) } ?? "Espanso"
    }

    /// Where a snippet lives, for "from Personal": its folder, else its channel.
    public static func originName(for snippet: Snippet, in library: JanusLibrary) -> String? {
        if let folderID = snippet.folderID, let folder = library.manifest.folders.first(where: { $0.id == folderID }) {
            return folder.name
        }
        let channelID = LibraryChannelService.channelID(for: snippet)
        return library.manifest.channels.first { $0.id == channelID }?.name
    }

    // MARK: Recently Deleted

    /// Snippets past `retentionDays` in Recently Deleted (nil = kept until deleted by hand).
    public static func expiredDeletedSnippets(_ deleted: [DeletedSnippet], retentionDays: Int?, now: Date) -> [DeletedSnippet] {
        guard let retentionDays else { return [] }
        let retention = TimeInterval(retentionDays) * 86_400
        return deleted.filter { now.timeIntervalSince($0.deletedAt) >= retention }
    }

    /// Whole days until a deleted snippet is purged (rounded up), or nil when it never is.
    public static func daysLeft(for item: DeletedSnippet, retentionDays: Int?, now: Date) -> Int? {
        guard let retentionDays else { return nil }
        let remaining = item.deletedAt.addingTimeInterval(TimeInterval(retentionDays) * 86_400).timeIntervalSince(now)
        return max(0, Int((remaining / 86_400).rounded(.up)))
    }
}

// MARK: - Restoring

/// Restores deleted snippets and versions. Action grants are never restored: any grant for the
/// snippet is removed, and a restored action goes back to review so it must be trusted again.
public enum SnippetRestoreService {
    public static func isAction(_ snippet: Snippet) -> Bool {
        snippet.insertionMode == .action || snippet.action != nil
    }

    /// Removes the snippet's grants and sends a restored action back to review.
    public static func applyGrantRule(to snippet: inout Snippet, grants: inout [ActionPermissionGrant]) {
        grants.removeAll { $0.snippetID == snippet.id }
        if isAction(snippet), snippet.trust != .disabled {
            snippet.trust = .packageReviewRequired
        }
    }

    /// Puts a deleted snippet back, under its own id when that is still free.
    @discardableResult
    public static func restoreDeleted(_ item: DeletedSnippet, into library: inout JanusLibrary, now: Date = Date()) -> Snippet {
        var snippet = item.snippet
        if library.snippets.contains(where: { $0.id == snippet.id }) {
            snippet.id = UUID()
        }
        sanitizeReferences(&snippet, in: library, fallback: nil)
        snippet.action?.lastResult = nil
        snippet.updatedAt = now
        applyGrantRule(to: &snippet, grants: &library.manifest.actionPermissionGrants)
        library.snippets.append(snippet)
        return snippet
    }

    /// Restores a version's content, fields, assets, tags, triggers, and folder, keeping the
    /// snippet's id, channel, and provenance. A snippet that no longer exists is added back.
    @discardableResult
    public static func restoreVersion(_ version: SnippetVersion, into library: inout JanusLibrary, now: Date = Date()) -> Snippet {
        guard let index = library.snippets.firstIndex(where: { $0.id == version.snippetID }) else {
            var snapshot = version.snapshot
            snapshot.id = version.snippetID
            return restoreDeleted(DeletedSnippet(snippet: snapshot, deletedAt: now), into: &library, now: now)
        }

        let current = library.snippets[index]
        let snapshot = version.snapshot
        var restored = current
        restored.title = snapshot.title
        restored.markdown = snapshot.markdown
        restored.triggers = snapshot.triggers
        restored.tagIDs = snapshot.tagIDs
        restored.assets = snapshot.assets
        restored.folderID = snapshot.folderID
        restored.appScopes = snapshot.appScopes
        restored.insertionMode = snapshot.insertionMode
        restored.action = snapshot.action
        restored.action?.lastResult = nil
        sanitizeReferences(&restored, in: library, fallback: current)
        restored.updatedAt = now
        applyGrantRule(to: &restored, grants: &library.manifest.actionPermissionGrants)
        library.snippets[index] = restored
        return restored
    }

    /// Drops references to folders, tags, and channels that no longer exist.
    static func sanitizeReferences(_ snippet: inout Snippet, in library: JanusLibrary, fallback: Snippet?) {
        let folderIDs = Set(library.manifest.folders.map(\.id))
        if let folderID = snippet.folderID, !folderIDs.contains(folderID) {
            snippet.folderID = fallback?.folderID.flatMap { folderIDs.contains($0) ? $0 : nil }
        }
        let tagIDs = Set(library.manifest.tags.map(\.id))
        snippet.tagIDs = snippet.tagIDs.filter { tagIDs.contains($0) }
        if let channelID = snippet.channelID, !library.manifest.channels.contains(where: { $0.id == channelID }) {
            snippet.channelID = fallback?.channelID
        }
    }
}
