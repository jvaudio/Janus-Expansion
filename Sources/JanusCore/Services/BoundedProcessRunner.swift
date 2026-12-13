import Darwin
import Foundation

public struct BoundedProcessResult: Sendable {
    public var exitCode: Int32
    public var standardOutput: String
    public var standardError: String

    public init(exitCode: Int32, standardOutput: String, standardError: String) {
        self.exitCode = exitCode
        self.standardOutput = standardOutput
        self.standardError = standardError
    }
}

public enum BoundedProcessRunnerError: LocalizedError, Sendable {
    case invalidTimeout
    case timedOut(TimeInterval)

    public var errorDescription: String? {
        switch self {
        case .invalidTimeout:
            return "The process timeout must be a finite positive duration."
        case let .timedOut(seconds):
            return "The process exceeded its \(Self.formatted(seconds)) timeout."
        }
    }

    private static func formatted(_ seconds: TimeInterval) -> String {
        seconds == floor(seconds) ? "\(Int(seconds))s" : "\(seconds)s"
    }
}

public enum BoundedProcessRunner {
    public static let maximumCapturedOutputBytes = 1_048_576
    public static let maximumTimeoutSeconds: TimeInterval = 300

    public static func run(
        executableURL: URL,
        arguments: [String],
        currentDirectoryURL: URL? = nil,
        environment: [String: String]? = nil,
        timeoutSeconds: TimeInterval = 120,
        maximumOutputBytes: Int = maximumCapturedOutputBytes,
        standardOutputFile: FileHandle? = nil
    ) async throws -> BoundedProcessResult {
        guard timeoutSeconds.isFinite, timeoutSeconds > 0 else {
            throw BoundedProcessRunnerError.invalidTimeout
        }
        let timeout = min(timeoutSeconds, maximumTimeoutSeconds)
        let captureLimit = max(0, min(maximumOutputBytes, maximumCapturedOutputBytes))

        return try await Task.detached(priority: .utility) {
            try runSynchronously(
                executableURL: executableURL,
                arguments: arguments,
                currentDirectoryURL: currentDirectoryURL,
                environment: environment,
                timeoutSeconds: timeout,
                maximumOutputBytes: captureLimit,
                standardOutputFile: standardOutputFile
            )
        }.value
    }

    private static func runSynchronously(
        executableURL: URL,
        arguments: [String],
        currentDirectoryURL: URL?,
        environment: [String: String]?,
        timeoutSeconds: TimeInterval,
        maximumOutputBytes: Int,
        standardOutputFile: FileHandle?
    ) throws -> BoundedProcessResult {
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectoryURL
        process.environment = environment
        process.standardOutput = standardOutputFile ?? outputPipe.fileHandleForWriting
        process.standardError = errorPipe

        let termination = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in termination.signal() }
        try process.run()

        let processID = process.processIdentifier
        let ownsProcessGroup = setpgid(processID, processID) == 0
        let outputCollector = BoundedPipeCollector(handle: outputPipe.fileHandleForReading, maximumBytes: maximumOutputBytes)
        let errorCollector = BoundedPipeCollector(handle: errorPipe.fileHandleForReading, maximumBytes: maximumOutputBytes)
        outputCollector.start()
        errorCollector.start()
        outputPipe.fileHandleForWriting.closeFile()
        errorPipe.fileHandleForWriting.closeFile()

        let milliseconds = max(50, Int(timeoutSeconds * 1_000))
        guard termination.wait(timeout: .now() + .milliseconds(milliseconds)) == .success else {
            terminate(process: process, processID: processID, ownsProcessGroup: ownsProcessGroup, termination: termination)
            outputCollector.stop()
            errorCollector.stop()
            throw BoundedProcessRunnerError.timedOut(timeoutSeconds)
        }

        outputCollector.finish()
        errorCollector.finish()
        return BoundedProcessResult(
            exitCode: process.terminationStatus,
            standardOutput: outputCollector.stringValue,
            standardError: errorCollector.stringValue
        )
    }

    private static func terminate(
        process: Process,
        processID: pid_t,
        ownsProcessGroup: Bool,
        termination: DispatchSemaphore
    ) {
        if ownsProcessGroup {
            _ = Darwin.kill(-processID, SIGTERM)
        } else {
            process.terminate()
        }
        if termination.wait(timeout: .now() + .milliseconds(250)) != .success {
            _ = Darwin.kill(ownsProcessGroup ? -processID : processID, SIGKILL)
            _ = termination.wait(timeout: .now() + .milliseconds(250))
        }
    }
}

private final class BoundedPipeCollector: @unchecked Sendable {
    private let handle: FileHandle
    private let maximumBytes: Int
    private let lock = NSLock()
    private let completion = DispatchGroup()
    private var data = Data()

    init(handle: FileHandle, maximumBytes: Int) {
        self.handle = handle
        self.maximumBytes = maximumBytes
    }

    func start() {
        completion.enter()
        DispatchQueue.global(qos: .utility).async {
            defer { self.completion.leave() }
            while let chunk = try? self.handle.read(upToCount: 65_536), !chunk.isEmpty {
                self.lock.lock()
                let remaining = max(0, self.maximumBytes - self.data.count)
                if remaining > 0 {
                    self.data.append(chunk.prefix(remaining))
                }
                self.lock.unlock()
            }
        }
    }

    func finish() {
        if completion.wait(timeout: .now() + .seconds(2)) != .success {
            stop()
        }
    }

    func stop() {
        try? handle.close()
        _ = completion.wait(timeout: .now() + .seconds(1))
    }

    var stringValue: String {
        lock.lock()
        defer { lock.unlock() }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
