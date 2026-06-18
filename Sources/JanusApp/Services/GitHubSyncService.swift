import Foundation
import JanusCore

enum GitHubSyncService {
    static func hasUnsyncedChanges(library: JanusLibrary) async throws -> Bool {
        let syncFileURL = LibraryPersistence.syncRepositoryURL.appendingPathComponent("library.json")
        guard FileManager.default.fileExists(atPath: syncFileURL.path) else {
            return true
        }

        let syncedLibrary = try LibraryPersistence.load(from: syncFileURL)
        if try LibraryPersistence.encodedData(library) != LibraryPersistence.encodedData(syncedLibrary) {
            return true
        }

        let gitDirectory = LibraryPersistence.syncRepositoryURL.appendingPathComponent(".git", isDirectory: true)
        guard FileManager.default.fileExists(atPath: gitDirectory.path) else {
            return true
        }

        let status = try await runGit(["status", "--porcelain"], in: LibraryPersistence.syncRepositoryURL, allowFailure: true)
        if !status.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }

        let ahead = try await runGit(["rev-list", "--count", "@{upstream}..HEAD"], in: LibraryPersistence.syncRepositoryURL, allowFailure: true)
        if ahead.exitCode == 0,
           Int(ahead.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 > 0 {
            return true
        }

        return false
    }

    static func sync(library: JanusLibrary, remoteURL: String) async throws -> JanusLibrary {
        let remote = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !remote.isEmpty else {
            throw GitHubSyncError.missingRemote
        }

        let repositoryURL = LibraryPersistence.syncRepositoryURL
        try FileManager.default.createDirectory(at: repositoryURL, withIntermediateDirectories: true)

        try await ensureRepository(at: repositoryURL)
        try await configureRemote(remote, at: repositoryURL)
        try await configureIdentity(at: repositoryURL)
        try await pullRemoteIfAvailable(at: repositoryURL)

        let syncFileURL = repositoryURL.appendingPathComponent("library.json")
        let mergedLibrary: JanusLibrary
        if FileManager.default.fileExists(atPath: syncFileURL.path),
           let remoteLibrary = try? LibraryPersistence.load(from: syncFileURL) {
            mergedLibrary = merge(local: library, remote: remoteLibrary, remoteURL: remote)
        } else {
            mergedLibrary = library
        }

        try LibraryPersistence.write(mergedLibrary, to: syncFileURL)
        try writeReadmeIfNeeded(at: repositoryURL)

        try await runGit(["add", "README.md", "library.json"], in: repositoryURL)
        let status = try await runGit(["status", "--porcelain"], in: repositoryURL)
        if !status.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try await runGit(["commit", "-m", "Sync Janus library"], in: repositoryURL)
        }
        try await runGit(["push", "-u", "origin", "main"], in: repositoryURL)

        return mergedLibrary
    }

    private static func ensureRepository(at repositoryURL: URL) async throws {
        let gitDirectory = repositoryURL.appendingPathComponent(".git", isDirectory: true)
        if !FileManager.default.fileExists(atPath: gitDirectory.path) {
            try await runGit(["init"], in: repositoryURL)
        }
        try await runGit(["checkout", "-B", "main"], in: repositoryURL)
    }

    private static func configureRemote(_ remoteURL: String, at repositoryURL: URL) async throws {
        let remoteResult = try await runGit(["remote", "get-url", "origin"], in: repositoryURL, allowFailure: true)
        if remoteResult.exitCode == 0 {
            try await runGit(["remote", "set-url", "origin", remoteURL], in: repositoryURL)
        } else {
            try await runGit(["remote", "add", "origin", remoteURL], in: repositoryURL)
        }
    }

    private static func configureIdentity(at repositoryURL: URL) async throws {
        try await runGit(["config", "user.name", "Janus"], in: repositoryURL)
        try await runGit(["config", "user.email", "janus@local.invalid"], in: repositoryURL)
    }

    private static func pullRemoteIfAvailable(at repositoryURL: URL) async throws {
        let main = try await runGit(["ls-remote", "--exit-code", "--heads", "origin", "main"], in: repositoryURL, allowFailure: true)
        if main.exitCode == 0 {
            try await runGit(["pull", "--rebase", "--autostash", "origin", "main"], in: repositoryURL)
            return
        }

        let master = try await runGit(["ls-remote", "--exit-code", "--heads", "origin", "master"], in: repositoryURL, allowFailure: true)
        if master.exitCode == 0 {
            try await runGit(["pull", "--rebase", "--autostash", "origin", "master"], in: repositoryURL)
        }
    }

    private static func merge(local: JanusLibrary, remote: JanusLibrary, remoteURL: String) -> JanusLibrary {
        var merged = local
        merged.manifest.settings.githubRemote = remoteURL
        merged.manifest.folders = mergedByID(local.manifest.folders, remote.manifest.folders)
        merged.manifest.tags = mergedByID(local.manifest.tags, remote.manifest.tags)
        merged.manifest.packages = mergedByID(local.manifest.packages, remote.manifest.packages)
        merged.manifest.appRules = mergedByID(local.manifest.appRules, remote.manifest.appRules)

        let localByID = Dictionary(uniqueKeysWithValues: local.snippets.map { ($0.id, $0) })
        let remoteByID = Dictionary(uniqueKeysWithValues: remote.snippets.map { ($0.id, $0) })
        let allIDs = Set(localByID.keys).union(remoteByID.keys)
        merged.snippets = allIDs.compactMap { id in
            switch (localByID[id], remoteByID[id]) {
            case let (localSnippet?, remoteSnippet?):
                return localSnippet.updatedAt >= remoteSnippet.updatedAt ? localSnippet : remoteSnippet
            case let (localSnippet?, nil):
                return localSnippet
            case let (nil, remoteSnippet?):
                return remoteSnippet
            case (nil, nil):
                return nil
            }
        }
        .sorted { $0.updatedAt > $1.updatedAt }

        return merged
    }

    private static func mergedByID<T: Identifiable>(_ local: [T], _ remote: [T]) -> [T] where T.ID: Hashable {
        var seen = Set<T.ID>()
        var merged: [T] = []
        for item in local + remote where !seen.contains(item.id) {
            seen.insert(item.id)
            merged.append(item)
        }
        return merged
    }

    private static func writeReadmeIfNeeded(at repositoryURL: URL) throws {
        let readmeURL = repositoryURL.appendingPathComponent("README.md")
        guard !FileManager.default.fileExists(atPath: readmeURL.path) else { return }
        try """
        # Janus Sync

        This private repository stores the Janus snippet library for Git-backed sync.
        Do not store GitHub tokens or other secrets in this repository.
        """.write(to: readmeURL, atomically: true, encoding: .utf8)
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
                throw GitHubSyncError.gitFailed(arguments.joined(separator: " "), result.standardError)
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

enum GitHubSyncError: LocalizedError {
    case missingRemote
    case gitFailed(String, String)

    var errorDescription: String? {
        switch self {
        case .missingRemote:
            return "Enter a GitHub repository URL before syncing."
        case let .gitFailed(command, details):
            let message = details.trimmingCharacters(in: .whitespacesAndNewlines)
            if message.isEmpty {
                return "Git command failed: git \(command)"
            }
            return "Git command failed: git \(command). \(message)"
        }
    }
}
