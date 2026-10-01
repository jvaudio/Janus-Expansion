import Foundation

public enum PasteMode: String, Codable, CaseIterable, Sendable {
    case plainText
    case markdown
    case richText
    case html
    case rtf
}

public struct ExpansionContext: Codable, Equatable, Sendable {
    public var focusedApplication: FocusedApplication?
    public var clipboardText: String?
    public var selectedText: String?
    public var currentDate: Date
    public var localeIdentifier: String
    public var userVariables: [String: String]
    public var pasteMode: PasteMode
    public var mockedValues: [String: String]
    public var trustState: TrustState?
    public var packageProvenance: PackageProvenance?

    public init(
        focusedApplication: FocusedApplication? = nil,
        clipboardText: String? = nil,
        selectedText: String? = nil,
        currentDate: Date = Date(),
        localeIdentifier: String = Locale.current.identifier,
        userVariables: [String: String] = [:],
        pasteMode: PasteMode = .plainText,
        mockedValues: [String: String] = [:],
        trustState: TrustState? = nil,
        packageProvenance: PackageProvenance? = nil
    ) {
        self.focusedApplication = focusedApplication
        self.clipboardText = clipboardText
        self.selectedText = selectedText
        self.currentDate = currentDate
        self.localeIdentifier = localeIdentifier
        self.userVariables = userVariables
        self.pasteMode = pasteMode
        self.mockedValues = mockedValues
        self.trustState = trustState
        self.packageProvenance = packageProvenance
    }

    public static let preview = ExpansionContext()
}

public struct RenderedInsertion: Codable, Equatable, Sendable {
    public var text: String
    public var cursorOffset: Int?
    public var markdown: String?
    public var html: String?
    public var rtfData: Data?
    public var warnings: [String]
    public var requiredFormIDs: [String]
    public var contentSegments: [RenderedContentSegment]
    public var validationErrors: [String]

    public init(
        text: String,
        cursorOffset: Int? = nil,
        markdown: String? = nil,
        html: String? = nil,
        rtfData: Data? = nil,
        warnings: [String] = [],
        requiredFormIDs: [String] = [],
        contentSegments: [RenderedContentSegment] = [],
        validationErrors: [String] = []
    ) {
        self.text = text
        self.cursorOffset = cursorOffset
        self.markdown = markdown
        self.html = html
        self.rtfData = rtfData
        self.warnings = warnings
        self.requiredFormIDs = requiredFormIDs
        self.contentSegments = contentSegments
        self.validationErrors = validationErrors
    }

    public var normalizedInsertion: NormalizedInsertion {
        NormalizedInsertion(text: text, cursorOffset: cursorOffset)
    }
}

public enum RenderedContentSegment: Codable, Equatable, Sendable {
    case text(String)
    case image(SnippetAsset)
}

public enum ExpansionRenderer {
    private static let maximumNestedSnippetDepth = 12

    public static func requiresClipboard(
        snippet: Snippet,
        library: JanusLibrary? = nil,
        defaultPrefix: String = ":"
    ) -> Bool {
        requiresClipboard(
            snippet: snippet,
            library: library,
            defaultPrefix: defaultPrefix,
            stack: []
        )
    }

    public static func render(
        snippet: Snippet,
        context: ExpansionContext = .preview,
        library: JanusLibrary? = nil,
        defaultPrefix: String = ":"
    ) -> RenderedInsertion {
        render(
            snippet: snippet,
            context: context,
            library: library,
            defaultPrefix: defaultPrefix,
            stack: []
        )
    }

    public static func formFields(
        snippet: Snippet,
        library: JanusLibrary? = nil,
        defaultPrefix: String = ":"
    ) -> [FormFieldDefinition] {
        formFields(
            snippet: snippet,
            library: library,
            defaultPrefix: defaultPrefix,
            stack: []
        )
    }

    private static func render(
        snippet: Snippet,
        context: ExpansionContext,
        library: JanusLibrary?,
        defaultPrefix: String,
        stack: [UUID]
    ) -> RenderedInsertion {
        guard !stack.contains(snippet.id) else {
            return RenderedInsertion(
                text: "",
                warnings: ["Nested snippet recursion denied for \(snippet.title)."]
            )
        }
        guard stack.count < maximumNestedSnippetDepth else {
            return RenderedInsertion(
                text: "",
                warnings: ["Nested snippet depth limit exceeded for \(snippet.title)."]
            )
        }

        // Values supplied at render time (named regex captures, shared session values) unlock
        // bare `{{name}}` references; anything else stays literal.
        let parsed = TemplateParser.parse(
            snippet.markdown,
            knownReferences: Set(context.mockedValues.keys).union(context.userVariables.keys)
        )
        var rendered = TemplateRenderer.render(tokens: parsed.tokens, context: context, assets: snippet.assets) { reference in
            guard let library else {
                return RenderedInsertion(
                    text: "",
                    warnings: ["Nested snippet \(nestedDescription(reference)) requires library rendering support."]
                )
            }

            guard let nested = resolve(reference, in: library, defaultPrefix: defaultPrefix) else {
                return RenderedInsertion(
                    text: "",
                    warnings: ["Nested snippet \(nestedDescription(reference)) was not found."]
                )
            }

            guard nested.trust == .trusted else {
                return RenderedInsertion(
                    text: "",
                    warnings: ["Nested snippet \(nested.title) requires trust before rendering."]
                )
            }

            guard nested.insertionMode != .action else {
                return RenderedInsertion(
                    text: "",
                    warnings: ["Nested snippet \(nested.title) is an action and cannot render inside another snippet."]
                )
            }

            return render(
                snippet: nested,
                context: context,
                library: library,
                defaultPrefix: defaultPrefix,
                stack: stack + [snippet.id]
            )
        }
        rendered.markdown = snippet.insertionMode == .markdown || snippet.insertionMode == .richText
            ? rendered.text
            : nil
        if snippet.insertionMode == .richText, context.pasteMode == .richText || context.pasteMode == .html || context.pasteMode == .rtf {
            rendered.html = MarkdownHTMLRenderer.render(rendered.text)
        }
        rendered.warnings.append(contentsOf: parsed.issues.map(\.message))

        return rendered
    }

    private static func resolve(
        _ reference: NestedSnippetReference,
        in library: JanusLibrary,
        defaultPrefix: String
    ) -> Snippet? {
        if let snippetID = reference.snippetID {
            return library.snippets.first { $0.id == snippetID }
        }

        guard let trigger = reference.trigger else { return nil }
        return library.snippets.first { snippet in
            snippet.triggers.contains { snippetTrigger in
                snippetTrigger.value == trigger
                    || CompiledSnippetMatcher.effectiveTrigger(snippetTrigger, defaultPrefix: defaultPrefix) == trigger
            }
        }
    }

    private static func requiresClipboard(
        snippet: Snippet,
        library: JanusLibrary?,
        defaultPrefix: String,
        stack: [UUID]
    ) -> Bool {
        guard !stack.contains(snippet.id), stack.count < maximumNestedSnippetDepth else {
            return false
        }

        let tokens = TemplateParser.parse(snippet.markdown).tokens
        if tokensContainClipboard(tokens) {
            return true
        }

        for reference in nestedReferences(in: tokens) {
            guard let library,
                  let nested = resolve(reference, in: library, defaultPrefix: defaultPrefix),
                  nested.trust == .trusted,
                  nested.insertionMode != .action
            else {
                continue
            }

            if requiresClipboard(
                snippet: nested,
                library: library,
                defaultPrefix: defaultPrefix,
                stack: stack + [snippet.id]
            ) {
                return true
            }
        }

        return false
    }

    private static func tokensContainClipboard(_ tokens: [SnippetToken]) -> Bool {
        for token in tokens {
            switch token {
            case .clipboard:
                return true
            case .optionalSection(let section):
                if tokensContainClipboard(section.tokens) { return true }
            case .conditional(_, let thenTokens, let elseTokens):
                if tokensContainClipboard(thenTokens) || tokensContainClipboard(elseTokens) { return true }
            case .repeatSection(_, _, let repeatedTokens):
                if tokensContainClipboard(repeatedTokens) { return true }
            default:
                continue
            }
        }
        return false
    }

    private static func nestedDescription(_ reference: NestedSnippetReference) -> String {
        reference.trigger ?? reference.snippetID?.uuidString ?? "reference"
    }

    private static func formFields(
        snippet: Snippet,
        library: JanusLibrary?,
        defaultPrefix: String,
        stack: [UUID]
    ) -> [FormFieldDefinition] {
        guard !stack.contains(snippet.id) else { return [] }
        let parsed = TemplateParser.parse(snippet.markdown)
        var fields = TemplateParser.formFields(in: parsed.tokens)

        func appendUnique(_ nestedFields: [FormFieldDefinition]) {
            for field in nestedFields where !fields.contains(where: { $0.id == field.id }) {
                fields.append(field)
            }
        }

        for reference in nestedReferences(in: parsed.tokens) {
            guard let library,
                  let nested = resolve(reference, in: library, defaultPrefix: defaultPrefix),
                  nested.trust == .trusted,
                  nested.insertionMode != .action
            else {
                continue
            }

            appendUnique(formFields(
                snippet: nested,
                library: library,
                defaultPrefix: defaultPrefix,
                stack: stack + [snippet.id]
            ))
        }

        return fields
    }

    private static func nestedReferences(in tokens: [SnippetToken]) -> [NestedSnippetReference] {
        tokens.flatMap { token -> [NestedSnippetReference] in
            switch token {
            case let .nestedSnippet(reference):
                return [reference]
            case let .optionalSection(section):
                return nestedReferences(in: section.tokens)
            case let .conditional(_, thenTokens, elseTokens):
                return nestedReferences(in: thenTokens) + nestedReferences(in: elseTokens)
            case let .repeatSection(_, _, tokens):
                return nestedReferences(in: tokens)
            default:
                return []
            }
        }
    }
}

public enum MarkdownHTMLRenderer {
    public static func render(_ markdown: String) -> String {
        let blocks = markdown.components(separatedBy: "\n")
        var html: [String] = []
        var unorderedItems: [String] = []
        var orderedItems: [String] = []

        func flushLists() {
            if !unorderedItems.isEmpty {
                html.append("<ul>\(unorderedItems.joined())</ul>")
                unorderedItems.removeAll()
            }
            if !orderedItems.isEmpty {
                html.append("<ol>\(orderedItems.joined())</ol>")
                orderedItems.removeAll()
            }
        }

        var lineIndex = 0
        while lineIndex < blocks.count {
            let line = blocks[lineIndex]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else {
                flushLists()
                lineIndex += 1
                continue
            }

            if lineIndex + 1 < blocks.count, isTableSeparator(blocks[lineIndex + 1]), trimmed.contains("|") {
                flushLists()
                let headers = tableCells(trimmed)
                var rows: [[String]] = []
                lineIndex += 2
                while lineIndex < blocks.count, blocks[lineIndex].contains("|"), !blocks[lineIndex].trimmingCharacters(in: .whitespaces).isEmpty {
                    rows.append(tableCells(blocks[lineIndex])); lineIndex += 1
                }
                let head = headers.map { "<th>\(inlineHTML($0))</th>" }.joined()
                let body = rows.map { row in "<tr>" + headers.indices.map { index in "<td>\(inlineHTML(index < row.count ? row[index] : ""))</td>" }.joined() + "</tr>" }.joined()
                html.append("<table><thead><tr>\(head)</tr></thead><tbody>\(body)</tbody></table>")
                continue
            }

            if let heading = headingLevelAndText(trimmed) {
                flushLists()
                html.append("<h\(heading.level)>\(inlineHTML(heading.text))</h\(heading.level)>")
                lineIndex += 1
                continue
            }

            if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") {
                orderedItems.removeAll()
                let checked = trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ")
                let body = String(trimmed.dropFirst(6))
                unorderedItems.append("<li>\(checked ? "[x] " : "[ ] ")\(inlineHTML(body))</li>")
                lineIndex += 1
                continue
            }

            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                orderedItems.removeAll()
                unorderedItems.append("<li>\(inlineHTML(String(trimmed.dropFirst(2))))</li>")
                lineIndex += 1
                continue
            }

            if let ordered = orderedListText(trimmed) {
                unorderedItems.removeAll()
                orderedItems.append("<li>\(inlineHTML(ordered))</li>")
                lineIndex += 1
                continue
            }

            flushLists()
            html.append("<p>\(inlineHTML(trimmed))</p>")
            lineIndex += 1
        }

        flushLists()
        return "<!doctype html><html><body>\(html.joined())</body></html>"
    }

    private static func tableCells(_ line: String) -> [String] {
        var cells: [String] = []
        var current = ""
        var isEscaping = false

        for character in line {
            if isEscaping {
                if character != "|", character != "\\" {
                    current.append("\\")
                }
                current.append(character)
                isEscaping = false
            } else if character == "\\" {
                isEscaping = true
            } else if character == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current.removeAll(keepingCapacity: true)
            } else {
                current.append(character)
            }
        }
        if isEscaping {
            current.append("\\")
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))

        if cells.first?.isEmpty == true {
            cells.removeFirst()
        }
        if cells.last?.isEmpty == true {
            cells.removeLast()
        }
        return cells
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let cells = tableCells(line)
        return !cells.isEmpty && cells.allSatisfy { cell in
            let value = cell.trimmingCharacters(in: CharacterSet(charactersIn: ": "))
            return value.count >= 3 && value.allSatisfy { $0 == "-" }
        }
    }

    private static func headingLevelAndText(_ line: String) -> (level: Int, text: String)? {
        let hashes = line.prefix { $0 == "#" }.count
        guard hashes > 0, hashes <= 6, line.dropFirst(hashes).hasPrefix(" ") else {
            return nil
        }
        return (hashes, String(line.dropFirst(hashes + 1)))
    }

    private static func orderedListText(_ line: String) -> String? {
        guard let dot = line.firstIndex(of: ".") else { return nil }
        let prefix = line[..<dot]
        guard !prefix.isEmpty, prefix.allSatisfy(\.isNumber) else { return nil }
        let afterDot = line[line.index(after: dot)...]
        guard afterDot.hasPrefix(" ") else { return nil }
        return String(afterDot.dropFirst())
    }

    private static func inlineHTML(_ markdown: String) -> String {
        var html = escape(markdown)
        html = replacePairs(in: html, delimiter: "**", open: "<strong>", close: "</strong>")
        html = replacePairs(in: html, delimiter: "`", open: "<code>", close: "</code>")
        html = replacePairs(in: html, delimiter: "_", open: "<em>", close: "</em>")
        return html
    }

    private static func replacePairs(in text: String, delimiter: String, open: String, close: String) -> String {
        var parts = text.components(separatedBy: delimiter)
        guard parts.count > 2 else { return text }
        var result = parts.removeFirst()
        var isOpen = true
        for part in parts {
            result += isOpen ? open : close
            result += part
            isOpen.toggle()
        }
        if !isOpen {
            result += close
        }
        return result
    }

    private static func escape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
