import AppKit
import JanusCore
import SwiftUI

struct SnippetListView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let visibleSnippets = store.visibleSnippets
        let visibleSnippetIDs = visibleSnippets.map(\.id)

        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(selectedFolderName)
                    .font(.headline.weight(.semibold))
                Text("\(visibleSnippets.count) items")
                    .font(.caption)
                    .foregroundStyle(theme.subtleText)
                if store.selectedSnippetCount > 1 {
                    Text("\(store.selectedSnippetCount) selected")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accent)
                }
                Spacer()
                Menu {
                    ForEach(SnippetSortOption.allCases) { option in
                        Button {
                            store.snippetSortOption = option
                        } label: {
                            Label(option.label, systemImage: store.snippetSortOption == option ? "checkmark" : option.systemImage)
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.caption)
                        .foregroundStyle(theme.subtleText)
                }
                .buttonStyle(.borderless)
                .menuStyle(.borderlessButton)
                .help("Sort snippets by \(store.snippetSortOption.label.lowercased())")
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 10)

            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(visibleSnippets) { snippet in
                        SnippetCard(
                            snippet: snippet,
                            isSelected: store.selectedSnippetIDs.contains(snippet.id),
                            isPrimarySelection: store.selectedSnippetID == snippet.id,
                            theme: theme,
                            folderName: folderName(for: snippet),
                            tagColors: tagColors(for: snippet),
                            defaultPrefix: store.library.manifest.settings.defaultPrefix
                        ) {
                            let modifiers = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
                            store.selectSnippet(
                                snippet.id,
                                allowingMultiple: modifiers.contains(.command),
                                selectingRange: modifiers.contains(.shift),
                                visibleSnippetIDs: visibleSnippetIDs
                            )
                        }
                        .contextMenu {
                            SnippetOrganizationContextMenu(snippetID: snippet.id)
                        }
                        .draggable(store.snippetDragPayload(for: snippet.id))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }
            .scrollContentBackground(.hidden)
        }
        .background(theme.background)
        .accessibilityLabel("Snippet list")
        .safeAreaInset(edge: .bottom) {
            ConflictStrip(report: store.conflictReport, theme: theme)
        }
    }

    private var selectedFolderName: String {
        if let selectedPackageID = store.selectedPackageID,
            let package = store.library.manifest.packages.first(where: { $0.id == selectedPackageID }) {
            return package.title
        }

        if let tag = store.selectedTag {
            return tag.name
        }

        if let channel = store.selectedChannel {
            return channel.name
        }

        guard let selectedFolderID = store.selectedFolderID,
              let folder = store.library.manifest.folders.first(where: { $0.id == selectedFolderID })
        else {
            return "All Snippets"
        }
        return folder.name
    }

    private func folderName(for snippet: Snippet) -> String {
        guard let folderID = snippet.folderID,
              let folder = store.library.manifest.folders.first(where: { $0.id == folderID })
        else {
            return "Unfiled"
        }
        return folder.name
    }

    private func tagColors(for snippet: Snippet) -> [Color] {
        store.library.manifest.tags
            .filter { snippet.tagIDs.contains($0.id) }
            .map { Color(hex: $0.colorHex) }
    }
}

private struct SnippetCard: View {
    var snippet: Snippet
    var isSelected: Bool
    var isPrimarySelection: Bool
    var theme: JanusTheme
    var folderName: String
    var tagColors: [Color]
    var defaultPrefix: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(snippet.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    LegacyListTrustBadge(trust: snippet.trust)
                }

                HStack(spacing: 6) {
                    ForEach(snippet.triggers.prefix(2)) { trigger in
                        Text(CompiledSnippetMatcher.effectiveTrigger(trigger, defaultPrefix: defaultPrefix))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(theme.accent.opacity(0.18), in: Capsule())
                    }

                    if let firstLine = snippet.markdown.split(separator: "\n").first {
                        Text(firstLine)
                            .font(.caption)
                            .foregroundStyle(theme.mutedText)
                            .lineLimit(1)
                    }
                }

                HStack {
                    Text(folderName)
                        .font(.caption2)
                        .foregroundStyle(theme.subtleText)
                    Spacer()
                    HStack(spacing: 5) {
                        ForEach(Array(tagColors.enumerated()), id: \.offset) { _, color in
                            Circle()
                                .fill(color)
                                .frame(width: 7, height: 7)
                        }
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .background(isSelected ? theme.selected : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(isPrimarySelection ? theme.accent.opacity(0.75) : (isSelected ? theme.accent.opacity(0.35) : Color.clear), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct SnippetOrganizationContextMenu: View {
    @EnvironmentObject private var store: JanusStore
    var snippetID: UUID

    var body: some View {
        let targetIDs = store.activeSnippetIDs(for: snippetID)

        Menu("Move to Folder") {
            Button("Unfiled") {
                store.moveSnippetIDs(targetIDs, toFolderID: nil)
            }

            Divider()

            FolderMoveMenuItems(parentID: nil, targetIDs: targetIDs)
        }

        Menu("Add Tag") {
            ForEach(store.library.manifest.tags) { tag in
                Button(tag.name) {
                    store.addTag(tag.id, to: targetIDs)
                }
            }
        }

        Menu("Remove Tag") {
            ForEach(store.library.manifest.tags) { tag in
                Button(tag.name) {
                    store.removeTag(tag.id, from: targetIDs)
                }
                .disabled(!targetIDs.contains { snippetID in
                    store.library.snippets.first { $0.id == snippetID }?.tagIDs.contains(tag.id) == true
                })
            }
        }

        Divider()

        Button(role: .destructive) {
            store.deleteSnippetIDs(targetIDs)
        } label: {
            Text(targetIDs.count == 1 ? "Delete Snippet" : "Delete \(targetIDs.count) Snippets")
        }
    }
}

private struct FolderMoveMenuItems: View {
    @EnvironmentObject private var store: JanusStore
    var parentID: UUID?
    var targetIDs: Set<UUID>

    var body: some View {
        ForEach(store.childFolders(of: parentID)) { folder in
            FolderMoveMenuItem(folder: folder, targetIDs: targetIDs)
        }
    }
}

private struct FolderMoveMenuItem: View {
    @EnvironmentObject private var store: JanusStore
    var folder: SnippetFolder
    var targetIDs: Set<UUID>

    var body: some View {
        let children = store.childFolders(of: folder.id)

        if children.isEmpty {
            Button(folder.name) {
                store.moveSnippetIDs(targetIDs, toFolderID: folder.id)
            }
        } else {
            Menu(folder.name) {
                Button("Move Here") {
                    store.moveSnippetIDs(targetIDs, toFolderID: folder.id)
                }

                Divider()

                ForEach(children) { child in
                    FolderMoveMenuItem(folder: child, targetIDs: targetIDs)
                }
            }
        }
    }
}

private extension SnippetSortOption {
    var label: String {
        switch self {
        case .updatedNewest:
            return "Recently Updated"
        case .nameAscending:
            return "Name"
        case .folderAscending:
            return "Folder"
        case .tagAscending:
            return "Tag"
        case .triggerAscending:
            return "Trigger"
        case .trustAscending:
            return "Trust Status"
        }
    }

    var systemImage: String {
        switch self {
        case .updatedNewest:
            return "clock.arrow.circlepath"
        case .nameAscending:
            return "textformat"
        case .folderAscending:
            return "folder"
        case .tagAscending:
            return "tag"
        case .triggerAscending:
            return "keyboard"
        case .trustAscending:
            return "shield"
        }
    }
}

private struct LegacyListTrustBadge: View {
    var trust: TrustState

    var body: some View {
        Text(label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }

    private var label: String {
        switch trust {
        case .trusted: "Trusted"
        case .untrusted: "Blocked"
        case .packageReviewRequired: "Review"
        case .disabled: "Off"
        }
    }

    private var color: Color {
        switch trust {
        case .trusted: .green
        case .untrusted: .red
        case .packageReviewRequired: .orange
        case .disabled: .secondary
        }
    }
}

private struct ConflictStrip: View {
    var report: ConflictReport
    var theme: JanusTheme

    var body: some View {
        if report.triggerConflicts.isEmpty && report.tagColorIssues.isEmpty && report.bestEffortShortcutWarnings.isEmpty {
            EmptyView()
        } else {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                Text("\(report.triggerConflicts.count) trigger conflicts · \(report.bestEffortShortcutWarnings.count) best-effort shortcut warnings")
                    .lineLimit(1)
                Spacer()
            }
            .font(.caption)
            .padding(8)
            .background(theme.elevated)
        }
    }
}
