import Foundation

// Template Builder (C2, A2): a visual model of a snippet's template. It loads any template the
// engine parses (including legacy syntax), keeps untouched directives byte-for-byte, and writes
// changed ones through `TemplateSyntax` so the result always parses.

/// The field types in the builder's "Add field" palette.
public enum TemplateBuilderItemKind: String, CaseIterable, Codable, Sendable {
    case text
    case paragraph
    case dropdown
    case checkbox
    case date
    case optionalSection
    case repeatSection
    case condition
    case formula
    case nestedSnippet

    public var label: String {
        switch self {
        case .text: "Text"
        case .paragraph: "Paragraph"
        case .dropdown: "Dropdown"
        case .checkbox: "Checkbox"
        case .date: "Date"
        case .optionalSection: "Optional section"
        case .repeatSection: "Repeat"
        case .condition: "Condition"
        case .formula: "Formula"
        case .nestedSnippet: "Nested snippet"
        }
    }

    public var glyph: String {
        switch self {
        case .text: "T"
        case .paragraph: "¶"
        case .dropdown: "▾"
        case .checkbox: "✓"
        case .date: "▦"
        case .optionalSection: "?"
        case .repeatSection: "↻"
        case .condition: "⋔"
        case .formula: "ƒ"
        case .nestedSnippet: "⧉"
        }
    }

    /// Blocks wrap a body of text and fields.
    public var isBlock: Bool {
        self == .optionalSection || self == .repeatSection || self == .condition
    }

    /// Kinds the fill-in form collects a value for.
    public var isFormField: Bool {
        switch self {
        case .text, .paragraph, .dropdown, .checkbox, .date, .optionalSection: true
        case .repeatSection, .condition, .formula, .nestedSnippet: false
        }
    }

    fileprivate var keyStem: String {
        switch self {
        case .text: "text"
        case .paragraph: "paragraph"
        case .dropdown: "choice"
        case .checkbox: "check"
        case .date: "date"
        case .optionalSection: "section"
        case .repeatSection: "repeat"
        case .condition: "condition"
        case .formula: "formula"
        case .nestedSnippet: "snippet"
        }
    }

    static func kind(for field: FormFieldDefinition) -> TemplateBuilderItemKind {
        switch field.kind {
        case .singleLine: .text
        case .multiLine: .paragraph
        case .dropdown, .multiSelect: .dropdown
        case .date: .date
        case .checkbox: .checkbox
        case .optionalSection: .optionalSection
        }
    }
}

/// One field card in the builder.
public struct TemplateBuilderItem: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var kind: TemplateBuilderItemKind
    /// The form field. `field.id` is the template key; for non-form kinds it is display-only.
    public var field: FormFieldDefinition
    /// Dropdowns that allow several choices (`{{multi:…}}`).
    public var allowsMultipleSelection: Bool
    /// Repeat count or list, condition, or formula expression.
    public var expression: String
    /// The loop variable of a repeat (`as item`).
    public var repeatVariable: String
    /// The trigger a nested snippet inserts.
    public var nestedTrigger: String
    /// True once the item was edited; unedited items keep their original syntax.
    public internal(set) var isModified: Bool
    /// Created in the builder (palette, Make Field, or a proposal) rather than loaded.
    /// New items take their key from the label as it is edited.
    public internal(set) var isNew: Bool
    var legacyOriginal: String?
    var legacyBodySource: String?

    public init(
        id: UUID = UUID(),
        kind: TemplateBuilderItemKind,
        field: FormFieldDefinition,
        allowsMultipleSelection: Bool = false,
        expression: String = "",
        repeatVariable: String = "item",
        nestedTrigger: String = "",
        isNew: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.field = field
        self.allowsMultipleSelection = allowsMultipleSelection
        self.expression = expression
        self.repeatVariable = repeatVariable
        self.nestedTrigger = nestedTrigger
        self.isModified = isNew
        self.isNew = isNew
    }

    public var key: String { field.id }

    /// The mono token on the card, for example `{{name}}`.
    public var displayToken: String {
        switch kind {
        case .text, .paragraph, .dropdown, .checkbox, .date, .optionalSection: "{{\(field.id)}}"
        case .repeatSection: "{{repeat}}"
        case .condition: "{{if}}"
        case .formula: "{{formula}}"
        case .nestedSnippet: "{{snippet}}"
        }
    }

    public var displayLabel: String {
        switch kind {
        case .text, .paragraph, .dropdown, .checkbox, .date, .optionalSection:
            return field.label
        case .repeatSection:
            return expression.isEmpty ? "Repeat" : "Repeat \(expression)"
        case .condition:
            return expression.isEmpty ? "Condition" : "When \(expression)"
        case .formula:
            return expression.isEmpty ? "Formula" : expression
        case .nestedSnippet:
            return nestedTrigger.isEmpty ? "Choose a snippet" : nestedTrigger
        }
    }

    /// The field the engine sees, with the kind the builder type implies.
    public var formField: FormFieldDefinition {
        var result = field
        switch kind {
        case .text: result.kind = .singleLine
        case .paragraph: result.kind = .multiLine
        case .dropdown: result.kind = allowsMultipleSelection ? .multiSelect : .dropdown
        case .checkbox: result.kind = .checkbox
        case .date: result.kind = .date
        case .optionalSection: result.kind = .optionalSection
        case .repeatSection, .condition, .formula, .nestedSnippet: break
        }
        return result
    }
}

/// The template as text interleaved with items. Loaded directives keep their original text
/// until the item they belong to changes.
public indirect enum TemplateBuilderPart: Equatable, Sendable {
    case text(String)
    /// A directive the builder does not model, such as `{{clipboard}}` or `{{profile.name}}`.
    case raw(String)
    case item(UUID, original: String?)
    case block(UUID, open: String?, close: String?, body: [TemplateBuilderPart])
}

/// Visual preview spans: text, token pills, and section markers.
public enum TemplateBuilderPreviewSegment: Equatable, Sendable {
    case text(String)
    case token(String)
    case marker(String)
}

public struct TemplateBuilderMappedSegment: Equatable, Sendable {
    public var segment: TemplateBuilderPreviewSegment
    /// Where a text segment sits in `source()`; nil for pills and markers.
    public var sourceRange: NSRange?
}

public struct TemplateBuilderValidation: Equatable, Sendable {
    public var issues: [String]
    public var fieldCount: Int

    public var isValid: Bool { issues.isEmpty }
}

/// A structured template proposal, for example from the on-device model. It is data: it is
/// validated and converted here, and can only describe text and form fields.
public struct TemplateProposal: Equatable, Sendable {
    public var body: String
    public var fields: [TemplateProposalField]

    public init(body: String, fields: [TemplateProposalField]) {
        self.body = body
        self.fields = fields
    }
}

public struct TemplateProposalField: Equatable, Sendable {
    public var id: String
    public var label: String
    /// `text`, `paragraph`, `dropdown`, `checkbox`, `date`, or `optional`.
    public var type: String
    public var isRequired: Bool
    public var options: [String]
    public var defaultValue: String?
    public var helpText: String?

    public init(id: String, label: String, type: String, isRequired: Bool = false, options: [String] = [], defaultValue: String? = nil, helpText: String? = nil) {
        self.id = id
        self.label = label
        self.type = type
        self.isRequired = isRequired
        self.options = options
        self.defaultValue = defaultValue
        self.helpText = helpText
    }
}

public enum TemplateProposalError: Error, Equatable, LocalizedError {
    case empty
    case tooLarge
    case unsupportedFieldType(String)
    case unknownPlaceholder(String)
    case invalidTemplate(String)

    public var errorDescription: String? {
        switch self {
        case .empty: "The proposal had no fields."
        case .tooLarge: "The proposal was too large to review."
        case let .unsupportedFieldType(type): "The proposal used an unsupported field type (\(type))."
        case let .unknownPlaceholder(name): "The proposal referenced an unknown field ({{\(name)}})."
        case let .invalidTemplate(message): "The proposal didn’t parse: \(message)"
        }
    }
}

public struct TemplateBuilderModel: Equatable, Sendable {
    public private(set) var parts: [TemplateBuilderPart]
    public private(set) var items: [UUID: TemplateBuilderItem]
    /// Names supplied at render time (regex captures) that bare `{{name}}` tokens may use.
    public var knownReferences: Set<String>

    public init(parts: [TemplateBuilderPart] = [], items: [UUID: TemplateBuilderItem] = [:], knownReferences: Set<String> = []) {
        self.parts = parts
        self.items = items
        self.knownReferences = knownReferences
    }

    // MARK: Loading

    /// Loads a template, current or legacy syntax. `source()` of an unedited model returns
    /// `markdown` unchanged.
    public static func load(from markdown: String, knownReferences: Set<String> = []) -> TemplateBuilderModel {
        var loader = Loader()
        let parsed = loader.parse(markdown[...], terminators: [], depth: 0)
        return TemplateBuilderModel(parts: parsed.parts, items: loader.items, knownReferences: knownReferences)
    }

    // MARK: Reading

    /// Items in order of first appearance, including fields inside blocks.
    public var orderedItems: [TemplateBuilderItem] {
        var seen: Set<UUID> = []
        var result: [TemplateBuilderItem] = []
        func walk(_ parts: [TemplateBuilderPart]) {
            for part in parts {
                switch part {
                case let .item(id, _):
                    if seen.insert(id).inserted, let item = items[id] { result.append(item) }
                case let .block(id, _, _, body):
                    if seen.insert(id).inserted, let item = items[id] { result.append(item) }
                    walk(body)
                case .text, .raw:
                    break
                }
            }
        }
        walk(parts)
        return result
    }

    /// The Janus template text.
    public func source() -> String {
        var spans: [SourceTextSpan] = []
        return serialize(parts, path: [], offset: 0, spans: &spans)
    }

    /// The text of the template as tokens, pills, and markers.
    public func previewSegments() -> [TemplateBuilderPreviewSegment] {
        mappedPreviewSegments().map(\.segment)
    }

    /// Preview segments with the UTF-16 range each text segment occupies in `source()`, so a
    /// selection in the preview can become a field.
    public func mappedPreviewSegments() -> [TemplateBuilderMappedSegment] {
        var spans: [SourceTextSpan] = []
        _ = serialize(parts, path: [], offset: 0, spans: &spans)
        var rangesByPath: [[Int]: NSRange] = [:]
        for span in spans {
            rangesByPath[span.path] = span.range
        }

        var segments: [TemplateBuilderMappedSegment] = []
        func append(_ segment: TemplateBuilderPreviewSegment, _ range: NSRange? = nil) {
            if case let .text(new) = segment, let last = segments.last, case let .text(old) = last.segment {
                var merged: NSRange?
                if let previous = last.sourceRange, let range, NSMaxRange(previous) == range.location {
                    merged = NSRange(location: previous.location, length: previous.length + range.length)
                }
                segments[segments.count - 1] = TemplateBuilderMappedSegment(segment: .text(old + new), sourceRange: merged)
            } else {
                segments.append(TemplateBuilderMappedSegment(segment: segment, sourceRange: range))
            }
        }
        func walk(_ parts: [TemplateBuilderPart], path: [Int]) {
            for (index, part) in parts.enumerated() {
                switch part {
                case let .text(value):
                    if !value.isEmpty { append(.text(value), rangesByPath[path + [index]]) }
                case let .raw(value):
                    let inner = Self.innerDirective(value)
                    if Self.controlDirectives.contains(inner) {
                        append(.marker(inner == "else" ? "else" : "end"))
                    } else {
                        append(.token(value))
                    }
                case let .item(id, _):
                    guard let item = items[id] else { continue }
                    switch item.kind {
                    case .formula:
                        append(.token("{{formula:\(item.expression)}}"))
                    case .nestedSnippet:
                        append(.token("{{snippet:\(item.nestedTrigger)}}"))
                    default:
                        append(.token("{{\(item.key)}}"))
                    }
                case let .block(id, open, close, body):
                    guard let item = items[id] else { continue }
                    let usesOriginal = !item.isModified && (open != nil || item.legacyOriginal != nil)
                    switch item.kind {
                    case .repeatSection:
                        append(.marker("repeat · \(item.expression)"))
                    case .condition:
                        append(.marker("if · \(item.expression)"))
                    default:
                        append(.marker("optional · \(item.field.label.lowercased())"))
                    }
                    walk(body, path: path + [index])
                    if !(usesOriginal && open != nil && close == nil) {
                        switch item.kind {
                        case .repeatSection: append(.marker("end repeat"))
                        case .condition: append(.marker("end if"))
                        default: append(.marker("end optional"))
                        }
                    }
                }
            }
        }
        walk(parts, path: [])
        return segments
    }

    /// Builder checks first, then the template engine's own parse of `source()`.
    public func validate() -> TemplateBuilderValidation {
        var issues: [String] = []
        let ordered = orderedItems
        var keys: [String: UUID] = [:]

        for item in ordered {
            let name = item.displayLabel.isEmpty ? item.kind.label : item.displayLabel
            if item.kind.isFormField {
                if !TemplateParser.isIdentifierPath(item.key) {
                    issues.append("“\(name)” needs an ID of letters, numbers, and underscores.")
                }
                if let existing = keys[item.key], existing != item.id {
                    issues.append("Two fields use {{\(item.key)}}.")
                }
                keys[item.key] = item.id
            }
            switch item.kind {
            case .dropdown where item.field.options.isEmpty:
                issues.append("“\(name)” needs at least one option.")
            case .repeatSection, .condition, .formula:
                if item.expression.trimmingCharacters(in: .whitespaces).isEmpty {
                    issues.append("\(item.kind.label) needs an expression.")
                }
            case .nestedSnippet where item.nestedTrigger.trimmingCharacters(in: .whitespaces).isEmpty:
                issues.append("Choose the snippet to nest.")
            default:
                break
            }
            if let pattern = item.field.pattern, !pattern.isEmpty, (try? NSRegularExpression(pattern: pattern)) == nil {
                issues.append("The pattern for “\(name)” isn’t a valid regular expression.")
            }
        }

        let parsed = TemplateParser.parse(source(), knownReferences: knownReferences)
        issues += parsed.issues.map(\.message)
        let parsedIDs = Set(TemplateParser.formFields(in: parsed.tokens).map(\.id))
        for item in ordered where item.kind.isFormField && TemplateParser.isIdentifierPath(item.key) && !parsedIDs.contains(item.key) {
            issues.append("{{\(item.key)}} didn’t parse as a field.")
        }

        var unique: [String] = []
        for issue in issues where !unique.contains(issue) {
            unique.append(issue)
        }
        return TemplateBuilderValidation(issues: unique, fieldCount: ordered.count)
    }

    /// The container path of `itemID`'s first occurrence, and whether it sits inside a block.
    public func parentBlockID(of itemID: UUID) -> UUID? {
        guard let path = firstPath(of: itemID), path.count > 1 else { return nil }
        var container = parts
        var parent: UUID?
        for index in path.dropLast() {
            guard case let .block(id, _, _, body) = container[index] else { return nil }
            parent = id
            container = body
        }
        return parent
    }

    /// The plain body text of a block whose body holds only text, for editing.
    public func blockText(_ id: UUID) -> String? {
        guard let path = firstPath(of: id), case let .block(_, _, _, body)? = part(at: path) else { return nil }
        var text = ""
        for part in body {
            guard case let .text(value) = part else { return nil }
            text += value
        }
        return text
    }

    /// Keys of the items inside a block, for its "Contains" property.
    public func containedTokens(_ id: UUID) -> [String] {
        guard let path = firstPath(of: id), case let .block(_, _, _, body)? = part(at: path) else { return [] }
        let inner = TemplateBuilderModel(parts: body, items: items, knownReferences: knownReferences)
        return inner.orderedItems.map(\.displayToken)
    }

    // MARK: Editing

    /// Appends a new item of `kind` on its own line and returns its id.
    @discardableResult
    public mutating func append(_ kind: TemplateBuilderItemKind) -> UUID {
        let item = Self.newItem(kind, existingKeys: Set(items.values.map(\.key)), ordinal: orderedItems.count + 1)
        items[item.id] = item
        if let last = lastText(in: parts), !last.hasSuffix("\n") {
            parts.append(.text("\n"))
        }
        if kind.isBlock {
            let seed: String
            switch kind {
            case .repeatSection: seed = "Repeated text"
            case .condition: seed = "Text shown when the condition is true"
            default: seed = "Optional text"
            }
            parts.append(.block(item.id, open: nil, close: nil, body: [.text("\n\(seed)\n")]))
        } else {
            parts.append(.item(item.id, original: nil))
        }
        return item.id
    }

    /// Applies `change` to an item. A new item's key follows its label.
    public mutating func update(_ id: UUID, _ change: (inout TemplateBuilderItem) -> Void) {
        guard var item = items[id] else { return }
        let before = item
        change(&item)
        guard item != before else { return }
        if item.isNew, item.kind.isFormField, item.field.label != before.field.label, item.field.id == before.field.id {
            let others = Set(items.values.filter { $0.id != id }.map(\.key))
            item.field.id = Self.uniqueKey(TemplateSyntax.identifier(from: item.field.label), existing: others)
        }
        item.isModified = true
        items[id] = item
    }

    /// Replaces a block's body with plain text.
    public mutating func setBlockText(_ id: UUID, _ text: String) {
        guard let path = firstPath(of: id), case let .block(blockID, open, close, _)? = part(at: path) else { return }
        replacePart(at: path, with: [.block(blockID, open: open, close: close, body: [.text(text)])])
        items[id]?.isModified = true
    }

    /// Removes an item's occurrences. Removing a block removes its body too.
    public mutating func remove(_ id: UUID) {
        parts = Self.removing(id, from: parts)
        items[id] = nil
        let referenced = Set(orderedItems.map(\.id))
        items = items.filter { referenced.contains($0.key) }
    }

    /// Moves `itemID` to the slot of `targetID` when both sit in the same container. Text
    /// stays in place; the fields trade positions. Returns false when they can't be reordered.
    @discardableResult
    public mutating func move(_ itemID: UUID, to targetID: UUID) -> Bool {
        guard itemID != targetID,
              let fromPath = firstPath(of: itemID), let toPath = firstPath(of: targetID),
              fromPath.dropLast() == toPath.dropLast()
        else { return false }
        let containerPath = Array(fromPath.dropLast())
        var container = containerParts(at: containerPath)
        let slots = container.indices.filter {
            if case .item = container[$0] { return true }
            if case .block = container[$0] { return true }
            return false
        }
        guard let from = slots.firstIndex(of: fromPath.last!), let to = slots.firstIndex(of: toPath.last!) else { return false }
        var contents = slots.map { container[$0] }
        let moving = contents.remove(at: from)
        contents.insert(moving, at: to)
        for (slot, content) in zip(slots, contents) {
            container[slot] = content
        }
        setContainerParts(container, at: containerPath)
        return true
    }

    /// Moves an item one slot earlier (−1) or later (+1) within its container.
    @discardableResult
    public mutating func move(_ itemID: UUID, by offset: Int) -> Bool {
        guard let path = firstPath(of: itemID) else { return false }
        let container = containerParts(at: Array(path.dropLast()))
        let slots = container.indices.filter {
            if case .item = container[$0] { return true }
            if case .block = container[$0] { return true }
            return false
        }
        guard let index = slots.firstIndex(of: path.last!) else { return false }
        let targetIndex = index + offset
        guard slots.indices.contains(targetIndex) else { return false }
        let targetID: UUID? = switch container[slots[targetIndex]] {
        case let .item(id, _): id
        case let .block(id, _, _, _): id
        default: nil
        }
        guard let targetID else { return false }
        return move(itemID, to: targetID)
    }

    /// Turns the selected plain text (a UTF-16 range of `source()`) into a text field whose
    /// default is the selected text, so the output is unchanged until the field is filled.
    @discardableResult
    public mutating func makeField(fromSourceRange range: NSRange) -> UUID? {
        var spans: [SourceTextSpan] = []
        _ = serialize(parts, path: [], offset: 0, spans: &spans)
        guard range.length > 0,
              let span = spans.first(where: { $0.range.location <= range.location && NSMaxRange(range) <= NSMaxRange($0.range) }),
              case let .text(text)? = part(at: span.path)
        else { return nil }

        let nsText = text as NSString
        var local = NSRange(location: range.location - span.range.location, length: range.length)
        // Keep surrounding whitespace outside the field.
        while local.length > 0, let scalar = UnicodeScalar(nsText.character(at: local.location)), CharacterSet.whitespacesAndNewlines.contains(scalar) {
            local = NSRange(location: local.location + 1, length: local.length - 1)
        }
        while local.length > 0, let scalar = UnicodeScalar(nsText.character(at: NSMaxRange(local) - 1)), CharacterSet.whitespacesAndNewlines.contains(scalar) {
            local.length -= 1
        }
        guard local.length > 0 else { return nil }

        let selected = nsText.substring(with: local)
        let before = nsText.substring(to: local.location)
        let after = nsText.substring(from: NSMaxRange(local))
        let words = selected.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.prefix(3)
        let key = Self.uniqueKey(TemplateSyntax.identifier(from: words.joined(separator: " ")), existing: Set(items.values.map(\.key)))
        let kind: TemplateBuilderItemKind = selected.contains("\n") ? .paragraph : .text
        let item = TemplateBuilderItem(
            kind: kind,
            field: FormFieldDefinition(
                id: key,
                label: TemplateSyntax.humanizedLabel(for: key),
                kind: kind == .paragraph ? .multiLine : .singleLine,
                defaultValue: selected
            )
        )
        items[item.id] = item
        var replacement: [TemplateBuilderPart] = []
        if !before.isEmpty { replacement.append(.text(before)) }
        replacement.append(.item(item.id, original: nil))
        if !after.isEmpty { replacement.append(.text(after)) }
        replacePart(at: span.path, with: replacement)
        return item.id
    }

    // MARK: Proposals

    /// Builds a model from a structured proposal. The body may reference fields only as
    /// `{{id}}` and optional sections as `{{#id}}…{{/id}}`; anything else is rejected, so a
    /// proposal can never add actions, clipboard reads, or nested snippets.
    public static func model(from proposal: TemplateProposal) throws -> TemplateBuilderModel {
        guard !proposal.fields.isEmpty else { throw TemplateProposalError.empty }
        guard proposal.fields.count <= 30, proposal.body.count <= 6_000 else { throw TemplateProposalError.tooLarge }

        var items: [UUID: TemplateBuilderItem] = [:]
        var idsByName: [String: UUID] = [:]
        var usedKeys: Set<String> = []
        var ordinal = 0

        for proposed in proposal.fields {
            ordinal += 1
            let kind: TemplateBuilderItemKind
            switch proposed.type.lowercased().trimmingCharacters(in: .whitespaces) {
            case "text", "singleline", "short text": kind = .text
            case "paragraph", "multiline", "long text": kind = .paragraph
            case "dropdown", "choice", "select": kind = .dropdown
            case "checkbox", "check", "boolean": kind = .checkbox
            case "date": kind = .date
            case "optional", "optional section", "optionalsection", "section": kind = .optionalSection
            default: throw TemplateProposalError.unsupportedFieldType(proposed.type)
            }
            let name = TemplateSyntax.identifier(from: proposed.id)
            let key = uniqueKey(name, existing: usedKeys)
            usedKeys.insert(key)
            let label = sanitized(proposed.label, limit: 60).isEmpty ? TemplateSyntax.humanizedLabel(for: key) : sanitized(proposed.label, limit: 60)
            var field = FormFieldDefinition(id: key, label: label, kind: .singleLine, isRequired: proposed.isRequired && kind != .optionalSection)
            field.helpText = proposed.helpText.map { sanitized($0, limit: 120) }.flatMap { $0.isEmpty ? nil : $0 }
            let proposedDefault = proposed.defaultValue.map { sanitized($0, limit: 80) } ?? ""
            switch kind {
            case .dropdown:
                field.options = Array(proposed.options.map { sanitized($0, limit: 40).replacingOccurrences(of: ",", with: " ") }.filter { !$0.isEmpty }.prefix(12))
                if field.options.contains(proposedDefault) { field.defaultValue = proposedDefault }
            case .date:
                field.format = "MMM d"
                if TemplateSyntax.isDateOffset(proposedDefault) { field.defaultValue = proposedDefault.lowercased() }
            case .optionalSection:
                if ["on", "true", "yes"].contains(proposedDefault.lowercased()) { field.defaultValue = "on" }
            case .checkbox:
                field.checkedText = label
            default:
                if proposedDefault.hasPrefix("profile."), TemplateParser.isIdentifierPath(String(proposedDefault.dropFirst(8))) {
                    field.defaultValue = proposedDefault
                } else if !proposedDefault.isEmpty {
                    field.placeholder = proposedDefault
                }
            }
            var item = TemplateBuilderItem(kind: kind, field: field)
            item.field = item.formField
            items[item.id] = item
            idsByName[proposed.id.lowercased()] = item.id
            idsByName[name] = item.id
        }

        // The on-device model is inconsistent about placeholder names, so a few safe repairs
        // happen here: a section tag resolves to the declared field it names (a checkbox becomes
        // an optional section), and a stray bare placeholder becomes a plain text field. Only
        // plain fields and optional sections can come out of this, never actions.
        func newItem(kind: TemplateBuilderItemKind, from rawName: String) -> UUID {
            let key = uniqueKey(TemplateSyntax.identifier(from: rawName), existing: usedKeys)
            usedKeys.insert(key)
            let field = FormFieldDefinition(id: key, label: TemplateSyntax.humanizedLabel(for: key), kind: .singleLine)
            var item = TemplateBuilderItem(kind: kind, field: field)
            item.field = item.formField
            items[item.id] = item
            idsByName[rawName] = item.id
            idsByName[key] = item.id
            return item.id
        }
        func sectionID(for rawName: String) -> UUID {
            let words = rawName.split(whereSeparator: { $0 == " " || $0 == "_" || $0 == "-" }).map(String.init)
            let candidates = [rawName, TemplateSyntax.identifier(from: rawName)] + words.reversed()
            for candidate in candidates {
                guard let id = idsByName[candidate], var item = items[id] else { continue }
                if item.kind == .checkbox {
                    item.kind = .optionalSection
                    item.field.isRequired = false
                    item.field.checkedText = nil
                    item.field = item.formField
                    items[id] = item
                }
                if item.kind == .optionalSection { return id }
            }
            return newItem(kind: .optionalSection, from: words.first ?? rawName)
        }

        // Parse the body's simple placeholders.
        var stack: [(id: UUID, parts: [TemplateBuilderPart])] = [(UUID(), [])]
        var used: Set<UUID> = []
        let body = proposal.body
            .replacingOccurrences(of: "<DATA>", with: "")
            .replacingOccurrences(of: "</DATA>", with: "")
            // A single-brace slip, `{{name}` or `{name}}`, becomes `{{name}}`.
            .replacingOccurrences(of: #"\{\{([#/]?[A-Za-z0-9_ -]+)\}(?!\})"#, with: "{{$1}}", options: .regularExpression)
            .replacingOccurrences(of: #"(?<!\{)\{([#/]?[A-Za-z0-9_ -]+)\}\}"#, with: "{{$1}}", options: .regularExpression)
        var rest = body[...]
        while let start = rest.range(of: "{{") {
            stack[stack.count - 1].parts.append(.text(String(rest[..<start.lowerBound])))
            guard let end = rest[start.upperBound...].range(of: "}}") else {
                throw TemplateProposalError.invalidTemplate("Unclosed placeholder.")
            }
            let name = rest[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespaces).lowercased()
            rest = rest[end.upperBound...]
            if name.hasPrefix("#") {
                let sectionName = String(name.dropFirst()).trimmingCharacters(in: .whitespaces)
                guard !sectionName.isEmpty else { throw TemplateProposalError.unknownPlaceholder(name) }
                stack.append((sectionID(for: sectionName), []))
            } else if name.hasPrefix("/") {
                guard stack.count > 1 else { throw TemplateProposalError.invalidTemplate("Unexpected section end.") }
                let closed = stack.removeLast()
                used.insert(closed.id)
                stack[stack.count - 1].parts.append(.block(closed.id, open: nil, close: nil, body: closed.parts))
            } else {
                // Only simple names are accepted; directive syntax and built-in token names
                // (which read the clipboard, selection, and so on) are rejected.
                let reserved: Set<String> = ["clipboard", "selection", "cursor", "date", "time", "random", "counter", "snippet", "image", "formula"]
                guard !name.isEmpty, !reserved.contains(name),
                      name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == " " || $0 == "-" })
                else {
                    throw TemplateProposalError.unknownPlaceholder(name)
                }
                let id = idsByName[name] ?? idsByName[TemplateSyntax.identifier(from: name)] ?? newItem(kind: .text, from: name)
                guard let item = items[id], item.kind != .optionalSection else {
                    throw TemplateProposalError.unknownPlaceholder(name)
                }
                used.insert(id)
                stack[stack.count - 1].parts.append(.item(id, original: nil))
            }
        }
        stack[stack.count - 1].parts.append(.text(String(rest)))
        guard stack.count == 1 else { throw TemplateProposalError.invalidTemplate("An optional section isn’t closed.") }
        var parts = stack[0].parts.filter { if case let .text(value) = $0 { return !value.isEmpty }; return true }

        // Fields the body didn't place go on their own lines at the end.
        for item in proposal.fields.compactMap({ idsByName[$0.id.lowercased()] }).compactMap({ items[$0] }) where !used.contains(item.id) {
            parts.append(.text("\n"))
            if item.kind == .optionalSection {
                parts.append(.block(item.id, open: nil, close: nil, body: [.text("\n\(item.field.label)\n")]))
            } else {
                parts.append(.item(item.id, original: nil))
            }
            used.insert(item.id)
        }

        let model = TemplateBuilderModel(parts: parts, items: items)
        let validation = model.validate()
        if let issue = validation.issues.first {
            throw TemplateProposalError.invalidTemplate(issue)
        }
        return model
    }

    // MARK: - Private

    struct SourceTextSpan {
        var range: NSRange
        var path: [Int]
    }

    static let controlDirectives: Set<String> = ["else", "endif", "endrepeat", "/optional"]

    static func innerDirective(_ raw: String) -> String {
        var value = raw
        if value.hasPrefix("{{") { value.removeFirst(2) }
        if value.hasSuffix("}}") { value.removeLast(2) }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func serialize(_ parts: [TemplateBuilderPart], path: [Int], offset: Int, spans: inout [SourceTextSpan]) -> String {
        var output = ""
        var position = offset
        for (index, part) in parts.enumerated() {
            let piece: String
            switch part {
            case let .text(value):
                spans.append(SourceTextSpan(range: NSRange(location: position, length: value.utf16.count), path: path + [index]))
                piece = value
            case let .raw(value):
                piece = value
            case let .item(id, original):
                guard let item = items[id] else { piece = original ?? ""; break }
                piece = (!item.isModified ? original : nil) ?? Self.directive(for: item)
            case let .block(id, open, close, body):
                guard let item = items[id] else { piece = ""; break }
                var ignored: [SourceTextSpan] = []
                if !item.isModified, let legacy = item.legacyOriginal,
                   serialize(body, path: [], offset: 0, spans: &ignored) == item.legacyBodySource {
                    piece = legacy
                    break
                }
                let usesOriginal = !item.isModified && open != nil
                let openText = usesOriginal ? open! : Self.openDirective(for: item)
                let closeText = usesOriginal ? (close ?? "") : Self.closeDirective(for: item)
                let bodyText = serialize(body, path: path + [index], offset: position + openText.utf16.count, spans: &spans)
                piece = openText + bodyText + closeText
            }
            output += piece
            position += piece.utf16.count
        }
        return output
    }

    static func directive(for item: TemplateBuilderItem) -> String {
        switch item.kind {
        case .formula:
            return "{{formula:\(cleanedExpression(item.expression))}}"
        case .nestedSnippet:
            return "{{snippet:\(cleanedExpression(item.nestedTrigger))}}"
        case .repeatSection, .condition, .optionalSection:
            return openDirective(for: item) + closeDirective(for: item)
        case .text, .paragraph, .dropdown, .checkbox, .date:
            return TemplateSyntax.directive(for: item.formField)
        }
    }

    static func openDirective(for item: TemplateBuilderItem) -> String {
        switch item.kind {
        case .repeatSection:
            let variable = item.repeatVariable.trimmingCharacters(in: .whitespaces)
            let expression = cleanedExpression(item.expression)
            return variable.isEmpty ? "{{repeat:\(expression)}}" : "{{repeat:\(expression) as \(cleanedExpression(variable))}}"
        case .condition:
            return "{{if:\(cleanedExpression(item.expression))}}"
        default:
            let marker = "\u{0}"
            let wrapped = TemplateSyntax.optionalSection(
                id: item.key,
                label: item.field.label,
                defaultOn: item.field.defaultValue?.lowercased() == "on",
                body: marker
            )
            return String(wrapped.components(separatedBy: marker).first ?? "")
        }
    }

    static func closeDirective(for item: TemplateBuilderItem) -> String {
        switch item.kind {
        case .repeatSection: "{{endrepeat}}"
        case .condition: "{{endif}}"
        default: "{{/optional}}"
        }
    }

    private static func cleanedExpression(_ value: String) -> String {
        value
            .replacingOccurrences(of: "}}", with: "} }")
            .replacingOccurrences(of: "{{", with: "{ {")
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func sanitized(_ value: String, limit: Int) -> String {
        String(value
            .replacingOccurrences(of: "{", with: "")
            .replacingOccurrences(of: "}", with: "")
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
            .prefix(limit))
    }

    static func uniqueKey(_ base: String, existing: Set<String>) -> String {
        guard existing.contains(base) else { return base }
        var number = 2
        while existing.contains("\(base)_\(number)") {
            number += 1
        }
        return "\(base)_\(number)"
    }

    static func newItem(_ kind: TemplateBuilderItemKind, existingKeys: Set<String>, ordinal: Int) -> TemplateBuilderItem {
        var number = max(ordinal, 1)
        while existingKeys.contains("\(kind.keyStem)\(number)") {
            number += 1
        }
        let key = "\(kind.keyStem)\(number)"
        let label = "New \(kind.label.lowercased())"
        var field = FormFieldDefinition(id: key, label: label, kind: .singleLine)
        var item = TemplateBuilderItem(kind: kind, field: field)
        switch kind {
        case .dropdown:
            field.options = ["Option 1", "Option 2"]
        case .checkbox:
            field.checkedText = "Yes"
            field.uncheckedText = "No"
        case .date:
            field.defaultValue = "today"
            field.format = "MMM d"
        case .repeatSection:
            item.expression = "3"
        case .condition:
            item.expression = "true"
        case .formula:
            item.expression = "1 + 1"
        default:
            break
        }
        item.field = field
        item.field = item.formField
        return item
    }

    private func lastText(in parts: [TemplateBuilderPart]) -> String? {
        guard let last = parts.last else { return nil }
        switch last {
        case let .text(value): return value
        default: return ""
        }
    }

    private func firstPath(of id: UUID) -> [Int]? {
        func search(_ parts: [TemplateBuilderPart], prefix: [Int]) -> [Int]? {
            for (index, part) in parts.enumerated() {
                switch part {
                case let .item(itemID, _) where itemID == id:
                    return prefix + [index]
                case let .block(blockID, _, _, body):
                    if blockID == id { return prefix + [index] }
                    if let found = search(body, prefix: prefix + [index]) { return found }
                default:
                    continue
                }
            }
            return nil
        }
        return search(parts, prefix: [])
    }

    private func part(at path: [Int]) -> TemplateBuilderPart? {
        var container = parts
        for (depth, index) in path.enumerated() {
            guard container.indices.contains(index) else { return nil }
            if depth == path.count - 1 { return container[index] }
            guard case let .block(_, _, _, body) = container[index] else { return nil }
            container = body
        }
        return nil
    }

    private func containerParts(at path: [Int]) -> [TemplateBuilderPart] {
        var container = parts
        for index in path {
            guard container.indices.contains(index), case let .block(_, _, _, body) = container[index] else { return [] }
            container = body
        }
        return container
    }

    private mutating func setContainerParts(_ newParts: [TemplateBuilderPart], at path: [Int]) {
        func replace(_ parts: [TemplateBuilderPart], path: ArraySlice<Int>) -> [TemplateBuilderPart] {
            guard let index = path.first else { return newParts }
            var copy = parts
            if case let .block(id, open, close, body) = copy[index] {
                copy[index] = .block(id, open: open, close: close, body: replace(body, path: path.dropFirst()))
            }
            return copy
        }
        parts = replace(parts, path: path[...])
    }

    private mutating func replacePart(at path: [Int], with replacement: [TemplateBuilderPart]) {
        guard let last = path.last else { return }
        var container = containerParts(at: Array(path.dropLast()))
        guard container.indices.contains(last) else { return }
        container.replaceSubrange(last...last, with: replacement)
        setContainerParts(container, at: Array(path.dropLast()))
    }

    private static func removing(_ id: UUID, from parts: [TemplateBuilderPart]) -> [TemplateBuilderPart] {
        var result: [TemplateBuilderPart] = []
        for part in parts {
            switch part {
            case let .item(itemID, _) where itemID == id:
                // Drop the line break that only separated the removed item.
                if case let .text(previous)? = result.last, previous.hasSuffix("\n") {
                    result[result.count - 1] = .text(String(previous.dropLast()))
                }
            case let .block(blockID, _, _, _) where blockID == id:
                if case let .text(previous)? = result.last, previous.hasSuffix("\n") {
                    result[result.count - 1] = .text(String(previous.dropLast()))
                }
            case let .block(blockID, open, close, body):
                result.append(.block(blockID, open: open, close: close, body: removing(id, from: body)))
            default:
                result.append(part)
            }
        }
        return result.filter { if case let .text(value) = $0 { return !value.isEmpty }; return true }
    }

    // MARK: Loader

    private struct Loader {
        var items: [UUID: TemplateBuilderItem] = [:]
        var fieldIDsByKey: [String: UUID] = [:]

        mutating func parse(
            _ source: Substring,
            terminators: Set<String>,
            depth: Int
        ) -> (parts: [TemplateBuilderPart], remainder: Substring, close: String?) {
            var parts: [TemplateBuilderPart] = []
            var rest = source
            while !rest.isEmpty {
                guard let start = rest.range(of: "{{"), let end = rest[start.upperBound...].range(of: "}}") else {
                    parts.append(.text(String(rest)))
                    return (parts, "", nil)
                }
                if start.lowerBound > rest.startIndex {
                    parts.append(.text(String(rest[..<start.lowerBound])))
                }
                let raw = String(rest[start.lowerBound..<end.upperBound])
                let directive = String(rest[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let after = rest[end.upperBound...]

                if terminators.contains(directive) {
                    return (parts, after, raw)
                }

                if depth < 32, directive.hasPrefix("#optional"),
                   case let .optionalSection(section)? = TemplateParser.parse(raw + "{{/optional}}").tokens.first {
                    let body = parse(after, terminators: ["/optional"], depth: depth + 1)
                    let item = TemplateBuilderItem(
                        kind: .optionalSection,
                        field: FormFieldDefinition(id: section.id, label: section.label, kind: .optionalSection, defaultValue: section.defaultValue),
                        isNew: false
                    )
                    items[item.id] = item
                    parts.append(.block(item.id, open: raw, close: body.close, body: body.parts))
                    rest = body.remainder
                    continue
                }

                if depth < 32, directive.hasPrefix("if:") {
                    let body = parse(after, terminators: ["endif"], depth: depth + 1)
                    let item = TemplateBuilderItem(
                        kind: .condition,
                        field: FormFieldDefinition(id: "condition", label: "Condition", kind: .singleLine),
                        expression: String(directive.dropFirst(3)).trimmingCharacters(in: .whitespaces),
                        isNew: false
                    )
                    items[item.id] = item
                    parts.append(.block(item.id, open: raw, close: body.close, body: body.parts))
                    rest = body.remainder
                    continue
                }

                if depth < 32, directive.hasPrefix("repeat:") {
                    let header = String(directive.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                    let components = header.components(separatedBy: " as ")
                    let body = parse(after, terminators: ["endrepeat"], depth: depth + 1)
                    let item = TemplateBuilderItem(
                        kind: .repeatSection,
                        field: FormFieldDefinition(id: "repeat", label: "Repeat", kind: .singleLine),
                        expression: components.first?.trimmingCharacters(in: .whitespaces) ?? "",
                        repeatVariable: components.count == 2 ? components[1].trimmingCharacters(in: .whitespaces) : "",
                        isNew: false
                    )
                    items[item.id] = item
                    parts.append(.block(item.id, open: raw, close: body.close, body: body.parts))
                    rest = body.remainder
                    continue
                }

                if directive.hasPrefix("optional:") || directive.hasPrefix("section:"),
                   case let .optionalSection(section)? = TemplateParser.parse(raw).tokens.first {
                    let prefixLength = directive.hasPrefix("optional:") ? 9 : 8
                    let components = String(directive.dropFirst(prefixLength)).split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
                    let bodySource = components.count == 3 ? String(components[2]) : ""
                    let body = parse(bodySource[...], terminators: [], depth: depth + 1)
                    var item = TemplateBuilderItem(
                        kind: .optionalSection,
                        field: FormFieldDefinition(id: section.id, label: section.label, kind: .optionalSection, defaultValue: section.defaultValue),
                        isNew: false
                    )
                    item.legacyOriginal = raw
                    item.legacyBodySource = bodySource
                    items[item.id] = item
                    parts.append(.block(item.id, open: nil, close: nil, body: body.parts))
                    rest = after
                    continue
                }

                if directive.hasPrefix("formula:") {
                    let item = TemplateBuilderItem(
                        kind: .formula,
                        field: FormFieldDefinition(id: "formula", label: "Formula", kind: .singleLine),
                        expression: String(directive.dropFirst(8)).trimmingCharacters(in: .whitespaces),
                        isNew: false
                    )
                    items[item.id] = item
                    parts.append(.item(item.id, original: raw))
                    rest = after
                    continue
                }

                if directive.hasPrefix("snippet:") {
                    let item = TemplateBuilderItem(
                        kind: .nestedSnippet,
                        field: FormFieldDefinition(id: "snippet", label: "Nested snippet", kind: .singleLine),
                        nestedTrigger: String(directive.dropFirst(8)).trimmingCharacters(in: .whitespaces),
                        isNew: false
                    )
                    items[item.id] = item
                    parts.append(.item(item.id, original: raw))
                    rest = after
                    continue
                }

                let isFieldDirective = ["field:", "choice:", "multi:", "check:"].contains { directive.hasPrefix($0) }
                    || (directive.hasPrefix("date:") && directive.contains("|"))
                if isFieldDirective {
                    let tokens = TemplateParser.parse(raw).tokens
                    if tokens.count == 1, case let .formField(field) = tokens[0] {
                        let kind = TemplateBuilderItemKind.kind(for: field)
                        if let existing = fieldIDsByKey[field.id], items[existing]?.kind == kind {
                            parts.append(.item(existing, original: raw))
                        } else {
                            let item = TemplateBuilderItem(
                                kind: kind,
                                field: field,
                                allowsMultipleSelection: field.kind == .multiSelect,
                                isNew: false
                            )
                            items[item.id] = item
                            fieldIDsByKey[field.id] = item.id
                            parts.append(.item(item.id, original: raw))
                        }
                        rest = after
                        continue
                    }
                }

                parts.append(.raw(raw))
                rest = after
            }
            return (parts, "", nil)
        }
    }
}

// MARK: - Property text

/// The builder's text forms of field properties, for example "Required · max 60" and
/// "+3 business days". Each round-trips through its parser.
public enum TemplateBuilderPropertyText {
    /// "Required · max 60", "Not in the past", or "None".
    public static func validationDescription(for field: FormFieldDefinition) -> String {
        var parts: [String] = []
        if field.isRequired { parts.append("Required") }
        if let maxLength = field.maxLength { parts.append("max \(maxLength)") }
        if let minimum = field.minimum, !minimum.isEmpty {
            parts.append(minimum.lowercased() == "today" ? "Not in the past" : "Not before \(minimum)")
        }
        if let pattern = field.pattern, !pattern.isEmpty { parts.append("pattern \(pattern)") }
        return parts.isEmpty ? "None" : parts.joined(separator: " · ")
    }

    /// Applies a validation description to `field`. Unrecognized parts are ignored.
    public static func applyValidation(_ text: String, to field: inout FormFieldDefinition) {
        var isRequired = false
        var maxLength: Int?
        var minimum: String?
        var pattern: String?
        for rawPart in text.components(separatedBy: CharacterSet(charactersIn: "·,;")) {
            let part = rawPart.trimmingCharacters(in: .whitespaces)
            let lower = part.lowercased()
            if lower.isEmpty || lower == "none" { continue }
            if lower == "required" {
                isRequired = true
            } else if lower.hasPrefix("max") {
                let digits = lower.filter(\.isNumber)
                maxLength = Int(digits)
            } else if lower.hasPrefix("pattern ") {
                pattern = String(part.dropFirst(8)).trimmingCharacters(in: .whitespaces)
            } else if ["not in the past", "no past dates", "min today", "today or later", "future"].contains(lower) {
                minimum = "today"
            } else if lower.hasPrefix("not before ") {
                minimum = String(part.dropFirst(11)).trimmingCharacters(in: .whitespaces)
            } else if lower.hasPrefix("min ") {
                minimum = String(part.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            }
        }
        field.isRequired = isRequired
        field.maxLength = maxLength
        field.minimum = field.kind == .date ? minimum : nil
        field.pattern = pattern
    }

    /// "+3 business days" for `+3bd`, "Today" for `today`; other values unchanged.
    public static func dateDefaultDescription(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "" }
        let lower = value.lowercased()
        switch lower {
        case "today": return "Today"
        case "tomorrow": return "Tomorrow"
        case "yesterday": return "Yesterday"
        default: break
        }
        guard let sign = lower.first, sign == "+" || sign == "-" else { return value }
        let body = lower.dropFirst()
        let digits = body.prefix { $0.isNumber }
        guard let amount = Int(digits) else { return value }
        let unit: String
        switch body.dropFirst(digits.count) {
        case "", "d": unit = amount == 1 ? "day" : "days"
        case "bd": unit = amount == 1 ? "business day" : "business days"
        case "w": unit = amount == 1 ? "week" : "weeks"
        case "m": unit = amount == 1 ? "month" : "months"
        default: return value
        }
        return "\(sign)\(amount) \(unit)"
    }

    /// Parses "+3 business days", "3 days", "+1w", or "Today" into a date default.
    public static func dateDefaultValue(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if TemplateSyntax.isDateOffset(trimmed) { return trimmed.lowercased() }
        let pattern = #"^([+-]?)\s*(\d+)\s*(business days?|business day|bd|days?|d|weeks?|w|months?|m)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let signRange = Range(match.range(at: 1), in: trimmed),
              let amountRange = Range(match.range(at: 2), in: trimmed),
              let unitRange = Range(match.range(at: 3), in: trimmed)
        else { return trimmed }
        let sign = trimmed[signRange] == "-" ? "-" : "+"
        let unitText = trimmed[unitRange].lowercased()
        let unit: String
        if unitText.hasPrefix("business") || unitText == "bd" {
            unit = "bd"
        } else if unitText.hasPrefix("w") {
            unit = "w"
        } else if unitText.hasPrefix("m") {
            unit = "m"
        } else {
            unit = "d"
        }
        return "\(sign)\(trimmed[amountRange])\(unit)"
    }
}
