import AppKit
import JanusCore
import SwiftUI

/// The Settings pages, in sidebar order.
enum SettingsPage: String, CaseIterable, Identifiable {
    case general
    case permissions
    case insertion
    case profiles
    case sync
    case backups
    case appearance
    case channels
    case ai
    case packages

    var id: String { rawValue }

    var label: String {
        switch self {
        case .general: "General"
        case .permissions: "Permissions"
        case .insertion: "Insertion"
        case .profiles: "Profiles"
        case .sync: "Sync"
        case .backups: "Backups"
        case .appearance: "Appearance"
        case .channels: "Channels"
        case .ai: "AI"
        case .packages: "Packages"
        }
    }

    var subtitle: String {
        switch self {
        case .general: "Expansion, prefix, pasting, and built-in snippets."
        case .permissions: "macOS access Janus needs to watch triggers and paste."
        case .insertion: "Trigger defaults, per-app paste behavior, and undo."
        case .profiles: "Reusable details for clients, projects, and people."
        case .sync: "Keep your library in a private GitHub repository."
        case .backups: "Automatic backups, version history, and recently deleted."
        case .appearance: "Theme, accent, text size, and editor fonts."
        case .channels: "Personal, team, and package channels you subscribe to."
        case .ai: "On-device engines, providers, and what Janus keeps."
        case .packages: "Installed Espanso packages, trust, and updates."
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape.fill"
        case .permissions: "hand.raised.fill"
        case .insertion: "keyboard.fill"
        case .profiles: "person.crop.circle.fill"
        case .sync: "arrow.up.arrow.down"
        case .backups: "clock.arrow.circlepath"
        case .appearance: "circle.lefthalf.filled"
        case .channels: "rectangle.grid.1x2.fill"
        case .ai: "sparkle"
        case .packages: "shippingbox.fill"
        }
    }

    var tileColor: Color {
        switch self {
        case .general: Color(hex: "#8E8E93")
        case .permissions: Color(hex: "#0A84FF")
        case .insertion: Color(hex: "#FF375F")
        case .profiles: Color(hex: "#AC8E68")
        case .sync: Color(hex: "#30B0C7")
        case .backups: Color(hex: "#636366")
        case .appearance: Color(hex: "#5E5CE6")
        case .channels: Color(hex: "#34C759")
        case .ai: Color(hex: "#BF5AF2")
        case .packages: Color(hex: "#FF9F0A")
        }
    }

    /// Words the sidebar search matches besides the page name and subtitle.
    private var keywords: [String] {
        switch self {
        case .general:
            ["expansion", "prefix", "trigger", "paste", "login", "startup", "built-in", "date", "time", "quick insert", "clipboard", "spotlight", "diagnostics", "update", "version"]
        case .permissions:
            ["accessibility", "input monitoring", "post events", "privacy", "security", "monitor", "test"]
        case .insertion:
            ["trigger", "delimiter", "case", "propagate", "bypass", "paste", "type characters", "delay", "undo", "indentation", "app profile"]
        case .profiles:
            ["profile", "client", "project", "person", "variable", "session", "private", "precedence"]
        case .sync:
            ["github", "git", "remote", "branch", "repository", "preview", "conflict", "timeline"]
        case .backups:
            ["backup", "restore", "history", "version", "trash", "recently deleted", "finder"]
        case .appearance:
            ["theme", "dark", "light", "auto", "accent", "color", "text size", "scale", "font", "editor"]
        case .channels:
            ["team", "personal", "subscribe", "unsubscribe", "review", "read-only"]
        case .ai:
            ["drafting", "provider", "model", "endpoint", "credential", "openai", "anthropic", "google", "ollama", "apple intelligence", "semantic search", "translation", "retention", "engine"]
        case .packages:
            ["espanso", "import", "trust", "update", "pin", "uninstall", "snapshot", "restore"]
        }
    }

    func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return ([label, subtitle] + keywords).contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

/// The Settings window: a glass sidebar of pages beside a scrolling page, System Settings style.
struct SettingsView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("janus27.settingsPage") private var pageRaw = SettingsPage.general.rawValue
    @State private var searchText = ""
    @State private var pageStamp = Date()
    @ObservedObject private var importRouter = ImportSheetRouter.shared

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        HStack(spacing: 10) {
            SettingsSidebar(theme: theme, page: pageBinding, searchText: $searchText)
                .frame(width: theme.s(236))

            SettingsContent(theme: theme, page: page, stamp: pageStamp)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // The design's 10pt window padding sits inside a 1pt window border.
        .padding(11)
        .accessibilityHidden(importSheet != nil)
        .overlay {
            WindowChromeConfigurator(
                // Window inset + sidebar border + row padding + half the 12pt light.
                trafficLightCenter: CGPoint(x: 11 + 1 + 16 + 6, y: 11 + 1 + 15 + 6)
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        }
        .foregroundStyle(theme.text)
        .font(theme.font(.m))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                VisualEffectBackground(material: .underWindowBackground, blendingMode: .behindWindow)
                theme.settingsWin
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea(.container, edges: .top)
        .overlay {
            JanusSheetPresenter(theme: theme, sheet: importSheet, close: { _ in
                store.isImportSheetPresented = false
            }) { _ in
                EspansoImportSheet()
            }
        }
        .onChange(of: store.isImportSheetPresented) { _, isPresented in
            if !isPresented {
                importRouter.isHostedInSettings = false
            }
        }
        .onChange(of: importSheet) { _, sheet in
            guard sheet != nil else { return }
            // Keep keystrokes from reaching the fields behind the sheet.
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
        .onboardingAnchor(.settings)
    }

    private var page: SettingsPage {
        SettingsPage(rawValue: pageRaw) ?? .general
    }

    private var pageBinding: Binding<SettingsPage> {
        Binding(
            get: { page },
            set: { newValue in
                guard newValue != page else { return }
                pageStamp = Date()
                pageRaw = newValue.rawValue
            }
        )
    }

    private var importSheet: JanusSheetID? {
        store.isImportSheetPresented && importRouter.isHostedInSettings ? .importEspanso : nil
    }
}

// MARK: - Sidebar

private struct SettingsSidebar: View {
    @EnvironmentObject private var store: JanusStore
    var theme: JanusTheme
    @Binding var page: SettingsPage
    @Binding var searchText: String

    var body: some View {
        VStack(spacing: 0) {
            // The real traffic lights sit in this row.
            Color.clear
                .frame(height: 12)
                .padding(.top, 15)
                .padding(.bottom, 12)

            SettingsSearchField(text: $searchText, theme: theme) {
                if let first = visiblePages.first {
                    page = first
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)

            ScrollView {
                VStack(spacing: 2) {
                    ForEach(visiblePages) { item in
                        SettingsNavRow(page: item, isSelected: item == page, badge: badge(for: item), theme: theme) {
                            page = item
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.never)
            .frame(maxHeight: .infinity, alignment: .top)

            BackToJanusRow(theme: theme)
                .padding(10)
        }
        .padding(1)
        .janusGlass(theme, cornerRadius: 18)
    }

    private var visiblePages: [SettingsPage] {
        SettingsPage.allCases.filter { $0.matches(searchText) }
    }

    private func badge(for page: SettingsPage) -> Int {
        switch page {
        case .channels:
            store.channelSummaries.reduce(0) { $0 + store.settingsReviewCount(for: $1) }
        case .packages:
            store.library.manifest.packages.filter { $0.trust != .trusted }.count
        default:
            0
        }
    }
}

private struct SettingsSearchField: View {
    @Binding var text: String
    var theme: JanusTheme
    var onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.muted)
                .frame(width: 14, height: 14)
            TextField("", text: $text, prompt: Text("Search settings").foregroundStyle(theme.faint))
                .textFieldStyle(.plain)
                .font(theme.font(.s))
                .lineLimit(1)
                .onSubmit(onSubmit)
                .accessibilityLabel("Search settings")
        }
        .padding(.horizontal, 13)
        .frame(height: theme.s(34))
        .background {
            ZStack {
                Capsule(style: .continuous).fill(theme.settingsField)
                Capsule(style: .continuous).strokeBorder(theme.line, lineWidth: 1)
            }
        }
    }
}

/// Sidebar row: a colored 28pt tile, the page name, and an optional warn badge. Selected rows fill with the accent.
private struct SettingsNavRow: View {
    var page: SettingsPage
    var isSelected: Bool
    var badge: Int
    var theme: JanusTheme
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                ColorIconTile(
                    systemImage: page.systemImage,
                    color: page.tileColor,
                    size: theme.s(28),
                    cornerRadius: 8,
                    glyphSize: theme.size(.s) * 0.85
                )
                Text(page.label)
                    .janusFont(theme, .m, isSelected ? .emphasized : .medium)
                    .foregroundStyle(isSelected ? theme.onAccent : theme.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if badge > 0 {
                    StatusCapsule(
                        label: "\(badge)",
                        color: theme.warn,
                        theme: theme,
                        fillOpacity: 0.20,
                        textStyle: .xs,
                        weight: .bold,
                        horizontalPadding: 8,
                        verticalPadding: 1
                    )
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .background(
                isSelected ? theme.accent : (isHovered ? theme.hover : .clear),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(badge > 0 ? "\(page.label), \(badge) need review" : page.label)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

private struct BackToJanusRow: View {
    var theme: JanusTheme
    @State private var isHovered = false

    var body: some View {
        Button {
            SettingsOpener.backToJanus()
        } label: {
            Text("← Back to Janus")
                .janusFont(theme, .s, .semibold)
                .foregroundStyle(theme.accent)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .background(isHovered ? theme.hover : theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Close Settings and return to the main window")
    }
}

// MARK: - Content

private struct SettingsContent: View {
    @EnvironmentObject private var store: JanusStore
    var theme: JanusTheme
    var page: SettingsPage
    var stamp: Date

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SettingsPageHeader(page: page, theme: theme) {
                    headerAction
                }
                .padding(.bottom, 22)

                pageBody
                    .janusEntrance(.page, stamp: stamp)
                    .id(page)
            }
            .padding(.top, 22)
            .padding(.horizontal, 28)
            .padding(.bottom, 30)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var pageBody: some View {
        switch page {
        case .general: GeneralSettingsPage(theme: theme)
        case .permissions: PermissionsSettingsPage(expansionService: store.expansionService, theme: theme)
        case .insertion: InsertionSettingsPage(theme: theme)
        case .profiles: ProfilesSettingsPage(theme: theme)
        case .sync: SyncSettingsPage(theme: theme)
        case .backups: BackupsSettingsPage(theme: theme)
        case .appearance: AppearanceSettingsPage(theme: theme)
        case .channels: ChannelsSettingsPage(theme: theme)
        case .ai: AISettingsPage(theme: theme)
        case .packages: PackagesSettingsPage(theme: theme)
        }
    }

    @ViewBuilder
    private var headerAction: some View {
        switch page {
        case .channels:
            Button("Subscribe…") {
                store.addTeamChannelSubscription()
            }
            .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 15, verticalPadding: 7))
            .help("Subscribe to a read-only team channel")
        case .packages:
            Button("Add Package…") {
                ImportSheetRouter.shared.isHostedInSettings = true
                store.showImportSheet()
            }
            .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 15, verticalPadding: 7))
            .help("Import an Espanso package")
        default:
            EmptyView()
        }
    }
}

/// Page header: a 44pt colored tile, the `xxl` page title, and an `s` subtitle.
private struct SettingsPageHeader<Trailing: View>: View {
    var page: SettingsPage
    var theme: JanusTheme
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            ColorIconTile(
                systemImage: page.systemImage,
                color: page.tileColor,
                size: theme.s(44),
                cornerRadius: 12,
                glyphSize: theme.size(.l) * 0.85
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(page.label)
                    .janusFont(theme, .xxl, .bold)
                    .janusTracking(-0.02, size: theme.size(.xxl))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text(page.subtitle)
                    .janusFont(theme, .s)
                    .foregroundStyle(theme.muted)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

// MARK: - Shared settings components

extension JanusStore {
    /// Snippets in a channel that still need review: untrusted snippets or pending review records.
    func settingsReviewCount(for summary: LibraryChannelSummary) -> Int {
        max(summary.reviewRequiredCount, pendingReviewCount(for: summary.channel.id))
    }
}

/// A grouped form: the `s` 650 `muted` heading above a `group` card.
struct SettingsGroup<Content: View>: View {
    var title: String
    var theme: JanusTheme
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GroupHeading(text: title, theme: theme)
                .accessibilityAddTraits(.isHeader)
            GroupedCard(theme: theme) {
                content
            }
        }
    }
}

/// A grouped-form row: an `m` title with an optional `xs faint` subtitle, and a trailing control.
struct SettingsRow<Trailing: View>: View {
    var title: String
    var subtitle: Text?
    var theme: JanusTheme
    var verticalPadding: CGFloat = 13
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .janusFont(theme, .m)
                if let subtitle {
                    subtitle
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.vertical, verticalPadding)
        .padding(.horizontal, 18)
    }
}

extension SettingsRow {
    init(
        title: String,
        subtitle: String?,
        theme: JanusTheme,
        verticalPadding: CGFloat = 13,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle.map { Text($0) }
        self.theme = theme
        self.verticalPadding = verticalPadding
        self.trailing = trailing()
    }
}

/// A grouped-form row with a regular switch.
struct SettingsToggleRow: View {
    var title: String
    var subtitle: String?
    @Binding var isOn: Bool
    var theme: JanusTheme

    var body: some View {
        SettingsRow(title: title, subtitle: subtitle, theme: theme) {
            JanusToggle(isOn: $isOn, theme: theme, accessibilityLabel: title)
        }
    }
}

/// The single-row card with a large switch that opens General and AI.
struct SettingsToggleCard: View {
    var title: String
    var subtitle: String
    @Binding var isOn: Bool
    var theme: JanusTheme

    var body: some View {
        GroupedCard(theme: theme) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .janusFont(theme, .l, .emphasized)
                    Text(subtitle)
                        .janusFont(theme, .s)
                        .foregroundStyle(theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                JanusToggle(isOn: $isOn, theme: theme, size: .large, accessibilityLabel: title)
            }
            .padding(.vertical, 16)
            .padding(.horizontal, 18)
        }
    }
}

/// A single-line input on the `field` well: radius 10, 1pt `line`, `s` text (mono by default).
struct SettingsTextInput: View {
    @Binding var text: String
    var placeholder: String
    var theme: JanusTheme
    var mono = true
    var accessibilityLabel: String

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(theme.faint))
            .textFieldStyle(.plain)
            .font(theme.font(.s, mono: mono))
            .lineLimit(1)
            // Text fields size to the system font's metrics; hold the design's line height instead.
            .frame(height: JanusFonts.normalLineHeight(size: theme.size(.s), weight: .regular, mono: mono))
            .padding(.vertical, 9)
            .padding(.horizontal, 13)
            .janusSurface(theme.settingsField, cornerRadius: 10, border: theme.line)
            .accessibilityLabel(accessibilityLabel)
    }
}

/// A labeled input row: a fixed-width `m` label, then the input filling the rest.
struct SettingsFieldRow<Trailing: View>: View {
    var label: String
    var labelWidth: CGFloat
    @Binding var text: String
    var placeholder: String
    var theme: JanusTheme
    var inputWidth: CGFloat?
    var verticalPadding: CGFloat = 12
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            Text(label)
                .janusFont(theme, .m)
                .lineLimit(1)
                .frame(width: theme.s(labelWidth), alignment: .leading)
            SettingsTextInput(text: $text, placeholder: placeholder, theme: theme, accessibilityLabel: label)
                .frame(width: inputWidth.map { theme.s($0) })
                .frame(maxWidth: inputWidth == nil ? .infinity : nil)
            trailing
        }
        .padding(.vertical, verticalPadding)
        .padding(.horizontal, 18)
    }
}

extension SettingsFieldRow where Trailing == EmptyView {
    init(
        label: String,
        labelWidth: CGFloat,
        text: Binding<String>,
        placeholder: String,
        theme: JanusTheme,
        inputWidth: CGFloat? = nil,
        verticalPadding: CGFloat = 12
    ) {
        self.label = label
        self.labelWidth = labelWidth
        self._text = text
        self.placeholder = placeholder
        self.theme = theme
        self.inputWidth = inputWidth
        self.verticalPadding = verticalPadding
        self.trailing = EmptyView()
    }
}

/// A trigger input drawn as a keycap that grows with its text: SF Mono on `key`, 1pt `keyBorder`, solid 2pt lip.
struct KeycapTextField: View {
    @Binding var text: String
    var theme: JanusTheme
    var textStyle: JanusTextStyle = .m
    var weight: JanusWeight = .emphasized
    var horizontalPadding: CGFloat = 11
    var verticalPadding: CGFloat = 3
    var cornerRadius: CGFloat = 8
    var accessibilityLabel: String
    @FocusState private var isFocused: Bool

    var body: some View {
        // Idle, the trigger is drawn as text at the design's pitch, which text fields can't
        // track. While editing, the field shows it and the keycap makes room for the caret.
        Text(verbatim: text.isEmpty ? " " : text)
            .janusFont(theme, textStyle, weight, mono: true, designPitch: !isFocused)
            .foregroundStyle(theme.text)
            .lineLimit(1)
            .fixedSize()
            .padding(.trailing, isFocused ? 2 : 0)
            .opacity(isFocused ? 0 : 1)
            .accessibilityHidden(true)
            .overlay(alignment: .leading) {
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .font(theme.font(textStyle, weight, mono: true))
                    .foregroundStyle(isFocused ? theme.text : .clear)
                    .lineLimit(1)
                    .focused($isFocused)
                    .accessibilityLabel(accessibilityLabel)
            }
            .padding(.horizontal, horizontalPadding + 1)
            .padding(.vertical, verticalPadding + 1)
            .background {
                KeycapBackground(theme: theme, cornerRadius: cornerRadius, lip: 2)
            }
    }
}

/// Keycap fill: `key`, a 1pt `keyBorder`, and the solid bottom lip.
struct KeycapBackground: View {
    var theme: JanusTheme
    var cornerRadius: CGFloat
    var lip: CGFloat

    var body: some View {
        ZStack {
            BottomLip(cornerRadius: cornerRadius, offset: lip, color: theme.keyBorder)
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(theme.key)
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(theme.keyBorder, lineWidth: 1)
        }
    }
}

/// The tinted note above the Channels and Packages lists.
struct SettingsInfoBar: View {
    var text: String
    var theme: JanusTheme

    var body: some View {
        Text("\(Image(systemName: "info.circle")) \(text)")
            .janusFont(theme, .s)
            .foregroundStyle(theme.text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
            .background(theme.tint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// A small fact tile: `xs faint` label over an `m` 600 value, on `surface`.
struct SettingsFactTile: View {
    var label: String
    var value: String
    var valueColor: Color?
    var theme: JanusTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .janusFont(theme, .xs, .semibold)
                .foregroundStyle(theme.faint)
                .fixedSize(horizontal: false, vertical: true)
            Text(value)
                .janusFont(theme, .m, .semibold)
                .foregroundStyle(valueColor ?? theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        // Grid cells stretch to the tallest tile in their row.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Fact tiles in CSS `repeat(auto-fill, minmax(150 × scale, 1fr))` columns, 8pt apart.
struct SettingsFactGrid<Content: View>: View {
    var theme: JanusTheme
    @ViewBuilder var content: Content

    var body: some View {
        AutoFillGrid(minimumColumnWidth: 150 * theme.scale, spacing: 8) {
            content
        }
    }
}

/// CSS `grid-template-columns: repeat(auto-fill, minmax(min, 1fr))`: as many equal columns as fit,
/// and every cell stretched to the tallest cell in its row.
struct AutoFillGrid: Layout {
    var minimumColumnWidth: CGFloat
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minimumColumnWidth
        let rows = rowHeights(width: width, subviews: subviews)
        return CGSize(width: width, height: rows.reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = columnCount(width: bounds.width)
        let width = columnWidth(bounds.width, columns: columns)
        var y = bounds.minY
        for (row, height) in rowHeights(width: bounds.width, subviews: subviews).enumerated() {
            for column in 0..<columns {
                let index = row * columns + column
                guard index < subviews.count else { break }
                subviews[index].place(
                    at: CGPoint(x: bounds.minX + CGFloat(column) * (width + spacing), y: y),
                    proposal: ProposedViewSize(width: width, height: height)
                )
            }
            y += height + spacing
        }
    }

    private func columnCount(width: CGFloat) -> Int {
        max(1, Int(((width + spacing) / (minimumColumnWidth + spacing)).rounded(.down)))
    }

    private func columnWidth(_ width: CGFloat, columns: Int) -> CGFloat {
        (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
    }

    private func rowHeights(width: CGFloat, subviews: Subviews) -> [CGFloat] {
        let columns = columnCount(width: width)
        let cellWidth = columnWidth(width, columns: columns)
        return stride(from: 0, to: subviews.count, by: columns).map { start in
            subviews[start..<min(start + columns, subviews.count)]
                .map { $0.sizeThatFits(ProposedViewSize(width: cellWidth, height: nil)).height }
                .max() ?? 0
        }
    }
}

/// The grouped-form row separator that spans the full card width.
struct SettingsRowRule: View {
    var theme: JanusTheme

    var body: some View {
        Rectangle()
            .fill(theme.line)
            .frame(height: 1)
    }
}
