import AppKit
import JanusCore
import SwiftUI

struct WYSIWYGMarkdownEditor: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @Binding var markdown: String
    var mode: InsertionMode
    @State private var selectedRange = NSRange(location: 0, length: 0)
    @State private var editorMode: MarkdownEditorMode = .code

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        VStack(spacing: 0) {
            FormattingToolbar(editorMode: $editorMode, theme: theme) { command in
                let result = MarkdownFormatter.apply(command, to: markdown, selectedRange: selectedRange)
                markdown = result.text
                selectedRange = result.selectedRange
            }

            Rectangle().fill(theme.border).frame(height: 1)

            switch activeMode {
            case .code:
                MarkdownTextView(text: $markdown, selectedRange: $selectedRange, theme: theme)
            case .preview:
                EditableMarkdownPreview(markdown: $markdown, selectedRange: $selectedRange, theme: theme)
            case .split:
                HSplitView {
                    MarkdownTextView(text: $markdown, selectedRange: $selectedRange, theme: theme)
                        .frame(minWidth: 300)

                    EditableMarkdownPreview(markdown: $markdown, selectedRange: $selectedRange, theme: theme)
                        .frame(minWidth: 260)
                }
            }
        }
    }

    private var activeMode: MarkdownEditorMode {
        mode == .richText && editorMode == .code ? .split : editorMode
    }
}

private enum MarkdownEditorMode: String, CaseIterable, Identifiable {
    case code
    case preview
    case split

    var id: String { rawValue }

    var label: String {
        switch self {
        case .code: "Code"
        case .preview: "Preview"
        case .split: "Split"
        }
    }
}

private struct FormattingToolbar: View {
    @Binding var editorMode: MarkdownEditorMode
    var theme: JanusTheme
    var apply: (MarkdownFormatCommand) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Picker("Editor", selection: $editorMode) {
                ForEach(MarkdownEditorMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .tint(theme.accent)
            .frame(width: 190)
            .labelsHidden()
            .help("Switch between Markdown code, formatted preview, and split editor")

            Divider().frame(height: 18)

            FormatButton(systemImage: "bold", help: "Bold") { apply(.bold) }
            FormatButton(systemImage: "italic", help: "Italic") { apply(.italic) }
            FormatButton(systemImage: "chevron.left.forwardslash.chevron.right", help: "Inline Code") { apply(.inlineCode) }

            Divider().frame(height: 18)

            FormatButton(systemImage: "textformat.size", help: "Heading") { apply(.heading(level: 2)) }
            FormatButton(systemImage: "list.bullet", help: "Bulleted List") { apply(.unorderedList) }
            FormatButton(systemImage: "list.number", help: "Numbered List") { apply(.orderedList) }
            FormatButton(systemImage: "checklist", help: "Task List") { apply(.taskList) }
            FormatButton(systemImage: "increase.indent", help: "Indent List Item") { apply(.indent) }
            FormatButton(systemImage: "decrease.indent", help: "Outdent List Item") { apply(.outdent) }
            FormatButton(systemImage: "quote.opening", help: "Block Quote") { apply(.blockQuote) }

            Divider().frame(height: 18)

            FormatButton(systemImage: "link", help: "Link") { apply(.link) }
            FormatButton(systemImage: "curlybraces", help: "Code Block") { apply(.codeBlock) }

            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(theme.background)
    }
}

private struct FormatButton: View {
    var systemImage: String
    var help: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: 24, height: 22)
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}

private struct MarkdownTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var selectedRange: NSRange
    var theme: JanusTheme

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, selectedRange: $selectedRange)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true

        guard let textView = scrollView.documentView as? NSTextView else {
            return scrollView
        }

        textView.delegate = context.coordinator
        textView.string = text
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.font = theme.editorCodeNSFont
        textView.textContainerInset = NSSize(width: 14, height: 14)
        textView.drawsBackground = false
        textView.typingAttributes = [
            .font: theme.editorCodeNSFont,
            .foregroundColor: NSColor.labelColor
        ]
        configureWrapping(for: textView, in: scrollView)
        context.coordinator.textView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }

        if textView.font != theme.editorCodeNSFont {
            textView.font = theme.editorCodeNSFont
            textView.typingAttributes[.font] = theme.editorCodeNSFont
        }

        if textView.string != text {
            textView.string = text
        }

        let clampedRange = NSRange(
            location: min(selectedRange.location, (textView.string as NSString).length),
            length: min(selectedRange.length, max(0, (textView.string as NSString).length - selectedRange.location))
        )

        if textView.selectedRange() != clampedRange {
            textView.setSelectedRange(clampedRange)
            textView.scrollRangeToVisible(clampedRange)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        @Binding var text: String
        @Binding var selectedRange: NSRange
        weak var textView: NSTextView?

        init(text: Binding<String>, selectedRange: Binding<NSRange>) {
            self._text = text
            self._selectedRange = selectedRange
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text = textView.string
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            selectedRange = textView.selectedRange()
        }
    }
}

private struct EditableMarkdownPreview: NSViewRepresentable {
    @Binding var markdown: String
    @Binding var selectedRange: NSRange
    var theme: JanusTheme

    func makeCoordinator() -> Coordinator {
        Coordinator(markdown: $markdown, selectedRange: $selectedRange)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true

        guard let textView = scrollView.documentView as? NSTextView else {
            return scrollView
        }

        textView.delegate = context.coordinator
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.textContainerInset = NSSize(width: 16, height: 16)
        textView.drawsBackground = false
        configureWrapping(for: textView, in: scrollView)
        context.coordinator.textView = textView
        context.coordinator.render(markdown: markdown, theme: theme, in: textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        if (context.coordinator.lastRenderedMarkdown != markdown || context.coordinator.lastRenderedFontSignature != theme.editorFontSignature),
           !context.coordinator.isEditingPreview {
            context.coordinator.render(markdown: markdown, theme: theme, in: textView)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        @Binding var markdown: String
        @Binding var selectedRange: NSRange
        weak var textView: NSTextView?
        var lastRenderedMarkdown = ""
        var lastRenderedFontSignature = ""
        var isEditingPreview = false

        init(markdown: Binding<String>, selectedRange: Binding<NSRange>) {
            self._markdown = markdown
            self._selectedRange = selectedRange
        }

        @MainActor
        func render(markdown: String, theme: JanusTheme, in textView: NSTextView) {
            lastRenderedMarkdown = markdown
            lastRenderedFontSignature = theme.editorFontSignature
            textView.textStorage?.setAttributedString(MarkdownPreviewRenderer.render(markdown, theme: theme))
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            isEditingPreview = true
            markdown = textView.string
            lastRenderedMarkdown = markdown
            isEditingPreview = false
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            selectedRange = textView.selectedRange()
        }
    }
}

@MainActor
private func configureWrapping(for textView: NSTextView, in scrollView: NSScrollView) {
    scrollView.hasHorizontalScroller = false
    textView.isHorizontallyResizable = false
    textView.isVerticallyResizable = true
    textView.autoresizingMask = [.width]
    textView.textContainer?.widthTracksTextView = true
    textView.textContainer?.containerSize = NSSize(width: scrollView.contentSize.width, height: .greatestFiniteMagnitude)
}

private enum MarkdownPreviewRenderer {
    static func render(_ markdown: String, theme: JanusTheme) -> NSAttributedString {
        let output = NSMutableAttributedString()
        let lines = markdown.components(separatedBy: "\n")

        for (index, rawLine) in lines.enumerated() {
            output.append(renderBlock(rawLine, theme: theme))
            if index < lines.count - 1 {
                output.append(NSAttributedString(string: "\n"))
            }
        }

        return output
    }

    private static func renderBlock(_ line: String, theme: JanusTheme) -> NSAttributedString {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let leadingWhitespace = String(line.prefix { $0 == " " || $0 == "\t" })

        for level in 1...6 {
            let marker = String(repeating: "#", count: level) + " "
            if trimmed.hasPrefix(marker) {
                return attributed(String(trimmed.dropFirst(marker.count)), font: theme.editorPreviewHeadingNSFont(level: level), theme: theme, paragraphSpacing: level <= 2 ? 8 : 5)
            }
        }

        if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("- [x] ") {
            let checked = trimmed.hasPrefix("- [x] ")
            return attributed("\(leadingWhitespace)\(checked ? "☑" : "☐") \(trimmed.dropFirst(6))", font: theme.editorPreviewBodyNSFont, theme: theme, paragraphSpacing: 4)
        }

        if trimmed.hasPrefix("- ") {
            return attributed("\(leadingWhitespace)• \(trimmed.dropFirst(2))", font: theme.editorPreviewBodyNSFont, theme: theme, paragraphSpacing: 4)
        }

        if trimmed.range(of: #"^\d+\.\s"#, options: .regularExpression) != nil {
            return attributed("\(leadingWhitespace)\(trimmed)", font: theme.editorPreviewBodyNSFont, theme: theme, paragraphSpacing: 4)
        }

        if trimmed.hasPrefix("> ") {
            return attributed("“\(trimmed.dropFirst(2))”", font: theme.editorPreviewItalicNSFont(size: theme.editorPreviewFontSize), theme: theme, paragraphSpacing: 4, color: .secondaryLabelColor)
        }

        return attributed(line, font: theme.editorPreviewBodyNSFont, theme: theme, paragraphSpacing: 4)
    }

    private static func attributed(
        _ text: String,
        font: NSFont,
        theme: JanusTheme,
        paragraphSpacing: CGFloat,
        color: NSColor = .labelColor
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.paragraphSpacing = paragraphSpacing
        paragraph.lineBreakMode = .byWordWrapping

        let attributed = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
        )
        applyInlineMarkdown(to: attributed, baseFont: font, theme: theme, color: color, paragraph: paragraph)
        return attributed
    }

    private static func applyInlineMarkdown(
        to attributed: NSMutableAttributedString,
        baseFont: NSFont,
        theme: JanusTheme,
        color: NSColor,
        paragraph: NSParagraphStyle
    ) {
        applyPattern(#"\*\*(.+?)\*\*"#, to: attributed, attributes: [
            .font: NSFontManager.shared.convert(baseFont, toHaveTrait: .boldFontMask),
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ])

        applyPattern(#"(?<!\*)\*(?!\*)(.+?)(?<!\*)\*(?!\*)"#, to: attributed, attributes: [
            .font: theme.editorPreviewItalicNSFont(size: baseFont.pointSize),
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ])

        applyPattern(#"_(.+?)_"#, to: attributed, attributes: [
            .font: theme.editorPreviewItalicNSFont(size: baseFont.pointSize),
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ])

        applyPattern(#"`(.+?)`"#, to: attributed, attributes: [
            .font: theme.editorInlineCodeNSFont(size: baseFont.pointSize),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
            .backgroundColor: NSColor.quaternaryLabelColor.withAlphaComponent(0.18)
        ])

        applyPattern(#"\[(.+?)\]\((.+?)\)"#, to: attributed, attributes: [
            .font: baseFont,
            .foregroundColor: NSColor.linkColor,
            .paragraphStyle: paragraph,
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ])
    }

    private static func applyPattern(
        _ pattern: String,
        to attributed: NSMutableAttributedString,
        attributes: [NSAttributedString.Key: Any]
    ) {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        let fullRange = NSRange(location: 0, length: attributed.length)
        let source = attributed.string as NSString

        for match in regex.matches(in: attributed.string, range: fullRange).reversed() {
            guard match.numberOfRanges > 1 else { continue }
            let replacement = source.substring(with: match.range(at: 1))
            attributed.replaceCharacters(
                in: match.range,
                with: NSAttributedString(string: replacement, attributes: attributes)
            )
        }
    }
}
