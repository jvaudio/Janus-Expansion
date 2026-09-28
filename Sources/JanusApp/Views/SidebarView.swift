import JanusCore
import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    @EnvironmentObject private var store: JanusStore
    @EnvironmentObject private var updater: JanusUpdateController
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)

        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    SidebarSection("Library") {
                        SidebarNavigationRow(
                            title: "All Snippets",
                            icon: "line.3.horizontal",
                            count: store.library.snippets.count,
                            isSelected: store.selectedFolderID == nil && store.selectedTagID == nil && store.selectedPackageID == nil && store.selectedChannelID == nil,
                            theme: theme
                        ) {
                            store.selectAllSnippets()
                        }
                        SidebarNavigationRow(
                            title: "Library Health",
                            icon: "heart.text.square",
                            count: store.libraryHealthIssues.count,
                            isSelected: false,
                            theme: theme
                        ) {
                            store.showLibraryHealth()
                        }
                        .onboardingAnchor(.libraryHealth)
                        .accessibilityLabel("Library Health")
                    }

                    SidebarSection("Folders", trailingSystemImage: "plus") {
                        ForEach(store.childFolders(of: nil)) { folder in
                            FolderRow(folder: folder, depth: 0, theme: theme)
                        }
                    } trailingAction: {
                        store.createFolder()
                    }

                    SidebarSection("Tags", trailingSystemImage: "plus") {
                        ForEach(store.library.manifest.tags) { tag in
                            TagRow(tag: tag, theme: theme)
                        }
                    } trailingAction: {
                        store.createTag()
                    }

                    SidebarSection("Channels") {
                        ForEach(store.channelSummaries) { summary in
                            ChannelRow(summary: summary, theme: theme)
                        }
                    }

                    SidebarSection("Packages") {
                        ForEach(store.library.manifest.packages) { package in
                            PackageRow(package: package, theme: theme)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 18)
            }

            VStack(spacing: 0) {
                SyncStateIndicator(state: store.syncState, theme: theme)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)

                Button {
                    SettingsOpener.open(store: store, updater: updater)
                } label: {
                    Label("Settings", systemImage: "slider.horizontal.3")
                        .font(.callout.weight(.medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                }
                .buttonStyle(.plain)
                .onboardingAnchor(.settings)
                .accessibilityLabel("Settings")
            }
            .overlay(alignment: .top) {
                Rectangle().fill(theme.border).frame(height: 1)
            }
        }
        .background(theme.pane)
        .accessibilityLabel("Library sidebar")
    }
}

private struct ChannelRow: View {
    @EnvironmentObject private var store: JanusStore
    var summary: LibraryChannelSummary
    var theme: JanusTheme

    var body: some View {
        Button {
            store.selectChannel(summary.channel.id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.callout)
                    .foregroundStyle(theme.mutedText)
                    .frame(width: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text(summary.channel.name)
                        .font(.callout.weight(store.selectedChannelID == summary.channel.id ? .semibold : .regular))
                        .lineLimit(1)
                    Text(summary.channel.kind.label)
                        .font(.caption2)
                        .foregroundStyle(theme.subtleText)
                }
                Spacer()
                Text("\(summary.snippetCount)")
                    .font(.caption)
                    .foregroundStyle(theme.subtleText)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(store.selectedChannelID == summary.channel.id ? theme.selected : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var icon: String {
        switch summary.channel.kind {
        case .personal:
            return "person.crop.circle"
        case .team:
            return "person.2"
        case .package:
            return "shippingbox"
        }
    }
}

private struct PackageRow: View {
    @EnvironmentObject private var store: JanusStore
    var package: PackageRecord
    var theme: JanusTheme

    var body: some View {
        Button {
            store.selectPackage(package.id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "shippingbox")
                    .font(.callout)
                    .foregroundStyle(theme.mutedText)
                    .frame(width: 14)
                Text(package.name)
                    .font(.callout.weight(store.selectedPackageID == package.id ? .semibold : .regular))
                    .lineLimit(1)
                Spacer()
                Text("\(snippetCount)")
                    .font(.caption)
                    .foregroundStyle(theme.subtleText)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(store.selectedPackageID == package.id ? theme.selected : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var snippetCount: Int {
        store.library.snippets.filter { $0.packageProvenance?.packageID == package.id }.count
    }
}

private struct SidebarSection<Content: View>: View {
    var title: String
    var trailingSystemImage: String?
    var trailingAction: (() -> Void)?
    @ViewBuilder var content: Content

    init(_ title: String, trailingSystemImage: String? = nil, @ViewBuilder content: () -> Content, trailingAction: (() -> Void)? = nil) {
        self.title = title
        self.trailingSystemImage = trailingSystemImage
        self.trailingAction = trailingAction
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title.uppercased())
                    .font(.caption.weight(.semibold))
                    .tracking(1.4)
                    .foregroundStyle(.secondary)
                Spacer()
                if let trailingSystemImage, let trailingAction {
                    Button(action: trailingAction) {
                        Image(systemName: trailingSystemImage)
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 3) {
                content
            }
        }
    }
}

private struct SidebarNavigationRow: View {
    var title: String
    var icon: String
    var count: Int
    var isSelected: Bool
    var theme: JanusTheme
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.callout)
                    .frame(width: 16)
                Text(title)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                Spacer()
                Text("\(count)")
                    .font(.callout)
                    .foregroundStyle(isSelected ? Color.primary.opacity(0.75) : theme.subtleText)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(isSelected ? theme.selected : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct TagRow: View {
    @EnvironmentObject private var store: JanusStore
    var tag: SnippetTag
    var theme: JanusTheme

    var body: some View {
        HStack(spacing: 9) {
            Circle()
                .fill(Color(hex: tag.colorHex))
                .frame(width: 10, height: 10)

            TextField("Tag", text: Binding(
                get: { tag.name },
                set: { value in store.renameTag(tag.id, to: value) }
            ))
            .font(.callout.weight(store.selectedTagID == tag.id ? .semibold : .regular))
            .textFieldStyle(.plain)
            .foregroundStyle(Color.primary)

            Spacer()

            Text("\(snippetCount)")
                .font(.callout)
                .foregroundStyle(theme.subtleText)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(store.selectedTagID == tag.id ? theme.selected : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            store.selectTag(tag.id)
        }
        .contextMenu {
            Button("Delete Tag", role: .destructive) {
                store.deleteTag(tag.id)
            }
        }
        .onDrop(of: [.text], isTargeted: nil) { providers in
            handleDrop(providers)
        }
    }

    private var snippetCount: Int {
        store.library.snippets.filter { $0.tagIDs.contains(tag.id) }.count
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

private struct FolderRow: View {
    @EnvironmentObject private var store: JanusStore
    var folder: SnippetFolder
    var depth: Int
    var theme: JanusTheme

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .font(.callout)
                    .foregroundStyle(theme.mutedText)
                    .frame(width: 16)

                TextField("Folder", text: Binding(
                    get: { folder.name },
                    set: { value in store.renameFolder(folder.id, to: value) }
                ))
                .font(.callout.weight(store.selectedFolderID == folder.id ? .semibold : .regular))
                .textFieldStyle(.plain)

                Spacer()

                Text("\(snippetCount)")
                    .font(.callout)
                    .foregroundStyle(theme.subtleText)
            }
            .padding(.leading, CGFloat(depth * 14) + 9)
            .padding(.trailing, 9)
            .padding(.vertical, 7)
            .background(store.selectedFolderID == folder.id ? theme.selected : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture {
                store.selectFolder(folder.id)
            }
            .contextMenu {
                Button("Add Subfolder") {
                    store.createFolder(parentID: folder.id)
                }

                Button("Delete Folder", role: .destructive) {
                    store.deleteFolder(folder.id)
                }
            }
            .draggable(store.folderDragPayload(for: folder.id))
            .onDrop(of: [.text], isTargeted: nil) { providers in
                handleDrop(providers)
            }

            ForEach(store.childFolders(of: folder.id)) { child in
                FolderRow(folder: child, depth: depth + 1, theme: theme)
            }
        }
    }

    private var snippetCount: Int {
        store.library.snippets.filter { $0.folderID == folder.id }.count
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

private struct SyncStateIndicator: View {
    var state: GitHubSyncState
    var theme: JanusTheme

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(indicatorColor)
                .frame(width: 9, height: 9)
                .shadow(color: indicatorColor.opacity(0.5), radius: 3)
            Text(state.label)
                .font(.callout)
                .foregroundStyle(theme.mutedText)
                .lineLimit(1)
            Spacer()
            Text("just now")
                .font(.caption2)
                .foregroundStyle(theme.subtleText)
        }
        .help(state.label)
    }

    private var indicatorColor: Color {
        switch state {
        case .synced:
            return .green
        case .unsynced:
            return .orange
        case .syncing, .checking:
            return .blue
        case .error:
            return .red
        case .notConfigured:
            return .secondary
        }
    }
}
