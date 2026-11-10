import Foundation

/// Debounces query inference, discards stale results, and never blocks the UI on inference.
/// The injected operation is asynchronous; the app runs Core ML on a background task.
@MainActor
public final class QueryEmbeddingScheduler {
    private let embed: @Sendable (String) async -> [Float]?
    private let didChange: @MainActor () -> Void
    private let delay: Duration
    private(set) var task: Task<Void, Never>?
    private var requestedQuery: String?
    private var generation = 0
    private var cache: [String: [Float]] = [:]

    public init(delay: Duration = .milliseconds(150), embed: @escaping @Sendable (String) async -> [Float]?, didChange: @escaping @MainActor () -> Void) {
        self.delay = delay
        self.embed = embed
        self.didChange = didChange
    }

    public func value(for query: String) -> [Float]? {
        if requestedQuery != query {
            generation &+= 1
            task?.cancel()
            requestedQuery = query
            task = nil
        }
        if let cached = cache[query] { return cached }
        guard task == nil else { return nil }
        let token = generation
        let embed = embed
        task = Task { [weak self, delay] in
            do { try await Task.sleep(for: delay) } catch { return }
            let vector = await embed(query)
            guard !Task.isCancelled, let self, self.generation == token else { return }
            // Retain this completed task for failed queries, avoiding a render/retry loop.
            if let vector {
                if self.cache.count >= 64 { self.cache.removeAll(keepingCapacity: true) }
                self.cache[query] = vector
                self.didChange()
            }
        }
        return nil
    }

    public func cancel(clearCache: Bool = false) {
        generation &+= 1
        task?.cancel()
        task = nil
        requestedQuery = nil
        if clearCache { cache = [:] }
    }

    /// Useful to await the currently requested result without polling.
    public func waitForCurrentRequest() async { await task?.value }
}
