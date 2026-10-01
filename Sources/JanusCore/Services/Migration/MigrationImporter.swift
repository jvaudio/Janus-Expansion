import Compression
import Foundation

public enum MigrationImportError: LocalizedError, Equatable, Sendable {
    case unreadable(String)
    case tooLarge
    case unsupportedFormat(String)
    case empty

    public var errorDescription: String? {
        switch self {
        case let .unreadable(name): "Janus couldn’t read \(name)."
        case .tooLarge: "This export is larger than 20 MB. Split it into smaller files and import them one at a time."
        case let .unsupportedFormat(message): message
        case .empty: "No snippets were found in this file."
        }
    }
}

/// Reads snippet exports from other apps into a compatibility report. Imported text is data:
/// scripts are never run, nothing is granted, and the library is untouched until you commit.
///
/// Formats read:
/// - TextExpander: `.textexpander` XML/binary property lists (`snippetsTE2` or `snippets`, with
///   `groupsTE2`/`groupInfo` for groups) and its header-less CSV export
///   (abbreviation, content, label).
/// - Alfred: `.alfredsnippets` zip archives of `alfredsnippet` JSON files (with the collection's
///   keyword prefix and suffix from `info.plist`), or a single snippet JSON file.
/// - Raycast: the JSON array Raycast exports (`name`, `text`, `keyword`).
/// - CSV/TSV: a header row (title, trigger, body, tags, folder, html, and common aliases) or,
///   without one, abbreviation, content, and label columns.
/// - aText and Typinator: their CSV/TSV text exports, and property lists when a file happens to
///   be one. Their native `.atext` and `.tyset` archives are not readable.
public enum MigrationImporter {
    public static let maximumFileSize = 20 * 1_024 * 1_024

    public static func report(
        source: MigrationSource,
        contentsOf url: URL,
        defaultPrefix: String = ":"
    ) throws -> MigrationReport {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        if let size = attributes?[.size] as? Int, size > maximumFileSize {
            throw MigrationImportError.tooLarge
        }
        guard let data = try? Data(contentsOf: url) else {
            throw MigrationImportError.unreadable(url.lastPathComponent)
        }
        return try report(source: source, data: data, fileName: url.lastPathComponent, defaultPrefix: defaultPrefix)
    }

    public static func report(
        source: MigrationSource,
        data: Data,
        fileName: String,
        defaultPrefix: String = ":"
    ) throws -> MigrationReport {
        guard data.count <= maximumFileSize else { throw MigrationImportError.tooLarge }
        let baseName = (fileName as NSString).deletingPathExtension
        let fileExtension = (fileName as NSString).pathExtension.lowercased()
        let context = ImportContext(source: source, fileName: fileName, baseName: baseName, defaultPrefix: defaultPrefix)

        let report: MigrationReport
        switch source {
        case .espanso:
            throw MigrationImportError.unsupportedFormat("Use the Espanso importer for Espanso files.")
        case .textExpander:
            if let plist = propertyList(data) {
                report = try textExpander(plist, context: context)
            } else {
                report = try csv(data, context: context)
            }
        case .alfred:
            if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
                report = try alfred(zip: data, context: context)
            } else {
                report = try alfred(json: data, context: context)
            }
        case .raycast:
            report = try raycast(data, context: context)
        case .csv:
            report = try csv(data, context: context)
        case .aText, .typinator:
            if let plist = propertyList(data) {
                report = try genericPropertyList(plist, context: context)
            } else if fileExtension == "atext" || fileExtension == "tyset" || !isText(data) {
                throw MigrationImportError.unsupportedFormat(source == .aText
                    ? "Janus can’t read aText’s own .atext files. In aText, export your snippets as CSV, then choose that file."
                    : "Janus can’t read this Typinator set. In Typinator, export the set as a text or CSV file, then choose that file.")
            } else {
                report = try csv(data, context: context)
            }
        }

        guard !report.items.isEmpty else { throw MigrationImportError.empty }
        return report
    }

    // MARK: Context

    struct ImportContext {
        var source: MigrationSource
        var fileName: String
        var baseName: String
        var defaultPrefix: String
    }

    struct RawSnippet {
        var title: String?
        var abbreviation: String?
        var body: String
        var groupName: String?
        var tagNames: [String] = []
        var scriptKind: ScriptKind?
        var isRichText = false
        var html: String?
    }

    enum ScriptKind {
        case appleScript
        case shell
        case javaScript
        case other

        var label: String {
            switch self {
            case .appleScript: "AppleScript"
            case .shell: "Shell script"
            case .javaScript: "JavaScript"
            case .other: "Script"
            }
        }

        var actionKind: ActionKind {
            switch self {
            case .appleScript: .script
            case .shell: .shell
            case .javaScript: .javaScript
            case .other: .script
            }
        }
    }

    // MARK: TextExpander

    private static func textExpander(_ plist: Any, context: ImportContext) throws -> MigrationReport {
        var groupBySnippetID: [String: String] = [:]
        var snippetDictionaries: [[String: Any]] = []
        var fileGroupName: String?

        if let root = plist as? [String: Any] {
            snippetDictionaries = (root["snippetsTE2"] as? [[String: Any]]) ?? (root["snippets"] as? [[String: Any]]) ?? []
            if let info = root["groupInfo"] as? [String: Any] {
                fileGroupName = (info["groupName"] as? String) ?? (info["name"] as? String)
            }
            for group in (root["groupsTE2"] as? [[String: Any]]) ?? (root["groups"] as? [[String: Any]]) ?? [] {
                guard let name = (group["name"] as? String) ?? (group["groupName"] as? String) else { continue }
                for id in (group["snippetUUIDs"] as? [String]) ?? [] {
                    groupBySnippetID[id] = name
                }
            }
        } else if let array = plist as? [[String: Any]] {
            snippetDictionaries = array
        }
        guard !snippetDictionaries.isEmpty else {
            throw MigrationImportError.unsupportedFormat("This isn’t a TextExpander snippet export.")
        }

        let raw: [RawSnippet] = snippetDictionaries.compactMap { dictionary in
            let text = (dictionary["plainText"] as? String) ?? (dictionary["snippet"] as? String) ?? ""
            let abbreviation = dictionary["abbreviation"] as? String
            guard !text.isEmpty || !(abbreviation ?? "").isEmpty else { return nil }
            let type = (dictionary["snippetType"] as? Int) ?? 0
            let scriptKind: ScriptKind?
            switch type {
            case 0, 1: scriptKind = nil
            case 2: scriptKind = .appleScript
            case 3: scriptKind = .shell
            case 4: scriptKind = .javaScript
            default: scriptKind = .other
            }
            let id = (dictionary["uuidString"] as? String) ?? (dictionary["uuid"] as? String) ?? ""
            return RawSnippet(
                title: dictionary["label"] as? String,
                abbreviation: abbreviation,
                body: text,
                groupName: groupBySnippetID[id] ?? fileGroupName ?? context.baseName,
                scriptKind: scriptKind,
                isRichText: type == 1
            )
        }
        return buildReport(raw, context: context) { TextExpanderMacroConverter.convert($0.body) }
    }

    // MARK: Alfred

    private static func alfred(zip data: Data, context: ImportContext) throws -> MigrationReport {
        let entries = try ZipArchiveReader.entries(in: data)
        var prefix = ""
        var suffix = ""
        if let info = entries.first(where: { ($0.path as NSString).lastPathComponent == "info.plist" }),
           let plist = propertyList(info.data) as? [String: Any] {
            prefix = (plist["snippetkeywordprefix"] as? String) ?? ""
            suffix = (plist["snippetkeywordsuffix"] as? String) ?? ""
        }
        let raw = entries
            .filter { $0.path.lowercased().hasSuffix(".json") }
            .compactMap { alfredSnippet(from: $0.data, prefix: prefix, suffix: suffix, group: context.baseName) }
        guard !raw.isEmpty else {
            throw MigrationImportError.unsupportedFormat("This isn’t an Alfred snippets collection.")
        }
        return buildReport(raw, context: context) { AlfredPlaceholderConverter.convert($0.body, keywordPrefix: prefix, keywordSuffix: suffix) }
    }

    private static func alfred(json data: Data, context: ImportContext) throws -> MigrationReport {
        guard let snippet = alfredSnippet(from: data, prefix: "", suffix: "", group: context.baseName) else {
            throw MigrationImportError.unsupportedFormat("This isn’t an Alfred snippets collection.")
        }
        return buildReport([snippet], context: context) { AlfredPlaceholderConverter.convert($0.body) }
    }

    private static func alfredSnippet(from data: Data, prefix: String, suffix: String, group: String) -> RawSnippet? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let snippet = object["alfredsnippet"] as? [String: Any],
              let text = snippet["snippet"] as? String
        else { return nil }
        let keyword = (snippet["keyword"] as? String).flatMap { $0.isEmpty ? nil : prefix + $0 + suffix }
        return RawSnippet(title: snippet["name"] as? String, abbreviation: keyword, body: text, groupName: group)
    }

    // MARK: Raycast

    private static func raycast(_ data: Data, context: ImportContext) throws -> MigrationReport {
        guard let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw MigrationImportError.unsupportedFormat("This isn’t a Raycast snippets export (a JSON list of snippets).")
        }
        let raw = array.compactMap { dictionary -> RawSnippet? in
            guard let text = dictionary["text"] as? String else { return nil }
            let keyword = (dictionary["keyword"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return RawSnippet(title: dictionary["name"] as? String, abbreviation: keyword, body: text, groupName: "Raycast")
        }
        let byName = Dictionary(raw.compactMap { snippet in snippet.title.map { ($0.lowercased(), snippet) } }, uniquingKeysWith: { first, _ in first })
        return buildReport(raw, context: context) { snippet in
            RaycastPlaceholderConverter.convert(snippet.body) { name in
                guard let target = byName[name.lowercased()] else { return nil }
                if let keyword = target.abbreviation { return (keyword, nil) }
                // Raycast only nests snippets that don't nest others, so one level is enough.
                let inline = RaycastPlaceholderConverter.convert(target.body) { _ in nil }
                return (nil, inline.template)
            }
        }
    }

    // MARK: CSV

    private enum Column: String {
        case title
        case trigger
        case body
        case tags
        case folder
        case html
    }

    private static let columnAliases: [String: Column] = [
        "title": .title, "name": .title, "label": .title, "description": .title, "snippet name": .title,
        "trigger": .trigger, "keyword": .trigger, "abbreviation": .trigger, "abbrev": .trigger, "shortcut": .trigger,
        "shortcode": .trigger, "hotword": .trigger,
        "body": .body, "content": .body, "text": .body, "snippet": .body, "expansion": .body, "replacement": .body,
        "plaintext": .body, "plain text": .body, "phrase": .body,
        "tags": .tags, "tag": .tags,
        "folder": .folder, "group": .folder, "collection": .folder, "category": .folder,
        "html": .html, "rich text": .html, "richtext": .html, "formatted": .html
    ]

    private static func csv(_ data: Data, context: ImportContext) throws -> MigrationReport {
        guard var text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) ?? String(data: data, encoding: .macOSRoman) else {
            throw MigrationImportError.unreadable(context.fileName)
        }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let rows = CSVTable.parse(text).filter { !$0.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
        guard let first = rows.first else { throw MigrationImportError.empty }

        var columns: [Int: Column] = [:]
        for (index, name) in first.enumerated() {
            if let column = columnAliases[name.trimmingCharacters(in: .whitespaces).lowercased()], !columns.values.contains(column) {
                columns[index] = column
            }
        }
        let hasHeader = columns.values.contains(.body) || columns.values.contains(.trigger)
        let headerNames: [String]
        if hasHeader {
            headerNames = first.map { $0.trimmingCharacters(in: .whitespaces) }
        } else {
            columns = [0: .trigger, 1: .body, 2: .title]
            headerNames = ["abbreviation", "content", "label"]
        }
        let dataRows = hasHeader ? Array(rows.dropFirst()) : rows

        func value(_ row: [String], _ column: Column) -> String? {
            guard let index = columns.first(where: { $0.value == column })?.key, index < row.count else { return nil }
            return row[index]
        }

        let raw: [RawSnippet] = dataRows.compactMap { row in
            let html = value(row, .html)?.migrationNonEmpty
            var body = value(row, .body) ?? ""
            if body.isEmpty, let html { body = plainText(fromHTML: html) }
            let trigger = value(row, .trigger)?.trimmingCharacters(in: .whitespaces).migrationNonEmpty
            guard !body.isEmpty || trigger != nil else { return nil }
            let tags = (value(row, .tags) ?? "")
                .split(separator: ";")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            return RawSnippet(
                title: value(row, .title)?.migrationNonEmpty,
                abbreviation: trigger,
                body: body,
                groupName: value(row, .folder)?.migrationNonEmpty,
                tagNames: tags,
                html: html
            )
        }

        var report = buildReport(raw, context: context) { snippet in
            switch context.source {
            case .textExpander: TextExpanderMacroConverter.convert(snippet.body)
            case .aText: ATextExpressionDetector.convert(snippet.body)
            case .typinator: TypinatorMarkerDetector.convert(snippet.body)
            default: MigrationConversion(template: snippet.body, hits: [], unsupportedFragments: [])
            }
        }

        // Column constructs, listed first like the columns themselves.
        var columnConstructs: [MigrationConstruct] = []
        let basics = columns
            .filter { [Column.title, .trigger, .body].contains($0.value) }
            .sorted { $0.key < $1.key }
            .map { headerNames.indices.contains($0.key) ? headerNames[$0.key] : $0.value.rawValue }
        if !basics.isEmpty {
            columnConstructs.append(MigrationConstruct(id: "csv.basic", source: basics.joined(separator: ", "), equivalent: "Title · trigger · content", status: .supported, itemIDs: report.items.map(\.id)))
        }
        if let tagsIndex = columns.first(where: { $0.value == .tags })?.key {
            let ids = report.items.filter { !$0.tagNames.isEmpty }.map(\.id)
            columnConstructs.append(MigrationConstruct(id: "csv.tags", source: (headerNames.indices.contains(tagsIndex) ? headerNames[tagsIndex] : "tags"), equivalent: "Tags, split on “;”", status: .converted, itemIDs: ids))
            for index in report.items.indices where !report.items[index].tagNames.isEmpty {
                report.items[index].status = max(report.items[index].status, .converted)
            }
        }
        if let folderIndex = columns.first(where: { $0.value == .folder })?.key {
            let ids = report.items.filter { $0.groupName != nil }.map(\.id)
            columnConstructs.append(MigrationConstruct(id: "csv.folder", source: (headerNames.indices.contains(folderIndex) ? headerNames[folderIndex] : "folder"), equivalent: "Folders", status: .supported, itemIDs: ids))
        }
        if let htmlIndex = columns.first(where: { $0.value == .html })?.key {
            let htmlIDs = Set(zip(raw, report.items).filter { $0.0.html != nil }.map { $0.1.id })
            columnConstructs.append(MigrationConstruct(id: "csv.html", source: (headerNames.indices.contains(htmlIndex) ? headerNames[htmlIndex] : "html"), equivalent: "Rich text · check formatting", status: .needsReview, itemIDs: Array(htmlIDs)))
            for index in report.items.indices where htmlIDs.contains(report.items[index].id) {
                report.items[index].status = max(report.items[index].status, .needsReview)
                report.items[index].reviewReason = report.items[index].reviewReason ?? "Imported from rich text. Check the formatting before trusting this snippet."
            }
        }
        report.constructs = columnConstructs + report.constructs
        if !columns.values.contains(.folder) {
            for index in report.items.indices where report.items[index].groupName == nil {
                report.items[index].groupName = context.baseName
            }
        }
        report.groupCount = Set(report.items.compactMap(\.groupName)).count
        return report
    }

    // MARK: Generic property lists (aText, Typinator)

    private static let bodyKeys = ["plainText", "expansion", "content", "snippet", "text", "phrase", "replacement"]
    private static let triggerKeys = ["abbreviation", "keyword", "trigger", "shortcut", "abbrev"]
    private static let titleKeys = ["label", "name", "title", "description"]

    private static func genericPropertyList(_ plist: Any, context: ImportContext) throws -> MigrationReport {
        var raw: [RawSnippet] = []
        func walk(_ value: Any, group: String?, depth: Int) {
            guard depth < 12, raw.count < 20_000 else { return }
            if let dictionary = value as? [String: Any] {
                let body = bodyKeys.lazy.compactMap { dictionary[$0] as? String }.first
                let trigger = triggerKeys.lazy.compactMap { dictionary[$0] as? String }.first
                if let body, trigger != nil || dictionary.keys.contains(where: { titleKeys.contains($0) }) {
                    raw.append(RawSnippet(
                        title: titleKeys.lazy.compactMap { dictionary[$0] as? String }.first,
                        abbreviation: trigger?.migrationNonEmpty,
                        body: body,
                        groupName: group ?? context.baseName
                    ))
                    return
                }
                let groupName = (dictionary["name"] as? String) ?? (dictionary["groupName"] as? String) ?? group
                for child in dictionary.values { walk(child, group: groupName, depth: depth + 1) }
            } else if let array = value as? [Any] {
                for child in array { walk(child, group: group, depth: depth + 1) }
            }
        }
        walk(plist, group: nil, depth: 0)
        guard !raw.isEmpty else {
            throw MigrationImportError.unsupportedFormat(context.source == .aText
                ? "Janus can’t find snippets in this file. In aText, export your snippets as CSV, then choose that file."
                : "Janus can’t find snippets in this file. In Typinator, export the set as a text or CSV file, then choose that file.")
        }
        return buildReport(raw, context: context) { snippet in
            context.source == .aText ? ATextExpressionDetector.convert(snippet.body) : TypinatorMarkerDetector.convert(snippet.body)
        }
    }

    // MARK: Building

    private static func buildReport(
        _ raw: [RawSnippet],
        context: ImportContext,
        convert: (RawSnippet) -> MigrationConversion
    ) -> MigrationReport {
        var items: [MigrationItem] = []
        var constructs: [MigrationConstruct] = []

        func record(_ hit: MigrationConstruct, itemID: UUID) {
            if let index = constructs.firstIndex(where: { $0.id == hit.id }) {
                constructs[index].itemIDs.append(itemID)
            } else {
                var construct = hit
                construct.itemIDs = [itemID]
                constructs.append(construct)
            }
        }

        for snippet in raw {
            let id = UUID()
            let title = snippetTitle(snippet)
            let triggers = snippet.abbreviation.map { [trigger(for: $0, defaultPrefix: context.defaultPrefix)] } ?? []

            if let script = snippet.scriptKind {
                let action = ActionDefinition(
                    kind: script.actionKind,
                    source: snippet.body,
                    requestedCapabilities: ActionExecutionService.inferredCapabilities(for: ActionDefinition(kind: script.actionKind, source: snippet.body))
                )
                let hit = MigrationConstruct(id: "script.\(script.label.lowercased())", source: script.label, equivalent: "Kept as a disabled action for review", status: .needsReview)
                record(hit, itemID: id)
                items.append(MigrationItem(
                    snippet: Snippet(id: id, title: title, triggers: triggers, markdown: "", insertionMode: .action, trust: .disabled, action: action),
                    status: .needsReview,
                    groupName: snippet.groupName,
                    tagNames: snippet.tagNames,
                    constructIDs: [hit.id],
                    originalText: snippet.body,
                    reviewReason: "Imported \(script.label) from \(context.source.label). Janus kept it as a disabled action; nothing ran during import."
                ))
                continue
            }

            let conversion = convert(snippet)
            var status = conversion.status
            var constructIDs = conversion.hits.map(\.id)
            var reviewReason = conversion.reviewReason
            for hit in conversion.hits { record(hit, itemID: id) }
            if snippet.isRichText {
                let hit = MigrationConstruct(id: "richtext", source: "Formatted text", equivalent: "Rich text · check formatting", status: .needsReview)
                record(hit, itemID: id)
                constructIDs.append(hit.id)
                status = max(status, .needsReview)
                reviewReason = reviewReason ?? "Imported from formatted text as plain text. Check the formatting before trusting this snippet."
            }
            if status == .needsReview, reviewReason == nil {
                reviewReason = "Some of this snippet couldn’t be converted exactly. Check it before trusting it."
            }

            items.append(MigrationItem(
                snippet: Snippet(
                    id: id,
                    title: title,
                    triggers: triggers,
                    markdown: conversion.template,
                    trust: status == .needsReview ? .packageReviewRequired : .trusted
                ),
                status: status,
                groupName: snippet.groupName,
                tagNames: snippet.tagNames,
                constructIDs: constructIDs,
                originalText: snippet.body,
                unsupportedFragments: conversion.unsupportedFragments,
                reviewReason: reviewReason
            ))
        }

        return MigrationReport(
            source: context.source,
            fileName: context.fileName,
            items: items,
            constructs: constructs,
            groupCount: max(1, Set(items.compactMap(\.groupName)).count)
        )
    }

    private static func snippetTitle(_ snippet: RawSnippet) -> String {
        if let title = snippet.title?.migrationNonEmpty { return String(title.prefix(120)) }
        let firstLine = snippet.body.split(whereSeparator: \.isNewline).first.map(String.init)?.migrationNonEmpty
        if let firstLine { return firstLine.count > 40 ? String(firstLine.prefix(39)) + "…" : firstLine }
        return snippet.abbreviation ?? "Imported snippet"
    }

    static func trigger(for abbreviation: String, defaultPrefix: String) -> SnippetTrigger {
        if !defaultPrefix.isEmpty, abbreviation.hasPrefix(defaultPrefix), abbreviation.count > defaultPrefix.count {
            return SnippetTrigger(kind: .prefix, value: String(abbreviation.dropFirst(defaultPrefix.count)), usesDefaultPrefix: true)
        }
        return SnippetTrigger(kind: .exact, value: abbreviation)
    }

    // MARK: Helpers

    static func propertyList(_ data: Data) -> Any? {
        let head = String(decoding: data.prefix(512), as: UTF8.self)
        guard data.starts(with: Array("bplist".utf8)) || head.contains("<plist") || head.contains("<!DOCTYPE plist") else {
            return nil
        }
        return try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
    }

    private static func isText(_ data: Data) -> Bool {
        !data.prefix(4_096).contains(0) || String(data: data, encoding: .utf16) != nil
    }

    static func plainText(fromHTML html: String) -> String {
        var text = html
            .replacingOccurrences(of: "<br>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "<br/>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "<br />", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "</p>", with: "\n", options: .caseInsensitive)
        if let tags = try? NSRegularExpression(pattern: "<[^>]+>") {
            text = tags.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        for (entity, character) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " ")] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Committing

/// Adds a reviewed report to the library: folders and tags are matched by name or created,
/// scripts and suggested conversions arrive disabled with a review record, anything needing
/// review arrives review-required, and nothing is ever granted.
public enum MigrationCommitService {
    public static func commit(
        _ report: MigrationReport,
        conversions: [UUID: String] = [:],
        into library: inout JanusLibrary,
        now: Date = Date()
    ) -> [UUID] {
        var imported: [UUID] = []
        var newSnippets: [Snippet] = []

        for item in report.items {
            var snippet = item.snippet
            var reviewNote: String?

            switch item.status {
            case .unsupported:
                guard let conversion = conversions[item.id] else { continue }
                snippet.markdown = conversion
                snippet.trust = .disabled
                snippet.insertionMode = .plainText
                snippet.action = nil
                reviewNote = "Suggested conversion of \(item.unsupportedFragments.joined(separator: ", ")) from \(report.source.label). It arrives disabled — review it, then trust it to use it."
            case .needsReview:
                reviewNote = item.reviewReason ?? "Imported from \(report.source.label). Review before trusting."
                if snippet.action != nil {
                    snippet.trust = .disabled
                } else if snippet.trust == .trusted {
                    snippet.trust = .packageReviewRequired
                }
            case .supported, .converted:
                snippet.trust = .trusted
            }
            snippet.updatedAt = now
            snippet.folderID = item.groupName.map { folderID(named: $0, in: &library) }
            snippet.tagIDs = item.tagNames.map { tagID(named: $0, in: &library) }.reduce(into: [UUID]()) { ids, id in
                if !ids.contains(id) { ids.append(id) }
            }

            if let reviewNote {
                library.manifest.reviewRecords.append(SnippetReviewRecord(
                    kind: .importedSnippetReview,
                    snippetID: snippet.id,
                    title: "Review \(snippet.title)",
                    body: reviewNote,
                    createdAt: now,
                    updatedAt: now
                ))
            }
            newSnippets.append(snippet)
            imported.append(snippet.id)
        }

        library.snippets.append(contentsOf: newSnippets)
        return imported
    }

    private static let tagPalette = ["#0A84FF", "#30B0C7", "#34C759", "#FF9F0A", "#FF375F", "#BF5AF2", "#AC8E68", "#5E5CE6"]

    private static func folderID(named name: String, in library: inout JanusLibrary) -> UUID {
        if let existing = library.manifest.folders.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return existing.id
        }
        let order = (library.manifest.folders.filter { $0.parentID == nil }.map(\.sortOrder).max() ?? -1) + 1
        let folder = SnippetFolder(name: name, sortOrder: order)
        library.manifest.folders.append(folder)
        return folder.id
    }

    private static func tagID(named name: String, in library: inout JanusLibrary) -> UUID {
        if let existing = library.manifest.tags.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return existing.id
        }
        let tag = SnippetTag(name: name, colorHex: tagPalette[library.manifest.tags.count % tagPalette.count])
        library.manifest.tags.append(tag)
        return tag.id
    }
}

// MARK: - Suggested conversions (A9)

/// Proposes Janus templates for snippets that use constructs Janus can't express. Deterministic
/// mappings come first; the on-device model is only asked when none applies, and its answer is
/// validated here. Every suggestion arrives disabled and review-required.
public enum MigrationConversionService {
    /// Keystrokes that have a plain-text stand-in.
    private static let keyText: [String: String] = [
        "tab": "\t", "enter": "\n", "return": "\n", "space": " "
    ]

    /// A conversion built only from fixed mappings, or nil when something has no mapping.
    public static func deterministicConversion(for item: MigrationItem) -> String? {
        guard !item.unsupportedFragments.isEmpty else { return nil }
        var template = item.snippet.markdown
        for fragment in item.unsupportedFragments {
            guard fragment.hasPrefix("%key:"), fragment.hasSuffix("%") else { return nil }
            let key = fragment.dropFirst("%key:".count).dropLast().lowercased()
            guard let replacement = keyText[String(key)] else { return nil }
            template = template.replacingOccurrences(of: fragment, with: replacement)
        }
        return template
    }

    /// The template with the unsupported fragments removed, when neither a mapping nor the model
    /// can help.
    public static func removalConversion(for item: MigrationItem) -> String {
        item.unsupportedFragments.reduce(item.snippet.markdown) { $0.replacingOccurrences(of: $1, with: "") }
    }

    /// Accepts a model-proposed template only if it parses cleanly, keeps none of the
    /// unsupported fragments, and stays close to the original's size.
    public static func validatedAIConversion(_ proposal: String, for item: MigrationItem) -> String? {
        let trimmed = proposal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= max(2_000, item.originalText.count * 3),
              !item.unsupportedFragments.contains(where: { trimmed.contains($0) }),
              !trimmed.contains("%key:"),
              TemplateParser.parse(trimmed).issues.isEmpty
        else { return nil }
        return trimmed
    }
}

// MARK: - CSV

enum CSVTable {
    /// RFC 4180 rows; the delimiter (comma, semicolon, or tab) is taken from the first line.
    static func parse(_ text: String) -> [[String]] {
        let delimiter = detectDelimiter(text)
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var index = text.startIndex

        while index < text.endIndex {
            let character = text[index]
            if inQuotes {
                if character == "\"" {
                    let next = text.index(after: index)
                    if next < text.endIndex, text[next] == "\"" {
                        field.append("\"")
                        index = text.index(after: next)
                        continue
                    }
                    inQuotes = false
                } else {
                    field.append(character)
                }
            } else if character == "\"", field.isEmpty {
                inQuotes = true
            } else if character == delimiter {
                row.append(field)
                field = ""
            } else if character == "\n" || character == "\r\n" || character == "\r" {
                row.append(field)
                rows.append(row)
                row = []
                field = ""
            } else {
                field.append(character)
            }
            index = text.index(after: index)
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    private static func detectDelimiter(_ text: String) -> Character {
        var counts: [Character: Int] = [",": 0, ";": 0, "\t": 0]
        var inQuotes = false
        for character in text {
            if character == "\"" { inQuotes.toggle() }
            if !inQuotes, character == "\n" || character == "\r\n" { break }
            if !inQuotes, counts[character] != nil { counts[character, default: 0] += 1 }
        }
        guard let best = counts.max(by: { $0.value == $1.value ? $0.key != "," : $0.value < $1.value }), best.value > 0 else {
            return ","
        }
        return best.key
    }
}

// MARK: - Zip

/// Reads the entries of a zip archive in memory: stored and deflated entries, no ZIP64, with
/// size limits. Paths are only names here; nothing is written to disk.
enum ZipArchiveReader {
    struct Entry {
        var path: String
        var data: Data
    }

    static let maximumEntryCount = 10_000
    static let maximumEntrySize = 16 * 1_024 * 1_024
    static let maximumTotalSize = 64 * 1_024 * 1_024

    static func entries(in data: Data) throws -> [Entry] {
        let bytes = [UInt8](data)
        guard let end = endOfCentralDirectory(bytes) else {
            throw MigrationImportError.unsupportedFormat("This archive is damaged or isn’t a zip file.")
        }
        let count = Int(uint16(bytes, end + 10))
        var offset = Int(uint32(bytes, end + 16))
        guard count <= maximumEntryCount, offset < bytes.count else {
            throw MigrationImportError.unsupportedFormat("This archive is damaged or isn’t a zip file.")
        }

        var entries: [Entry] = []
        var total = 0
        for _ in 0..<count {
            guard offset + 46 <= bytes.count, uint32(bytes, offset) == 0x0201_4B50 else { break }
            let method = uint16(bytes, offset + 10)
            let compressedSize = Int(uint32(bytes, offset + 20))
            let uncompressedSize = Int(uint32(bytes, offset + 24))
            let nameLength = Int(uint16(bytes, offset + 28))
            let extraLength = Int(uint16(bytes, offset + 30))
            let commentLength = Int(uint16(bytes, offset + 32))
            let localOffset = Int(uint32(bytes, offset + 42))
            guard offset + 46 + nameLength <= bytes.count else { break }
            let path = String(decoding: bytes[(offset + 46)..<(offset + 46 + nameLength)], as: UTF8.self)
            offset += 46 + nameLength + extraLength + commentLength

            guard !path.hasSuffix("/"), !path.hasPrefix("__MACOSX/"), !(path as NSString).lastPathComponent.hasPrefix("._") else { continue }
            guard uncompressedSize <= maximumEntrySize, total + uncompressedSize <= maximumTotalSize else {
                throw MigrationImportError.tooLarge
            }
            guard localOffset + 30 <= bytes.count, uint32(bytes, localOffset) == 0x0403_4B50 else { continue }
            let localName = Int(uint16(bytes, localOffset + 26))
            let localExtra = Int(uint16(bytes, localOffset + 28))
            let start = localOffset + 30 + localName + localExtra
            guard start + compressedSize <= bytes.count else { continue }
            let compressed = Array(bytes[start..<(start + compressedSize)])

            let content: Data
            switch method {
            case 0:
                content = Data(compressed)
            case 8:
                guard let inflated = inflate(compressed, expectedSize: uncompressedSize) else { continue }
                content = inflated
            default:
                continue
            }
            total += content.count
            entries.append(Entry(path: path, data: content))
        }
        return entries
    }

    private static func endOfCentralDirectory(_ bytes: [UInt8]) -> Int? {
        guard bytes.count >= 22 else { return nil }
        let lowest = max(0, bytes.count - 22 - 65_535)
        var index = bytes.count - 22
        while index >= lowest {
            if uint32(bytes, index) == 0x0605_4B50 { return index }
            index -= 1
        }
        return nil
    }

    private static func inflate(_ compressed: [UInt8], expectedSize: Int) -> Data? {
        guard expectedSize > 0 else { return Data() }
        var output = [UInt8](repeating: 0, count: expectedSize)
        let written = compressed.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { destination in
                compression_decode_buffer(destination.baseAddress!, expectedSize, source.baseAddress!, compressed.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expectedSize else { return nil }
        return Data(output)
    }

    private static func uint16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        guard offset + 1 < bytes.count else { return 0 }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    private static func uint32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset + 3 < bytes.count else { return 0 }
        return UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
    }
}

