import Foundation

public struct KeyMacroDefinition: Codable, Equatable, Sendable {
    public static let maximumStepCount = 100
    public var steps: [KeyMacroStep]

    public init(steps: [KeyMacroStep]) {
        self.steps = Array(steps.prefix(Self.maximumStepCount))
    }

    private enum CodingKeys: String, CodingKey {
        case steps
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedSteps = try container.decodeIfPresent([KeyMacroStep].self, forKey: .steps) ?? []
        self.steps = Array(decodedSteps.prefix(Self.maximumStepCount))
    }
}

public struct KeyMacroStep: Codable, Equatable, Identifiable, Sendable {
    public static let maximumRepeatCount = 100
    public static let maximumDelayMilliseconds = 10_000
    public var id: UUID
    public var key: String
    public var modifiers: [KeyMacroModifier]
    public var repeatCount: Int
    public var delayMilliseconds: Int

    public init(
        id: UUID = UUID(),
        key: String,
        modifiers: [KeyMacroModifier] = [],
        repeatCount: Int = 1,
        delayMilliseconds: Int = 0
    ) {
        self.id = id
        self.key = key
        self.modifiers = modifiers
        self.repeatCount = min(max(1, repeatCount), Self.maximumRepeatCount)
        self.delayMilliseconds = min(max(0, delayMilliseconds), Self.maximumDelayMilliseconds)
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case key
        case modifiers
        case repeatCount
        case delayMilliseconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            key: try container.decode(String.self, forKey: .key),
            modifiers: try container.decodeIfPresent([KeyMacroModifier].self, forKey: .modifiers) ?? [],
            repeatCount: try container.decodeIfPresent(Int.self, forKey: .repeatCount) ?? 1,
            delayMilliseconds: try container.decodeIfPresent(Int.self, forKey: .delayMilliseconds) ?? 0
        )
    }
}

public enum KeyMacroModifier: String, Codable, CaseIterable, Sendable {
    case command
    case option
    case control
    case shift
    case function
}

public enum KeyMacroRisk: String, Codable, Sendable {
    case low
    case reviewRequired
}

public struct KeyMacroIssue: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var message: String

    public init(id: UUID = UUID(), message: String) {
        self.id = id
        self.message = message
    }
}

public struct KeyMacroAnalysis: Codable, Equatable, Sendable {
    public var definition: KeyMacroDefinition
    public var risk: KeyMacroRisk
    public var displaySequence: String
    public var issues: [KeyMacroIssue]

    public init(
        definition: KeyMacroDefinition,
        risk: KeyMacroRisk,
        displaySequence: String,
        issues: [KeyMacroIssue]
    ) {
        self.definition = definition
        self.risk = risk
        self.displaySequence = displaySequence
        self.issues = issues
    }
}

public enum KeyMacroParseError: Error, Equatable, LocalizedError, Sendable {
    case empty
    case invalidJSON

    public var errorDescription: String? {
        switch self {
        case .empty:
            "Key macro has no steps."
        case .invalidJSON:
            "Key macro JSON could not be decoded."
        }
    }
}

public enum KeyMacroSemantics {
    public static func definition(for action: ActionDefinition) -> KeyMacroDefinition? {
        guard action.kind == .keyMacro else { return nil }
        if let keyMacro = action.keyMacro {
            return keyMacro
        }
        return try? parse(action.source)
    }

    public static func parse(_ source: String) throws -> KeyMacroDefinition {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw KeyMacroParseError.empty
        }

        if trimmed.hasPrefix("{") {
            guard let data = trimmed.data(using: .utf8),
                  let definition = try? JSONDecoder().decode(KeyMacroDefinition.self, from: data)
            else {
                throw KeyMacroParseError.invalidJSON
            }
            return definition
        }

        let steps = trimmed
            .split { $0.isWhitespace || $0 == "," }
            .map { token in
                let parts = token.split(separator: "+").map(String.init)
                let key = parts.last ?? String(token)
                let modifiers = parts.dropLast().compactMap { KeyMacroModifier(rawValue: $0.lowercased()) }
                return KeyMacroStep(key: key, modifiers: modifiers)
            }

        guard !steps.isEmpty else {
            throw KeyMacroParseError.empty
        }
        return KeyMacroDefinition(steps: steps)
    }

    public static func analyze(_ definition: KeyMacroDefinition) -> KeyMacroAnalysis {
        var issues: [KeyMacroIssue] = []

        if definition.steps.isEmpty {
            issues.append(KeyMacroIssue(message: "Key macro has no steps."))
        }

        for step in definition.steps {
            let key = normalized(step.key)
            if !step.modifiers.isEmpty {
                issues.append(KeyMacroIssue(message: "\(display(step)) uses modifier keys and requires review."))
            }
            if key == "enter" || key == "return" || key == "escape" || key == "esc" {
                issues.append(KeyMacroIssue(message: "\(display(step)) can submit, cancel, or dismiss UI and requires review."))
            }
            if key != "tab" {
                issues.append(KeyMacroIssue(message: "\(display(step)) is not a low-risk Tab macro and requires review."))
            }
            if step.repeatCount > 8 {
                issues.append(KeyMacroIssue(message: "\(display(step)) repeats more than eight times and requires review."))
            }
        }

        if definition.steps.count > 12 {
            issues.append(KeyMacroIssue(message: "Long key macro sequences require review."))
        }

        return KeyMacroAnalysis(
            definition: definition,
            risk: issues.isEmpty ? .low : .reviewRequired,
            displaySequence: definition.steps.map(display).joined(separator: " -> "),
            issues: issues
        )
    }

    private static func normalized(_ key: String) -> String {
        key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func display(_ step: KeyMacroStep) -> String {
        let parts = step.modifiers.map(\.rawValue).map { $0.capitalized } + [step.key.capitalized]
        let base = parts.joined(separator: "+")
        if step.repeatCount > 1 {
            return "\(base) x\(step.repeatCount)"
        }
        return base
    }
}
