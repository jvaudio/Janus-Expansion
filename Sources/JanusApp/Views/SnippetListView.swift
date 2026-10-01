import AppKit
import JanusCore
import SwiftUI

/// The List view's snippet column: sort header, snippet rows, and the conflict strip.
struct SnippetListView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var entranceStamp = Date()

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let visibleSnippets = store.visibleSnippets
        let visibleSnippetIDs = visibleSnippets.map(\.id)

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SectionLabel(text: "Sorted by", theme: theme)
                Menu {
                    ForEach(SnippetSortOption.allCases) { option in
                        Button {
                            store.snippetSortOption = option
                        } label: {
                            Label(option.label, systemImage: store.snippetSortOption == option ? "checkmark" : option.systemImage)
                        }
                    }
                } label: {
                    Text("\(store.snippetSortOption.label) ▾")
                        .janusFont(theme, .xs, .semibold)
                        .foregroundStyle(theme.accent)
                        .lineLimit(1)
                        .fixedSize()
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Sort snippets by \(store.snippetSortOption.label.lowercased())")
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
            .padding(.horizontal, 10)
            .padding(.bottom, 10)

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(Array(visibleSnippets.enumerated()), id: \.element.id) { index, snippet in
                        SnippetListRow(
                            snippet: snippet,
                            isSelected: store.selectedSnippetIDs.contains(snippet.id),
                            theme: theme
                        ) {
                            let modifiers = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
                            store.selectSnippet(
                                snippet.id,
                                allowingMultiple: modifiers.contains(.command),
                                selectingRange: modifiers.contains(.shift),
                                visibleSnippetIDs: visibleSnippetIDs
                            )
                        }
                        .janusEntrance(.row, index: index, stamp: entranceStamp)
                        .contextMenu {
                            SnippetOrganizationContextMenu(snippetID: snippet.id)
                        }
                        .draggable(store.snippetDragPayload(for: snippet.id))
                    }

                    if visibleSnippets.isEmpty {
                        Text(emptyMessage)
                            .janusFont(theme, .m)
                            .foregroundStyle(theme.muted)
                            .multilineTextAlignment(.center)
                            .padding(.vertical, 40)
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity)
                    }
                }
                .id(filterKey)
                .padding(.horizontal, 4)
                .padding(.bottom, 10)
            }
            .scrollIndicators(.automatic)

            ConflictStrip(report: store.conflictReport, theme: theme) {
                store.showLibraryHealth()
            }
        }
        .onChange(of: filterKey) { _, _ in
            entranceStamp = Date()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Snippet list")
    }

    private var filterKey: String {
        [
            store.selectedFolderID?.uuidString ?? "",
            store.selectedTagID?.uuidString ?? "",
            store.selectedChannelID?.uuidString ?? "",
            store.selectedPackageID?.uuidString ?? "",
            store.searchText,
            store.snippetSortOption.rawValue
        ].joined(separator: "|")
    }

    private var emptyMessage: String {
        let query = store.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? "No snippets here yet." : "No snippets match “\(query)”."
    }
}

/// A list row: title + trust badge, keycap → rendered preview, then "Folder · Mode" and tag dots.
private struct SnippetListRow: View {
    @EnvironmentObject private var store: JanusStore
    var snippet: Snippet
    var isSelected: Bool
    var theme: JanusTheme
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(snippet.title)
                        .janusFont(theme, .l, .emphasized)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    TrustBadge(trust: snippet.trust, theme: theme)
                }

                HStack(spacing: 8) {
                    Keycap(text: trigger, size: .s, theme: theme)
                        .layoutPriority(2)
                    TwinArrow(size: 14, color: theme.faint)
                    Text(preview)
                        .janusFont(theme, .s)
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.top, 9)

                HStack(spacing: 8) {
                    Text("\(folderName) · \(snippet.insertionMode.label)")
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                        .lineLimit(1)
                        .fixedSize()
                    Spacer(minLength: 0)
                    ForEach(tagColors, id: \.self) { hex in
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 8, height: 8)
                    }
                }
                .padding(.top, 10)
            }
            .foregroundStyle(theme.text)
            .padding(.vertical, 14)
            .padding(.horizontal, 15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isSelected ? theme.tint : (isHovered ? theme.hover : .clear))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? theme.tintLine : .clear, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .animation(.easeOut(duration: 0.15), value: isSelected)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(snippet.title), \(trigger), \(snippet.trust.badgeLabel)")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var trigger: String {
        SnippetDisplay.primaryTrigger(snippet, defaultPrefix: store.library.manifest.settings.defaultPrefix)
    }

    private var preview: String {
        SnippetDisplay.singleLine(SnippetDisplay.rendered(snippet, library: store.library))
    }

    private var folderName: String {
        guard let folderID = snippet.folderID,
              let folder = store.library.manifest.folders.first(where: { $0.id == folderID })
        else {
            return "Unfiled"
        }
        return folder.name
    }

    private var tagColors: [String] {
        store.library.manifest.tags
            .filter { snippet.tagIDs.contains($0.id) }
            .map(\.colorHex)
    }
}

/// The warning strip under the list; tapping it opens Library Health.
private struct ConflictStrip: View {
    var report: ConflictReport
    var theme: JanusTheme
    var open: () -> Void

    var body: some View {
        if report.triggerConflicts.isEmpty && report.tagColorIssues.isEmpty && report.bestEffortShortcutWarnings.isEmpty {
            EmptyView()
        } else {
            Button(action: open) {
                HStack(spacing: 9) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(summary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Review ›")
                        .lineLimit(1)
                        .fixedSize()
                }
                .janusFont(theme, .xs, .semibold)
                .foregroundStyle(theme.warn)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .background(theme.warn.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 4)
            .padding(.bottom, 2)
            .help("Open Library Health")
            .accessibilityLabel("\(summary). Review in Library Health")
        }
    }

    private var summary: String {
        var parts = [
            plural(report.triggerConflicts.count, "trigger conflict"),
            plural(report.bestEffortShortcutWarnings.count, "best-effort shortcut warning")
        ]
        if !report.tagColorIssues.isEmpty {
            parts.append(plural(report.tagColorIssues.count, "tag color issue"))
        }
        return parts.joined(separator: " · ")
    }

    private func plural(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }
}

struct SnippetOrganizationContextMenu: View {
    @EnvironmentObject private var store: JanusStore
    var snippetID: UUID

    var body: some View {
        let targetIDs = store.activeSnippetIDs(for: snippetID)
        let allPinned = targetIDs.allSatisfy(store.isPinned)

        Button {
            store.setPinned(targetIDs, pinned: !allPinned)
        } label: {
            if targetIDs.count == 1 {
                Text(allPinned ? "Unpin" : "Pin")
            } else {
                Text(allPinned ? "Unpin \(targetIDs.count) Snippets" : "Pin \(targetIDs.count) Snippets")
            }
        }

        Divider()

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

extension SnippetSortOption {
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
