import Testing
@testable import JanusCore

@Suite("Key macro semantics")
struct KeyMacroSemanticsTests {
    @Test("parses simple key macro source")
    func parsesSimpleSource() throws {
        let definition = try KeyMacroSemantics.parse("tab tab")
        let analysis = KeyMacroSemantics.analyze(definition)

        #expect(definition.steps.map { $0.key.lowercased() } == ["tab", "tab"])
        #expect(analysis.risk == .low)
        #expect(analysis.displaySequence == "Tab -> Tab")
    }

    @Test("parses structured key macro json")
    func parsesStructuredJSON() throws {
        let json = """
        {
          "steps": [
            {
              "id": "00000000-0000-0000-0000-000000000001",
              "key": "tab",
              "modifiers": [],
              "repeatCount": 3,
              "delayMilliseconds": 20
            }
          ]
        }
        """

        let definition = try KeyMacroSemantics.parse(json)
        let analysis = KeyMacroSemantics.analyze(definition)

        #expect(definition.steps.first?.repeatCount == 3)
        #expect(analysis.risk == .low)
        #expect(analysis.displaySequence == "Tab x3")
    }

    @Test("flags enter escape modifiers and arbitrary keys for review")
    func flagsRiskySequences() {
        let definition = KeyMacroDefinition(steps: [
            KeyMacroStep(key: "enter"),
            KeyMacroStep(key: "s", modifiers: [.command]),
            KeyMacroStep(key: "escape")
        ])

        let analysis = KeyMacroSemantics.analyze(definition)

        #expect(analysis.risk == .reviewRequired)
        #expect(analysis.issues.count >= 3)
        #expect(analysis.issues.contains { $0.message.contains("requires review") })
    }
}
