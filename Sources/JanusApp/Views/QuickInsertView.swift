import JanusCore
import SwiftUI

/// Spotlight-style Quick Insert palette.
struct QuickInsertView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.janusSheetClose) private var close
    @FocusState private var isSearchFocused: Bool
    @State private var highlightedIndex = 0

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let sections = self.sections
        let rows = sections.flatMap(\.rows)

        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .frame(width: 24, height: 24)
                TextField(
                    "",
                    text: $store.quickInsertSearch,
                    prompt: Text("Search snippets, triggers, tags, folders, packages…").foregroundStyle(theme.faint)
                )
                .textFieldStyle(.plain)
                .janusFont(theme, .xl, .medium)
                .padding(.vertical, 1)
                .focused($isSearchFocused)
                .onKeyPress(.upArrow) {
                    move(-1, count: rows.count)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    move(1, count: rows.count)
                    return .handled
                }
                .onKeyPress(keys: [.return]) { press in
                    guard rows.indices.contains(highlightedIndex) else { return .handled }
                    let snippet = rows[highlightedIndex].snippet
                    if press.modifiers.contains(.command) {
                        open(snippet)
                    } else {
                        insert(snippet)
                    }
                    return .handled
                }
                .accessibilityLabel("Search snippets")

                Button(store.quickInsertContext.selectedText == nil ? "Use Selection" : "Selection Used") {
                    store.useSelectionForQuickInsert()
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .surface, textStyle: .xs, weight: .emphasized, horizontalPadding: 12, verticalPadding: 6, foregroundOverride: theme.muted))
                .disabled(store.quickInsertContext.selectedText != nil)
            }
            .padding(.vertical, 20)
            .padding(.horizontal, 22)
            .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }

            ScrollViewReader { reader in
                HuggingScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(sections) { section in
                            Text(section.title)
                                .janusFont(theme, .xs, .emphasized)
                                .janusTracking(0.04, size: theme.size(.xs))
                                .foregroundStyle(theme.faint)
                                .padding(.top, 10)
                                .padding(.horizontal, 12)
                                .padding(.bottom, 6)

                            ForEach(section.rows) { row in
                                QuickInsertRow(
                                    snippet: row.snippet,
                                    reason: row.reason,
                                    isHighlighted: row.index == highlightedIndex,
                                    theme: theme
                                ) {
                                    insert(row.snippet)
                                }
                                .id(row.index)
                                .onHover { isHovering in
                                    if isHovering {
                                        highlightedIndex = row.index
                                    }
                                }
                            }
                        }

                        if rows.isEmpty {
                            Text("No snippets match “\(store.quickInsertSearch)”.")
                                .janusFont(theme, .m)
                                .foregroundStyle(theme.muted)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 30)
                        }
                    }
                    .padding(.top, 10)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }
                .onChange(of: highlightedIndex) { _, index in
                    withAnimation(.easeOut(duration: 0.12)) {
                        reader.scrollTo(index)
                    }
                }
            }

            HStack(spacing: 22) {
                Text("↑↓ Navigate")
                Text("↩ Insert")
                Text("⌘↩ Open in Janus")
                Spacer(minLength: 0)
                Text("esc Close")
            }
            .janusFont(theme, .xs)
            .foregroundStyle(theme.muted)
            .lineLimit(1)
            .padding(.vertical, 12)
            .padding(.horizontal, 22)
            .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
        }
        .onboardingAnchor(.quickInsert)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick Insert")
        .onAppear {
            highlightedIndex = 0
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
        .onChange(of: store.quickInsertSearch) { _, _ in
            highlightedIndex = 0
        }
    }

    private var sections: [QuickInsertSection] {
        var index = 0
        var seen = Set<UUID>()
        func rows(_ snippets: [(Snippet, String?)]) -> [QuickInsertRowModel] {
            snippets.compactMap { snippet, reason in
                guard seen.insert(snippet.id).inserted else { return nil }
                defer { index += 1 }
                return QuickInsertRowModel(snippet: snippet, reason: reason, index: index)
            }
        }

        let query = store.quickInsertSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.isEmpty else {
            return [QuickInsertSection(title: "Search Results", rows: rows(store.quickInsertResults.prefix(40).map { ($0, nil) }))]
        }

        var sections: [QuickInsertSection] = []
        let recommended = rows(store.quickInsertRecommendations.compactMap { recommendation in
            store.quickInsertSnippet(for: recommendation).map { ($0, recommendation.reasons.first) }
        })
        if !recommended.isEmpty {
            sections.append(QuickInsertSection(title: "Recommended", rows: recommended))
        }
        let recent = rows(store.quickInsertRecent.map { ($0, nil) })
        if !recent.isEmpty {
            sections.append(QuickInsertSection(title: "Recent", rows: recent))
        }
        let all = rows(store.quickInsertResults.prefix(30).map { ($0, nil) })
        if !all.isEmpty {
            sections.append(QuickInsertSection(title: "All Snippets", rows: all))
        }
        return sections
    }

    private func move(_ delta: Int, count: Int) {
        guard count > 0 else { return }
        highlightedIndex = min(max(0, highlightedIndex + delta), count - 1)
    }

    /// Untrusted snippets and actions are never inserted from the palette; they open for review.
    private func insert(_ snippet: Snippet) {
        guard snippet.trust == .trusted, snippet.insertionMode != .action else {
            open(snippet)
            return
        }
        store.insertQuickSnippet(snippet)
    }

    private func open(_ snippet: Snippet) {
        store.selectedSnippetID = snippet.id
        close()
        NSApp.activate(ignoringOtherApps: true)
    }
}

private struct QuickInsertSection: Identifiable {
    var title: String
    var rows: [QuickInsertRowModel]

    var id: String { title }
}

private struct QuickInsertRowModel: Identifiable {
    var snippet: Snippet
    var reason: String?
    var index: Int

    var id: Int { index }
}

private struct QuickInsertRow: View {
    @EnvironmentObject private var store: JanusStore
    var snippet: Snippet
    var reason: String?
    var isHighlighted: Bool
    var theme: JanusTheme
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Keycap(text: trigger, size: .m, theme: theme, lip: 2, minWidth: theme.s(92))
                    .padding(.vertical, 1)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(snippet.title)
                            .janusFont(theme, .l, .emphasized)
                            .lineLimit(1)
                        if let reason {
                            Text("✦ \(reason)")
                                .janusFont(theme, .xs, .emphasized)
                                .foregroundStyle(theme.accent)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    Text(preview)
                        .janusFont(theme, .s)
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text("\(snippet.insertionMode.label) · \(folderName)")
                    .janusFont(theme, .xs, .semibold)
                    .foregroundStyle(theme.faint)
                    .lineLimit(1)
                    .fixedSize()

                if snippet.trust != .trusted || snippet.insertionMode == .action {
                    StatusCapsule(label: "Review before insert", color: theme.warn, theme: theme, fillOpacity: 0.14, verticalPadding: 3)
                }

                if isHighlighted {
                    Text("↩")
                        .janusFont(theme, .s, .bold)
                        .foregroundStyle(theme.accent)
                }
            }
            .foregroundStyle(theme.text)
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .background(isHighlighted ? theme.tint : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(snippet.title), \(trigger)")
        .accessibilityAddTraits(isHighlighted ? [.isSelected] : [])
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
}
