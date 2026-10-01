import Foundation

/// A snippet named in a restore preview.
public struct BackupRestoreItem: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String

    public init(id: UUID, title: String) {
        self.id = id
        self.title = title
    }
}

/// What restoring a backup would do to the current library.
public struct BackupRestorePreview: Equatable, Sendable {
    /// Snippets in the backup that aren't in the library now.
    public var addedBack: [BackupRestoreItem]
    /// Snippets in the library now that aren't in the backup. Restoring moves them to Recently Deleted.
    public var removed: [BackupRestoreItem]
    /// Snippets in both whose content differs.
    public var changed: [BackupRestoreItem]
    public var unchangedCount: Int
    public var backupSnippetCount: Int
    public var currentSnippetCount: Int

    public init(
        addedBack: [BackupRestoreItem] = [],
        removed: [BackupRestoreItem] = [],
        changed: [BackupRestoreItem] = [],
        unchangedCount: Int = 0,
        backupSnippetCount: Int = 0,
        currentSnippetCount: Int = 0
    ) {
        self.addedBack = addedBack
        self.removed = removed
        self.changed = changed
        self.unchangedCount = unchangedCount
        self.backupSnippetCount = backupSnippetCount
        self.currentSnippetCount = currentSnippetCount
    }

    public var isIdentical: Bool {
        addedBack.isEmpty && removed.isEmpty && changed.isEmpty
    }
}

/// Local backups: schedule, retention, restore previews, and the restore itself.
/// Restoring never brings back action grants or private profile values.
public enum LibraryBackupService {
    // MARK: Schedule and retention

    /// When the next automatic backup is due: one interval after the latest backup, or now when
    /// there is none. Nil when automatic backups are off.
    public static func nextAutomaticBackupDate(latestBackup: Date?, settings: BackupSettings, now: Date) -> Date? {
        guard settings.automaticBackups else { return nil }
        guard let latestBackup else { return now }
        return latestBackup.addingTimeInterval(settings.frequency.interval)
    }

    /// Backups older than `keepDays`. The newest backup is always kept, so a long break never
    /// leaves the Mac without one.
    public static func expiredBackups(_ records: [BackupRecord], keepDays: Int, now: Date) -> [BackupRecord] {
        let sorted = records.sorted { $0.date > $1.date }
        guard let newest = sorted.first else { return [] }
        let cutoff = now.addingTimeInterval(-TimeInterval(max(1, keepDays)) * 86_400)
        return sorted.filter { $0.id != newest.id && $0.date < cutoff }
    }

    /// The distinct asset files the library's snippets use, by content hash.
    public static func assetHashes(in library: JanusLibrary) -> Set<String> {
        Set(library.snippets.flatMap { $0.assets.map(\.contentHash) })
    }

    // MARK: Restore

    /// Compares a backup with the current library, snippet by snippet.
    public static func preview(current: JanusLibrary, backup: JanusLibrary) -> BackupRestorePreview {
        let currentByID = Dictionary(current.snippets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let backupIDs = Set(backup.snippets.map(\.id))
        var preview = BackupRestorePreview(backupSnippetCount: backup.snippets.count, currentSnippetCount: current.snippets.count)
        for snippet in backup.snippets {
            if let existing = currentByID[snippet.id] {
                if SnippetHistoryService.hasMeaningfulChanges(from: existing, to: snippet) {
                    preview.changed.append(BackupRestoreItem(id: snippet.id, title: snippet.title))
                } else {
                    preview.unchangedCount += 1
                }
            } else {
                preview.addedBack.append(BackupRestoreItem(id: snippet.id, title: snippet.title))
            }
        }
        preview.removed = current.snippets
            .filter { !backupIDs.contains($0.id) }
            .map { BackupRestoreItem(id: $0.id, title: $0.title) }
        return preview
    }

    /// The library after restoring `backup`. Settings and usage stay as they are now. Action
    /// grants are never taken from the backup: the current grants survive only for snippets the
    /// restore leaves unchanged, and every restored action that changed goes back to review.
    public static func restoredLibrary(current: JanusLibrary, backup: JanusLibrary) -> JanusLibrary {
        var restored = backup
        restored.manifest.schemaVersion = max(current.manifest.schemaVersion, backup.manifest.schemaVersion)
        restored.manifest.settings = current.manifest.settings

        let currentByID = Dictionary(current.snippets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var unchangedIDs = Set<UUID>()
        for index in restored.snippets.indices {
            var snippet = restored.snippets[index]
            if let existing = currentByID[snippet.id], !SnippetHistoryService.hasMeaningfulChanges(from: existing, to: snippet) {
                // Keep the live copy, including its trust, for snippets the restore doesn't change.
                restored.snippets[index] = existing
                unchangedIDs.insert(snippet.id)
                continue
            }
            snippet.action?.lastResult = nil
            // A restore never raises trust above what the snippet has today.
            if let existing = currentByID[snippet.id], existing.trust != .trusted {
                snippet.trust = existing.trust
            }
            if SnippetRestoreService.isAction(snippet), snippet.trust != .disabled {
                snippet.trust = .packageReviewRequired
            }
            restored.snippets[index] = snippet
        }

        restored.manifest.actionPermissionGrants = current.manifest.actionPermissionGrants
            .filter { unchangedIDs.contains($0.snippetID) }

        // A package the library no longer has comes back unreviewed; existing packages keep today's trust.
        let currentPackages = Dictionary(current.manifest.packages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for index in restored.manifest.packages.indices {
            let id = restored.manifest.packages[index].id
            if let existing = currentPackages[id] {
                restored.manifest.packages[index].trust = existing.trust
            } else if restored.manifest.packages[index].trust == .trusted {
                restored.manifest.packages[index].trust = .packageReviewRequired
            }
        }

        let restoredIDs = Set(restored.snippets.map(\.id))
        restored.usageMetrics = current.usageMetrics.filter { restoredIDs.contains($0.snippetID) }
        return restored
    }

    // MARK: Profiles

    /// Profiles as stored in a backup: private values are blanked, never written.
    public static func sanitizedProfiles(_ profiles: [JanusProfile]) -> [JanusProfile] {
        profiles.map { profile in
            var copy = profile
            copy.variables = copy.variables.map { variable in
                var variable = variable
                if variable.isPrivate { variable.value = "" }
                return variable
            }
            return copy
        }
    }

    /// Profiles after a restore: the backup's profiles and shared values, with each private
    /// value kept from this Mac (backups never hold them). Profiles created since stay.
    public static func restoredProfiles(backup: [JanusProfile], current: [JanusProfile]) -> [JanusProfile] {
        let currentByID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result = backup.map { profile -> JanusProfile in
            var restored = profile
            let existing = currentByID[profile.id]
            restored.variables = profile.variables.map { variable in
                guard variable.isPrivate else { return variable }
                var variable = variable
                let local = existing?.variables.first { $0.id == variable.id }
                    ?? existing?.variables.first { $0.key == variable.key }
                variable.value = local?.value ?? ""
                return variable
            }
            return restored
        }
        let backupIDs = Set(backup.map(\.id))
        result += current.filter { !backupIDs.contains($0.id) }
        if result.filter(\.isDefault).count > 1 {
            var seenDefault = false
            for index in result.indices where result[index].isDefault {
                if seenDefault { result[index].isDefault = false }
                seenDefault = true
            }
        }
        return result
    }
}

// MARK: - Formatting

/// Dates, sizes, and meta lines for History & Recovery and Settings → Backups.
public enum HistoryFormatting {
    /// "Today, 10:39 AM", "Yesterday, 9:02 AM", "Sep 24, 4:15 PM", or "Sep 24, 2025, 4:15 PM".
    public static func versionTime(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let time = timeText(date, calendar: calendar, locale: locale)
        if calendar.isDate(date, inSameDayAs: now) { return "Today, \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday, \(time)"
        }
        return "\(dayText(date, now: now, calendar: calendar, locale: locale)), \(time)"
    }

    /// `versionTime` without "Today, ", as in the inspector's History group.
    public static func compactVersionTime(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let text = versionTime(date, now: now, calendar: calendar, locale: locale)
        return text.hasPrefix("Today, ") ? String(text.dropFirst("Today, ".count)) : text
    }

    /// "Last backup today at 9:00 AM", "Last backup yesterday at 9:00 AM", "Last backup Sep 27 at 9:00 AM".
    public static func lastBackupTitle(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        "Last backup " + inlineTime(date, now: now, calendar: calendar, locale: locale)
    }

    /// A time for the middle of a sentence: "today at 9:00 AM", "yesterday at 9:00 AM", "Sep 27 at 9:00 AM".
    public static func inlineTime(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let time = timeText(date, calendar: calendar, locale: locale)
        if calendar.isDate(date, inSameDayAs: now) { return "today at \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "yesterday at \(time)"
        }
        return "\(dayText(date, now: now, calendar: calendar, locale: locale)) at \(time)"
    }

    /// "84 snippets · 12 assets · 4.2 MB".
    public static func backupMeta(_ record: BackupRecord) -> String {
        "\(count(record.snippetCount, "snippet")) · \(count(record.assetCount, "asset")) · \(byteCount(record.byteSize))"
    }

    /// "4.2 MB".
    public static func byteCount(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: max(0, bytes))
    }

    /// "Daily at 9:00 AM · keeps 30 days · stored on this Mac". The time of day comes from the
    /// latest backup, since the next one is due one interval after it.
    public static func scheduleDescription(
        _ settings: BackupSettings,
        latestBackup: Date?,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        var cadence = settings.frequency.label
        if let latestBackup {
            let time = timeText(latestBackup, calendar: calendar, locale: locale)
            switch settings.frequency {
            case .hourly:
                break
            case .daily:
                cadence = "Daily at \(time)"
            case .weekly:
                let weekday = formatted(latestBackup, template: "EEEE", calendar: calendar, locale: locale)
                cadence = "Weekly on \(weekday) at \(time)"
            }
        }
        return "\(cadence) · keeps \(count(settings.keepDays, "day")) · stored on this Mac"
    }

    /// "Deleted 2 days ago · from Personal · 28 days left".
    public static func deletedMeta(_ item: DeletedSnippet, retentionDays: Int?, now: Date) -> String {
        var parts = [deletedAgo(item.deletedAt, now: now)]
        if let origin = item.originName, !origin.isEmpty {
            parts.append("from \(origin)")
        }
        if let daysLeft = SnippetHistoryService.daysLeft(for: item, retentionDays: retentionDays, now: now) {
            parts.append(daysLeft <= 0 ? "removed soon" : "\(count(daysLeft, "day")) left")
        }
        return parts.joined(separator: " · ")
    }

    /// "Deleted just now", "Deleted today", "Deleted yesterday", or "Deleted 5 days ago".
    public static func deletedAgo(_ date: Date, now: Date) -> String {
        let elapsed = now.timeIntervalSince(date)
        if elapsed < 60 { return "Deleted just now" }
        let days = Int(elapsed / 86_400)
        switch days {
        case ..<1: return "Deleted today"
        case 1: return "Deleted yesterday"
        default: return "Deleted \(days) days ago"
        }
    }

    /// The Recently Deleted footer, for the current retention setting.
    public static func trashFooter(retentionDays: Int?) -> String {
        guard let retentionDays else {
            return "Items stay here until you delete them. Change this in Settings → Backups."
        }
        return "Items are removed permanently after \(count(retentionDays, "day")). Change this in Settings → Backups."
    }

    /// "1 snippet", "84 snippets".
    public static func count(_ value: Int, _ noun: String) -> String {
        value == 1 ? "1 \(noun)" : "\(value) \(noun)s"
    }

    private static func timeText(_ date: Date, calendar: Calendar, locale: Locale) -> String {
        formatted(date, template: "jmm", calendar: calendar, locale: locale)
    }

    private static func dayText(_ date: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return formatted(date, template: sameYear ? "MMMd" : "yMMMd", calendar: calendar, locale: locale)
    }

    private static func formatted(_ date: Date, template: String, calendar: Calendar, locale: Locale) -> String {
        // Some locales put a narrow no-break space before AM/PM; match the design's plain space.
        formatterCache.string(from: date, template: template, calendar: calendar, locale: locale)
            .replacingOccurrences(of: "\u{202F}", with: " ")
    }

    private static let formatterCache = DateFormatterCache()
}

/// Date formatters are costly to build and these run for every row, so they are reused.
private final class DateFormatterCache: @unchecked Sendable {
    private let lock = NSLock()
    private var formatters: [String: DateFormatter] = [:]

    func string(from date: Date, template: String, calendar: Calendar, locale: Locale) -> String {
        let key = "\(template)|\(locale.identifier)|\(calendar.identifier)|\(calendar.timeZone.identifier)"
        lock.lock()
        defer { lock.unlock() }
        if let formatter = formatters[key] {
            return formatter.string(from: date)
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        formatters[key] = formatter
        return formatter.string(from: date)
    }
}
