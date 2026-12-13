import Foundation
import JanusCore

enum GitHubSyncService {
    static func hasUnsyncedChanges(library: JanusLibrary, legacyRepositoryURL: URL = LibraryPersistence.syncRepositoryURL) async throws -> Bool {
        let remote = try PackageSourcePolicy.normalizedRemoteURL(library.manifest.settings.githubRemote ?? "")
        let branch = try normalizedBranch(library.manifest.settings.githubBranch)
        let repositoryURL = try await repository(for: remote, branch: branch, legacy: legacyRepositoryURL)
        let syncFileURL = repositoryURL.appendingPathComponent("library.json")
        try requireType(.typeRegular, at: syncFileURL)
        guard FileManager.default.fileExists(atPath: syncFileURL.path) else {
            return true
        }

        let syncedLibrary = try LibraryPersistence.load(from: syncFileURL)
        if try LibraryPersistence.encodedData(syncableCopy(of: library)) != LibraryPersistence.encodedData(syncableCopy(of: syncedLibrary)) {
            return true
        }

        let gitDirectory = repositoryURL.appendingPathComponent(".git", isDirectory: true)
        guard FileManager.default.fileExists(atPath: gitDirectory.path) else {
            return true
        }

        let status = try await runGit(["status", "--porcelain"], in: repositoryURL)
        if !status.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }

        let ahead = try await runGit(["rev-list", "--count", "refs/remotes/origin/\(branch)..HEAD"], in: repositoryURL, allowFailure: true)
        guard ahead.exitCode == 0, let count = Int(ahead.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return true
        }
        return count > 0
    }

    static func previewWithTimeline(
        library: JanusLibrary,
        remoteURL: String,
        branch: String,
        legacyRepositoryURL: URL = LibraryPersistence.syncRepositoryURL,
        onEvent: @escaping @Sendable (GitHubSyncTimelineEvent) -> Void = { _ in }
    ) async throws -> GitHubSyncPreviewResult {
        var timeline: [GitHubSyncTimelineEvent] = []
        let append: (GitHubSyncTimelineEvent) -> Void = { event in
            timeline.append(event)
            onEvent(event)
        }

        let remote = try PackageSourcePolicy.normalizedRemoteURL(remoteURL)
        let branch = try normalizedBranch(branch)
        let repositoryURL = try await repository(for: remote, branch: branch, legacy: legacyRepositoryURL)

        append(GitHubSyncTimelineEvent(
            phase: .repositoryPrepared,
            status: .started,
            message: "Preparing sync repository."
        ))
        try FileManager.default.createDirectory(at: repositoryURL, withIntermediateDirectories: true)
        try await ensureRepository(at: repositoryURL, branch: branch)
        append(GitHubSyncTimelineEvent(
            phase: .repositoryPrepared,
            status: .succeeded,
            message: "Sync repository is ready on \(branch).",
            command: "git checkout -B \(branch)"
        ))

        append(GitHubSyncTimelineEvent(
            phase: .remoteConfigured,
            status: .started,
            message: "Configuring GitHub remote."
        ))
        try await configureRemote(remote, at: repositoryURL)
        append(GitHubSyncTimelineEvent(
            phase: .remoteConfigured,
            status: .succeeded,
            message: "Remote configured.",
            command: "git remote set-url origin <remote>"
        ))

        append(GitHubSyncTimelineEvent(
            phase: .remoteFetched,
            status: .started,
            message: "Fetching remote library for preview.",
            command: "git fetch origin \(branch)"
        ))
        let remoteLibrary = try await fetchRemoteLibrary(at: repositoryURL, branch: branch)
        append(GitHubSyncTimelineEvent(
            phase: .remoteFetched,
            status: remoteLibrary == nil ? .skipped : .succeeded,
            message: remoteLibrary == nil ? "No remote library found on \(branch)." : "Remote library loaded."
        ))

        let preview = GitHubSyncPlanner.preview(
            local: syncableCopy(of: library),
            remote: syncableCopy(of: remoteLibrary ?? JanusLibrary()),
            remoteURL: remote,
            branch: branch
        )
        append(GitHubSyncTimelineEvent(
            phase: .previewBuilt,
            status: .succeeded,
            message: "Preview built with \(preview.changes.filter { $0.kind != .unchanged }.count) changes."
        ))

        return GitHubSyncPreviewResult(preview: preview, timeline: timeline)
    }

    static func preview(library: JanusLibrary, remoteURL: String, branch: String) async throws -> GitHubSyncPreview {
        try await previewWithTimeline(library: library, remoteURL: remoteURL, branch: branch).preview
    }

    static func syncWithTimeline(
        library: JanusLibrary,
        remoteURL: String,
        branch: String,
        legacyRepositoryURL: URL = LibraryPersistence.syncRepositoryURL,
        onEvent: @escaping @Sendable (GitHubSyncTimelineEvent) -> Void = { _ in }
    ) async throws -> GitHubSyncRunResult {
        var timeline: [GitHubSyncTimelineEvent] = []
        let append: (GitHubSyncTimelineEvent) -> Void = { event in
            timeline.append(event)
            onEvent(event)
        }

        let remote = try PackageSourcePolicy.normalizedRemoteURL(remoteURL)
        let branch = try normalizedBranch(branch)

        let repositoryURL = try await repository(for: remote, branch: branch, legacy: legacyRepositoryURL)
        append(GitHubSyncTimelineEvent(
            phase: .repositoryPrepared,
            status: .started,
            message: "Preparing sync repository."
        ))
        try FileManager.default.createDirectory(at: repositoryURL, withIntermediateDirectories: true)
        try await ensureRepository(at: repositoryURL, branch: branch)
        append(GitHubSyncTimelineEvent(
            phase: .repositoryPrepared,
            status: .succeeded,
            message: "Sync repository is ready on \(branch).",
            command: "git checkout -B \(branch)"
        ))

        append(GitHubSyncTimelineEvent(
            phase: .remoteConfigured,
            status: .started,
            message: "Configuring GitHub remote."
        ))
        try await configureRemote(remote, at: repositoryURL)
        append(GitHubSyncTimelineEvent(
            phase: .remoteConfigured,
            status: .succeeded,
            message: "Remote configured.",
            command: "git remote set-url origin <remote>"
        ))

        try await configureIdentity(at: repositoryURL)

        append(GitHubSyncTimelineEvent(
            phase: .remoteFetched,
            status: .started,
            message: "Checking remote branch before merge.",
            command: "git ls-remote --heads origin \(branch)"
        ))
        let pulled = try await pullRemoteIfAvailable(at: repositoryURL, branch: branch)
        append(GitHubSyncTimelineEvent(
            phase: .remoteFetched,
            status: pulled ? .succeeded : .skipped,
            message: pulled ? "Remote branch pulled with rebase." : "Remote branch does not exist yet.",
            command: pulled ? "git pull --rebase --autostash origin \(branch)" : nil
        ))

        let syncFileURL = repositoryURL.appendingPathComponent("library.json")
        let mergedLibrary: JanusLibrary
        try requireType(.typeRegular, at: syncFileURL)
        if let remoteLibrary = try LibraryPersistence.load(at: syncFileURL) {
            try importRemoteAssets(for: remoteLibrary, from: repositoryURL)
            append(GitHubSyncTimelineEvent(
                phase: .mergedLibrary,
                status: .started,
                message: "Merging local and remote libraries."
            ))
            mergedLibrary = LibraryTrustSanitizer.merge(local: library, remote: syncableCopy(of: remoteLibrary), remoteURL: remote)
            append(GitHubSyncTimelineEvent(
                phase: .mergedLibrary,
                status: .succeeded,
                message: "Merged remote library with local snippets and trust review."
            ))
        } else {
            mergedLibrary = library
            append(GitHubSyncTimelineEvent(
                phase: .mergedLibrary,
                status: .skipped,
                message: "No remote library file found; using local library."
            ))
        }

        append(GitHubSyncTimelineEvent(
            phase: .libraryWritten,
            status: .started,
            message: "Writing syncable library."
        ))
        try LibraryPersistence.write(syncableCopy(of: mergedLibrary), to: syncFileURL)
        try exportAssets(for: mergedLibrary, to: repositoryURL)
        try writeReadmeIfNeeded(at: repositoryURL)
        append(GitHubSyncTimelineEvent(
            phase: .libraryWritten,
            status: .succeeded,
            message: "Wrote library.json and README.md."
        ))

        try await runGit(["add", "-A", "README.md", "library.json", "assets"], in: repositoryURL)
        let status = try await runGit(["status", "--porcelain"], in: repositoryURL)
        if !status.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            append(GitHubSyncTimelineEvent(
                phase: .committed,
                status: .started,
                message: "Committing sync changes.",
                command: "git commit -m \"Sync Janus library\""
            ))
            try await runGit(["commit", "-m", "Sync Janus library"], in: repositoryURL)
            append(GitHubSyncTimelineEvent(
                phase: .committed,
                status: .succeeded,
                message: "Committed sync changes."
            ))
        } else {
            append(GitHubSyncTimelineEvent(
                phase: .committed,
                status: .skipped,
                message: "No file changes to commit."
            ))
        }

        append(GitHubSyncTimelineEvent(
            phase: .pushed,
            status: .started,
            message: "Pushing sync branch.",
            command: "git push -u origin \(branch)"
        ))
        try await runGit(["push", "-u", "origin", branch], in: repositoryURL)
        append(GitHubSyncTimelineEvent(
            phase: .pushed,
            status: .succeeded,
            message: "Pushed \(branch) to GitHub."
        ))

        return GitHubSyncRunResult(library: mergedLibrary, timeline: timeline)
    }

    static func sync(library: JanusLibrary, remoteURL: String, branch: String) async throws -> JanusLibrary {
        try await syncWithTimeline(library: library, remoteURL: remoteURL, branch: branch).library
    }

    private static func syncableCopy(of library: JanusLibrary) -> JanusLibrary {
        var copy = AIDraftRetentionPolicy.syncableCopy(of: library)
        // The transport destination and capability grants belong to this Mac.
        copy.manifest.settings.githubRemote = nil
        copy.manifest.actionPermissionGrants = []
        copy.usageMetrics = []
        return copy
    }

    // Preserve pending commits in a legacy checkout only for its original destination.
    static func repository(for remote: String, branch: String, legacy: URL = LibraryPersistence.syncRepositoryURL) async throws -> URL {
        if FileManager.default.fileExists(atPath: legacy.appendingPathComponent(".git").path) {
            let origin = try await runGit(["config", "--get", "remote.origin.url"], in: legacy, allowFailure: true)
            let head = try await runGit(["symbolic-ref", "--short", "HEAD"], in: legacy, allowFailure: true)
            if origin.exitCode == 0, head.exitCode == 0,
               origin.standardOutput.trimmingCharacters(in: .newlines) == remote,
               head.standardOutput.trimmingCharacters(in: .newlines) == branch {
                return legacy
            }
        }
        let key = PackageSourcePolicy.cacheKey(for: remote + "\u{0}" + branch)
        return legacy.deletingLastPathComponent()
            .appendingPathComponent("SyncRepositories", isDirectory: true)
            .appendingPathComponent(key, isDirectory: true)
    }

    /// Inspect the directory entry itself, including dangling links. Only absence is optional.
    static func requireType(_ expected: FileAttributeType, at url: URL) throws {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == expected else { throw GitHubSyncError.invalidEntry }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return
        }
    }

    private static func ensureRepository(at repositoryURL: URL, branch: String) async throws {
        let gitDirectory = repositoryURL.appendingPathComponent(".git", isDirectory: true)
        if !FileManager.default.fileExists(atPath: gitDirectory.path) {
            try await runGit(["init"], in: repositoryURL)
        }
        try await runGit(["checkout", "-B", branch], in: repositoryURL)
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

    @discardableResult
    private static func pullRemoteIfAvailable(at repositoryURL: URL, branch: String) async throws -> Bool {
        let remoteBranch = try await runGit(["ls-remote", "--exit-code", "--heads", "origin", branch], in: repositoryURL, allowFailure: true)
        if remoteBranch.exitCode == 2 { return false }
        guard remoteBranch.exitCode == 0 else {
            throw GitHubSyncError.gitFailed("ls-remote", remoteBranch.standardError)
        }
        try await runGit(["pull", "--rebase", "--autostash", "origin", branch], in: repositoryURL)
        return true
    }

    static let maximumPreviewBytes = 64 * 1024 * 1024

    static func validatePreviewSize(_ size: String) throws {
        guard let bytes = Int(size.trimmingCharacters(in: .whitespacesAndNewlines)),
              (0...maximumPreviewBytes).contains(bytes) else { throw GitHubSyncError.previewTooLarge }
    }

    private static func fetchRemoteLibrary(at repositoryURL: URL, branch: String) async throws -> JanusLibrary? {
        let remoteBranch = try await runGit(["ls-remote", "--exit-code", "--heads", "origin", branch], in: repositoryURL, allowFailure: true)
        if remoteBranch.exitCode == 2 { return nil }
        guard remoteBranch.exitCode == 0 else {
            throw GitHubSyncError.gitFailed("ls-remote", remoteBranch.standardError)
        }

        try await runGit(["fetch", "--quiet", "origin", branch], in: repositoryURL)
        let entry = try await runGit(["ls-tree", "FETCH_HEAD", "--", "library.json"], in: repositoryURL)
        guard !entry.standardOutput.isEmpty else { return nil }
        let fields = entry.standardOutput.split(whereSeparator: \.isWhitespace)
        guard fields.count == 4, ["100644", "100755"].contains(fields[0]), fields[1] == "blob" else {
            throw GitHubSyncError.invalidEntry
        }

        let blob = String(fields[2])
        let size = try await runGit(["cat-file", "-s", blob], in: repositoryURL)
        try validatePreviewSize(size.standardOutput)
        // Size and read the same immutable object. The diagnostic output cap
        // on the process runner is unsuitable for document data.
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: workspace) }
        let url = workspace.appendingPathComponent("library.json")
        try Data().write(to: url)
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        try await runGit(["cat-file", "blob", blob], in: repositoryURL, output: output)
        return try LibraryPersistence.load(from: url)
    }

    private static func normalizedBranch(_ value: String) throws -> String {
        let branch = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !branch.isEmpty,
              !branch.hasPrefix("-"),
              !branch.hasSuffix("/"),
              !branch.hasSuffix("."),
              !branch.contains(".."),
              !branch.contains("@{"),
              !branch.contains("\\"),
              !branch.contains(" "),
              !branch.contains("~"),
              !branch.contains("^"),
              !branch.contains(":"),
              !branch.contains("?"),
              !branch.contains("*"),
              !branch.contains("["),
              !branch.hasSuffix(".lock")
        else {
            throw GitHubSyncError.invalidBranch
        }

        return branch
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

    private static func importRemoteAssets(for library: JanusLibrary, from repositoryURL: URL) throws {
        let remote = repositoryURL.appendingPathComponent("assets", isDirectory: true)
        try requireType(.typeDirectory, at: remote)
        guard FileManager.default.fileExists(atPath: remote.path) else { return }
        let assets = library.snippets.flatMap(\.assets)
            + library.manifest.packageRollbackSnapshots.flatMap { $0.snippets.flatMap(\.assets) }
        for asset in assets {
            guard SnippetAssetIntegrityPolicy.isContentHash(asset.contentHash) else { throw GitHubSyncError.invalidEntry }
            let ext = URL(fileURLWithPath: asset.originalFilename).pathExtension.lowercased()
            let source = remote.appendingPathComponent("\(asset.contentHash).\(ext.isEmpty ? "img" : ext)")
            guard FileManager.default.fileExists(atPath: source.path) else { continue }
            try SnippetAssetStore.importSyncedAsset(asset, from: source)
        }
    }

    private static func exportAssets(for library: JanusLibrary, to repositoryURL: URL) throws {
        let directory = repositoryURL.appendingPathComponent("assets", isDirectory: true)
        try requireType(.typeDirectory, at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let assets = library.snippets.flatMap(\.assets) + library.manifest.packageRollbackSnapshots.flatMap { $0.snippets.flatMap(\.assets) }
        let hashes = Set(assets.map(\.contentHash))
        let candidates = assets.isEmpty ? [:] : SnippetAssetStore.fileIndex()
        var exported = Set<URL>()
        for asset in assets {
            let ext = URL(fileURLWithPath: asset.originalFilename).pathExtension.lowercased()
            let destination = directory.appendingPathComponent("\(asset.contentHash).\(ext.isEmpty ? "img" : ext)")
            guard !exported.contains(destination),
                  let data = SnippetAssetStore.data(for: asset, candidates: candidates[asset.contentHash] ?? [])
            else { continue }
            exported.insert(destination)
            try requireType(.typeRegular, at: destination)
            if !FileManager.default.fileExists(atPath: destination.path) { try data.write(to: destination, options: .atomic) }
        }
        for existing in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        where SnippetAssetIntegrityPolicy.isContentHash(existing.deletingPathExtension().lastPathComponent)
            && !hashes.contains(existing.deletingPathExtension().lastPathComponent) {
            try requireType(.typeRegular, at: existing)
            try FileManager.default.removeItem(at: existing)
        }
    }

    @discardableResult
    private static func runGit(_ arguments: [String], in directory: URL, allowFailure: Bool = false, output: FileHandle? = nil) async throws -> BoundedProcessResult {
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_TERMINAL_PROMPT"] = "0"
        let result: BoundedProcessResult
        do {
            result = try await BoundedProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/usr/bin/git"),
                arguments: arguments,
                currentDirectoryURL: directory,
                environment: environment,
                standardOutputFile: output
            )
        } catch {
            throw GitHubSyncError.gitFailed(arguments.joined(separator: " "), error.localizedDescription)
        }
        if result.exitCode != 0, !allowFailure {
            throw GitHubSyncError.gitFailed(arguments.joined(separator: " "), result.standardError)
        }
        return result
    }
}

enum GitHubSyncError: LocalizedError {
    case missingRemote
    case invalidBranch
    case invalidEntry
    case previewTooLarge
    case gitFailed(String, String)
    case packageSourcePolicy(PackageSourcePolicyError)

    var errorDescription: String? {
        switch self {
        case .missingRemote:
            return "Enter a GitHub repository URL before syncing."
        case .previewTooLarge:
            return "The remote library size could not be verified within the 64 MiB preview limit."
        case .invalidEntry:
            return "The sync checkout contains an unexpected file type or asset name."
        case .invalidBranch:
            return "Enter a valid Git branch name before syncing."
        case let .packageSourcePolicy(error):
            return error.localizedDescription
        case let .gitFailed(command, details):
            let message = details.trimmingCharacters(in: .whitespacesAndNewlines)
            if message.isEmpty {
                return "Git command failed: git \(command)"
            }
            return "Git command failed: git \(command). \(message)"
        }
    }
}
