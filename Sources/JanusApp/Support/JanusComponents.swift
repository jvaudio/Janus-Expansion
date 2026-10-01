import AppKit
import JanusCore
import SwiftUI

// MARK: - Shapes and surface effects

/// CSS `box-shadow: inset 0 1px 0 <color>`: a one-point crescent along the top inner edge.
struct InnerTopHighlight: View {
    var cornerRadius: CGFloat
    var color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(color)
            .mask {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .offset(y: 1)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
            }
            .allowsHitTesting(false)
    }
}

/// CSS `box-shadow: 0 <offset> 0 <color>`: a solid lip drawn only outside the shape,
/// which gives keycaps their "key travel" edge without tinting a translucent fill.
struct BottomLip: View {
    var cornerRadius: CGFloat
    var offset: CGFloat
    var color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(color)
            .offset(y: offset)
            .mask {
                ZStack {
                    Rectangle().padding(-8)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
            }
            .allowsHitTesting(false)
    }
}

extension View {
    /// Glass panel surface: `glass` fill, 1pt `glassBorder`, and the inner `hi` highlight.
    func janusGlass(_ theme: JanusTheme, cornerRadius: CGFloat, fill: Color? = nil, border: Color? = nil) -> some View {
        background {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(fill ?? theme.glass)
                InnerTopHighlight(cornerRadius: cornerRadius, color: theme.hi)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(border ?? theme.glassBorder, lineWidth: 1)
            }
        }
    }

    /// A filled rounded surface with an optional 1pt border.
    func janusSurface(_ fill: Color, cornerRadius: CGFloat, border: Color? = nil, lineWidth: CGFloat = 1) -> some View {
        background {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(fill)
                if let border {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(border, lineWidth: lineWidth)
                }
            }
        }
    }

    /// CSS `box-shadow: 0 <y> <blur> <color>`.
    func janusShadow(_ color: Color, y: CGFloat, blur: CGFloat) -> some View {
        shadow(color: color, radius: blur / 2, x: 0, y: y)
    }
}

// MARK: - Keycap and twin

enum KeycapSize {
    case xs
    case s
    case m
    case l

    var textStyle: JanusTextStyle {
        switch self {
        case .xs: .xs
        case .s: .s
        case .m: .m
        case .l: .l
        }
    }

    var horizontalPadding: CGFloat {
        switch self {
        case .xs: 7
        case .s: 8
        case .m: 10
        case .l: 12
        }
    }

    var verticalPadding: CGFloat {
        switch self {
        case .xs: 2
        case .s: 2
        case .m: 3
        case .l: 4
        }
    }

    var cornerRadius: CGFloat {
        switch self {
        case .xs: 6
        case .s: 7
        case .m: 8
        case .l: 9
        }
    }
}

/// A trigger drawn as a physical key: SF Mono 650 on `key`, 1pt `keyBorder`, and a solid bottom edge.
struct Keycap: View {
    var text: String
    var size: KeycapSize = .s
    var theme: JanusTheme
    var weight: JanusWeight = .emphasized
    var lip: CGFloat = 1.5
    var minWidth: CGFloat?

    var body: some View {
        // CSS borders sit outside the padding, so the 1pt keyBorder is added to each inset.
        Text(verbatim: text.isEmpty ? " " : text)
            .janusFont(theme, size.textStyle, weight, mono: true)
            .foregroundStyle(theme.text)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, size.horizontalPadding + 1)
            .padding(.vertical, size.verticalPadding + 1)
            .frame(minWidth: minWidth)
            .background {
                ZStack {
                    BottomLip(cornerRadius: size.cornerRadius, offset: lip, color: theme.keyBorder)
                    RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
                        .fill(theme.key)
                    RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
                        .strokeBorder(theme.keyBorder, lineWidth: 1)
                }
            }
            .accessibilityLabel("Trigger \(text)")
    }
}

/// The accent arrow between what you type and what Janus inserts.
struct TwinArrow: View {
    var size: CGFloat
    var color: Color
    var weight: Font.Weight = .semibold

    var body: some View {
        Image(systemName: "arrow.right")
            .font(.system(size: size * 0.78, weight: weight))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: - Segmented controls

struct SegmentOption<Value: Hashable>: Identifiable {
    var value: Value
    var label: String
    var systemImage: String?

    var id: Value { value }
}

/// Capsule segmented control: `seg` track, padding 3, gap 2; selected segment is `segOn` with a soft shadow.
struct CapsuleSegmented<Value: Hashable>: View {
    var options: [SegmentOption<Value>]
    @Binding var selection: Value
    var theme: JanusTheme
    var small = false
    var glassTrack = false
    var segmentHorizontalPadding: CGFloat?
    var accessibilityLabel: String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isOn = option.value == selection
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        selection = option.value
                    }
                } label: {
                    HStack(spacing: 7) {
                        if let systemImage = option.systemImage {
                            Image(systemName: systemImage)
                        }
                        Text(option.label)
                    }
                    .janusFont(theme, .s, .semibold)
                    .foregroundStyle(isOn ? theme.text : theme.muted)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, segmentHorizontalPadding ?? (small ? 13 : 14))
                    .padding(.vertical, small ? 5 : 6)
                    .background {
                        if isOn {
                            Capsule(style: .continuous)
                                .fill(theme.segOn)
                                .janusShadow(theme.shadow, y: 1, blur: 3)
                        }
                    }
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
        .padding(glassTrack ? 4 : 3)
        .background {
            if glassTrack {
                ZStack {
                    Capsule(style: .continuous).fill(theme.glass)
                    InnerTopHighlight(cornerRadius: 999, color: theme.hi)
                    Capsule(style: .continuous).strokeBorder(theme.glassBorder, lineWidth: 1)
                }
            } else {
                Capsule(style: .continuous).fill(theme.seg)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// A glass capsule that groups icon buttons, used by the toolbar tool group.
struct GlassCapsuleGroup<Content: View>: View {
    var theme: JanusTheme
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 2) {
            content
        }
        .padding(4)
        .background {
            ZStack {
                Capsule(style: .continuous).fill(theme.glass)
                InnerTopHighlight(cornerRadius: 999, color: theme.hi)
                Capsule(style: .continuous).strokeBorder(theme.glassBorder, lineWidth: 1)
            }
        }
        .fixedSize()
    }
}

/// An icon button inside a glass group: 34x32 scaled, capsule, `muted` turning `text` on hover.
struct GlassIconButton: View {
    var systemImage: String
    var help: String
    var theme: JanusTheme
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15.5 * theme.scale, weight: .medium))
                .foregroundStyle(isHovered ? theme.text : theme.muted)
                .frame(width: theme.s(34), height: theme.s(32))
                .background {
                    Capsule(style: .continuous)
                        .fill(isHovered ? theme.hover : .clear)
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Pill buttons

enum PillKind {
    case primary
    /// `surface` fill with a 1pt `line` border.
    case secondary
    /// `surface` fill without a border, like Cancel and Clear.
    case surface
    /// Transparent with a 1pt `line` border.
    case outline
    case destructive
    /// No fill or border; colored text, like "Dismiss" and "Reset Usage".
    case text(Color? = nil)

    var hasBorder: Bool {
        switch self {
        case .secondary, .outline, .destructive: true
        case .primary, .surface, .text: false
        }
    }
}

/// Capsule button. Primary is `accent`/`onAccent`, secondary `surface` + `line`, destructive `bad`.
struct PillButtonStyle: ButtonStyle {
    var theme: JanusTheme
    var kind: PillKind = .secondary
    var textStyle: JanusTextStyle = .s
    var weight: JanusWeight = .semibold
    var horizontalPadding: CGFloat = 16
    var verticalPadding: CGFloat = 8
    var fillsWidth = false
    var glow = false
    var foregroundOverride: Color?

    func makeBody(configuration: Configuration) -> some View {
        PillButtonBody(
            configuration: configuration,
            theme: theme,
            kind: kind,
            textStyle: textStyle,
            weight: weight,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding,
            fillsWidth: fillsWidth,
            glow: glow,
            foregroundOverride: foregroundOverride
        )
    }
}

private struct PillButtonBody: View {
    var configuration: ButtonStyleConfiguration
    var theme: JanusTheme
    var kind: PillKind
    var textStyle: JanusTextStyle
    var weight: JanusWeight
    var horizontalPadding: CGFloat
    var verticalPadding: CGFloat
    var fillsWidth: Bool
    var glow: Bool
    var foregroundOverride: Color?
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        // CSS borders sit outside the padding; compensate for the inset stroke.
        let borderInset: CGFloat = kind.hasBorder ? 1 : 0
        configuration.label
            .janusFont(theme, textStyle, weight)
            .lineLimit(1)
            .fixedSize(horizontal: !fillsWidth, vertical: false)
            .foregroundStyle(foreground)
            .padding(.horizontal, horizontalPadding + borderInset)
            .padding(.vertical, verticalPadding + borderInset)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .background {
                ZStack {
                    Capsule(style: .continuous).fill(fill)
                    if case .primary = kind {
                        InnerTopHighlight(cornerRadius: 999, color: .white.opacity(0.25))
                    }
                    if let border {
                        Capsule(style: .continuous).strokeBorder(border, lineWidth: 1)
                    }
                }
                .janusShadow(glow ? theme.accent.opacity(0.38) : .clear, y: 6, blur: 18)
            }
            .brightness(primaryHoverBrightness)
            .contentShape(Capsule(style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1) : 0.45)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }

    private var primaryHoverBrightness: Double {
        if case .primary = kind, isHovered, isEnabled {
            return 0.05
        }
        return 0
    }

    private var foreground: Color {
        if let foregroundOverride {
            return foregroundOverride
        }
        return switch kind {
        case .primary: theme.onAccent
        case .secondary, .surface, .outline: theme.text
        case .destructive: theme.bad
        case let .text(color): color ?? theme.text
        }
    }

    private var fill: Color {
        switch kind {
        case .primary:
            theme.accent
        case .secondary, .surface:
            isHovered && isEnabled ? theme.hover : theme.surface
        case .outline:
            isHovered && isEnabled ? theme.hover : .clear
        case .destructive:
            isHovered && isEnabled ? theme.bad.opacity(0.12) : .clear
        case .text:
            isHovered && isEnabled ? theme.hover : .clear
        }
    }

    private var border: Color? {
        switch kind {
        case .primary, .surface, .text: nil
        case .secondary, .outline: theme.line
        case .destructive: theme.bad.opacity(0.40)
        }
    }
}

// MARK: - Toggle

enum JanusToggleSize {
    case small
    case regular
    case large

    var track: CGSize {
        switch self {
        case .small: CGSize(width: 38, height: 23)
        case .regular: CGSize(width: 42, height: 25)
        case .large: CGSize(width: 46, height: 27)
        }
    }

    var knob: CGFloat {
        switch self {
        case .small: 19
        case .regular: 20
        case .large: 22
        }
    }

    var travel: CGFloat {
        switch self {
        case .small: 15
        case .regular: 17
        case .large: 19
        }
    }
}

/// The design's switch: `line` when off, `accent` (or a custom color) when on, white knob.
struct JanusToggle: View {
    @Binding var isOn: Bool
    var theme: JanusTheme
    var size: JanusToggleSize = .regular
    var onColor: Color?
    var accessibilityLabel: String

    var body: some View {
        Button {
            withAnimation(.janus(0.2)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(isOn ? (onColor ?? theme.accent) : theme.line)
                    .frame(width: size.track.width, height: size.track.height)
                    .animation(.easeOut(duration: 0.15), value: isOn)
                Circle()
                    .fill(.white)
                    .frame(width: size.knob, height: size.knob)
                    .janusShadow(.black.opacity(0.30), y: 1, blur: 3)
                    .offset(x: (size.track.height - size.knob) / 2 + (isOn ? size.travel : 0))
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement()
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
        .accessibilityAction {
            isOn.toggle()
        }
    }
}

// MARK: - Badges, labels, and dots

/// Trust status capsule: Trusted `ok`, Review `warn`, Blocked `bad`, Off `muted`.
struct TrustBadge: View {
    var trust: TrustState
    var theme: JanusTheme

    var body: some View {
        StatusCapsule(label: trust.badgeLabel, color: theme.trustColor(trust), theme: theme, fillOpacity: trust == .packageReviewRequired ? 0.16 : 0.15)
    }
}

/// A small capsule in a status color on the same color at low opacity.
struct StatusCapsule: View {
    var label: String
    var color: Color
    var theme: JanusTheme
    var fillOpacity: Double = 0.15
    var textStyle: JanusTextStyle = .xs
    var weight: JanusWeight = .emphasized
    var horizontalPadding: CGFloat = 9
    var verticalPadding: CGFloat = 2
    var fill: Color?

    var body: some View {
        Text(label)
            .janusFont(theme, textStyle, weight)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(fill ?? color.opacity(fillOpacity), in: Capsule(style: .continuous))
    }
}

/// Section label: `xs` 600 `faint`, letter-spacing .04em, sentence case.
struct SectionLabel: View {
    var text: String
    var theme: JanusTheme
    var weight: JanusWeight = .semibold

    var body: some View {
        Text(text)
            .janusFont(theme, .xs, weight)
            .janusTracking(0.04, size: theme.size(.xs))
            .foregroundStyle(theme.faint)
            .lineLimit(1)
    }
}

/// A status dot with the 2.2s pulse ring used for the running expansion monitor.
struct PulsingDot: View {
    var color: Color
    var size: CGFloat = 9
    var isPulsing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .background {
                if isPulsing, !reduceMotion {
                    TimelineView(.animation) { context in
                        let period = 2.2
                        let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
                        let progress = min(1, phase / 0.7)
                        Circle()
                            .fill(color.opacity(0.55 * (1 - progress)))
                            .frame(width: size + 16 * progress, height: size + 16 * progress)
                    }
                    .frame(width: size + 16, height: size + 16)
                    .allowsHitTesting(false)
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Groups and cards

/// Inset group used in the inspector and sheets: `surface`, radius 14, padding 14, title `m` 700.
struct InsetGroup<Trailing: View, Content: View>: View {
    var title: String?
    var theme: JanusTheme
    var fill: Color?
    var border: Color?
    var titleSpacing: CGFloat = 12
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack(spacing: 8) {
                    Text(title)
                        .janusFont(theme, .m, .bold)
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    trailing
                }
                .padding(.bottom, titleSpacing)
            }
            content
        }
        .padding(border == nil ? 14 : 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .janusSurface(fill ?? theme.surface, cornerRadius: 14, border: border)
    }
}

extension InsetGroup where Trailing == EmptyView {
    init(
        title: String?,
        theme: JanusTheme,
        fill: Color? = nil,
        border: Color? = nil,
        titleSpacing: CGFloat = 12,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.theme = theme
        self.fill = fill
        self.border = border
        self.titleSpacing = titleSpacing
        self.trailing = EmptyView()
        self.content = content()
    }
}

/// Settings grouped-form card: `group` fill, 1pt `line`, radius 16 (18 for Channels and Packages cards).
struct GroupedCard<Content: View>: View {
    var theme: JanusTheme
    var fill: Color?
    var border: Color?
    var cornerRadius: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The 1pt border sits outside the rows, as in CSS.
        .padding(1)
        .background {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(fill ?? theme.group)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(border ?? theme.line, lineWidth: 1)
        }
    }
}

/// The 1pt row separator in grouped forms, inset 18 from the leading edge.
struct GroupedDivider: View {
    var theme: JanusTheme
    var inset: CGFloat = 18

    var body: some View {
        Rectangle()
            .fill(theme.line)
            .frame(height: 1)
            .padding(.leading, inset)
    }
}

/// Group heading above a grouped card: `s` 650 `muted`, margin 0 x 6 x 8.
struct GroupHeading: View {
    var text: String
    var theme: JanusTheme

    var body: some View {
        Text(text)
            .janusFont(theme, .s, .emphasized)
            .foregroundStyle(theme.muted)
            .padding(.horizontal, 6)
            .padding(.bottom, 8)
    }
}

/// A colored rounded tile holding a white SF Symbol, used by Settings navigation and page headers.
struct ColorIconTile: View {
    var systemImage: String
    var color: Color
    var size: CGFloat
    var cornerRadius: CGFloat
    var glyphSize: CGFloat

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: glyphSize, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(color)
                    InnerTopHighlight(cornerRadius: cornerRadius, color: .white.opacity(0.25))
                }
            }
            .accessibilityHidden(true)
    }
}

/// An accent-tinted tile holding an accent glyph, used by sheet headers and package cards.
struct TintIconTile: View {
    var systemImage: String
    var theme: JanusTheme
    var size: CGFloat
    var cornerRadius: CGFloat
    var glyphSize: CGFloat

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: glyphSize, weight: .bold))
            .foregroundStyle(theme.accent)
            .frame(width: size, height: size)
            .background(theme.tint, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - Motion

enum JanusEntranceKind {
    case row
    case card
    case header
    case draft
    case healthRow
    case page
    /// The expanded body of a Channels or Packages card.
    case disclosure

    var duration: Double {
        switch self {
        case .row: 0.45
        case .card: 0.5
        case .header: 0.4
        case .draft: 0.4
        case .healthRow: 0.35
        case .page: 0.35
        case .disclosure: 0.3
        }
    }

    var offset: CGFloat {
        switch self {
        case .page, .disclosure: 10
        default: 14
        }
    }

    var usesScale: Bool {
        switch self {
        case .row, .card, .draft, .healthRow: true
        case .header, .page, .disclosure: false
        }
    }
}

/// Entrance animation: fade in, rise 14pt, and settle from 98.5% scale, staggered 40ms per index (capped at 10).
/// Views that appear long after `stamp` (for example rows scrolled into view later) appear instantly.
struct JanusEntrance: ViewModifier {
    var kind: JanusEntranceKind
    var index: Int
    var stamp: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isVisible = false

    func body(content: Content) -> some View {
        content
            .opacity(isVisible ? 1 : 0)
            .offset(y: isVisible ? 0 : kind.offset)
            .scaleEffect(isVisible || !kind.usesScale ? 1 : 0.985)
            .onAppear {
                guard !isVisible else { return }
                let isFresh = Date().timeIntervalSince(stamp) < 0.9
                if reduceMotion || !isFresh {
                    isVisible = true
                } else {
                    withAnimation(.janus(kind.duration).delay(Double(min(index, 10)) * 0.04)) {
                        isVisible = true
                    }
                }
            }
    }
}

extension View {
    func janusEntrance(_ kind: JanusEntranceKind, index: Int = 0, stamp: Date) -> some View {
        modifier(JanusEntrance(kind: kind, index: index, stamp: stamp))
    }
}

// MARK: - Layout helpers

/// Wraps children onto new lines, like CSS `flex-wrap: wrap`.
struct FlowLayout: Layout {
    var spacing: CGFloat
    var rowSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(proposal: proposal, subviews: subviews)
        return CGSize(
            width: proposal.width ?? rows.map(\.width).max() ?? 0,
            height: rows.last.map { $0.y + $0.height } ?? 0
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in rows(proposal: ProposedViewSize(width: bounds.width, height: proposal.height), subviews: subviews) {
            for item in row.items {
                subviews[item.index].place(
                    at: CGPoint(x: bounds.minX + item.x, y: bounds.minY + row.y + (row.height - item.size.height) / 2),
                    proposal: ProposedViewSize(item.size)
                )
            }
        }
    }

    private func rows(proposal: ProposedViewSize, subviews: Subviews) -> [FlowRow] {
        let maxWidth = proposal.width ?? .infinity
        var rows: [FlowRow] = []
        var current = FlowRow()

        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let nextX = current.items.isEmpty ? 0 : current.width + spacing

            if nextX + size.width > maxWidth, !current.items.isEmpty {
                rows.append(current)
                current = FlowRow(y: (rows.last.map { $0.y + $0.height + rowSpacing }) ?? 0)
            }

            let x = current.items.isEmpty ? 0 : current.width + spacing
            current.items.append(FlowItem(index: index, x: x, size: size))
            current.width = x + size.width
            current.height = max(current.height, size.height)
        }

        if !current.items.isEmpty {
            rows.append(current)
        }

        return rows
    }
}

private struct FlowRow {
    var y: CGFloat = 0
    var width: CGFloat = 0
    var height: CGFloat = 0
    var items: [FlowItem] = []
}

private struct FlowItem {
    var index: Int
    var x: CGFloat
    var size: CGSize
}

// MARK: - Native material

/// Behind-window blur used under the translucent window and sheet tints.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blendingMode
    }
}

// MARK: - Snippet display helpers

enum SnippetDisplay {
    /// The design's rendered output: the same text the Test Harness shows, with the cursor
    /// token drawn as ▍ and Markdown block marks shown as their rendered glyphs.
    static func rendered(_ snippet: Snippet, library: JanusLibrary, context: ExpansionContext? = nil) -> String {
        // A fresh context keeps date tokens current; `ExpansionContext.preview` is fixed at first use.
        // Regex triggers render with an example capture (`:ticket(4821)` → `…/t/4821`), and
        // fill-in fields show their placeholders, so previews never read "Hi , …".
        let exampleCaptures = snippet.triggers.first.map(RegexTriggerSyntax.exampleCaptures(for:)) ?? [:]
        let previewValues = placeholderValues(for: snippet, library: library).merging(exampleCaptures) { _, captured in captured }
        let rendered = ExpansionRenderer.render(
            snippet: snippet,
            context: context ?? ExpansionContext(mockedValues: previewValues),
            library: library,
            defaultPrefix: library.manifest.settings.defaultPrefix
        )
        var text = rendered.text
        if let offset = rendered.cursorOffset {
            let characters = Array(text)
            let clamped = min(max(0, offset), characters.count)
            text = String(characters[..<clamped]) + "▍" + String(characters[clamped...])
        }

        guard snippet.insertionMode == .markdown || snippet.insertionMode == .richText else {
            return text
        }

        return text
            .components(separatedBy: "\n")
            .map { line in
                var value = line
                if let range = value.range(of: #"^#{1,6}\s*"#, options: .regularExpression) {
                    value.removeSubrange(range)
                }
                if value.hasPrefix("- [ ] ") {
                    value = "☐ " + value.dropFirst(6)
                } else if value.hasPrefix("- [x] ") || value.hasPrefix("- [X] ") {
                    value = "☑ " + value.dropFirst(6)
                } else if value.hasPrefix("- ") {
                    value = "• " + value.dropFirst(2)
                }
                return value
            }
            .joined(separator: "\n")
    }

    /// Preview stand-ins for fill-in fields: `‹Label›` for text, the default or first choice for
    /// dropdowns, today (or the default offset) for dates, and each section's default state.
    static func placeholderValues(for snippet: Snippet, library: JanusLibrary) -> [String: String] {
        let fields = ExpansionRenderer.formFields(
            snippet: snippet,
            library: library,
            defaultPrefix: library.manifest.settings.defaultPrefix
        )
        var values: [String: String] = [:]
        for field in fields {
            switch field.kind {
            case .singleLine, .multiLine:
                values[field.id] = "‹\(field.label)›"
            case .dropdown, .multiSelect:
                values[field.id] = field.defaultValue.flatMap { field.options.contains($0) ? $0 : nil }
                    ?? field.options.first
                    ?? "‹\(field.label)›"
            case .date:
                let date = field.defaultValue.flatMap { TemplateSyntax.resolveDate($0, from: Date()) } ?? Date()
                values[field.id] = field.format == nil ? "‹\(field.label)›" : TemplateSyntax.isoDateString(date)
            case .optionalSection:
                values[field.id] = ["on", "true", "yes"].contains(field.defaultValue?.lowercased() ?? "") ? "true" : "false"
            case .checkbox:
                values[field.id] = "false"
            }
        }
        return values
    }

    /// Single-line preview: newlines collapsed to spaces.
    static func singleLine(_ text: String) -> String {
        text
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .joined(separator: " ")
    }

    /// The first trigger as the design shows it; regex triggers use their short form, like `:ticket(…)`.
    static func primaryTrigger(_ snippet: Snippet, defaultPrefix: String) -> String {
        guard let trigger = snippet.triggers.first else { return "" }
        return CompiledSnippetMatcher.displayTrigger(trigger, defaultPrefix: defaultPrefix)
    }
}
