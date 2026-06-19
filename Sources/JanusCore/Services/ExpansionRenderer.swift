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

    public init(
        text: String,
        cursorOffset: Int? = nil,
        markdown: String? = nil,
        html: String? = nil,
        rtfData: Data? = nil,
        warnings: [String] = [],
        requiredFormIDs: [String] = []
    ) {
        self.text = text
        self.cursorOffset = cursorOffset
        self.markdown = markdown
        self.html = html
        self.rtfData = rtfData
        self.warnings = warnings
        self.requiredFormIDs = requiredFormIDs
    }

    public var normalizedInsertion: NormalizedInsertion {
        NormalizedInsertion(text: text, cursorOffset: cursorOffset)
    }
}

public enum ExpansionRenderer {
    public static func render(snippet: Snippet, context: ExpansionContext = .preview) -> RenderedInsertion {
        let normalized = CursorHint.normalize(snippet.markdown)
        let markdown = snippet.insertionMode == .markdown || snippet.insertionMode == .richText
            ? snippet.markdown.replacingOccurrences(of: CursorHint.marker, with: "")
            : nil

        return RenderedInsertion(
            text: normalized.text,
            cursorOffset: normalized.cursorOffset,
            markdown: markdown,
            warnings: contextWarnings(for: snippet, context: context)
        )
    }

    private static func contextWarnings(for snippet: Snippet, context: ExpansionContext) -> [String] {
        var warnings: [String] = []

        if snippet.markdown.contains("{{clipboard}}"), context.clipboardText == nil {
            warnings.append("Clipboard text is not available in the expansion context.")
        }

        if snippet.markdown.contains("{{selection}}"), context.selectedText == nil {
            warnings.append("Selected text is not available in the expansion context.")
        }

        return warnings
    }
}

