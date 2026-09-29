import AppKit
import JanusCore
import SwiftUI

/// The Janus 27 design tokens. Colors resolve per appearance, and every font size
/// plus the listed pane widths and control heights scale with `uiTextScale`.
struct JanusTheme {
    var settings: JanusSettings
    var colorScheme: ColorScheme

    var isDark: Bool {
        colorScheme == .dark
    }

    /// The global text scale: 1.0, 1.15, 1.3, or 1.5.
    var scale: CGFloat {
        CGFloat(UITextScale.normalized(settings.uiTextScale))
    }

    /// Scales a base dimension from the design (for example a pane width or control height).
    func s(_ base: CGFloat) -> CGFloat {
        (base * scale).rounded(.toNearestOrEven)
    }

    // MARK: Neutrals

    var win: Color { isDark ? .rgba(19, 19, 26, 0.74) : .rgba(248, 248, 251, 0.76) }
    var settingsWin: Color { isDark ? .rgba(19, 19, 26, 0.76) : .rgba(248, 248, 251, 0.80) }
    var glass: Color { isDark ? .rgba(44, 44, 58, 0.50) : .rgba(255, 255, 255, 0.60) }
    var glassBorder: Color { isDark ? .white.opacity(0.09) : .black.opacity(0.07) }
    var hi: Color { isDark ? .white.opacity(0.07) : .white.opacity(0.85) }
    var paper: Color { isDark ? .white.opacity(0.035) : .white.opacity(0.72) }
    var surface: Color { isDark ? .white.opacity(0.06) : .black.opacity(0.035) }
    var hover: Color { isDark ? .white.opacity(0.075) : .black.opacity(0.05) }
    var line: Color { isDark ? .white.opacity(0.085) : .black.opacity(0.085) }
    var text: Color { isDark ? Color(hex: "#F3F3F8") : Color(hex: "#15151C") }
    var muted: Color { isDark ? Color(hex: "#A8A8BA") : Color(hex: "#5A5A6C") }
    var faint: Color { isDark ? Color(hex: "#72728A") : Color(hex: "#94949F") }
    var seg: Color { isDark ? .white.opacity(0.07) : .black.opacity(0.055) }
    var segOn: Color { isDark ? .white.opacity(0.17) : .white }
    var key: Color { isDark ? .white.opacity(0.08) : .white }
    var keyBorder: Color { isDark ? .white.opacity(0.16) : .black.opacity(0.16) }
    var field: Color { isDark ? .black.opacity(0.24) : .white.opacity(0.90) }
    var settingsField: Color { isDark ? .black.opacity(0.24) : .white.opacity(0.95) }
    var sheet: Color { isDark ? .rgba(32, 32, 42, 0.88) : .rgba(250, 250, 253, 0.92) }
    var scrim: Color { isDark ? .rgba(5, 5, 9, 0.50) : .rgba(40, 40, 70, 0.22) }
    var shadow: Color { isDark ? .black.opacity(0.50) : .rgba(30, 30, 70, 0.18) }
    var group: Color { isDark ? .white.opacity(0.05) : .white.opacity(0.75) }

    // MARK: Status

    var ok: Color { isDark ? Color(hex: "#30D158") : Color(hex: "#28A745") }
    var warn: Color { isDark ? Color(hex: "#FF9F0A") : Color(hex: "#D9780A") }
    var bad: Color { isDark ? Color(hex: "#FF453A") : Color(hex: "#E0352B") }
    var info: Color { isDark ? Color(hex: "#0A84FF") : Color(hex: "#0A6FE0") }

    // MARK: Accent

    var accentName: JanusAccentName {
        settings.accentName
    }

    var accent: Color {
        Self.accent(accentName, isDark: isDark)
    }

    var onAccent: Color {
        switch (accentName, isDark) {
        case (.teal, true): Color(hex: "#03231E")
        case (.ember, true): Color(hex: "#2A1203")
        case (.graphite, true): Color(hex: "#15151C")
        default: .white
        }
    }

    /// Accent at 17%: selected rows, chips, tinted wells.
    var tint: Color { accent.opacity(0.17) }

    /// Accent at 45%: selected borders.
    var tintLine: Color { accent.opacity(0.45) }

    static func accent(_ name: JanusAccentName, isDark: Bool) -> Color {
        switch (name, isDark) {
        case (.iris, true): Color(hex: "#8A88FF")
        case (.iris, false): Color(hex: "#5A57E6")
        case (.teal, true): Color(hex: "#3FCDB8")
        case (.teal, false): Color(hex: "#0D9480")
        case (.ember, true): Color(hex: "#FF9F5C")
        case (.ember, false): Color(hex: "#CF5F14")
        case (.graphite, true): Color(hex: "#C3C3D2")
        case (.graphite, false): Color(hex: "#4C4C5C")
        }
    }

    func trustColor(_ trust: TrustState) -> Color {
        switch trust {
        case .trusted: ok
        case .packageReviewRequired: warn
        case .untrusted: bad
        case .disabled: muted
        }
    }

    // MARK: Typography

    /// Size in points for a ramp token at the current scale.
    func size(_ style: JanusTextStyle) -> CGFloat {
        style.rawValue * scale
    }

    func font(_ style: JanusTextStyle, _ weight: JanusWeight = .regular, mono: Bool = false) -> Font {
        JanusFonts.font(size: size(style), weight: weight, mono: mono)
    }

    /// A font at an explicit (unscaled) point size, for the few fixed-size glyphs in the design.
    func fixedFont(_ size: CGFloat, _ weight: JanusWeight = .regular, mono: Bool = false) -> Font {
        JanusFonts.font(size: size, weight: weight, mono: mono)
    }

    /// A font whose base size is outside the ramp but still scales with the interface.
    func scaledFont(_ base: CGFloat, _ weight: JanusWeight = .regular, mono: Bool = false) -> Font {
        JanusFonts.font(size: base * scale, weight: weight, mono: mono)
    }

    var controlSize: ControlSize {
        scale >= 1.3 ? .large : .regular
    }

    // MARK: Editor fonts

    /// The editor body follows the design's `l` token; the Editor Font size setting scales it
    /// relative to its default, so the default setting matches the design exactly.
    var editorBodySize: CGFloat {
        let setting = EditorFontSizeValidator.clamped(settings.editorFontSize)
        return size(.l) * CGFloat(setting / EditorFontSizeValidator.defaultSize)
    }

    var editorPreviewBodySize: CGFloat {
        settings.editorFontAffectsPreview ? editorBodySize : size(.l)
    }

    var editorFontSignature: String {
        "\(settings.editorFontFamily.rawValue)-\(editorBodySize)-\(settings.editorFontAffectsPreview)-\(colorScheme)-\(accentName.rawValue)"
    }

    var editorCodeSwiftUIFont: Font {
        Font(editorCodeNSFont)
    }

    var editorCodeNSFont: NSFont {
        nsFont(family: resolvedCodeFontFamily, size: editorBodySize, weight: .regular)
    }

    var editorPreviewBodyNSFont: NSFont {
        nsFont(family: resolvedPreviewFontFamily, size: editorPreviewBodySize, weight: .regular)
    }

    /// Markdown preview headings: H1 is `xxl` 700, H2 is `xl` 650, deeper levels step down.
    func editorPreviewHeadingNSFont(level: Int) -> NSFont {
        let ratio = editorPreviewBodySize / size(.l)
        let (base, weight): (CGFloat, JanusWeight) = switch level {
        case 1: (size(.xxl), .bold)
        case 2: (size(.xl), .emphasized)
        case 3: (size(.l) * 1.1, .semibold)
        default: (size(.l), .semibold)
        }
        switch resolvedPreviewFontFamily {
        case .automatic, .system:
            return JanusFonts.nsFont(size: base * ratio, weight: weight, mono: false)
        case .monospaced:
            return JanusFonts.nsFont(size: base * ratio, weight: weight, mono: true)
        case .serif, .rounded:
            return nsFont(family: resolvedPreviewFontFamily, size: base * ratio, weight: weight.nsWeight)
        }
    }

    func editorPreviewItalicNSFont(size: CGFloat) -> NSFont {
        NSFontManager.shared.convert(
            nsFont(family: resolvedPreviewFontFamily, size: size, weight: .regular),
            toHaveTrait: .italicFontMask
        )
    }

    func editorInlineCodeNSFont(size: CGFloat) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    func editorFont(family: EditorFontFamily, size: CGFloat) -> Font {
        Font(nsFont(family: family == .automatic ? .monospaced : family, size: size, weight: .regular))
    }

    static func preferredColorScheme(for mode: AppearanceMode) -> ColorScheme? {
        switch mode {
        case .system:
            return nil
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }

    private var resolvedCodeFontFamily: EditorFontFamily {
        settings.editorFontFamily == .automatic ? .monospaced : settings.editorFontFamily
    }

    private var resolvedPreviewFontFamily: EditorFontFamily {
        guard settings.editorFontAffectsPreview else { return .system }
        return settings.editorFontFamily == .automatic ? .system : settings.editorFontFamily
    }

    private func nsFont(family: EditorFontFamily, size: CGFloat, weight: NSFont.Weight) -> NSFont {
        switch family {
        case .automatic, .system:
            return .systemFont(ofSize: size, weight: weight)
        case .serif:
            return designedSystemFont(.serif, size: size, weight: weight)
        case .monospaced:
            return .monospacedSystemFont(ofSize: size, weight: weight)
        case .rounded:
            return designedSystemFont(.rounded, size: size, weight: weight)
        }
    }

    private func designedSystemFont(
        _ design: NSFontDescriptor.SystemDesign,
        size: CGFloat,
        weight: NSFont.Weight
    ) -> NSFont {
        let fallback = NSFont.systemFont(ofSize: size, weight: weight)
        guard let descriptor = fallback.fontDescriptor.withDesign(design),
              let font = NSFont(descriptor: descriptor, size: size)
        else {
            return fallback
        }

        return font
    }

    // MARK: Legacy aliases (removed once every view uses the Janus 27 tokens)

    var background: Color { win }
    var pane: Color { glass }
    var elevated: Color { surface }
    var selected: Color { tint }
    var border: Color { line }
    var mutedText: Color { muted }
    var subtleText: Color { faint }
    var uiSwiftUIFont: Font { font(.m) }
    var uiControlSize: ControlSize { controlSize }
    var uiFontSize: CGFloat { size(.m) }
    var editorPreviewFontSize: CGFloat { editorPreviewBodySize }
}

/// The Janus 27 type ramp. Raw values are base sizes at text scale 1.0.
enum JanusTextStyle: CGFloat {
    case xs = 12
    case s = 13.5
    case m = 15
    case l = 17
    case xl = 21
    case xxl = 27
    case hero = 34
}

/// CSS font weights used by the design, including the in-between 650.
enum JanusWeight: Hashable {
    case regular
    case medium
    case semibold
    /// Weight 650, between semibold and bold.
    case emphasized
    case bold
    case heavy

    /// The CSS weight, applied directly to SF's variable `wght` axis.
    var cssValue: Double {
        switch self {
        case .regular: 400
        case .medium: 500
        case .semibold: 600
        case .emphasized: 650
        case .bold: 700
        case .heavy: 800
        }
    }

    /// Nearest named weight, for APIs without variable-axis support.
    var nsWeight: NSFont.Weight {
        switch self {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .emphasized: .semibold
        case .bold: .bold
        case .heavy: .heavy
        }
    }
}

/// System fonts at exact CSS weights. `NSFont.systemFont(ofSize:weight:)` snaps to named
/// instances (650 becomes Bold), so weights go through SF's variable `wght` axis instead.
enum JanusFonts {
    private static let weightAxis = NSNumber(value: 0x7767_6874) // 'wght'
    private static let cache = FontCache()

    static func font(size: CGFloat, weight: JanusWeight, mono: Bool) -> Font {
        Font(nsFont(size: size, weight: weight, mono: mono))
    }

    /// Chrome's `line-height: normal`: the font's ascent and descent, each rounded to a whole point.
    static func normalLineHeight(size: CGFloat, weight: JanusWeight, mono: Bool) -> CGFloat {
        if mono {
            // The prototype asks for SF Mono, which browsers only find when it is installed, so the
            // reference renders fall back to Menlo. Monospaced lines follow Menlo's metrics
            // (ascender 1901, descender 483 of 2048 units) to keep the same heights.
            return (size * 1_901 / 2_048).rounded() + (size * 483 / 2_048).rounded()
        }
        let font = nsFont(size: size, weight: weight, mono: false)
        return font.ascender.rounded() + (-font.descender).rounded() + font.leading.rounded()
    }

    /// Chrome's line box for a line that falls back to Apple Color Emoji: the larger rounded
    /// ascent and descent of the two fonts. `textOffset` is how far the text's own line sits below
    /// the top of that box, because both fonts share one baseline.
    static func emojiLine(size: CGFloat) -> (height: CGFloat, textOffset: CGFloat) {
        let text = nsFont(size: size, weight: .regular, mono: false)
        guard let emoji = NSFont(name: "AppleColorEmoji", size: size) else {
            return (normalLineHeight(size: size, weight: .regular, mono: false), 0)
        }
        let textAscent = text.ascender.rounded()
        let ascent = max(textAscent, emoji.ascender.rounded())
        let descent = max((-text.descender).rounded(), (-emoji.descender).rounded())
        return (ascent + descent, ascent - textAscent)
    }

    /// Tracking that sets SF Mono's glyphs at Menlo's pitch (1233 instead of 1266 of 2048 units
    /// per character), so monospaced text is as wide as in the reference renders.
    static func monoTracking(size: CGFloat) -> CGFloat {
        size * (1_233 - 1_266) / 2_048
    }

    static func nsFont(size: CGFloat, weight: JanusWeight, mono: Bool) -> NSFont {
        let key = FontCache.Key(size: size, weight: weight, mono: mono)
        if let cached = cache.font(for: key) {
            return cached
        }

        let base: NSFont = mono
            ? .monospacedSystemFont(ofSize: size, weight: .regular)
            : .systemFont(ofSize: size, weight: .regular)
        let descriptor = base.fontDescriptor.addingAttributes([.variation: [weightAxis: weight.cssValue]])
        let font = NSFont(descriptor: descriptor, size: size)
            ?? (mono ? .monospacedSystemFont(ofSize: size, weight: weight.nsWeight) : .systemFont(ofSize: size, weight: weight.nsWeight))
        cache.store(font, for: key)
        return font
    }
}

private final class FontCache: @unchecked Sendable {
    struct Key: Hashable {
        var size: CGFloat
        var weight: JanusWeight
        var mono: Bool
    }

    private let lock = NSLock()
    private var fonts: [Key: NSFont] = [:]

    func font(for key: Key) -> NSFont? {
        lock.lock()
        defer { lock.unlock() }
        return fonts[key]
    }

    func store(_ font: NSFont, for key: Key) {
        lock.lock()
        defer { lock.unlock() }
        fonts[key] = font
    }
}

extension Color {
    static func rgba(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double) -> Color {
        Color(.sRGB, red: red / 255, green: green / 255, blue: blue / 255, opacity: alpha)
    }
}

/// A font with an exact line height, laid out the way CSS does: each line box is `lineHeight`
/// tall, with the extra space split evenly above and below the font's normal line.
private struct JanusLineHeightModifier: ViewModifier {
    var font: Font
    var normalLineHeight: CGFloat
    var lineHeight: CGFloat
    var tracking: CGFloat

    func body(content: Content) -> some View {
        let halfLeading = (lineHeight - normalLineHeight) / 2
        if #available(macOS 26.0, *) {
            // An exact line height keeps the baseline at the top of the line box, so the
            // half-leading moves the glyphs down to where CSS draws them.
            tracked(content.font(font))
                .lineHeight(.exact(points: lineHeight))
                .offset(y: halfLeading)
        } else {
            tracked(content.font(font))
                .lineSpacing(max(0, lineHeight - normalLineHeight))
                .padding(.vertical, max(0, halfLeading))
        }
    }

    /// Only monospaced text is tracked, so letter-spacing applied around sans text still wins.
    @ViewBuilder
    private func tracked<V: View>(_ view: V) -> some View {
        if tracking != 0 {
            view.tracking(tracking)
        } else {
            view
        }
    }
}

/// The design's standard easing, `cubic-bezier(.2, .8, .25, 1)`.
extension Animation {
    static func janus(_ duration: Double) -> Animation {
        .timingCurve(0.2, 0.8, 0.25, 1, duration: duration)
    }
}

extension View {
    /// CSS letter-spacing in em units.
    func janusTracking(_ em: CGFloat, size: CGFloat) -> some View {
        tracking(em * size)
    }

    /// A design font with the prototype's line height. By default that is Chrome's
    /// `line-height: normal` (the font's ascent and descent, each rounded); SwiftUI's own
    /// line height differs by up to a point at some sizes, which adds up down a long form.
    /// Pass `lineHeight` for CSS multiples such as 1.5. Monospaced text also takes the
    /// reference pitch unless `designPitch` is false. Text fields ignore line height and
    /// tracking, so this is for `Text`.
    func janusFont(
        _ theme: JanusTheme,
        _ style: JanusTextStyle,
        _ weight: JanusWeight = .regular,
        mono: Bool = false,
        lineHeight multiple: CGFloat? = nil,
        designPitch: Bool = true
    ) -> some View {
        janusFont(size: theme.size(style), weight, mono: mono, lineHeight: multiple, designPitch: designPitch)
    }

    /// `janusFont` at an explicit point size.
    func janusFont(
        size: CGFloat,
        _ weight: JanusWeight = .regular,
        mono: Bool = false,
        lineHeight multiple: CGFloat? = nil,
        designPitch: Bool = true
    ) -> some View {
        let normal = JanusFonts.normalLineHeight(size: size, weight: weight, mono: mono)
        return modifier(JanusLineHeightModifier(
            font: JanusFonts.font(size: size, weight: weight, mono: mono),
            normalLineHeight: normal,
            // Chrome lays out in 1/64-point units, so a line height like 1.45 × 15.525 is 22.5.
            lineHeight: multiple.map { ($0 * size * 64).rounded(.down) / 64 } ?? normal,
            tracking: mono && designPitch ? JanusFonts.monoTracking(size: size) : 0
        ))
    }

    /// CSS line-height as a multiple of the font size. SF's natural line height is ~1.2em.
    func janusLineHeight(_ multiple: CGFloat, size: CGFloat) -> some View {
        lineSpacing(max(0, (multiple - 1.2) * size))
    }

}

extension AppearanceMode {
    var label: String {
        switch self {
        case .system:
            return "Auto"
        case .light:
            return "Light"
        case .dark:
            return "Dark"
        }
    }
}

extension EditorFontFamily {
    var label: String {
        switch self {
        case .automatic:
            return "Automatic"
        case .system:
            return "System"
        case .serif:
            return "Serif"
        case .monospaced:
            return "Monospaced"
        case .rounded:
            return "Rounded"
        }
    }
}

extension InsertionMode {
    var label: String {
        switch self {
        case .plainText: "Plain"
        case .markdown: "Markdown"
        case .richText: "Rich"
        case .action: "Action"
        }
    }
}

extension TrustState {
    var badgeLabel: String {
        switch self {
        case .trusted: "Trusted"
        case .untrusted: "Blocked"
        case .packageReviewRequired: "Review"
        case .disabled: "Off"
        }
    }
}

extension LibraryChannelKind {
    var label: String {
        switch self {
        case .personal:
            return "Personal"
        case .team:
            return "Team"
        case .package:
            return "Package"
        }
    }
}

extension LibraryChannelTrustPolicy {
    var label: String {
        switch self {
        case .inheritSnippetTrust:
            return "Inherit snippet trust"
        case .reviewRequired:
            return "Review required"
        case .disabledByDefault:
            return "Disabled by default"
        }
    }
}

extension LibraryChannelEditRights {
    var label: String {
        switch self {
        case .readWrite:
            return "Read/write"
        case .readOnly:
            return "Read-only"
        }
    }
}

extension LibraryChannelUpdatePolicy {
    var label: String {
        switch self {
        case .manual:
            return "Manual"
        case .pinned:
            return "Pinned"
        case .autoCheck:
            return "Auto-check"
        }
    }
}

extension SnippetReviewKind {
    var label: String {
        switch self {
        case .snippetRequest:
            return "Snippet request"
        case .outdatedFlag:
            return "Outdated flag"
        case .importedSnippetReview:
            return "Imported review"
        case .promotionRequest:
            return "Promotion request"
        }
    }

    var systemImage: String {
        switch self {
        case .snippetRequest:
            return "text.badge.plus"
        case .outdatedFlag:
            return "flag"
        case .importedSnippetReview:
            return "checkmark.shield"
        case .promotionRequest:
            return "square.and.arrow.up"
        }
    }
}

extension SnippetReviewStatus {
    var label: String {
        switch self {
        case .pending:
            return "Pending"
        case .approved:
            return "Approved"
        case .rejected:
            return "Rejected"
        }
    }
}

extension AIDraftKind {
    var label: String {
        switch self {
        case .snippetDraft:
            return "Snippet"
        case .rewriteSelection:
            return "Rewrite"
        case .summarizeSelection:
            return "Summary"
        case .variants:
            return "Variants"
        case .triggerSuggestions:
            return "Triggers"
        }
    }
}

extension AIDraftStatus {
    var label: String {
        switch self {
        case .reviewRequired:
            return "Review"
        case .saved:
            return "Saved"
        case .inserted:
            return "Inserted"
        case .dismissed:
            return "Dismissed"
        }
    }
}
