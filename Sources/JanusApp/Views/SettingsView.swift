import JanusCore
import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: JanusStore
    @EnvironmentObject private var updater: JanusUpdateController
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedTab: SettingsTab = .theme
    @State private var accentHexDraft = ""
    @State private var accentHexInvalid = false
    @State private var packageSearchText = ""
    @State private var selectedSettingsPackageID: UUID?
    @State private var channelSearchText = ""
    @State private var selectedSettingsChannelID: UUID?
    @State private var channelRefreshStatus = "checked just now"
    @State private var isAIDataPolicyPresented = false
    @State private var isSyncLogPresented = false

    var body: some View {
        VStack(spacing: 0) {
            settingsHeader

            Rectangle()
                .fill(SettingsChrome.divider)
                .frame(height: 1)

            settingsContentArea

            Rectangle()
                .fill(SettingsChrome.divider)
                .frame(height: 1)

            settingsFooter
        }
        .frame(minWidth: 760, idealWidth: 768, minHeight: 700, idealHeight: 826)
        .background(SettingsChrome.windowBackground)
        .font(currentTheme.uiSwiftUIFont)
        .onboardingAnchor(.settings)
        .accessibilityLabel("Janus Settings")
        .preferredColorScheme(JanusTheme.preferredColorScheme(for: store.library.manifest.settings.appearanceMode))
        .sheet(isPresented: $store.isImportSheetPresented) {
            EspansoImportSheet()
                .environmentObject(store)
        }
        .onAppear {
            accentHexDraft = store.library.manifest.settings.accentColorHex
        }
        .alert("How AI handles your data", isPresented: $isAIDataPolicyPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("AI drafts are only created when you ask for them. Generated drafts stay separate from snippets until you review and save or insert them.")
        }
        .alert("Sync Log", isPresented: $isSyncLogPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(syncLogMessage)
        }
    }

    private var currentTheme: JanusTheme {
        JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
    }

    private var settingsHeader: some View {
        VStack(spacing: 14) {
            Text("Settings")
                .font(.headline.weight(.semibold))
                .foregroundStyle(SettingsChrome.primaryText)
                .frame(maxWidth: .infinity)

            HStack(spacing: 20) {
                ForEach(SettingsTab.allCases) { tab in
                    SettingsTabButton(tab: tab, isSelected: selectedTab == tab) {
                        selectedTab = tab
                    }
                }
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 12)
        .padding(.horizontal, 104)
        .background(SettingsChrome.windowBackground)
    }

    @ViewBuilder
    private var settingsContentArea: some View {
        if selectedTab == .packages {
            packages
        } else if selectedTab == .channels {
            channels
        } else {
            ScrollView {
                selectedContent
                    .frame(maxWidth: 680, alignment: .topLeading)
                    .padding(.leading, 40)
                    .padding(.trailing, 56)
                    .padding(.top, selectedTab == .theme ? 28 : 24)
                    .padding(.bottom, 36)
            }
            .scrollIndicators(.visible)
            .background(SettingsChrome.contentBackground)
        }
    }

    @ViewBuilder
    private var settingsFooter: some View {
        if selectedTab == .packages {
            packagesFooter
        } else if selectedTab == .channels {
            channelsFooter
        } else if selectedTab == .permissions {
            permissionsFooter
        } else if selectedTab == .sync {
            syncFooter
        } else if selectedTab == .ai {
            aiFooter
        } else {
            HStack {
                Button("Restore Defaults") {
                    restoreDefaultsForSelectedTab()
                }
                .buttonStyle(.bordered)

                Spacer()

                Text("Changes apply instantly")
                    .font(.caption)
                    .foregroundStyle(SettingsChrome.tertiaryText)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background(SettingsChrome.windowBackground)
        }
    }

    private var packagesFooter: some View {
        HStack {
            Button {
                store.showImportSheet()
            } label: {
                Label("Add Package...", systemImage: "plus")
            }
            .buttonStyle(.bordered)

            Spacer()

            Text(packageFooterStatus)
                .font(.caption)
                .foregroundStyle(SettingsChrome.tertiaryText)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(SettingsChrome.windowBackground)
    }

    private var channelsFooter: some View {
        HStack {
            Button {
                channelRefreshStatus = "refreshed just now"
            } label: {
                Label("Refresh All", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)

            Spacer()

            Text(channelFooterStatus)
                .font(.caption)
                .foregroundStyle(SettingsChrome.tertiaryText)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(SettingsChrome.windowBackground)
    }

    private var permissionsFooter: some View {
        HStack {
            Button {
                openPrivacyAndSecurity()
            } label: {
                Label("Privacy & Security...", systemImage: "lock")
            }
            .buttonStyle(.bordered)

            Spacer()

            Text(permissionsFooterStatus)
                .font(.caption)
                .foregroundStyle(SettingsChrome.tertiaryText)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(SettingsChrome.windowBackground)
    }

    private var aiFooter: some View {
        HStack {
            Button {
                isAIDataPolicyPresented = true
            } label: {
                Label("How AI handles your data", systemImage: "info.circle")
            }
            .buttonStyle(.bordered)

            Spacer()

            Text("AI is off by default · drafts always require review")
                .font(.caption)
                .foregroundStyle(SettingsChrome.tertiaryText)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(SettingsChrome.windowBackground)
    }

    private var syncFooter: some View {
        HStack {
            Button {
                isSyncLogPresented = true
            } label: {
                Label("Sync Log...", systemImage: "list.bullet")
            }
            .buttonStyle(.bordered)

            Spacer()

            Text(syncFooterStatus)
                .font(.caption)
                .foregroundStyle(SettingsChrome.tertiaryText)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(SettingsChrome.windowBackground)
    }

    @ViewBuilder
    private var selectedContent: some View {
        switch selectedTab {
        case .general:
            settingsPage { general }
        case .permissions:
            settingsPage { permissions }
        case .sync:
            settingsPage { sync }
        case .theme:
            theme
        case .channels:
            EmptyView()
        case .ai:
            settingsPage { ai }
        case .packages:
            EmptyView()
        }
    }

    private func settingsPage<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: 680, alignment: .topLeading)
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 28) {
            GeneralToggleCard(
                title: "Enable expansion",
                description: "Watch for triggers as you type and expand them into snippets. The master switch for Janus.",
                systemImage: "bolt.fill",
                isOn: Binding(
                    get: { store.library.manifest.settings.expansionEnabled },
                    set: { store.library.manifest.settings.expansionEnabled = $0 }
                )
            )

            SettingsSection(title: "Triggers") {
                SettingsRow(label: "Default prefix") {
                    HStack(spacing: 12) {
                        TextField("Prefix", text: Binding(
                            get: { store.library.manifest.settings.defaultPrefix },
                            set: { store.library.manifest.settings.defaultPrefix = normalizedDefaultPrefix($0) }
                        ))
                        .textFieldStyle(.plain)
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(SettingsChrome.primaryText)
                        .multilineTextAlignment(.center)
                        .frame(width: 96, height: 32)
                        .background(SettingsChrome.fieldBackground, in: RoundedRectangle(cornerRadius: 6))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(SettingsChrome.border, lineWidth: 1)
                        }

                        Text("e.g. type ")
                            .font(.callout)
                            .foregroundStyle(SettingsChrome.secondaryText)
                        + Text(":gm")
                            .font(.system(.callout, design: .monospaced).weight(.semibold))
                            .foregroundStyle(SettingsChrome.accent)
                        + Text(" to expand")
                            .font(.callout)
                            .foregroundStyle(SettingsChrome.secondaryText)
                    }
                }
            }

            SettingsSection(title: "Pasting") {
                GeneralToggleCard(
                    title: "Prefer rich paste when available",
                    description: "Keep formatting like bold and links when the target app supports it; fall back to plain text otherwise.",
                    systemImage: nil,
                    isOn: Binding(
                        get: { store.library.manifest.settings.richPasteEnabled },
                        set: { store.library.manifest.settings.richPasteEnabled = $0 }
                    ),
                    showsIcon: false,
                    compact: true
                )
            }

            SettingsSection(title: "Quick Insert") {
                GeneralToggleCard(
                    title: "Contextual recommendations",
                    description: "Rank trusted snippets using the active app, explicit search, recent use, and invocation-only context.",
                    systemImage: nil,
                    isOn: Binding(
                        get: { store.library.manifest.settings.contextualRecommendationsEnabled },
                        set: { store.library.manifest.settings.contextualRecommendationsEnabled = $0 }
                    ), showsIcon: false, compact: true
                )
                GeneralToggleCard(
                    title: "Use clipboard context",
                    description: "Opt in to reading the current clipboard when Quick Insert opens. Clipboard content is never saved.",
                    systemImage: nil,
                    isOn: Binding(
                        get: { store.library.manifest.settings.clipboardRecommendationsEnabled },
                        set: { store.library.manifest.settings.clipboardRecommendationsEnabled = $0 }
                    ), showsIcon: false, compact: true
                )
                GeneralToggleCard(
                    title: "Show snippets in Spotlight",
                    description: "Opt in to indexing titles for trusted text snippets. Janus never indexes snippet bodies, triggers, or actions.",
                    systemImage: nil,
                    isOn: Binding(
                        get: { store.library.manifest.settings.spotlightIndexingEnabled },
                        set: { store.library.manifest.settings.spotlightIndexingEnabled = $0 }
                    ), showsIcon: false, compact: true
                )
            }

            SettingsSection(title: "Diagnostics") {
                GeneralToggleCard(
                    title: "Store local system diagnostics",
                    description: "On macOS 27, keep a bounded local archive of Apple's aggregated performance and crash reports. Reports are never uploaded, contain no snippet or typed text metadata, and are deleted when this is turned off.",
                    systemImage: nil,
                    isOn: Binding(
                        get: { store.library.manifest.settings.systemDiagnosticsEnabled },
                        set: { store.library.manifest.settings.systemDiagnosticsEnabled = $0 }
                    ), showsIcon: false, compact: true
                )
            }

            SettingsSection(title: "Software Updates") {
                SettingsRow(label: "Installed") {
                    Text(updater.installedVersionDescription)
                        .foregroundStyle(SettingsChrome.primaryText)
                }

                GeneralToggleCard(
                    title: "Automatically check for updates",
                    description: "Check Janus's signed release feed each day and notify you when a new version is available.",
                    systemImage: nil,
                    isOn: Binding(
                        get: { updater.automaticallyChecksForUpdates },
                        set: { updater.setAutomaticallyChecksForUpdates($0) }
                    ),
                    showsIcon: false,
                    compact: true
                )

                GeneralToggleCard(
                    title: "Automatically download updates",
                    description: "Download verified updates in the background so they are ready to install when you choose.",
                    systemImage: nil,
                    isOn: Binding(
                        get: { updater.automaticallyDownloadsUpdates },
                        set: { updater.setAutomaticallyDownloadsUpdates($0) }
                    ),
                    showsIcon: false,
                    compact: true
                )
                .disabled(!updater.automaticallyChecksForUpdates)

                HStack(alignment: .center, spacing: 12) {
                    Button("Check for Updates...") {
                        updater.checkForUpdates()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!updater.canCheckForUpdates)

                    Text(updater.availabilityDescription)
                        .font(.caption)
                        .foregroundStyle(SettingsChrome.tertiaryText)
                }
            }

            BuiltInSnippetsSettingsView()
        }
    }

    private var permissions: some View {
        PermissionsPane(expansionService: store.expansionService, activeTriggerSummary: store.activeTriggerSummary) {
            store.refreshExpansionPermission(prompt: true)
        } runManualExpansionTest: {
            store.runManualExpansionTest()
        }
    }

    private var permissionsFooterStatus: String {
        let granted = permissionGrantedCount(for: store.expansionService)
        let monitor = store.expansionService.isMonitoring ? "Monitor running" : "Monitor stopped"
        return "\(monitor) · \(granted) / 3 permissions"
    }

    private func permissionGrantedCount(for expansionService: ExpansionService) -> Int {
        [
            expansionService.isInputMonitoringTrusted,
            expansionService.isAccessibilityTrusted,
            expansionService.isPostEventTrusted
        ].filter { $0 }.count
    }

    private func openPrivacyAndSecurity() {
        let urls = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
            "x-apple.systempreferences:com.apple.preference.security?Privacy"
        ]

        for value in urls {
            guard let url = URL(string: value), NSWorkspace.shared.open(url) else { continue }
            break
        }
    }

    private var sync: some View {
        VStack(alignment: .leading, spacing: 28) {
            SettingsSection(title: "GitHub Repository") {
                VStack(alignment: .leading, spacing: 14) {
                    SettingsRow(label: "Remote URL") {
                        SettingsIconTextField(
                            systemImage: "link",
                            text: Binding(
                                get: { store.library.manifest.settings.githubRemote ?? "" },
                                set: { store.updateGitHubRemote($0) }
                            ),
                            placeholder: "https://github.com/you/janus-snippets.git",
                            width: 460
                        )
                    }

                    SettingsRow(label: "Branch") {
                        SettingsIconTextField(
                            systemImage: "arrow.triangle.branch",
                            text: Binding(
                                get: { store.library.manifest.settings.githubBranch },
                                set: { store.updateGitHubBranch($0) }
                            ),
                            placeholder: "main",
                            width: 220
                        )
                    }
                }
            }

            SettingsSection(title: "Status") {
                VStack(alignment: .leading, spacing: 14) {
                    SyncStatusCard(
                        state: store.syncState,
                        status: store.syncStatus,
                        isPreviewing: store.isPreviewingGitHubSync,
                        canApplyReviewed: canApplyReviewedSync,
                        preview: {
                            store.previewGitHubSync()
                        },
                        applyReviewed: {
                            store.startGitHubSync()
                        }
                    )

                    if let preview = store.pendingGitHubSyncPreview {
                        SyncPreviewSummaryCard(preview: preview)
                    }

                    DirectSyncCard {
                        store.startGitHubSync()
                    }
                }
            }

            SettingsSection(title: "Setup") {
                VStack(alignment: .leading, spacing: 16) {
                    SyncSetupStep(number: 1) {
                        Text("Create a private GitHub repository for Janus - for example ")
                        Text("janus-snippets").font(.system(.callout, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(SettingsChrome.fieldBackground, in: RoundedRectangle(cornerRadius: 4))
                        Text(".")
                    }

                    SyncSetupStep(number: 2) {
                        Text("Paste the repository clone URL above. SSH URLs work if your SSH key is added to GitHub; HTTPS URLs work with a cached credential or a personal access token.")
                    }

                    SyncSetupStep(number: 3) {
                        Text("Verify access in Terminal with ")
                        Text("git ls-remote <repo-url>").font(.system(.callout, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(SettingsChrome.fieldBackground, in: RoundedRectangle(cornerRadius: 4))
                        Text(". Janus disables interactive Git prompts, so credentials must be available first.")
                    }

                    SyncSetupStep(number: 4) {
                        Text("Preview Sync shows uploads, downloads, conflicts, and remote trust changes. Apply Reviewed stores ")
                        Text("library.json").font(.system(.callout, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(SettingsChrome.fieldBackground, in: RoundedRectangle(cornerRadius: 4))
                        Text(", merges by newest update time, commits, and pushes to the selected branch.")
                    }

                    SyncWarningBanner()

                    Link(destination: URL(string: "https://docs.github.com/en/authentication")!) {
                        Label("GitHub authentication docs", systemImage: "arrow.up.right")
                            .font(.callout.weight(.semibold))
                    }
                    .foregroundStyle(SettingsChrome.accent)
                }
            }
        }
    }

    private var syncIndicatorColor: Color {
        switch store.syncState {
        case .synced:
            return .green
        case .unsynced:
            return .orange
        case .checking, .syncing:
            return .blue
        case .error:
            return .red
        case .notConfigured:
            return .secondary
        }
    }

    private var canApplyReviewedSync: Bool {
        guard let preview = store.pendingGitHubSyncPreview else { return false }
        return !preview.hasBlockingConflicts
    }

    private var syncFooterStatus: String {
        "\(store.library.manifest.settings.githubBranch) · \(store.syncState.label)"
    }

    private var syncLogMessage: String {
        guard !store.gitHubSyncTimeline.isEmpty else {
            return "No sync log entries yet. Preview or run sync to create a log."
        }

        return store.gitHubSyncTimeline.suffix(8).map { event in
            "\(syncTimelineLabel(for: event.phase)): \(event.message)"
        }.joined(separator: "\n")
    }

    private func syncTimelineLabel(for phase: GitHubSyncTimelinePhase) -> String {
        switch phase {
        case .repositoryPrepared:
            return "Repository"
        case .remoteConfigured:
            return "Remote"
        case .remoteFetched:
            return "Fetch"
        case .previewBuilt:
            return "Preview"
        case .mergedLibrary:
            return "Merge"
        case .libraryWritten:
            return "Write"
        case .committed:
            return "Commit"
        case .pushed:
            return "Push"
        }
    }

    private var theme: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        return VStack(alignment: .leading, spacing: 28) {
            SettingsSection(title: "Appearance") {
                SettingsRow(label: "Theme") {
                    HStack(alignment: .top, spacing: 16) {
                        AppearanceOptionView(
                            mode: .light,
                            title: "Light",
                            selection: store.library.manifest.settings.appearanceMode
                        ) {
                            store.updateAppearanceMode(.light)
                        }

                        AppearanceOptionView(
                            mode: .dark,
                            title: "Dark",
                            selection: store.library.manifest.settings.appearanceMode
                        ) {
                            store.updateAppearanceMode(.dark)
                        }

                        AppearanceOptionView(
                            mode: .system,
                            title: "Auto",
                            selection: store.library.manifest.settings.appearanceMode
                        ) {
                            store.updateAppearanceMode(.system)
                        }
                    }
                }
            }

            SettingsSection(title: "Editor Font") {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsRow(label: "Family") {
                        SettingsMenuPicker(
                            selection: Binding(
                                get: { store.library.manifest.settings.editorFontFamily },
                                set: { store.updateEditorFontFamily($0) }
                            ),
                            values: EditorFontFamily.allCases,
                            label: \.label
                        )
                    }

                    SettingsRow(label: "Size") {
                        SettingsSizeStepper(
                            value: Binding(
                                get: { store.library.manifest.settings.editorFontSize },
                                set: { store.updateEditorFontSize($0) }
                            ),
                            range: EditorFontSizeValidator.minimum...EditorFontSizeValidator.maximum,
                            label: editorFontSizeLabel
                        )
                    }

                    SettingsRow(label: "") {
                        Toggle("Apply editor font to Markdown preview", isOn: Binding(
                            get: { store.library.manifest.settings.editorFontAffectsPreview },
                            set: { store.updateEditorFontAffectsPreview($0) }
                        ))
                        .toggleStyle(.switch)
                        .tint(SettingsChrome.accent)
                        .foregroundStyle(SettingsChrome.primaryText)
                    }

                    SettingsRow(label: "Preview") {
                        SettingsPreviewPanel(title: "Editor") {
                            Text(":rx")
                                .foregroundStyle(SettingsChrome.accent)
                                .font(theme.editorCodeSwiftUIFont.weight(.semibold))
                            Text("Refill reminder at $$")
                                .font(theme.editorCodeSwiftUIFont)
                                .foregroundStyle(SettingsChrome.primaryText)
                        }
                    }
                }
            }

            SettingsSection(title: "Interface Font") {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsRow(label: "Family") {
                        SettingsMenuPicker(
                            selection: Binding(
                                get: { store.library.manifest.settings.uiFontFamily },
                                set: { store.updateUIFontFamily($0) }
                            ),
                            values: uiFontFamilies,
                            label: \.label
                        )
                    }

                    SettingsRow(label: "Size") {
                        SettingsSizeStepper(
                            value: Binding(
                                get: { store.library.manifest.settings.uiFontSize },
                                set: { store.updateUIFontSize($0) }
                            ),
                            range: UIFontSizeValidator.minimum...UIFontSizeValidator.maximum,
                            label: uiFontSizeLabel
                        )
                    }

                    SettingsRow(label: "Preview") {
                        SettingsPreviewPanel(title: "Interface") {
                            Text("Settings labels and controls")
                                .font(theme.uiSwiftUIFont)
                                .foregroundStyle(SettingsChrome.primaryText)
                            Spacer()
                            Button("Button") {}
                                .buttonStyle(.bordered)
                        }
                    }
                }
            }

            SettingsSection(title: "Accent Color") {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsRow(label: "Accent") {
                        LazyVGrid(columns: accentSwatchColumns, alignment: .leading, spacing: 12) {
                            Circle()
                                .fill(
                                    AngularGradient(
                                        colors: [.red, .yellow, .green, .blue, .purple, .red],
                                        center: .center
                                    )
                                )
                                .frame(width: 24, height: 24)

                            ForEach(accentSwatches, id: \.self) { hex in
                                AccentSwatchButton(
                                    hex: hex,
                                    isSelected: store.library.manifest.settings.accentColorHex == hex
                                ) {
                                    accentHexDraft = hex
                                    _ = store.updateAccentColorHex(hex)
                                    accentHexInvalid = false
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    SettingsRow(label: "Custom") {
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 5)
                                .fill(Color(hex: store.library.manifest.settings.accentColorHex))
                                .frame(width: 22, height: 28)

                            TextField("Hex value", text: Binding(
                                get: { accentHexDraft },
                                set: { value in
                                    accentHexDraft = value
                                    accentHexInvalid = !store.updateAccentColorHex(value)
                                }
                            ))
                            .textFieldStyle(.plain)
                            .foregroundStyle(SettingsChrome.primaryText)
                            .padding(.horizontal, 12)
                            .frame(width: 142, height: 32)
                            .background(SettingsChrome.fieldBackground, in: RoundedRectangle(cornerRadius: 6))
                            .overlay {
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(SettingsChrome.border, lineWidth: 1)
                            }
                            .onSubmit(normalizeAccentDraft)
                        }
                    }

                    if accentHexInvalid {
                        SettingsRow(label: "") {
                            Text("Enter a valid 3 or 6 digit hex color, such as #007AFF.")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }

                    SettingsRow(label: "Preview") {
                        HStack(spacing: 12) {
                            Text(":gm")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color(hex: store.library.manifest.settings.accentColorHex))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Color(hex: store.library.manifest.settings.accentColorHex).opacity(0.18), in: RoundedRectangle(cornerRadius: 5))

                            Button("Primary Action") {}
                                .buttonStyle(.borderedProminent)
                                .tint(Color(hex: store.library.manifest.settings.accentColorHex))
                        }
                    }
                }
            }
        }
    }

    private var accentSwatches: [String] {
        Array((["#007AFF", "#7C6DFF", "#AF52DE", "#FF375F", "#FF453A", "#FF9F0A", "#FFD60A", "#30D158", "#8E8E93"] + store.library.manifest.tags.map(\.colorHex)).uniqued())
    }

    private var accentSwatchColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 24, maximum: 24), spacing: 12, alignment: .leading)]
    }

    private var uiFontFamilies: [EditorFontFamily] {
        [.system, .serif, .rounded, .monospaced]
    }

    private var editorFontSizeLabel: String {
        "\(Int(store.library.manifest.settings.editorFontSize.rounded())) pt"
    }

    private var uiFontSizeLabel: String {
        "\(Int(store.library.manifest.settings.uiFontSize.rounded())) pt"
    }

    private func normalizeAccentDraft() {
        if let normalized = ThemeColorValidator.normalizedHex(accentHexDraft) {
            accentHexDraft = normalized
            _ = store.updateAccentColorHex(normalized)
            accentHexInvalid = false
        }
    }

    private func restoreThemeDefaults() {
        store.updateAppearanceMode(.system)
        store.updateEditorFontFamily(.automatic)
        store.updateEditorFontSize(EditorFontSizeValidator.defaultSize)
        store.updateEditorFontAffectsPreview(true)
        store.updateUIFontFamily(.system)
        store.updateUIFontSize(UIFontSizeValidator.defaultSize)
        accentHexDraft = "#7C6DFF"
        _ = store.updateAccentColorHex(accentHexDraft)
        accentHexInvalid = false
    }

    private func restoreGeneralDefaults() {
        store.library.manifest.settings.defaultPrefix = ":"
        store.library.manifest.settings.expansionEnabled = true
        store.library.manifest.settings.richPasteEnabled = true
        store.restoreBuiltInSnippetDefaults()
    }

    private func restoreDefaultsForSelectedTab() {
        switch selectedTab {
        case .general:
            restoreGeneralDefaults()
        case .theme:
            restoreThemeDefaults()
        case .permissions, .sync, .channels, .ai, .packages:
            break
        }
    }

    private func normalizedDefaultPrefix(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? ":" : trimmed
    }

    private var packages: some View {
        PackagesSettingsPane(
            searchText: $packageSearchText,
            selectedPackageID: $selectedSettingsPackageID
        )
        .environmentObject(store)
    }

    private var packageFooterStatus: String {
        let count = store.library.manifest.packages.count
        let packageLabel = count == 1 ? "1 installed" : "\(count) installed"
        guard !store.packageImportStatus.isEmpty else {
            return "\(packageLabel) · checked just now"
        }

        return "\(packageLabel) · \(store.packageImportStatus)"
    }

    private var channels: some View {
        ChannelsSettingsPane(
            searchText: $channelSearchText,
            selectedChannelID: $selectedSettingsChannelID
        )
        .environmentObject(store)
    }

    private var channelFooterStatus: String {
        let channelCount = store.channelSummaries.count
        let snippetCount = store.channelSummaries.reduce(0) { $0 + $1.snippetCount }
        let channels = channelCount == 1 ? "1 channel" : "\(channelCount) channels"
        let snippets = snippetCount == 1 ? "1 snippet" : "\(snippetCount) snippets"
        return "\(channels) · \(snippets) · \(channelRefreshStatus)"
    }

    private var ai: some View {
        VStack(alignment: .leading, spacing: 28) {
            AIAssistanceHero(
                isEnabled: Binding(
                    get: { store.library.manifest.settings.aiAssistance.isEnabled },
                    set: { store.setAIAssistanceEnabled($0) }
                )
            )

            SettingsSection(title: "Provider") {
                VStack(alignment: .leading, spacing: 14) {
                    SettingsRow(label: "Provider") {
                        SettingsMenuPicker(
                            selection: Binding(
                                get: { normalizedAIProvider },
                                set: { store.updateAIProviderName($0) }
                            ),
                            values: aiProviderOptions,
                            label: \.self
                        )
                    }

                    if store.library.manifest.settings.aiAssistance.usesAppleFoundationModels {
                        SettingsRow(label: "Model") {
                            Text(AppleFoundationModelDraftingService.modelName)
                                .foregroundStyle(SettingsChrome.primaryText)
                        }
                        SettingsRow(label: "Availability") {
                            Text(store.aiProviderAvailabilityDescription)
                                .font(.caption)
                                .foregroundStyle(SettingsChrome.tertiaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        SettingsRow(label: "Model") {
                            SettingsTextField(
                                text: Binding(
                                    get: { store.library.manifest.settings.aiAssistance.modelName },
                                    set: { store.updateAIModelName($0) }
                                ),
                                placeholder: "gpt-4o",
                                width: 280
                            )
                        }

                        SettingsRow(label: "API Endpoint") {
                            SettingsTextField(
                                text: Binding(
                                    get: { store.library.manifest.settings.aiAssistance.endpointDescription },
                                    set: { store.updateAIEndpointDescription($0) }
                                ),
                                placeholder: "https://api.openai.com/v1",
                                width: 420,
                                monospaced: true
                            )
                        }

                        SettingsRow(label: "Credential reference") {
                            SettingsIconTextField(
                                systemImage: "key",
                                text: Binding(
                                    get: { store.library.manifest.settings.aiAssistance.apiKeyReference ?? "" },
                                    set: { store.updateAIKeyReference($0) }
                                ),
                                placeholder: "$OPENAI_API_KEY"
                            )
                        }

                        SettingsRow(label: "") {
                            Text("Janus stores only the reference, never the key itself. Resolved from your environment or Keychain at request time.")
                                .font(.caption)
                                .foregroundStyle(SettingsChrome.tertiaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            SettingsSection(title: "Connection") {
                AIConnectionStatusCard(
                    isConfigured: store.library.manifest.settings.aiAssistance.isConfigured
                ) {
                    store.aiDraftStatus = store.aiProviderAvailabilityDescription
                }
            }

            SettingsSection(title: "Review Boundary") {
                AIReviewBoundaryCard()
            }
        }
    }

    private var normalizedAIProvider: String {
        let provider = store.library.manifest.settings.aiAssistance.providerName
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return aiProviderOptions.contains(provider) ? provider : "Custom"
    }

    private var aiProviderOptions: [String] {
        [AIAssistanceSettings.appleFoundationModelsProviderName, "OpenAI", "Anthropic", "Local", "Custom"]
    }
}

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case permissions
    case sync
    case theme
    case channels
    case ai
    case packages

    var id: String { rawValue }

    var label: String {
        switch self {
        case .general: return "General"
        case .permissions: return "Permissions"
        case .sync: return "Sync"
        case .theme: return "Theme"
        case .channels: return "Channels"
        case .ai: return "AI"
        case .packages: return "Packages"
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .permissions: return "lock"
        case .sync: return "arrow.triangle.2.circlepath"
        case .theme: return "circle.lefthalf.filled"
        case .channels: return "rectangle"
        case .ai: return "sparkle"
        case .packages: return "cube"
        }
    }
}

private enum SettingsChrome {
    static let windowBackground = Color(red: 0.155, green: 0.155, blue: 0.185)
    static let contentBackground = Color(red: 0.105, green: 0.105, blue: 0.130)
    static let fieldBackground = Color(red: 0.205, green: 0.205, blue: 0.245)
    static let panelBackground = Color(red: 0.105, green: 0.105, blue: 0.130)
    static let selectedTabBackground = Color(red: 0.140, green: 0.215, blue: 0.355)
    static let divider = Color.white.opacity(0.10)
    static let border = Color.white.opacity(0.14)
    static let primaryText = Color.white.opacity(0.92)
    static let secondaryText = Color.white.opacity(0.62)
    static let tertiaryText = Color.white.opacity(0.38)
    static let accent = Color(red: 0.000, green: 0.478, blue: 1.000)
}

private struct SettingsTabButton: View {
    var tab: SettingsTab
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(height: 18)
                Text(tab.label)
                    .font(.caption2)
            }
            .foregroundStyle(isSelected ? SettingsChrome.accent : SettingsChrome.secondaryText)
            .frame(width: 62, height: 52)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(SettingsChrome.selectedTabBackground)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.label)
    }
}

private struct SettingsSection<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Text(title.uppercased())
                    .font(.caption.weight(.bold))
                    .tracking(1.8)
                    .foregroundStyle(SettingsChrome.secondaryText)
                Rectangle()
                    .fill(SettingsChrome.divider)
                    .frame(height: 1)
            }

            content
        }
    }
}

private struct SettingsRow<Content: View>: View {
    var label: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            Text(label)
                .font(.callout)
                .foregroundStyle(SettingsChrome.secondaryText)
                .frame(width: 132, alignment: .trailing)

            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct AppearanceOptionView: View {
    var mode: AppearanceMode
    var title: String
    var selection: AppearanceMode
    var action: () -> Void

    var isSelected: Bool {
        selection == mode
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                ThemePreviewCard(mode: mode, isSelected: isSelected)
                    .frame(width: 118, height: 78)

                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .stroke(isSelected ? SettingsChrome.accent : SettingsChrome.secondaryText, lineWidth: 1)
                            .frame(width: 14, height: 14)
                        if isSelected {
                            Circle()
                                .fill(SettingsChrome.accent)
                                .frame(width: 14, height: 14)
                            Image(systemName: "checkmark")
                                .font(.system(size: 7, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }

                    Text(title)
                        .font(.callout.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? SettingsChrome.primaryText : SettingsChrome.secondaryText)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

private struct ThemePreviewCard: View {
    var mode: AppearanceMode
    var isSelected: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7)
                .fill(baseFill)
            if mode == .system {
                GeometryReader { proxy in
                    Path { path in
                        path.move(to: CGPoint(x: proxy.size.width * 0.62, y: 0))
                        path.addLine(to: CGPoint(x: proxy.size.width, y: 0))
                        path.addLine(to: CGPoint(x: proxy.size.width, y: proxy.size.height))
                        path.addLine(to: CGPoint(x: proxy.size.width * 0.38, y: proxy.size.height))
                        path.closeSubpath()
                    }
                    .fill(Color.white.opacity(0.10))
                }
                .clipShape(RoundedRectangle(cornerRadius: 7))
            }

            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle()
                            .fill(dotColor)
                            .frame(width: 4, height: 4)
                    }
                }

                RoundedRectangle(cornerRadius: 2)
                    .fill(SettingsChrome.accent)
                    .frame(width: 58, height: 5)

                RoundedRectangle(cornerRadius: 2)
                    .fill(lineColor)
                    .frame(width: 84, height: 4)

                RoundedRectangle(cornerRadius: 2)
                    .fill(lineColor)
                    .frame(width: 70, height: 4)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .stroke(isSelected ? SettingsChrome.accent : SettingsChrome.border, lineWidth: isSelected ? 2 : 1)
        }
        .shadow(color: isSelected ? SettingsChrome.accent.opacity(0.35) : .clear, radius: 4)
    }

    private var baseFill: Color {
        mode == .light ? Color.white.opacity(0.94) : Color(red: 0.155, green: 0.155, blue: 0.185)
    }

    private var dotColor: Color {
        mode == .light ? Color.black.opacity(0.18) : Color.white.opacity(0.18)
    }

    private var lineColor: Color {
        mode == .light ? Color.black.opacity(0.18) : Color.white.opacity(0.20)
    }
}

private struct SettingsMenuPicker<Value: Hashable>: View {
    @Binding var selection: Value
    var values: [Value]
    var label: KeyPath<Value, String>

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(values, id: \.self) { value in
                Text(value[keyPath: label]).tag(value)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .frame(width: 212, height: 32)
        .background(SettingsChrome.fieldBackground, in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(SettingsChrome.border, lineWidth: 1)
        }
    }
}

private struct SettingsSizeStepper: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var label: String

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.callout)
                .foregroundStyle(SettingsChrome.primaryText)
                .frame(width: 66, height: 32)
                .background(SettingsChrome.fieldBackground, in: RoundedRectangle(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(SettingsChrome.border, lineWidth: 1)
                }

            Stepper("", value: $value, in: range, step: 1)
                .labelsHidden()
                .frame(width: 34)
        }
    }
}

private struct SettingsTextField: View {
    @Binding var text: String
    var placeholder: String
    var width: CGFloat
    var monospaced = false

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(monospaced ? .system(.callout, design: .monospaced) : .callout)
            .foregroundStyle(SettingsChrome.primaryText)
            .padding(.horizontal, 14)
            .frame(width: width, height: 32)
            .background(SettingsChrome.fieldBackground, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(SettingsChrome.border, lineWidth: 1)
            }
    }
}

private struct SettingsIconTextField: View {
    var systemImage: String
    @Binding var text: String
    var placeholder: String
    var width: CGFloat = 420

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(SettingsChrome.secondaryText)
                .frame(width: 14)

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(SettingsChrome.primaryText)
        }
        .padding(.horizontal, 14)
        .frame(width: width, height: 32)
        .background(SettingsChrome.fieldBackground, in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(SettingsChrome.border, lineWidth: 1)
        }
    }
}

private struct GeneralToggleCard: View {
    var title: String
    var description: String
    var systemImage: String?
    @Binding var isOn: Bool
    var showsIcon = true
    var compact = false

    var body: some View {
        HStack(spacing: 16) {
            if showsIcon, let systemImage {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(SettingsChrome.selectedTabBackground)
                        .frame(width: 44, height: 44)
                    Image(systemName: systemImage)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(SettingsChrome.accent)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(SettingsChrome.primaryText)
                Text(description)
                    .font(.callout)
                    .foregroundStyle(SettingsChrome.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 16)

            Toggle("", isOn: $isOn)
                .toggleStyle(.switch)
                .tint(SettingsChrome.accent)
                .labelsHidden()
        }
        .padding(compact ? 16 : 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsChrome.fieldBackground, in: RoundedRectangle(cornerRadius: compact ? 10 : 12))
        .overlay {
            RoundedRectangle(cornerRadius: compact ? 10 : 12)
                .stroke(SettingsChrome.border, lineWidth: 1)
        }
    }
}

private struct AIAssistanceHero: View {
    @Binding var isEnabled: Bool

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(SettingsChrome.selectedTabBackground)
                    .frame(width: 44, height: 44)
                Image(systemName: "sparkle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(SettingsChrome.accent)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("AI-assisted drafting")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(SettingsChrome.primaryText)
                Text("Generate draft expansions you can review and edit. Off by default - your existing snippets never change.")
                    .font(.callout)
                    .foregroundStyle(SettingsChrome.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            Toggle("", isOn: $isEnabled)
                .toggleStyle(.switch)
                .tint(SettingsChrome.accent)
                .labelsHidden()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsChrome.fieldBackground, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(SettingsChrome.border, lineWidth: 1)
        }
    }
}

private struct AIConnectionStatusCard: View {
    var isConfigured: Bool
    var test: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(SettingsChrome.accent.opacity(0.22))
                    .frame(width: 34, height: 34)
                Image(systemName: isConfigured ? "checkmark" : "exclamationmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(isConfigured ? SettingsChrome.accent : .orange)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(isConfigured ? "Ready" : "Incomplete")
                    .font(.callout.weight(.bold))
                    .foregroundStyle(isConfigured ? SettingsChrome.accent : .orange)
                Text(isConfigured ? "Configuration looks complete. Run a test to confirm the connection." : "Provider, model, endpoint, and credential reference are required.")
                    .font(.caption)
                    .foregroundStyle(SettingsChrome.secondaryText)
            }

            Spacer()

            Button("Test Connection", action: test)
                .buttonStyle(.bordered)
                .disabled(!isConfigured)
        }
        .padding(16)
        .background(SettingsChrome.selectedTabBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(SettingsChrome.accent.opacity(0.55), lineWidth: 1)
        }
    }
}

private struct AIReviewBoundaryCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "shield")
                    .foregroundStyle(SettingsChrome.accent)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 6) {
                    Text("AI output always passes through you")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(SettingsChrome.primaryText)
                    Text("AI drafts are user-invoked, stored separately from your snippets, and require review before saving or inserting. Nothing is expanded automatically.")
                        .font(.callout)
                        .foregroundStyle(SettingsChrome.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Rectangle()
                .fill(SettingsChrome.divider)
                .frame(height: 1)

            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    Circle()
                        .fill(Color.green.opacity(0.22))
                        .frame(width: 18, height: 18)
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.green)
                }

                Text("Deterministic expansion, template rendering, and trigger matching never depend on AI - they keep working exactly the same with AI off.")
                    .font(.callout)
                    .foregroundStyle(SettingsChrome.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsChrome.selectedTabBackground.opacity(0.62), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(SettingsChrome.border, lineWidth: 1)
        }
    }
}

private struct SyncStatusCard: View {
    var state: GitHubSyncState
    var status: String
    var isPreviewing: Bool
    var canApplyReviewed: Bool
    var preview: () -> Void
    var applyReviewed: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                Circle()
                    .fill(statusColor.opacity(0.20))
                    .frame(width: 34, height: 34)
                Image(systemName: statusIcon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(statusColor)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(statusTitle)
                    .font(.callout.weight(.bold))
                    .foregroundStyle(statusColor)
                Text(statusMessage)
                    .font(.callout)
                    .foregroundStyle(SettingsChrome.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 16)

            VStack(spacing: 10) {
                Button {
                    preview()
                } label: {
                    Label(isPreviewing ? "Building Preview" : "Preview Sync", systemImage: "eye")
                        .frame(width: 150)
                }
                .buttonStyle(.borderedProminent)
                .tint(SettingsChrome.accent)
                .disabled(isPreviewing)

                Button {
                    applyReviewed()
                } label: {
                    Label("Apply Reviewed", systemImage: "checkmark")
                        .frame(width: 150)
                }
                .buttonStyle(.bordered)
                .disabled(!canApplyReviewed)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(statusColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(statusColor.opacity(0.55), lineWidth: 1)
        }
    }

    private var statusTitle: String {
        switch state {
        case .notConfigured:
            return "Not configured"
        case .checking:
            return "Checking sync"
        case .syncing:
            return "Syncing"
        case .synced:
            return "Synced"
        case .unsynced:
            return "Unsynced changes"
        case .error:
            return "Sync needs attention"
        }
    }

    private var statusMessage: String {
        switch state {
        case .notConfigured:
            return "Add a remote URL and branch before previewing sync."
        case .checking:
            return "Janus is checking the remote and building a sync preview."
        case .syncing:
            return "Janus is pushing and pulling reviewed changes."
        case .synced:
            return "Your local library matches the configured GitHub repository."
        case .unsynced:
            return "You have local edits that aren't on the remote yet. Preview to review before applying."
        case .error:
            return status
        }
    }

    private var statusIcon: String {
        switch state {
        case .synced:
            return "checkmark"
        case .notConfigured, .error:
            return "exclamationmark"
        case .checking, .syncing, .unsynced:
            return "arrow.triangle.2.circlepath"
        }
    }

    private var statusColor: Color {
        switch state {
        case .synced:
            return .green
        case .checking, .syncing:
            return SettingsChrome.accent
        case .unsynced:
            return .orange
        case .error:
            return .red
        case .notConfigured:
            return SettingsChrome.secondaryText
        }
    }
}

private struct SyncPreviewSummaryCard: View {
    var preview: GitHubSyncPreview

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: preview.hasBlockingConflicts ? "exclamationmark.triangle" : "checkmark.shield")
                    .foregroundStyle(preview.hasBlockingConflicts ? .orange : SettingsChrome.accent)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 3) {
                    Text(preview.hasBlockingConflicts ? "Conflicts need resolution" : "Preview ready")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(SettingsChrome.primaryText)
                    Text("Review the planned uploads, downloads, conflicts, and trust changes before applying.")
                        .font(.caption)
                        .foregroundStyle(SettingsChrome.secondaryText)
                }
            }

            HStack(spacing: 12) {
                syncPreviewStat("Uploads", preview.uploadCount)
                syncPreviewStat("Downloads", preview.downloadCount)
                syncPreviewStat("Conflicts", preview.conflictCount)
                syncPreviewStat("Review", preview.reviewRequiredCount)
            }
        }
        .padding(16)
        .background(SettingsChrome.fieldBackground, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(SettingsChrome.border, lineWidth: 1)
        }
    }

    private func syncPreviewStat(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.caption2.weight(.bold))
                .tracking(1.0)
                .foregroundStyle(SettingsChrome.tertiaryText)
            Text("\(value)")
                .font(.callout.weight(.semibold))
                .foregroundStyle(SettingsChrome.primaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DirectSyncCard: View {
    var syncNow: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Direct Sync")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(SettingsChrome.primaryText)
                Text("Push and pull in one step - for recovery and existing workflows. Preview first when remote changes are expected.")
                    .font(.callout)
                    .foregroundStyle(SettingsChrome.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            Button {
                syncNow()
            } label: {
                Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.bordered)
        }
        .padding(16)
        .background(SettingsChrome.fieldBackground, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(SettingsChrome.border, lineWidth: 1)
        }
    }
}

private struct SyncSetupStep<Content: View>: View {
    var number: Int
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .foregroundStyle(SettingsChrome.accent)
                .frame(width: 22, height: 22)
                .background(SettingsChrome.selectedTabBackground, in: Circle())

            HStack(alignment: .firstTextBaseline, spacing: 0) {
                content()
            }
            .font(.callout)
            .foregroundStyle(SettingsChrome.primaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SyncWarningBanner: View {
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .frame(width: 20)

            Text("Never put tokens in the remote URL. Use SSH, Git Credential Manager, or the macOS Git credential helper instead.")
                .font(.callout)
                .foregroundStyle(SettingsChrome.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.orange.opacity(0.55), lineWidth: 1)
        }
    }
}

private struct SettingsPreviewPanel<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 6) {
            content
        }
        .padding(.horizontal, 16)
        .padding(.top, 28)
        .padding(.bottom, 16)
        .frame(minHeight: 74)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsChrome.panelBackground, in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .topLeading) {
            Text(title.uppercased())
                .font(.caption2.weight(.bold))
                .tracking(1.6)
                .foregroundStyle(SettingsChrome.tertiaryText)
                .padding(.leading, 16)
                .padding(.top, 12)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(SettingsChrome.border, lineWidth: 1)
        }
    }
}

private struct AccentSwatchButton: View {
    var hex: String
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 24, height: 24)
                .overlay {
                    Circle()
                        .stroke(isSelected ? SettingsChrome.accent : Color.clear, lineWidth: 2)
                        .frame(width: 31, height: 31)
                }
                .overlay {
                    Circle()
                        .stroke(isSelected ? SettingsChrome.contentBackground : Color.clear, lineWidth: 1)
                        .frame(width: 24, height: 24)
                }
        }
        .buttonStyle(.plain)
        .help(hex)
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}

private struct ChannelsSettingsPane: View {
    @EnvironmentObject private var store: JanusStore
    @Binding var searchText: String
    @Binding var selectedChannelID: UUID?

    var body: some View {
        VStack(spacing: 0) {
            channelsToolbar

            Rectangle()
                .fill(SettingsChrome.divider)
                .frame(height: 1)

            channelInfoBanner

            HStack(spacing: 0) {
                channelList
                    .frame(width: 256)

                Rectangle()
                    .fill(SettingsChrome.divider)
                    .frame(width: 1)

                ChannelDetailPanel(summary: selectedSummary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(SettingsChrome.contentBackground)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SettingsChrome.contentBackground)
        .onAppear(perform: ensureSelection)
        .onChange(of: store.channelSummaries.map(\.id)) { _, _ in
            ensureSelection()
        }
        .onChange(of: searchText) { _, _ in
            ensureSelection()
        }
    }

    private var channelsToolbar: some View {
        HStack(spacing: 14) {
            Text("Channels")
                .font(.headline.weight(.semibold))
                .foregroundStyle(SettingsChrome.primaryText)

            Text(channelCountLabel)
                .font(.callout)
                .foregroundStyle(SettingsChrome.tertiaryText)

            Spacer()

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(SettingsChrome.tertiaryText)
                TextField("Search channels", text: $searchText)
                    .textFieldStyle(.plain)
                    .foregroundStyle(SettingsChrome.primaryText)
            }
            .padding(.horizontal, 10)
            .frame(width: 172, height: 30)
            .background(SettingsChrome.fieldBackground, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(SettingsChrome.border, lineWidth: 1)
            }

            Button {
                store.addTeamChannelSubscription()
                selectedChannelID = store.selectedChannelID
            } label: {
                Label("Subscribe", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .tint(SettingsChrome.accent)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .background(SettingsChrome.contentBackground)
    }

    private var channelInfoBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(SettingsChrome.accent)

            Text("Team channels are read-only subscriptions. Your Personal snippets stay separate from shared channel updates.")
                .font(.caption)
                .foregroundStyle(SettingsChrome.secondaryText)
                .lineLimit(1)

            Spacer()
        }
        .padding(.horizontal, 22)
        .frame(height: 34)
        .background(SettingsChrome.selectedTabBackground.opacity(0.72))
    }

    private var channelList: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(filteredSummaries) { summary in
                    ChannelSidebarRow(
                        summary: summary,
                        pendingReviewCount: store.pendingReviewCount(for: summary.channel.id),
                        isSelected: selectedSummary?.id == summary.id
                    ) {
                        selectedChannelID = summary.id
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    private var selectedSummary: LibraryChannelSummary? {
        if let selectedChannelID,
           let summary = filteredSummaries.first(where: { $0.id == selectedChannelID }) {
            return summary
        }

        return filteredSummaries.first
    }

    private var filteredSummaries: [LibraryChannelSummary] {
        let summaries = store.channelSummaries
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return summaries }

        return summaries.filter { summary in
            summary.channel.name.localizedCaseInsensitiveContains(query)
                || summary.channel.kind.label.localizedCaseInsensitiveContains(query)
                || summary.channel.owner?.name.localizedCaseInsensitiveContains(query) == true
                || summary.channel.provenanceNote?.localizedCaseInsensitiveContains(query) == true
        }
    }

    private var channelCountLabel: String {
        let count = store.channelSummaries.count
        return count == 1 ? "1 channel" : "\(count) channels"
    }

    private func ensureSelection() {
        guard selectedChannelID == nil || selectedSummary == nil else { return }
        selectedChannelID = filteredSummaries.first?.id
    }
}

private struct ChannelSidebarRow: View {
    var summary: LibraryChannelSummary
    var pendingReviewCount: Int
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isSelected ? Color.white.opacity(0.18) : SettingsChrome.fieldBackground)
                        .frame(width: 32, height: 32)
                    Image(systemName: summary.channel.kind.sidebarSystemImage)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(isSelected ? .white : SettingsChrome.secondaryText)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(summary.channel.name)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(isSelected ? Color.white : SettingsChrome.primaryText)
                            .lineLimit(1)

                        Circle()
                            .fill(statusDotColor)
                            .frame(width: 7, height: 7)
                    }

                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(isSelected ? Color.white.opacity(0.72) : SettingsChrome.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if pendingReviewCount > 0 {
                    Text("\(pendingReviewCount)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(isSelected ? .white : .orange)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background((isSelected ? Color.white.opacity(0.18) : Color.orange.opacity(0.22)), in: Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? SettingsChrome.accent : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private var subtitle: String {
        let snippets = summary.snippetCount == 1 ? "1 snippet" : "\(summary.snippetCount) snippets"
        return "\(summary.channel.kind.label) · \(snippets)"
    }

    private var statusDotColor: Color {
        if summary.reviewRequiredCount > 0 || pendingReviewCount > 0 {
            return .orange
        }

        switch summary.channel.kind {
        case .personal:
            return .orange
        case .team:
            return SettingsChrome.secondaryText
        case .package:
            return SettingsChrome.tertiaryText
        }
    }
}

private struct ChannelDetailPanel: View {
    @EnvironmentObject private var store: JanusStore
    var summary: LibraryChannelSummary?

    var body: some View {
        Group {
            if let summary {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        channelHero(summary)

                        Text(channelDescription(for: summary))
                            .font(.body)
                            .foregroundStyle(SettingsChrome.primaryText)

                        ChannelAccessBanner(summary: summary)

                        SettingsSection(title: "Details") {
                            VStack(alignment: .leading, spacing: 10) {
                                PackageDetailLine(label: "Trust policy", value: summary.channel.trustPolicy.label)
                                PackageDetailLine(label: "Edit rights", value: summary.channel.editRights.label)
                                PackageDetailLine(label: "Update policy", value: summary.channel.updatePolicy.label)
                                PackageDetailLine(label: "Snippets", value: "\(summary.snippetCount)")
                                PackageDetailLine(label: "Review required", value: "\(summary.reviewRequiredCount)", valueColor: summary.reviewRequiredCount > 0 ? .orange : SettingsChrome.primaryText)
                                PackageDetailLine(label: "Pending reviews", value: "\(store.pendingReviewCount(for: summary.channel.id))")
                            }
                        }

                        Rectangle()
                            .fill(SettingsChrome.divider)
                            .frame(height: 1)

                        channelActions(summary)
                    }
                    .padding(.horizontal, 30)
                    .padding(.vertical, 24)
                }
            } else {
                ContentUnavailableView("No Channel Selected", systemImage: "rectangle.stack")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(SettingsChrome.contentBackground)
    }

    private func channelHero(_ summary: LibraryChannelSummary) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(SettingsChrome.selectedTabBackground)
                    .frame(width: 46, height: 46)
                Image(systemName: summary.channel.kind.sidebarSystemImage)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(SettingsChrome.accent)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text(summary.channel.name)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(SettingsChrome.primaryText)
                        .lineLimit(1)

                    Text(summary.channel.kind.label)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(SettingsChrome.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(SettingsChrome.fieldBackground, in: Capsule())
                }

                Text(channelSourceLine(for: summary.channel))
                    .font(.callout)
                    .foregroundStyle(SettingsChrome.secondaryText)
            }

            Spacer()

            Label(summary.channel.editRights.label, systemImage: summary.channel.editRights == .readWrite ? "pencil" : "lock")
                .font(.caption.weight(.bold))
                .foregroundStyle(summary.channel.editRights == .readWrite ? .green : SettingsChrome.secondaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background((summary.channel.editRights == .readWrite ? Color.green : SettingsChrome.fieldBackground).opacity(0.22), in: Capsule())
        }
    }

    private func channelActions(_ summary: LibraryChannelSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    store.selectChannel(summary.channel.id)
                } label: {
                    Label(reviewButtonTitle(for: summary), systemImage: "checkmark")
                }
                .buttonStyle(.borderedProminent)
                .tint(SettingsChrome.accent)
                .disabled(summary.reviewRequiredCount == 0 && store.pendingReviewCount(for: summary.channel.id) == 0)

                Button {} label: {
                    Label("Export...", systemImage: "arrow.down.to.line")
                }
                .buttonStyle(.bordered)
                .disabled(true)
            }

            HStack {
                Spacer()

                if summary.channel.kind == .personal {
                    Text("Local channel · can't be removed")
                        .font(.caption)
                        .foregroundStyle(SettingsChrome.tertiaryText)
                } else {
                    Button(role: .destructive) {
                        store.unsubscribeChannel(summary.channel.id)
                    } label: {
                        Label("Unsubscribe", systemImage: "minus.circle")
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                }
            }
        }
    }

    private func reviewButtonTitle(for summary: LibraryChannelSummary) -> String {
        let count = max(summary.reviewRequiredCount, store.pendingReviewCount(for: summary.channel.id))
        let noun = count == 1 ? "snippet" : "snippets"
        return count > 0 ? "Review \(count) \(noun)" : "No reviews"
    }

    private func channelDescription(for summary: LibraryChannelSummary) -> String {
        if let provenance = summary.channel.provenanceNote, !provenance.isEmpty {
            return provenance
        }

        switch summary.channel.kind {
        case .personal:
            return "Local snippets owned by this Mac."
        case .team:
            return "Shared snippets subscribed from your team."
        case .package:
            return "Snippets installed from an imported package."
        }
    }

    private func channelSourceLine(for channel: LibraryChannel) -> String {
        switch channel.kind {
        case .personal:
            return "Local · This Mac"
        case .team:
            return "Team · \(channel.owner?.name ?? "Shared")"
        case .package:
            return "Package · \(channel.owner?.name ?? "Imported")"
        }
    }
}

private struct ChannelAccessBanner: View {
    var summary: LibraryChannelSummary

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: summary.channel.kind == .personal ? "pencil" : "checkmark.shield")
                .foregroundStyle(iconColor)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(SettingsChrome.primaryText)

                Text(message)
                    .font(.callout)
                    .foregroundStyle(SettingsChrome.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(backgroundColor, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(borderColor, lineWidth: 1)
        }
    }

    private var title: String {
        switch summary.channel.kind {
        case .personal:
            return "You own this channel"
        case .team:
            return "Read-only team subscription"
        case .package:
            return summary.reviewRequiredCount > 0 ? "Review required before use" : "Package channel is subscribed"
        }
    }

    private var message: String {
        switch summary.channel.kind {
        case .personal:
            return "Full read/write access. Snippets here live on this Mac and only leave it if you turn on Sync."
        case .team:
            return "Team channel snippets are kept separate from your Personal snippets and cannot be edited in this build."
        case .package:
            return summary.reviewRequiredCount > 0
                ? "Imported snippets stay review-required until you explicitly trust them."
                : "This package channel follows its package update and trust policy."
        }
    }

    private var iconColor: Color {
        summary.reviewRequiredCount > 0 ? .orange : .green
    }

    private var backgroundColor: Color {
        summary.reviewRequiredCount > 0
            ? Color.orange.opacity(0.16)
            : Color.green.opacity(0.14)
    }

    private var borderColor: Color {
        summary.reviewRequiredCount > 0
            ? Color.orange.opacity(0.50)
            : Color.green.opacity(0.45)
    }
}

private extension LibraryChannelKind {
    var sidebarSystemImage: String {
        switch self {
        case .personal:
            return "person"
        case .team:
            return "person.2"
        case .package:
            return "shippingbox"
        }
    }
}

private struct PackagesSettingsPane: View {
    @EnvironmentObject private var store: JanusStore
    @Binding var searchText: String
    @Binding var selectedPackageID: UUID?

    var body: some View {
        VStack(spacing: 0) {
            packagesToolbar

            Rectangle()
                .fill(SettingsChrome.divider)
                .frame(height: 1)

            if store.library.manifest.packages.isEmpty {
                ContentUnavailableView(
                    "No Packages",
                    systemImage: "shippingbox",
                    description: Text("Import an Espanso package to manage trust and updates here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(SettingsChrome.contentBackground)
            } else {
                HStack(spacing: 0) {
                    packageList
                        .frame(width: 248)

                    Rectangle()
                        .fill(SettingsChrome.divider)
                        .frame(width: 1)

                    PackageDetailPanel(package: selectedPackage)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(SettingsChrome.contentBackground)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SettingsChrome.contentBackground)
        .onAppear(perform: ensureSelection)
        .onChange(of: store.library.manifest.packages.map(\.id)) { _, _ in
            ensureSelection()
        }
        .onChange(of: searchText) { _, _ in
            ensureSelection()
        }
    }

    private var packagesToolbar: some View {
        HStack(spacing: 16) {
            Text("Installed Packages")
                .font(.headline.weight(.semibold))
                .foregroundStyle(SettingsChrome.primaryText)

            Text(packageCountLabel)
                .font(.callout)
                .foregroundStyle(SettingsChrome.tertiaryText)

            Spacer()

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(SettingsChrome.tertiaryText)
                TextField("Search packages", text: $searchText)
                    .textFieldStyle(.plain)
                    .foregroundStyle(SettingsChrome.primaryText)
            }
            .padding(.horizontal, 10)
            .frame(width: 180, height: 30)
            .background(SettingsChrome.fieldBackground, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(SettingsChrome.border, lineWidth: 1)
            }

            Toggle("Require trust", isOn: Binding(
                get: { store.library.manifest.settings.packageActionsRequireTrust },
                set: { store.library.manifest.settings.packageActionsRequireTrust = $0 }
            ))
            .toggleStyle(.switch)
            .tint(SettingsChrome.accent)
            .foregroundStyle(SettingsChrome.primaryText)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .background(SettingsChrome.contentBackground)
    }

    private var packageList: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(filteredPackages) { package in
                    PackageSidebarRow(
                        package: package,
                        snippetCount: snippetCount(for: package),
                        isSelected: selectedPackage?.id == package.id
                    ) {
                        selectedPackageID = package.id
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 18)
        }
    }

    private var selectedPackage: PackageRecord? {
        if let selectedPackageID,
           let package = filteredPackages.first(where: { $0.id == selectedPackageID }) {
            return package
        }

        return filteredPackages.first
    }

    private var filteredPackages: [PackageRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let packages = store.library.manifest.packages.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }

        guard !query.isEmpty else { return packages }

        return packages.filter { package in
            package.title.localizedCaseInsensitiveContains(query)
                || package.name.localizedCaseInsensitiveContains(query)
                || package.version?.localizedCaseInsensitiveContains(query) == true
                || package.author?.localizedCaseInsensitiveContains(query) == true
                || package.packageDescription.localizedCaseInsensitiveContains(query)
        }
    }

    private var packageCountLabel: String {
        let count = store.library.manifest.packages.count
        return count == 1 ? "1 package" : "\(count) packages"
    }

    private func snippetCount(for package: PackageRecord) -> Int {
        store.library.snippets.filter { $0.packageProvenance?.packageID == package.id }.count
    }

    private func ensureSelection() {
        guard selectedPackageID == nil || selectedPackage == nil else { return }
        selectedPackageID = filteredPackages.first?.id
    }
}

private struct PackageSidebarRow: View {
    var package: PackageRecord
    var snippetCount: Int
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isSelected ? Color.white.opacity(0.18) : SettingsChrome.fieldBackground)
                        .frame(width: 32, height: 32)
                    Image(systemName: "shippingbox")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(isSelected ? .white : SettingsChrome.secondaryText)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(package.title)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(isSelected ? Color.white : SettingsChrome.primaryText)
                            .lineLimit(1)

                        if package.trust != .trusted {
                            Circle()
                                .fill(.orange)
                                .frame(width: 7, height: 7)
                        }
                    }

                    Text(packageSubtitle)
                        .font(.caption)
                        .foregroundStyle(isSelected ? Color.white.opacity(0.72) : SettingsChrome.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? SettingsChrome.accent : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private var packageSubtitle: String {
        let snippets = snippetCount == 1 ? "1 snippet" : "\(snippetCount) snippets"
        if let version = package.version, !version.isEmpty {
            return "\(version) · \(snippets)"
        }
        return snippets
    }
}

private struct PackageDetailPanel: View {
    @EnvironmentObject private var store: JanusStore
    var package: PackageRecord?

    var body: some View {
        Group {
            if let package {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        packageHero(package)

                        if package.trust != .trusted || !package.warnings.isEmpty {
                            PackageReviewBanner(package: package)
                        }

                        Text(package.packageDescription.isEmpty ? "No package description available." : package.packageDescription)
                            .font(.body)
                            .foregroundStyle(SettingsChrome.primaryText)

                        SettingsSection(title: "Details") {
                            VStack(alignment: .leading, spacing: 10) {
                                PackageDetailLine(label: "Source", value: sourceLabel(for: package))
                                PackageDetailLine(label: "Channel", value: packageChannel(for: package)?.name ?? "None")
                                PackageDetailLine(label: "Update policy", value: updatePolicyLabel(for: package))
                                PackageDetailLine(label: "Snippets", value: "\(snippetCount(for: package))")
                                PackageDetailLine(label: "Pending reviews", value: "\(store.pendingReviewCount(for: package))")
                                PackageDetailLine(label: "Rollback snapshots", value: "\(store.rollbackSnapshotCount(for: package.id))")
                            }
                        }

                        Rectangle()
                            .fill(SettingsChrome.divider)
                            .frame(height: 1)

                        packageActions(package)
                    }
                    .padding(.horizontal, 30)
                    .padding(.vertical, 24)
                }
            } else {
                ContentUnavailableView("No Package Selected", systemImage: "shippingbox")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(SettingsChrome.contentBackground)
    }

    private func packageHero(_ package: PackageRecord) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(SettingsChrome.selectedTabBackground)
                    .frame(width: 46, height: 46)
                Image(systemName: "shippingbox")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(SettingsChrome.accent)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    Text(package.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(SettingsChrome.primaryText)
                        .lineLimit(1)

                    if let version = package.version {
                        Text(version)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(SettingsChrome.secondaryText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(SettingsChrome.fieldBackground, in: Capsule())
                    }
                }

                Text(package.name)
                    .font(.callout)
                    .foregroundStyle(SettingsChrome.secondaryText)

                if let author = package.author {
                    Text("by \(author)")
                        .font(.caption)
                        .foregroundStyle(SettingsChrome.secondaryText)
                }
            }

            Spacer()

            if package.trust != .trusted {
                Label("Review required", systemImage: "circle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.orange)
                    .labelStyle(.titleAndIcon)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.20), in: Capsule())
            }
        }
    }

    private func packageActions(_ package: PackageRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    store.previewPackageUpdate(package)
                } label: {
                    Label("Update", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderedProminent)
                .tint(SettingsChrome.accent)
                .disabled(package.isPinned)

                Button {
                    store.setPackagePinned(package.id, isPinned: !package.isPinned)
                } label: {
                    Label(package.isPinned ? "Unpin" : "Pin Version", systemImage: package.isPinned ? "pin.slash" : "pin")
                }
                .buttonStyle(.bordered)

                Button {
                    store.rollbackPackage(package.id)
                } label: {
                    Label("Restore Snapshot", systemImage: "clock.arrow.circlepath")
                }
                .buttonStyle(.bordered)
                .disabled(store.packageRollbackSnapshot(for: package.id) == nil)
            }

            HStack {
                Spacer()
                Button(role: .destructive) {
                    store.uninstallPackage(package.id)
                } label: {
                    Label("Uninstall", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .tint(.red)
            }
        }
    }

    private func snippetCount(for package: PackageRecord) -> Int {
        store.library.snippets.filter { $0.packageProvenance?.packageID == package.id }.count
    }

    private func packageChannel(for package: PackageRecord) -> LibraryChannel? {
        guard let channelID = package.channelID else { return nil }
        return store.library.manifest.channels.first { $0.id == channelID }
    }

    private func updatePolicyLabel(for package: PackageRecord) -> String {
        if package.isPinned {
            return "Pinned"
        }

        return packageChannel(for: package)?.updatePolicy.label ?? "Manual"
    }

    private func sourceLabel(for package: PackageRecord) -> String {
        switch package.source {
        case let .espansoHub(name):
            return "Espanso Hub: \(name)"
        case let .git(url):
            return "Git: \(url)"
        case let .local(path):
            return "Local: \(path)"
        }
    }
}

private struct PackageReviewBanner: View {
    @EnvironmentObject private var store: JanusStore
    var package: PackageRecord

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "checkmark.shield")
                .foregroundStyle(.orange)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 3) {
                Text("Review required before actions run")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(SettingsChrome.primaryText)
                Text("This package can expand text, but shell or dynamic actions are blocked until you trust it.")
                    .font(.caption)
                    .foregroundStyle(SettingsChrome.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            Button("Trust Package") {
                store.trustPackage(package.id)
            }
            .buttonStyle(.borderedProminent)
            .tint(SettingsChrome.accent)
            .disabled(package.trust == .trusted)
        }
        .padding(16)
        .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .stroke(Color.orange.opacity(0.55), lineWidth: 1)
        }
    }
}

private struct PackageDetailLine: View {
    var label: String
    var value: String
    var valueColor: Color = SettingsChrome.primaryText

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            Text(label)
                .font(.callout)
                .foregroundStyle(SettingsChrome.secondaryText)
                .frame(width: 132, alignment: .trailing)

            Text(value)
                .font(.callout)
                .foregroundStyle(valueColor)
                .textSelection(.enabled)
        }
    }
}

private struct SyncTimelineSection: View {
    var events: [GitHubSyncTimelineEvent]

    var body: some View {
        Section("Sync Timeline") {
            ForEach(events) { event in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: icon(for: event.status))
                        .foregroundStyle(color(for: event.status))
                        .frame(width: 18)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(label(for: event.phase))
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(event.occurredAt, style: .time)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Text(event.message)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if let command = event.command {
                            Text(command)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(.vertical, 3)
            }
        }
    }

    private func label(for phase: GitHubSyncTimelinePhase) -> String {
        switch phase {
        case .repositoryPrepared:
            return "Repository"
        case .remoteConfigured:
            return "Remote"
        case .remoteFetched:
            return "Fetch"
        case .previewBuilt:
            return "Preview"
        case .mergedLibrary:
            return "Merge"
        case .libraryWritten:
            return "Write"
        case .committed:
            return "Commit"
        case .pushed:
            return "Push"
        }
    }

    private func icon(for status: GitHubSyncTimelineStatus) -> String {
        switch status {
        case .started:
            return "circle"
        case .succeeded:
            return "checkmark.circle.fill"
        case .skipped:
            return "minus.circle"
        case .failed:
            return "xmark.circle.fill"
        }
    }

    private func color(for status: GitHubSyncTimelineStatus) -> Color {
        switch status {
        case .started:
            return .blue
        case .succeeded:
            return .green
        case .skipped:
            return .secondary
        case .failed:
            return .red
        }
    }
}

private struct SyncPreviewSection: View {
    @EnvironmentObject private var store: JanusStore
    var preview: GitHubSyncPreview

    var body: some View {
        Section("Sync Preview") {
            LabeledContent("Branch", value: preview.branch)
            LabeledContent("Local snippets", value: "\(preview.localSnippetCount)")
            LabeledContent("Remote snippets", value: "\(preview.remoteSnippetCount)")
            LabeledContent("Uploads", value: "\(preview.uploadCount)")
            LabeledContent("Downloads", value: "\(preview.downloadCount)")
            LabeledContent("Conflicts", value: "\(preview.conflictCount)")
            LabeledContent("Review required", value: "\(preview.reviewRequiredCount)")

            if preview.hasRemoteTrustChanges {
                Label("Remote action, package, trust, regex, or app-scope changes will remain review-required after sync.", systemImage: "checkmark.shield")
                    .foregroundStyle(.orange)
            }

            if preview.hasBlockingConflicts {
                Label("Conflicting snippets need explicit resolution before reviewed sync can apply.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }

            ForEach(preview.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }

            if preview.changes.isEmpty {
                ContentUnavailableView("No Changes", systemImage: "checkmark.circle", description: Text("Local and remote libraries already match."))
            } else {
                ForEach(preview.changes.filter { $0.kind != .unchanged }) { change in
                    SyncPreviewChangeRow(change: change)
                        .environmentObject(store)
                }
            }
        }
    }
}

private struct SyncPreviewChangeRow: View {
    @EnvironmentObject private var store: JanusStore
    var change: GitHubSyncSnippetChange

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Label(kindLabel, systemImage: kindIcon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(kindColor)

                Spacer()

                if change.requiresReview {
                    Label("Review", systemImage: "checkmark.shield")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }

            Text(change.title)
                .font(.headline)

            HStack(spacing: 12) {
                if let localTitle = change.localTitle {
                    Text("Local: \(localTitle)")
                }
                if let remoteTitle = change.remoteTitle {
                    Text("Remote: \(remoteTitle)")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if !triggerSummary.isEmpty {
                Text(triggerSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !change.reviewReasons.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(change.reviewReasons, id: \.self) { reason in
                        Text(reason)
                    }
                }
                .font(.caption)
                .foregroundStyle(.orange)
            }

            if change.kind == .conflict {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Resolve conflict")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ViewThatFits(in: .horizontal) {
                        resolutionButtons
                        VStack(alignment: .leading, spacing: 6) {
                            resolutionButtons
                        }
                    }
                }
            }
        }
        .padding(.vertical, 5)
    }

    private var resolutionButtons: some View {
        HStack(spacing: 6) {
            Button("Keep Local") {
                store.resolveGitHubSyncConflict(snippetID: change.snippetID, choice: .keepLocal)
            }
            Button("Accept Remote") {
                store.resolveGitHubSyncConflict(snippetID: change.snippetID, choice: .acceptRemoteReviewRequired)
            }
            Button("Duplicate Remote") {
                store.resolveGitHubSyncConflict(snippetID: change.snippetID, choice: .duplicateRemote)
            }
            Button("Rename Local") {
                store.resolveGitHubSyncConflict(snippetID: change.snippetID, choice: .renameLocalTrigger)
            }
            Button(role: .destructive) {
                store.resolveGitHubSyncConflict(snippetID: change.snippetID, choice: .disableLocal)
            } label: {
                Text("Disable Local")
            }
            Button("Merge Bodies") {
                store.resolveGitHubSyncConflict(snippetID: change.snippetID, choice: .manualMerge)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private var kindLabel: String {
        switch change.kind {
        case .uploadLocal:
            return "Upload local"
        case .downloadRemote:
            return "Download remote"
        case .unchanged:
            return "Unchanged"
        case .conflict:
            return "Conflict"
        }
    }

    private var kindIcon: String {
        switch change.kind {
        case .uploadLocal:
            return "arrow.up.circle"
        case .downloadRemote:
            return "arrow.down.circle"
        case .unchanged:
            return "checkmark.circle"
        case .conflict:
            return "exclamationmark.triangle"
        }
    }

    private var kindColor: Color {
        switch change.kind {
        case .uploadLocal:
            return .blue
        case .downloadRemote:
            return .green
        case .unchanged:
            return .secondary
        case .conflict:
            return .red
        }
    }

    private var triggerSummary: String {
        let local = change.localTriggerSummary.joined(separator: ", ")
        let remote = change.remoteTriggerSummary.joined(separator: ", ")

        switch (local.isEmpty, remote.isEmpty) {
        case (true, true):
            return ""
        case (false, true):
            return "Local triggers: \(local)"
        case (true, false):
            return "Remote triggers: \(remote)"
        case (false, false):
            return "Triggers: \(local == remote ? local : "\(local) -> \(remote)")"
        }
    }
}

private struct PackageSettingsRow: View {
    @EnvironmentObject private var store: JanusStore
    var package: PackageRecord

    var body: some View {
        Section(package.title) {
            LabeledContent("Name", value: package.name)
            if let version = package.version {
                LabeledContent("Version", value: version)
            }
            if let author = package.author {
                LabeledContent("Author", value: author)
            }
            LabeledContent("Source", value: sourceLabel)
            if let channel = packageChannel {
                LabeledContent("Channel", value: channel.name)
                LabeledContent("Channel trust", value: channel.trustPolicy.label)
                LabeledContent("Update policy", value: channel.updatePolicy.label)
            }
            LabeledContent("Trust", value: package.trust.rawValue)
            if package.isPinned {
                LabeledContent("Pinned", value: package.pinnedVersion ?? package.version ?? "Installed version")
            }
            LabeledContent("Snippets", value: "\(snippetCount)")
            LabeledContent("Pending reviews", value: "\(store.pendingReviewCount(for: package))")
            LabeledContent("Rollback snapshots", value: "\(store.rollbackSnapshotCount(for: package.id))")

            if !package.packageDescription.isEmpty {
                Text(package.packageDescription)
                    .foregroundStyle(.secondary)
            }

            if !package.warnings.isEmpty {
                DisclosureGroup("Warnings (\(package.warnings.count))") {
                    ForEach(package.warnings, id: \.self) { warning in
                        Text(warning)
                            .foregroundStyle(.orange)
                    }
                }
            }

            HStack {
                Button {
                    store.previewPackageUpdate(package)
                } label: {
                    Label("Update", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(package.isPinned)
                .help(package.isPinned ? "Unpin this package before checking for updates." : "Preview package updates before applying them.")

                Button {
                    store.setPackagePinned(package.id, isPinned: !package.isPinned)
                } label: {
                    Label(package.isPinned ? "Unpin" : "Pin Version", systemImage: package.isPinned ? "pin.slash" : "pin")
                }

                Button {
                    store.rollbackPackage(package.id)
                } label: {
                    Label("Restore Snapshot", systemImage: "clock.arrow.circlepath")
                }
                .disabled(store.packageRollbackSnapshot(for: package.id) == nil)

                Button {
                    store.trustPackage(package.id)
                } label: {
                    Label("Trust Package", systemImage: "checkmark.shield")
                }
                .disabled(package.trust == .trusted)

                Button(role: .destructive) {
                    store.uninstallPackage(package.id)
                } label: {
                    Label("Uninstall", systemImage: "trash")
                }
            }
        }
    }

    private var snippetCount: Int {
        store.library.snippets.filter { $0.packageProvenance?.packageID == package.id }.count
    }

    private var packageChannel: LibraryChannel? {
        guard let channelID = package.channelID else { return nil }
        return store.library.manifest.channels.first { $0.id == channelID }
    }

    private var sourceLabel: String {
        switch package.source {
        case let .espansoHub(name):
            return "Espanso Hub: \(name)"
        case let .git(url):
            return "Git: \(url)"
        case let .local(path):
            return "Local: \(path)"
        }
    }
}

private struct PackageRollbackSnapshotRow: View {
    @EnvironmentObject private var store: JanusStore
    var snapshot: PackageRollbackSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(snapshot.package.title, systemImage: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(snapshot.capturedAt, style: .date)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                if let version = snapshot.package.version {
                    Text("Version \(version)")
                }
                Text("\(snapshot.snippets.count) snippets")
                Text(snapshot.package.trust.rawValue)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Button {
                store.rollbackPackage(snapshotID: snapshot.id)
            } label: {
                Label("Restore Package", systemImage: "arrow.uturn.backward")
            }
        }
        .padding(.vertical, 4)
    }
}

private struct PermissionsPane: View {
    @ObservedObject var expansionService: ExpansionService
    var activeTriggerSummary: String
    var refresh: () -> Void
    var runManualExpansionTest: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            PermissionOperationalCard(
                grantedCount: grantedCount,
                isMonitoring: expansionService.isMonitoring
            )

            SettingsSection(title: "System Permissions") {
                VStack(alignment: .leading, spacing: 10) {
                    SystemPermissionRow(
                        title: "Input Monitoring",
                        description: "Detects the shortcuts you type so Janus can match a trigger.",
                        systemImage: "keyboard",
                        isGranted: expansionService.isInputMonitoringTrusted,
                        request: refresh
                    )

                    SystemPermissionRow(
                        title: "Accessibility",
                        description: "Deletes the typed trigger and repositions the cursor.",
                        systemImage: "accessibility",
                        isGranted: expansionService.isAccessibilityTrusted,
                        request: refresh
                    )

                    SystemPermissionRow(
                        title: "Post Events",
                        description: "Pastes the expanded text into the active app.",
                        systemImage: "clipboard",
                        isGranted: expansionService.isPostEventTrusted,
                        request: refresh
                    )
                }
            }

            SettingsSection(title: "Expansion Monitor") {
                ExpansionMonitorCard(
                    expansionService: expansionService,
                    activeTriggerSummary: activeTriggerSummary,
                    refresh: refresh,
                    runManualExpansionTest: runManualExpansionTest
                )
            }
        }
    }

    private var grantedCount: Int {
        [
            expansionService.isInputMonitoringTrusted,
            expansionService.isAccessibilityTrusted,
            expansionService.isPostEventTrusted
        ].filter { $0 }.count
    }
}

private struct PermissionOperationalCard: View {
    var grantedCount: Int
    var isMonitoring: Bool

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(statusColor.opacity(0.20))
                    .frame(width: 46, height: 46)
                Image(systemName: statusIcon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(statusColor)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(SettingsChrome.primaryText)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(SettingsChrome.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            Text("\(grantedCount) / 3 granted")
                .font(.callout.weight(.bold))
                .foregroundStyle(statusColor)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(statusColor.opacity(0.18), in: Capsule())
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(statusColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(statusColor.opacity(0.50), lineWidth: 1)
        }
    }

    private var isFullyOperational: Bool {
        grantedCount == 3 && isMonitoring
    }

    private var title: String {
        if isFullyOperational {
            return "Janus is fully operational"
        }

        return grantedCount == 3 ? "Expansion monitor is stopped" : "Janus needs permissions"
    }

    private var message: String {
        if isFullyOperational {
            return "All permissions granted and the expansion monitor is running."
        }

        if grantedCount == 3 {
            return "All permissions are granted, but the expansion monitor is not currently running."
        }

        return "Grant Input Monitoring, Accessibility, and Post Events so snippets can expand reliably."
    }

    private var statusIcon: String {
        isFullyOperational ? "checkmark.shield" : "exclamationmark.triangle"
    }

    private var statusColor: Color {
        isFullyOperational ? .green : .orange
    }
}

private struct SystemPermissionRow: View {
    var title: String
    var description: String
    var systemImage: String
    var isGranted: Bool
    var request: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(SettingsChrome.selectedTabBackground)
                    .frame(width: 34, height: 34)
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SettingsChrome.accent)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(SettingsChrome.primaryText)
                Text(description)
                    .font(.caption)
                    .foregroundStyle(SettingsChrome.secondaryText)
            }

            Spacer()

            if isGranted {
                Label("Granted", systemImage: "checkmark")
                    .font(.callout.weight(.bold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.green.opacity(0.18), in: Capsule())
            } else {
                Button {
                    request()
                } label: {
                    Label("Grant", systemImage: "arrow.up.right")
                }
                .buttonStyle(.borderedProminent)
                .tint(SettingsChrome.accent)
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
        .background(SettingsChrome.fieldBackground, in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .stroke(SettingsChrome.border, lineWidth: 1)
        }
    }
}

private struct ExpansionMonitorCard: View {
    @ObservedObject var expansionService: ExpansionService
    var activeTriggerSummary: String
    var refresh: () -> Void
    var runManualExpansionTest: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Circle()
                    .fill(expansionService.isMonitoring ? .green : .orange)
                    .frame(width: 9, height: 9)

                Text(expansionService.isMonitoring ? "Running" : "Stopped")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(SettingsChrome.primaryText)

                Text(expansionService.monitorSource)
                    .font(.caption.monospaced())
                    .foregroundStyle(SettingsChrome.secondaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(SettingsChrome.contentBackground, in: Capsule())
            }

            Rectangle()
                .fill(SettingsChrome.divider)
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 10) {
                PackageDetailLine(label: "Observed keys", value: expansionService.observedKeyCount.formatted())
                PackageDetailLine(label: "Last key", value: expansionService.lastObservedInput)
                PackageDetailLine(label: "Clipboard access", value: expansionService.pasteboardAccessDescription)
                PackageDetailLine(label: "Last status", value: expansionService.lastExpansionStatus)
            }

            Rectangle()
                .fill(SettingsChrome.divider)
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 10) {
                Text("Active triggers")
                    .font(.callout)
                    .foregroundStyle(SettingsChrome.secondaryText)

                FlowLayout(spacing: 8, rowSpacing: 8) {
                    ForEach(triggerTokens, id: \.self) { trigger in
                        Text(trigger)
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(trigger.hasPrefix("+") ? SettingsChrome.secondaryText : SettingsChrome.accent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                trigger.hasPrefix("+")
                                    ? SettingsChrome.contentBackground
                                    : SettingsChrome.accent.opacity(0.18),
                                in: RoundedRectangle(cornerRadius: 6)
                            )
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    runManualExpansionTest()
                } label: {
                    Label("Test :gm Expansion", systemImage: "bolt.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(SettingsChrome.accent)

                Button {
                    refresh()
                } label: {
                    Label("Refresh Permissions", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.bordered)
            }
            .padding(.top, 2)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsChrome.fieldBackground, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(SettingsChrome.border, lineWidth: 1)
        }
    }

    private var triggerTokens: [String] {
        guard activeTriggerSummary != "None" else { return ["None"] }

        return activeTriggerSummary
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

private struct FlowLayout: Layout {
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
                    at: CGPoint(x: bounds.minX + item.x, y: bounds.minY + row.y),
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
