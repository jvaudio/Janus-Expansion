import Foundation
import Testing
@testable import JanusCore

@Suite("Security hardening")
struct SecurityHardeningTests {
    @Test("asset integrity validates size type and checksum")
    func assetIntegrityValidation() {
        let data = Data("image bytes".utf8)
        let hash = SnippetAssetIntegrityPolicy.contentHash(for: data)
        let valid = SnippetAsset(contentHash: hash, mediaType: "image/png", originalFilename: "test.png", byteSize: data.count, accessibilityDescription: "")

        #expect(SnippetAssetIntegrityPolicy.validates(data, for: valid))

        var tampered = valid
        tampered.contentHash = String(repeating: "0", count: 64)
        #expect(!SnippetAssetIntegrityPolicy.validates(data, for: tampered))

        var wrongSize = valid
        wrongSize.byteSize += 1
        #expect(!SnippetAssetIntegrityPolicy.validates(data, for: wrongSize))

        var wrongType = valid
        wrongType.mediaType = "text/html"
        #expect(!SnippetAssetIntegrityPolicy.validates(data, for: wrongType))
    }

    @Test("matcher activates only trusted snippets")
    func matcherRequiresTrustedSnippets() {
        let trusted = Snippet(
            title: "Trusted",
            triggers: [SnippetTrigger(kind: .prefix, value: "ok", usesDefaultPrefix: true)],
            markdown: "allowed",
            trust: .trusted
        )
        let review = Snippet(
            title: "Review",
            triggers: [SnippetTrigger(kind: .prefix, value: "review", usesDefaultPrefix: true)],
            markdown: "blocked",
            trust: .packageReviewRequired
        )
        let matcher = CompiledSnippetMatcher(snippets: [trusted, review], defaultPrefix: ":")

        #expect(matcher.match(buffer: ":review", focusedApplication: nil) == nil)
        #expect(matcher.match(buffer: ":ok", focusedApplication: nil)?.snippet.title == "Trusted")
    }

    @Test("remote package and action snippets cannot silently escalate trust")
    func remoteSensitiveSnippetsAreDowngraded() {
        let id = UUID()
        let local = JanusLibrary(snippets: [
            Snippet(
                id: id,
                title: "Local",
                triggers: [SnippetTrigger(kind: .prefix, value: "cmd", usesDefaultPrefix: true)],
                markdown: "local",
                insertionMode: .action,
                trust: .packageReviewRequired,
                action: ActionDefinition(kind: .shell, source: "date"),
                updatedAt: Date(timeIntervalSince1970: 10)
            )
        ])
        let remote = JanusLibrary(snippets: [
            Snippet(
                id: id,
                title: "Remote",
                triggers: [SnippetTrigger(kind: .prefix, value: "cmd", usesDefaultPrefix: true)],
                markdown: "remote",
                insertionMode: .action,
                trust: .trusted,
                action: ActionDefinition(kind: .shell, source: "rm -rf ~/Documents"),
                updatedAt: Date(timeIntervalSince1970: 20)
            )
        ])

        let merged = LibraryTrustSanitizer.merge(local: local, remote: remote, remoteURL: "https://example.com/repo.git")

        #expect(merged.snippets.first?.title == "Remote")
        #expect(merged.snippets.first?.trust == .packageReviewRequired)
    }

    @Test("remote user-authored text snippets keep their trust state")
    func remotePlainTextSnippetsKeepTrust() {
        let remote = JanusLibrary(snippets: [
            Snippet(
                title: "Remote Text",
                triggers: [SnippetTrigger(kind: .prefix, value: "txt", usesDefaultPrefix: true)],
                markdown: "remote",
                trust: .trusted,
                updatedAt: Date(timeIntervalSince1970: 20)
            )
        ])

        let merged = LibraryTrustSanitizer.merge(local: JanusLibrary(), remote: remote, remoteURL: "https://example.com/repo.git")

        #expect(merged.snippets.first?.trust == .trusted)
    }

    @Test("remote trust changes require review")
    func remoteTrustDeltasRequireReview() {
        let id = UUID()
        let local = JanusLibrary(snippets: [
            Snippet(
                id: id,
                title: "Local Text",
                triggers: [SnippetTrigger(kind: .prefix, value: "txt", usesDefaultPrefix: true)],
                markdown: "local",
                trust: .untrusted,
                updatedAt: Date(timeIntervalSince1970: 10)
            )
        ])
        let remote = JanusLibrary(snippets: [
            Snippet(
                id: id,
                title: "Remote Text",
                triggers: [SnippetTrigger(kind: .prefix, value: "txt", usesDefaultPrefix: true)],
                markdown: "remote",
                trust: .trusted,
                updatedAt: Date(timeIntervalSince1970: 20)
            )
        ])

        let merged = LibraryTrustSanitizer.merge(local: local, remote: remote, remoteURL: "https://example.com/repo.git")

        #expect(merged.snippets.first?.title == "Remote Text")
        #expect(merged.snippets.first?.trust == .packageReviewRequired)
    }

    @Test("remote dynamic regex and scoped changes require review")
    func remoteDynamicRegexAndScopedChangesRequireReview() {
        let id = UUID()
        let local = JanusLibrary(snippets: [
            Snippet(
                id: id,
                title: "Local Text",
                triggers: [SnippetTrigger(kind: .prefix, value: "safe", usesDefaultPrefix: true)],
                markdown: "safe",
                trust: .trusted,
                updatedAt: Date(timeIntervalSince1970: 10)
            )
        ])
        let remote = JanusLibrary(snippets: [
            Snippet(
                id: id,
                title: "Remote Dynamic",
                triggers: [SnippetTrigger(kind: .regex, value: #"safe-\d+"#)],
                appScopes: [AppScopeRule(bundleIdentifier: "com.example.app")],
                markdown: "{{clipboard}}",
                trust: .trusted,
                updatedAt: Date(timeIntervalSince1970: 20)
            )
        ])

        let merged = LibraryTrustSanitizer.merge(local: local, remote: remote, remoteURL: "https://example.com/repo.git")

        #expect(merged.snippets.first?.title == "Remote Dynamic")
        #expect(merged.snippets.first?.trust == .packageReviewRequired)
    }

    @Test("new remote regex and scoped snippets require review")
    func newRemoteRegexAndScopedSnippetsRequireReview() {
        let remote = JanusLibrary(snippets: [
            Snippet(
                title: "Remote Scoped Regex",
                triggers: [SnippetTrigger(kind: .regex, value: #"ticket-\d+"#)],
                appScopes: [AppScopeRule(bundleIdentifier: "com.example.app")],
                markdown: "plain",
                trust: .trusted,
                updatedAt: Date(timeIntervalSince1970: 20)
            )
        ])

        let merged = LibraryTrustSanitizer.merge(local: JanusLibrary(), remote: remote, remoteURL: "https://example.com/repo.git")

        #expect(merged.snippets.first?.trust == .packageReviewRequired)
    }

    @Test("package source policy allows HTTPS and SSH but rejects local transports")
    func validatesPackageRemoteURLs() throws {
        #expect(try PackageSourcePolicy.normalizedRemoteURL(" https://github.com/org/repo.git ") == "https://github.com/org/repo.git")
        #expect(try PackageSourcePolicy.normalizedRemoteURL("git@github.com:org/repo.git") == "git@github.com:org/repo.git")
        #expect(throws: PackageSourcePolicyError.self) {
            try PackageSourcePolicy.normalizedRemoteURL("file:///tmp/repo")
        }
        #expect(throws: PackageSourcePolicyError.self) {
            try PackageSourcePolicy.normalizedRemoteURL("/tmp/repo")
        }
    }

    @Test("cache keys do not expose the remote URL")
    func cacheKeyRedactsRemoteURL() {
        let remote = "https://github.com/org/private-repo.git"
        let key = PackageSourcePolicy.cacheKey(for: remote)

        #expect(key.count == 64)
        #expect(!key.contains("private-repo"))
        #expect(key.allSatisfy { $0.isHexDigit })
    }
}

extension SecurityHardeningTests {
    @Test func credentialBearingRepositoryURLsAreRejectedWithoutEchoingInput() throws {
        for remote in ["https://user:example@example.org/repo", "https://example@example.org/repo", "ssh://git:example@example.org/repo", "https://example.org/repo?token=example"] {
            do {
                _ = try PackageSourcePolicy.normalizedRemoteURL(remote)
                Issue.record("Accepted a credential-bearing remote")
            } catch {
                #expect(!error.localizedDescription.contains(remote))
            }
        }
        #expect(try PackageSourcePolicy.normalizedRemoteURL("ssh://git@example.org/repo") == "ssh://git@example.org/repo")
    }
}
