import CryptoKit
import Foundation

public enum PackageSourcePolicyError: LocalizedError, Equatable {
    case emptyRemote
    case unsupportedRemote(String)

    public var errorDescription: String? {
        switch self {
        case .emptyRemote:
            return "Enter a Git repository URL."
        case .unsupportedRemote:
            return "Use an HTTPS or SSH Git remote without embedded credentials, query parameters, or fragments."
        }
    }
}

public enum PackageSourcePolicy {
    public static func normalizedRemoteURL(_ rawValue: String, allowSSH: Bool = true) throws -> String {
        let remote = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !remote.isEmpty else {
            throw PackageSourcePolicyError.emptyRemote
        }

        guard !containsURLCredentials(remote), isAllowed(remote, allowSSH: allowSSH) else {
            throw PackageSourcePolicyError.unsupportedRemote(remote)
        }

        return remote
    }

    public static func cacheKey(for normalizedRemoteURL: String) -> String {
        let digest = SHA256.hash(data: Data(normalizedRemoteURL.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func containsURLCredentials(_ remote: String) -> Bool {
        guard let url = URL(string: remote.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["https", "http", "ssh"].contains(url.scheme?.lowercased() ?? "") else { return false }
        return url.password != nil || (url.user != nil && url.scheme?.lowercased() != "ssh")
            || url.query != nil || url.fragment != nil
    }

    private static func isAllowed(_ remote: String, allowSSH: Bool) -> Bool {
        if let url = URL(string: remote), let scheme = url.scheme?.lowercased() {
            if scheme == "https" {
                return url.host?.isEmpty == false
            }

            if allowSSH, scheme == "ssh" {
                return url.host?.isEmpty == false
            }

            return false
        }

        if allowSSH, isSCPStyleSSH(remote) {
            return true
        }

        return false
    }

    private static func isSCPStyleSSH(_ remote: String) -> Bool {
        guard !remote.contains("://") else { return false }
        guard let atIndex = remote.firstIndex(of: "@"),
              let colonIndex = remote[atIndex...].firstIndex(of: ":"),
              colonIndex < remote.endIndex
        else {
            return false
        }

        let user = remote[..<atIndex]
        let host = remote[remote.index(after: atIndex)..<colonIndex]
        let path = remote[remote.index(after: colonIndex)...]
        return !user.isEmpty && !host.isEmpty && !path.isEmpty && !path.hasPrefix("/")
    }
}
