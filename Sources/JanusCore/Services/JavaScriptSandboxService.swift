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
    private static let maximumSourceBytes = 4_096
    private static let maximumExpressionDepth = 64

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
            ("control flow", ["while (", "while(", "for (", "for(", "do {", "switch (", "switch(", "try {", "try{", "catch ("]),
            ("function definition", ["function", "=>", "class "]),
            ("dynamic evaluation", ["eval", "constructor", "Function("]),
            ("unbounded allocation", ["Array(", ".repeat(", "Map(", "Set(", "Proxy("]),
            ("regular expression", ["RegExp(", ".test(", ".match(", ".replace("]),
            ("async work", ["Promise", "setTimeout", "setInterval"]),
            ("throw", ["throw "])
        ]
        var found = checks.compactMap { check in
            check.patterns.contains { source.localizedCaseInsensitiveContains($0) } ? check.label : nil
        }
        if source.utf8.count > maximumSourceBytes {
            found.append("source length")
        }
        if expressionSource(from: source) == nil {
            found.append("statements")
        }
        if maximumDelimiterDepth(in: source) > maximumExpressionDepth {
            found.append("expression depth")
        }
        found = Array(Set(found)).sorted()
        if found.isEmpty {
            return JavaScriptSandboxReview(
                isAllowed: true,
                message: "JavaScript runs as a bounded expression with Janus input only; statements and dynamic code are unavailable."
            )
        }

        return JavaScriptSandboxReview(
            isAllowed: false,
            deniedPatterns: found,
            message: "JavaScript source references syntax outside the bounded sandbox: \(found.joined(separator: ", "))."
        )
    }

    public static func execute(_ request: JavaScriptExecutionRequest) -> JavaScriptExecutionResult {
        let safety = review(source: request.source)
        guard safety.isAllowed else {
            return JavaScriptExecutionResult(status: .denied, message: safety.message)
        }

        let started = Date()
        var result = evaluate(request)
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

        guard let source = expressionSource(from: request.source) else {
            return JavaScriptExecutionResult(status: .denied, message: "JavaScript must be a single bounded expression.")
        }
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

    private static func expressionSource(from source: String) -> String? {
        var expression = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if expression.hasPrefix("return ") {
            expression.removeFirst("return ".count)
        }
        if expression.hasSuffix(";") {
            expression.removeLast()
        }
        expression = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expression.isEmpty, !expression.contains(";") else { return nil }
        return "(\(expression))"
    }

    private static func maximumDelimiterDepth(in source: String) -> Int {
        var depth = 0
        var maximumDepth = 0
        var quote: Character?
        var isEscaped = false
        for character in source {
            if let activeQuote = quote {
                if isEscaped {
                    isEscaped = false
                } else if character == "\\" {
                    isEscaped = true
                } else if character == activeQuote {
                    quote = nil
                }
                continue
            }
            if character == "\"" || character == "'" {
                quote = character
            } else if "([{".contains(character) {
                depth += 1
                maximumDepth = max(maximumDepth, depth)
            } else if ")]}".contains(character) {
                depth = max(0, depth - 1)
            }
        }
        return maximumDepth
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
