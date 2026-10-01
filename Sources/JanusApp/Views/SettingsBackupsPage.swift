import JanusCore
import SwiftUI

/// Settings → Backups: automatic backups, version history, and Recently Deleted.
struct BackupsSettingsPage: View {
    @EnvironmentObject private var store: JanusStore
    var theme: JanusTheme

    var body: some View {
        BackupsSettingsContent(history: store.history, theme: theme)
    }
}

private struct BackupsSettingsContent: View {
    @EnvironmentObject private var store: JanusStore
    @ObservedObject var history: LibraryHistoryStore
    var theme: JanusTheme
    @State private var expandedBackupID: UUID?

    /// Settings lists the newest backups; History & Recovery lists them all.
    private static let listedBackupLimit = 12

    private static let restoreItems: [(label: String, sub: String?, isWarning: Bool)] = [
        ("Content, fields, and formatting", "Every saved version of the snippet", false),
        ("Images and assets", "Stored alongside the backup", false),
        ("Tags, folders, and triggers", nil, false),
        ("Profiles", "Private values are excluded", false),
        ("Action grants", "Never restored — you review them again", true)
    ]

    private var settings: BackupSettings {
        store.library.manifest.settings.backup
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            statusBanner
            automaticBackupsGroup
            historyAndTrashGroup
            restoreGroup
            recentBackupsGroup
        }
    }

    // MARK: Status

    private struct BannerState {
        var mark: String
        var title: String
        var subtitle: String
        var color: Color
    }

    private var bannerState: BannerState {
        if let error = history.backupError {
            return BannerState(mark: "!", title: "The last backup didn’t finish", subtitle: error, color: theme.bad)
        }
        if let latest = history.latestBackup {
            return BannerState(
                mark: "✓",
                title: HistoryFormatting.lastBackupTitle(latest.date, now: Date()),
                subtitle: HistoryFormatting.backupMeta(latest) + " · stored on this Mac",
                color: theme.ok
            )
        }
        return BannerState(
            mark: "!",
            title: "No backups yet",
            subtitle: settings.automaticBackups
                ? "The first automatic backup runs shortly after Janus opens. Back up now to keep a copy on this Mac right away."
                : "Automatic backups are off. Back up now to keep a copy of your library on this Mac.",
            color: theme.warn
        )
    }

    private var statusBanner: some View {
        let state = bannerState
        return HStack(spacing: 16) {
            Text(state.mark)
                .janusFont(theme, .xl, .heavy)
                .foregroundStyle(state.color)
                .frame(width: theme.s(48), height: theme.s(48))
                .background(state.color.opacity(0.18), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(state.title)
                    .janusFont(theme, .l, .bold)
                    .fixedSize(horizontal: false, vertical: true)
                Text(state.subtitle)
                    .janusFont(theme, .s)
                    .foregroundStyle(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 3)
            }
            .frame(minWidth: 220, maxWidth: .infinity, alignment: .leading)
            Button(history.isBackingUp ? "Backing Up…" : "Back Up Now") {
                store.backUpNow()
            }
            .buttonStyle(PillButtonStyle(theme: theme, kind: .primary, textStyle: .s, weight: .emphasized, horizontalPadding: 15, verticalPadding: 7))
            .disabled(history.isBackingUp || !history.isLoaded)
            .help("Save a copy of your library and its images on this Mac now")
        }
        // CSS padding 18×20 plus the 1pt border.
        .padding(.vertical, 19)
        .padding(.horizontal, 21)
        .janusSurface(state.color.opacity(0.10), cornerRadius: 18, border: state.color.opacity(0.30))
        .accessibilityElement(children: .contain)
    }

    // MARK: Automatic backups

    private var automaticBackupsGroup: some View {
        SettingsGroup(title: "Automatic backups", theme: theme) {
            SettingsRow(title: "Back up automatically", subtitle: String?.none, theme: theme) {
                JanusToggle(
                    isOn: Binding(
                        get: { settings.automaticBackups },
                        set: { value in store.updateBackupSettings { $0.automaticBackups = value } }
                    ),
                    theme: theme,
                    accessibilityLabel: "Back up automatically"
                )
            }
            GroupedDivider(theme: theme)
            SettingsRow(title: "Frequency", subtitle: String?.none, theme: theme) {
                segmented(
                    BackupFrequency.allCases.map { SegmentOption(value: $0, label: $0.label) },
                    selection: Binding(
                        get: { settings.frequency },
                        set: { value in store.updateBackupSettings { $0.frequency = value } }
                    ),
                    label: "Frequency"
                )
            }
            GroupedDivider(theme: theme)
            SettingsRow(title: "Keep backups for", subtitle: String?.none, theme: theme) {
                segmented(
                    BackupSettings.keepDayChoices.map { SegmentOption(value: $0, label: "\($0) days") },
                    selection: Binding(
                        get: { settings.keepDays },
                        set: { value in store.updateBackupSettings { $0.keepDays = value } }
                    ),
                    label: "Keep backups for"
                )
            }
            GroupedDivider(theme: theme)
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Location")
                        .janusFont(theme, .m)
                    Text(history.paths.displayBackupsPath)
                        .janusFont(theme, .xs, mono: true, lineHeight: 1.45)
                        .foregroundStyle(theme.faint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .padding(.top, 2)
                }
                .frame(minWidth: 200, maxWidth: .infinity, alignment: .leading)
                Button("Show in Finder") {
                    store.revealBackupsInFinder()
                }
                .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 15, verticalPadding: 7))
                .help("Open the backups folder in Finder")
            }
            .padding(.vertical, 13)
            .padding(.horizontal, 18)
        }
    }

    // MARK: History & trash

    private var historyAndTrashGroup: some View {
        SettingsGroup(title: "History & trash", theme: theme) {
            SettingsRow(title: "Versions kept per snippet", subtitle: String?.none, theme: theme) {
                segmented(
                    BackupSettings.versionLimitChoices.map { SegmentOption(value: $0, label: $0.map(String.init) ?? "Unlimited") },
                    selection: Binding(
                        get: { settings.versionsPerSnippet },
                        set: { value in store.updateBackupSettings { $0.versionsPerSnippet = value } }
                    ),
                    label: "Versions kept per snippet"
                )
            }
            GroupedDivider(theme: theme)
            SettingsRow(title: "Empty Recently Deleted after", subtitle: String?.none, theme: theme) {
                segmented(
                    BackupSettings.trashRetentionChoices.map { SegmentOption(value: $0, label: $0.map { "\($0) days" } ?? "Never") },
                    selection: Binding(
                        get: { settings.trashRetentionDays },
                        set: { value in store.updateBackupSettings { $0.trashRetentionDays = value } }
                    ),
                    label: "Empty Recently Deleted after"
                )
            }
        }
    }

    private func segmented<Value: Hashable>(_ options: [SegmentOption<Value>], selection: Binding<Value>, label: String) -> some View {
        CapsuleSegmented(
            options: options,
            selection: selection,
            theme: theme,
            small: true,
            segmentHorizontalPadding: 12,
            accessibilityLabel: label
        )
    }

    // MARK: What a restore brings back

    private var restoreGroup: some View {
        SettingsGroup(title: "What a restore brings back", theme: theme) {
            ForEach(Self.restoreItems, id: \.label) { item in
                let color = item.isWarning ? theme.warn : theme.ok
                HStack(spacing: 12) {
                    Text(item.isWarning ? "!" : "✓")
                        .janusFont(theme, .xs, .heavy)
                        .foregroundStyle(color)
                        .frame(width: theme.s(24), height: theme.s(24))
                        .background(color.opacity(0.16), in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.label)
                            .janusFont(theme, .m)
                        if let sub = item.sub {
                            Text(sub)
                                .janusFont(theme, .xs)
                                .foregroundStyle(theme.faint)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 18)
                .overlay(alignment: .bottom) {
                    SettingsRowRule(theme: theme)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Recent backups

    private var recentBackupsGroup: some View {
        let listed = Array(history.backups.prefix(Self.listedBackupLimit))
        return SettingsGroup(title: "Recent backups", theme: theme) {
            if listed.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text(history.isLoaded ? "No backups yet" : "Loading backups…")
                        .janusFont(theme, .m, .semibold)
                    Text("Back Up Now saves your library, its images, and your profiles on this Mac.")
                        .janusFont(theme, .xs)
                        .foregroundStyle(theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
                .padding(.horizontal, 18)
            }
            ForEach(listed) { record in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(HistoryFormatting.versionTime(record.date, now: Date()))
                                .janusFont(theme, .m, .semibold)
                                .lineLimit(1)
                            Text(BackupDisplay.meta(record))
                                .janusFont(theme, .xs)
                                .foregroundStyle(theme.faint)
                                .lineLimit(1)
                                .padding(.top, 2)
                        }
                        .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
                        Button(expandedBackupID == record.id ? "Hide Preview" : "Preview Restore") {
                            toggle(record.id)
                        }
                        .buttonStyle(PillButtonStyle(theme: theme, kind: .secondary, textStyle: .s, weight: .semibold, horizontalPadding: 15, verticalPadding: 7))
                        .help("See what this backup would change before restoring it")
                    }
                    if expandedBackupID == record.id {
                        BackupRestorePanel(record: record, theme: theme) {
                            toggle(record.id)
                        }
                        .padding(.top, 12)
                        .transition(.opacity)
                    }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 18)
                .overlay(alignment: .bottom) {
                    SettingsRowRule(theme: theme)
                }
            }
            if history.backups.count > listed.count {
                Text("Showing the \(listed.count) most recent of \(history.backups.count) backups. All of them are in History & Recovery → Backups.")
                    .janusFont(theme, .xs)
                    .foregroundStyle(theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 18)
            }
        }
    }

    private func toggle(_ id: UUID) {
        withAnimation(.janus(0.3)) {
            expandedBackupID = expandedBackupID == id ? nil : id
        }
    }
}
