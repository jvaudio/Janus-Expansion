import Foundation

public struct EspansoImportResult: Equatable, Sendable {
    public var snippets: [Snippet]
    public var warnings: [String]

    public init(snippets: [Snippet], warnings: [String] = []) {
        self.snippets = snippets
        self.warnings = warnings
    }
}

public enum EspansoImporter {
    public static func importMatches(
        from yaml: String,
        packageName: String? = nil,
        defaultPrefix: String = ":"
    ) -> EspansoImportResult {
        let blocks = yaml.components(separatedBy: "\n  - ")
        var snippets: [Snippet] = []
        var warnings: [String] = []

        for rawBlock in blocks {
            let block = rawBlock.trimmingCharacters(in: .whitespacesAndNewlines)
            guard block.contains("trigger:") || block.contains("regex:") else { continue }

            let trigger = value(for: "trigger", in: block)
            let regex = value(for: "regex", in: block)
            let replace = value(for: "replace", in: block) ?? value(for: "html", in: block)
            let hasExecutableVars = block.contains("type: shell") || block.contains("type: script") || block.contains("vars:")
            let title = trigger ?? regex ?? "Imported Espanso Match"

            guard let body = replace ?? value(for: "cmd", in: block) else {
                warnings.append("Skipped \(title): unsupported match body.")
                continue
            }

            let snippetTrigger: SnippetTrigger
            if let regex {
                snippetTrigger = SnippetTrigger(kind: .regex, value: regex)
            } else if let trigger, trigger.hasPrefix(defaultPrefix) {
                snippetTrigger = SnippetTrigger(
                    kind: .prefix,
                    value: String(trigger.dropFirst(defaultPrefix.count)),
                    usesDefaultPrefix: true,
                    wordBoundary: boolValue(for: "word", in: block),
                    propagateCase: boolValue(for: "propagate_case", in: block)
                )
            } else {
                snippetTrigger = SnippetTrigger(
                    kind: .exact,
                    value: trigger ?? title,
                    wordBoundary: boolValue(for: "word", in: block),
                    propagateCase: boolValue(for: "propagate_case", in: block)
                )
            }

            let provenance = packageName.map {
                PackageProvenance(packageName: $0, sourcePath: "espanso")
            }

            let snippet = Snippet(
                title: title,
                triggers: [snippetTrigger],
                markdown: body,
                insertionMode: hasExecutableVars ? .action : .plainText,
                packageProvenance: provenance,
                trust: hasExecutableVars ? .packageReviewRequired : .trusted,
                action: hasExecutableVars ? ActionDefinition(kind: .shell, source: block) : nil
            )
            snippets.append(snippet)
        }

        return EspansoImportResult(snippets: snippets, warnings: warnings)
    }

    private static func value(for key: String, in block: String) -> String? {
        let pattern = #"(?m)^\s*\#(key):\s*(.+?)\s*$"#.replacingOccurrences(of: "#(key)", with: NSRegularExpression.escapedPattern(for: key))
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: block, range: NSRange(block.startIndex..<block.endIndex, in: block)),
              let valueRange = Range(match.range(at: 1), in: block)
        else {
            return nil
        }

        return unquote(String(block[valueRange]))
    }

    private static func boolValue(for key: String, in block: String) -> Bool {
        value(for: key, in: block)?.lowercased() == "true"
    }

    private static func unquote(_ value: String) -> String {
        var result = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.hasPrefix("\""), result.hasSuffix("\""), result.count >= 2 {
            result.removeFirst()
            result.removeLast()
        }
        return result
            .replacingOccurrences(of: #"\""#, with: #"""#)
            .replacingOccurrences(of: #"\\n"#, with: "\n")
    }
}
