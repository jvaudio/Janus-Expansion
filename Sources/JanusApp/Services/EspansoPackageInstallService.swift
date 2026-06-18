import Foundation
import JanusCore

enum EspansoPackageInstallService {
    static func importLocal(url: URL, defaultPrefix: String) throws -> EspansoImportResult {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw EspansoPackageInstallError.notFound(url.path)
        }

        if isDirectory.boolValue {
            return try EspansoImporter.importPackage(
                at: url,
                source: .local(path: url.path),
                defaultPrefix: defaultPrefix
            )
        }

        return try EspansoImporter.importYAMLFile(at: url, defaultPrefix: defaultPrefix)
    }

    static func importGit(url: String, packageName: String?, defaultPrefix: String) async throws -> EspansoImportResult {
        let remoteURL = try PackageSourcePolicy.normalizedRemoteURL(url)

        let repositoryURL = packageCacheURL
            .appendingPathComponent("Git", isDirectory: true)
            .appendingPathComponent(PackageSourcePolicy.cacheKey(for: remoteURL), isDirectory: true)
        try await cloneOrUpdateRepository(remoteURL: remoteURL, destinationURL: repositoryURL)
        let packageURL = try locatePackage(in: repositoryURL, packageName: packageName)
        return try EspansoImporter.importPackage(
            at: packageURL,
            source: .git(url: remoteURL),
            defaultPrefix: defaultPrefix
        )
    }

    static func importHub(name: String, version: String?, defaultPrefix: String) async throws -> EspansoImportResult {
        let packageName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !packageName.isEmpty else {
            throw EspansoPackageInstallError.invalidInput("Enter an Espanso Hub package name.")
        }

        let hubURL = packageCacheURL.appendingPathComponent("EspansoHub", isDirectory: true)
        try await cloneOrUpdateRepository(remoteURL: "https://github.com/espanso/hub.git", destinationURL: hubURL)

        let packageRoot = hubURL.appendingPathComponent("packages", isDirectory: true).appendingPathComponent(packageName, isDirectory: true)
        guard FileManager.default.fileExists(atPath: packageRoot.path) else {
            throw EspansoPackageInstallError.notFound("Espanso Hub package '\(packageName)' was not found.")
        }

        let packageURL: URL
        if let version = version?.trimmingCharacters(in: .whitespacesAndNewlines), !version.isEmpty {
            packageURL = packageRoot.appendingPathComponent(version, isDirectory: true)
        } else {
            packageURL = try latestVersionDirectory(in: packageRoot)
        }

        return try EspansoImporter.importPackage(
            at: packageURL,
            source: .espansoHub(name: packageName),
            defaultPrefix: defaultPrefix
        )
    }

    private static var packageCacheURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Janus", isDirectory: true)
            .appendingPathComponent("PackageCache", isDirectory: true)
    }

    private static func cloneOrUpdateRepository(remoteURL: String, destinationURL: URL) async throws {
        try FileManager.default.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        if FileManager.default.fileExists(atPath: destinationURL.appendingPathComponent(".git").path) {
            let configuredRemote = try await runGit(["remote", "get-url", "origin"], in: destinationURL, allowFailure: true)
            let configuredURL = configuredRemote.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            guard configuredRemote.exitCode == 0, configuredURL == remoteURL else {
                throw EspansoPackageInstallError.invalidInput("Cached Git package remote does not match the requested URL.")
            }

            try await runGit(["fetch", "--all", "--prune"], in: destinationURL)
            try await runGit(["reset", "--hard", "origin/HEAD"], in: destinationURL, allowFailure: true)
            try await runGit(["pull", "--ff-only"], in: destinationURL, allowFailure: true)
            return
        }

        try await runGit(["clone", "--depth", "1", remoteURL, destinationURL.path], in: destinationURL.deletingLastPathComponent())
    }

    private static func locatePackage(in repositoryURL: URL, packageName: String?) throws -> URL {
        let candidates = try packageDirectories(in: repositoryURL)
        guard !candidates.isEmpty else {
            throw EspansoPackageInstallError.notFound("No Espanso package folder was found in the Git repository.")
        }

        let requestedName = packageName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let requestedName, !requestedName.isEmpty {
            if let exact = candidates.first(where: { $0.lastPathComponent == requestedName }) {
                return exact
            }

            for candidate in candidates {
                if let metadata = try? EspansoImporter.importPackage(at: candidate, source: .local(path: candidate.path)).metadata,
                   metadata.name == requestedName {
                    return candidate
                }
            }

            throw EspansoPackageInstallError.notFound("Package '\(requestedName)' was not found in the Git repository.")
        }

        if candidates.count == 1 {
            return candidates[0]
        }

        throw EspansoPackageInstallError.invalidInput("Multiple packages were found. Enter a package name.")
    }

    private static func packageDirectories(in rootURL: URL) throws -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey]
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }

        var results: [URL] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: Set(keys))
            guard values.isDirectory == true else { continue }
            let hasPackage = FileManager.default.fileExists(atPath: url.appendingPathComponent("package.yml").path)
            let hasManifest = FileManager.default.fileExists(atPath: url.appendingPathComponent("_manifest.yml").path)
            if hasPackage && hasManifest {
                results.append(url)
                enumerator.skipDescendants()
            }
        }
        return results.sorted { $0.path < $1.path }
    }

    private static func latestVersionDirectory(in packageRoot: URL) throws -> URL {
        let urls = try FileManager.default.contentsOfDirectory(
            at: packageRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        let directories = try urls.filter {
            try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        }
        guard let latest = directories.sorted(by: versionSort).last else {
            throw EspansoPackageInstallError.notFound("No versions were found for \(packageRoot.lastPathComponent).")
        }
        return latest
    }

    private static func versionSort(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.lastPathComponent.compare(rhs.lastPathComponent, options: .numeric) == .orderedAscending
    }

    @discardableResult
    private static func runGit(_ arguments: [String], in directory: URL, allowFailure: Bool = false) async throws -> CommandResult {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = arguments
            process.currentDirectoryURL = directory

            var environment = ProcessInfo.processInfo.environment
            environment["GIT_TERMINAL_PROMPT"] = "0"
            process.environment = environment

            let stdout = Pipe()
            let stderr = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr

            try process.run()
            process.waitUntilExit()

            let result = CommandResult(
                exitCode: process.terminationStatus,
                standardOutput: String(data: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "",
                standardError: String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            )

            if result.exitCode != 0, !allowFailure {
                throw EspansoPackageInstallError.gitFailed("git \(arguments.joined(separator: " "))", result.standardError)
            }

            return result
        }.value
    }
}

private struct CommandResult: Sendable {
    var exitCode: Int32
    var standardOutput: String
    var standardError: String
}

enum EspansoPackageInstallError: LocalizedError {
    case invalidInput(String)
    case notFound(String)
    case gitFailed(String, String)
    case packageSourcePolicy(PackageSourcePolicyError)

    var errorDescription: String? {
        switch self {
        case let .invalidInput(message), let .notFound(message):
            return message
        case let .packageSourcePolicy(error):
            return error.localizedDescription
        case let .gitFailed(command, details):
            let cleaned = details.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? "\(command) failed." : "\(command) failed. \(cleaned)"
        }
    }
}

private extension EspansoPackageInstallError {
    init(_ error: Error) {
        if let sourcePolicyError = error as? PackageSourcePolicyError {
            self = .packageSourcePolicy(sourcePolicyError)
        } else {
            self = .invalidInput(error.localizedDescription)
        }
    }
}
