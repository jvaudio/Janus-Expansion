import AppKit
import Foundation
import JanusCore
import UniformTypeIdentifiers

enum SnippetAssetStore {
    static let maximumBytes = SnippetAssetIntegrityPolicy.maximumBytes
    static var directoryURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Janus/Assets", isDirectory: true)
    }

    static func importImage(from source: URL, accessibilityDescription: String) throws -> SnippetAsset {
        try requireRegularFile(at: source)
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        guard data.count <= maximumBytes else { throw AssetError.tooLarge }
        guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else { throw AssetError.invalidImage }
        let type = UTType(filenameExtension: source.pathExtension.lowercased())
        guard let type, [UTType.png, .jpeg, .gif, .heic, .tiff].contains(where: { type.conforms(to: $0) }) else { throw AssetError.unsupportedType }
        let hash = SnippetAssetIntegrityPolicy.contentHash(for: data)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let destination = directoryURL.appendingPathComponent("\(hash).\(source.pathExtension.lowercased())")
        try store(data, at: destination)
        return SnippetAsset(contentHash: hash, mediaType: type.preferredMIMEType ?? "image/png", originalFilename: source.lastPathComponent,
                            byteSize: data.count, pixelWidth: Int(image.size.width), pixelHeight: Int(image.size.height),
                            accessibilityDescription: accessibilityDescription)
    }

    static func data(for asset: SnippetAsset) -> Data? {
        data(for: asset, candidates: files(in: directoryURL).filter { $0.deletingPathExtension().lastPathComponent == asset.contentHash })
    }

    static func fileIndex(in directory: URL = directoryURL) -> [String: [URL]] {
        Dictionary(grouping: files(in: directory)) { $0.deletingPathExtension().lastPathComponent }
    }

    private static func files(in directory: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        )) ?? []
    }

    static func data(for asset: SnippetAsset, candidates: [URL]) -> Data? {
        for url in candidates {
            guard (try? requireRegularFile(at: url)) != nil,
                  let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                  let size = values.fileSize,
                  size <= maximumBytes,
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  SnippetAssetIntegrityPolicy.validates(data, for: asset),
                  validImage(data, mediaType: asset.mediaType)
            else { continue }
            return data
        }
        return nil
    }

    static func importSyncedAsset(_ asset: SnippetAsset, from source: URL) throws {
        try requireRegularFile(at: source)
        let values = try source.resourceValues(forKeys: [.fileSizeKey])
        guard let size = values.fileSize, size <= maximumBytes else { throw AssetError.tooLarge }
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        guard SnippetAssetIntegrityPolicy.validates(data, for: asset) else { throw AssetError.integrityMismatch }
        guard validImage(data, mediaType: asset.mediaType) else { throw AssetError.invalidImage }

        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let destination = directoryURL.appendingPathComponent(source.lastPathComponent)
        try store(data, at: destination)
    }

    private static func requireRegularFile(at url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw AssetError.notRegularFile }
    }

    private static func validImage(_ data: Data, mediaType: String) -> Bool {
        guard let type = UTType(mimeType: mediaType),
              [UTType.png, .jpeg, .gif, .heic, .tiff].contains(where: { type.conforms(to: $0) })
        else { return false }
        guard let image = NSImage(data: data) else { return false }
        return image.size.width > 0 && image.size.height > 0
    }

    private static func store(_ data: Data, at destination: URL) throws {
        try data.write(to: destination, options: [.atomic, .completeFileProtection])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
    }

    enum AssetError: LocalizedError { case tooLarge, invalidImage, unsupportedType, integrityMismatch, notRegularFile
        var errorDescription: String? { switch self { case .tooLarge: "Images must be 10 MiB or smaller."; case .invalidImage: "The selected file is not a valid image."; case .unsupportedType: "Use PNG, JPEG, GIF, HEIC, or TIFF."; case .integrityMismatch: "The synced image does not match its recorded size or checksum."; case .notRegularFile: "Image assets must be regular files, not links or directories." } }
    }
}
