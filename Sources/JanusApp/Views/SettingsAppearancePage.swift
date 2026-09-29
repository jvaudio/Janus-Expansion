import JanusCore
import SwiftUI

/// Appearance: theme thumbnails, accent chips, text size tiles, and the editor font.
struct AppearanceSettingsPage: View {
    @EnvironmentObject private var store: JanusStore
    var theme: JanusTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsGroup(title: "Theme", theme: theme) {
                HStack(alignment: .top, spacing: 18) {
                    ForEach(ThemeOption.allCases) { option in
                        ThemeThumbnailButton(
                            option: option,
                            isSelected: settings.appearanceMode == option.mode,
                            theme: theme
                        ) {
                            store.updateAppearanceMode(option.mode)
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            SettingsGroup(title: "Accent", theme: theme) {
                FlowLayout(spacing: 14, rowSpacing: 14) {
                    ForEach(JanusAccentName.allCases) { name in
                        AccentChip(name: name, isSelected: settings.accentName == name, theme: theme) {
                            store.updateAccentName(name)
                        }
                    }
                }
                .padding(.vertical, 16)
                .padding(.horizontal, 18)
            }

            SettingsGroup(title: "Text size", theme: theme) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .bottom, spacing: 10) {
                        ForEach(UITextScale.allowedValues, id: \.self) { value in
                            TextSizeTile(
                                value: value,
                                isSelected: abs(settings.uiTextScale - value) < 0.01,
                                theme: theme
                            ) {
                                store.updateTextScale(value)
                            }
                        }
                    }
                    Text("Applies to the whole app, including sheets and the menu bar extra. Shortcut: ⌘+ / ⌘− / ⌘0 anywhere in Janus.")
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(18)
            }

            SettingsGroup(title: "Editor font", theme: theme) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        familyLabel
                        familyPicker
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        familyLabel
                        familyPicker
                    }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 18)

                GroupedDivider(theme: theme)

                HStack(spacing: 14) {
                    Text("Size")
                        .janusFont(theme, .m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    StepperCircle(symbol: "−", help: "Smaller editor font", theme: theme) {
                        store.updateEditorFontSize(settings.editorFontSize - 1)
                    }
                    .disabled(settings.editorFontSize <= EditorFontSizeValidator.minimum)
                    Text("\(Int(settings.editorFontSize.rounded())) pt")
                        .janusFont(theme, .m, .emphasized)
                        .monospacedDigit()
                        .lineLimit(1)
                        .frame(minWidth: 56)
                        .accessibilityLabel("Editor font size \(Int(settings.editorFontSize.rounded())) points")
                    StepperCircle(symbol: "+", help: "Larger editor font", theme: theme) {
                        store.updateEditorFontSize(settings.editorFontSize + 1)
                    }
                    .disabled(settings.editorFontSize >= EditorFontSizeValidator.maximum)
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 18)

                GroupedDivider(theme: theme)

                SettingsRow(title: "Use editor font in Markdown preview", subtitle: nil as String?, theme: theme, verticalPadding: 12) {
                    JanusToggle(
                        isOn: Binding(
                            get: { settings.editorFontAffectsPreview },
                            set: { store.updateEditorFontAffectsPreview($0) }
                        ),
                        theme: theme,
                        accessibilityLabel: "Use editor font in Markdown preview"
                    )
                }

                editorPreview
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
            }
        }
    }

    private var settings: JanusSettings {
        store.library.manifest.settings
    }

    private var familyLabel: some View {
        Text("Family")
            .janusFont(theme, .m)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var familyPicker: some View {
        CapsuleSegmented(
            options: EditorFontFamily.allCases.map { SegmentOption(value: $0, label: $0.label) },
            selection: Binding(
                get: { settings.editorFontFamily },
                set: { store.updateEditorFontFamily($0) }
            ),
            theme: theme,
            small: true,
            segmentHorizontalPadding: 12,
            accessibilityLabel: "Editor font family"
        )
    }

    /// The live preview well: an accent ":mfu" and sample text in the editor font.
    private var editorPreview: some View {
        let size = CGFloat(settings.editorFontSize) * theme.scale
        let family = settings.editorFontFamily
        return (
            Text(verbatim: ":mfu")
                .font(theme.editorFont(family: family, size: size, weight: .bold))
                .foregroundStyle(theme.accent)
                + Text(verbatim: " Thanks for meeting today — here is a quick recap.")
                .font(theme.editorFont(family: family, size: size))
        )
        // The segments carry the editor font; this sets the design's 1.55 line height.
        .janusFont(size: size, mono: family == .automatic || family == .monospaced, lineHeight: 1.55)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 17)
        .padding(.horizontal, 19)
        .janusSurface(theme.settingsField, cornerRadius: 12, border: theme.line)
        .accessibilityLabel("Editor font preview")
    }
}

// MARK: - Theme thumbnails

private enum ThemeOption: CaseIterable, Identifiable {
    case light
    case dark
    case auto

    var id: Self { self }

    var mode: AppearanceMode {
        switch self {
        case .light: .light
        case .dark: .dark
        case .auto: .system
        }
    }

    var label: String {
        switch self {
        case .light: "Light"
        case .dark: "Dark"
        case .auto: "Auto"
        }
    }

    var panel: Color {
        switch self {
        case .light: Color(hex: "#DCDCE6")
        case .dark: Color(hex: "#34343F")
        case .auto: .rgba(128, 128, 140, 0.45)
        }
    }
}

/// A 132×86 window thumbnail with a mini sidebar and lines; the selected one gets a gap + accent ring.
private struct ThemeThumbnailButton: View {
    var option: ThemeOption
    var isSelected: Bool
    var theme: JanusTheme
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 9) {
                thumbnail
                    .frame(width: theme.s(132), height: theme.s(86))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .background {
                        // CSS: 0 0 0 2px win, 0 0 0 4.5px accent (selected) or 0 0 0 1px line.
                        ZStack {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 18.5, style: .continuous)
                                    .fill(theme.accent)
                                    .padding(-4.5)
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(theme.settingsWin)
                                    .padding(-2)
                            } else {
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .fill(theme.line)
                                    .padding(-1)
                            }
                        }
                    }
                    .animation(.easeOut(duration: 0.15), value: isSelected)
                Text(option.label)
                    .janusFont(theme, .s, isSelected ? .bold : .medium)
                    .foregroundStyle(isSelected ? theme.text : theme.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(option.label) theme")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var thumbnail: some View {
        GeometryReader { proxy in
            let inner = CGSize(width: proxy.size.width - 16, height: proxy.size.height - 16)
            HStack(alignment: .top, spacing: 5) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(option.panel)
                    .frame(width: inner.width * 0.32)
                GeometryReader { column in
                    VStack(alignment: .leading, spacing: 5) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(theme.accent)
                            .frame(width: column.size.width * 0.7, height: 7)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(option.panel)
                            .frame(height: 6)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(option.panel)
                            .frame(width: column.size.width * 0.8, height: 6)
                    }
                    .padding(.top, 4)
                }
            }
            .padding(8)
        }
        .background { thumbnailBackground }
    }

    @ViewBuilder
    private var thumbnailBackground: some View {
        switch option {
        case .light:
            Color(hex: "#F4F4F8")
        case .dark:
            Color(hex: "#1A1A22")
        case .auto:
            // CSS linear-gradient(110deg, light 0 50%, dark 50% 100%) on a 132×86 box.
            LinearGradient(
                stops: [
                    .init(color: Color(hex: "#F4F4F8"), location: 0),
                    .init(color: Color(hex: "#F4F4F8"), location: 0.5),
                    .init(color: Color(hex: "#1A1A22"), location: 0.5),
                    .init(color: Color(hex: "#1A1A22"), location: 1)
                ],
                startPoint: UnitPoint(x: -0.0465, y: 0.1948),
                endPoint: UnitPoint(x: 1.0465, y: 0.8052)
            )
        }
    }
}

// MARK: - Accent and text size

private struct AccentChip: View {
    var name: JanusAccentName
    var isSelected: Bool
    var theme: JanusTheme
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Circle()
                    .fill(Color(hex: name.swatchHex))
                    .frame(width: theme.s(24), height: theme.s(24))
                Text(name.label)
                    .janusFont(theme, .s, .semibold)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.vertical, 7)
            .padding(.leading, 7)
            .padding(.trailing, 15)
            .background {
                ZStack {
                    Capsule(style: .continuous).fill(isSelected ? theme.tint : .clear)
                    Capsule(style: .continuous).strokeBorder(isSelected ? theme.tintLine : theme.line, lineWidth: 1)
                }
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .help(name.label)
        .accessibilityLabel("\(name.label) accent")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// A text size tile: "Aa" drawn at 15 × value × 1.2 pt, the size name, and its percentage.
private struct TextSizeTile: View {
    var value: Double
    var isSelected: Bool
    var theme: JanusTheme
    var action: () -> Void

    var body: some View {
        let sample = (15 * value * 1.2).rounded()
        Button(action: action) {
            VStack(spacing: 8) {
                Text("Aa")
                    .janusFont(size: sample, .bold, lineHeight: 1)
                    .foregroundStyle(theme.text)
                Text(UITextScale.label(for: value))
                    .janusFont(theme, .s, .emphasized)
                    .foregroundStyle(isSelected ? theme.accent : theme.text)
                    .lineLimit(1)
                Text(UITextScale.percentLabel(for: value))
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .lineLimit(1)
            }
            .frame(minWidth: 100, maxWidth: .infinity)
            .padding(.top, 15)
            .padding(.bottom, 13)
            .padding(.horizontal, 9)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isSelected ? theme.tint : .clear)
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(isSelected ? theme.tintLine : theme.line, lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .animation(.easeOut(duration: 0.15), value: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Text size \(UITextScale.label(for: value)), \(UITextScale.percentLabel(for: value))")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// A 32pt circular − / + stepper on `surface`.
private struct StepperCircle: View {
    var symbol: String
    var help: String
    var theme: JanusTheme
    var action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(symbol)
                .font(theme.fixedFont(18))
                .foregroundStyle(theme.text)
                .frame(width: 32, height: 32)
                .background(isHovered && isEnabled ? theme.hover : theme.surface, in: Circle())
                .contentShape(Circle())
                .opacity(isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}
