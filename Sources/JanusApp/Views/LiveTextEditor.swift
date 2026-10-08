import AppKit
import JanusCore
import SwiftUI

enum LiveEditorStyle {
    /// Markdown shown as formatted text. The source keeps its Markdown; block and inline
    /// markers are hidden or drawn as their rendered glyphs at layout time.
    case markdown
    /// SF Mono source, used for Plain and Action snippets.
    case code
}

/// The editor body. The text storage always holds the snippet's exact source, so formatting
/// commands, templates, and saved Markdown are never rewritten by the display.
struct LiveTextEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var selectedRange: NSRange
    var theme: JanusTheme
    var style: LiveEditorStyle
    var showsMarkup = false
    var horizontalInset: CGFloat = 30
    var verticalInset: CGFloat = 26

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage()
        let layoutManager = LiveLayoutManager()
        layoutManager.delegate = context.coordinator
        storage.addLayoutManager(layoutManager)

        let container = NSTextContainer(containerSize: NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)

        let textView = NSTextView(frame: .zero, textContainer: container)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.isRichText = false
        textView.importsGraphics = false
        // Source text takes its fonts from the theme, never from the Fonts panel. With the panel
        // hooked up, setting `typingAttributes` also reads the storage over the current selection.
        textView.usesFontPanel = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.textContainerInset = NSSize(width: horizontalInset, height: verticalInset)
        textView.delegate = context.coordinator
        storage.delegate = context.coordinator

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView

        context.coordinator.textView = textView
        context.coordinator.layoutManager = layoutManager
        context.coordinator.isUpdating = true
        textView.string = text
        context.coordinator.isUpdating = false
        context.coordinator.restyle()
        context.coordinator.startBlinking()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        let previousSignature = coordinator.styleSignature
        coordinator.parent = self
        guard let textView = coordinator.textView else { return }

        textView.textContainerInset = NSSize(width: horizontalInset, height: verticalInset)

        if textView.string != text {
            coordinator.isUpdating = true
            textView.string = text
            coordinator.isUpdating = false
            // The storage was restyled during the edit; the view-side state follows it here.
            coordinator.refreshEditorChrome()
        }

        if coordinator.styleSignature != previousSignature {
            coordinator.restyle()
        }

        let length = (textView.string as NSString).length
        let clamped = NSRange(
            location: min(selectedRange.location, length),
            length: min(selectedRange.length, max(0, length - min(selectedRange.location, length)))
        )
        if textView.selectedRange() != clamped {
            textView.setSelectedRange(clamped)
            textView.scrollRangeToVisible(clamped)
        }
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.stopBlinking()
    }

    // MARK: Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate, NSLayoutManagerDelegate {
        var parent: LiveTextEditor
        weak var textView: NSTextView?
        weak var layoutManager: LiveLayoutManager?
        var isUpdating = false
        private var cursorRanges: [NSRange] = []
        private var blinkTimer: Timer?
        private var isCaretVisible = true

        init(parent: LiveTextEditor) {
            self.parent = parent
        }

        var styleSignature: String {
            "\(parent.style)-\(parent.showsMarkup)-\(parent.theme.editorFontSignature)-\(parent.theme.isDark)"
        }

        private var styler: LiveMarkdownStyler {
            LiveMarkdownStyler(theme: parent.theme, style: parent.style, showsMarkup: parent.showsMarkup)
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdating, let textView = notification.object as? NSTextView else { return }
            // The edit is complete here, so the text view and layout manager are safe to touch.
            refreshEditorChrome()
            parent.text = textView.string
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            let range = textView.selectedRange()
            if parent.selectedRange != range {
                parent.selectedRange = range
            }
        }

        nonisolated func textStorage(
            _ textStorage: NSTextStorage,
            didProcessEditing editedMask: NSTextStorageEditActions,
            range editedRange: NSRange,
            changeInLength delta: Int
        ) {
            guard editedMask.contains(.editedCharacters) else { return }
            // Text storage delegate callbacks arrive on the main thread with the text view.
            nonisolated(unsafe) let storage = textStorage
            MainActor.assumeIsolated {
                // Only the storage may change here. The text view's selection still describes
                // the text before this edit and the layout manager has not processed it yet, so
                // anything that reads either one works on stale ranges. Setting typing
                // attributes from here threw an NSRangeException whenever a selection was
                // replaced by shorter text, which left the layout manager out of sync with the
                // storage and crashed the next redraw.
                restyleStorage(storage)
            }
        }

        /// Restyles the source and brings the text view in line with it. Call this outside of an
        /// edit: on setup, when the style changes, or after a programmatic text change.
        func restyle() {
            guard let storage = textView?.textStorage else { return }
            restyleStorage(storage)
            refreshEditorChrome()
        }

        /// Applies the styler to the text storage only, which is all `didProcessEditing` allows.
        private func restyleStorage(_ storage: NSTextStorage) {
            cursorRanges = styler.apply(to: storage)
        }

        /// Typing attributes, caret color, checkbox colors, and the caret token blink. This reads
        /// the selection and writes temporary attributes, so it must run outside of an edit.
        func refreshEditorChrome() {
            if let textView {
                textView.typingAttributes = styler.bodyAttributes
                textView.insertionPointColor = NSColor(parent.theme.accent)
            }
            if let layoutManager {
                layoutManager.boxStrokeColor = NSColor(parent.theme.muted)
                layoutManager.boxCheckedColor = NSColor(parent.theme.accent)
                // Drop blink colors left on characters that are no longer part of a caret token,
                // for example the bar of a `$|$` the user has just typed into.
                if let length = layoutManager.textStorage?.length, length > 0 {
                    layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: length))
                }
            }
            applyCaretVisibility()
        }

        // Glyph substitution: hidden markers become null glyphs, list markers become bullets,
        // and task markers become a fixed-width space the layout manager draws a checkbox into.
        nonisolated func layoutManager(
            _ layoutManager: NSLayoutManager,
            shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
            properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
            characterIndexes charIndexes: UnsafePointer<Int>,
            font aFont: NSFont,
            forGlyphRange glyphRange: NSRange
        ) -> Int {
            guard let storage = layoutManager.textStorage else { return 0 }
            let count = glyphRange.length
            var newGlyphs = Array(UnsafeBufferPointer(start: glyphs, count: count))
            var newProperties = Array(UnsafeBufferPointer(start: props, count: count))
            var changed = false

            for index in 0..<count {
                let characterIndex = charIndexes[index]
                guard characterIndex < storage.length,
                      let raw = storage.attribute(.janusMarkup, at: characterIndex, effectiveRange: nil) as? Int,
                      let role = MarkupRole(rawValue: raw)
                else {
                    continue
                }

                switch role {
                case .hidden:
                    newProperties[index] = .null
                    changed = true
                case .bullet:
                    var character: UniChar = 0x2022
                    var glyph: CGGlyph = 0
                    if CTFontGetGlyphsForCharacters(aFont as CTFont, &character, &glyph, 1), glyph != 0 {
                        newGlyphs[index] = glyph
                        changed = true
                    }
                case .taskBox, .taskBoxChecked:
                    newProperties[index] = .controlCharacter
                    changed = true
                case .cursorBar:
                    continue
                }
            }

            guard changed else { return 0 }
            layoutManager.setGlyphs(newGlyphs, properties: newProperties, characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange)
            return count
        }

        nonisolated func layoutManager(
            _ layoutManager: NSLayoutManager,
            shouldUse action: NSLayoutManager.ControlCharacterAction,
            forControlCharacterAt charIndex: Int
        ) -> NSLayoutManager.ControlCharacterAction {
            guard let storage = layoutManager.textStorage,
                  charIndex < storage.length,
                  let raw = storage.attribute(.janusMarkup, at: charIndex, effectiveRange: nil) as? Int,
                  let role = MarkupRole(rawValue: raw),
                  role == .taskBox || role == .taskBoxChecked
            else {
                return action
            }
            return .whitespace
        }

        nonisolated func layoutManager(
            _ layoutManager: NSLayoutManager,
            boundingBoxForControlGlyphAt glyphIndex: Int,
            for textContainer: NSTextContainer,
            proposedLineFragment proposedRect: NSRect,
            glyphPosition: NSPoint,
            characterIndex charIndex: Int
        ) -> NSRect {
            // An 18pt box plus the 10pt gap before the task text.
            NSRect(x: glyphPosition.x, y: glyphPosition.y, width: 28, height: proposedRect.height)
        }

        // MARK: Caret token blink

        func startBlinking() {
            guard blinkTimer == nil else { return }
            let timer = Timer(timeInterval: 0.55, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isCaretVisible.toggle()
                    self.applyCaretVisibility()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            blinkTimer = timer
        }

        func stopBlinking() {
            blinkTimer?.invalidate()
            blinkTimer = nil
        }

        private func applyCaretVisibility() {
            guard let layoutManager, let length = layoutManager.textStorage?.length else { return }
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            for range in cursorRanges where NSMaxRange(range) <= length {
                let visible = reduceMotion || isCaretVisible
                layoutManager.addTemporaryAttribute(
                    .foregroundColor,
                    value: visible ? NSColor(parent.theme.accent) : NSColor.clear,
                    forCharacterRange: range
                )
            }
        }
    }
}

// MARK: - Markup roles

extension NSAttributedString.Key {
    static let janusMarkup = NSAttributedString.Key("com.janusapp.markup")
}

enum MarkupRole: Int {
    case hidden = 1
    case bullet
    case taskBox
    case taskBoxChecked
    case cursorBar
}

/// Draws task checkboxes into the space reserved by task markers.
final class LiveLayoutManager: NSLayoutManager {
    var boxStrokeColor: NSColor = .secondaryLabelColor
    var boxCheckedColor: NSColor = .controlAccentColor

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage else { return }
        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)

        storage.enumerateAttribute(.janusMarkup, in: characters) { value, range, _ in
            guard let raw = value as? Int,
                  let role = MarkupRole(rawValue: raw),
                  role == .taskBox || role == .taskBoxChecked
            else {
                return
            }

            for characterIndex in range.location..<NSMaxRange(range) {
                let glyphIndex = self.glyphIndexForCharacter(at: characterIndex)
                guard glyphIndex < self.numberOfGlyphs, let container = self.textContainer(forGlyphAt: glyphIndex, effectiveRange: nil) else { continue }
                let glyphRect = self.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: container)
                let lineRect = self.lineFragmentUsedRect(forGlyphAt: glyphIndex, effectiveRange: nil)
                let box = NSRect(
                    x: origin.x + glyphRect.minX + 0.75,
                    y: origin.y + lineRect.midY - 9 + 0.75,
                    width: 16.5,
                    height: 16.5
                )
                let path = NSBezierPath(roundedRect: box, xRadius: 4.5, yRadius: 4.5)
                path.lineWidth = 1.5
                if role == .taskBoxChecked {
                    self.boxCheckedColor.setFill()
                    path.fill()
                    let check = NSBezierPath()
                    check.move(to: NSPoint(x: box.minX + 4, y: box.midY))
                    check.line(to: NSPoint(x: box.minX + 7, y: box.midY + 3))
                    check.line(to: NSPoint(x: box.maxX - 3.5, y: box.midY - 3.5))
                    check.lineWidth = 1.8
                    check.lineCapStyle = .round
                    check.lineJoinStyle = .round
                    NSColor.white.setStroke()
                    check.stroke()
                } else {
                    self.boxStrokeColor.setStroke()
                    path.stroke()
                }
            }
        }
    }
}

// MARK: - Styler

/// Applies the design's editor typography to the raw source. Returns the ranges of `$|$`
/// caret tokens so the editor can blink them.
@MainActor
struct LiveMarkdownStyler {
    var theme: JanusTheme
    var style: LiveEditorStyle
    var showsMarkup: Bool

    private var bodySize: CGFloat { theme.editorPreviewBodySize }
    private var codeSize: CGFloat { theme.editorBodySize }

    var bodyAttributes: [NSAttributedString.Key: Any] {
        switch style {
        case .code:
            return [
                .font: theme.editorCodeNSFont,
                .foregroundColor: NSColor(theme.text),
                .paragraphStyle: paragraph(lineHeight: 1.75, size: codeSize, spacingAfter: 0),
                .baselineOffset: baselineOffset(lineHeight: 1.75, size: codeSize)
            ]
        case .markdown:
            return [
                .font: theme.editorPreviewBodyNSFont,
                .foregroundColor: NSColor(theme.text),
                .paragraphStyle: paragraph(lineHeight: 1.65, size: bodySize, spacingAfter: 10),
                .baselineOffset: baselineOffset(lineHeight: 1.65, size: bodySize)
            ]
        }
    }

    func apply(to storage: NSTextStorage) -> [NSRange] {
        let text = storage.string as NSString
        let full = NSRange(location: 0, length: text.length)
        storage.beginEditing()
        defer { storage.endEditing() }
        storage.setAttributes(bodyAttributes, range: full)

        guard style == .markdown else {
            return []
        }

        var cursorRanges: [NSRange] = []
        var isInFence = false
        text.enumerateSubstrings(in: full, options: [.byParagraphs, .substringNotRequired]) { _, lineRange, _, _ in
            let line = text.substring(with: lineRange)
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                isInFence.toggle()
                storage.addAttributes(codeLineAttributes, range: lineRange)
                return
            }
            if isInFence {
                storage.addAttributes(codeLineAttributes, range: lineRange)
                return
            }

            styleBlock(line: line, range: lineRange, in: storage)
            cursorRanges.append(contentsOf: styleInline(in: storage, lineRange: lineRange))
        }
        return cursorRanges
    }

    // MARK: Blocks

    private func styleBlock(line: String, range: NSRange, in storage: NSTextStorage) {
        let leading = line.prefix { $0 == " " || $0 == "\t" }.utf16.count
        let body = String(line.dropFirst(line.prefix { $0 == " " || $0 == "\t" }.count))

        if line.trimmingCharacters(in: .whitespaces).isEmpty {
            let blank = NSMutableParagraphStyle()
            blank.minimumLineHeight = 10
            blank.maximumLineHeight = 10
            storage.addAttribute(.paragraphStyle, value: blank, range: range)
            return
        }

        let hashes = body.prefix { $0 == "#" }.count
        if (1...6).contains(hashes), body.dropFirst(hashes).hasPrefix(" ") {
            let markerLength = leading + hashes + 1
            let (font, spacingBefore, spacingAfter, tracking): (NSFont, CGFloat, CGFloat, CGFloat) = switch hashes {
            case 1: (theme.editorPreviewHeadingNSFont(level: 1), 0, 12, -0.015)
            case 2: (theme.editorPreviewHeadingNSFont(level: 2), 10, 8, 0)
            default: (theme.editorPreviewHeadingNSFont(level: hashes), 8, 6, 0)
            }
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacingBefore = spacingBefore
            paragraph.paragraphSpacing = spacingAfter
            storage.addAttributes([
                .font: font,
                .paragraphStyle: paragraph,
                .kern: tracking * font.pointSize,
                .baselineOffset: 0
            ], range: range)
            mark(NSRange(location: range.location, length: min(markerLength, range.length)), in: storage)
            return
        }

        let taskPrefixes = ["- [ ] ", "- [x] ", "- [X] ", "* [ ] ", "* [x] "]
        if let prefix = taskPrefixes.first(where: { body.hasPrefix($0) }) {
            let start = range.location + leading
            storage.addAttribute(.paragraphStyle, value: paragraph(lineHeight: 1.65, size: bodySize, spacingAfter: 8), range: range)
            mark(NSRange(location: start, length: 2), in: storage)
            let checked = prefix.contains("x") || prefix.contains("X")
            if showsMarkup {
                mark(NSRange(location: start + 2, length: 4), in: storage)
            } else {
                storage.addAttribute(.janusMarkup, value: (checked ? MarkupRole.taskBoxChecked : MarkupRole.taskBox).rawValue, range: NSRange(location: start + 2, length: 1))
                storage.addAttribute(.janusMarkup, value: MarkupRole.hidden.rawValue, range: NSRange(location: start + 3, length: 3))
            }
            return
        }

        if body.hasPrefix("- ") || body.hasPrefix("* ") {
            let start = range.location + leading
            storage.addAttribute(.paragraphStyle, value: paragraph(lineHeight: 1.6, size: bodySize, spacingAfter: 6, headIndent: bulletIndent), range: range)
            storage.addAttribute(.baselineOffset, value: baselineOffset(lineHeight: 1.6, size: bodySize), range: range)
            if showsMarkup {
                mark(NSRange(location: start, length: 1), in: storage)
            } else {
                storage.addAttributes([
                    .janusMarkup: MarkupRole.bullet.rawValue,
                    .foregroundColor: NSColor(theme.accent),
                    .kern: max(0, 10 - spaceWidth)
                ], range: NSRange(location: start, length: 1))
            }
            return
        }

        if body.hasPrefix("> ") {
            storage.addAttributes([
                .font: theme.editorPreviewItalicNSFont(size: bodySize),
                .foregroundColor: NSColor(theme.muted)
            ], range: range)
            mark(NSRange(location: range.location + leading, length: 2), in: storage)
        }
    }

    // MARK: Inline

    private func styleInline(in storage: NSTextStorage, lineRange: NSRange) -> [NSRange] {
        let bodyFont = (storage.attribute(.font, at: lineRange.location, effectiveRange: nil) as? NSFont) ?? theme.editorPreviewBodyNSFont

        apply(#"\*\*(.+?)\*\*"#, in: storage, lineRange: lineRange, markers: (2, 2)) { inner in
            storage.addAttribute(.font, value: NSFontManager.shared.convert(bodyFont, toHaveTrait: .boldFontMask), range: inner)
        }
        apply(#"(?<![\*\w])\*(?![\*\s])(.+?)(?<![\*\s])\*(?!\*)"#, in: storage, lineRange: lineRange, markers: (1, 1)) { inner in
            storage.addAttribute(.font, value: theme.editorPreviewItalicNSFont(size: bodyFont.pointSize), range: inner)
        }
        apply(#"(?<![A-Za-z0-9_])_(?!\s)(.+?)(?<!\s)_(?![A-Za-z0-9_])"#, in: storage, lineRange: lineRange, markers: (1, 1)) { inner in
            storage.addAttribute(.font, value: theme.editorPreviewItalicNSFont(size: bodyFont.pointSize), range: inner)
        }
        apply(#"`([^`]+?)`"#, in: storage, lineRange: lineRange, markers: (1, 1)) { inner in
            storage.addAttributes([
                .font: theme.editorInlineCodeNSFont(size: bodyFont.pointSize * 0.92),
                .backgroundColor: NSColor(theme.surface)
            ], range: inner)
        }

        let text = storage.string as NSString
        if let link = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\(([^)]+)\)"#) {
            for match in link.matches(in: storage.string, range: lineRange) {
                let label = match.range(at: 1)
                storage.addAttributes([
                    .foregroundColor: NSColor(theme.accent),
                    .underlineStyle: NSUnderlineStyle.single.rawValue
                ], range: label)
                mark(NSRange(location: match.range.location, length: 1), in: storage)
                let tailStart = NSMaxRange(label)
                mark(NSRange(location: tailStart, length: NSMaxRange(match.range) - tailStart), in: storage)
            }
        }

        var cursorRanges: [NSRange] = []
        var searchRange = lineRange
        while searchRange.length > 0 {
            let found = text.range(of: CursorHint.marker, options: [], range: searchRange)
            guard found.location != NSNotFound else { break }
            let bar = NSRange(location: found.location + 1, length: 1)
            if showsMarkup {
                storage.addAttribute(.foregroundColor, value: NSColor(theme.accent), range: found)
            } else {
                mark(NSRange(location: found.location, length: 1), in: storage)
                mark(NSRange(location: found.location + 2, length: 1), in: storage)
                storage.addAttributes([
                    .foregroundColor: NSColor(theme.accent),
                    .font: NSFont.systemFont(ofSize: bodyFont.pointSize, weight: .heavy),
                    .janusMarkup: MarkupRole.cursorBar.rawValue
                ], range: bar)
                cursorRanges.append(bar)
            }
            let next = NSMaxRange(found)
            searchRange = NSRange(location: next, length: NSMaxRange(lineRange) - next)
        }
        return cursorRanges
    }

    private func apply(
        _ pattern: String,
        in storage: NSTextStorage,
        lineRange: NSRange,
        markers: (Int, Int),
        style: (NSRange) -> Void
    ) {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        for match in regex.matches(in: storage.string, range: lineRange) where match.numberOfRanges > 1 {
            // Skip spans already hidden by an earlier pattern (for example ** handled as bold).
            if let raw = storage.attribute(.janusMarkup, at: match.range.location, effectiveRange: nil) as? Int,
               raw == MarkupRole.hidden.rawValue {
                continue
            }
            style(match.range(at: 1))
            mark(NSRange(location: match.range.location, length: markers.0), in: storage)
            mark(NSRange(location: NSMaxRange(match.range) - markers.1, length: markers.1), in: storage)
        }
    }

    /// Hides Markdown markers, or shows them in `faint` when markup is visible.
    private func mark(_ range: NSRange, in storage: NSTextStorage) {
        guard range.length > 0, NSMaxRange(range) <= storage.length else { return }
        if showsMarkup {
            storage.addAttribute(.foregroundColor, value: NSColor(theme.faint), range: range)
        } else {
            storage.addAttribute(.janusMarkup, value: MarkupRole.hidden.rawValue, range: range)
        }
    }

    // MARK: Paragraph metrics

    private var codeLineAttributes: [NSAttributedString.Key: Any] {
        [
            .font: NSFont.monospacedSystemFont(ofSize: bodySize * 0.9, weight: .regular),
            .paragraphStyle: paragraph(lineHeight: 1.55, size: bodySize * 0.9, spacingAfter: 0),
            .baselineOffset: baselineOffset(lineHeight: 1.55, size: bodySize * 0.9)
        ]
    }

    private var spaceWidth: CGFloat {
        (" " as NSString).size(withAttributes: [.font: theme.editorPreviewBodyNSFont]).width
    }

    private var bulletIndent: CGFloat {
        ("• " as NSString).size(withAttributes: [.font: theme.editorPreviewBodyNSFont]).width + max(0, 10 - spaceWidth)
    }

    /// CSS line-height: a fixed line box with the glyphs centered in it.
    private func paragraph(lineHeight: CGFloat, size: CGFloat, spacingAfter: CGFloat, headIndent: CGFloat = 0) -> NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = (lineHeight * size).rounded()
        paragraph.maximumLineHeight = (lineHeight * size).rounded()
        paragraph.paragraphSpacing = spacingAfter
        paragraph.headIndent = headIndent
        paragraph.lineBreakMode = .byWordWrapping
        return paragraph
    }

    private func baselineOffset(lineHeight: CGFloat, size: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: size)
        let natural = font.ascender - font.descender + font.leading
        return max(0, (lineHeight * size - natural) / 2).rounded()
    }
}
