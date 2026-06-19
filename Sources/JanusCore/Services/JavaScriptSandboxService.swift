import Foundation
import JavaScriptCore

public struct JavaScriptExecutionRequest: Sendable {
    public var source: String
    public var context: ExpansionContext
    public var timeoutMilliseconds: Int

    public init(
        source: String,
        context: ExpansionContext = .preview,
        timeoutMilliseconds: Int = 250
    ) {
        self.source = source
        self.context = context
        self.timeoutMilliseconds = max(50, timeoutMilliseconds)
    }
}

public struct JavaScriptExecutionResult: Codable, Equatable, Sendable {
    public var status: ActionExecutionStatus
    public var output: String
    public var message: String
    public var durationMilliseconds: Int

    public init(
        status: ActionExecutionStatus,
        output: String = "",
        message: String,
        durationMilliseconds: Int = 0
    ) {
        self.status = status
        self.output = output
        self.message = message
        self.durationMilliseconds = durationMilliseconds
    }
}

public struct JavaScriptSandboxReview: Codable, Equatable, Sendable {
    public var isAllowed: Bool
    public var deniedPatterns: [String]
    public var message: String

    public init(isAllowed: Bool, deniedPatterns: [String] = [], message: String) {
        self.isAllowed = isAllowed
        self.deniedPatterns = deniedPatterns
        self.message = message
    }
}

public enum JavaScriptSandboxService {
    public static func review(source: String) -> JavaScriptSandboxReview {
        let checks: [(label: String, patterns: [String])] = [
            ("fetch", ["fetch"]),
            ("XMLHttpRequest", ["XMLHttpRequest"]),
            ("WebSocket", ["WebSocket"]),
            ("require", ["require("]),
            ("process", ["process.", "process[", "process.env"]),
            ("import(", ["import("]),
            ("File(", ["File("]),
            ("readFile", ["readFile"]),
            ("writeFile", ["writeFile"]),
            ("ObjectiveC", ["ObjectiveC"]),
            ("while (true)", ["while (true)", "while(true)"]),
            ("for (;;)", ["for (;;)", "for(;;)"])
        ]
        let found = checks.compactMap { check in
            check.patterns.contains { source.localizedCaseInsensitiveContains($0) } ? check.label : nil
        }
        if found.isEmpty {
            return JavaScriptSandboxReview(
                isAllowed: true,
                message: "JavaScript runs with Janus input only; filesystem, network, process, and environment APIs are unavailable."
            )
        }

        return JavaScriptSandboxReview(
            isAllowed: false,
            deniedPatterns: found.sorted(),
            message: "JavaScript source references APIs outside the sandbox: \(found.sorted().joined(separator: ", "))."
        )
    }

    public static func execute(_ request: JavaScriptExecutionRequest) -> JavaScriptExecutionResult {
        let safety = review(source: request.source)
        guard safety.isAllowed else {
            return JavaScriptExecutionResult(status: .denied, message: safety.message)
        }

        let started = Date()
        let box = JavaScriptExecutionBox()
        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue(label: "Janus.JavaScriptSandbox", qos: .userInitiated).async {
            box.result = evaluate(request)
            semaphore.signal()
        }

        let timeout = DispatchTime.now() + .milliseconds(request.timeoutMilliseconds)
        guard semaphore.wait(timeout: timeout) == .success else {
            return JavaScriptExecutionResult(
                status: .timedOut,
                message: "JavaScript execution exceeded \(request.timeoutMilliseconds)ms.",
                durationMilliseconds: elapsedMilliseconds(since: started)
            )
        }

        var result = box.result ?? JavaScriptExecutionResult(status: .failed, message: "JavaScript execution did not produce a result.")
        result.durationMilliseconds = elapsedMilliseconds(since: started)
        return result
    }

    private static func evaluate(_ request: JavaScriptExecutionRequest) -> JavaScriptExecutionResult {
        guard let context = JSContext() else {
            return JavaScriptExecutionResult(status: .failed, message: "JavaScript context could not be created.")
        }

        var exceptionMessage: String?
        context.exceptionHandler = { _, exception in
            exceptionMessage = exception?.toString()
        }

        context.setObject(inputObject(from: request.context), forKeyedSubscript: "input" as NSString)
        installHostAPI(in: context)

        let source = executableSource(request.source)
        let value = context.evaluateScript(source)
        if let exceptionMessage {
            return JavaScriptExecutionResult(status: .failed, message: exceptionMessage)
        }

        return JavaScriptExecutionResult(
            status: .succeeded,
            output: outputString(from: value),
            message: "JavaScript executed inside the Janus sandbox."
        )
    }

    private static func executableSource(_ source: String) -> String {
        if source.contains("return") || source.contains(";") {
            return """
            (function(input, Janus) {
            "use strict";
            \(source)
            })(input, Janus)
            """
        }
        return """
        (function(input, Janus) {
        "use strict";
        return (\(source));
        })(input, Janus)
        """
    }

    private static func inputObject(from context: ExpansionContext) -> [String: Any] {
        [
            "clipboard": context.clipboardText ?? "",
            "selection": context.selectedText ?? "",
            "currentDate": ISO8601DateFormatter().string(from: context.currentDate),
            "locale": context.localeIdentifier,
            "focusedApp": [
                "bundleIdentifier": context.focusedApplication?.bundleIdentifier ?? "",
                "processName": context.focusedApplication?.processName ?? "",
                "windowTitle": context.focusedApplication?.windowTitle ?? ""
            ],
            "variables": context.userVariables
        ]
    }

    private static func installHostAPI(in context: JSContext) {
        let host = JSValue(newObjectIn: context)
        let uppercase: @convention(block) (String) -> String = { value in
            value.uppercased()
        }
        let lowercase: @convention(block) (String) -> String = { value in
            value.lowercased()
        }
        let trim: @convention(block) (String) -> String = { value in
            value.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        host?.setObject(uppercase, forKeyedSubscript: "uppercase" as NSString)
        host?.setObject(lowercase, forKeyedSubscript: "lowercase" as NSString)
        host?.setObject(trim, forKeyedSubscript: "trim" as NSString)
        context.setObject(host, forKeyedSubscript: "Janus" as NSString)
    }

    private static func outputString(from value: JSValue?) -> String {
        guard let value, !value.isUndefined, !value.isNull else {
            return ""
        }
        if value.isObject {
            value.context.setObject(value, forKeyedSubscript: "__janusOutput" as NSString)
            if let json = value.context.evaluateScript("JSON.stringify(__janusOutput)")?.toString(),
               json != "undefined" {
                return json
            }
        }
        return value.toString()
    }

    private static func elapsedMilliseconds(since date: Date) -> Int {
        max(0, Int(Date().timeIntervalSince(date) * 1_000))
    }
}

private final class JavaScriptExecutionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storedResult: JavaScriptExecutionResult?

    var result: JavaScriptExecutionResult? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedResult
        }
        set {
            lock.lock()
            storedResult = newValue
            lock.unlock()
        }
    }
}
