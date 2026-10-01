import AppKit
import JanusCore
import SwiftUI

// Shared patterns introduced in Janus 28. Each one is a composition of the base components,
// so no new tokens are needed.

// MARK: - Badges

/// Where a form value came from: capsule `xs` 650, padding 2×8, the color on the color @15%.
enum ValueSourceBadgeKind: Equatable {
    case profile
    case selection
    case remembered

    var label: String {
        switch self {
        case .profile: "From profile"
        case .selection: "✦ From selection"
        case .remembered: "Remembered"
        }
    }

    func color(_ theme: JanusTheme) -> Color {
        switch self {
        case .profile: theme.info
        case .selection: theme.accent
        case .remembered: theme.muted
        }
    }
}

struct ValueSourceBadge: View {
    var kind: ValueSourceBadgeKind
    var theme: JanusTheme

    var body: some View {
        StatusCapsule(
            label: kind.label,
            color: kind.color(theme),
            theme: theme,
            fillOpacity: 0.15,
            horizontalPadding: 8,
            verticalPadding: 2
        )
    }
}

/// Quick Insert match kind. Exact results always rank above semantic ones.
enum MatchBadgeKind: Equatable {
    case exact
    case meaning
    case choice

    var label: String {
        switch self {
        case .exact: "Exact"
        case .meaning: "Meaning"
        case .choice: "Choice"
        }
    }
}

/// Capsule `xs` 650, padding 3×9: Exact `muted` on `surface`, Meaning `accent` on `tint`,
/// Choice `info` on `info` @14%.
struct MatchBadge: View {
    var kind: MatchBadgeKind
    var theme: JanusTheme

    var body: some View {
        switch kind {
        case .exact:
            StatusCapsule(label: kind.label, color: theme.muted, theme: theme, horizontalPadding: 9, verticalPadding: 3, fill: theme.surface)
        case .meaning:
            StatusCapsule(label: kind.label, color: theme.accent, theme: theme, horizontalPadding: 9, verticalPadding: 3, fill: theme.tint)
        case .choice:
            StatusCapsule(label: kind.label, color: theme.info, theme: theme, fillOpacity: 0.14, horizontalPadding: 9, verticalPadding: 3)
        }
    }
}

// MARK: - Inline runs for token pills and diff spans

extension InlineRun {
    /// `{{name}}` filled `accent` with `onAccent` text, `s` 650, padding 1×7, radius 6.
    static func tokenPill(_ text: String, theme: JanusTheme) -> InlineRun {
        InlineRun(
            text: text,
            size: theme.size(.s),
            weight: .emphasized,
            color: theme.onAccent,
            fill: theme.accent,
            horizontalPadding: 7,
            verticalPadding: 1,
            cornerRadius: 6
        )
    }

    /// Optional and condition markers: `warn` text on `warn` @18%, `xs` 650.
    static func optionalMarker(_ text: String, theme: JanusTheme) -> InlineRun {
        InlineRun(
            text: text,
            size: theme.size(.xs),
            weight: .emphasized,
            color: theme.warn,
            fill: theme.warn.opacity(0.18),
            horizontalPadding: 7,
            verticalPadding: 1,
            cornerRadius: 6
        )
    }

    /// Capture's tinted token: `tint` fill, accent mono `m` 650, inset 1pt `tintLine`, padding 1×6.
    static func tintedToken(_ text: String, theme: JanusTheme) -> InlineRun {
        InlineRun(
            text: text,
            size: theme.size(.m),
            weight: .emphasized,
            mono: true,
            color: theme.accent,
            fill: theme.tint,
            ring: theme.tintLine,
            horizontalPadding: 6,
            verticalPadding: 1,
            cornerRadius: 6
        )
    }

    /// Rewrite: removed text is `bad` on `bad` @20% with strikethrough.
    static func diffRemoved(_ text: String, theme: JanusTheme) -> InlineRun {
        InlineRun(text: text, color: theme.bad, fill: theme.bad.opacity(0.20), strikethrough: true, horizontalPadding: 3, verticalPadding: 1, cornerRadius: 4)
    }

    /// Rewrite: added text on `ok` @20%.
    static func diffAdded(_ text: String, theme: JanusTheme) -> InlineRun {
        InlineRun(text: text, fill: theme.ok.opacity(0.20), horizontalPadding: 3, verticalPadding: 1, cornerRadius: 4)
    }

    /// Rewrite: protected text keeps no fill and gets a 2pt accent bar underneath.
    static func diffProtected(_ text: String, theme: JanusTheme) -> InlineRun {
        InlineRun(text: text, underbar: theme.accent, horizontalPadding: 3, verticalPadding: 1, cornerRadius: 4)
    }

    /// Fill from Selection: evidence highlighted `accent` @28%, radius 4, padding 0×3, `text` color.
    static func evidence(_ text: String, theme: JanusTheme) -> InlineRun {
        InlineRun(text: text, color: theme.text, fill: theme.accent.opacity(0.28), horizontalPadding: 3, cornerRadius: 4)
    }
}

// MARK: - Controls

/// The inspector's segmented control: the base capsule track, but each segment is `flex: 1`,
/// centered, with padding 5×6.
struct FullWidthSegmented<Value: Hashable>: View {
    var options: [SegmentOption<Value>]
    @Binding var selection: Value
    var theme: JanusTheme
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
                    Text(option.label)
                        .janusFont(theme, .s, .semibold)
                        .foregroundStyle(isOn ? theme.text : theme.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity)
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
        .padding(3)
        .background(Capsule(style: .continuous).fill(theme.seg))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// 20×20, radius 6, 1.5pt border. On: `accent` fill and border with a white ✓ (13, 800).
/// Off: transparent with a `muted` border. Row padding 7×2, label `m`.
struct JanusCheckboxRow: View {
    var label: String
    @Binding var isOn: Bool
    var theme: JanusTheme

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) {
                isOn.toggle()
            }
        } label: {
            HStack(spacing: 10) {
                JanusCheckbox(isOn: isOn, theme: theme)
                Text(label)
                    .janusFont(theme, .m)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
        .accessibilityAction { isOn.toggle() }
    }
}

struct JanusCheckbox: View {
    var isOn: Bool
    var theme: JanusTheme

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isOn ? theme.accent : .clear)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isOn ? theme.accent : theme.muted, lineWidth: 1.5)
            if isOn {
                Text("✓")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(theme.onAccent)
            }
        }
        .frame(width: 20, height: 20)
        .animation(.easeOut(duration: 0.15), value: isOn)
        .accessibilityHidden(true)
    }
}

/// A fill-width input styled as a keycap: `key` fill, 1pt `keyBorder`, and a 2pt lip. Unlike
/// `KeycapTextField`, it takes the width it is given, like the Capture trigger field.
struct KeycapInputField: View {
    @Binding var text: String
    var theme: JanusTheme
    var style: JanusTextStyle = .m
    var weight: JanusWeight = .emphasized
    var cornerRadius: CGFloat = 10
    var horizontalPadding: CGFloat = 12
    var verticalPadding: CGFloat = 9
    var alignment: TextAlignment = .leading
    var accessibilityLabel: String

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .font(theme.font(style, weight, mono: true))
            .multilineTextAlignment(alignment)
            .lineLimit(1)
            .padding(.horizontal, horizontalPadding + 1)
            .padding(.vertical, verticalPadding + 1)
            .background {
                KeycapBackground(theme: theme, cornerRadius: cornerRadius, lip: 2)
            }
            .accessibilityLabel(accessibilityLabel)
    }
}

// MARK: - Inline week picker

/// `field` container, 1pt border, radius 14, padding 10. Header: accent calendar glyph and the
/// full date (`m` 650), with "‹ This week ›" on the right. Seven columns, gap 4; each cell is
/// padding 7×0, radius 10, weekday `xs` 600 at .75 over the day `m` 700.
struct InlineWeekPicker: View {
    @Binding var selection: Date
    var theme: JanusTheme
    var border: Color?
    var highlightRing = false
    @State private var weekOffset = 0

    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "calendar")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.accent)
                Text(selection.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                    .janusFont(theme, .m, .emphasized)
                    .lineLimit(1)
                Spacer(minLength: 8)
                HStack(spacing: 0) {
                    Button("‹") { weekOffset -= 1 }
                        .help("Previous week")
                        .accessibilityLabel("Previous week")
                    Text("  \(weekLabel)  ")
                    Button("›") { weekOffset += 1 }
                        .help("Next week")
                        .accessibilityLabel("Next week")
                }
                .buttonStyle(.plain)
                .janusFont(theme, .xs)
                .foregroundStyle(theme.faint)
                .lineLimit(1)
                .fixedSize()
            }
            .padding(.top, 2)
            .padding(.horizontal, 4)
            .padding(.bottom, 10)

            HStack(spacing: 4) {
                ForEach(days, id: \.self) { day in
                    dayCell(day)
                }
            }
        }
        .padding(10)
        .janusSurface(theme.field, cornerRadius: 14, border: border ?? theme.line)
        .background {
            if highlightRing {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(theme.accent.opacity(0.20), lineWidth: 6)
            }
        }
        .onAppear { alignWeekToSelection() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Date picker")
    }

    private var weekStart: Date {
        let today = calendar.startOfDay(for: Date())
        let start = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        return calendar.date(byAdding: .day, value: weekOffset * 7, to: start) ?? start
    }

    private var days: [Date] {
        (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }
    }

    private var weekLabel: String {
        switch weekOffset {
        case 0: "This week"
        case 1: "Next week"
        case -1: "Last week"
        default: weekStart.formatted(.dateTime.month(.abbreviated).day())
        }
    }

    private func dayCell(_ day: Date) -> some View {
        let isOn = calendar.isDate(day, inSameDayAs: selection)
        let isWeekend = calendar.isDateInWeekend(day)
        return Button {
            withAnimation(.easeOut(duration: 0.15)) {
                selection = day
            }
        } label: {
            VStack(spacing: 2) {
                Text(day.formatted(.dateTime.weekday(.abbreviated)))
                    .janusFont(theme, .xs, .semibold)
                    .opacity(0.75)
                Text(day.formatted(.dateTime.day()))
                    .janusFont(theme, .m, .bold)
            }
            .foregroundStyle(isOn ? theme.onAccent : (isWeekend ? theme.faint : theme.text))
            .lineLimit(1)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(isOn ? theme.accent : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(HoverFillButtonStyle(theme: theme, cornerRadius: 10, isEnabledHover: !isOn))
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }

    private func alignWeekToSelection() {
        let today = calendar.startOfDay(for: Date())
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start,
              let selectedWeek = calendar.dateInterval(of: .weekOfYear, for: selection)?.start
        else { return }
        let days = calendar.dateComponents([.day], from: thisWeek, to: selectedWeek).day ?? 0
        weekOffset = Int((Double(days) / 7).rounded())
    }
}

// MARK: - Profile chip and avatars

/// A circular avatar in the profile color with white initials (11, 800).
struct ProfileAvatar: View {
    var initials: String
    var color: Color
    var size: CGFloat
    var fontSize: CGFloat = 11

    var body: some View {
        Text(initials)
            .font(.system(size: fontSize, weight: .heavy))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(width: size, height: size)
            .background(color, in: Circle())
            .accessibilityHidden(true)
    }
}

/// Capsule padding 4×12×4×4, 1pt border (`tintLine` when selected, else `line`), `tint` when
/// selected; a 26×scale avatar and an `s` 600 label.
struct ProfileChip: View {
    var profile: JanusProfile
    var isSelected: Bool
    var theme: JanusTheme
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ProfileAvatar(initials: profile.initials, color: Color(hex: profile.colorHex), size: theme.s(26))
                Text(profile.name)
                    .janusFont(theme, .s, .semibold)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.leading, 5)
            .padding(.trailing, 13)
            .padding(.vertical, 5)
            .background(isSelected ? theme.tint : .clear, in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous).strokeBorder(isSelected ? theme.tintLine : theme.line, lineWidth: 1)
            }
            .contentShape(Capsule(style: .continuous))
            .animation(.easeOut(duration: 0.15), value: isSelected)
        }
        .buttonStyle(HoverCapsuleButtonStyle(theme: theme, isEnabledHover: !isSelected))
        .accessibilityLabel("Profile \(profile.name)")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// Adds the design's `hover` fill behind a capsule-shaped plain button.
struct HoverCapsuleButtonStyle: ButtonStyle {
    var theme: JanusTheme
    var isEnabledHover = true

    func makeBody(configuration: Configuration) -> some View {
        HoverCapsuleBody(configuration: configuration, theme: theme, isEnabledHover: isEnabledHover)
    }
}

private struct HoverCapsuleBody: View {
    var configuration: ButtonStyleConfiguration
    var theme: JanusTheme
    var isEnabledHover: Bool
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .background {
                if isHovered && isEnabledHover {
                    Capsule(style: .continuous).fill(theme.hover)
                }
            }
            .opacity(configuration.isPressed ? 0.85 : 1)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

// MARK: - Tiles, circles, and banners

/// A colored rounded tile holding white initials or a glyph, used by import sources, app
/// insertion profiles, and on-device engines.
struct InitialTile: View {
    var text: String
    var color: Color
    var size: CGFloat
    var cornerRadius: CGFloat
    var fontSize: CGFloat
    var weight: Font.Weight = .heavy

    var body: some View {
        Text(text)
            .font(.system(size: fontSize, weight: weight))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(width: size, height: size)
            .background(color, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A numbered circle, like the choice-group ranks and the value precedence list.
struct NumberCircle: View {
    var number: Int
    var size: CGFloat
    var fill: Color
    var color: Color
    var theme: JanusTheme

    var body: some View {
        Text("\(number)")
            .janusFont(theme, .xs, .heavy)
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(fill, in: Circle())
            .accessibilityHidden(true)
    }
}

/// A card tinted with a status color: fill at `fillOpacity`, 1pt border at `borderOpacity`.
struct TintedBanner<Content: View>: View {
    var color: Color
    var theme: JanusTheme
    var fillOpacity: Double = 0.11
    var borderOpacity: Double = 0.30
    var cornerRadius: CGFloat = 14
    var padding = EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 12) {
            content
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .janusSurface(color.opacity(fillOpacity), cornerRadius: cornerRadius, border: color.opacity(borderOpacity))
    }
}

// MARK: - Diff lines

/// One line in a field-level diff.
struct DiffLine: Identifiable, Equatable {
    enum Sign: Equatable {
        case context
        case added
        case removed
    }

    var id = UUID()
    var sign: Sign
    var text: String
}

/// History's diff well: mono `s`, line-height 1.6, rows padding 3×14. `+` lines are `ok` @12%
/// with an `ok` sign; `−` lines are `bad` @12% with a `bad` sign; context lines are `muted`.
struct DiffLinesView: View {
    var lines: [DiffLine]
    var theme: JanusTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines) { line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(signText(line.sign))
                        .janusFont(theme, .s, .bold, mono: true, lineHeight: 1.6)
                        .foregroundStyle(line.sign == .added ? theme.ok : theme.bad)
                        .frame(width: 12, alignment: .leading)
                    Text(line.text)
                        .janusFont(theme, .s, mono: true, lineHeight: 1.6)
                        .foregroundStyle(line.sign == .context ? theme.muted : theme.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 3)
                .padding(.horizontal, 14)
                .background(background(line.sign))
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .janusSurface(theme.field, cornerRadius: 14, border: theme.line)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func signText(_ sign: DiffLine.Sign) -> String {
        switch sign {
        case .context: " "
        case .added: "+"
        case .removed: "−"
        }
    }

    private func background(_ sign: DiffLine.Sign) -> Color {
        switch sign {
        case .context: .clear
        case .added: theme.ok.opacity(0.12)
        case .removed: theme.bad.opacity(0.12)
        }
    }
}

// MARK: - Sheet section label

/// A sheet's small uppercase-style label: `xs` 650 `faint`, letter-spacing .04em, single line.
struct SheetSectionLabel: View {
    var text: String
    var theme: JanusTheme

    var body: some View {
        Text(text)
            .janusFont(theme, .xs, .emphasized)
            .janusTracking(0.04, size: theme.size(.xs))
            .foregroundStyle(theme.faint)
            .lineLimit(1)
            .fixedSize()
    }
}

// MARK: - Toolbar glyph button

/// `GlassIconButton` for the prototype's custom 18pt glyphs: 34×32 scaled, capsule hover.
struct GlassGlyphButton: View {
    var glyph: JanusGlyph
    var help: String
    var theme: JanusTheme
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            JanusGlyphView(glyph: glyph, size: 18)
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

// MARK: - Tint pill

/// A `tint` capsule with `accent` text, like Template Builder, ✦ Fill from Selection, and Run All.
/// Hover brightens it, like the design's `filter: brightness(1.12)`.
struct TintPillButtonStyle: ButtonStyle {
    var theme: JanusTheme
    var textStyle: JanusTextStyle = .s
    var weight: JanusWeight = .emphasized
    var horizontalPadding: CGFloat = 14
    var verticalPadding: CGFloat = 7

    func makeBody(configuration: Configuration) -> some View {
        TintPillBody(
            configuration: configuration,
            theme: theme,
            textStyle: textStyle,
            weight: weight,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding
        )
    }
}

private struct TintPillBody: View {
    var configuration: ButtonStyleConfiguration
    var theme: JanusTheme
    var textStyle: JanusTextStyle
    var weight: JanusWeight
    var horizontalPadding: CGFloat
    var verticalPadding: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .janusFont(theme, textStyle, weight)
            .foregroundStyle(theme.accent)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(theme.tint, in: Capsule(style: .continuous))
            .brightness(isHovered && isEnabled ? 0.08 : 0)
            .contentShape(Capsule(style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1) : 0.45)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}
