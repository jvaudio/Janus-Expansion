import Foundation
import Testing
@testable import JanusCore

@Suite("JavaScript sandbox service")
struct JavaScriptSandboxServiceTests {
    @Test("executes deterministic JavaScript with explicit input")
    func executesDeterministicJavaScript() {
        let context = ExpansionContext(
            focusedApplication: FocusedApplication(bundleIdentifier: "com.example.App", processName: "Example"),
            clipboardText: " copied ",
            selectedText: "hello",
            currentDate: Date(timeIntervalSince1970: 1_800_000_000),
            localeIdentifier: "en_US",
            userVariables: ["name": "Janus"]
        )

        let result = JavaScriptSandboxService.execute(JavaScriptExecutionRequest(
            source: #"return Janus.uppercase(input.selection) + Janus.trim(input.clipboard) + input.variables.name;"#,
            context: context
        ))

        #expect(result.status == .succeeded)
        #expect(result.output == "HELLOcopiedJanus")
    }

    @Test("serializes object output as json")
    func serializesObjectOutput() {
        let result = JavaScriptSandboxService.execute(JavaScriptExecutionRequest(
            source: #"({ selected: input.selection, app: input.focusedApp.processName })"#,
            context: ExpansionContext(
                focusedApplication: FocusedApplication(processName: "Notes"),
                selectedText: "text"
            )
        ))

        #expect(result.status == .succeeded)
        #expect(result.output == #"{"selected":"text","app":"Notes"}"#)
    }

    @Test("denies network filesystem process and infinite loop patterns")
    func deniesUnsafePatterns() {
        let review = JavaScriptSandboxService.review(source: #"fetch("https://example.com"); process.env; while (true) {}"#)
        let result = JavaScriptSandboxService.execute(JavaScriptExecutionRequest(source: #"fetch("https://example.com")"#))

        #expect(!review.isAllowed)
        #expect(review.deniedPatterns.contains("fetch"))
        #expect(review.deniedPatterns.contains("process"))
        #expect(review.deniedPatterns.contains("while (true)"))
        #expect(result.status == .denied)
    }

    @Test("reports thrown exceptions without host access")
    func reportsExceptions() {
        let result = JavaScriptSandboxService.execute(JavaScriptExecutionRequest(source: #"throw new Error("nope");"#))

        #expect(result.status == .failed)
        #expect(result.message.contains("nope"))
    }
}
