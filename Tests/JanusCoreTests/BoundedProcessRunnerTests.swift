import Foundation
import Testing
@testable import JanusCore

@Suite("Bounded process runner")
struct BoundedProcessRunnerTests {
    @Test("drains both output streams while bounding captured data")
    func drainsAndBoundsOutput() async throws {
        let result = try await BoundedProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "yes o | head -c 200000; yes e | head -c 200000 >&2"],
            timeoutSeconds: 5,
            maximumOutputBytes: 32_768
        )

        #expect(result.exitCode == 0)
        #expect(result.standardOutput.utf8.count == 32_768)
        #expect(result.standardError.utf8.count == 32_768)
    }

    @Test("terminates a process that exceeds its timeout")
    func timesOut() async {
        await #expect(throws: BoundedProcessRunnerError.self) {
            try await BoundedProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["2"],
                timeoutSeconds: 0.05
            )
        }
    }
}
