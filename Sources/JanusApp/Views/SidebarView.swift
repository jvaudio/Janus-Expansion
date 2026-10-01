import JanusCore
import SwiftUI
import UniformTypeIdentifiers

/// The floating glass sidebar: brand, library, folders, tag chips, channels, packages,
/// and the expansion card with the Settings row.
struct SidebarView: View {
    @EnvironmentObject private var store: JanusStore
    @EnvironmentObject private var updater: JanusUpdateController
    @Environment(\.colorScheme) private var colorScheme
    var hideSidebar: () -> Void

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                // The real traffic lights are positioned over this space.
                Color.clear
                    .frame(width: 12 * 3 + 8 * 2, height: 12)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                SidebarIconButton(systemImage: "sidebar.left", help: "Hide sidebar", theme: theme, action: hideSidebar)
            }
            .padding(.top, 15)
            .padding(.horizontal, 16)
            .padding(.bottom, 6)

            HStack(spacing: 11) {
                JanusLogoMark(theme: theme)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Janus")
                        .janusFont(theme, .l, .bold)
                        .janusTracking(-0.01, size: theme.size(.l))
                    Text("Personal library")
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                        .fixedSize()
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 10)
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
            .onboardingAnchor(.menuBar)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    librarySection(theme: theme)
                    PinnedSidebarSection(theme: theme)
                    SmartCollectionsSidebarSection(theme: theme)
                    foldersSection(theme: theme)
                    tagsSection(theme: theme)
                    channelsSection(theme: theme)
                    packagesSection(theme: theme)
                }
                .padding(.top, 2)
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.automatic)

            SidebarFooter(theme: theme)
        }
        .padding(1)
        .janusGlass(theme, cornerRadius: 18)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Library sidebar")
    }

    private var isAllSelected: Bool {
        store.selectedFolderID == nil
            && store.selectedTagID == nil
            && store.selectedPackageID == nil
            && store.selectedChannelID == nil
            && store.selectedSmartCollectionID == nil
    }

    private func librarySection(theme: JanusTheme) -> some View {
        VStack(spacing: 2) {
            SidebarRow(isSelected: isAllSelected, theme: theme, verticalPadding: 8) {
                store.selectAllSnippets()
            } content: {
                Image(systemName: "square.text.square")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 18, height: 18)
                Text("All Snippets")
                    .janusFont(theme, .m, isAllSelected ? .emphasized : .regular)
                    .lineLimit(1)
                Spacer(minLength: 4)
                CountBadge(count: store.library.snippets.count, isWarning: false, theme: theme)
            }

            let issueCount = store.libraryHealthIssues.count
            SidebarRow(isSelected: false, theme: theme, verticalPadding: 8) {
                store.showLibraryHealth()
            } content: {
                Image(systemName: "heart.text.square")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 18, height: 18)
                Text("Library Health")
                    .janusFont(theme, .m)
                    .lineLimit(1)
                Spacer(minLength: 4)
                CountBadge(count: issueCount, isWarning: issueCount > 0, theme: theme)
            }
            .onboardingAnchor(.libraryHealth)
            .accessibilityLabel("Library Health, \(issueCount) issues")

            RecentlyDeletedSidebarRow(theme: theme)
        }
    }

    private func foldersSection(theme: JanusTheme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(title: "Folders", theme: theme, addHelp: "New Folder") {
                store.createFolder()
            }
            VStack(spacing: 0) {
                ForEach(store.childFolders(of: nil)) { folder in
                    FolderRow(folder: folder, depth: 0, theme: theme)
                }
            }
        }
    }

    private func tagsSection(theme: JanusTheme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSectionHeader(title: "Tags", theme: theme, addHelp: "New Tag") {
                store.createTag()
            }
            FlowLayout(spacing: 6, rowSpacing: 6) {
                ForEach(store.library.manifest.tags) { tag in
                    TagChip(tag: tag, theme: theme)
                }
            }
            .padding(.horizontal, 8)
        }
    }

    @ViewBuilder
    private func channelsSection(theme: JanusTheme) -> some View {
        let summaries = store.channelSummaries
        if !summaries.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SidebarSectionHeader(title: "Channels", theme: theme)
                VStack(spacing: 0) {
                    ForEach(summaries) { summary in
                        ChannelRow(summary: summary, theme: theme)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func packagesSection(theme: JanusTheme) -> some View {
        let packages = store.library.manifest.packages
        if !packages.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SidebarSectionHeader(title: "Packages", theme: theme)
                VStack(spacing: 0) {
                    ForEach(packages) { package in
                        PackageRow(package: package, theme: theme)
                    }
                }
            }
        }
    }
}

// MARK: - Brand

/// The Janus mark: a rounded square with an accent border whose left half is filled.
struct JanusLogoMark: View {
    var theme: JanusTheme
    var baseSize: CGFloat = 32

    var body: some View {
        let size = theme.s(baseSize)
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(
                LinearGradient(
                    stops: [
                        .init(color: theme.accent, location: 0),
                        .init(color: theme.accent, location: 0.5),
                        .init(color: .clear, location: 0.5),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(theme.accent, lineWidth: 2)
            }
            .frame(width: size, height: size)
            .janusShadow(theme.accent.opacity(0.35), y: 2, blur: 10)
            .accessibilityHidden(true)
    }
}

// MARK: - Rows and headers

private struct SidebarIconButton: View {
    var systemImage: String
    var help: String
    var theme: JanusTheme
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(isHovered ? theme.text : theme.muted)
                .frame(width: 28, height: 26)
                .background(isHovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Section label with an optional trailing "+" (Folders, Tags).
struct SidebarSectionHeader: View {
    var title: String
    var theme: JanusTheme
    var addHelp: String?
    var add: (() -> Void)?

    init(title: String, theme: JanusTheme, addHelp: String? = nil, add: (() -> Void)? = nil) {
        self.title = title
        self.theme = theme
        self.addHelp = addHelp
        self.add = add
    }

    var body: some View {
        HStack(spacing: 0) {
            SectionLabel(text: title, theme: theme)
            Spacer(minLength: 0)
            if let add {
                Button(action: add) {
                    // `line-height: 1` at the `m` size sets the header's content height.
                    Text("+")
                        .janusFont(theme, .m, .semibold)
                        .foregroundStyle(theme.faint)
                        .frame(height: theme.size(.m))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(addHelp ?? "Add")
                .accessibilityLabel(addHelp ?? "Add")
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }
}

/// A sidebar row: padding 7–8 × 10, radius 10; selected rows use `tint`, hover uses `hover`.
struct SidebarRow<Content: View>: View {
    var isSelected: Bool
    var theme: JanusTheme
    var verticalPadding: CGFloat = 7
    var leadingPadding: CGFloat = 10
    var action: () -> Void
    @ViewBuilder var content: Content
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                content
            }
            .foregroundStyle(theme.text)
            .padding(.vertical, verticalPadding)
            .padding(.leading, leadingPadding)
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? theme.tint : (isHovered ? theme.hover : .clear))
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

struct CountBadge: View {
    var count: Int
    var isWarning: Bool
    var theme: JanusTheme

    var body: some View {
        Text("\(count)")
            .janusFont(theme, .xs, .semibold)
            .foregroundStyle(isWarning ? theme.warn : theme.faint)
            .padding(.horizontal, 8)
            .padding(.vertical, 1)
            .background(isWarning ? theme.warn.opacity(0.18) : .clear, in: Capsule(style: .continuous))
            .fixedSize()
    }
}

private struct FolderRow: View {
    @EnvironmentObject private var store: JanusStore
    var folder: SnippetFolder
    var depth: Int
    var theme: JanusTheme
    @State private var isRenaming = false
    @State private var draftName = ""
    @State private var isDropTarget = false
    @FocusState private var isNameFocused: Bool

    var body: some View {
        let isSelected = store.selectedFolderID == folder.id

        VStack(spacing: 0) {
            SidebarRow(isSelected: isSelected || isDropTarget, theme: theme, leadingPadding: 10 + CGFloat(depth * 14)) {
                store.selectFolder(folder.id)
            } content: {
                Image(systemName: "folder")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.accent)
                    .frame(width: 17, height: 17)
                if isRenaming {
                    TextField("Folder", text: $draftName)
                        .textFieldStyle(.plain)
                        .janusFont(theme, .m, .emphasized)
                        .focused($isNameFocused)
                        .onSubmit(commitRename)
                        .onExitCommand { isRenaming = false }
                } else {
                    Text(folder.name)
                        .janusFont(theme, .m, isSelected ? .emphasized : .regular)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text("\(snippetCount)")
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
            }
            .simultaneousGesture(TapGesture(count: 2).onEnded(beginRename))
            .contextMenu {
                Button("Rename Folder") { beginRename() }
                Button("Add Subfolder") {
                    store.createFolder(parentID: folder.id)
                }
                Divider()
                Button("Delete Folder", role: .destructive) {
                    store.deleteFolder(folder.id)
                }
            }
            .draggable(store.folderDragPayload(for: folder.id))
            .onDrop(of: [.text], isTargeted: $isDropTarget) { providers in
                handleDrop(providers)
            }
            .onChange(of: isNameFocused) { _, isFocused in
                if !isFocused, isRenaming {
                    commitRename()
                }
            }

            ForEach(store.childFolders(of: folder.id)) { child in
                FolderRow(folder: child, depth: depth + 1, theme: theme)
            }
        }
    }

    private var snippetCount: Int {
        store.library.snippets.filter { $0.folderID == folder.id }.count
    }

    private func beginRename() {
        draftName = folder.name
        isRenaming = true
        DispatchQueue.main.async {
            isNameFocused = true
        }
    }

    private func commitRename() {
        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != folder.name {
            store.renameFolder(folder.id, to: trimmed)
        }
        isRenaming = false
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadItem(forTypeIdentifier: UTType.text.identifier, options: nil) { item, _ in
            let value: String?
            if let data = item as? Data {
                value = String(data: data, encoding: .utf8)
            } else {
                value = item as? String
            }

            guard let value else { return }

            Task { @MainActor in
                if let id = store.folderID(fromDragPayload: value) {
                    store.moveFolder(id, toParent: folder.id)
                    return
                }

                let snippetIDs = store.snippetIDs(fromDragPayload: value)
                if !snippetIDs.isEmpty {
                    store.moveSnippetIDs(snippetIDs, toFolderID: folder.id)
                }
            }
        }
        return true
    }
}

/// Tags render as wrapping chips. Clicking the selected chip returns to All Snippets.
private struct TagChip: View {
    @EnvironmentObject private var store: JanusStore
    var tag: SnippetTag
    var theme: JanusTheme
    @State private var isHovered = false
    @State private var isDropTarget = false
    @State private var isRenaming = false
    @State private var draftName = ""
    @FocusState private var isNameFocused: Bool

    var body: some View {
        let isSelected = store.selectedTagID == tag.id

        Button {
            if isSelected {
                store.selectAllSnippets()
            } else {
                store.selectTag(tag.id)
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color(hex: tag.colorHex))
                    .frame(width: 9, height: 9)
                if isRenaming {
                    TextField("Tag", text: $draftName)
                        .textFieldStyle(.plain)
                        .janusFont(theme, .s)
                        .frame(minWidth: 40)
                        .fixedSize()
                        .focused($isNameFocused)
                        .onSubmit(commitRename)
                        .onExitCommand { isRenaming = false }
                } else {
                    Text(tag.name)
                        .janusFont(theme, .s)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .foregroundStyle(theme.text)
            .padding(.leading, 9)
            .padding(.trailing, 11)
            .padding(.vertical, 5)
            .background {
                Capsule(style: .continuous)
                    .fill(isSelected || isDropTarget ? theme.tint : (isHovered ? theme.hover : theme.surface))
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(isSelected || isDropTarget ? theme.tintLine : .clear, lineWidth: 1)
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Rename Tag") { beginRename() }
            Divider()
            Button("Delete Tag", role: .destructive) {
                store.deleteTag(tag.id)
            }
        }
        .onDrop(of: [.text], isTargeted: $isDropTarget) { providers in
            handleDrop(providers)
        }
        .onChange(of: isNameFocused) { _, isFocused in
            if !isFocused, isRenaming {
                commitRename()
            }
        }
        .accessibilityLabel("Tag \(tag.name)")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func beginRename() {
        draftName = tag.name
        isRenaming = true
        DispatchQueue.main.async {
            isNameFocused = true
        }
    }

    private func commitRename() {
        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != tag.name {
            store.renameTag(tag.id, to: trimmed)
        }
        isRenaming = false
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadItem(forTypeIdentifier: UTType.text.identifier, options: nil) { item, _ in
            let value: String?
            if let data = item as? Data {
                value = String(data: data, encoding: .utf8)
            } else {
                value = item as? String
            }

            guard let value else { return }

            Task { @MainActor in
                let snippetIDs = store.snippetIDs(fromDragPayload: value)
                guard !snippetIDs.isEmpty else { return }
                store.addTag(tag.id, to: snippetIDs)
            }
        }
        return true
    }
}

private struct ChannelRow: View {
    @EnvironmentObject private var store: JanusStore
    var summary: LibraryChannelSummary
    var theme: JanusTheme

    var body: some View {
        let isSelected = store.selectedChannelID == summary.channel.id

        SidebarRow(isSelected: isSelected, theme: theme) {
            store.selectChannel(summary.channel.id)
        } content: {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.muted)
                .frame(width: 17, height: 17)
            VStack(alignment: .leading, spacing: 0) {
                Text(summary.channel.name)
                    .janusFont(theme, .m, isSelected ? .emphasized : .regular)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(kindLine)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text("\(summary.snippetCount)")
                .janusFont(theme, .xs)
                .foregroundStyle(theme.faint)
        }
    }

    private var icon: String {
        switch summary.channel.kind {
        case .personal: "person.crop.circle"
        case .team: "person.2"
        case .package: "shippingbox"
        }
    }

    private var kindLine: String {
        let rights = summary.channel.editRights == .readWrite ? "read/write" : "read-only"
        return "\(summary.channel.kind.label) · \(rights)"
    }
}

private struct PackageRow: View {
    @EnvironmentObject private var store: JanusStore
    var package: PackageRecord
    var theme: JanusTheme

    var body: some View {
        let isSelected = store.selectedPackageID == package.id

        SidebarRow(isSelected: isSelected, theme: theme) {
            store.selectPackage(package.id)
        } content: {
            Image(systemName: "shippingbox")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.muted)
                .frame(width: 17, height: 17)
            Text(package.name)
                .janusFont(theme, .m, isSelected ? .emphasized : .regular)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text("\(snippetCount)")
                .janusFont(theme, .xs)
                .foregroundStyle(theme.faint)
        }
    }

    private var snippetCount: Int {
        store.library.snippets.filter { $0.packageProvenance?.packageID == package.id }.count
    }
}

// MARK: - Footer

private struct SidebarFooter: View {
    @EnvironmentObject private var store: JanusStore
    @EnvironmentObject private var updater: JanusUpdateController
    var theme: JanusTheme
    @State private var isSettingsHovered = false

    var body: some View {
        let isActive = store.library.manifest.settings.expansionEnabled

        VStack(spacing: 6) {
            HStack(spacing: 10) {
                PulsingDot(color: isActive ? theme.ok : theme.faint, isPulsing: isActive)
                VStack(alignment: .leading, spacing: 0) {
                    Text(isActive ? "Expansion active" : "Expansion paused")
                        .janusFont(theme, .s, .semibold)
                        .lineLimit(1)
                    Text(syncSummary)
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                JanusToggle(
                    isOn: Binding(
                        get: { store.library.manifest.settings.expansionEnabled },
                        set: { store.setExpansionEnabled($0) }
                    ),
                    theme: theme,
                    size: .small,
                    onColor: theme.ok,
                    accessibilityLabel: "Expansion"
                )
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button {
                SettingsOpener.open(store: store, updater: updater)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(theme.muted)
                        .frame(width: 18, height: 18)
                    Text("Settings")
                        .janusFont(theme, .m)
                    Spacer(minLength: 4)
                    Text("⌘,")
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                }
                .foregroundStyle(theme.text)
                .padding(.vertical, 9)
                .padding(.horizontal, 12)
                .background(isSettingsHovered ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { isSettingsHovered = $0 }
            .onboardingAnchor(.settings)
            .accessibilityLabel("Settings")
        }
        .padding(10)
        .overlay(alignment: .top) {
            Rectangle().fill(theme.line).frame(height: 1)
        }
    }

    private var syncSummary: String {
        switch store.syncState {
        case .synced: "Synced · just now"
        case .unsynced: "Unsynced changes"
        case .checking: "Checking sync…"
        case .syncing: "Syncing…"
        case .error: "Sync needs attention"
        case .notConfigured: "Sync not configured"
        }
    }
}
