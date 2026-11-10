import AppKit
import JanusCore
import SwiftUI

/// Spotlight-style Quick Insert palette (Janus 28): a context row (app, selection, profile),
/// "Try" suggestions, and result sections — choice group, exact matches, then meaning matches.
/// A typed choice-group trigger opens it as that group's picker.
struct QuickInsertView: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.janusSheetClose) private var close
    @FocusState private var isSearchFocused: Bool
    @State private var highlightedIndex = 0
    @State private var sections: [QuickInsertSection] = []
    @State private var displays: [UUID: QuickInsertRowDisplay] = [:]
    @State private var suggestions: [String] = []
    @State private var isRecomputeScheduled = false

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        let rows = indexedRows
        let context = store.quickInsertContext
        let app = displayApplication(context.focusedApplication)

        VStack(spacing: 0) {
            searchRow(theme: theme, rows: rows)

            QuickInsertContextRow(
                profiles: store.profiles,
                theme: theme,
                appName: app?.processName,
                bundleIdentifier: app?.bundleIdentifier,
                selectionLineCount: context.selectedText.map(Self.lineCount),
                suggestions: store.quickInsertSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? suggestions : []
            ) { suggestion in
                store.quickInsertSearch = suggestion
                isSearchFocused = true
            }

            results(theme: theme, rows: rows)

            QuickInsertFooter(theme: theme)
        }
        .onboardingAnchor(.quickInsert)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick Insert")
        .onAppear {
            highlightedIndex = 0
            recompute()
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
        .onDisappear {
            store.quickInsertChoiceGroupID = nil
        }
        .onReceive(store.$library.dropFirst()) { _ in scheduleRecompute() }
        .onReceive(store.semanticIndex.$cards.dropFirst()) { _ in scheduleRecompute() }
        .onReceive(store.semanticIndex.$dismissals.dropFirst()) { _ in scheduleRecompute() }
        .onReceive(store.semanticIndex.$isEmbeddingModelReady.dropFirst()) { _ in scheduleRecompute() }
        .onReceive(store.semanticIndex.$queryEmbeddingRevision.dropFirst()) { _ in scheduleRecompute() }
        .onChange(of: store.quickInsertSearch) { _, query in
            if let groupID = store.quickInsertChoiceGroupID, query != pickerQuery(for: groupID) {
                store.quickInsertChoiceGroupID = nil
            }
            highlightedIndex = 0
            recompute()
        }
        .onChange(of: store.quickInsertContext) { _, _ in recompute() }
        .onChange(of: store.quickInsertChoiceGroupID) { _, _ in recompute() }
    }

    // MARK: Search row

    private func searchRow(theme: JanusTheme, rows: [IndexedRow]) -> some View {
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
                guard rows.indices.contains(highlightedIndex),
                      let snippet = snippet(for: rows[highlightedIndex].row)
                else { return .handled }
                if press.modifiers.contains(.command) {
                    open(snippet)
                } else if press.modifiers.contains(.option) {
                    insertWithValuesFromSelection(snippet)
                } else {
                    insert(snippet)
                }
                return .handled
            }
            .onKeyPress(keys: [.delete]) { press in
                // ⌘⌫ hides the highlighted meaning result for this query.
                guard press.modifiers.contains(.command),
                      rows.indices.contains(highlightedIndex),
                      rows[highlightedIndex].row.match == .meaning,
                      let query = rows[highlightedIndex].meaningQuery
                else { return .ignored }
                store.semanticIndex.dismiss(rows[highlightedIndex].row.snippetID, for: query)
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
    }

    // MARK: Results

    private func results(theme: JanusTheme, rows: [IndexedRow]) -> some View {
        ScrollViewReader { reader in
            HuggingScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(sections) { section in
                        Text(section.title)
                            .janusFont(theme, .xs, .emphasized)
                            .janusTracking(0.04, size: theme.size(.xs))
                            .foregroundStyle(theme.faint)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.top, 10)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 6)

                        ForEach(rows.filter { $0.sectionID == section.id }) { indexed in
                            if let snippet = snippet(for: indexed.row), let display = displays[snippet.id] {
                                QuickInsertResultRow(
                                    snippet: snippet,
                                    row: indexed.row,
                                    display: display,
                                    isHighlighted: indexed.index == highlightedIndex,
                                    theme: theme,
                                    action: { insert(snippet) },
                                    dismiss: indexed.meaningQuery.map { query in
                                        { store.semanticIndex.dismiss(snippet.id, for: query) }
                                    }
                                )
                                .id(indexed.index)
                                .onHover { isHovering in
                                    if isHovering {
                                        highlightedIndex = indexed.index
                                    }
                                }
                            }
                        }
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
    }

    // MARK: Model

    private struct IndexedRow: Identifiable {
        var row: QuickInsertRow
        var sectionID: String
        var meaningQuery: MeaningQuery?
        var index: Int

        var id: Int { index }
    }

    private var indexedRows: [IndexedRow] {
        var index = 0
        var result: [IndexedRow] = []
        for section in sections {
            for row in section.rows {
                result.append(IndexedRow(row: row, sectionID: section.id, meaningQuery: section.meaningQuery, index: index))
                index += 1
            }
        }
        return result
    }

    private func snippet(for row: QuickInsertRow) -> Snippet? {
        store.library.snippets.first { $0.id == row.snippetID }
    }

    /// Janus itself is not a target app; Quick Insert opened from inside Janus has no app context.
    private func displayApplication(_ application: FocusedApplication?) -> FocusedApplication? {
        guard let application else { return nil }
        if let bundleIdentifier = application.bundleIdentifier, bundleIdentifier == Bundle.main.bundleIdentifier {
            return nil
        }
        if application.processName == ProcessInfo.processInfo.processName || application.processName == "Janus" {
            return nil
        }
        return application
    }

    private func pickerQuery(for groupID: UUID) -> String? {
        guard let group = store.library.manifest.choiceGroups.first(where: { $0.id == groupID }) else { return nil }
        return JanusStore.choiceGroupBareTrigger(group.trigger, defaultPrefix: store.library.manifest.settings.defaultPrefix)
    }

    private func scheduleRecompute() {
        guard !isRecomputeScheduled else { return }
        isRecomputeScheduled = true
        DispatchQueue.main.async {
            isRecomputeScheduled = false
            recompute()
        }
    }

    private func recompute() {
        let library = store.library
        let context = store.quickInsertContext
        let app = displayApplication(context.focusedApplication)
        let query = store.quickInsertSearch
        let cards = store.semanticIndex.currentCards(for: library)
        let queryEmbedding = cards.isEmpty ? nil : store.semanticIndex.queryEmbedding(for: query)
        let request = QuickInsertRequest(
            query: query,
            focusedApplication: context.focusedApplication,
            appName: app?.processName,
            selectedText: context.selectedText,
            clipboardText: context.clipboardText,
            now: Date(),
            choiceGroupID: store.quickInsertChoiceGroupID,
            meaningCards: cards,
            queryEmbedding: queryEmbedding,
            dismissals: store.semanticIndex.dismissals
        )
        let next = QuickInsertSearchService.sections(for: request, library: library)

        let byID = Dictionary(library.snippets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let defaultPrefix = library.manifest.settings.defaultPrefix
        let folders = Dictionary(library.manifest.folders.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var nextDisplays: [UUID: QuickInsertRowDisplay] = [:]
        for row in next.flatMap(\.rows) where nextDisplays[row.snippetID] == nil {
            guard let snippet = byID[row.snippetID] else { continue }
            let folder = snippet.folderID.flatMap { folders[$0] } ?? "Unfiled"
            nextDisplays[row.snippetID] = QuickInsertRowDisplay(
                trigger: SnippetDisplay.primaryTrigger(snippet, defaultPrefix: defaultPrefix),
                preview: SnippetDisplay.singleLine(SnippetDisplay.rendered(snippet, library: library)),
                meta: "\(snippet.insertionMode.label) · \(folder)"
            )
        }

        sections = next
        displays = nextDisplays
        suggestions = QuickInsertSearchService.suggestedQueries(library: library)
        let count = next.reduce(0) { $0 + $1.rows.count }
        highlightedIndex = count == 0 ? 0 : min(highlightedIndex, count - 1)
    }

    private static func lineCount(_ text: String) -> Int {
        max(1, text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count)
    }

    // MARK: Actions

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

    private func insertWithValuesFromSelection(_ snippet: Snippet) {
        guard snippet.trust == .trusted, snippet.insertionMode != .action else {
            open(snippet)
            return
        }
        store.insertWithValuesFromSelection(snippet)
    }

    private func open(_ snippet: Snippet) {
        store.selectedSnippetID = snippet.id
        close()
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Per-row text computed once per search, not on every hover.
private struct QuickInsertRowDisplay: Equatable {
    var trigger: String
    var preview: String
    var meta: String
}

// MARK: - Context row

/// Chips for the current app (`info` dot), the captured selection (`accent`), and the active
/// profile (its color); with an empty query, "Try" and suggestion chips on the right.
private struct QuickInsertContextRow: View {
    @ObservedObject var profiles: ProfileStore
    var theme: JanusTheme
    var appName: String?
    var bundleIdentifier: String?
    var selectionLineCount: Int?
    var suggestions: [String]
    var choose: (String) -> Void

    private struct Chip: Identifiable {
        var label: String
        var dot: Color
        var id: String { label }
    }

    var body: some View {
        let chips = self.chips
        if !chips.isEmpty || !suggestions.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    chipViews(chips)
                    Spacer(minLength: 0)
                    tryGroup
                }
                VStack(alignment: .leading, spacing: 8) {
                    if !chips.isEmpty {
                        FlowLayout(spacing: 8, rowSpacing: 8) {
                            chipViews(chips)
                        }
                    }
                    if !suggestions.isEmpty {
                        FlowLayout(spacing: 8, rowSpacing: 8) {
                            tryGroup
                        }
                    }
                }
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
        }
    }

    private var chips: [Chip] {
        var result: [Chip] = []
        if let appName {
            result.append(Chip(label: appName, dot: theme.info))
        }
        if let selectionLineCount {
            result.append(Chip(label: "Selection · \(selectionLineCount) \(selectionLineCount == 1 ? "line" : "lines")", dot: theme.accent))
        }
        if let profile = activeProfile {
            result.append(Chip(label: "Profile · \(profile.name)", dot: Color(hex: profile.colorHex)))
        }
        return result
    }

    /// The profile suggested for the current app, else the default profile.
    private var activeProfile: JanusProfile? {
        let all = profiles.profiles
        guard !all.isEmpty else { return nil }
        if let bundleIdentifier,
           let suggested = all.first(where: { profile in
               profile.suggestInBundleIDs.contains { $0.caseInsensitiveCompare(bundleIdentifier) == .orderedSame }
           }) {
            return suggested
        }
        return all.first(where: \.isDefault)
    }

    @ViewBuilder
    private func chipViews(_ chips: [Chip]) -> some View {
        ForEach(chips) { chip in
            HStack(spacing: 6) {
                Circle()
                    .fill(chip.dot)
                    .frame(width: 7, height: 7)
                Text(chip.label)
                    .janusFont(theme, .xs, .semibold)
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(theme.surface, in: Capsule(style: .continuous))
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private var tryGroup: some View {
        if !suggestions.isEmpty {
            Text("Try")
                .janusFont(theme, .xs)
                .foregroundStyle(theme.faint)
                .lineLimit(1)
                .fixedSize()
            ForEach(suggestions, id: \.self) { suggestion in
                Button {
                    choose(suggestion)
                } label: {
                    Text(suggestion)
                        .janusFont(theme, .xs, .emphasized)
                        .foregroundStyle(theme.accent)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4)
                        .background(theme.tint, in: Capsule(style: .continuous))
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Try “\(suggestion)”")
            }
        }
    }
}

// MARK: - Result row

private struct QuickInsertResultRow: View {
    var snippet: Snippet
    var row: QuickInsertRow
    var display: QuickInsertRowDisplay
    var isHighlighted: Bool
    var theme: JanusTheme
    var action: () -> Void
    /// Hides a meaning result for this query.
    var dismiss: (() -> Void)?
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                QuickInsertKeycap(text: display.trigger, theme: theme)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        // The title never wraps; the reason gives way and truncates on the same line.
                        Text(snippet.title)
                            .janusFont(theme, .l, .emphasized)
                            .lineLimit(1)
                            .layoutPriority(1)
                        if let reason = row.reason {
                            Text("✦ \(reason)")
                                .janusFont(theme, .xs, .emphasized)
                                .foregroundStyle(theme.accent)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    Text(display.preview)
                        .janusFont(theme, .s)
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let kind = matchBadgeKind {
                    MatchBadge(kind: kind, theme: theme)
                }

                Text(display.meta)
                    .janusFont(theme, .xs, .semibold)
                    .foregroundStyle(theme.faint)
                    .lineLimit(1)
                    .fixedSize()

                if row.needsReview {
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
        .overlay(alignment: .topTrailing) {
            if let dismiss, isHovered {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(theme.muted)
                        .frame(width: 18, height: 18)
                        .background(theme.surface, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(4)
                .help("Hide this suggestion  ⌘⌫")
                .accessibilityLabel("Hide this suggestion")
            }
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            if let dismiss {
                Button("Hide This Suggestion", action: dismiss)
            }
        }
        .accessibilityLabel("\(snippet.title), \(display.trigger)")
        .accessibilityHint(row.reason ?? "")
        .accessibilityAddTraits(isHighlighted ? [.isSelected] : [])
    }

    private var matchBadgeKind: MatchBadgeKind? {
        switch row.match {
        case .exact: .exact
        case .meaning: .meaning
        case .choice: .choice
        case nil: nil
        }
    }
}

/// The row trigger: SF Mono `m` 650 on `key`, padding 4×10, radius 8, a 2pt lip, and a minimum
/// width of 92 × text scale with the text centered.
private struct QuickInsertKeycap: View {
    var text: String
    var theme: JanusTheme

    var body: some View {
        Text(verbatim: text.isEmpty ? " " : text)
            .janusFont(theme, .m, .emphasized, mono: true)
            .foregroundStyle(theme.text)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .frame(minWidth: theme.s(92))
            .background {
                ZStack {
                    BottomLip(cornerRadius: 8, offset: 2, color: theme.keyBorder)
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.key)
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(theme.keyBorder, lineWidth: 1)
                }
            }
            .accessibilityLabel("Trigger \(text)")
    }
}

// MARK: - Footer

/// Keyboard hints; every item stays on one line and the row wraps when it runs out of room.
private struct QuickInsertFooter: View {
    var theme: JanusTheme

    private let items = ["↑↓ Navigate", "↩ Insert", "⌘↩ Open in Janus", "⌥↩ Insert with values from selection"]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 22) {
                hints
                Spacer(minLength: 0)
                hint("esc Close")
            }
            FlowLayout(spacing: 22, rowSpacing: 6) {
                hints
                hint("esc Close")
            }
        }
        .janusFont(theme, .xs)
        .foregroundStyle(theme.muted)
        .padding(.vertical, 12)
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    @ViewBuilder
    private var hints: some View {
        ForEach(items, id: \.self) { item in
            hint(item)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .lineLimit(1)
            .fixedSize()
    }
}
