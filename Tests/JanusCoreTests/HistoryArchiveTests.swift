import Foundation
import Testing
@testable import JanusCore

@Suite("History archive on disk")
struct HistoryArchiveTests {
    private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func makeFolders() throws -> (HistoryArchive.Folders, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("JanusHistoryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let folders = HistoryArchive.Folders(
            history: root.appendingPathComponent("History", isDirectory: true),
            backups: root.appendingPathComponent("Backups", isDirectory: true),
            assets: root.appendingPathComponent("Assets", isDirectory: true)
        )
        return (folders, root)
    }

    private func snippet(_ title: String) -> Snippet {
        Snippet(title: title, triggers: [SnippetTrigger(kind: .prefix, value: title.lowercased())], markdown: "Body of \(title)", updatedAt: base)
    }

    @Test("versions and Recently Deleted round-trip, and an empty history removes its file")
    func versionsAndTrash() throws {
        let (folders, root) = try makeFolders()
        defer { try? FileManager.default.removeItem(at: root) }
        let item = snippet("Zoom Link")
        let older = SnippetVersion(snippetID: item.id, date: base, change: .created, summary: "Created", snapshot: item)
        let newer = SnippetVersion(snippetID: item.id, date: base.addingTimeInterval(60), summary: "Edited body text", snapshot: item)

        try HistoryArchive.writeVersions([older, newer], for: item.id, in: folders.versions)
        let trash = [
            DeletedSnippet(snippet: snippet("Old"), deletedAt: base, originName: "Personal"),
            DeletedSnippet(snippet: snippet("New"), deletedAt: base.addingTimeInterval(100), originName: "Work")
        ]
        try HistoryArchive.writeTrash(trash, to: folders.trashFile)

        let loaded = HistoryArchive.load(folders)
        #expect(loaded.versions[item.id]?.map(\.id) == [newer.id, older.id])
        #expect(loaded.deleted.map(\.snippet.title) == ["New", "Old"])
        #expect(loaded.deleted.first?.originName == "Work")

        let attributes = try FileManager.default.attributesOfItem(atPath: folders.trashFile.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        try HistoryArchive.writeVersions([], for: item.id, in: folders.versions)
        #expect(HistoryArchive.loadVersions(in: folders.versions).isEmpty)
    }

    @Test("a backup holds the library, its assets, and profiles without private values")
    func backupRoundTrip() throws {
        let (folders, root) = try makeFolders()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: folders.assets, withIntermediateDirectories: true)
        try Data("png-bytes".utf8).write(to: folders.assets.appendingPathComponent("abc123.png"))
        try Data("unused".utf8).write(to: folders.assets.appendingPathComponent("unused.png"))

        var withImage = snippet("Logo")
        withImage.assets = [SnippetAsset(contentHash: "abc123", mediaType: "image/png", originalFilename: "logo.png", byteSize: 9, accessibilityDescription: "Logo")]
        let library = JanusLibrary(snippets: [withImage, snippet("Plain")])
        let profile = JanusProfile(
            name: "Acme",
            colorHex: "#AC8E68",
            variables: [ProfileVariable(key: "company", value: "Acme"), ProfileVariable(key: "phone", value: "555-0100", isPrivate: true)]
        )

        let record = try HistoryArchive.createBackup(library: library, profiles: [profile], kind: .manual, date: base, folders: folders)

        #expect(record.snippetCount == 2)
        #expect(record.assetCount == 1)
        #expect(record.byteSize > 0)
        let folder = URL(fileURLWithPath: record.path, isDirectory: true)
        let assetNames = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Assets").path)
        #expect(assetNames == ["abc123.png"])
        let profilesText = try String(contentsOf: folder.appendingPathComponent(HistoryArchive.profilesFileName), encoding: .utf8)
        #expect(!profilesText.contains("555-0100"))

        let listed = HistoryArchive.listBackups(in: folders.backups)
        #expect(listed.map(\.id) == [record.id])
        #expect(listed.first?.path == folder.path)

        let contents = try HistoryArchive.loadBackup(record, backupsFolder: folders.backups)
        #expect(contents.library == library)
        #expect(contents.profiles.first?.variables.first { $0.key == "company" }?.value == "Acme")
        #expect(contents.profiles.first?.variables.first { $0.key == "phone" }?.value == "")
        #expect(HistoryArchive.assetFile(contentHash: "abc123", inBackupAt: record.path)?.lastPathComponent == "abc123.png")
    }

    @Test("interrupted backups are cleaned up, names never collide, and deletes stay inside Backups")
    func backupHousekeeping() throws {
        let (folders, root) = try makeFolders()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = JanusLibrary(snippets: [snippet("One")])

        let first = try HistoryArchive.createBackup(library: library, profiles: [], kind: .automatic, date: base, folders: folders)
        let second = try HistoryArchive.createBackup(library: library, profiles: [], kind: .beforeRestore, date: base, folders: folders)
        #expect(first.path != second.path)

        let staging = folders.backups.appendingPathComponent(".in-progress-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let loaded = HistoryArchive.load(folders)
        #expect(loaded.backups.count == 2)
        #expect(!FileManager.default.fileExists(atPath: staging.path))
        #expect(Set(loaded.backups.map(\.kind)) == [.automatic, .beforeRestore])

        let outside = root.appendingPathComponent("Keep", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        HistoryArchive.deleteBackup(atPath: outside.path, backupsFolder: folders.backups)
        #expect(FileManager.default.fileExists(atPath: outside.path))
        #expect(throws: (any Error).self) {
            try HistoryArchive.loadBackup(BackupRecord(date: base, snippetCount: 0, assetCount: 0, byteSize: 0, path: outside.path), backupsFolder: folders.backups)
        }

        HistoryArchive.deleteBackup(atPath: first.path, backupsFolder: folders.backups)
        #expect(HistoryArchive.listBackups(in: folders.backups).map(\.id) == [second.id])
    }
}
