import Foundation
import Yams

public struct EspansoImportResult: Equatable, Sendable {
    public var snippets: [Snippet]
    public var warnings: [String]
    public var packageRecord: PackageRecord?
    public var metadata: EspansoPackageMetadata?
    public var readmeMarkdown: String?

    public init(
        snippets: [Snippet],
        warnings: [String] = [],
        packageRecord: PackageRecord? = nil,
        metadata: EspansoPackageMetadata? = nil,
        readmeMarkdown: String? = nil
    ) {
        self.snippets = snippets
        self.warnings = warnings
        self.packageRecord = packageRecord
        self.metadata = metadata
        self.readmeMarkdown = readmeMarkdown
    }
}

public struct EspansoImportOptions: Equatable, Sendable {
    public var defaultPrefix: String
    public var source: PackageSource?
    public var packageID: UUID?
    public var packageName: String?

    public init(
        defaultPrefix: String = ":",
        source: PackageSource? = nil,
        packageID: UUID? = nil,
        packageName: String? = nil
    ) {
        self.defaultPrefix = defaultPrefix
        self.source = source
        self.packageID = packageID
        self.packageName = packageName
    }
}

public enum EspansoImportSource: Equatable, Sendable {
    case yamlFile(path: String)
    case packageDirectory(path: String)
    case git(url: String, packageName: String?)
    case espansoHub(name: String, version: String?)
}

public struct EspansoPackageMetadata: Codable, Equatable, Sendable {
    public var name: String
    public var title: String
    public var packageDescription: String
    public var version: String?
    public var author: String?
    public var tags: [String]
    public var homepage: String?

    public init(
        name: String,
        title: String? = nil,
        packageDescription: String = "",
        version: String? = nil,
        author: String? = nil,
        tags: [String] = [],
        homepage: String? = nil
    ) {
        self.name = name
        self.title = title ?? name
        self.packageDescription = packageDescription
        self.version = version
        self.author = author
        self.tags = tags
        self.homepage = homepage
    }
}

public enum EspansoImportError: LocalizedError, Equatable {
    case unreadableFile(String)
    case invalidYAML(String)
    case invalidPackage(String)

    public var errorDescription: String? {
        switch self {
        case let .unreadableFile(path):
            "Could not read Espanso file at \(path)."
        case let .invalidYAML(message):
            "Invalid Espanso YAML: \(message)"
        case let .invalidPackage(message):
            "Invalid Espanso package: \(message)"
        }
    }
}

public enum EspansoImporter {
    private static let maximumImportDepth = 20
    private static let maximumImportedFileCount = 100
    private static let maximumRegexLength = 256

    public static func importMatches(
        from yaml: String,
        packageName: String? = nil,
        defaultPrefix: String = ":"
    ) -> EspansoImportResult {
        do {
            let packageID = packageName == nil ? nil : UUID()
            let options = EspansoImportOptions(
                defaultPrefix: defaultPrefix,
                packageID: packageID,
                packageName: packageName
            )
            return try importMatchSet(
                yaml: yaml,
                sourcePath: "espanso",
                baseURL: nil,
                options: options,
                context: ImportContext(rootURL: nil)
            )
        } catch {
            return EspansoImportResult(snippets: [], warnings: [error.localizedDescription])
        }
    }

    public static func importYAMLFile(
        at url: URL,
        defaultPrefix: String = ":"
    ) throws -> EspansoImportResult {
        let yaml = try readText(at: url)
        return try importMatchSet(
            yaml: yaml,
            sourcePath: url.lastPathComponent,
            baseURL: url.deletingLastPathComponent(),
            options: EspansoImportOptions(defaultPrefix: defaultPrefix),
            context: ImportContext(rootURL: canonicalDirectoryURL(url.deletingLastPathComponent()))
        )
    }

    public static func importPackage(
        at directoryURL: URL,
        source: PackageSource,
        defaultPrefix: String = ":"
    ) throws -> EspansoImportResult {
        let rootURL = canonicalDirectoryURL(directoryURL)
        let manifestURL = rootURL.appendingPathComponent("_manifest.yml")
        let packageURL = rootURL.appendingPathComponent("package.yml")
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw EspansoImportError.invalidPackage("Missing _manifest.yml.")
        }
        guard FileManager.default.fileExists(atPath: packageURL.path) else {
            throw EspansoImportError.invalidPackage("Missing package.yml.")
        }

        let metadata = try parseMetadata(from: manifestURL, fallbackName: rootURL.lastPathComponent)
        let readmeMarkdown = readOptionalText(at: rootURL.appendingPathComponent("README.md"))
        let packageID = UUID()
        let packageRecord = PackageRecord(
            id: packageID,
            name: metadata.name,
            title: metadata.title,
            packageDescription: metadata.packageDescription,
            source: source,
            version: metadata.version,
            author: metadata.author,
            tags: metadata.tags,
            homepage: metadata.homepage,
            readmeMarkdown: readmeMarkdown,
            trust: .packageReviewRequired
        )
        let options = EspansoImportOptions(
            defaultPrefix: defaultPrefix,
            source: source,
            packageID: packageID,
            packageName: metadata.name
        )
        let context = ImportContext(rootURL: rootURL)
        var combined = try importMatchFile(at: packageURL, options: options, context: context)

        let extraFiles = try yamlFiles(in: rootURL)
            .filter { url in
                let name = url.lastPathComponent
                return name != "package.yml" && name != "_manifest.yml" && !name.hasPrefix("_")
            }
        for file in extraFiles {
            guard !context.hasVisited(file) else { continue }
            let result = try importMatchFile(at: file, options: options, context: context)
            combined.snippets.append(contentsOf: result.snippets)
            combined.warnings.append(contentsOf: result.warnings)
        }

        combined.packageRecord = PackageRecord(
            id: packageRecord.id,
            name: packageRecord.name,
            title: packageRecord.title,
            packageDescription: packageRecord.packageDescription,
            source: packageRecord.source,
            version: packageRecord.version,
            author: packageRecord.author,
            tags: packageRecord.tags,
            homepage: packageRecord.homepage,
            readmeMarkdown: packageRecord.readmeMarkdown,
            warnings: combined.warnings,
            trust: packageRecord.trust
        )
        combined.metadata = metadata
        combined.readmeMarkdown = readmeMarkdown
        return combined
    }

    private static func importMatchFile(
        at url: URL,
        options: EspansoImportOptions,
        context: ImportContext
    ) throws -> EspansoImportResult {
        guard context.depth < maximumImportDepth else {
            return EspansoImportResult(snippets: [], warnings: ["Skipped \(url.lastPathComponent): maximum import depth exceeded."])
        }

        guard context.importedFileCount < maximumImportedFileCount else {
            return EspansoImportResult(snippets: [], warnings: ["Skipped \(url.lastPathComponent): maximum imported file count exceeded."])
        }

        let canonicalURL = canonicalFileURL(url)
        let canonicalPath = canonicalURL.path
        if let warning = importSafetyWarning(for: canonicalURL, rootURL: context.rootURL, displayPath: url.path) {
            return EspansoImportResult(snippets: [], warnings: [warning])
        }

        guard !context.visitedFiles.contains(canonicalPath) else {
            return EspansoImportResult(snippets: [], warnings: ["Skipped cyclic import: \(url.lastPathComponent)."])
        }
        context.visitedFiles.insert(canonicalPath)
        context.importedFileCount += 1

        let yaml = try readText(at: canonicalURL)
        context.depth += 1
        defer { context.depth -= 1 }

        return try importMatchSet(
            yaml: yaml,
            sourcePath: canonicalURL.lastPathComponent,
            baseURL: canonicalURL.deletingLastPathComponent(),
            options: options,
            context: context
        )
    }

    private static func importMatchSet(
        yaml: String,
        sourcePath: String,
        baseURL: URL?,
        options: EspansoImportOptions,
        context: ImportContext
    ) throws -> EspansoImportResult {
        let root = try loadMapping(from: yaml)
        var snippets: [Snippet] = []
        var warnings: [String] = []
        let globalVars = arrayOfMappings(root["global_vars"]) ?? []

        if let imports = arrayOfStrings(root["imports"]) {
            guard let baseURL else {
                warnings.append("Skipped imports in \(sourcePath): no base path is available.")
                return EspansoImportResult(snippets: snippets, warnings: warnings)
            }

            for importPath in imports {
                guard !isAbsoluteImport(importPath) else {
                    warnings.append("Skipped import \(importPath) referenced from \(sourcePath): absolute imports are not allowed.")
                    continue
                }

                let importURL = URL(fileURLWithPath: importPath, relativeTo: baseURL).standardizedFileURL
                guard FileManager.default.fileExists(atPath: importURL.path) else {
                    warnings.append("Missing import \(importPath) referenced from \(sourcePath).")
                    continue
                }
                let result = try importMatchFile(at: importURL, options: options, context: context)
                snippets.append(contentsOf: result.snippets)
                warnings.append(contentsOf: result.warnings)
            }
        }

        guard let matches = arrayOfMappings(root["matches"]) else {
            return EspansoImportResult(snippets: snippets, warnings: warnings)
        }

        for (index, match) in matches.enumerated() {
            let title = stringValue(match["label"])
                ?? stringValue(match["trigger"])
                ?? stringValue(match["regex"])
                ?? "Imported Espanso Match \(index + 1)"
            guard let body = bodyValue(for: match) else {
                warnings.append("Skipped \(title) from \(sourcePath): unsupported match body.")
                continue
            }

            let triggers = importedTriggers(
                from: match,
                title: title,
                defaultPrefix: options.defaultPrefix,
                sourcePath: sourcePath,
                warnings: &warnings
            )
            guard !triggers.isEmpty else {
                warnings.append("Skipped \(title) from \(sourcePath): missing trigger or regex.")
                continue
            }

            let isDynamic = hasDynamicBehavior(match: match, globalVars: globalVars, body: body)
            let actionKind = actionKind(for: match, isDynamic: isDynamic)
            let actionSource = yamlSource(for: match)
            let action = isDynamic
                ? ActionDefinition(
                    kind: actionKind,
                    source: actionSource,
                    requestedCapabilities: ActionExecutionService.inferredCapabilities(
                        for: ActionDefinition(kind: actionKind, source: actionSource)
                    )
                )
                : nil
            let snippet = Snippet(
                title: title,
                triggers: triggers,
                markdown: body,
                insertionMode: isDynamic ? .action : insertionMode(for: match),
                packageProvenance: provenance(options: options, sourcePath: sourcePath),
                trust: initialTrust(isDynamic: isDynamic, options: options),
                action: action
            )
            snippets.append(snippet)
        }

        return EspansoImportResult(snippets: snippets, warnings: warnings)
    }

    private static func parseMetadata(from url: URL, fallbackName: String) throws -> EspansoPackageMetadata {
        let yaml = try readText(at: url)
        let root = try loadMapping(from: yaml)
        let name = stringValue(root["name"]) ?? fallbackName
        return EspansoPackageMetadata(
            name: name,
            title: stringValue(root["title"]) ?? name,
            packageDescription: stringValue(root["description"]) ?? "",
            version: stringValue(root["version"]),
            author: stringValue(root["author"]),
            tags: arrayOfStrings(root["tags"]) ?? [],
            homepage: stringValue(root["homepage"])
        )
    }

    private static func loadMapping(from yaml: String) throws -> [String: Any] {
        do {
            guard let root = try Yams.load(yaml: yaml) else { return [:] }
            guard let mapping = root as? [String: Any] else {
                throw EspansoImportError.invalidYAML("Top-level document must be a mapping.")
            }
            return mapping
        } catch let error as EspansoImportError {
            throw error
        } catch {
            throw EspansoImportError.invalidYAML(error.localizedDescription)
        }
    }

    private static func importedTriggers(
        from match: [String: Any],
        title: String,
        defaultPrefix: String,
        sourcePath: String,
        warnings: inout [String]
    ) -> [SnippetTrigger] {
        if let regex = stringValue(match["regex"]) {
            guard isValidImportedRegex(regex) else {
                warnings.append("Skipped \(title) from \(sourcePath): unsafe or invalid regex trigger.")
                return []
            }

            return [SnippetTrigger(kind: .regex, value: regex)]
        }

        let values = arrayOfStrings(match["triggers"]) ?? stringValue(match["trigger"]).map { [$0] } ?? []
        return values.map { trigger in
            if trigger.hasPrefix(defaultPrefix) {
                return SnippetTrigger(
                    kind: .prefix,
                    value: String(trigger.dropFirst(defaultPrefix.count)),
                    usesDefaultPrefix: true,
                    wordBoundary: boolValue(match["word"]),
                    propagateCase: boolValue(match["propagate_case"])
                )
            }

            return SnippetTrigger(
                kind: .exact,
                value: trigger.isEmpty ? title : trigger,
                wordBoundary: boolValue(match["word"]),
                propagateCase: boolValue(match["propagate_case"])
            )
        }
    }

    private static func initialTrust(isDynamic: Bool, options: EspansoImportOptions) -> TrustState {
        if isDynamic || options.packageName != nil || options.packageID != nil || options.source != nil {
            return .packageReviewRequired
        }

        return .trusted
    }

    private static func isValidImportedRegex(_ pattern: String) -> Bool {
        guard !pattern.isEmpty, pattern.count <= maximumRegexLength else {
            return false
        }

        guard (try? NSRegularExpression(pattern: pattern)) != nil else {
            return false
        }

        return !hasNestedQuantifier(pattern)
    }

    private static func hasNestedQuantifier(_ pattern: String) -> Bool {
        let nestedQuantifierPattern = #"\((?:[^()\\]|\\.)*[+*](?:[^()\\]|\\.)*\)\s*[+*{]"#
        return pattern.range(of: nestedQuantifierPattern, options: .regularExpression) != nil
    }

    private static func bodyValue(for match: [String: Any]) -> String? {
        stringValue(match["replace"])
            ?? stringValue(match["html"])
            ?? stringValue(match["form"])
            ?? stringValue(match["cmd"])
    }

    private static func insertionMode(for match: [String: Any]) -> InsertionMode {
        stringValue(match["html"]) == nil ? .plainText : .richText
    }

    private static func hasDynamicBehavior(match: [String: Any], globalVars: [[String: Any]], body: String) -> Bool {
        if match["form"] != nil || match["vars"] != nil || match["cmd"] != nil {
            return true
        }
        if body.contains("{{") && body.contains("}}") {
            return true
        }
        if !globalVars.isEmpty, body.contains("{{") {
            return true
        }
        return false
    }

    private static func actionKind(for match: [String: Any], isDynamic: Bool) -> ActionKind {
        guard isDynamic else { return .variable }
        if match["form"] != nil {
            return .form
        }
        let vars = arrayOfMappings(match["vars"]) ?? []
        if vars.contains(where: { stringValue($0["type"]) == "script" }) {
            return .script
        }
        if vars.contains(where: { stringValue($0["type"]) == "shell" }) || match["cmd"] != nil {
            return .shell
        }
        return .variable
    }

    private static func provenance(options: EspansoImportOptions, sourcePath: String) -> PackageProvenance? {
        guard let packageName = options.packageName else { return nil }
        return PackageProvenance(packageID: options.packageID, packageName: packageName, sourcePath: sourcePath)
    }

    private static func yamlSource(for match: [String: Any]) -> String {
        (try? Yams.dump(object: match)) ?? String(describing: match)
    }

    private static func readText(at url: URL) throws -> String {
        do {
            return try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw EspansoImportError.unreadableFile(url.path)
        }
    }

    private static func readOptionalText(at url: URL) -> String? {
        try? String(contentsOf: url, encoding: .utf8)
    }

    private static func yamlFiles(in directoryURL: URL) throws -> [URL] {
        let urls = try FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )
        return urls.filter { url in
            ["yml", "yaml"].contains(url.pathExtension.lowercased())
        }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func isAbsoluteImport(_ value: String) -> Bool {
        value.hasPrefix("/") || value.hasPrefix("~")
    }

    private static func importSafetyWarning(for url: URL, rootURL: URL?, displayPath: String) -> String? {
        guard isYAMLFile(url) else {
            return "Skipped import \(displayPath): imports must be .yml or .yaml files."
        }

        if let rootURL, !isContained(url, in: rootURL) {
            return "Skipped import \(displayPath): imports must stay inside the package directory."
        }

        do {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true else {
                return "Skipped import \(displayPath): imports must be regular files."
            }
        } catch {
            return "Skipped import \(displayPath): file metadata could not be read."
        }

        return nil
    }

    private static func isYAMLFile(_ url: URL) -> Bool {
        ["yml", "yaml"].contains(url.pathExtension.lowercased())
    }

    private static func isContained(_ url: URL, in rootURL: URL) -> Bool {
        let rootPath = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        return url.path == rootURL.path || url.path.hasPrefix(rootPath)
    }

    private static func canonicalFileURL(_ url: URL) -> URL {
        url.resolvingSymlinksInPath().standardizedFileURL
    }

    private static func canonicalDirectoryURL(_ url: URL) -> URL {
        canonicalFileURL(url).standardizedFileURL
    }

    private static func stringValue(_ value: Any?) -> String? {
        switch value {
        case let value as String:
            return value
        case let value as Int:
            return String(value)
        case let value as Double:
            return String(value)
        case let value as Bool:
            return value ? "true" : "false"
        default:
            return nil
        }
    }

    private static func boolValue(_ value: Any?) -> Bool {
        switch value {
        case let value as Bool:
            return value
        case let value as String:
            return value.lowercased() == "true"
        default:
            return false
        }
    }

    private static func arrayOfStrings(_ value: Any?) -> [String]? {
        if let value = value as? [String] {
            return value
        }
        if let value = value as? [Any] {
            return value.compactMap(stringValue)
        }
        if let value = stringValue(value) {
            return [value]
        }
        return nil
    }

    private static func arrayOfMappings(_ value: Any?) -> [[String: Any]]? {
        if let value = value as? [[String: Any]] {
            return value
        }
        if let value = value as? [Any] {
            return value.compactMap { $0 as? [String: Any] }
        }
        return nil
    }
}

private final class ImportContext {
    let rootURL: URL?
    var visitedFiles = Set<String>()
    var importedFileCount = 0
    var depth = 0

    init(rootURL: URL?) {
        self.rootURL = rootURL
    }

    func hasVisited(_ url: URL) -> Bool {
        visitedFiles.contains(url.resolvingSymlinksInPath().standardizedFileURL.path)
    }
}
