import Foundation
import Testing
@testable import JanusCore

@Suite("Library backups")
struct LibraryBackupServiceTests {
    private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func snippet(_ title: String, body: String = "Body", id: UUID = UUID()) -> Snippet {
        Snippet(id: id, title: title, triggers: [SnippetTrigger(kind: .prefix, value: title.lowercased())], markdown: body, updatedAt: base)
    }

    private func record(daysAgo: Double, now: Date, kind: BackupKind = .automatic) -> BackupRecord {
        BackupRecord(date: now.addingTimeInterval(-daysAgo * 86_400), snippetCount: 1, assetCount: 0, byteSize: 100, path: "/tmp/\(daysAgo)", kind: kind)
    }

    // MARK: Schedule and retention

    @Test("the next automatic backup is one interval after the latest")
    func schedule() {
        var settings = BackupSettings()
        settings.frequency = .daily
        #expect(LibraryBackupService.nextAutomaticBackupDate(latestBackup: base, settings: settings, now: base) == base.addingTimeInterval(86_400))
        #expect(LibraryBackupService.nextAutomaticBackupDate(latestBackup: nil, settings: settings, now: base) == base)
        settings.frequency = .hourly
        #expect(LibraryBackupService.nextAutomaticBackupDate(latestBackup: base, settings: settings, now: base) == base.addingTimeInterval(3_600))
        settings.automaticBackups = false
        #expect(LibraryBackupService.nextAutomaticBackupDate(latestBackup: base, settings: settings, now: base) == nil)
    }

    @Test("backups older than the keep setting expire, but the newest always stays")
    func retention() {
        let now = base
        let fresh = record(daysAgo: 1, now: now)
        let old = record(daysAgo: 8, now: now)
        let older = record(daysAgo: 40, now: now)
        #expect(Set(LibraryBackupService.expiredBackups([fresh, old, older], keepDays: 7, now: now).map(\.id)) == [old.id, older.id])
        #expect(LibraryBackupService.expiredBackups([fresh, old, older], keepDays: 30, now: now).map(\.id) == [older.id])
        // A Mac that sat unused keeps its only backup.
        #expect(LibraryBackupService.expiredBackups([older], keepDays: 7, now: now).isEmpty)
    }

    @Test("records written before backup kinds decode as manual")
    func recordDecoding() throws {
        let json = #"{"id":"\#(UUID().uuidString)","date":0,"snippetCount":3,"assetCount":1,"byteSize":42,"path":"/x"}"#
        let decoded = try JSONDecoder().decode(BackupRecord.self, from: Data(json.utf8))
        #expect(decoded.kind == .manual)
        #expect(decoded.snippetCount == 3)
        let roundTrip = try JSONDecoder().decode(BackupRecord.self, from: JSONEncoder().encode(record(daysAgo: 0, now: base, kind: .beforeRestore)))
        #expect(roundTrip.kind == .beforeRestore)
    }

    // MARK: Restore

    @Test("preview counts snippets added back, removed, and changed")
    func preview() {
        let kept = snippet("Kept")
        let edited = snippet("Edited")
        let deleted = snippet("Deleted")
        let added = snippet("Added")
        var editedNow = edited
        editedNow.markdown = "Newer body"
        var keptTouched = kept
        keptTouched.updatedAt = base.addingTimeInterval(60)

        let backup = JanusLibrary(snippets: [kept, edited, deleted])
        let current = JanusLibrary(snippets: [keptTouched, editedNow, added])
        let preview = LibraryBackupService.preview(current: current, backup: backup)

        #expect(preview.addedBack.map(\.title) == ["Deleted"])
        #expect(preview.removed.map(\.title) == ["Added"])
        #expect(preview.changed.map(\.title) == ["Edited"])
        #expect(preview.unchangedCount == 1)
        #expect(!preview.isIdentical)
        #expect(LibraryBackupService.preview(current: backup, backup: backup).isIdentical)
    }

    @Test("a restore keeps settings, never restores grants, and never raises trust")
    func restoredLibrary() {
        var unchangedAction = snippet("Unchanged Action")
        unchangedAction.insertionMode = .action
        unchangedAction.action = ActionDefinition(kind: .shell, source: "echo same")
        var changedAction = snippet("Changed Action")
        changedAction.insertionMode = .action
        changedAction.action = ActionDefinition(kind: .shell, source: "echo old")
        changedAction.trust = .trusted
        var reviewed = snippet("Reviewed", body: "old")
        reviewed.trust = .trusted

        var backup = JanusLibrary(snippets: [unchangedAction, changedAction, reviewed])
        backup.manifest.settings.uiTextScale = 1.5
        backup.manifest.actionPermissionGrants = [
            ActionPermissionGrant(snippetID: changedAction.id, capabilities: [.shell]),
            ActionPermissionGrant(snippetID: reviewed.id, capabilities: [.fullHostAccess])
        ]
        let package = PackageRecord(name: "old-package", source: .espansoHub(name: "old-package"), trust: .trusted)
        backup.manifest.packages = [package]

        var current = JanusLibrary(snippets: [unchangedAction])
        var currentChanged = changedAction
        currentChanged.action = ActionDefinition(kind: .shell, source: "echo new")
        var currentReviewed = reviewed
        currentReviewed.markdown = "new"
        currentReviewed.trust = .packageReviewRequired
        current.snippets += [currentChanged, currentReviewed]
        current.manifest.settings.uiTextScale = 1.0
        current.manifest.actionPermissionGrants = [
            ActionPermissionGrant(snippetID: unchangedAction.id, capabilities: [.shell]),
            ActionPermissionGrant(snippetID: changedAction.id, capabilities: [.shell])
        ]

        let restored = LibraryBackupService.restoredLibrary(current: current, backup: backup)

        #expect(restored.manifest.settings.uiTextScale == 1.0)
        #expect(restored.manifest.actionPermissionGrants.map(\.snippetID) == [unchangedAction.id])
        let restoredChanged = restored.snippets.first { $0.id == changedAction.id }
        #expect(restoredChanged?.action?.source == "echo old")
        #expect(restoredChanged?.trust == .packageReviewRequired)
        let restoredReviewed = restored.snippets.first { $0.id == reviewed.id }
        #expect(restoredReviewed?.markdown == "old")
        #expect(restoredReviewed?.trust == .packageReviewRequired)
        #expect(restored.manifest.packages.first?.trust == .packageReviewRequired)
    }

    // MARK: Profiles

    @Test("backups blank private profile values and a restore keeps this Mac's private values")
    func profiles() {
        let shared = ProfileVariable(key: "company", value: "Acme")
        let secret = ProfileVariable(key: "phone", value: "555-0100", isPrivate: true)
        let profile = JanusProfile(name: "Acme", colorHex: "#AC8E68", variables: [shared, secret], isDefault: true)

        let backedUp = LibraryBackupService.sanitizedProfiles([profile])
        #expect(backedUp[0].variables.first { $0.key == "phone" }?.value == "")
        #expect(backedUp[0].variables.first { $0.key == "company" }?.value == "Acme")

        var edited = profile
        edited.variables[0].value = "Acme Corp"
        let newer = JanusProfile(name: "New Client", colorHex: "#0A84FF")
        let restored = LibraryBackupService.restoredProfiles(backup: backedUp, current: [edited, newer])

        #expect(restored.count == 2)
        #expect(restored[0].variables.first { $0.key == "company" }?.value == "Acme")
        #expect(restored[0].variables.first { $0.key == "phone" }?.value == "555-0100")
        #expect(restored[1].id == newer.id)
    }

    // MARK: Formatting

    @Test("times, sizes, and schedule lines")
    func formatting() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let locale = Locale(identifier: "en_US")
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 9, day: 28, hour: 10, minute: 41)))
        let morning = try #require(calendar.date(from: DateComponents(year: 2026, month: 9, day: 28, hour: 10, minute: 39)))
        let yesterday = try #require(calendar.date(from: DateComponents(year: 2026, month: 9, day: 27, hour: 9, minute: 0)))
        let earlier = try #require(calendar.date(from: DateComponents(year: 2026, month: 9, day: 24, hour: 16, minute: 15)))
        let lastYear = try #require(calendar.date(from: DateComponents(year: 2025, month: 9, day: 24, hour: 16, minute: 15)))

        #expect(HistoryFormatting.versionTime(morning, now: now, calendar: calendar, locale: locale) == "Today, 10:39 AM")
        #expect(HistoryFormatting.versionTime(yesterday, now: now, calendar: calendar, locale: locale) == "Yesterday, 9:00 AM")
        #expect(HistoryFormatting.versionTime(earlier, now: now, calendar: calendar, locale: locale) == "Sep 24, 4:15 PM")
        #expect(HistoryFormatting.versionTime(lastYear, now: now, calendar: calendar, locale: locale) == "Sep 24, 2025, 4:15 PM")
        #expect(HistoryFormatting.compactVersionTime(morning, now: now, calendar: calendar, locale: locale) == "10:39 AM")
        #expect(HistoryFormatting.compactVersionTime(earlier, now: now, calendar: calendar, locale: locale) == "Sep 24, 4:15 PM")
        #expect(HistoryFormatting.lastBackupTitle(morning, now: now, calendar: calendar, locale: locale) == "Last backup today at 10:39 AM")

        let settings = BackupSettings(automaticBackups: true, frequency: .daily, keepDays: 30)
        let nine = try #require(calendar.date(from: DateComponents(year: 2026, month: 9, day: 28, hour: 9)))
        #expect(HistoryFormatting.scheduleDescription(settings, latestBackup: nine, calendar: calendar, locale: locale)
            == "Daily at 9:00 AM · keeps 30 days · stored on this Mac")
        #expect(HistoryFormatting.scheduleDescription(settings, latestBackup: nil, calendar: calendar, locale: locale)
            == "Daily · keeps 30 days · stored on this Mac")

        let backup = BackupRecord(date: nine, snippetCount: 84, assetCount: 1, byteSize: 4_200_000, path: "/x")
        let meta = HistoryFormatting.backupMeta(backup)
        #expect(meta.hasPrefix("84 snippets · 1 asset · "))
        #expect(meta.hasSuffix("MB"))
    }
}
