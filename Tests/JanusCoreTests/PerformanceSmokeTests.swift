import Foundation
import Testing
@testable import JanusCore

@Suite("Performance smoke coverage")
struct PerformanceSmokeTests {
    @Test("builds and matches a thousand trusted snippets")
    func matcherLargeLibrarySmoke() {
        let snippets = (0..<1_000).map { index in
            Snippet(
                title: "Snippet \(index)",
                triggers: [SnippetTrigger(kind: .prefix, value: "s\(index)", usesDefaultPrefix: true)],
                markdown: "Value \(index)",
                trust: .trusted
            )
        }

        let start = ContinuousClock.now
        let matcher = CompiledSnippetMatcher(snippets: snippets, defaultPrefix: ":")
        let match = matcher.match(buffer: "hello :s999", focusedApplication: nil)
        let elapsed = start.duration(to: .now)

        #expect(match?.snippet.title == "Snippet 999")
        #expect(elapsed < .seconds(2))

        // Exclude matcher construction and exercise the miss path used during normal typing.
        let buffers = (0..<100).map { "ordinary typing " + String($0) }
        let missStart = ContinuousClock.now
        let misses = buffers.filter { matcher.match(buffer: $0, focusedApplication: nil) == nil }
        let missTime = missStart.duration(to: .now)
        #expect(misses.count == buffers.count)
        print("100 ordinary typing misses with 1,000 literal triggers:", missTime)
    }

    @Test("matches regex-heavy libraries without recompiling per match")
    func matcherRegexHeavySmoke() {
        let snippets = (0..<100).map { index in
            Snippet(
                title: "Regex \(index)",
                triggers: [SnippetTrigger(kind: .regex, value: ":ticket-\(index)-(?<number>[0-9]+)")],
                markdown: "Ticket \(index)",
                trust: .trusted
            )
        }
        let matcher = CompiledSnippetMatcher(snippets: snippets, defaultPrefix: ":")
        let start = ContinuousClock.now

        let match = matcher.match(buffer: "prefix :ticket-99-12345", focusedApplication: nil)
        #expect(match?.snippet.title == "Regex 99")
        #expect(match?.captures["number"] == "12345")
        #expect(matcher.match(buffer: "ordinary typing", focusedApplication: nil) == nil)
        for _ in 0..<250 {
            _ = matcher.match(buffer: "prefix :ticket-99-12345", focusedApplication: nil)
        }

        let elapsed = start.duration(to: .now)
        #expect(elapsed < .seconds(2))
    }

    @Test("imports nested package files within bounded limits")
    func importerNestedPackageSmoke() throws {
        let root = try makeTemporaryDirectory()
        let package = root.appendingPathComponent("demo")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try """
        name: demo
        title: Demo
        """.write(to: package.appendingPathComponent("_manifest.yml"), atomically: true, encoding: .utf8)
        try """
        imports:
          - one.yml
        matches:
          - trigger: ":root"
            replace: "Root"
        """.write(to: package.appendingPathComponent("package.yml"), atomically: true, encoding: .utf8)
        try """
        imports:
          - two.yml
        matches:
          - trigger: ":one"
            replace: "One"
        """.write(to: package.appendingPathComponent("one.yml"), atomically: true, encoding: .utf8)
        try """
        matches:
          - trigger: ":two"
            replace: "Two"
        """.write(to: package.appendingPathComponent("two.yml"), atomically: true, encoding: .utf8)

        let start = ContinuousClock.now
        let result = try EspansoImporter.importPackage(at: package, source: .local(path: package.path))
        let elapsed = start.duration(to: .now)

        #expect(result.snippets.count == 3)
        #expect(elapsed < .seconds(2))
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
