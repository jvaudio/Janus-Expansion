import JanusCore
import SwiftUI

enum HistoryTab: String, CaseIterable, Identifiable {
    case versions
    case recentlyDeleted
    case backups

    var id: String { rawValue }

    var label: String {
        switch self {
        case .versions: "Versions"
        case .recentlyDeleted: "Recently Deleted"
        case .backups: "Backups"
        }
    }
}

/// History & Recovery (C9): versions, Recently Deleted, and local backups.
struct HistorySheet: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = JanusTheme(settings: store.library.manifest.settings, colorScheme: colorScheme)
        HistorySheetContent(history: store.history, theme: theme, initialTab: store.historyInitialTab)
    }
}

private struct HistorySheetContent: View {
    @EnvironmentObject private var store: JanusStore
    @Environment(\.janusSheetClose) private var close
    @ObservedObject var history: LibraryHistoryStore
    var theme: JanusTheme
    @State private var tab: HistoryTab
    @State private var selectedVersionID: UUID?
    @State private var expandedBackupID: UUID?
    @State private var pendingPermanentDelete: DeletedSnippet?
    @State private var entranceStamp = Date()

    init(history: LibraryHistoryStore, theme: JanusTheme, initialTab: HistoryTab) {
        self.history = history
        self.theme = theme
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(
                systemImage: "arrow.counterclockwise",
                title: "History & Recovery",
                subtitle: "Versions, recently deleted snippets, and local backups.",
                theme: theme
            )
            headerRow
            switch tab {
            case .versions:
                versionsPane
            case .recentlyDeleted:
                deletedPane
            case .backups:
                backupsPane
            }
        }
        .onChange(of: tab) { _, _ in
            entranceStamp = Date()
        }
        .onChange(of: store.historyInitialTab) { _, newTab in
            tab = newTab
        }
        .alert(
            "Delete “\(pendingPermanentDelete?.snippet.title ?? "")” permanently?",
            isPresented: Binding(
                get: { pendingPermanentDelete != nil },
                set: { if !$0 { pendingPermanentDelete = nil } }
            ),
            presenting: pendingPermanentDelete
        ) { item in
            Button("Delete Now", role: .destructive) {
                store.deleteSnippetPermanently(item.id)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This can’t be undone. Its version history is deleted too.")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("History & Recovery")
    }

    // MARK: Header

    private var headerRow: some View {
        HStack(spacing: 10) {
            CapsuleSegmented(
                options: HistoryTab.allCases.map { SegmentOption(value: $0, label: $0.label) },
                selection: $tab,
                theme: theme,
                accessibilityLabel: "History view"
            )
            Spacer(minLength: 10)
            Text(scopeLabel)
                .janusFont(theme, .xs)
                .foregroundStyle(theme.muted)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 14)
    }

    private var scopedSnippet: Snippet? {
        guard let id = store.historySnippetID else { return nil }
        return store.library.snippets.first { $0.id == id }
    }

    private var scopeLabel: String {
        guard tab == .versions, let snippet = scopedSnippet else { return "Whole library" }
        return snippet.title
    }

    // MARK: Versions

    /// The scoped snippet's versions, or recent versions across the library.
    private var versionRows: [SnippetVersion] {
        if let snippet = scopedSnippet {
            return history.versions(for: snippet.id)
        }
        let libraryIDs = Set(store.library.snippets.map(\.id))
        return Array(history.versions.lazy.filter { libraryIDs.contains($0.snippetID) }.prefix(200))
    }

    private func currentSnippet(for version: SnippetVersion) -> Snippet? {
        store.library.snippets.first { $0.id == version.snippetID }
    }

    /// The selection, or else the newest version that differs from the current snippet.
    private func selectedVersion(in rows: [SnippetVersion]) -> SnippetVersion? {
        if let selectedVersionID, let match = rows.first(where: { $0.id == selectedVersionID }) {
            return match
        }
        return rows.first { version in
            guard let current = currentSnippet(for: version) else { return false }
            return SnippetHistoryService.hasMeaningfulChanges(from: version.snapshot, to: current)
        } ?? rows.first
    }

    @ViewBuilder
    private var versionsPane: some View {
        let rows = versionRows
        if rows.isEmpty {
            HistoryEmptyState(
                text: scopedSnippet == nil
                    ? "No versions yet. Janus saves a version each time a snippet changes."
                    : "No versions yet. Janus saves a version each time this snippet changes.",
                theme: theme
            )
            .padding(.horizontal, 22)
            .padding(.bottom, 20)
        } else {
            let selected = selectedVersion(in: rows)
            let latestIDs = Set(history.versionsBySnippet.values.compactMap { $0.first?.id })
            HStack(alignment: .top, spacing: 14) {
                HuggingScrollView {
                    VStack(spacing: 4) {
                        ForEach(rows) { version in
                            VersionRow(
                                version: version,
                                title: scopedSnippet == nil ? currentSnippet(for: version)?.title : nil,
                                dot: dotColor(for: version, isLatest: latestIDs.contains(version.id)),
                                isSelected: version.id == selected?.id,
                                theme: theme
                            ) {
                                selectedVersionID = version.id
                            }
                        }
                    }
                }
                .frame(width: theme.s(250))

                HuggingScrollView {
                    if let selected {
                        versionDetail(selected)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 20)
        }
    }

    private func dotColor(for version: SnippetVersion, isLatest: Bool) -> Color {
        switch version.change {
        case .synced: theme.info
        case .created: theme.ok
        case .edited, .restored: isLatest ? theme.accent : theme.muted
        }
    }

    private func versionDetail(_ version: SnippetVersion) -> some View {
        let current = currentSnippet(for: version)
        let lines: [SnippetDiffLine] = current.map {
            SnippetHistoryService.diffLines(from: version.snapshot, to: $0, context: store.historyContext)
        } ?? SnippetHistoryService.diffLines(from: nil, to: version.snapshot, context: store.historyContext)
        let matchesCurrent = current.map { !SnippetHistoryService.hasMeaningfulChanges(from: version.snapshot, to: $0) } ?? false

        return VStack(alignment: .leading, spacing: 12) {
            SheetSectionLabel(text: "Compared with current version", theme: theme)
            DiffLinesView(lines: lines.map(DiffLine.init), theme: theme)

            FlowLayout(spacing: 6, rowSpacing: 6) {
                Text("Restores")
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.trailing, 2)
                ForEach(["Content", "Fields", "Assets", "Tags"], id: \.self) { item in
                    Text(item)
                        .janusFont(theme, .xs, .semibold)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.vertical, 3)
                        .padding(.horizontal, 10)
                        .background(theme.surface, in: Capsule(style: .continuous))
                }
            }

            ActionGrantCallout(theme: theme)

            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Copy Text") {
                    store.copyVersionText(version)
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 7))
                .help("Copy this version’s body text")

                Button("Restore This Version") {
                    store.restoreVersion(version)
                    close()
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .s, weight: .emphasized, horizontalPadding: 14, verticalPadding: 7))
                .disabled(matchesCurrent)
                .help(matchesCurrent ? "This version matches the current snippet." : "Replace the snippet with this version")
            }
        }
    }

    // MARK: Recently Deleted

    private var deletedPane: some View {
        let settings = store.library.manifest.settings.backup
        let now = Date()
        return HuggingScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(history.deleted.enumerated()), id: \.element.id) { index, item in
                    DeletedSnippetRow(
                        item: item,
                        trigger: SnippetDisplay.primaryTrigger(item.snippet, defaultPrefix: store.library.manifest.settings.defaultPrefix),
                        meta: HistoryFormatting.deletedMeta(item, retentionDays: settings.trashRetentionDays, now: now),
                        theme: theme,
                        restore: { store.restoreDeletedSnippet(item.id) },
                        deleteNow: { pendingPermanentDelete = item }
                    )
                    .janusEntrance(.row, index: index, stamp: entranceStamp)
                }
                if history.deleted.isEmpty {
                    HistoryEmptyState(text: "Recently Deleted is empty.", theme: theme)
                }
                Text(HistoryFormatting.trashFooter(retentionDays: settings.trashRetentionDays))
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 20)
        }
    }

    // MARK: Backups

    private var backupsPane: some View {
        HuggingScrollView {
            VStack(alignment: .leading, spacing: 8) {
                BackupScheduleBanner(history: history, theme: theme)
                ForEach(Array(history.backups.enumerated()), id: \.element.id) { index, record in
                    BackupRowCard(
                        record: record,
                        isExpanded: expandedBackupID == record.id,
                        theme: theme
                    ) {
                        withAnimation(.janus(0.3)) {
                            expandedBackupID = expandedBackupID == record.id ? nil : record.id
                        }
                    }
                    .janusEntrance(.row, index: index + 1, stamp: entranceStamp)
                }
                if history.backups.isEmpty {
                    HistoryEmptyState(text: "No backups yet. Back Up Now saves a copy of your library on this Mac.", theme: theme)
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 20)
        }
    }
}

// MARK: - Versions

private struct VersionRow: View {
    var version: SnippetVersion
    /// The snippet's title, shown when the list spans the whole library.
    var title: String?
    var dot: Color
    var isSelected: Bool
    var theme: JanusTheme
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Circle()
                    .fill(dot)
                    .frame(width: 9, height: 9)
                    .padding(.top, 5)
                VStack(alignment: .leading, spacing: 0) {
                    Text(HistoryFormatting.versionTime(version.date, now: Date()))
                        .janusFont(theme, .s, .emphasized)
                        .lineLimit(1)
                    Text(title.map { "\($0) · \(version.summary)" } ?? version.summary)
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                    Text(version.source.label)
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // CSS padding 10×12 plus the 1pt border.
            .padding(.vertical, 11)
            .padding(.horizontal, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? theme.tint : (isHovered ? theme.hover : .clear))
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? theme.tintLine : .clear, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.text)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// "Action grants are never restored." in a `warn` callout.
struct ActionGrantCallout: View {
    var theme: JanusTheme

    var body: some View {
        (Text("Action grants are never restored.")
            .font(theme.font(.s, .bold))
            .foregroundColor(theme.warn)
            + Text(" If this version contained an action, you’ll review and trust it again."))
            .janusFont(theme, .s, lineHeight: 1.5)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            // CSS padding 11×14 plus the 1pt border.
            .padding(.vertical, 12)
            .padding(.horizontal, 15)
            .janusSurface(theme.warn.opacity(0.10), cornerRadius: 12, border: theme.warn.opacity(0.30))
    }
}

private extension DiffLine {
    init(_ line: SnippetDiffLine) {
        let sign: DiffLine.Sign = switch line.sign {
        case .context: .context
        case .added: .added
        case .removed: .removed
        }
        self.init(sign: sign, text: line.text)
    }
}

// MARK: - Recently Deleted

private struct DeletedSnippetRow: View {
    var item: DeletedSnippet
    var trigger: String
    var meta: String
    var theme: JanusTheme
    var restore: () -> Void
    var deleteNow: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if !trigger.isEmpty {
                HistoryKeycap(text: trigger, theme: theme)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(item.snippet.title)
                    .janusFont(theme, .m, .emphasized)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(meta)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .lineLimit(2)
                    .padding(.top, 2)
            }
            .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)

            Button("Restore", action: restore)
                .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 7))
                .help("Put “\(item.snippet.title)” back in your library")
            Button("Delete Now", action: deleteNow)
                .buttonStyle(PillButtonStyle(theme: theme, kind: .destructive, textStyle: .s, weight: .emphasized, horizontalPadding: 14, verticalPadding: 7))
                .help("Delete “\(item.snippet.title)” permanently")
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.snippet.title), \(meta)")
    }
}

/// History's keycap: mono `s` 650, padding 3×10, radius 8, and a 2pt key edge.
private struct HistoryKeycap: View {
    var text: String
    var theme: JanusTheme

    var body: some View {
        Text(verbatim: text)
            .janusFont(theme, .s, .emphasized, mono: true)
            .foregroundStyle(theme.text)
            .lineLimit(1)
            .fixedSize()
            .padding(.vertical, 4)
            .padding(.horizontal, 11)
            .background {
                ZStack {
                    BottomLip(cornerRadius: 8, offset: 2, color: theme.keyBorder)
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.key)
                    RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.keyBorder, lineWidth: 1)
                }
            }
            .accessibilityLabel("Trigger \(text)")
    }
}

/// Centered `m` `muted` text with padding 26, like "Recently Deleted is empty.".
struct HistoryEmptyState: View {
    var text: String
    var theme: JanusTheme

    var body: some View {
        Text(text)
            .janusFont(theme, .m)
            .foregroundStyle(theme.muted)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(26)
    }
}

// MARK: - Backups

/// "Automatic backups are on" with the real schedule, or a muted state when they're off.
private struct BackupScheduleBanner: View {
    @EnvironmentObject private var store: JanusStore
    @ObservedObject var history: LibraryHistoryStore
    var theme: JanusTheme

    var body: some View {
        let settings = store.library.manifest.settings.backup
        let state = bannerState(settings)
        TintedBanner(
            color: state.color,
            theme: theme,
            fillOpacity: 0.10,
            borderOpacity: 0.30,
            cornerRadius: 14,
            padding: EdgeInsets(top: 15, leading: 17, bottom: 15, trailing: 17)
        ) {
            VStack(alignment: .leading, spacing: 0) {
                Text(state.title)
                    .janusFont(theme, .m, .bold)
                    .foregroundStyle(state.titleColor)
                    .lineLimit(1)
                Text(state.subtitle)
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            .frame(minWidth: 200, maxWidth: .infinity, alignment: .leading)
            Button(history.isBackingUp ? "Backing Up…" : "Back Up Now") {
                store.backUpNow()
            }
            .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 7))
            .disabled(history.isBackingUp || !history.isLoaded)
            .help("Save a copy of your library on this Mac now")
        }
    }

    private struct BannerState {
        var title: String
        var subtitle: String
        var color: Color
        var titleColor: Color
    }

    private func bannerState(_ settings: BackupSettings) -> BannerState {
        if let error = history.backupError {
            return BannerState(title: "The last backup didn’t finish", subtitle: error, color: theme.bad, titleColor: theme.bad)
        }
        if settings.automaticBackups {
            return BannerState(
                title: "Automatic backups are on",
                subtitle: HistoryFormatting.scheduleDescription(settings, latestBackup: history.latestBackup?.date),
                color: theme.ok,
                titleColor: theme.ok
            )
        }
        return BannerState(
            title: "Automatic backups are off",
            subtitle: "Turn them on in Settings → Backups, or back up by hand here. Backups are stored on this Mac.",
            color: theme.muted,
            titleColor: theme.text
        )
    }
}

/// A backup in History: archive glyph, time, counts, and Preview Restore.
private struct BackupRowCard: View {
    var record: BackupRecord
    var isExpanded: Bool
    var theme: JanusTheme
    var togglePreview: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                JanusGlyphView(glyph: .archive, size: 20)
                    .foregroundStyle(theme.muted)
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(HistoryFormatting.versionTime(record.date, now: Date()))
                        .janusFont(theme, .s, .emphasized)
                        .lineLimit(1)
                    Text(BackupDisplay.meta(record))
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                        .lineLimit(1)
                        .padding(.top, 2)
                }
                .frame(minWidth: 160, maxWidth: .infinity, alignment: .leading)
                Button(isExpanded ? "Hide Preview" : "Preview Restore", action: togglePreview)
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 7))
                    .help("See what this backup would change before restoring it")
            }
            if isExpanded {
                BackupRestorePanel(record: record, theme: theme, onClose: togglePreview)
                    .padding(.top, 12)
                    .transition(.opacity)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

enum BackupDisplay {
    /// "84 snippets · 12 assets · 4.2 MB", noting safety copies taken before a restore.
    static func meta(_ record: BackupRecord) -> String {
        let meta = HistoryFormatting.backupMeta(record)
        return record.kind == .beforeRestore ? meta + " · before a restore" : meta
    }
}

/// Preview Restore: what the backup would change, then a confirmed restore. Shared by the
/// History sheet and Settings → Backups.
struct BackupRestorePanel: View {
    @EnvironmentObject private var store: JanusStore
    var record: BackupRecord
    var theme: JanusTheme
    var onClose: () -> Void
    @State private var phase: Phase = .loading
    @State private var isConfirming = false

    private enum Phase {
        case loading
        case ready(BackupRestorePreview)
        case restoring
        case restored(String)
        case failed(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Rectangle()
                .fill(theme.line)
                .frame(height: 1)
            content
        }
        .task(id: record.id) {
            await loadPreview()
        }
        .alert(
            "Restore the backup from \(HistoryFormatting.inlineTime(record.date, now: Date()))?",
            isPresented: $isConfirming
        ) {
            Button("Restore Backup", role: .destructive) {
                Task { await restore() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmationMessage)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Reading backup…")
                    .janusFont(theme, .s)
                    .foregroundStyle(theme.muted)
            }
        case let .ready(preview):
            readyContent(preview)
        case .restoring:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Backing up your library, then restoring…")
                    .janusFont(theme, .s)
                    .foregroundStyle(theme.muted)
            }
        case let .restored(message):
            HStack(spacing: 10) {
                Text(message)
                    .janusFont(theme, .s, .semibold, lineHeight: 1.45)
                    .foregroundStyle(theme.ok)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                closeButton("Done")
            }
        case let .failed(message):
            HStack(spacing: 10) {
                Text(message)
                    .janusFont(theme, .s, .semibold, lineHeight: 1.45)
                    .foregroundStyle(theme.bad)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                closeButton("Close")
            }
        }
    }

    @ViewBuilder
    private func readyContent(_ preview: BackupRestorePreview) -> some View {
        SheetSectionLabel(text: "Compared with your current library", theme: theme)
        FlowLayout(spacing: 6, rowSpacing: 6) {
            if !preview.addedBack.isEmpty {
                countChip("\(preview.addedBack.count) added back", color: theme.ok)
            }
            if !preview.removed.isEmpty {
                countChip("\(preview.removed.count) removed", color: theme.bad)
            }
            if !preview.changed.isEmpty {
                countChip("\(preview.changed.count) changed", color: theme.warn)
            }
            countChip("\(preview.unchangedCount) unchanged", color: theme.muted)
        }
        if preview.isIdentical {
            HStack(spacing: 10) {
                Text("This backup matches your current library.")
                    .janusFont(theme, .s)
                    .foregroundStyle(theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                closeButton("Close")
            }
        } else {
            DiffLinesView(lines: previewLines(preview), theme: theme)
            Text("Janus backs up your current library first. Snippets that aren’t in this backup move to Recently Deleted. Settings and private profile values stay as they are, and action grants are never restored.")
                .janusFont(theme, .xs, lineHeight: 1.45)
                .foregroundStyle(theme.faint)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel", action: onClose)
                    .buttonStyle(PillButtonStyle(theme: theme, kind: .surface, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 7))
                Button("Restore This Backup…") {
                    isConfirming = true
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .s, weight: .emphasized, horizontalPadding: 14, verticalPadding: 7))
                .disabled(store.history.isBackingUp)
            }
        }
    }

    private func closeButton(_ title: String) -> some View {
        Button(title, action: onClose)
            .buttonStyle(PillButtonStyle(theme: theme, kind: .surface, textStyle: .s, weight: .semibold, horizontalPadding: 14, verticalPadding: 7))
    }

    private func countChip(_ label: String, color: Color) -> some View {
        StatusCapsule(label: label, color: color, theme: theme, fillOpacity: 0.14, textStyle: .xs, weight: .emphasized, horizontalPadding: 10, verticalPadding: 3)
    }

    private func previewLines(_ preview: BackupRestorePreview) -> [DiffLine] {
        let limit = 8
        var lines = preview.addedBack.map { DiffLine(sign: .added, text: $0.title) }
            + preview.removed.map { DiffLine(sign: .removed, text: $0.title) }
            + preview.changed.map { DiffLine(sign: .context, text: "Changed: \($0.title)") }
        if lines.count > limit {
            let more = lines.count - limit
            lines = Array(lines.prefix(limit)) + [DiffLine(sign: .context, text: "… and \(more) more")]
        }
        return lines
    }

    private var confirmationMessage: String {
        guard case let .ready(preview) = phase else { return "" }
        var parts: [String] = []
        if !preview.addedBack.isEmpty { parts.append("\(HistoryFormatting.count(preview.addedBack.count, "snippet")) added back") }
        if !preview.changed.isEmpty { parts.append("\(preview.changed.count) changed") }
        if !preview.removed.isEmpty { parts.append("\(preview.removed.count) moved to Recently Deleted") }
        let summary = parts.isEmpty ? "" : parts.joined(separator: ", ") + ". "
        return summary + "Janus backs up your current library first, so you can undo this. Action grants are not restored."
    }

    private func loadPreview() async {
        phase = .loading
        do {
            phase = .ready(try await store.history.restorePreview(for: record))
        } catch {
            phase = .failed("Couldn’t read this backup: \(error.localizedDescription)")
        }
    }

    private func restore() async {
        phase = .restoring
        do {
            phase = .restored(try await store.restoreBackup(record))
        } catch {
            phase = .failed("The backup wasn’t restored: \(error.localizedDescription)")
        }
    }
}
