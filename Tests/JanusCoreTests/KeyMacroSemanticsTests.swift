import Foundation
import Testing
@testable import JanusCore

@Suite("Key macro semantics")
struct KeyMacroSemanticsTests {
    @Test("clamps decoded macro work and delays")
    func clampsDecodedMacroValues() throws {
        let json = """
        {"steps":[{"key":"tab","modifiers":[],"repeatCount":-5,"delayMilliseconds":-10},{"key":"tab","modifiers":[],"repeatCount":999999,"delayMilliseconds":999999}]}
        """
        let definition = try JSONDecoder().decode(KeyMacroDefinition.self, from: Data(json.utf8))

        #expect(definition.steps[0].repeatCount == 1)
        #expect(definition.steps[0].delayMilliseconds == 0)
        #expect(definition.steps[1].repeatCount == KeyMacroStep.maximumRepeatCount)
        #expect(definition.steps[1].delayMilliseconds == KeyMacroStep.maximumDelayMilliseconds)
    }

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
