import Foundation
import JanusCore
import os

enum LibraryPersistence {
    private static let signposter = OSSignposter(
        subsystem: "com.janusapp.Janus",
        category: "LibraryPersistence"
    )

    static func load() -> JanusLibrary? {
        let url = libraryURL
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }

        do {
            let data = try Data(contentsOf: url)
            return try decoder.decode(JanusLibrary.self, from: data)
        } catch {
            NSLog("Janus could not load local library: \(error.localizedDescription)")
            return nil
        }
    }

    static func save(_ library: JanusLibrary) throws {
        let interval = signposter.beginInterval("Save Library")
        defer { signposter.endInterval("Save Library", interval) }
        let directory = applicationSupportURL
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try protectDirectory(directory)

        let data = try encodedData(library)
        try data.write(to: libraryURL, options: protectedWriteOptions)
        try protectFile(libraryURL)
    }

    static func saveErrorDescription(_ library: JanusLibrary) -> String? {
        do {
            try save(library)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    static var syncRepositoryURL: URL {
        applicationSupportURL.appendingPathComponent("GitHubSync", isDirectory: true)
    }

    static func load(from url: URL) throws -> JanusLibrary {
        let data = try Data(contentsOf: url)
        return try decoder.decode(JanusLibrary.self, from: data)
    }

    static func write(_ library: JanusLibrary, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try protectDirectory(url.deletingLastPathComponent())

        let data = try encodedData(library)
        try data.write(to: url, options: protectedWriteOptions)
        try protectFile(url)
    }

    static func encodedData(_ library: JanusLibrary) throws -> Data {
        try encoder.encode(library)
    }

    private static var applicationSupportURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Janus", isDirectory: true)
    }

    private static var libraryURL: URL {
        applicationSupportURL.appendingPathComponent("library.json")
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        JSONDecoder()
    }

    private static var protectedWriteOptions: Data.WritingOptions {
        [.atomic, .completeFileProtection]
    }

    private static func protectDirectory(_ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    private static func protectFile(_ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
