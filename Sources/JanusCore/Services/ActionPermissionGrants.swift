import Foundation

public enum ActionPermissionGrantService {
    public static func grant(
        snippetID: UUID,
        capabilities: [ActionCapability],
        allowsReviewedHighRiskKeyMacros: Bool = false,
        grantedAt: Date = Date(),
        grants: inout [ActionPermissionGrant]
    ) {
        let grant = ActionPermissionGrant(
            snippetID: snippetID,
            capabilities: stable(capabilities),
            grantedAt: grantedAt,
            allowsReviewedHighRiskKeyMacros: allowsReviewedHighRiskKeyMacros
        )

        if let index = grants.firstIndex(where: { $0.snippetID == snippetID }) {
            grants[index] = grant
        } else {
            grants.append(grant)
        }
    }

    public static func revoke(snippetID: UUID, grants: inout [ActionPermissionGrant]) {
        grants.removeAll { $0.snippetID == snippetID }
    }

    public static func grant(for snippetID: UUID, grants: [ActionPermissionGrant]) -> ActionPermissionGrant? {
        grants.first { $0.snippetID == snippetID }
    }

    public static func policy(
        for snippet: Snippet,
        grants: [ActionPermissionGrant],
        timeoutSeconds: TimeInterval = 3,
        requiresTrustedSnippet: Bool = true,
        requiresTrustedPackage: Bool = true
    ) -> ActionExecutionPolicy {
        let grant = grant(for: snippet.id, grants: grants)
        return ActionExecutionPolicy(
            allowedCapabilities: grant?.capabilities ?? [],
            timeoutSeconds: timeoutSeconds,
            requiresTrustedSnippet: requiresTrustedSnippet,
            requiresTrustedPackage: requiresTrustedPackage,
            allowsReviewedHighRiskKeyMacros: grant?.allowsReviewedHighRiskKeyMacros ?? false
        )
    }

    private static func stable(_ capabilities: [ActionCapability]) -> [ActionCapability] {
        Array(Set(capabilities)).sorted { $0.rawValue < $1.rawValue }
    }
}
