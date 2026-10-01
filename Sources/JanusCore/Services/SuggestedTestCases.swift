import Foundation

/// What a suggested test case probes.
public enum SuggestedTestIntent: String, Codable, Sendable {
    case longValue
    case unicode
    case emptyOptional
    case sectionOff
    case pastDate
    case invalidNumber
    case overMaxLength
    case choiceBranch
    case checkboxToggle
    case emptyClipboard
    /// Proposed by the on-device model; validated before it is shown.
    case aiSuggested
}

/// What an approved expectation checks.
public enum SuggestedTestExpectationKind: String, Codable, Sendable {
    /// The rendered text must equal the output the user approved.
    case output
    /// Validation must reject the input.
    case rejection
}

/// An input worth testing, derived from the snippet's fields. Cases only suggest inputs; a case
/// passes or fails only against an expectation the user approved.
public struct SuggestedTestCase: Codable, Equatable, Identifiable, Sendable {
    /// Stable across runs for the same snippet, so approvals stay attached.
    public var id: String
    public var name: String
    public var fieldID: String?
    /// The input as shown in the harness, for example `name = “Zoë 日本”`.
    public var input: String
    /// Values layered over the baseline form values.
    public var overrides: [String: String]
    public var intent: SuggestedTestIntent
    public var expectation: SuggestedTestExpectationKind
    public var clearsClipboard: Bool

    public init(
        id: String,
        name: String,
        fieldID: String?,
        input: String,
        overrides: [String: String],
        intent: SuggestedTestIntent,
        expectation: SuggestedTestExpectationKind,
        clearsClipboard: Bool = false
    ) {
        self.id = id
        self.name = name
        self.fieldID = fieldID
        self.input = input
        self.overrides = overrides
        self.intent = intent
        self.expectation = expectation
        self.clearsClipboard = clearsClipboard
    }
}

/// An expectation the user approved for one case: the exact inputs, the reference date, and
/// either the output to match or a required rejection. Stored locally, never in AI drafts.
public struct ApprovedTestExpectation: Codable, Equatable, Sendable {
    public var caseID: String
    public var snippetID: UUID
    public var expectsRejection: Bool
    public var expectedOutput: String?
    public var values: [String: String]
    public var referenceDate: Date
    public var clipboardText: String?
    public var selectedText: String?
    public var approvedAt: Date

    public init(
        caseID: String,
        snippetID: UUID,
        expectsRejection: Bool,
        expectedOutput: String?,
        values: [String: String],
        referenceDate: Date,
        clipboardText: String?,
        selectedText: String?,
        approvedAt: Date = Date()
    ) {
        self.caseID = caseID
        self.snippetID = snippetID
        self.expectsRejection = expectsRejection
        self.expectedOutput = expectedOutput
        self.values = values
        self.referenceDate = referenceDate
        self.clipboardText = clipboardText
        self.selectedText = selectedText
        self.approvedAt = approvedAt
    }
}

public enum SuggestedTestStatus: String, Codable, Sendable {
    case pass
    case needsExpectation
    case fail

    public var label: String {
        switch self {
        case .pass: "Pass"
        case .needsExpectation: "Needs expectation"
        case .fail: "Fail"
        }
    }
}

public struct SuggestedTestResult: Equatable, Sendable {
    public var testCase: SuggestedTestCase
    public var status: SuggestedTestStatus
    public var note: String
    public var renderedText: String
    public var validationErrors: [String]
    /// The complete form values the case rendered with.
    public var values: [String: String]
    public var referenceDate: Date
    public var clipboardText: String?
    public var selectedText: String?
}

public enum SuggestedTestCaseService {
    public static let maximumCases = 8

    // MARK: Suggestions

    /// Deterministic cases from the snippet's fields: long and Unicode values, empty optional
    /// fields, optional sections off, past dates, invalid numbers, length limits, choice
    /// branches, checkboxes, and an empty clipboard.
    public static func suggestions(
        for snippet: Snippet,
        library: JanusLibrary? = nil,
        referenceDate: Date = Date(),
        defaultPrefix: String = ":"
    ) -> [SuggestedTestCase] {
        let fields = ExpansionRenderer.formFields(snippet: snippet, library: library, defaultPrefix: defaultPrefix)
        let baseline = baselineValues(for: fields, referenceDate: referenceDate)
        var cases: [SuggestedTestCase] = []
        let textFields = fields.filter { ($0.kind == .singleLine || $0.kind == .multiLine) && !$0.isSensitive }

        if let field = textFields.first(where: { !isNumericField($0) }) ?? textFields.first {
            if let limit = field.maxLength, limit < longValue(for: field).count {
                let value = String(repeating: "W", count: limit)
                cases.append(textCase("limit", "At the length limit", field, value, .longValue, .output))
            } else {
                cases.append(textCase("long", isNameField(field) ? "Long name" : "Long text", field, longValue(for: field), .longValue, .output))
            }
            let unicode = isNameField(field) ? "Zoë 日本" : "Café · naïve — 日本語 ✓"
            if field.maxLength.map({ unicode.count <= $0 }) ?? true {
                cases.append(textCase("unicode", "Unicode", field, unicode, .unicode, .output))
            }
        }

        for field in fields where field.kind == .optionalSection {
            cases.append(SuggestedTestCase(
                id: "section-off:\(field.id)",
                name: "Optional section off",
                fieldID: field.id,
                input: "\(field.id) = off",
                overrides: [field.id: "false"],
                intent: .sectionOff,
                expectation: .output
            ))
            break
        }

        for field in fields where field.kind == .date && expectsFutureDate(field) {
            let value = pastDate(from: referenceDate)
            cases.append(SuggestedTestCase(
                id: "past-date:\(field.id)",
                name: "Date in the past",
                fieldID: field.id,
                input: "\(field.id) = \(displayDate(value))",
                overrides: [field.id: value],
                intent: .pastDate,
                expectation: .rejection
            ))
            break
        }

        for field in textFields where isNumericField(field) {
            cases.append(textCase("invalid-number", "Invalid number", field, "12abc", .invalidNumber, .rejection))
            break
        }

        for field in textFields where field.maxLength != nil {
            let value = String(repeating: "W", count: (field.maxLength ?? 0) + 1)
            cases.append(textCase("over-limit", "Over the length limit", field, value, .overMaxLength, .rejection))
            break
        }

        for field in textFields where !field.isRequired && field.parentSectionID == nil && !cases.contains(where: { $0.fieldID == field.id && $0.intent == .emptyOptional }) {
            cases.append(SuggestedTestCase(
                id: "empty:\(field.id)",
                name: "Empty \(field.label.lowercased())",
                fieldID: field.id,
                input: "\(field.id) = “”",
                overrides: [field.id: ""],
                intent: .emptyOptional,
                expectation: .output
            ))
            break
        }

        for field in fields where field.kind == .dropdown && field.options.count > 1 {
            let current = baseline[field.id]
            for option in field.options.filter({ $0 != current }).prefix(2) {
                cases.append(SuggestedTestCase(
                    id: "choice:\(field.id):\(option)",
                    name: "\(field.label): \(option)",
                    fieldID: field.id,
                    input: "\(field.id) = “\(option)”",
                    overrides: [field.id: option],
                    intent: .choiceBranch,
                    expectation: .output
                ))
            }
            break
        }

        for field in fields where field.kind == .checkbox {
            let isOn = baseline[field.id] == "true"
            cases.append(SuggestedTestCase(
                id: "check:\(field.id)",
                name: "\(field.label) \(isOn ? "off" : "on")",
                fieldID: field.id,
                input: "\(field.id) = \(isOn ? "off" : "on")",
                overrides: [field.id: isOn ? "false" : "true"],
                intent: .checkboxToggle,
                expectation: .output
            ))
            break
        }

        if ExpansionRenderer.requiresClipboard(snippet: snippet, library: library, defaultPrefix: defaultPrefix) {
            cases.append(SuggestedTestCase(
                id: "empty-clipboard",
                name: "Empty clipboard",
                fieldID: nil,
                input: "clipboard = empty",
                overrides: [:],
                intent: .emptyClipboard,
                expectation: .output,
                clearsClipboard: true
            ))
        }

        return Array(cases.prefix(maximumCases))
    }

    /// Sample values for every field, so a case changes only the value it probes.
    public static func baselineValues(for fields: [FormFieldDefinition], referenceDate: Date = Date()) -> [String: String] {
        var values: [String: String] = [:]
        for field in fields {
            switch field.kind {
            case .singleLine, .multiLine:
                values[field.id] = sampleText(for: field)
            case .dropdown:
                values[field.id] = field.defaultValue.flatMap { field.options.contains($0) ? $0 : nil } ?? field.options.first ?? ""
            case .multiSelect:
                values[field.id] = field.options.first ?? ""
            case .date:
                let date = field.defaultValue.flatMap { TemplateSyntax.resolveDate($0, from: referenceDate) }
                    ?? field.defaultValue.flatMap { TemplateSyntax.date(fromISO: $0) }
                    ?? referenceDate
                values[field.id] = TemplateSyntax.isoDateString(date)
            case .checkbox:
                values[field.id] = isOnValue(field.defaultValue) ? "true" : "false"
            case .optionalSection:
                // Sections start included, so "Optional section off" changes one thing.
                values[field.id] = "true"
            }
        }
        return values
    }

    // MARK: Running

    /// Renders the case with the deterministic renderer. Without an approved expectation the
    /// case needs one; with it, the case passes or fails.
    public static func run(
        _ testCase: SuggestedTestCase,
        snippet: Snippet,
        library: JanusLibrary? = nil,
        context: ExpansionContext,
        approved: ApprovedTestExpectation?,
        defaultPrefix: String = ":"
    ) -> SuggestedTestResult {
        let referenceDate = approved?.referenceDate ?? context.currentDate
        let fields = ExpansionRenderer.formFields(snippet: snippet, library: library, defaultPrefix: defaultPrefix)
        var values = baselineValues(for: fields, referenceDate: referenceDate)
        if let approved {
            values.merge(approved.values) { _, locked in locked }
        } else {
            values.merge(context.mockedValues) { _, typed in typed }
            values.merge(testCase.overrides) { _, override in override }
        }

        var caseContext = context
        caseContext.currentDate = referenceDate
        caseContext.mockedValues = values
        if let approved {
            caseContext.clipboardText = approved.clipboardText
            caseContext.selectedText = approved.selectedText
        } else if testCase.clearsClipboard {
            caseContext.clipboardText = nil
        }

        let rendered = ExpansionRenderer.render(snippet: snippet, context: caseContext, library: library, defaultPrefix: defaultPrefix)
        let status: SuggestedTestStatus
        let note: String

        if let approved {
            if approved.expectsRejection {
                if let error = rendered.validationErrors.first {
                    status = .pass
                    note = error
                } else {
                    status = .fail
                    note = "Validation should reject it — it rendered “\(renderedValue(for: testCase, values: values, fields: fields, context: caseContext, fallback: rendered.text))”"
                }
            } else if rendered.text == approved.expectedOutput {
                status = .pass
                note = passNote(for: testCase, values: values, rendered: rendered.text)
            } else {
                status = .fail
                note = "Output changed — it rendered “\(quoted(firstDifference(rendered.text, approved.expectedOutput ?? "")))”"
            }
        } else {
            status = .needsExpectation
            note = testCase.expectation == .rejection
                ? "Approve to require a rejection"
                : "Approve the output to lock it in"
        }

        return SuggestedTestResult(
            testCase: testCase,
            status: status,
            note: note,
            renderedText: rendered.text,
            validationErrors: rendered.validationErrors,
            values: values,
            referenceDate: referenceDate,
            clipboardText: caseContext.clipboardText,
            selectedText: caseContext.selectedText
        )
    }

    /// Locks in the result's inputs and either its output or a required rejection.
    public static func approval(for result: SuggestedTestResult, snippetID: UUID, now: Date = Date()) -> ApprovedTestExpectation {
        let rejects = result.testCase.expectation == .rejection
        return ApprovedTestExpectation(
            caseID: result.testCase.id,
            snippetID: snippetID,
            expectsRejection: rejects,
            expectedOutput: rejects ? nil : result.renderedText,
            values: result.values,
            referenceDate: result.referenceDate,
            clipboardText: result.clipboardText,
            selectedText: result.selectedText,
            approvedAt: now
        )
    }

    /// Validates a case proposed by the on-device model: the field must exist, and the name and
    /// value must be short plain text. Returns nil for anything else.
    public static func aiSuggestedCase(
        name: String,
        fieldID: String,
        value: String,
        expectsRejection: Bool,
        fields: [FormFieldDefinition]
    ) -> SuggestedTestCase? {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanValue = String(value.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) || $0 == "\n" })
        guard let field = fields.first(where: { $0.id == fieldID }),
              field.kind != .optionalSection,
              !cleanName.isEmpty, cleanName.count <= 40, !cleanName.contains("\n"),
              cleanValue.count <= 200
        else { return nil }
        if field.kind == .dropdown, !expectsRejection, !field.options.contains(cleanValue) { return nil }
        if field.kind == .checkbox, !["true", "false"].contains(cleanValue) { return nil }

        let display = field.kind == .date
            ? (TemplateSyntax.date(fromISO: cleanValue).map { _ in displayDate(cleanValue) } ?? cleanValue)
            : "“\(cleanValue)”"
        return SuggestedTestCase(
            id: "ai:\(field.id):\(stableHash(cleanValue))",
            name: cleanName,
            fieldID: field.id,
            input: "\(field.id) = \(display)",
            overrides: [field.id: cleanValue],
            intent: .aiSuggested,
            expectation: expectsRejection ? .rejection : .output
        )
    }

    // MARK: Helpers

    private static func textCase(
        _ prefix: String,
        _ name: String,
        _ field: FormFieldDefinition,
        _ value: String,
        _ intent: SuggestedTestIntent,
        _ expectation: SuggestedTestExpectationKind
    ) -> SuggestedTestCase {
        SuggestedTestCase(
            id: "\(prefix):\(field.id)",
            name: name,
            fieldID: field.id,
            input: "\(field.id) = “\(value.count > 48 ? String(value.prefix(47)) + "…" : value)”",
            overrides: [field.id: value],
            intent: intent,
            expectation: expectation
        )
    }

    private static func isNameField(_ field: FormFieldDefinition) -> Bool {
        let text = "\(field.id) \(field.label)".lowercased()
        return text.contains("name") || text.contains("recipient") || text.contains("person") || text.contains("client")
    }

    private static func longValue(for field: FormFieldDefinition) -> String {
        isNameField(field) ? "Maximiliana Oyelaran-Whitfield" : "Quarterly infrastructure migration and vendor consolidation review"
    }

    private static func isNumericField(_ field: FormFieldDefinition) -> Bool {
        if let pattern = field.pattern, !pattern.isEmpty {
            let letters = pattern.replacingOccurrences(of: "\\d", with: "").contains { $0.isLetter }
            if (pattern.contains("\\d") || pattern.contains("0-9")) && !letters { return true }
        }
        let words = TemplateSyntax.humanizedLabel(for: field.id).lowercased().split(separator: " ").map(String.init)
            + field.label.lowercased().split(separator: " ").map(String.init)
        let numericWords: Set<String> = ["number", "count", "qty", "quantity", "amount", "price", "total", "age", "percent", "zip", "postal", "hours", "days", "minutes"]
        return words.contains { numericWords.contains($0) }
    }

    private static func expectsFutureDate(_ field: FormFieldDefinition) -> Bool {
        if let minimum = field.minimum, !minimum.isEmpty { return true }
        if let defaultValue = field.defaultValue, defaultValue.hasPrefix("+") || defaultValue == "tomorrow" { return true }
        let words = "\(field.id) \(field.label)".lowercased()
        return ["due", "deadline", "until", "expire", "follow", "next", "start", "deliver", "ship", "return"].contains { words.contains($0) }
    }

    /// The first day of the month before `date`.
    private static func pastDate(from date: Date) -> String {
        let calendar = Calendar.current
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
        let previous = calendar.date(byAdding: .month, value: -1, to: start) ?? start
        return TemplateSyntax.isoDateString(previous)
    }

    private static func displayDate(_ iso: String) -> String {
        guard let date = TemplateSyntax.date(fromISO: iso) else { return iso }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d"
        return formatter.string(from: date)
    }

    private static func sampleText(for field: FormFieldDefinition) -> String {
        if let value = field.defaultValue, !value.isEmpty, field.profileDefaultKey == nil {
            return value
        }
        let words = "\(field.id) \(field.label)".lowercased()
        if words.contains("email") { return "priya@example.com" }
        if words.contains("url") || words.contains("link") { return "https://example.com" }
        if isNumericField(field) { return "42" }
        if isNameField(field) { return "Priya" }
        if let placeholder = field.placeholder, !placeholder.isEmpty { return placeholder }
        return field.label
    }

    private static func isOnValue(_ value: String?) -> Bool {
        guard let value = value?.lowercased() else { return false }
        return ["on", "true", "yes", "1", "checked"].contains(value)
    }

    private static func renderedValue(
        for testCase: SuggestedTestCase,
        values: [String: String],
        fields: [FormFieldDefinition],
        context: ExpansionContext,
        fallback: String
    ) -> String {
        guard let fieldID = testCase.fieldID,
              let field = fields.first(where: { $0.id == fieldID }),
              let value = values[fieldID]
        else { return quoted(fallback) }
        return quoted(TemplateSyntax.renderedValue(value, for: field, context: context))
    }

    private static func passNote(for testCase: SuggestedTestCase, values: [String: String], rendered: String) -> String {
        let value = testCase.fieldID.flatMap { values[$0] } ?? ""
        switch testCase.intent {
        case .longValue where !value.isEmpty && rendered.split(separator: "\n").contains(where: { $0.contains(value) }):
            return "Fits on one line"
        case .unicode where !value.isEmpty && rendered.contains(value):
            return "Characters preserved"
        case .sectionOff:
            return "Section left out"
        default:
            return "Matches the approved output"
        }
    }

    private static func firstDifference(_ rendered: String, _ expected: String) -> String {
        let renderedLines = rendered.components(separatedBy: "\n")
        let expectedLines = expected.components(separatedBy: "\n")
        for (index, line) in renderedLines.enumerated() where index >= expectedLines.count || expectedLines[index] != line {
            return line.isEmpty ? "(empty line)" : line
        }
        return rendered.isEmpty ? "(nothing)" : renderedLines.last ?? rendered
    }

    private static func quoted(_ text: String) -> String {
        let singleLine = text.replacingOccurrences(of: "\n", with: " ")
        return singleLine.count > 40 ? String(singleLine.prefix(39)) + "…" : singleLine
    }

    public static func stableHash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
