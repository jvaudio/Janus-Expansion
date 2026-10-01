import AppKit
import JanusCore
import SwiftUI
import UniformTypeIdentifiers

/// Settings → Profiles: reusable details for clients, projects, and people.
struct ProfilesSettingsPage: View {
    @EnvironmentObject private var store: JanusStore
    var theme: JanusTheme

    var body: some View {
        ProfilesSettingsContent(profiles: store.profiles, theme: theme)
            .onAppear { store.profiles.attach(to: store) }
    }
}

/// Which profile card is open. The first card starts open, as in the design.
private enum ProfileCardExpansion: Equatable {
    case automatic
    case none
    case item(UUID)

    func openID(first: UUID?) -> UUID? {
        switch self {
        case .automatic: first
        case .none: nil
        case let .item(id): id
        }
    }
}

private struct ProfilesSettingsContent: View {
    @EnvironmentObject private var store: JanusStore
    @ObservedObject var profiles: ProfileStore
    var theme: JanusTheme
    @State private var expansion = ProfileCardExpansion.automatic
    @State private var openStamp = Date()
    @State private var pendingDelete: JanusProfile?
    @FocusState private var focusedNameID: UUID?

    var body: some View {
        let openID = expansion.openID(first: profiles.profiles.first?.id)

        VStack(alignment: .leading, spacing: 22) {
            infoBar

            VStack(alignment: .leading, spacing: 10) {
                ForEach(profiles.profiles) { profile in
                    ProfileSettingsCard(
                        profile: profile,
                        profiles: profiles,
                        isOpen: profile.id == openID,
                        openStamp: openStamp,
                        theme: theme,
                        focusedNameID: $focusedNameID,
                        toggle: { toggle(profile.id, isOpen: profile.id == openID) },
                        duplicate: {
                            if let copy = profiles.duplicate(profile.id) {
                                open(copy.id)
                            }
                        },
                        delete: { pendingDelete = profile }
                    )
                }

                Button("+ New Profile") {
                    let profile = profiles.addProfile()
                    open(profile.id)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        focusedNameID = profile.id
                    }
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 15, verticalPadding: 7))
                .help("Add a profile for a client, project, or person")

                if let error = profiles.lastSaveError {
                    Text(error)
                        .janusFont(theme, .xs, .semibold)
                        .foregroundStyle(theme.bad)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            precedenceGroup
            sessionsGroup
        }
        .confirmationDialog(
            "Delete “\(pendingDelete?.name ?? "")”?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            presenting: pendingDelete
        ) { profile in
            Button("Delete Profile", role: .destructive) {
                profiles.delete(profile.id)
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDelete = nil
            }
        } message: { _ in
            Text("Its variables, including private values, are removed from this Mac.")
        }
    }

    private var infoBar: some View {
        Text("\(Image(systemName: "info.circle")) Profiles hold reusable details for a client, project, or person. Pick one when a form opens and matching fields fill themselves.")
            .janusFont(theme, .s, lineHeight: 1.45)
            .foregroundStyle(theme.text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
            .background(theme.tint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func toggle(_ id: UUID, isOpen: Bool) {
        openStamp = Date()
        expansion = isOpen ? .none : .item(id)
    }

    private func open(_ id: UUID) {
        openStamp = Date()
        expansion = .item(id)
    }

    // MARK: Precedence

    private static let precedence: [(text: String, sub: String)] = [
        ("Typed in the form", "Always wins"),
        ("Captured from the trigger or selection", "e.g. :ticket(4821) or Fill from Selection"),
        ("Active profile", "The profile picked when the form opens"),
        ("Remembered value", "Only for fields you allow Janus to remember"),
        ("Field default", "Set in the Template Builder")
    ]

    private var precedenceGroup: some View {
        VStack(alignment: .leading, spacing: 0) {
            GroupHeading(text: "When values conflict", theme: theme)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(Self.precedence.enumerated()), id: \.offset) { index, step in
                    HStack(spacing: 12) {
                        NumberCircle(number: index + 1, size: theme.s(24), fill: theme.tint, color: theme.accent, theme: theme)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.text)
                                .janusFont(theme, .m)
                            Text(step.sub)
                                .janusFont(theme, .xs)
                                .foregroundStyle(theme.faint)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 11)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(theme.line).frame(height: 1)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(index + 1). \(step.text). \(step.sub)")
                }
                Text("Every form field shows where its value came from.")
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .padding(.vertical, 10)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 19)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.group, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(theme.line, lineWidth: 1)
            }
        }
    }

    // MARK: Sessions & sync

    private var profileSettings: ProfileSettings {
        store.library.manifest.settings.profiles
    }

    private var sessionsGroup: some View {
        SettingsGroup(title: "Sessions & sync", theme: theme) {
            SettingsToggleRow(
                title: "Share values across snippets",
                subtitle: "Values you type are reused by the next snippets you insert, then cleared.",
                isOn: Binding(
                    get: { profileSettings.shareValuesAcrossSnippets },
                    set: { isOn in
                        store.library.manifest.settings.profiles.shareValuesAcrossSnippets = isOn
                        if !isOn {
                            profiles.clearSession()
                        }
                    }
                ),
                theme: theme
            )
            GroupedDivider(theme: theme)
            SettingsRow(title: "Session length", subtitle: nil as String?, theme: theme) {
                CapsuleSegmented(
                    options: ProfileSettings.sessionLengthChoices.map { SegmentOption(value: $0, label: "\($0) min") },
                    selection: Binding(
                        get: { profileSettings.sessionLengthMinutes },
                        set: { store.library.manifest.settings.profiles.sessionLengthMinutes = $0 }
                    ),
                    theme: theme,
                    small: true,
                    segmentHorizontalPadding: 12,
                    accessibilityLabel: "Session length"
                )
            }
            GroupedDivider(theme: theme)
            SettingsToggleRow(
                title: "Sync profiles",
                subtitle: "Private values never sync, even when this is on.",
                isOn: Binding(
                    get: { profileSettings.syncProfiles },
                    set: { store.library.manifest.settings.profiles.syncProfiles = $0 }
                ),
                theme: theme
            )
        }
    }
}

// MARK: - Profile card

/// An expandable profile card, like the Channels and Packages cards: a 38×scale avatar, name,
/// "Default" capsule, subtitle, monthly usage, and a rotating chevron. Open, it shows the
/// variable table, the "Suggest in" apps, and the card actions. The name and subtitle are
/// edited in place while the card is open.
private struct ProfileSettingsCard: View {
    var profile: JanusProfile
    @ObservedObject var profiles: ProfileStore
    var isOpen: Bool
    var openStamp: Date
    var theme: JanusTheme
    var focusedNameID: FocusState<UUID?>.Binding
    var toggle: () -> Void
    var duplicate: () -> Void
    var delete: () -> Void
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isOpen {
                details
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
                    .janusEntrance(.disclosure, stamp: openStamp)
            }
        }
        .padding(1)
        .background(theme.group, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(isOpen ? theme.tintLine : theme.line, lineWidth: 1)
                .animation(.easeOut(duration: 0.15), value: isOpen)
        }
        .contextMenu {
            if !profile.isDefault {
                Button("Make Default") { profiles.makeDefault(profile.id) }
            }
            Button("Duplicate") { duplicate() }
            Divider()
            Button("Delete…", role: .destructive) { delete() }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 14) {
            ProfileAvatar(
                initials: profile.initials,
                color: Color(hex: profile.colorHex),
                size: theme.s(38),
                fontSize: theme.size(.s)
            )
            .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    InlineEditableLabel(
                        text: binding(\.name),
                        placeholder: "Profile name",
                        style: .l,
                        weight: .emphasized,
                        color: theme.text,
                        theme: theme,
                        isEditable: isOpen,
                        accessibilityLabel: "Profile name",
                        focus: focusedNameID,
                        focusValue: profile.id,
                        onCommit: { name in
                            if name.trimmingCharacters(in: .whitespaces).isEmpty {
                                profiles.update(profile.id) { $0.name = "Untitled Profile" }
                            }
                        }
                    )
                    if profile.isDefault {
                        StatusCapsule(label: "Default", color: theme.accent, theme: theme, fill: theme.tint)
                            .allowsHitTesting(false)
                    }
                }
                InlineEditableLabel(
                    text: binding(\.subtitle),
                    placeholder: isOpen ? "Add a subtitle, like “Client · Priya Shah”" : " ",
                    style: .s,
                    weight: .regular,
                    color: theme.muted,
                    theme: theme,
                    isEditable: isOpen,
                    accessibilityLabel: "Profile subtitle"
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text("Used \(profiles.monthlyUseCount(for: profile.id))× this month")
                .janusFont(theme, .xs)
                .foregroundStyle(theme.faint)
                .lineLimit(1)
                .fixedSize()
                .allowsHitTesting(false)
            Text("›")
                .janusFont(theme, .m)
                .foregroundStyle(theme.faint)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isOpen)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 18)
        .background {
            // Clicks outside the editable name and subtitle open and close the card.
            Rectangle()
                .fill(isHovered ? theme.hover : Color.clear)
                .contentShape(Rectangle())
                .onTapGesture(perform: toggle)
        }
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggle() }
        .accessibilityAction(named: isOpen ? "Collapse" : "Expand", toggle)
        .accessibilityLabel("\(profile.name)\(profile.isDefault ? ", default profile" : "")")
        .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
    }

    private func binding(_ keyPath: WritableKeyPath<JanusProfile, String>) -> Binding<String> {
        Binding(
            get: { profile[keyPath: keyPath] },
            set: { value in profiles.update(profile.id) { $0[keyPath: keyPath] = value } }
        )
    }

    // MARK: Details

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            variableTable
            actionsRow
        }
    }

    private var variableTable: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(profile.variables) { variable in
                ProfileVariableRow(profileID: profile.id, variable: variable, profiles: profiles, theme: theme)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(theme.line).frame(height: 1)
                    }
            }
            Button {
                profiles.addVariable(to: profile.id)
            } label: {
                Text("+ Add Variable")
                    .janusFont(theme, .s, .emphasized)
                    .foregroundStyle(theme.accent)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Add a {{profile.…}} value to this profile")
        }
        .padding(1)
        .background(theme.field, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.line, lineWidth: 1)
        }
    }

    private var actionsRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                suggestInItems
                Spacer(minLength: 0)
                actionButtons
            }
            VStack(alignment: .leading, spacing: 10) {
                FlowLayout(spacing: 8, rowSpacing: 8) {
                    suggestInItems
                }
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    actionButtons
                }
            }
        }
    }

    @ViewBuilder
    private var suggestInItems: some View {
        Text("Suggest in")
            .janusFont(theme, .xs, .emphasized)
            .foregroundStyle(theme.faint)
            .fixedSize()
        ForEach(profile.suggestInBundleIDs, id: \.self) { bundleID in
            let name = ProfileAppName.name(for: bundleID)
            Menu {
                Button("Remove \(name)") {
                    profiles.removeSuggestedApp(bundleID, from: profile.id)
                }
            } label: {
                Text(name)
                    .janusFont(theme, .s, .semibold)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 11)
                    .padding(.vertical, 4)
                    .background(theme.surface, in: Capsule(style: .continuous))
                    .contentShape(Capsule(style: .continuous))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("\(name) · \(bundleID)")
        }
        AddAppMenu(theme: theme, existing: profile.suggestInBundleIDs) { bundleID in
            profiles.addSuggestedApp(bundleID, to: profile.id)
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        if !profile.isDefault {
            Button("Make Default") {
                profiles.makeDefault(profile.id)
            }
            .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 15, verticalPadding: 7))
            .help("Use this profile when no app suggests another")
        }
        Button("Duplicate", action: duplicate)
            .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 15, verticalPadding: 7))
            .help("Copy this profile and its variables")
        Button("Delete", action: delete)
            .buttonStyle(PillButtonStyle(theme: theme, kind: .destructive, textStyle: .s, weight: .emphasized, horizontalPadding: 15, verticalPadding: 7))
            .help("Delete this profile from this Mac")
    }
}

// MARK: - Variable row

/// One variable: the mono accent `{{profile.key}}` token (click to rename), the editable value,
/// and a Syncs / Private capsule that toggles privacy.
private struct ProfileVariableRow: View {
    var profileID: UUID
    var variable: ProfileVariable
    @ObservedObject var profiles: ProfileStore
    var theme: JanusTheme
    @State private var keyDraft = ""
    @State private var isEditingKey = false
    @FocusState private var isKeyFocused: Bool

    var body: some View {
        HStack(spacing: 12) {
            tokenColumn
                .frame(width: theme.s(160), alignment: .leading)

            TextField(
                "",
                text: Binding(
                    get: { variable.value },
                    set: { value in profiles.updateVariable(variable.id, in: profileID) { $0.value = value } }
                ),
                prompt: Text("Value").foregroundStyle(theme.faint)
            )
            .textFieldStyle(.plain)
            .font(theme.font(.s))
            .lineLimit(1)
            .frame(minWidth: 160, maxWidth: .infinity)
            .accessibilityLabel("Value for \(variable.token)")

            Button {
                profiles.updateVariable(variable.id, in: profileID) { $0.isPrivate.toggle() }
            } label: {
                StatusCapsule(
                    label: variable.isPrivate ? "Private" : "Syncs",
                    color: variable.isPrivate ? theme.warn : theme.muted,
                    theme: theme,
                    fill: variable.isPrivate ? theme.warn.opacity(0.15) : theme.surface
                )
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .help(variable.isPrivate
                ? "Private: stays on this Mac and never syncs. Click to let it sync."
                : "Syncs when Sync profiles is on. Click to keep it private.")
            .accessibilityLabel(variable.isPrivate ? "Private" : "Syncs")
            .accessibilityHint("Toggles whether this value syncs")
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .contextMenu {
            Button("Rename Variable") { beginEditingKey() }
            Button("Remove Variable", role: .destructive) {
                profiles.removeVariable(variable.id, from: profileID)
            }
        }
        .onAppear {
            if variable.key.isEmpty {
                beginEditingKey()
            }
        }
    }

    @ViewBuilder
    private var tokenColumn: some View {
        if isEditingKey || variable.key.isEmpty {
            HStack(spacing: 0) {
                Text("{{profile.")
                TextField("", text: $keyDraft, prompt: Text("key").foregroundStyle(theme.faint))
                    .textFieldStyle(.plain)
                    .focused($isKeyFocused)
                    .onSubmit(commitKey)
                    .onChange(of: isKeyFocused) { _, focused in
                        if !focused { commitKey() }
                    }
                    .accessibilityLabel("Variable key")
                Text("}}")
            }
            .font(theme.font(.xs, .emphasized, mono: true))
            .foregroundStyle(theme.accent)
            .lineLimit(1)
        } else {
            Button(action: beginEditingKey) {
                Text(variable.token)
                    .janusFont(theme, .xs, .emphasized, mono: true)
                    .foregroundStyle(theme.accent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click to rename. Use \(variable.token) in snippets, or default=profile.\(variable.key) in a field.")
        }
    }

    private func beginEditingKey() {
        keyDraft = variable.key
        isEditingKey = true
        DispatchQueue.main.async {
            isKeyFocused = true
        }
    }

    private func commitKey() {
        guard isEditingKey || variable.key.isEmpty else { return }
        let trimmed = keyDraft.trimmingCharacters(in: .whitespaces)
        isEditingKey = false
        guard !trimmed.isEmpty else {
            // An unnamed, empty variable is discarded.
            if variable.key.isEmpty && variable.value.isEmpty {
                profiles.removeVariable(variable.id, from: profileID)
            }
            return
        }
        let key = TemplateSyntax.identifier(from: trimmed)
        profiles.updateVariable(variable.id, in: profileID) { $0.key = key }
    }
}

// MARK: - Inline editable label

/// Text that becomes editable in place: the label keeps its design font and size, and a text
/// field over it takes clicks when `isEditable`.
private struct InlineEditableLabel: View {
    @Binding var text: String
    var placeholder: String
    var style: JanusTextStyle
    var weight: JanusWeight
    var color: Color
    var theme: JanusTheme
    var isEditable: Bool
    var accessibilityLabel: String
    var focus: FocusState<UUID?>.Binding?
    var focusValue: UUID?
    var onCommit: ((String) -> Void)?
    @FocusState private var isFocused: Bool

    var body: some View {
        Text(verbatim: text.isEmpty ? placeholder : text)
            .janusFont(theme, style, weight)
            .foregroundStyle(text.isEmpty ? theme.faint : color)
            .lineLimit(1)
            // Clicks on the label pass through to the card header unless the field takes them.
            .allowsHitTesting(false)
            .opacity(isEditable && isFocused ? 0 : 1)
            .padding(.trailing, isEditable && isFocused ? 12 : 0)
            .overlay(alignment: .leading) {
                if isEditable {
                    editor
                }
            }
            .accessibilityHidden(isEditable)
    }

    @ViewBuilder
    private var editor: some View {
        let field = TextField("", text: $text)
            .textFieldStyle(.plain)
            .font(theme.font(style, weight))
            .foregroundStyle(isFocused ? color : .clear)
            .lineLimit(1)
            .focused($isFocused)
            .onChange(of: isFocused) { _, focused in
                if !focused { onCommit?(text) }
            }
            .accessibilityLabel(accessibilityLabel)
            .help("Click to edit")
        if let focus, let focusValue {
            field
                .focused(focus, equals: focusValue)
        } else {
            field
        }
    }
}

// MARK: - Apps

/// "+ App": running apps, or any app chosen from Applications.
private struct AddAppMenu: View {
    var theme: JanusTheme
    var existing: [String]
    var add: (String) -> Void

    var body: some View {
        Menu {
            let running = runningApps
            if running.isEmpty {
                Text("No other apps are running")
            } else {
                ForEach(running, id: \.bundleID) { app in
                    Button(app.name) { add(app.bundleID) }
                }
            }
            Divider()
            Button("Choose App…") { chooseApp() }
        } label: {
            Text("+ App")
                .janusFont(theme, .s, .emphasized)
                .foregroundStyle(theme.accent)
                .fixedSize()
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Suggest this profile first when a form opens in an app")
    }

    private var runningApps: [(name: String, bundleID: String)] {
        let ownID = Bundle.main.bundleIdentifier
        var seen: Set<String> = []
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> (name: String, bundleID: String)? in
                guard let bundleID = app.bundleIdentifier, bundleID != ownID,
                      !existing.contains(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame }),
                      seen.insert(bundleID).inserted
                else { return nil }
                return (app.localizedName ?? ProfileAppName.name(for: bundleID), bundleID)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.title = "Choose an App"
        panel.prompt = "Add"
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let bundleID = Bundle(url: url)?.bundleIdentifier
        else { return }
        add(bundleID)
    }
}

enum ProfileAppName {
    /// The installed app's name for a bundle identifier, or the identifier's last part.
    static func name(for bundleIdentifier: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            let name = FileManager.default.displayName(atPath: url.path)
            return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        }
        return bundleIdentifier.split(separator: ".").last.map(String.init) ?? bundleIdentifier
    }
}
