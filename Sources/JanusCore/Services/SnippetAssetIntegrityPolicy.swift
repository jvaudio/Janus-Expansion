import CryptoKit
import Foundation

public enum SnippetAssetIntegrityPolicy {
    public static let maximumBytes = 10 * 1_024 * 1_024
    public static let supportedMediaTypes: Set<String> = [
        "image/png", "image/jpeg", "image/gif", "image/heic", "image/tiff"
    ]

    public static func contentHash(for data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func validates(_ data: Data, for asset: SnippetAsset) -> Bool {
        !data.isEmpty
            && data.count <= maximumBytes
            && asset.byteSize == data.count
            && supportedMediaTypes.contains(asset.mediaType.lowercased())
            && asset.contentHash == contentHash(for: data)
    }
}
