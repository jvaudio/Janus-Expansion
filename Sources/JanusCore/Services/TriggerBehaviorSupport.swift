import Foundation

// MARK: - Letter case (C5)

/// The letter case a typed trigger carries into its output when the case mode is `propagate`.
public enum TypedCaseStyle: String, Codable, Equatable, Sendable {
    /// Typed as defined, or in a case that doesn't map to a style: the output is unchanged.
    case unchanged
    /// The first typed letter is uppercase ("Gm"): the output's first letter is capitalized.
    case capitalized
    /// Every typed letter is uppercase ("GM"): the whole output is uppercased.
    case uppercased

    /// The style for `typed`, compared with the trigger as defined. A trigger typed exactly as
    /// defined never changes the output. All-caps needs at least two cased letters, so a
    /// one-letter trigger typed in uppercase capitalizes instead of shouting.
    public static func detect(typed: String, definedAs trigger: String?) -> TypedCaseStyle {
        if let trigger, typed == trigger {
            return .unchanged
        }
        let cased = typed.filter { $0.isUppercase || $0.isLowercase }
        guard let first = cased.first else { return .unchanged }
        if cased.count >= 2, cased.allSatisfy(\.isUppercase) {
            return .uppercased
        }
        return first.isUppercase ? .capitalized : .unchanged
    }

    /// Applies the style to `text`, keeping `cursorOffset` (in characters) on the same spot.
    public func apply(to text: String, cursorOffset: Int?) -> (text: String, cursorOffset: Int?) {
        guard self != .unchanged else { return (text, cursorOffset) }
        guard let cursorOffset else {
            return (transform(text, capitalizing: true), nil)
        }

        let split = min(max(0, cursorOffset), text.count)
        let head = String(text.prefix(split))
        let tail = String(text.dropFirst(split))
        switch self {
        case .unchanged:
            return (text, cursorOffset)
        case .uppercased:
            let newHead = head.uppercased()
            return (newHead + tail.uppercased(), newHead.count)
        case .capitalized:
            if head.contains(where: \.isLetter) {
                let newHead = Self.capitalizingFirstLetter(head)
                return (newHead + tail, newHead.count)
            }
            return (head + Self.capitalizingFirstLetter(tail), head.count)
        }
    }

    /// Applies the style to a whole string.
    public func apply(to text: String) -> String {
        apply(to: text, cursorOffset: nil).text
    }

    private func transform(_ text: String, capitalizing: Bool) -> String {
        switch self {
        case .unchanged: text
        case .uppercased: text.uppercased()
        case .capitalized: Self.capitalizingFirstLetter(text)
        }
    }

    static func capitalizingFirstLetter(_ text: String) -> String {
        guard let index = text.firstIndex(where: \.isLetter) else { return text }
        var result = text
        result.replaceSubrange(index...index, with: String(text[index]).uppercased())
        return result
    }
}

public extension RenderedInsertion {
    /// The insertion with `style` applied. When the text changes, the rich representations are
    /// dropped so the pasted text always matches the typed case.
    func applying(_ style: TypedCaseStyle) -> RenderedInsertion {
        guard style != .unchanged else { return self }
        let transformed = style.apply(to: text, cursorOffset: cursorOffset)
        guard transformed.text != text else { return self }
        var copy = self
        copy.text = transformed.text
        copy.cursorOffset = transformed.cursorOffset
        copy.markdown = nil
        copy.html = nil
        copy.rtfData = nil
        copy.contentSegments = [.text(transformed.text)]
        return copy
    }

    /// The insertion with every line after the first indented by `indentation`, so a multi-line
    /// snippet lines up with the line it was typed on (Match indentation in code editors).
    func indentingContinuationLines(with indentation: String) -> RenderedInsertion {
        guard !indentation.isEmpty, text.contains("\n") else { return self }
        let indented = InsertionTextTransform.indentContinuationLines(
            text,
            cursorOffset: cursorOffset,
            indentation: indentation
        )
        var copy = self
        copy.text = indented.text
        copy.cursorOffset = indented.cursorOffset
        copy.markdown = nil
        copy.html = nil
        copy.rtfData = nil
        copy.contentSegments = [.text(indented.text)]
        return copy
    }
}

/// Pure text transforms the expansion service applies before inserting.
public enum InsertionTextTransform {
    /// The leading spaces and tabs of the last line of `textBeforeCaret`.
    public static func lineIndentation(before textBeforeCaret: String) -> String {
        let line = textBeforeCaret.split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
        return String(line.prefix { $0 == " " || $0 == "\t" })
    }

    /// Prefixes every non-empty line after the first with `indentation`.
    public static func indentContinuationLines(
        _ text: String,
        cursorOffset: Int?,
        indentation: String
    ) -> (text: String, cursorOffset: Int?) {
        guard !indentation.isEmpty else { return (text, cursorOffset) }
        var result = ""
        var newCursor = cursorOffset
        var atLineStart = false
        for (index, character) in text.enumerated() {
            if atLineStart, character != "\n" {
                result += indentation
                if let cursorOffset, index < cursorOffset {
                    newCursor = (newCursor ?? 0) + indentation.count
                }
            }
            result.append(character)
            atLineStart = character == "\n"
        }
        return (result, newCursor)
    }

    /// Bundle identifiers of the code editors that Match indentation in code editors applies to.
    public static let codeEditorBundleIdentifiers: Set<String> = [
        "com.apple.dt.xcode",
        "com.microsoft.vscode",
        "com.microsoft.vscodeinsiders",
        "com.visualstudio.code.oss",
        "com.vscodium"
    ]

    public static func isCodeEditor(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return codeEditorBundleIdentifiers.contains(bundleIdentifier.lowercased())
    }

    /// Line breaks as `\n`, so text read back through Accessibility compares with what was typed.
    public static func normalizedLineBreaks(_ text: String) -> String {
        guard text.contains(where: { $0 == "\r" || $0 == "\r\n" }) else { return text }
        return text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }
}

// MARK: - Regex triggers (C5)

/// Reads regex trigger patterns for display: the short keycap form, the named captures, and a
/// deterministic example of text that expands.
public enum RegexTriggerSyntax {
    public struct NamedCapture: Equatable, Sendable {
        /// The group name, for example `id` in `(?<id>\d+)`.
        public var name: String
        /// The group's source, for example `(?<id>\d+)`.
        public var source: String
    }

    /// Named capture groups in pattern order.
    public static func namedCaptures(in pattern: String) -> [NamedCapture] {
        var scanner = Scanner(pattern)
        guard let atoms = scanner.parseSequence(untilGroupEnd: false) else { return [] }
        var captures: [NamedCapture] = []
        collectCaptures(atoms, into: &captures)
        var seen = Set<String>()
        return captures.filter { seen.insert($0.name).inserted }
    }

    public static func captureNames(in pattern: String) -> [String] {
        namedCaptures(in: pattern).map(\.name)
    }

    /// The keycap form of a pattern: literal text stays, anything variable becomes "…".
    /// `:ticket\((?<id>\d+)\)` → `:ticket(…)`.
    public static func displayForm(of pattern: String) -> String {
        var scanner = Scanner(pattern)
        guard let atoms = scanner.parseSequence(untilGroupEnd: false), !atoms.isEmpty else {
            return pattern
        }
        var output = ""
        for atom in atoms {
            switch atom.kind {
            case .alternation:
                // A top-level alternation can't be summarized as one literal form.
                return pattern
            case .anchor:
                continue
            case let .literal(character):
                switch atom.quantifier {
                case nil:
                    output.append(character)
                case let .some(quantifier) where quantifier.minimum == quantifier.maximum:
                    output += String(repeating: String(character), count: quantifier.minimum)
                default:
                    appendEllipsis(to: &output)
                }
            default:
                appendEllipsis(to: &output)
            }
        }
        return output.isEmpty ? pattern : output
    }

    /// A deterministic example the whole pattern matches (and every capture's validation
    /// pattern accepts), or nil when one can't be generated with confidence.
    /// `:ticket\((?<id>\d+)\)` → `:ticket(4821)`.
    public static func example(for pattern: String, captures: [TriggerCapture] = []) -> String? {
        var scanner = Scanner(pattern)
        guard let atoms = scanner.parseSequence(untilGroupEnd: false) else { return nil }
        var generator = ExampleGenerator()
        guard let example = generator.generate(atoms), !example.isEmpty else { return nil }
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: example, range: NSRange(example.startIndex..., in: example)),
              match.range.location == 0,
              match.range.length == (example as NSString).length
        else {
            return nil
        }
        for capture in captures {
            guard let validationPattern = capture.validationPattern else { continue }
            let range = match.range(withName: capture.name)
            guard range.location != NSNotFound,
                  let swiftRange = Range(range, in: example),
                  CompiledSnippetMatcher.fullyMatches(String(example[swiftRange]), pattern: validationPattern)
            else {
                return nil
            }
        }
        return example
    }

    /// The named capture values of the trigger's example, for previews such as the editor's
    /// "Janus inserts" strip: `:ticket(4821)` → `["id": "4821"]`. Empty when there's no example.
    public static func exampleCaptures(for trigger: SnippetTrigger) -> [String: String] {
        guard trigger.kind == .regex,
              let example = example(for: trigger.value, captures: trigger.captures),
              let regex = try? NSRegularExpression(pattern: trigger.value),
              let match = regex.firstMatch(in: example, range: NSRange(example.startIndex..., in: example))
        else {
            return [:]
        }
        var captures: [String: String] = [:]
        for name in captureNames(in: trigger.value) {
            let range = match.range(withName: name)
            if range.location != NSNotFound, let swiftRange = Range(range, in: example) {
                captures[name] = String(example[swiftRange])
            }
        }
        return captures
    }

    /// The inspector note for a regex trigger, for example
    /// "Captures (?<id>\d+) → {{id}} · type :ticket(4821)".
    public static func note(for trigger: SnippetTrigger) -> String {
        let captures = namedCaptures(in: trigger.value)
        guard !captures.isEmpty else { return "Regular expression" }
        let mapped = captures
            .map { "\($0.source) → {{\($0.name)}}" }
            .joined(separator: ", ")
        if let example = example(for: trigger.value, captures: trigger.captures) {
            return "Captures \(mapped) · type \(example)"
        }
        return "Captures \(mapped)"
    }

    private static func appendEllipsis(to output: inout String) {
        if !output.hasSuffix("…") {
            output += "…"
        }
    }

    private static func collectCaptures(_ atoms: [Atom], into captures: inout [NamedCapture]) {
        for atom in atoms {
            if case let .group(group) = atom.kind {
                if let name = group.name {
                    captures.append(NamedCapture(name: name, source: group.source))
                }
                collectCaptures(group.atoms, into: &captures)
            }
        }
    }

    // MARK: Parsing

    struct Quantifier: Equatable {
        var minimum: Int
        var maximum: Int?
    }

    struct Group: Equatable {
        enum Kind: Equatable {
            case capturing
            case nonCapturing
            case lookaround
        }

        var kind: Kind
        var name: String?
        var atoms: [Atom]
        var source: String
    }

    enum ClassEscape: Equatable {
        case digit
        case word
        case space
        case notDigit
        case notWord
        case notSpace
    }

    indirect enum AtomKind: Equatable {
        case literal(Character)
        case classEscape(ClassEscape)
        case any
        case characterClass(String)
        case group(Group)
        case anchor
        case alternation
        /// Backreferences, Unicode properties, and other constructs examples don't support.
        case unsupported
    }

    struct Atom: Equatable {
        var kind: AtomKind
        var quantifier: Quantifier?
    }

    struct Scanner {
        let characters: [Character]
        var index = 0

        init(_ pattern: String) {
            characters = Array(pattern)
        }

        var isAtEnd: Bool { index >= characters.count }

        mutating func parseSequence(untilGroupEnd: Bool) -> [Atom]? {
            var atoms: [Atom] = []
            while !isAtEnd {
                let character = characters[index]
                if character == ")" {
                    return untilGroupEnd ? atoms : nil
                }
                guard var atom = parseAtom() else { return nil }
                if atom.kind != .anchor, atom.kind != .alternation {
                    atom.quantifier = parseQuantifier()
                }
                atoms.append(atom)
            }
            return untilGroupEnd ? nil : atoms
        }

        private mutating func parseAtom() -> Atom? {
            let character = characters[index]
            index += 1
            switch character {
            case "\\":
                guard !isAtEnd else { return nil }
                let escaped = characters[index]
                index += 1
                switch escaped {
                case "d": return Atom(kind: .classEscape(.digit))
                case "w": return Atom(kind: .classEscape(.word))
                case "s": return Atom(kind: .classEscape(.space))
                case "D": return Atom(kind: .classEscape(.notDigit))
                case "W": return Atom(kind: .classEscape(.notWord))
                case "S": return Atom(kind: .classEscape(.notSpace))
                case "b", "B", "A", "z", "Z", "G": return Atom(kind: .anchor)
                case "t": return Atom(kind: .literal("\t"))
                case "n": return Atom(kind: .literal("\n"))
                case "r": return Atom(kind: .literal("\r"))
                case "p", "P", "k", "x", "u", "N", "Q", "E", "0", "1", "2", "3", "4", "5", "6", "7", "8", "9":
                    skipEscapeArgument(for: escaped)
                    return Atom(kind: .unsupported)
                default:
                    if escaped.isLetter || escaped.isNumber {
                        return Atom(kind: .unsupported)
                    }
                    return Atom(kind: .literal(escaped))
                }
            case ".":
                return Atom(kind: .any)
            case "^", "$":
                return Atom(kind: .anchor)
            case "|":
                return Atom(kind: .alternation)
            case "[":
                return parseCharacterClass()
            case "(":
                return parseGroup(start: index - 1)
            case "*", "+", "?", "{":
                // A quantifier with nothing to repeat.
                return character == "{" ? Atom(kind: .literal("{")) : nil
            default:
                return Atom(kind: .literal(character))
            }
        }

        private mutating func skipEscapeArgument(for escaped: Character) {
            guard !isAtEnd else { return }
            if (escaped == "p" || escaped == "P" || escaped == "x" || escaped == "N" || escaped == "k"),
               characters[index] == "{" || characters[index] == "<" {
                let close: Character = characters[index] == "{" ? "}" : ">"
                while !isAtEnd, characters[index] != close { index += 1 }
                if !isAtEnd { index += 1 }
            }
        }

        private mutating func parseCharacterClass() -> Atom? {
            var content = ""
            var isFirst = true
            while !isAtEnd {
                let character = characters[index]
                index += 1
                if character == "\\" {
                    guard !isAtEnd else { return nil }
                    content.append("\\")
                    content.append(characters[index])
                    index += 1
                } else if character == "]", !isFirst {
                    return Atom(kind: .characterClass(content))
                } else if character == "[" {
                    // Nested sets and set operations aren't summarized.
                    content.append(character)
                } else {
                    content.append(character)
                }
                isFirst = false
            }
            return nil
        }

        private mutating func parseGroup(start: Int) -> Atom? {
            var kind: Group.Kind = .capturing
            var name: String?
            if !isAtEnd, characters[index] == "?" {
                index += 1
                guard !isAtEnd else { return nil }
                let marker = characters[index]
                switch marker {
                case ":":
                    kind = .nonCapturing
                    index += 1
                case "=", "!":
                    kind = .lookaround
                    index += 1
                case "<":
                    index += 1
                    guard !isAtEnd else { return nil }
                    if characters[index] == "=" || characters[index] == "!" {
                        kind = .lookaround
                        index += 1
                    } else {
                        var groupName = ""
                        while !isAtEnd, characters[index] != ">" {
                            groupName.append(characters[index])
                            index += 1
                        }
                        guard !isAtEnd, !groupName.isEmpty else { return nil }
                        index += 1
                        name = groupName
                    }
                case "P":
                    // (?P<name>…)
                    index += 1
                    guard !isAtEnd, characters[index] == "<" else { return nil }
                    index += 1
                    var groupName = ""
                    while !isAtEnd, characters[index] != ">" {
                        groupName.append(characters[index])
                        index += 1
                    }
                    guard !isAtEnd, !groupName.isEmpty else { return nil }
                    index += 1
                    name = groupName
                default:
                    // Inline flags such as (?i) or (?i:…).
                    while !isAtEnd, characters[index] != ")", characters[index] != ":" {
                        index += 1
                    }
                    guard !isAtEnd else { return nil }
                    if characters[index] == ")" {
                        index += 1
                        return Atom(kind: .anchor)
                    }
                    index += 1
                    kind = .nonCapturing
                }
            }
            guard let atoms = parseSequence(untilGroupEnd: true), !isAtEnd, characters[index] == ")" else {
                return nil
            }
            index += 1
            let source = String(characters[start..<index])
            return Atom(kind: .group(Group(kind: kind, name: name, atoms: atoms, source: source)))
        }

        private mutating func parseQuantifier() -> Quantifier? {
            guard !isAtEnd else { return nil }
            var quantifier: Quantifier?
            switch characters[index] {
            case "*":
                quantifier = Quantifier(minimum: 0, maximum: nil)
                index += 1
            case "+":
                quantifier = Quantifier(minimum: 1, maximum: nil)
                index += 1
            case "?":
                quantifier = Quantifier(minimum: 0, maximum: 1)
                index += 1
            case "{":
                let start = index
                index += 1
                var digits = ""
                while !isAtEnd, characters[index].isNumber {
                    digits.append(characters[index])
                    index += 1
                }
                guard let minimum = Int(digits), !isAtEnd else {
                    index = start
                    return nil
                }
                var maximum: Int? = minimum
                if characters[index] == "," {
                    index += 1
                    var upper = ""
                    while !isAtEnd, characters[index].isNumber {
                        upper.append(characters[index])
                        index += 1
                    }
                    maximum = Int(upper)
                }
                guard !isAtEnd, characters[index] == "}" else {
                    index = start
                    return nil
                }
                index += 1
                quantifier = Quantifier(minimum: minimum, maximum: maximum)
            default:
                return nil
            }
            // Lazy and possessive modifiers.
            if !isAtEnd, characters[index] == "?" || characters[index] == "+" {
                index += 1
            }
            return quantifier
        }
    }

    // MARK: Examples

    struct ExampleGenerator {
        private static let digits = Array("4821")
        private static let letters = Array("text")
        private static let wordCharacters = Array("word")
        private var digitIndex = 0
        private var letterIndex = 0
        private var wordIndex = 0

        mutating func generate(_ atoms: [Atom]) -> String? {
            // Take the first branch of an alternation.
            let branch = atoms.split { $0.kind == .alternation }.first.map(Array.init) ?? []
            var output = ""
            for atom in branch {
                guard let piece = generate(atom) else { return nil }
                output += piece
            }
            return output
        }

        private mutating func generate(_ atom: Atom) -> String? {
            let isClassLike: Bool
            switch atom.kind {
            case .classEscape, .any, .characterClass: isClassLike = true
            default: isClassLike = false
            }
            let count = repetitions(for: atom.quantifier, isClassLike: isClassLike)
            var output = ""
            for _ in 0..<count {
                guard let piece = generateOnce(atom.kind) else { return nil }
                output += piece
            }
            return output
        }

        private func repetitions(for quantifier: Quantifier?, isClassLike: Bool) -> Int {
            guard let quantifier else { return 1 }
            if let maximum = quantifier.maximum, maximum == quantifier.minimum {
                return maximum
            }
            let preferred = isClassLike ? 4 : 1
            var count = max(quantifier.minimum, preferred)
            if let maximum = quantifier.maximum {
                count = min(count, maximum)
            }
            return count
        }

        private mutating func generateOnce(_ kind: AtomKind) -> String? {
            switch kind {
            case let .literal(character):
                return String(character)
            case let .classEscape(escape):
                switch escape {
                case .digit: return nextDigit()
                case .word: return nextWordCharacter()
                case .space: return " "
                case .notDigit: return nextLetter()
                case .notWord: return "-"
                case .notSpace: return nextLetter()
                }
            case .any:
                return nextLetter()
            case let .characterClass(content):
                return sample(fromClass: content)
            case let .group(group):
                switch group.kind {
                case .lookaround: return ""
                case .capturing, .nonCapturing: return generate(group.atoms)
                }
            case .anchor:
                return ""
            case .alternation, .unsupported:
                return nil
            }
        }

        private mutating func sample(fromClass content: String) -> String? {
            guard !content.hasPrefix("^"), !content.contains("[") else { return nil }
            let characters = Array(content)
            if content.contains("\\d") || content.contains("0-9") {
                return nextDigit()
            }
            if content.contains("a-z") {
                return nextLetter()
            }
            if content.contains("A-Z") {
                return nextLetter().uppercased()
            }
            if content.contains("\\w") {
                return nextWordCharacter()
            }
            guard let first = characters.first else { return nil }
            if first == "\\" {
                guard characters.count > 1 else { return nil }
                let escaped = characters[1]
                return escaped.isLetter || escaped.isNumber ? nil : String(escaped)
            }
            return String(first)
        }

        private mutating func nextDigit() -> String {
            defer { digitIndex += 1 }
            return String(Self.digits[digitIndex % Self.digits.count])
        }

        private mutating func nextLetter() -> String {
            defer { letterIndex += 1 }
            return String(Self.letters[letterIndex % Self.letters.count])
        }

        private mutating func nextWordCharacter() -> String {
            defer { wordIndex += 1 }
            return String(Self.wordCharacters[wordIndex % Self.wordCharacters.count])
        }
    }
}
