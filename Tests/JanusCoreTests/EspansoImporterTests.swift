import Testing
@testable import JanusCore

@Suite("Espanso importer")
struct EspansoImporterTests {
    @Test("imports text replacements as trusted snippets")
    func importsTextReplacement() {
        let yaml = """
        matches:
          - trigger: ":gm"
            replace: "Good morning"
            word: true
            propagate_case: true
        """

        let result = EspansoImporter.importMatches(from: yaml, packageName: "basic")
        let snippet = result.snippets.first

        #expect(result.warnings.isEmpty)
        #expect(snippet?.title == ":gm")
        #expect(snippet?.triggers.first?.kind == .prefix)
        #expect(snippet?.triggers.first?.value == "gm")
        #expect(snippet?.triggers.first?.usesDefaultPrefix == true)
        #expect(snippet?.triggers.first?.wordBoundary == true)
        #expect(snippet?.triggers.first?.propagateCase == true)
        #expect(snippet?.trust == .trusted)
    }

    @Test("imports executable vars as review-required actions")
    func importsActionAsReviewRequired() {
        let yaml = """
        matches:
          - trigger: ":sum"
            replace: "{{result}}"
            vars:
              - name: result
                type: shell
                params:
                  cmd: "expr 1 + 1"
        """

        let result = EspansoImporter.importMatches(from: yaml, packageName: "math")
        let snippet = result.snippets.first

        #expect(snippet?.insertionMode == .action)
        #expect(snippet?.trust == .packageReviewRequired)
        #expect(snippet?.action != nil)
    }
}
