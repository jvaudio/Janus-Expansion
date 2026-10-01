import JanusCore
import SwiftUI

/// Sidebar → Pinned: favorite snippets; ⌃1…⌃9 insert them in order. Hidden when nothing is pinned.
struct PinnedSidebarSection: View {
    @EnvironmentObject private var store: JanusStore
    var theme: JanusTheme

    var body: some View {
        let pinned = store.pinnedSnippets
        if !pinned.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    SectionLabel(text: "Pinned", theme: theme)
                    Spacer(minLength: 8)
                    if let range = PinnedSnippetService.shortcutRangeLabel(count: pinned.count) {
                        Text(range)
                            .janusFont(theme, .xs, .medium)
                            .janusTracking(0.04, size: theme.size(.xs))
                            .foregroundStyle(theme.faint)
                            .lineLimit(1)
                            .fixedSize()
                            .accessibilityLabel("Control 1 through \(min(pinned.count, PinnedSnippetService.maximumShortcuts)) insert pinned snippets")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 6)

                VStack(spacing: 0) {
                    ForEach(Array(pinned.enumerated()), id: \.element.id) { offset, snippet in
                        PinnedRow(snippet: snippet, shortcutNumber: offset < PinnedSnippetService.maximumShortcuts ? offset + 1 : nil, theme: theme)
                    }
                }
            }
        }
    }
}

private struct PinnedRow: View {
    @EnvironmentObject private var store: JanusStore
    var snippet: Snippet
    var shortcutNumber: Int?
    var theme: JanusTheme

    var body: some View {
        let trigger = SnippetDisplay.primaryTrigger(snippet, defaultPrefix: store.library.manifest.settings.defaultPrefix)

        SidebarRow(isSelected: false, theme: theme) {
            store.selectAllSnippets()
            store.selectSnippet(snippet.id)
        } content: {
            JanusGlyphView(glyph: .star, size: 15)
                .foregroundStyle(theme.accent)
            Text(snippet.title.isEmpty ? "Untitled" : snippet.title)
                .janusFont(theme, .m)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: trigger)
                .janusFont(theme, .xs, mono: true)
                .foregroundStyle(theme.muted)
                .lineLimit(1)
                .fixedSize()
        }
        .contextMenu {
            Button("Unpin") {
                store.togglePinned(snippet.id)
            }
        }
        .accessibilityLabel(accessibilityText(trigger: trigger))
    }

    private func accessibilityText(trigger: String) -> String {
        var parts = ["Pinned: \(snippet.title)", trigger]
        if let shortcutNumber {
            parts.append("Control \(shortcutNumber)")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Sidebar → Smart Collections: saved filters with an optional expansion prefix.
struct SmartCollectionsSidebarSection: View {
    @EnvironmentObject private var store: JanusStore
    var theme: JanusTheme
    @State private var isCreating = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                SectionLabel(text: "Smart Collections", theme: theme)
                Spacer(minLength: 0)
                Button {
                    isCreating = true
                } label: {
                    Text("+")
                        .janusFont(theme, .m, .semibold)
                        .foregroundStyle(theme.faint)
                        .frame(height: theme.size(.m))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("New Smart Collection")
                .accessibilityLabel("New Smart Collection")
                .popover(isPresented: $isCreating, arrowEdge: .trailing) {
                    SmartCollectionEditor(existing: nil, theme: theme) {
                        isCreating = false
                    }
                    .environmentObject(store)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)

            VStack(spacing: 0) {
                ForEach(store.library.manifest.smartCollections) { collection in
                    SmartCollectionRow(collection: collection, theme: theme)
                }
            }
        }
    }
}

private struct SmartCollectionRow: View {
    @EnvironmentObject private var store: JanusStore
    var collection: SmartCollection
    var theme: JanusTheme
    @State private var isEditing = false

    var body: some View {
        let isSelected = store.selectedSmartCollectionID == collection.id
        let count = SmartCollectionService.snippets(in: collection, library: store.library).count
        let summary = SmartCollectionService.summary(for: collection.rule, library: store.library)

        SidebarRow(isSelected: isSelected, theme: theme) {
            store.selectSmartCollection(collection.id)
        } content: {
            JanusGlyphView(glyph: .funnel, size: 16)
                .foregroundStyle(theme.accent)
            VStack(alignment: .leading, spacing: 0) {
                Text(collection.name.isEmpty ? "Untitled" : collection.name)
                    .janusFont(theme, .m, isSelected ? .emphasized : .regular)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(summary)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let prefix = collection.prefix, !prefix.isEmpty {
                SmartPrefixKeycap(text: prefix, theme: theme)
            }
            Text("\(count)")
                .janusFont(theme, .xs)
                .foregroundStyle(theme.faint)
                .lineLimit(1)
                .fixedSize()
        }
        .contextMenu {
            Button("Edit Smart Collection…") {
                isEditing = true
            }
            Divider()
            Button("Delete Smart Collection", role: .destructive) {
                store.deleteSmartCollection(collection.id)
            }
        }
        .popover(isPresented: $isEditing, arrowEdge: .trailing) {
            SmartCollectionEditor(existing: collection, theme: theme) {
                isEditing = false
            }
            .environmentObject(store)
        }
        .accessibilityLabel("\(collection.name), \(summary), \(count) snippets")
    }
}

/// The collection prefix: SF Mono `xs` 650, padding 1×7, radius 6, `key` fill, 1pt `keyBorder`.
private struct SmartPrefixKeycap: View {
    var text: String
    var theme: JanusTheme

    var body: some View {
        Text(verbatim: text)
            .janusFont(theme, .xs, .emphasized, mono: true)
            .foregroundStyle(theme.text)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(theme.key)
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(theme.keyBorder, lineWidth: 1)
                    }
            }
            .accessibilityLabel("Prefix \(text)")
    }
}

// MARK: - Editor

/// A compact editor for a smart collection: name, conditions over tag, folder, app, channel,
/// trust, review status, and usage; all or any; and an optional expansion prefix.
private struct SmartCollectionEditor: View {
    @EnvironmentObject private var store: JanusStore
    var existing: SmartCollection?
    var theme: JanusTheme
    var done: () -> Void

    @State private var name = ""
    @State private var conditions: [SmartCollectionCondition] = []
    @State private var matchesAll = true
    @State private var prefix = ""
    @State private var didLoad = false

    var body: some View {
        let rule = SmartCollectionRule(conditions: conditions, matchesAll: matchesAll)
        let draft = SmartCollection(id: existing?.id ?? UUID(), name: name, rule: rule)
        let count = SmartCollectionService.snippets(in: draft, library: store.library).count
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixIsValid = prefix.trimmingCharacters(in: .whitespaces).isEmpty || SmartCollectionEditing.normalizedPrefix(prefix) != nil

        VStack(alignment: .leading, spacing: 16) {
            Text(existing == nil ? "New Smart Collection" : "Edit Smart Collection")
                .janusFont(theme, .l, .bold)

            SheetTextField(label: "Name", placeholder: "Mail Replies", text: $name, theme: theme, verticalPadding: 8, horizontalPadding: 12, cornerRadius: 10)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text("Match")
                        .janusFont(theme, .xs, .emphasized)
                        .foregroundStyle(theme.faint)
                    FullWidthSegmented(
                        options: [
                            SegmentOption(value: true, label: "All conditions"),
                            SegmentOption(value: false, label: "Any condition")
                        ],
                        selection: $matchesAll,
                        theme: theme,
                        accessibilityLabel: "Match"
                    )
                }

                VStack(spacing: 6) {
                    ForEach(conditions.indices, id: \.self) { index in
                        ConditionEditorRow(
                            condition: Binding(
                                get: { conditions.indices.contains(index) ? conditions[index] : .hasAction },
                                set: { if conditions.indices.contains(index) { conditions[index] = $0 } }
                            ),
                            theme: theme
                        ) {
                            if conditions.indices.contains(index) {
                                conditions.remove(at: index)
                            }
                        }
                    }
                }

                Menu {
                    ForEach(SmartCollectionConditionKind.allCases) { kind in
                        if let condition = kind.defaultCondition(in: store.library) {
                            Button(kind.label) {
                                conditions.append(condition)
                            }
                        }
                    }
                } label: {
                    Text("+ Add Condition")
                        .janusFont(theme, .xs, .emphasized)
                        .foregroundStyle(theme.accent)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Add Condition")

                Text(conditions.isEmpty ? "No conditions: every snippet matches." : SmartCollectionService.summary(for: rule, library: store.library))
                    .janusFont(theme, .xs, lineHeight: 1.4)
                    .foregroundStyle(theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("Expansion prefix (optional)")
                    .janusFont(theme, .xs, .emphasized)
                    .foregroundStyle(theme.faint)
                KeycapInputField(
                    text: $prefix,
                    theme: theme,
                    style: .s,
                    cornerRadius: 8,
                    horizontalPadding: 10,
                    verticalPadding: 6,
                    accessibilityLabel: "Expansion prefix"
                )
                .frame(width: 110)
                Text(prefixIsValid
                     ? "Snippets here also expand as prefix + trigger, like ;m + sig."
                     : "A prefix can't contain spaces.")
                    .janusFont(theme, .xs, lineHeight: 1.4)
                    .foregroundStyle(prefixIsValid ? theme.faint : theme.bad)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Text("\(count) \(count == 1 ? "snippet" : "snippets") match")
                    .janusFont(theme, .xs, .semibold)
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button("Cancel", action: done)
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .surface, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 7))
                    .keyboardShortcut(.cancelAction)
                Button(existing == nil ? "Create" : "Save") {
                    store.saveSmartCollection(SmartCollection(
                        id: existing?.id ?? UUID(),
                        name: trimmedName,
                        rule: rule,
                        prefix: SmartCollectionEditing.normalizedPrefix(prefix)
                    ))
                    done()
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .s, weight: .emphasized, horizontalPadding: 16, verticalPadding: 7))
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedName.isEmpty || !prefixIsValid)
            }
        }
        .padding(18)
        .frame(width: 380)
        .foregroundStyle(theme.text)
        .onAppear(perform: load)
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        if let existing {
            name = existing.name
            conditions = existing.rule.conditions
            matchesAll = existing.rule.matchesAll
            prefix = existing.prefix ?? ""
        } else if let condition = SmartCollectionConditionKind.tag.defaultCondition(in: store.library) {
            conditions = [condition]
        }
    }
}

/// One condition: its kind, its value, and a remove button.
private struct ConditionEditorRow: View {
    @EnvironmentObject private var store: JanusStore
    @Binding var condition: SmartCollectionCondition
    var theme: JanusTheme
    var remove: () -> Void

    var body: some View {
        let kind = SmartCollectionConditionKind(condition)

        HStack(spacing: 6) {
            EditorMenu(label: kind.label, theme: theme) {
                ForEach(SmartCollectionConditionKind.allCases) { option in
                    if let replacement = option.defaultCondition(in: store.library) {
                        Button(option.label) {
                            if option != kind {
                                condition = replacement
                            }
                        }
                    }
                }
            }

            valueMenu

            Spacer(minLength: 0)

            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(theme.muted)
                    .frame(width: 22, height: 22)
                    .background(theme.surface, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Remove Condition")
            .accessibilityLabel("Remove Condition")
        }
    }

    @ViewBuilder
    private var valueMenu: some View {
        let library = store.library
        switch condition {
        case let .tag(tagID):
            EditorMenu(label: library.manifest.tags.first { $0.id == tagID }?.name ?? "Tag", theme: theme) {
                ForEach(library.manifest.tags) { tag in
                    Button(tag.name) { condition = .tag(tag.id) }
                }
            }
        case let .folder(folderID):
            EditorMenu(label: library.manifest.folders.first { $0.id == folderID }?.name ?? "Folder", theme: theme) {
                ForEach(library.manifest.folders) { folder in
                    Button(folder.name) { condition = .folder(folder.id) }
                }
            }
        case let .app(bundleIdentifier):
            EditorMenu(label: SmartCollectionService.appName(forBundleIdentifier: bundleIdentifier), theme: theme) {
                ForEach(appChoices(including: bundleIdentifier), id: \.self) { app in
                    Button(SmartCollectionService.appName(forBundleIdentifier: app)) { condition = .app(app) }
                }
            }
        case let .channel(channelID):
            EditorMenu(label: library.manifest.channels.first { $0.id == channelID }?.name ?? "Channel", theme: theme) {
                ForEach(library.manifest.channels) { channel in
                    Button(channel.name) { condition = .channel(channel.id) }
                }
            }
        case let .trust(states):
            EditorMenu(label: states.first.map(trustLabel) ?? "Review", theme: theme) {
                ForEach([TrustState.trusted, .packageReviewRequired, .untrusted, .disabled], id: \.self) { state in
                    Button(trustLabel(state)) { condition = .trust([state]) }
                }
            }
        case let .unusedForDays(days):
            EditorMenu(label: "\(days) days", theme: theme) {
                ForEach(SmartCollectionEditing.unusedDayChoices, id: \.self) { value in
                    Button("\(value) days") { condition = .unusedForDays(value) }
                }
            }
        case let .usedAtLeast(count):
            EditorMenu(label: "\(count) \(count == 1 ? "time" : "times")", theme: theme) {
                ForEach(SmartCollectionEditing.usageCountChoices, id: \.self) { value in
                    Button("\(value) \(value == 1 ? "time" : "times")") { condition = .usedAtLeast(value) }
                }
            }
        case .hasAction, .reviewPending:
            EmptyView()
        }
    }

    private func appChoices(including current: String) -> [String] {
        var apps = SmartCollectionEditing.knownApps(in: store.library)
        for common in ["com.apple.mail", "com.apple.MobileSMS", "com.tinyspeck.slackmacgap", "com.apple.Notes", "com.microsoft.Outlook", "com.apple.Safari"]
        where !apps.contains(where: { $0.caseInsensitiveCompare(common) == .orderedSame }) {
            apps.append(common)
        }
        if !apps.contains(where: { $0.caseInsensitiveCompare(current) == .orderedSame }) {
            apps.insert(current, at: 0)
        }
        return apps
    }

    private func trustLabel(_ trust: TrustState) -> String {
        switch trust {
        case .trusted: "Trusted"
        case .packageReviewRequired: "Review"
        case .untrusted: "Blocked"
        case .disabled: "Off"
        }
    }
}

/// An outline capsule menu: `xs` 650 label and a small chevron.
private struct EditorMenu<Content: View>: View {
    var label: String
    var theme: JanusTheme
    @ViewBuilder var content: Content

    var body: some View {
        Menu {
            content
        } label: {
            HStack(spacing: 4) {
                Text(label)
                    .janusFont(theme, .xs, .emphasized)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(theme.muted)
            }
            .foregroundStyle(theme.text)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background {
                Capsule(style: .continuous)
                    .strokeBorder(theme.line, lineWidth: 1)
            }
            .contentShape(Capsule(style: .continuous))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}
