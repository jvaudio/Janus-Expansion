import Foundation

/// Both delays are suspension points at which focus or user input can change. No key event
/// may be posted after either suspension without checking the captured target again.
@MainActor
public enum VerifiedInsertionTransaction {
    /// - Parameter settleTimeout: how much longer to keep re-checking the target, after the
    ///   commit delay and again after the settle delay, when it does not yet verify. Editors that update their accessible text
    ///   asynchronously (Electron apps such as Obsidian, especially with an autocomplete popup
    ///   open) can report the deletion late. Each re-check is a full `isTargetCurrent()` call,
    ///   so typing or a focus change during the wait still cancels.
    public static func perform(
        commitDelay: Duration,
        settleDelay: Duration,
        settleTimeout: Duration = .zero,
        pollInterval: Duration = .milliseconds(25),
        isTargetCurrent: () -> Bool,
        verifyAndDelete: () -> Bool,
        insert: () -> Void,
        cancel: () -> Void,
        sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) async {
        /// Re-checks the target until it verifies or `settleTimeout` of elapsed time runs out.
        /// The deadline counts real time, including time spent in `isTargetCurrent()`.
        func waitForTarget() async throws -> Bool {
            let deadline = now().advanced(by: settleTimeout)
            while !Task.isCancelled, !isTargetCurrent() {
                let remaining = now().duration(to: deadline)
                guard pollInterval > .zero, remaining > .zero else { return false }
                try await sleep(min(pollInterval, remaining))
            }
            return !Task.isCancelled
        }
        do {
            if commitDelay > .zero { try await sleep(commitDelay) }
            guard try await waitForTarget(), verifyAndDelete() else { cancel(); return }
            if settleDelay > .zero { try await sleep(settleDelay) }
            guard try await waitForTarget() else { cancel(); return }
            insert()
        } catch {
            cancel()
        }
    }
}
