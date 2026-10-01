import JanusCore
import SwiftUI

/// Settings → Insertion: trigger defaults, per-app insertion profiles, and recovery.
struct InsertionSettingsPage: View {
    @EnvironmentObject private var store: JanusStore
    @ObservedObject private var hotKeys = GlobalHotKeyService.shared
    var theme: JanusTheme
    @State private var bypassDraft: String?
    @FocusState private var isBypassFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsGroup(title: "Trigger defaults", theme: theme) {
                SettingsRow(title: "Expand", subtitle: "Individual snippets can override these in the inspector.", theme: theme) {
                    CapsuleSegmented(
                        options: [
                            SegmentOption(value: TriggerExpandMode.immediately, label: "Immediately"),
                            SegmentOption(value: TriggerExpandMode.afterDelimiter, label: "After delimiter")
                        ],
                        selection: insertionBinding(\.expandMode),
                        theme: theme,
                        small: true,
                        segmentHorizontalPadding: 12,
                        accessibilityLabel: "Expand"
                    )
                }
                GroupedDivider(theme: theme)
                SettingsRow(title: "Delimiters", subtitle: "Characters that complete a trigger", theme: theme) {
                    HStack(spacing: 6) {
                        ForEach(TriggerDelimiter.allCases, id: \.self) { delimiter in
                            delimiterChip(delimiter)
                        }
                    }
                    .fixedSize()
                }
                GroupedDivider(theme: theme)
                SettingsToggleRow(
                    title: "Keep the delimiter",
                    subtitle: "Type the space or punctuation after the expansion",
                    isOn: insertionBinding(\.keepDelimiter),
                    theme: theme
                )
                GroupedDivider(theme: theme)
                SettingsRow(
                    title: "Letter case",
                    subtitle: "Propagate turns “Gm” into “Good morning” and “GM” into “GOOD MORNING”",
                    theme: theme
                ) {
                    CapsuleSegmented(
                        options: [
                            SegmentOption(value: TriggerCaseMode.match, label: "Match"),
                            SegmentOption(value: TriggerCaseMode.ignore, label: "Ignore"),
                            SegmentOption(value: TriggerCaseMode.propagate, label: "Propagate")
                        ],
                        selection: insertionBinding(\.caseMode),
                        theme: theme,
                        small: true,
                        segmentHorizontalPadding: 12,
                        accessibilityLabel: "Letter case"
                    )
                }
                GroupedDivider(theme: theme)
                SettingsRow(
                    title: "Literal bypass",
                    subtitle: "Type this character before a trigger to type it without expanding",
                    theme: theme
                ) {
                    bypassField
                }
            }

            AppInsertionProfilesGroup(
                service: store.expansionService,
                telemetry: store.expansionService.telemetry,
                theme: theme
            )

            SettingsGroup(title: "Shortcuts", theme: theme) {
                SettingsToggleRow(
                    title: "Save Selection  ⌥⇧C  ·  Rewrite  ⌥⇧R",
                    subtitle: shortcutSubtitle(
                        ["capture": "⌥⇧C", "rewrite": "⌥⇧R"],
                        otherwise: "Work in every app. Turn off to type the characters these keys make on your keyboard layout, such as Ç."
                    ),
                    isOn: insertionBinding(\.systemWideShortcutsEnabled),
                    theme: theme
                )
                GroupedDivider(theme: theme)
                SettingsToggleRow(
                    title: "Insert pinned snippets  ⌃1–9",
                    subtitle: shortcutSubtitle(
                        Dictionary(uniqueKeysWithValues: (1...9).map { ("pinned.\($0)", "⌃\($0)") }),
                        otherwise: "Turn off if you use ⌃-number to switch desktops."
                    ),
                    isOn: insertionBinding(\.pinnedShortcutsEnabled),
                    theme: theme
                )
            }

            SettingsGroup(title: "Recovery", theme: theme) {
                SettingsToggleRow(
                    title: "Undo last expansion  ⌥⌘Z",
                    subtitle: shortcutSubtitle(
                        ["undoExpansion": "⌥⌘Z"],
                        otherwise: "Only when Janus can verify the app and the inserted text. Otherwise it offers Copy Original — it never deletes text it can’t verify."
                    ),
                    isOn: insertionBinding(\.undoLastExpansionEnabled),
                    theme: theme
                )
                GroupedDivider(theme: theme)
                SettingsToggleRow(
                    title: "Match indentation in code editors",
                    subtitle: "Beta · tested in Xcode and VS Code",
                    isOn: insertionBinding(\.matchIndentationInCodeEditors),
                    theme: theme
                )
            }
        }
    }

    private var insertion: InsertionSettings {
        store.library.manifest.settings.insertion
    }

    /// Names the shortcuts (registration name → keys) another app already owns, or `otherwise`.
    private func shortcutSubtitle(_ shortcuts: [String: String], otherwise: String) -> String {
        let taken = shortcuts
            .filter { hotKeys.unavailable.contains($0.key) }
            .sorted { $0.key < $1.key }
            .map(\.value)
        guard !taken.isEmpty else { return otherwise }
        let list = ListFormatter.localizedString(byJoining: taken)
        return "\(list) \(taken.count == 1 ? "is" : "are") in use by another app, so Janus can’t respond to \(taken.count == 1 ? "it" : "them") outside Janus."
    }

    private func insertionBinding<Value>(_ keyPath: WritableKeyPath<InsertionSettings, Value>) -> Binding<Value> {
        Binding(
            get: { store.library.manifest.settings.insertion[keyPath: keyPath] },
            set: { value in store.updateInsertionSettings { $0[keyPath: keyPath] = value } }
        )
    }

    /// A toggle chip: `tint` + `tintLine` when on, transparent + `line` when off; padding 5×12.
    private func delimiterChip(_ delimiter: TriggerDelimiter) -> some View {
        let isOn = insertion.delimiters.contains(delimiter)
        let label = delimiterLabel(delimiter)
        return Button {
            store.updateInsertionSettings { settings in
                if let index = settings.delimiters.firstIndex(of: delimiter) {
                    settings.delimiters.remove(at: index)
                } else {
                    settings.delimiters = TriggerDelimiter.allCases.filter {
                        $0 == delimiter || settings.delimiters.contains($0)
                    }
                }
            }
        } label: {
            Text(label)
                .janusFont(theme, .s, .semibold)
                .foregroundStyle(isOn ? theme.text : theme.muted)
                .lineLimit(1)
                .fixedSize()
                // The 1pt border sits outside the padding.
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background(isOn ? theme.tint : .clear, in: Capsule(style: .continuous))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(isOn ? theme.tintLine : theme.line, lineWidth: 1)
                }
                .contentShape(Capsule(style: .continuous))
                .animation(.easeOut(duration: 0.15), value: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label) delimiter")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }

    private func delimiterLabel(_ delimiter: TriggerDelimiter) -> String {
        switch delimiter {
        case .space: "Space"
        case .tab: "Tab"
        case .return: "Return"
        case .punctuation: "Punctuation"
        }
    }

    /// A single-character keycap input: 56 × scale wide, centered SF Mono `l` 700, default `\`.
    private var bypassField: some View {
        TextField("", text: Binding(
            get: { bypassDraft ?? insertion.literalBypassCharacter },
            set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                // Typing into a filled field replaces the character.
                let character = trimmed.last.map(String.init) ?? ""
                bypassDraft = character
                if !character.isEmpty {
                    store.updateInsertionSettings { $0.literalBypassCharacter = character }
                }
            }
        ))
        .textFieldStyle(.plain)
        .font(theme.font(.l, .bold, mono: true))
        .multilineTextAlignment(.center)
        .lineLimit(1)
        .focused($isBypassFocused)
        .onSubmit { bypassDraft = nil }
        .onChange(of: isBypassFocused) { _, isFocused in
            if !isFocused { bypassDraft = nil }
        }
        .frame(height: JanusFonts.normalLineHeight(size: theme.size(.l), weight: .bold, mono: true))
        .padding(.vertical, 7)
        .padding(.horizontal, 11)
        .frame(width: theme.s(56))
        .background {
            KeycapBackground(theme: theme, cornerRadius: 10, lip: 2)
        }
        .accessibilityLabel("Literal bypass character")
    }
}

// MARK: - App insertion profiles

/// Rows for each app profile, plus apps that only have a Diagnostics suggestion so far.
private struct AppInsertionProfilesGroup: View {
    @EnvironmentObject private var store: JanusStore
    @ObservedObject var service: ExpansionService
    @ObservedObject var telemetry: InsertionTelemetryStore
    var theme: JanusTheme
    @State private var editingProfileID: UUID?
    @State private var isChoosingTestApp = false
    @State private var lastTestedKey: String?

    var body: some View {
        let rows = self.rows

        SettingsGroup(title: "App insertion profiles", theme: theme) {
            ForEach(rows) { row in
                profileRow(row)
                SettingsRowRule(theme: theme)
            }

            HStack(spacing: 8) {
                Button("+ Add App") {
                    store.chooseAppForInsertionProfile()
                }
                .buttonStyle(footerButtonStyle)
                .help("Give an app its own insertion method")

                Button("Run Compatibility Test") {
                    if rows.count == 1, let row = rows.first {
                        runTest(row)
                    } else {
                        isChoosingTestApp = true
                    }
                }
                .buttonStyle(footerButtonStyle)
                .disabled(rows.isEmpty || isTesting)
                .help(rows.isEmpty
                      ? "Add an app first"
                      : "Insert a test line into the app’s focused text field, verify it, and remove it")
                .popover(isPresented: $isChoosingTestApp, arrowEdge: .bottom) {
                    testAppPicker(rows)
                }

                Spacer(minLength: 8)

                Text(footerNote)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 18)
        }
    }

    private var footerButtonStyle: PillButtonStyle {
        PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 15, verticalPadding: 7)
    }

    private var isTesting: Bool {
        service.compatibilityTests.values.contains(.running)
    }

    private var footerNote: String {
        if let key = lastTestedKey, let phase = service.compatibilityTests[key] {
            if phase == .running {
                let name = rows.first { $0.id == key }?.appName ?? "the app"
                return "Testing in \(name)…"
            }
            if let message = phase.message {
                return message
            }
        }
        return "Suggestions come from Expansion Diagnostics"
    }

    // MARK: Rows

    struct Row: Identifiable {
        var id: String
        var profile: AppInsertionProfile?
        var bundleIdentifier: String
        var appName: String
        var method: AppInsertionMethod
        var delayMilliseconds: Int
        var status: AppInsertionTestStatus
        var suggestion: InsertionFixSuggestion?
    }

    private var rows: [Row] {
        let settings = store.library.manifest.settings
        let suggestions = telemetry.suggestions(settings: settings)
        var rows = settings.insertion.appProfiles.map { profile in
            Row(
                id: profile.bundleIdentifier.lowercased(),
                profile: profile,
                bundleIdentifier: profile.bundleIdentifier,
                appName: profile.appName,
                method: profile.method,
                delayMilliseconds: profile.delayMilliseconds,
                status: InsertionTelemetry.status(for: profile, records: telemetry.records),
                suggestion: suggestions.first { $0.id == profile.bundleIdentifier.lowercased() }
            )
        }
        for suggestion in suggestions where !rows.contains(where: { $0.id == suggestion.id }) {
            rows.append(Row(
                id: suggestion.id,
                profile: nil,
                bundleIdentifier: suggestion.bundleIdentifier,
                appName: suggestion.appName,
                method: suggestion.currentMethod,
                delayMilliseconds: ExpansionService.defaultPasteSettleMilliseconds,
                status: .failures(suggestion.failureCount),
                suggestion: suggestion
            ))
        }
        return rows
    }

    private func profileRow(_ row: Row) -> some View {
        HStack(spacing: 14) {
            let tile = AppTileStyle(bundleIdentifier: row.bundleIdentifier, appName: row.appName)
            InitialTile(
                text: tile.initial,
                color: tile.color,
                size: theme.s(34),
                cornerRadius: 9,
                fontSize: theme.size(.s),
                weight: .heavy
            )

            VStack(alignment: .leading, spacing: 0) {
                Text(row.appName)
                    .janusFont(theme, .m, .semibold)
                    .lineLimit(1)
                Text(row.bundleIdentifier)
                    .janusFont(theme, .xs, mono: true)
                    .foregroundStyle(theme.faint)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            methodCapsule(row)

            Text(row.method.delayLabel(milliseconds: row.delayMilliseconds))
                .janusFont(theme, .xs)
                .monospacedDigit()
                .foregroundStyle(theme.muted)
                .lineLimit(1)
                .fixedSize()

            statusCapsule(row.status)

            if let suggestion = row.suggestion {
                Button("Use Type Characters") {
                    store.applyInsertionFix(bundleIdentifier: suggestion.bundleIdentifier, appName: suggestion.appName)
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .s, weight: .emphasized, horizontalPadding: 15, verticalPadding: 7))
                .help(suggestion.detail)
            }
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 18)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.appName)
    }

    @ViewBuilder
    private func methodCapsule(_ row: Row) -> some View {
        let label = Text(row.method.label)
            .janusFont(theme, .s, .semibold)
            .foregroundStyle(theme.text)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 11)
            .padding(.vertical, 4)
            .background(theme.surface, in: Capsule(style: .continuous))

        if let profile = row.profile {
            Button {
                editingProfileID = profile.id
            } label: {
                label.contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Change how Janus inserts text in \(row.appName)")
            .accessibilityLabel("Insertion method for \(row.appName): \(row.method.label)")
            .popover(isPresented: Binding(
                get: { editingProfileID == profile.id },
                set: { if !$0 { editingProfileID = nil } }
            ), arrowEdge: .bottom) {
                ProfileEditor(profileID: profile.id, theme: theme) {
                    editingProfileID = nil
                }
            }
        } else {
            label
                .help("\(row.appName) uses the default method until you apply a fix")
        }
    }

    private func statusCapsule(_ status: AppInsertionTestStatus) -> some View {
        let (label, color): (String, Color) = switch status {
        case .tested: ("Tested", theme.ok)
        case let .failures(count): (count == 1 ? "1 failure" : "\(count) failures", theme.warn)
        case .untested: ("Not tested", theme.muted)
        }
        return StatusCapsule(label: label, color: color, theme: theme, horizontalPadding: 10, verticalPadding: 3)
    }

    private func testAppPicker(_ rows: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Test insertion in…")
                .janusFont(theme, .s, .bold)
                .padding(.horizontal, 8)
                .padding(.bottom, 2)
            Text("Click into a text field in the app first. Janus inserts a test line, verifies it, and removes it.")
                .janusFont(theme, .xs, lineHeight: 1.45)
                .foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
            ForEach(rows) { row in
                Button {
                    isChoosingTestApp = false
                    runTest(row)
                } label: {
                    HStack(spacing: 10) {
                        let tile = AppTileStyle(bundleIdentifier: row.bundleIdentifier, appName: row.appName)
                        InitialTile(text: tile.initial, color: tile.color, size: theme.s(24), cornerRadius: 7, fontSize: theme.size(.xs))
                        Text(row.appName)
                            .janusFont(theme, .s, .semibold)
                            .lineLimit(1)
                        Spacer(minLength: 12)
                        Text(row.method.label)
                            .janusFont(theme, .xs)
                            .foregroundStyle(theme.muted)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(HoverFillButtonStyle(theme: theme, cornerRadius: 8))
            }
        }
        .foregroundStyle(theme.text)
        .padding(10)
        .frame(width: theme.s(300))
    }

    private func runTest(_ row: Row) {
        lastTestedKey = row.id
        store.runInsertionCompatibilityTest(bundleIdentifier: row.bundleIdentifier, appName: row.appName)
    }
}

/// Edits one profile: its method, delay, and removal.
private struct ProfileEditor: View {
    @EnvironmentObject private var store: JanusStore
    var profileID: UUID
    var theme: JanusTheme
    var dismiss: () -> Void

    var body: some View {
        if let profile = store.library.manifest.settings.insertion.appProfiles.first(where: { $0.id == profileID }) {
            VStack(alignment: .leading, spacing: 12) {
                Text(profile.appName)
                    .janusFont(theme, .m, .bold)
                    .lineLimit(1)

                VStack(alignment: .leading, spacing: 6) {
                    SectionLabel(text: "Method", theme: theme, weight: .emphasized)
                    ForEach(AppInsertionMethod.allCases, id: \.self) { method in
                        JanusCheckboxRow(
                            label: method.label,
                            isOn: Binding(
                                get: { profile.method == method },
                                set: { isOn in
                                    guard isOn, profile.method != method else { return }
                                    store.updateInsertionProfile(profileID) {
                                        $0.method = method
                                        $0.delayMilliseconds = method.defaultDelayMilliseconds
                                        $0.status = .untested
                                    }
                                }
                            ),
                            theme: theme
                        )
                    }
                }

                HStack(spacing: 10) {
                    Text(profile.method == .typeCharacters ? "Delay per character" : "Paste delay")
                        .janusFont(theme, .s)
                    Spacer(minLength: 8)
                    Text(profile.method.delayLabel(milliseconds: profile.delayMilliseconds))
                        .janusFont(theme, .s, .semibold)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                    Stepper(
                        "",
                        value: Binding(
                            get: { profile.delayMilliseconds },
                            set: { value in store.updateInsertionProfile(profileID) { $0.delayMilliseconds = value } }
                        ),
                        in: 0...500,
                        step: profile.method == .typeCharacters ? 1 : 10
                    )
                    .labelsHidden()
                    .accessibilityLabel(profile.method == .typeCharacters ? "Delay per character" : "Paste delay")
                }

                Button("Remove App", role: .destructive) {
                    dismiss()
                    store.removeInsertionProfile(profileID)
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .destructive, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 6))
            }
            .foregroundStyle(theme.text)
            .padding(16)
            .frame(width: theme.s(280))
        }
    }
}

/// The colored initial tile for an app. Well-known apps use their brand-like colors; others
/// get a stable color from their bundle identifier.
struct AppTileStyle {
    var initial: String
    var color: Color

    init(bundleIdentifier: String, appName: String) {
        let known: [String: (String, String)] = [
            "com.apple.mail": ("M", "#0A84FF"),
            "com.tinyspeck.slackmacgap": ("S", "#611F69"),
            "com.1password.1password": ("1", "#1A8CFF"),
            "com.agilebits.onepassword7": ("1", "#1A8CFF"),
            "com.apple.terminal": (">", "#3A3A3C"),
            "com.googlecode.iterm2": (">", "#3A3A3C")
        ]
        if let (initial, hex) = known[bundleIdentifier.lowercased()] {
            self.initial = initial
            self.color = Color(hex: hex)
            return
        }
        let palette = ["#0A84FF", "#30B0C7", "#34C759", "#FF9F0A", "#FF375F", "#BF5AF2", "#5E5CE6", "#AC8E68", "#636366"]
        let seed = bundleIdentifier.lowercased().unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        self.initial = appName.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "•"
        self.color = Color(hex: palette[seed % palette.count])
    }
}
