import Foundation

public indirect enum SnippetToken: Codable, Equatable, Sendable {
    case text(String)
    case cursor
    case variable(String)
    case formField(FormFieldDefinition)
    case optionalSection(OptionalSectionDefinition)
    case date(DateTokenDefinition)
    case clipboard
    case selection
    case nestedSnippet(NestedSnippetReference)
    case randomChoice([String])
    case counter(String)
    case image(UUID)
    case formula(String)
    case conditional(expression: String, thenTokens: [SnippetToken], elseTokens: [SnippetToken])
    case repeatSection(expression: String, variable: String, tokens: [SnippetToken])
    case validation(expression: String, message: String)
}

public enum FormFieldKind: String, Codable, CaseIterable, Sendable {
    case singleLine
    case multiLine
    case dropdown
    case multiSelect
    case date
    case optionalSection
    case checkbox
}

public struct FormFieldDefinition: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var kind: FormFieldKind
    public var options: [String]
    public var isRequired: Bool
    /// A literal value, `profile.<key>` for a profile variable, or for dates `today` / `+3d` / `+3bd`.
    public var defaultValue: String?
    public var helpText: String?
    public var placeholder: String?
    /// Output format for date fields, in `DateFormatter` syntax. Defaults to `MMM d`.
    public var format: String?
    /// Maximum length for text fields.
    public var maxLength: Int?
    /// A regular expression the whole value must match.
    public var pattern: String?
    /// Earliest allowed date: `today`, or a `yyyy-MM-dd` date.
    public var minimum: String?
    /// Sensitive values are never remembered between insertions.
    public var isSensitive: Bool
    /// Checkbox output when on, and when off.
    public var checkedText: String?
    public var uncheckedText: String?
    /// For fields inside an optional section: the section that must be on for the field to show.
    public var parentSectionID: String?

    public init(
        id: String,
        label: String,
        kind: FormFieldKind,
        options: [String] = [],
        isRequired: Bool = false,
        defaultValue: String? = nil,
        helpText: String? = nil,
        placeholder: String? = nil,
        format: String? = nil,
        maxLength: Int? = nil,
        pattern: String? = nil,
        minimum: String? = nil,
        isSensitive: Bool = false,
        checkedText: String? = nil,
        uncheckedText: String? = nil,
        parentSectionID: String? = nil
    ) {
        self.id = id
        self.label = label
        self.kind = kind
        self.options = options
        self.isRequired = isRequired
        self.defaultValue = defaultValue
        self.helpText = helpText
        self.placeholder = placeholder
        self.format = format
        self.maxLength = maxLength
        self.pattern = pattern
        self.minimum = minimum
        self.isSensitive = isSensitive
        self.checkedText = checkedText
        self.uncheckedText = uncheckedText
        self.parentSectionID = parentSectionID
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, kind, options, isRequired, defaultValue, helpText, placeholder, format
        case maxLength, pattern, minimum, isSensitive, checkedText, uncheckedText, parentSectionID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? id
        kind = try container.decodeIfPresent(FormFieldKind.self, forKey: .kind) ?? .singleLine
        options = try container.decodeIfPresent([String].self, forKey: .options) ?? []
        isRequired = try container.decodeIfPresent(Bool.self, forKey: .isRequired) ?? false
        defaultValue = try container.decodeIfPresent(String.self, forKey: .defaultValue)
        helpText = try container.decodeIfPresent(String.self, forKey: .helpText)
        placeholder = try container.decodeIfPresent(String.self, forKey: .placeholder)
        format = try container.decodeIfPresent(String.self, forKey: .format)
        maxLength = try container.decodeIfPresent(Int.self, forKey: .maxLength)
        pattern = try container.decodeIfPresent(String.self, forKey: .pattern)
        minimum = try container.decodeIfPresent(String.self, forKey: .minimum)
        isSensitive = try container.decodeIfPresent(Bool.self, forKey: .isSensitive) ?? false
        checkedText = try container.decodeIfPresent(String.self, forKey: .checkedText)
        uncheckedText = try container.decodeIfPresent(String.self, forKey: .uncheckedText)
        parentSectionID = try container.decodeIfPresent(String.self, forKey: .parentSectionID)
    }

    /// The profile variable key a `profile.<key>` default refers to.
    public var profileDefaultKey: String? {
        guard let defaultValue, defaultValue.hasPrefix("profile.") else { return nil }
        let key = String(defaultValue.dropFirst("profile.".count))
        return key.isEmpty ? nil : key
    }

    /// The date output format, with the design's default.
    public var resolvedDateFormat: String {
        let trimmed = format?.trimmingCharacters(in: .whitespaces) ?? ""
        return trimmed.isEmpty ? "MMM d" : trimmed
    }
}

public struct OptionalSectionDefinition: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var tokens: [SnippetToken]
    /// `on` or `off`, from `{{#optional id|default=on}}`.
    public var defaultValue: String?

    public init(id: String, label: String, tokens: [SnippetToken], defaultValue: String? = nil) {
        self.id = id
        self.label = label
        self.tokens = tokens
        self.defaultValue = defaultValue
    }
}

public struct DateTokenDefinition: Codable, Equatable, Sendable {
    public var format: String
    public var relativeOffsetDays: Int
    public var relativeOffsetMonths: Int

    public init(format: String = "yyyy-MM-dd", relativeOffsetDays: Int = 0, relativeOffsetMonths: Int = 0) {
        self.format = format
        self.relativeOffsetDays = relativeOffsetDays
        self.relativeOffsetMonths = relativeOffsetMonths
    }

    private enum CodingKeys: String, CodingKey {
        case format
        case relativeOffsetDays
        case relativeOffsetMonths
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decodeIfPresent(String.self, forKey: .format) ?? "yyyy-MM-dd"
        relativeOffsetDays = try container.decodeIfPresent(Int.self, forKey: .relativeOffsetDays) ?? 0
        relativeOffsetMonths = try container.decodeIfPresent(Int.self, forKey: .relativeOffsetMonths) ?? 0
    }
}

public struct NestedSnippetReference: Codable, Equatable, Sendable {
    public var snippetID: UUID?
    public var trigger: String?

    public init(snippetID: UUID? = nil, trigger: String? = nil) {
        self.snippetID = snippetID
        self.trigger = trigger
    }
}

public struct TemplateValidationIssue: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var message: String
    public var severity: ExpansionDiagnosticSeverity

    public init(id: UUID = UUID(), message: String, severity: ExpansionDiagnosticSeverity = .warning) {
        self.id = id
        self.message = message
        self.severity = severity
    }
}

public struct TemplateParseResult: Codable, Equatable, Sendable {
    public var tokens: [SnippetToken]
    public var issues: [TemplateValidationIssue]

    public init(tokens: [SnippetToken], issues: [TemplateValidationIssue] = []) {
        self.tokens = tokens
        self.issues = issues
    }
}

public enum TemplateParser {
    private static let maximumBlockDepth = 64

    /// Parses a template. `knownReferences` names values supplied at render time (for example
    /// named regex captures); a bare `{{name}}` in that set becomes a value reference, and any
    /// other bare token stays literal text.
    public static func parse(_ markdown: String, knownReferences: Set<String> = []) -> TemplateParseResult {
        if markdown.contains("{{if:") || markdown.contains("{{repeat:") || markdown.contains("{{#optional") {
            return parseBlocks(markdown, knownReferences: knownReferences)
        }
        var tokens: [SnippetToken] = []
        var issues: [TemplateValidationIssue] = []
        var index = markdown.startIndex

        while index < markdown.endIndex {
            guard let start = markdown[index...].range(of: "{{") else {
                appendText(String(markdown[index...]), to: &tokens)
                break
            }

            appendText(String(markdown[index..<start.lowerBound]), to: &tokens)

            guard let end = markdown[start.upperBound...].range(of: "}}") else {
                appendText(String(markdown[start.lowerBound...]), to: &tokens)
                issues.append(TemplateValidationIssue(message: "Unclosed template token."))
                break
            }

            let directive = String(markdown[start.upperBound..<end.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let token = token(for: directive, knownReferences: knownReferences) {
                tokens.append(token)
            } else {
                appendText(String(markdown[start.lowerBound..<end.upperBound]), to: &tokens)
                issues.append(TemplateValidationIssue(message: "Unsupported template token: \(directive)."))
            }

            index = end.upperBound
        }

        return TemplateParseResult(tokens: tokens, issues: issues)
    }

    private static func parseBlocks(_ markdown: String, knownReferences: Set<String>) -> TemplateParseResult {
        var issues: [TemplateValidationIssue] = []
        func sequence(
            _ source: Substring,
            terminators: Set<String>,
            depth: Int
        ) -> (tokens: [SnippetToken], remainder: Substring, terminator: String?) {
            var tokens: [SnippetToken] = []
            guard depth <= maximumBlockDepth else {
                appendText(String(source), to: &tokens)
                issues.append(.init(message: "Template block nesting limit exceeded."))
                return (tokens, "", nil)
            }
            var rest = source
            while !rest.isEmpty {
                guard let start = rest.range(of: "{{"), let end = rest[start.upperBound...].range(of: "}}") else {
                    appendText(String(rest), to: &tokens); return (tokens, "", nil)
                }
                appendText(String(rest[..<start.lowerBound]), to: &tokens)
                let directive = String(rest[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let after = rest[end.upperBound...]
                if terminators.contains(directive) { return (tokens, after, directive) }
                if directive.hasPrefix("if:") {
                    let expression = String(directive.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    let thenPart = sequence(after, terminators: ["else", "endif"], depth: depth + 1)
                    var elseTokens: [SnippetToken] = []
                    var finalRemainder = thenPart.remainder
                    if thenPart.terminator == "else" {
                        let elsePart = sequence(thenPart.remainder, terminators: ["endif"], depth: depth + 1)
                        elseTokens = elsePart.tokens; finalRemainder = elsePart.remainder
                        if elsePart.terminator == nil { issues.append(.init(message: "Unclosed if block.")) }
                    } else if thenPart.terminator == nil { issues.append(.init(message: "Unclosed if block.")) }
                    tokens.append(.conditional(expression: expression, thenTokens: thenPart.tokens, elseTokens: elseTokens))
                    rest = finalRemainder; continue
                }
                if directive.hasPrefix("repeat:") {
                    let body = String(directive.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                    let parts = body.components(separatedBy: " as ")
                    let expression = parts.first?.trimmingCharacters(in: .whitespaces) ?? ""
                    let variable = parts.count == 2 ? parts[1].trimmingCharacters(in: .whitespaces) : "item"
                    let repeated = sequence(after, terminators: ["endrepeat"], depth: depth + 1)
                    if repeated.terminator == nil { issues.append(.init(message: "Unclosed repeat block.")) }
                    tokens.append(.repeatSection(expression: expression, variable: variable, tokens: repeated.tokens))
                    rest = repeated.remainder; continue
                }
                if directive.hasPrefix("#optional") {
                    let header = String(directive.dropFirst("#optional".count)).trimmingCharacters(in: .whitespaces)
                    let body = sequence(after, terminators: ["/optional"], depth: depth + 1)
                    if body.terminator == nil { issues.append(.init(message: "Unclosed optional section.")) }
                    if let section = optionalBlock(header: header, tokens: body.tokens) {
                        tokens.append(.optionalSection(section))
                    } else {
                        issues.append(.init(message: "Optional section needs a name."))
                        tokens.append(contentsOf: body.tokens)
                    }
                    rest = body.remainder; continue
                }
                if ["else", "endif", "endrepeat", "/optional"].contains(directive) {
                    issues.append(.init(message: "Unexpected template terminator: \(directive)."))
                    rest = after; continue
                }
                if let token = token(for: directive, knownReferences: knownReferences) { tokens.append(token) }
                else { appendText(String(rest[start.lowerBound..<end.upperBound]), to: &tokens); issues.append(.init(message: "Unsupported template token: \(directive).")) }
                rest = after
            }
            return (tokens, "", nil)
        }
        let result = sequence(markdown[...], terminators: [], depth: 0)
        return TemplateParseResult(tokens: result.tokens, issues: issues)
    }

    public static func formFields(in markdown: String) -> [FormFieldDefinition] {
        formFields(in: parse(markdown).tokens)
    }

    public static func formFields(in tokens: [SnippetToken]) -> [FormFieldDefinition] {
        var fields: [FormFieldDefinition] = []

        func appendUnique(_ field: FormFieldDefinition) {
            if !fields.contains(where: { $0.id == field.id }) {
                fields.append(field)
            }
        }

        for token in tokens {
            switch token {
            case let .formField(field):
                appendUnique(field)
            case let .optionalSection(section):
                appendUnique(FormFieldDefinition(
                    id: section.id,
                    label: section.label,
                    kind: .optionalSection,
                    isRequired: false,
                    defaultValue: section.defaultValue
                ))
                for var field in formFields(in: section.tokens) {
                    if field.parentSectionID == nil {
                        field.parentSectionID = section.id
                    }
                    appendUnique(field)
                }
            case let .conditional(_, thenTokens, elseTokens):
                for field in formFields(in: thenTokens) + formFields(in: elseTokens) { appendUnique(field) }
            case let .repeatSection(_, _, repeatedTokens):
                for field in formFields(in: repeatedTokens) { appendUnique(field) }
            default:
                break
            }
        }

        return fields
    }

    private static func appendText(_ text: String, to tokens: inout [SnippetToken]) {
        guard !text.isEmpty else { return }
        let parts = text.components(separatedBy: CursorHint.marker)
        for (offset, part) in parts.enumerated() {
            if !part.isEmpty {
                tokens.append(.text(part))
            }
            if offset < parts.count - 1 {
                tokens.append(.cursor)
            }
        }
    }

    private static func token(for directive: String, knownReferences: Set<String> = []) -> SnippetToken? {
        if directive == "clipboard" {
            return .clipboard
        }
        if directive.hasPrefix("profile."), isIdentifierPath(String(directive.dropFirst("profile.".count))) {
            return .variable(directive)
        }
        if directive.hasPrefix("choice:") {
            return propertyField(String(directive.dropFirst("choice:".count)), kind: .dropdown)
        }
        if directive.hasPrefix("multi:") {
            return propertyField(String(directive.dropFirst("multi:".count)), kind: .multiSelect)
        }
        if directive.hasPrefix("check:") {
            return propertyField(String(directive.dropFirst("check:".count)), kind: .checkbox)
        }
        if directive.hasPrefix("date:"), directive.contains("|") {
            return propertyField(String(directive.dropFirst("date:".count)), kind: .date)
        }
        if knownReferences.contains(directive), isIdentifierPath(directive) {
            return .variable(directive)
        }
        if directive == "selection" {
            return .selection
        }
        if directive == "app.name" || directive == "app.bundle" {
            return .variable(directive)
        }
        if directive == "date" || directive.hasPrefix("date:") || directive.hasPrefix("date+") || directive.hasPrefix("date-") {
            return dateToken(for: directive)
        }
        if directive == "time" || directive.hasPrefix("time:") {
            let format = directive == "time"
                ? BuiltInSnippetCatalog.defaultTimeFormat
                : String(directive.dropFirst("time:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return .date(DateTokenDefinition(format: format.isEmpty ? BuiltInSnippetCatalog.defaultTimeFormat : format))
        }
        if directive.hasPrefix("var:") {
            let name = String(directive.dropFirst("var:".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? nil : .variable(name)
        }
        if directive.hasPrefix("field:") {
            let raw = String(directive.dropFirst("field:".count))
            return usesPropertySyntax(raw)
                ? propertyField(raw, kind: .singleLine)
                : formFieldToken(for: raw)
        }
        if directive.hasPrefix("optional:") || directive.hasPrefix("section:") {
            let prefix = directive.hasPrefix("optional:") ? "optional:" : "section:"
            return optionalSectionToken(for: String(directive.dropFirst(prefix.count)))
        }
        if directive.hasPrefix("random:") {
            let choices = String(directive.dropFirst("random:".count))
                .split(separator: "|")
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return choices.isEmpty ? nil : .randomChoice(choices)
        }
        if directive.hasPrefix("counter:") {
            let name = String(directive.dropFirst("counter:".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? nil : .counter(name)
        }
        if directive.hasPrefix("snippet:") {
            let trigger = String(directive.dropFirst("snippet:".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return trigger.isEmpty ? nil : .nestedSnippet(NestedSnippetReference(trigger: trigger))
        }
        if directive.hasPrefix("image:"), let id = UUID(uuidString: String(directive.dropFirst(6)).trimmingCharacters(in: .whitespaces)) {
            return .image(id)
        }
        if directive.hasPrefix("formula:") {
            let expression = String(directive.dropFirst(8)).trimmingCharacters(in: .whitespaces)
            return expression.isEmpty ? nil : .formula(expression)
        }
        if directive.hasPrefix("validate:") {
            let parts = String(directive.dropFirst(9)).split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            return .validation(expression: parts[0].trimmingCharacters(in: .whitespaces), message: parts[1].trimmingCharacters(in: .whitespaces))
        }

        return nil
    }

    private static func dateToken(for directive: String) -> SnippetToken? {
        guard directive.hasPrefix("date") else { return nil }
        let remainder = String(directive.dropFirst("date".count))
        guard !remainder.isEmpty else {
            return .date(DateTokenDefinition())
        }

        if remainder.hasPrefix(":") {
            let format = String(remainder.dropFirst())
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return .date(DateTokenDefinition(format: format.isEmpty ? "yyyy-MM-dd" : format))
        }

        guard let sign = remainder.first, sign == "+" || sign == "-" else {
            return nil
        }

        let digits = remainder.dropFirst().prefix { $0.isNumber }
        guard let days = Int(digits), !digits.isEmpty else {
            return nil
        }

        let offset = sign == "-" ? -days : days
        let formatStart = remainder.index(remainder.startIndex, offsetBy: 1 + digits.count)
        var formatRemainder = String(remainder[formatStart...])
        if formatRemainder.hasPrefix("month") {
            formatRemainder.removeFirst("month".count)
            let format = formatRemainder.hasPrefix(":")
                ? String(formatRemainder.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
                : ""
            return .date(DateTokenDefinition(
                format: format.isEmpty ? "yyyy-MM-dd" : format,
                relativeOffsetMonths: offset
            ))
        }
        let format = formatRemainder.hasPrefix(":")
            ? String(formatRemainder.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        return .date(DateTokenDefinition(
            format: format.isEmpty ? "yyyy-MM-dd" : format,
            relativeOffsetDays: offset
        ))
    }

    private static func formFieldToken(for raw: String) -> SnippetToken? {
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard let id = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
            return nil
        }

        let label = parts.dropFirst().first?.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = parts.count >= 3 ? fieldKind(for: parts[2]) : .singleLine
        let options = parts.count >= 4 ? fieldOptions(from: parts[3]) : []

        return .formField(FormFieldDefinition(
            id: id,
            label: label?.isEmpty == false ? label! : id,
            kind: kind,
            options: options,
            isRequired: true
        ))
    }

    private static func optionalSectionToken(for raw: String) -> SnippetToken? {
        let parts = raw.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard let id = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
            return nil
        }

        let label = parts.dropFirst().first?.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = parts.dropFirst(2).first ?? ""

        return .optionalSection(OptionalSectionDefinition(
            id: id,
            label: label?.isEmpty == false ? label! : id,
            tokens: parse(body).tokens
        ))
    }

    // MARK: Property syntax

    /// `id|flag|key=value|…`: a pipe before any colon marks the property form of a field.
    private static func usesPropertySyntax(_ raw: String) -> Bool {
        guard let pipe = raw.firstIndex(of: "|") else { return false }
        guard let colon = raw.firstIndex(of: ":") else { return true }
        return pipe < colon
    }

    /// Parses `id|positional|key=value|flag` into a field of `kind`.
    private static func propertyField(_ raw: String, kind baseKind: FormFieldKind) -> SnippetToken? {
        let segments = splitProperties(raw)
        guard let id = segments.first?.trimmingCharacters(in: .whitespaces), isIdentifierPath(id) else {
            return nil
        }

        var field = FormFieldDefinition(
            id: id,
            label: TemplateSyntax.humanizedLabel(for: id),
            kind: baseKind,
            isRequired: false
        )
        var positional: [String] = []

        for segment in segments.dropFirst() {
            let trimmed = segment.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if let equals = trimmed.firstIndex(of: "=") {
                let key = trimmed[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
                let value = String(trimmed[trimmed.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
                switch key {
                case "label": field.label = value.isEmpty ? field.label : value
                case "default": field.defaultValue = value
                case "help": field.helpText = value
                case "placeholder": field.placeholder = value
                case "format": field.format = value
                case "max": field.maxLength = Int(value)
                case "pattern": field.pattern = value
                case "min": field.minimum = value
                case "on": field.checkedText = value
                case "off": field.uncheckedText = value
                case "options": field.options = splitOptions(value)
                default: break
                }
                continue
            }
            switch trimmed.lowercased() {
            case "required": field.isRequired = true
            case "optional": field.isRequired = false
            case "sensitive": field.isSensitive = true
            case "multiline", "paragraph":
                if field.kind == .singleLine { field.kind = .multiLine }
            default: positional.append(trimmed)
            }
        }

        switch field.kind {
        case .dropdown, .multiSelect:
            if field.options.isEmpty, let first = positional.first {
                field.options = splitOptions(first)
            }
        case .date:
            for value in positional {
                if field.defaultValue == nil, TemplateSyntax.isDateOffset(value) {
                    field.defaultValue = value
                } else if field.format == nil {
                    field.format = value
                }
            }
        default:
            break
        }

        return .formField(field)
    }

    /// `#optional id|label=…|default=on`.
    private static func optionalBlock(header: String, tokens: [SnippetToken]) -> OptionalSectionDefinition? {
        let segments = splitProperties(header)
        guard let id = segments.first?.trimmingCharacters(in: .whitespaces), isIdentifierPath(id) else {
            return nil
        }
        var label = TemplateSyntax.humanizedLabel(for: id)
        var defaultValue: String?
        for segment in segments.dropFirst() {
            let trimmed = segment.trimmingCharacters(in: .whitespaces)
            guard let equals = trimmed.firstIndex(of: "=") else { continue }
            let key = trimmed[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(trimmed[trimmed.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
            if key == "label", !value.isEmpty { label = value }
            if key == "default" { defaultValue = value }
        }
        return OptionalSectionDefinition(id: id, label: label, tokens: tokens, defaultValue: defaultValue)
    }

    /// Splits on unescaped `|`; `\|` stays a literal pipe.
    private static func splitProperties(_ raw: String) -> [String] {
        var segments: [String] = []
        var current = ""
        var isEscaped = false
        for character in raw {
            if isEscaped {
                current.append(character)
                isEscaped = false
            } else if character == "\\" {
                isEscaped = true
            } else if character == "|" {
                segments.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        if isEscaped { current.append("\\") }
        segments.append(current)
        return segments
    }

    private static func splitOptions(_ value: String) -> [String] {
        value
            .split(separator: ",")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Letters, digits, `_`, and `-`, with dots between segments, starting with a letter or `_`.
    static func isIdentifierPath(_ value: String) -> Bool {
        guard let first = value.first, first.isLetter || first == "_" else { return false }
        return value.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { segment in
            !segment.isEmpty && segment.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        }
    }

    private static func fieldKind(for value: String) -> FormFieldKind {
        let normalized = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }

        switch normalized {
        case "multiline", "textarea", "longtext":
            return .multiLine
        case "dropdown", "select", "choice":
            return .dropdown
        case "multiselect", "multiple", "checkboxes":
            return .multiSelect
        case "date", "datepicker":
            return .date
        case "optional", "optionalsection":
            return .optionalSection
        default:
            return .singleLine
        }
    }

    private static func fieldOptions(from value: String) -> [String] {
        value
            .split(separator: "|")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

public enum TemplateRenderer {
    private static let maximumRenderDepth = 64
    private static let maximumRenderOperations = 100_000

    public static func render(
        tokens: [SnippetToken],
        context: ExpansionContext = .preview,
        assets: [SnippetAsset] = [],
        nestedSnippetRenderer: ((NestedSnippetReference) -> RenderedInsertion)? = nil
    ) -> RenderedInsertion {
        render(
            tokens: tokens,
            context: context,
            assets: assets,
            nestedSnippetRenderer: nestedSnippetRenderer,
            depth: 0,
            budget: TemplateRenderBudget(remainingOperations: maximumRenderOperations)
        )
    }

    private static func render(
        tokens: [SnippetToken],
        context: ExpansionContext,
        assets: [SnippetAsset],
        nestedSnippetRenderer: ((NestedSnippetReference) -> RenderedInsertion)?,
        depth: Int,
        budget: TemplateRenderBudget
    ) -> RenderedInsertion {
        guard depth <= maximumRenderDepth else {
            return RenderedInsertion(text: "", warnings: ["Template render nesting limit exceeded."])
        }
        var text = ""
        var cursorOffset: Int?
        var warnings: [String] = []
        var requiredFormIDs: [String] = []
        var contentSegments: [RenderedContentSegment] = []
        var validationErrors: [String] = []

        func append(_ value: String) {
            text += value
            if !value.isEmpty { contentSegments.append(.text(value)) }
        }
        func merge(_ rendered: RenderedInsertion) {
            text += rendered.text
            contentSegments += rendered.contentSegments.isEmpty && !rendered.text.isEmpty ? [.text(rendered.text)] : rendered.contentSegments
            warnings += rendered.warnings
            validationErrors += rendered.validationErrors
            appendRequiredFormIDs(rendered.requiredFormIDs)
        }

        func appendRequiredFormIDs(_ ids: [String]) {
            for id in ids where !requiredFormIDs.contains(id) {
                requiredFormIDs.append(id)
            }
        }

        for token in tokens {
            guard budget.consume() else {
                warnings.append("Template render work limit exceeded.")
                break
            }
            switch token {
            case let .text(value):
                append(value)
            case .cursor:
                cursorOffset = text.count
            case let .variable(name):
                if let value = variableValue(name, context: context) {
                    append(value)
                } else {
                    warnings.append("Variable \(name) is not available.")
                }
            case let .formField(field):
                if let value = context.mockedValues[field.id] {
                    append(TemplateSyntax.renderedValue(value, for: field, context: context))
                    validationErrors += TemplateSyntax.validationErrors(value, for: field, context: context)
                } else {
                    // Every unfilled field is collected by the fill-in form; `isRequired` decides
                    // whether the form may submit it empty.
                    if !requiredFormIDs.contains(field.id) {
                        requiredFormIDs.append(field.id)
                    }
                    warnings.append("Form field \(field.label) requires a value.")
                }
            case let .optionalSection(section):
                if context.mockedValues[section.id] == "true" {
                    let rendered = render(
                        tokens: section.tokens,
                        context: context,
                        assets: assets,
                        nestedSnippetRenderer: nestedSnippetRenderer,
                        depth: depth + 1,
                        budget: budget
                    )
                    merge(rendered)
                } else if context.mockedValues[section.id] == "false" {
                    break
                } else {
                    if !requiredFormIDs.contains(section.id) {
                        requiredFormIDs.append(section.id)
                    }
                    warnings.append("Optional section \(section.label) requires a choice.")
                }
            case let .date(definition):
                append(formattedDate(definition, context: context))
            case .clipboard:
                if let clipboardText = context.clipboardText {
                    append(clipboardText)
                    warnings.append("Clipboard text was read from the expansion context.")
                } else {
                    warnings.append("Clipboard text is not available in the expansion context.")
                }
            case .selection:
                if let selectedText = context.selectedText {
                    append(selectedText)
                    warnings.append("Selected text was read from the expansion context.")
                } else {
                    warnings.append("Selected text is not available in the expansion context.")
                }
            case let .nestedSnippet(reference):
                if let nestedSnippetRenderer {
                    let nested = nestedSnippetRenderer(reference)
                    if cursorOffset == nil, let nestedCursorOffset = nested.cursorOffset {
                        cursorOffset = text.count + nestedCursorOffset
                    }
                    merge(nested)
                } else {
                    warnings.append("Nested snippet \(reference.trigger ?? reference.snippetID?.uuidString ?? "reference") requires library rendering support.")
                }
            case let .randomChoice(choices):
                append(context.mockedValues["randomChoice"] ?? choices.first ?? "")
            case let .counter(name):
                append(context.mockedValues["counter:\(name)"] ?? context.userVariables["counter:\(name)"] ?? "1")
            case let .image(id):
                if let asset = assets.first(where: { $0.id == id }) {
                    contentSegments.append(.image(asset))
                    text += asset.accessibilityDescription.isEmpty ? "[Image]" : asset.accessibilityDescription
                } else {
                    append("[Image]")
                    warnings.append("Image asset \(id.uuidString) is missing.")
                }
            case let .formula(expression):
                do { append(try TemplateExpressionEvaluator.evaluate(expression, variables: context.mockedValues.merging(context.userVariables) { a, _ in a }).stringValue) }
                catch { warnings.append(error.localizedDescription) }
            case let .conditional(expression, thenTokens, elseTokens):
                do {
                    let condition = try TemplateExpressionEvaluator.evaluate(expression, variables: context.mockedValues.merging(context.userVariables) { a, _ in a }).boolValue
                    let rendered = render(
                        tokens: condition ? thenTokens : elseTokens,
                        context: context,
                        assets: assets,
                        nestedSnippetRenderer: nestedSnippetRenderer,
                        depth: depth + 1,
                        budget: budget
                    )
                    merge(rendered)
                } catch { warnings.append(error.localizedDescription) }
            case let .repeatSection(expression, variable, repeatedTokens):
                do {
                    let value = try TemplateExpressionEvaluator.evaluate(expression, variables: context.mockedValues.merging(context.userVariables) { a, _ in a })
                    let values: [TemplateValue]
                    if case .number(let count) = value {
                        guard count.isFinite else {
                            warnings.append("Repeat count must be a finite number.")
                            break
                        }
                        let boundedCount = min(max(count.rounded(.towardZero), 0), 100)
                        values = (0..<Int(boundedCount)).map { .number(Double($0 + 1)) }
                    }
                    else if case .list(let list) = value { values = Array(list.prefix(100)) }
                    else { values = [.string(value.stringValue)] }
                    for value in values {
                        var repeatedContext = context; repeatedContext.mockedValues[variable] = value.stringValue
                        let rendered = render(
                            tokens: repeatedTokens,
                            context: repeatedContext,
                            assets: assets,
                            nestedSnippetRenderer: nestedSnippetRenderer,
                            depth: depth + 1,
                            budget: budget
                        )
                        merge(rendered)
                        if text.utf8.count > 1_048_576 { warnings.append("Rendered output exceeded 1 MiB and was truncated."); break }
                    }
                } catch { warnings.append(error.localizedDescription) }
            case let .validation(expression, message):
                do { if !(try TemplateExpressionEvaluator.evaluate(expression, variables: context.mockedValues.merging(context.userVariables) { a, _ in a }).boolValue) { validationErrors.append(message) } }
                catch { validationErrors.append(error.localizedDescription) }
            }
        }

        if text.utf8.count > 1_048_576 {
            text = String(text.prefix(1_048_576))
            contentSegments = [.text(text)]
            warnings.append("Rendered output exceeded 1 MiB and was truncated.")
        }
        return RenderedInsertion(
            text: text,
            cursorOffset: cursorOffset,
            warnings: warnings,
            requiredFormIDs: requiredFormIDs,
            contentSegments: contentSegments,
            validationErrors: validationErrors
        )
    }

    private static func variableValue(_ name: String, context: ExpansionContext) -> String? {
        if let mocked = context.mockedValues[name] {
            return mocked
        }
        if let value = context.userVariables[name] {
            return value
        }

        switch name {
        case "app.name":
            return context.focusedApplication?.processName
        case "app.bundle":
            return context.focusedApplication?.bundleIdentifier
        default:
            return nil
        }
    }

    private static func formattedDate(_ definition: DateTokenDefinition, context: ExpansionContext) -> String {
        var calendar = Calendar.current
        calendar.locale = Locale(identifier: context.localeIdentifier)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: context.localeIdentifier)
        formatter.calendar = calendar
        formatter.dateFormat = definition.format
        var date = context.currentDate
        if definition.relativeOffsetMonths != 0 {
            date = dateByAddingMonthsClamped(definition.relativeOffsetMonths, to: date, calendar: calendar)
        }
        date = calendar.date(byAdding: .day, value: definition.relativeOffsetDays, to: date) ?? date
        return formatter.string(from: date)
    }

    private static func dateByAddingMonthsClamped(_ months: Int, to date: Date, calendar: Calendar) -> Date {
        let originalDay = calendar.component(.day, from: date)
        guard let monthStart = calendar.date(from: calendar.dateComponents([.era, .year, .month], from: date)),
              let targetMonthStart = calendar.date(byAdding: .month, value: months, to: monthStart),
              let dayRange = calendar.range(of: .day, in: .month, for: targetMonthStart)
        else { return date }

        var target = calendar.dateComponents([.era, .year, .month], from: targetMonthStart)
        let time = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        target.day = min(originalDay, dayRange.count)
        target.hour = time.hour
        target.minute = time.minute
        target.second = time.second
        target.nanosecond = time.nanosecond
        return calendar.date(from: target) ?? date
    }
}

private final class TemplateRenderBudget {
    private var remainingOperations: Int

    init(remainingOperations: Int) {
        self.remainingOperations = remainingOperations
    }

    func consume() -> Bool {
        guard remainingOperations > 0 else { return false }
        remainingOperations -= 1
        return true
    }
}
