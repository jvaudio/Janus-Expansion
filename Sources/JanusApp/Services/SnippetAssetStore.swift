import AppKit
import CryptoKit
import Foundation
import JanusCore
import UniformTypeIdentifiers

enum SnippetAssetStore {
    static let maximumBytes = 10 * 1_024 * 1_024
    static var directoryURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Janus/Assets", isDirectory: true)
    }

    static func importImage(from source: URL, accessibilityDescription: String) throws -> SnippetAsset {
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        guard data.count <= maximumBytes else { throw AssetError.tooLarge }
        guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else { throw AssetError.invalidImage }
        let type = UTType(filenameExtension: source.pathExtension.lowercased())
        guard let type, [UTType.png, .jpeg, .gif, .heic, .tiff].contains(where: { type.conforms(to: $0) }) else { throw AssetError.unsupportedType }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let destination = directoryURL.appendingPathComponent("\(hash).\(source.pathExtension.lowercased())")
        if !FileManager.default.fileExists(atPath: destination.path) { try data.write(to: destination, options: [.atomic, .completeFileProtection]); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path) }
        return SnippetAsset(contentHash: hash, mediaType: type.preferredMIMEType ?? "image/png", originalFilename: source.lastPathComponent,
                            byteSize: data.count, pixelWidth: Int(image.size.width), pixelHeight: Int(image.size.height),
                            accessibilityDescription: accessibilityDescription)
    }

    static func data(for asset: SnippetAsset) -> Data? {
        let candidates = (try? FileManager.default.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil)) ?? []
        guard let url = candidates.first(where: { $0.deletingPathExtension().lastPathComponent == asset.contentHash }) else { return nil }
        return try? Data(contentsOf: url)
    }

    enum AssetError: LocalizedError { case tooLarge, invalidImage, unsupportedType
        var errorDescription: String? { switch self { case .tooLarge: "Images must be 10 MiB or smaller."; case .invalidImage: "The selected file is not a valid image."; case .unsupportedType: "Use PNG, JPEG, GIF, HEIC, or TIFF." } }
    }
}
