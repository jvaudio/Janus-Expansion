import Testing
@testable import JanusCore

@Suite("Text transform service")
struct TextTransformServiceTests {
    @Test("wraps text for common insertion formats")
    func wrapsText() throws {
        #expect(try TextTransformService.apply(.wrapDoubleQuotes, to: "hello").text == #""hello""#)
        #expect(try TextTransformService.apply(.wrapCodeBlock, to: "let x = 1").text == "```\nlet x = 1\n```")
        #expect(try TextTransformService.apply(.markdownLink, to: "Janus").text == "[Janus](https://)")
    }

    @Test("sorts lines deterministically")
    func sortsLines() throws {
        let text = "beta\nAlpha\ngamma\n"

        #expect(try TextTransformService.apply(.sortLinesAscending, to: text).text == "Alpha\nbeta\ngamma\n")
        #expect(try TextTransformService.apply(.sortLinesDescending, to: text).text == "gamma\nbeta\nAlpha\n")
    }

    @Test("changes case")
    func changesCase() throws {
        #expect(try TextTransformService.apply(.uppercase, to: "Good morning").text == "GOOD MORNING")
        #expect(try TextTransformService.apply(.lowercase, to: "Good Morning").text == "good morning")
        #expect(try TextTransformService.apply(.titleCase, to: "good MORNING").text == "Good Morning")
    }

    @Test("normalizes common markdown shapes")
    func normalizesMarkdown() throws {
        let text = "###Heading\n* first\n+ second\nplain  "

        let transformed = try TextTransformService.apply(.normalizeMarkdown, to: text).text

        #expect(transformed == "### Heading\n- first\n- second\nplain")
    }

    @Test("formats and minifies json")
    func formatsJSON() throws {
        let compact = #"{"b":2,"a":1}"#
        let pretty = try TextTransformService.apply(.prettyPrintJSON, to: compact).text

        #expect(pretty.contains(#""a" : 1"#))
        #expect(pretty.contains(#""b" : 2"#))
        #expect(try TextTransformService.apply(.minifyJSON, to: pretty).text == #"{"a":1,"b":2}"#)
    }

    @Test("encodes and decodes url text")
    func urlCoding() throws {
        let encoded = try TextTransformService.apply(.urlEncode, to: "hello world&x=1").text

        #expect(encoded == "hello%20world&x=1")
        #expect(try TextTransformService.apply(.urlDecode, to: encoded).text == "hello world&x=1")
    }

    @Test("reformats common dates to iso")
    func reformatsDates() throws {
        #expect(try TextTransformService.apply(.reformatDate, to: "6/18/2026").text == "2026-06-18")
        #expect(try TextTransformService.apply(.reformatDate, to: "June 18, 2026").text == "2026-06-18")
    }

    @Test("rejects unavailable input and invalid structured text")
    func rejectsInvalidInput() {
        #expect(throws: TextTransformError.emptyInput) {
            try TextTransformService.apply(.uppercase, to: "")
        }
        #expect(throws: TextTransformError.invalidJSON) {
            try TextTransformService.apply(.prettyPrintJSON, to: "{")
        }
        #expect(throws: TextTransformError.invalidDate) {
            try TextTransformService.apply(.reformatDate, to: "someday")
        }
    }
}
