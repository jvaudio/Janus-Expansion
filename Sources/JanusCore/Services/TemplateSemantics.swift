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
}

public enum FormFieldKind: String, Codable, CaseIterable, Sendable {
    case singleLine
    case multiLine
    case dropdown
    case multiSelect
    case date
    case optionalSection
}

public struct FormFieldDefinition: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var kind: FormFieldKind
    public var options: [String]
    public var isRequired: Bool

    public init(id: String, label: String, kind: FormFieldKind, options: [String] = [], isRequired: Bool = false) {
        self.id = id
        self.label = label
        self.kind = kind
        self.options = options
        self.isRequired = isRequired
    }
}

public struct OptionalSectionDefinition: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var tokens: [SnippetToken]

    public init(id: String, label: String, tokens: [SnippetToken]) {
        self.id = id
        self.label = label
        self.tokens = tokens
    }
}

public struct DateTokenDefinition: Codable, Equatable, Sendable {
    public var format: String
    public var relativeOffsetDays: Int

    public init(format: String = "yyyy-MM-dd", relativeOffsetDays: Int = 0) {
        self.format = format
        self.relativeOffsetDays = relativeOffsetDays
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
