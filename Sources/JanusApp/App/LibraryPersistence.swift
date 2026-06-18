import Foundation
import JanusCore

enum LibraryPersistence {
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
        let directory = applicationSupportURL
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let data = try encodedData(library)
        try data.write(to: libraryURL, options: [.atomic])
    }

    static var syncRepositoryURL: URL {
        applicationSupportURL.appendingPathComponent("GitHubSync", isDirectory: true)
    }

    static func load(from url: URL) throws -> JanusLibrary {
        let data = try Data(contentsOf: url)
        return try decoder.decode(JanusLibrary.self, from: data)
    }

    static func write(_ library: JanusLibrary, to url: URL) throws {
        let data = try encodedData(library)
        try data.write(to: url, options: [.atomic])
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
}
