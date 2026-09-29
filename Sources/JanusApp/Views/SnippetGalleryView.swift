import AppKit
import JanusCore
import SwiftUI

/// The Cards view: snippets grouped by tag, folder, trust, or channel in an adaptive grid.
struct SnippetGalleryView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @Binding var groupBy: CardsGrouping
    var openInEditor: () -> Void
    @State private var entranceStamp = Date()

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let groups = galleryGroups(theme: theme)

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                SectionLabel(text: "Group by", theme: theme)
                CapsuleSegmented(
                    options: CardsGrouping.allCases.map { SegmentOption(value: $0, label: $0.label) },
                    selection: $groupBy,
                    theme: theme,
                    small: true,
                    accessibilityLabel: "Group cards by"
                )
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
            .padding(.horizontal, 10)
            .padding(.bottom, 14)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 14) {
                            GroupHeader(group: group, theme: theme)
                                .janusEntrance(.header, stamp: entranceStamp)
                                .padding(.horizontal, 4)

                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: theme.s(300)), spacing: 14, alignment: .top)],
                                alignment: .leading,
                                spacing: 14
                            ) {
                                ForEach(group.items) { item in
                                    SnippetCard(
                                        snippet: item.snippet,
                                        isSelected: store.selectedSnippetIDs.contains(item.snippet.id),
                                        theme: theme,
                                        select: { select(item.snippet.id) },
                                        open: {
                                            select(item.snippet.id)
                                            openInEditor()
                                        }
                                    )
                                    .janusEntrance(.card, index: item.index, stamp: entranceStamp)
                                    .contextMenu {
                                        SnippetOrganizationContextMenu(snippetID: item.snippet.id)
                                    }
                                    .draggable(store.snippetDragPayload(for: item.snippet.id))
                                }
                            }
                        }
                    }

                    if groups.isEmpty {
                        Text(emptyMessage)
                            .janusFont(theme, .m)
                            .foregroundStyle(theme.muted)
                            .multilineTextAlignment(.center)
                            .padding(.vertical, 40)
                            .frame(maxWidth: .infinity)
                    }
                }
                .id(rebuildKey)
                .padding(.horizontal, 6)
                .padding(.bottom, 20)
            }
            .scrollIndicators(.automatic)
        }
        .foregroundStyle(theme.text)
        .onChange(of: rebuildKey) { _, _ in
            entranceStamp = Date()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Snippet cards")
    }

    private func select(_ snippetID: UUID) {
        let modifiers = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
        store.selectSnippet(
            snippetID,
            allowingMultiple: modifiers.contains(.command),
            selectingRange: modifiers.contains(.shift)
        )
    }

    private var rebuildKey: String {
        [
            groupBy.rawValue,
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

    private func galleryGroups(theme: JanusTheme) -> [GalleryGroup] {
        let snippets = store.visibleSnippets
        var raw: [(id: String, name: String, color: Color, snippets: [Snippet])] = []

        switch groupBy {
        case .tag:
            for tag in store.library.manifest.tags {
                raw.append((tag.id.uuidString, tag.name, Color(hex: tag.colorHex), snippets.filter { $0.tagIDs.contains(tag.id) }))
            }
            let tagIDs = Set(store.library.manifest.tags.map(\.id))
            raw.append(("untagged", "Untagged", theme.faint, snippets.filter { $0.tagIDs.allSatisfy { !tagIDs.contains($0) } }))
        case .folder:
            for folder in orderedFolders(parentID: nil) {
                raw.append((folder.id.uuidString, folder.name, theme.accent, snippets.filter { $0.folderID == folder.id }))
            }
            let folderIDs = Set(store.library.manifest.folders.map(\.id))
            raw.append(("unfiled", "Unfiled", theme.accent, snippets.filter { $0.folderID.map { !folderIDs.contains($0) } ?? true }))
        case .trust:
            raw.append(("trusted", "Trusted", theme.ok, snippets.filter { $0.trust == .trusted }))
            raw.append(("review", "Needs review", theme.warn, snippets.filter { $0.trust != .trusted }))
        case .channel:
            for summary in store.channelSummaries {
                let channelID = summary.channel.id
                raw.append((channelID.uuidString, summary.channel.name, theme.muted, snippets.filter { LibraryChannelService.channelID(for: $0) == channelID }))
            }
        }

        var index = 0
        return raw.compactMap { entry in
            guard !entry.snippets.isEmpty else { return nil }
            let items = entry.snippets.map { snippet -> GalleryItem in
                defer { index += 1 }
                return GalleryItem(snippet: snippet, index: index)
            }
            return GalleryGroup(id: entry.id, name: entry.name, color: entry.color, items: items)
        }
    }

    private func orderedFolders(parentID: UUID?) -> [SnippetFolder] {
        store.childFolders(of: parentID).flatMap { folder in
            [folder] + orderedFolders(parentID: folder.id)
        }
    }
}

private struct GalleryGroup: Identifiable {
    var id: String
    var name: String
    var color: Color
    var items: [GalleryItem]
}

private struct GalleryItem: Identifiable {
    var snippet: Snippet
    var index: Int

    var id: UUID { snippet.id }
}

private struct GroupHeader: View {
    var group: GalleryGroup
    var theme: JanusTheme

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(group.color)
                .frame(width: 11, height: 11)
            Text(group.name)
                .janusFont(theme, .l, .bold)
                .lineLimit(1)
                .fixedSize()
            Text("\(group.items.count)")
                .janusFont(theme, .xs, .emphasized)
                .foregroundStyle(theme.muted)
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
                .background(theme.surface, in: Capsule(style: .continuous))
                .fixedSize()
            Rectangle()
                .fill(theme.line)
                .frame(height: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(group.name), \(group.items.count) snippets")
    }
}

/// A gallery card: title + trust, keycap → mode, a three-line rendered preview, and the footer.
private struct SnippetCard: View {
    @EnvironmentObject private var store: JanusStore
    var snippet: Snippet
    var isSelected: Bool
    var theme: JanusTheme
    var select: () -> Void
    var open: () -> Void
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Text(snippet.title)
                    .janusFont(theme, .l, .bold)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TrustBadge(trust: snippet.trust, theme: theme)
            }

            HStack(spacing: 9) {
                Keycap(text: trigger, size: .m, theme: theme, lip: 2)
                TwinArrow(size: 16, color: theme.accent)
                Text(snippet.insertionMode.label)
                    .janusFont(theme, .xs, .semibold)
                    .foregroundStyle(theme.faint)
                    .lineLimit(1)
            }
            .padding(.top, 14)

            Text(rendered)
                .janusFont(theme, .m, lineHeight: 1.55)
                .lineLimit(3)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, minHeight: theme.s(76) - 26, alignment: .topLeading)
                .padding(.vertical, 13)
                .padding(.horizontal, 15)
                .janusSurface(theme.field, cornerRadius: 12, border: theme.line)
                .padding(.top, 12)

            HStack(spacing: 8) {
                Text(folderName)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .lineLimit(1)
                ForEach(tagColors, id: \.self) { hex in
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 8, height: 8)
                }
                Spacer(minLength: 6)
                Button(action: open) {
                    Text("Open in editor ›")
                        .janusFont(theme, .xs, .emphasized)
                        .foregroundStyle(theme.accent)
                        .lineLimit(1)
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .help("Open in the editor")
            }
            .padding(.top, 14)
        }
        .foregroundStyle(theme.text)
        .padding(19)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(isSelected ? theme.tint : theme.glass)
                InnerTopHighlight(cornerRadius: 20, color: theme.hi)
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(isSelected || isHovered ? theme.tintLine : theme.glassBorder, lineWidth: 1)
            }
            .janusShadow(isHovered ? theme.shadow : .clear, y: 18, blur: 40)
        }
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .offset(y: isHovered && !reduceMotion ? -4 : 0)
        .animation(reduceMotion ? nil : .janus(0.22), value: isHovered)
        .onHover { isHovered = $0 }
        .onTapGesture(perform: select)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(snippet.title), \(trigger)")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : [.isButton])
        .accessibilityAction(named: "Open in editor", open)
    }

    private var trigger: String {
        SnippetDisplay.primaryTrigger(snippet, defaultPrefix: store.library.manifest.settings.defaultPrefix)
    }

    private var rendered: String {
        SnippetDisplay.rendered(snippet, library: store.library)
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
