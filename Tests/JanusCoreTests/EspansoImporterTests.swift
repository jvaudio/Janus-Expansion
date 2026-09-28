import Foundation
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

        let result = EspansoImporter.importMatches(from: yaml)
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
        #expect(snippet?.action?.requestedCapabilities == [.fullHostAccess, .shell])
    }

    @Test("imports multiline html regex and multiple triggers")
    func importsRicherYamlShapes() throws {
        let yaml = """
        matches:
          - triggers: [":sig", ":signature"]
            replace: |
              Best regards,
              Jerry
          - regex: "ticket-(\\\\d+)"
            html: "<strong>{{num}}</strong>"
        """

        let result = EspansoImporter.importMatches(from: yaml, packageName: "rich")

        #expect(result.snippets.count == 2)
        #expect(result.snippets[0].triggers.count == 2)
        #expect(result.snippets[0].markdown.contains("Best regards"))
        #expect(result.snippets[1].triggers.first?.kind == .regex)
        #expect(result.snippets[1].insertionMode == .action)
        #expect(result.snippets[1].trust == .packageReviewRequired)
    }

    @Test("imports package folder metadata readme imports and provenance")
    func importsPackageFolder() throws {
        let root = try makeTemporaryDirectory()
        let package = root.appendingPathComponent("demo")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try """
        name: demo
        title: Demo Package
        description: Helpful demo snippets.
        version: 0.1.0
        author: Janus
        tags: [demo, test]
        homepage: https://example.com
        """.write(to: package.appendingPathComponent("_manifest.yml"), atomically: true, encoding: .utf8)
        try """
        # Demo
        """.write(to: package.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try """
        imports:
          - ./extra.yml
        matches:
          - trigger: ":pkg"
            replace: "From package"
        """.write(to: package.appendingPathComponent("package.yml"), atomically: true, encoding: .utf8)
        try """
        matches:
          - trigger: ":extra"
            replace: "Extra"
        """.write(to: package.appendingPathComponent("extra.yml"), atomically: true, encoding: .utf8)

        let result = try EspansoImporter.importPackage(at: package, source: .local(path: package.path))

        #expect(result.packageRecord?.name == "demo")
        #expect(result.packageRecord?.title == "Demo Package")
        #expect(result.packageRecord?.version == "0.1.0")
        #expect(result.readmeMarkdown?.contains("Demo") == true)
        #expect(result.snippets.count == 2)
        #expect(result.snippets.allSatisfy { $0.packageProvenance?.packageName == "demo" })
        #expect(result.snippets.allSatisfy { $0.packageProvenance?.packageID == result.packageRecord?.id })
        #expect(result.snippets.allSatisfy { $0.trust == .packageReviewRequired })
    }

    @Test("warns for missing imports and imports forms as review actions")
    func warnsAndImportsFormsSafely() throws {
        let root = try makeTemporaryDirectory()
        let file = root.appendingPathComponent("base.yml")
        try """
        imports:
          - ./missing.yml
        matches:
          - trigger: ":greet"
            form: |
              Hello [[name]]
        """.write(to: file, atomically: true, encoding: .utf8)

        let result = try EspansoImporter.importYAMLFile(at: file)

        #expect(result.warnings.contains { $0.contains("Missing import") })
        #expect(result.snippets.first?.insertionMode == .action)
        #expect(result.snippets.first?.action?.kind == .form)
        #expect(result.snippets.first?.trust == .packageReviewRequired)
    }

    @Test("blocks package imports outside the package root")
    func blocksPackageImportTraversal() throws {
        let root = try makeTemporaryDirectory()
        let outside = root.appendingPathComponent("outside.yml")
        let package = root.appendingPathComponent("demo")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try writeManifest(in: package)
        try """
        matches:
          - trigger: ":outside"
            replace: "Escaped"
        """.write(to: outside, atomically: true, encoding: .utf8)
        try """
        imports:
          - ../outside.yml
        matches:
          - trigger: ":inside"
            replace: "Inside"
        """.write(to: package.appendingPathComponent("package.yml"), atomically: true, encoding: .utf8)

        let result = try EspansoImporter.importPackage(at: package, source: .local(path: package.path))

        #expect(result.snippets.map(\.title).contains(":inside"))
        #expect(!result.snippets.map(\.title).contains(":outside"))
        #expect(result.warnings.contains { $0.contains("inside the package directory") })
    }

    @Test("blocks absolute package imports")
    func blocksAbsolutePackageImports() throws {
        let root = try makeTemporaryDirectory()
        let outside = root.appendingPathComponent("outside.yml")
        let package = root.appendingPathComponent("demo")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try writeManifest(in: package)
        try """
        matches:
          - trigger: ":outside"
            replace: "Escaped"
        """.write(to: outside, atomically: true, encoding: .utf8)
        try """
        imports:
          - \(outside.path)
        matches:
          - trigger: ":inside"
            replace: "Inside"
        """.write(to: package.appendingPathComponent("package.yml"), atomically: true, encoding: .utf8)

        let result = try EspansoImporter.importPackage(at: package, source: .local(path: package.path))

        #expect(result.snippets.map(\.title) == [":inside"])
        #expect(result.warnings.contains { $0.contains("absolute imports are not allowed") })
    }

    @Test("blocks symlink package imports that resolve outside root")
    func blocksSymlinkEscapes() throws {
        let root = try makeTemporaryDirectory()
        let outsideDirectory = root.appendingPathComponent("outside")
        let package = root.appendingPathComponent("demo")
        try FileManager.default.createDirectory(at: outsideDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try writeManifest(in: package)
        try """
        matches:
          - trigger: ":outside"
            replace: "Escaped"
        """.write(to: outsideDirectory.appendingPathComponent("outside.yml"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: package.appendingPathComponent("linked.yml"),
            withDestinationURL: outsideDirectory.appendingPathComponent("outside.yml")
        )
        try """
        imports:
          - linked.yml
        matches:
          - trigger: ":inside"
            replace: "Inside"
        """.write(to: package.appendingPathComponent("package.yml"), atomically: true, encoding: .utf8)

        let result = try EspansoImporter.importPackage(at: package, source: .local(path: package.path))

        #expect(result.snippets.map(\.title) == [":inside"])
        #expect(result.warnings.contains { $0.contains("inside the package directory") })
    }

    @Test("warns and skips unsafe regex triggers")
    func skipsUnsafeRegexTriggers() {
        let yaml = """
        matches:
          - regex: "^(a+)+$"
            replace: "slow"
          - regex: ":safe-(\\\\d+)"
            replace: "safe"
        """

        let result = EspansoImporter.importMatches(from: yaml)

        #expect(result.snippets.count == 1)
        #expect(result.snippets.first?.title == #":safe-(\d+)"#)
        #expect(result.warnings.contains { $0.contains("unsafe or invalid regex") })
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writeManifest(in package: URL) throws {
        try """
        name: demo
        title: Demo
        """.write(to: package.appendingPathComponent("_manifest.yml"), atomically: true, encoding: .utf8)
    }
}
