import CoreML
import Foundation

/// all-MiniLM-L6-v2 sentence embeddings through Core ML (int8 weights, about 22 MB), for
/// semantic search (A1). The model mean-pools and L2-normalizes, so the cosine similarity of two
/// embeddings is their dot product. Runs on device; nothing leaves the Mac.
///
/// The app bundles `MiniLM.mlmodelc`, `vocab.txt`, and the model's Apache-2.0 license under
/// `Contents/Resources/SemanticSearch/`.
public final class SentenceEmbeddingModel: @unchecked Sendable {
    /// Stored with each embedding; embeddings from another model are recomputed.
    public static let identifier = "all-MiniLM-L6-v2-int8"
    public static let dimension = 384
    public static let maximumTokens = 256
    public static let modelFileName = "MiniLM.mlmodelc"
    public static let vocabularyFileName = "vocab.txt"

    public enum EmbeddingError: Error {
        case missingOutput
        case unexpectedShape
    }

    private let model: MLModel
    private let tokenizer: WordPieceTokenizer
    /// Core ML predictions on one model instance are serialized.
    private let lock = NSLock()

    /// `directory` holds `MiniLM.mlmodelc` and `vocab.txt`. The flexible input length keeps the
    /// model off the Neural Engine, and the CPU loads fastest (about 0.3 s; a query embeds in
    /// about 5 ms, a snippet in about 9 ms on Apple silicon).
    public init(directory: URL, computeUnits: MLComputeUnits = .cpuOnly) throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits
        model = try MLModel(contentsOf: directory.appendingPathComponent(Self.modelFileName), configuration: configuration)
        tokenizer = try WordPieceTokenizer(vocabularyURL: directory.appendingPathComponent(Self.vocabularyFileName))
    }

    /// True when `directory` has both model files.
    public static func isInstalled(in directory: URL) -> Bool {
        let manager = FileManager.default
        return manager.fileExists(atPath: directory.appendingPathComponent(modelFileName).path)
            && manager.fileExists(atPath: directory.appendingPathComponent(vocabularyFileName).path)
    }

    /// A unit-length embedding of `text`; text past 256 tokens is ignored.
    public func embed(_ text: String) throws -> [Float] {
        let ids = tokenizer.encode(text, maximumLength: Self.maximumTokens)
        let shape = [1, NSNumber(value: ids.count)]
        let inputIDs = try MLMultiArray(shape: shape, dataType: .int32)
        let attentionMask = try MLMultiArray(shape: shape, dataType: .int32)
        for (index, id) in ids.enumerated() {
            inputIDs[index] = NSNumber(value: id)
            attentionMask[index] = 1
        }
        let input = try MLDictionaryFeatureProvider(dictionary: [
            "input_ids": MLFeatureValue(multiArray: inputIDs),
            "attention_mask": MLFeatureValue(multiArray: attentionMask)
        ])

        lock.lock()
        let output: MLFeatureProvider
        do {
            output = try model.prediction(from: input)
        } catch {
            lock.unlock()
            throw error
        }
        lock.unlock()

        guard let array = output.featureValue(for: "embedding")?.multiArrayValue else {
            throw EmbeddingError.missingOutput
        }
        guard array.count == Self.dimension else { throw EmbeddingError.unexpectedShape }
        // Read through the multi-index subscript so any output strides are respected.
        let zero = NSNumber(value: 0)
        var vector = (0..<Self.dimension).map { array[[zero, NSNumber(value: $0)]].floatValue }
        // The model normalizes already; renormalize so fp16 rounding does not skew cosines.
        let norm = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        if norm > 0 {
            vector = vector.map { $0 / norm }
        }
        return vector
    }
}
