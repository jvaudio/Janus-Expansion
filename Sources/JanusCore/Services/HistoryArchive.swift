import Foundation

/// On-disk history and backups, kept on this Mac outside the synced library:
///
///     History/Versions/<snippet id>.json   one snippet's versions, newest first
///     History/RecentlyDeleted.json         Recently Deleted
///     Backups/Janus Backup <date>/         library.json, profiles.json, Assets/, backup.json
///
/// Every file is written atomically; folders are 0700 and files 0600. A backup is assembled in
/// a hidden staging folder and moved into place in one step, so a partial backup is never listed.
public enum HistoryArchive {
    public struct Folders: Sendable {
        public var history: URL
        public var backups: URL
        /// Where the snippets' image assets live, named `<content hash>.<extension>`.
        public var assets: URL

        public init(history: URL, backups: URL, assets: URL) {
            self.history = history
            self.backups = backups
            self.assets = assets
        }

        public var versions: URL { history.appendingPathComponent("Versions", isDirectory: true) }
        public var trashFile: URL { history.appendingPathComponent("RecentlyDeleted.json") }
    }

    public struct Loaded: Sendable {
        public var versions: [UUID: [SnippetVersion]]
        public var deleted: [DeletedSnippet]
        public var backups: [BackupRecord]
    }

    public struct BackupContents: Sendable {
        public var library: JanusLibrary
        public var profiles: [JanusProfile]
    }

    public static let libraryFileName = "library.json"
    public static let profilesFileName = "profiles.json"
    public static let recordFileName = "backup.json"
    public static let assetsFolderName = "Assets"
    static let stagingPrefix = ".in-progress-"

    /// Reads everything at launch. Staging folders left by an interrupted backup are removed.
    public static func load(_ folders: Folders) -> Loaded {
        Loaded(
            versions: loadVersions(in: folders.versions),
            deleted: loadTrash(from: folders.trashFile),
            backups: listBackups(in: folders.backups, cleaningUp: true)
        )
    }

    // MARK: Versions

    public static func loadVersions(in folder: URL) -> [UUID: [SnippetVersion]] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        var result: [UUID: [SnippetVersion]] = [:]
        for file in files where file.pathExtension == "json" {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  let data = try? Data(contentsOf: file),
                  let list = try? decoder.decode([SnippetVersion].self, from: data),
                  !list.isEmpty
            else { continue }
            result[id] = list.sorted { $0.date > $1.date }
        }
        return result
    }

    /// Writes one snippet's versions; an empty list deletes its file.
    public static func writeVersions(_ versions: [SnippetVersion], for snippetID: UUID, in folder: URL) throws {
        let url = folder.appendingPathComponent("\(snippetID.uuidString).json")
        guard !versions.isEmpty else {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            return
        }
        try writePrivately(JSONEncoder().encode(versions), to: url)
    }

    // MARK: Recently Deleted

    public static func loadTrash(from file: URL) -> [DeletedSnippet] {
        guard let data = try? Data(contentsOf: file),
              let items = try? JSONDecoder().decode([DeletedSnippet].self, from: data)
        else { return [] }
        return items.sorted { $0.deletedAt > $1.deletedAt }
    }

    public static func writeTrash(_ deleted: [DeletedSnippet], to file: URL) throws {
        try writePrivately(JSONEncoder().encode(deleted), to: file)
    }

    // MARK: Backups

    /// The backups in `folder`, newest first. Each record's path is where it actually is now.
    public static func listBackups(in folder: URL, cleaningUp: Bool = false) -> [BackupRecord] {
        let fileManager = FileManager.default
        let entries = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var records: [BackupRecord] = []
        for listed in entries {
            let name = listed.lastPathComponent
            // Build the path from `folder` itself, so it matches paths made from the same folder.
            let entry = folder.appendingPathComponent(name, isDirectory: true)
            if name.hasPrefix(stagingPrefix) {
                if cleaningUp { try? fileManager.removeItem(at: entry) }
                continue
            }
            guard !name.hasPrefix("."),
                  let data = try? Data(contentsOf: entry.appendingPathComponent(recordFileName)),
                  var record = try? JSONDecoder().decode(BackupRecord.self, from: data)
            else { continue }
            record.path = entry.path
            records.append(record)
        }
        return records.sorted { $0.date > $1.date }
    }

    /// Writes a backup of the library, the asset files its snippets use, and profiles (whose
    /// private values are blanked here, whatever the caller passes).
    public static func createBackup(
        library: JanusLibrary,
        profiles: [JanusProfile],
        kind: BackupKind,
        date: Date,
        folders: Folders
    ) throws -> BackupRecord {
        let fileManager = FileManager.default
        try createPrivateDirectory(folders.backups)
        let staging = folders.backups.appendingPathComponent(stagingPrefix + UUID().uuidString, isDirectory: true)
        try createPrivateDirectory(staging)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try writePrivately(encoder.encode(library), to: staging.appendingPathComponent(libraryFileName))
            try writePrivately(
                encoder.encode(LibraryBackupService.sanitizedProfiles(profiles)),
                to: staging.appendingPathComponent(profilesFileName)
            )

            let hashes = LibraryBackupService.assetHashes(in: library)
            var copiedHashes = Set<String>()
            if !hashes.isEmpty {
                let assetsFolder = staging.appendingPathComponent(assetsFolderName, isDirectory: true)
                try createPrivateDirectory(assetsFolder)
                for file in regularFiles(in: folders.assets) {
                    let hash = file.deletingPathExtension().lastPathComponent
                    guard hashes.contains(hash) else { continue }
                    try fileManager.copyItem(at: file, to: assetsFolder.appendingPathComponent(file.lastPathComponent))
                    copiedHashes.insert(hash)
                }
            }

            let destination = uniqueBackupFolder(for: date, in: folders.backups)
            let record = BackupRecord(
                date: date,
                snippetCount: library.snippets.count,
                assetCount: copiedHashes.count,
                byteSize: folderSize(staging),
                path: destination.path,
                kind: kind
            )
            try writePrivately(encoder.encode(record), to: staging.appendingPathComponent(recordFileName))
            try fileManager.moveItem(at: staging, to: destination)
            return record
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
    }

    /// Reads a backup's library and profiles. Only folders inside `backupsFolder` are read.
    public static func loadBackup(_ record: BackupRecord, backupsFolder: URL) throws -> BackupContents {
        let folder = URL(fileURLWithPath: record.path, isDirectory: true)
        guard isInside(folder, backupsFolder) else { throw CocoaError(.fileReadNoPermission) }
        let data = try Data(contentsOf: folder.appendingPathComponent(libraryFileName))
        let library = try JSONDecoder().decode(JanusLibrary.self, from: data)
        let profiles = (try? Data(contentsOf: folder.appendingPathComponent(profilesFileName)))
            .flatMap { try? JSONDecoder().decode([JanusProfile].self, from: $0) } ?? []
        // Backups never hold private values; blank any that were edited in by hand.
        return BackupContents(library: library, profiles: LibraryBackupService.sanitizedProfiles(profiles))
    }

    /// Deletes a backup. Only folders inside `backupsFolder` are ever removed.
    public static func deleteBackup(atPath path: String, backupsFolder: URL) {
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        guard isInside(folder, backupsFolder) else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// A backup's copy of the asset with `contentHash`, if it has one.
    public static func assetFile(contentHash: String, inBackupAt path: String) -> URL? {
        let folder = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(assetsFolderName, isDirectory: true)
        return regularFiles(in: folder).first { $0.deletingPathExtension().lastPathComponent == contentHash }
    }

    // MARK: Helpers

    static func writePrivately(_ data: Data, to url: URL) throws {
        try createPrivateDirectory(url.deletingLastPathComponent())
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func createPrivateDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    static func regularFiles(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        return files.filter { file in
            guard let values = try? file.resourceValues(forKeys: Set(keys)) else { return false }
            return values.isRegularFile == true && values.isSymbolicLink != true
        }
    }

    static func folderSize(_ folder: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else {
            return 0
        }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true {
                total += Int64(values?.fileSize ?? 0)
            }
        }
        return total
    }

    static func uniqueBackupFolder(for date: Date, in folder: URL) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = "Janus Backup \(formatter.string(from: date))"
        var candidate = folder.appendingPathComponent(base, isDirectory: true)
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(suffix)", isDirectory: true)
            suffix += 1
        }
        return candidate
    }

    static func isInside(_ url: URL, _ folder: URL) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let root = folder.standardizedFileURL.resolvingSymlinksInPath().path
        return path.hasPrefix(root + "/") && path != root
    }
}
