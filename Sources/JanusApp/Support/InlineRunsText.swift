import AppKit
import SwiftUI

/// One styled run inside `InlineRunsText`, drawn like a CSS inline `<span>`: optional padding,
/// rounded fill, inset ring, a 2pt bottom bar (`box-shadow: inset 0 -2px 0`), and strikethrough.
struct InlineRun: Equatable {
    var text: String
    var size: CGFloat?
    var weight: JanusWeight?
    var mono = false
    var color: Color?
    var fill: Color?
    /// 1pt inset border, like `box-shadow: inset 0 0 0 1px`.
    var ring: Color?
    /// 2pt bar along the bottom inside the padding box.
    var underbar: Color?
    var strikethrough = false
    var horizontalPadding: CGFloat = 0
    var verticalPadding: CGFloat = 0
    var cornerRadius: CGFloat = 0

    static func plain(_ text: String) -> InlineRun {
        InlineRun(text: text)
    }

    var isDecorated: Bool {
        fill != nil || ring != nil || underbar != nil || horizontalPadding > 0
    }
}

/// Wrapping text built from styled runs, laid out with a CSS line height (`line-height` × size)
/// and `white-space: pre-wrap`. Height follows the proposed width.
struct InlineRunsText: NSViewRepresentable {
    var runs: [InlineRun]
    var baseSize: CGFloat
    var baseWeight: JanusWeight = .regular
    var baseColor: Color
    /// CSS line-height multiple.
    var lineHeight: CGFloat
    var accessibilityLabel: String?

    func makeNSView(context: Context) -> InlineRunsTextView {
        let view = InlineRunsTextView()
        view.update(with: attributedString(), lineHeightPoints: lineHeightPoints)
        view.setAccessibilityLabel(accessibilityLabel ?? runs.map(\.text).joined())
        return view
    }

    func updateNSView(_ view: InlineRunsTextView, context: Context) {
        view.update(with: attributedString(), lineHeightPoints: lineHeightPoints)
        view.setAccessibilityLabel(accessibilityLabel ?? runs.map(\.text).joined())
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: InlineRunsTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 400
        return CGSize(width: width, height: nsView.height(forWidth: width))
    }

    private var lineHeightPoints: CGFloat {
        // Chrome lays out in 1/64-point units.
        (lineHeight * baseSize * 64).rounded(.down) / 64
    }

    private func attributedString() -> NSAttributedString {
        let result = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeightPoints
        paragraph.maximumLineHeight = lineHeightPoints
        paragraph.lineBreakMode = .byWordWrapping

        for run in runs {
            let size = run.size ?? baseSize
            let font = JanusFonts.nsFont(size: size, weight: run.weight ?? baseWeight, mono: run.mono)
            let baseFont = JanusFonts.nsFont(size: baseSize, weight: baseWeight, mono: false)
            // Center each run on the line the way CSS splits half-leading above and below;
            // smaller runs sit on the shared baseline.
            let baseContent = baseFont.ascender - baseFont.descender
            let baselineOffset = (lineHeightPoints - baseContent) / 2
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor(run.color ?? baseColor),
                .paragraphStyle: paragraph,
                .baselineOffset: baselineOffset
            ]
            if run.mono {
                attributes[.kern] = JanusFonts.monoTracking(size: size)
            }
            if run.strikethrough {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                attributes[.strikethroughColor] = NSColor(run.color ?? baseColor)
            }

            if run.isDecorated, !run.text.isEmpty {
                // Leading padding: a zero-width space whose advance is the padding.
                if run.horizontalPadding > 0 {
                    var spacer = attributes
                    spacer[.kern] = run.horizontalPadding
                    spacer.removeValue(forKey: .strikethroughStyle)
                    result.append(NSAttributedString(string: "\u{200B}", attributes: spacer))
                }
                let decoration = InlineRunDecoration(
                    fill: run.fill.map { NSColor($0) },
                    ring: run.ring.map { NSColor($0) },
                    underbar: run.underbar.map { NSColor($0) },
                    horizontalPadding: run.horizontalPadding,
                    verticalPadding: run.verticalPadding,
                    cornerRadius: run.cornerRadius,
                    ascender: font.ascender,
                    descender: font.descender
                )
                let body = NSMutableAttributedString(string: run.text, attributes: attributes)
                body.addAttribute(.janusInlineDecoration, value: decoration, range: NSRange(location: 0, length: body.length))
                // Trailing padding: extra advance after the last character.
                if run.horizontalPadding > 0 {
                    let last = NSRange(location: body.length - 1, length: 1)
                    let existingKern = (attributes[.kern] as? CGFloat) ?? 0
                    body.addAttribute(.kern, value: existingKern + run.horizontalPadding, range: last)
                }
                result.append(body)
            } else {
                result.append(NSAttributedString(string: run.text, attributes: attributes))
            }
        }
        return result
    }
}

final class InlineRunDecoration: NSObject {
    let fill: NSColor?
    let ring: NSColor?
    let underbar: NSColor?
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let cornerRadius: CGFloat
    let ascender: CGFloat
    let descender: CGFloat

    init(
        fill: NSColor?,
        ring: NSColor?,
        underbar: NSColor?,
        horizontalPadding: CGFloat,
        verticalPadding: CGFloat,
        cornerRadius: CGFloat,
        ascender: CGFloat,
        descender: CGFloat
    ) {
        self.fill = fill
        self.ring = ring
        self.underbar = underbar
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
        self.cornerRadius = cornerRadius
        self.ascender = ascender
        self.descender = descender
    }
}

extension NSAttributedString.Key {
    static let janusInlineDecoration = NSAttributedString.Key("com.janusapp.inlineDecoration")
}

/// A non-editable text view that draws `InlineRunDecoration` backgrounds under its glyphs.
final class InlineRunsTextView: NSView {
    private let storage = NSTextStorage()
    private let layoutManager = InlineRunsLayoutManager()
    private let container = NSTextContainer(size: CGSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
    private var lastWidth: CGFloat = 0

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        setAccessibilityRole(.staticText)
        setAccessibilityElement(true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(with string: NSAttributedString, lineHeightPoints: CGFloat) {
        guard !storage.isEqual(to: string) else { return }
        storage.setAttributedString(string)
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        container.size = CGSize(width: max(1, width), height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: container)
        return ceil(layoutManager.usedRect(for: container).height)
    }

    override func layout() {
        super.layout()
        if abs(bounds.width - lastWidth) > 0.5 {
            lastWidth = bounds.width
            container.size = CGSize(width: bounds.width, height: .greatestFiniteMagnitude)
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let range = layoutManager.glyphRange(for: container)
        layoutManager.drawBackground(forGlyphRange: range, at: .zero)
        layoutManager.drawGlyphs(forGlyphRange: range, at: .zero)
    }
}

/// Draws each decorated run's padded, rounded box before the glyphs, one box per line it spans.
final class InlineRunsLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let container = textContainers.first else { return }
        let characterRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)

        storage.enumerateAttribute(.janusInlineDecoration, in: characterRange) { value, range, _ in
            guard let decoration = value as? InlineRunDecoration else { return }
            let glyphRange = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var lineRects: [(rect: CGRect, baseline: CGFloat)] = []

            enumerateLineFragments(forGlyphRange: glyphRange) { lineRect, _, _, lineGlyphRange, _ in
                let intersection = NSIntersectionRange(lineGlyphRange, glyphRange)
                guard intersection.length > 0 else { return }
                let bounds = self.boundingRect(forGlyphRange: intersection, in: container)
                let glyphLocation = self.location(forGlyphAt: intersection.location)
                let baseline = lineRect.minY + glyphLocation.y
                lineRects.append((bounds, baseline))
            }

            for (index, entry) in lineRects.enumerated() {
                let isFirst = index == 0
                let top = entry.baseline - decoration.ascender - decoration.verticalPadding
                let bottom = entry.baseline - decoration.descender + decoration.verticalPadding
                var minX = entry.rect.minX
                let maxX = entry.rect.maxX
                if isFirst {
                    minX -= decoration.horizontalPadding
                }
                let box = CGRect(x: origin.x + minX, y: origin.y + top, width: maxX - minX, height: bottom - top)
                let path = NSBezierPath(roundedRect: box, xRadius: decoration.cornerRadius, yRadius: decoration.cornerRadius)

                if let fill = decoration.fill {
                    fill.setFill()
                    path.fill()
                }
                if let ring = decoration.ring {
                    NSGraphicsContext.saveGraphicsState()
                    path.addClip()
                    let inset = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: max(0, decoration.cornerRadius - 0.5), yRadius: max(0, decoration.cornerRadius - 0.5))
                    inset.lineWidth = 1
                    ring.setStroke()
                    inset.stroke()
                    NSGraphicsContext.restoreGraphicsState()
                }
                if let underbar = decoration.underbar {
                    NSGraphicsContext.saveGraphicsState()
                    path.addClip()
                    underbar.setFill()
                    CGRect(x: box.minX, y: box.maxY - 2, width: box.width, height: 2).fill()
                    NSGraphicsContext.restoreGraphicsState()
                }
            }
        }
    }
}
