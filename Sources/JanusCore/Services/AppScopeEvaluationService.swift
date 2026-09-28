import Foundation

public enum AppScopeEvaluationStatus: String, Codable, Sendable {
    case unrestricted
    case missingFocusedApplication
    case allowedByMatchingRule
    case blockedByMatchingRule
    case allowedByDefaultNoMatch
}

public struct AppScopeEvaluation: Codable, Equatable, Sendable {
    public var status: AppScopeEvaluationStatus
    public var message: String

    public init(status: AppScopeEvaluationStatus, message: String) {
        self.status = status
        self.message = message
    }

    public var isAllowed: Bool {
        switch status {
        case .unrestricted, .allowedByMatchingRule, .allowedByDefaultNoMatch:
            return true
        case .missingFocusedApplication, .blockedByMatchingRule:
            return false
        }
    }
}

public enum AppScopeEvaluationService {
    public static func evaluate(
        appRules: [AppRule],
        focusedApplication: FocusedApplication?
    ) -> AppScopeEvaluation {
        guard !appRules.isEmpty else {
            return AppScopeEvaluation(status: .unrestricted, message: "Janus is available in all apps.")
        }

        guard let focusedApplication else {
            return AppScopeEvaluation(
                status: .missingFocusedApplication,
                message: "Global app rules are active, but no focused app context is available."
            )
        }

        let matchingRules = appRules.filter {
            matches($0.scope, focusedApplication: focusedApplication)
        }

        if let blockedRule = matchingRules.first(where: { !$0.scope.isEnabled }) {
            return AppScopeEvaluation(
                status: .blockedByMatchingRule,
                message: "Janus is disabled in \(focusedApplication.processName) by \(blockedRule.name)."
            )
        }

        if let allowedRule = matchingRules.first {
            return AppScopeEvaluation(
                status: .allowedByMatchingRule,
                message: "Janus is enabled in \(focusedApplication.processName) by \(allowedRule.name)."
            )
        }

        return AppScopeEvaluation(
            status: .allowedByDefaultNoMatch,
            message: "No global app rule matches \(focusedApplication.processName); Janus remains available."
        )
    }

    public static func evaluate(
        snippet: Snippet,
        focusedApplication: FocusedApplication?
    ) -> AppScopeEvaluation {
        guard !snippet.appScopes.isEmpty else {
            return AppScopeEvaluation(status: .unrestricted, message: "Available in all apps.")
        }

        guard let focusedApplication else {
            return AppScopeEvaluation(
                status: .missingFocusedApplication,
                message: "Snippet has app scopes, but no focused app context is available."
            )
        }

        for scope in snippet.appScopes where matches(scope, focusedApplication: focusedApplication) {
            if scope.isEnabled {
                return AppScopeEvaluation(
                    status: .allowedByMatchingRule,
                    message: "Allowed for \(focusedApplication.processName) by app-scope rule."
                )
            }

            return AppScopeEvaluation(
                status: .blockedByMatchingRule,
                message: "Snippet is disabled for \(focusedApplication.processName)."
            )
        }

        return AppScopeEvaluation(
            status: .allowedByDefaultNoMatch,
            message: "No app-scope rule matches \(focusedApplication.processName); snippet remains available by default."
        )
    }

    public static func matches(_ scope: AppScopeRule, focusedApplication: FocusedApplication) -> Bool {
        if let bundleIdentifier = scope.bundleIdentifier,
           bundleIdentifier != focusedApplication.bundleIdentifier {
            return false
        }

        if let processNameRegex = scope.processNameRegex,
           focusedApplication.processName.range(of: processNameRegex, options: .regularExpression) == nil {
            return false
        }

        if let windowTitleRegex = scope.windowTitleRegex {
            guard let windowTitle = focusedApplication.windowTitle,
                  windowTitle.range(of: windowTitleRegex, options: .regularExpression) != nil
            else {
                return false
            }
        }

        return true
    }
}
