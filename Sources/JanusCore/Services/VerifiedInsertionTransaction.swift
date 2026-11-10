import Foundation

/// Both delays are suspension points at which focus or user input can change. No key event
/// may be posted after either suspension without checking the captured target again.
@MainActor
public enum VerifiedInsertionTransaction {
    public static func perform(
        commitDelay: Duration,
        settleDelay: Duration,
        isTargetCurrent: () -> Bool,
        verifyAndDelete: () -> Bool,
        insert: () -> Void,
        cancel: () -> Void,
        sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async {
        do {
            if commitDelay > .zero { try await sleep(commitDelay) }
            guard !Task.isCancelled, isTargetCurrent(), verifyAndDelete() else { cancel(); return }
            if settleDelay > .zero { try await sleep(settleDelay) }
            guard !Task.isCancelled, isTargetCurrent() else { cancel(); return }
            insert()
        } catch {
            cancel()
        }
    }
}
