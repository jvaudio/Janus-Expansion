import Foundation

public enum SnippetPreviewStatus: String, Codable, Equatable, Sendable {
    case ready
    case triggerMismatch
    case trustDenied
    case appScopeDenied
    case actionDenied
    case requiresFormValues
    case validationFailed
}

public struct SnippetPreviewReport: Codable, Equatable, Sendable {
    public var snippetID: UUID
    public var rendered: RenderedInsertion
    public var appScopeEvaluation: AppScopeEvaluation
    public var effectiveTriggers: [String]
    public var triggerInput: String
    public var matchedTrigger: String?
    public var effectiveTrust: TrustState
    public var pasteMode: PasteMode
    public var actionReview: ActionReviewSummary?
    public var status: SnippetPreviewStatus
    public var messages: [String]

    public var triggerMatches: Bool {
        matchedTrigger != nil
    }

    public var canInsert: Bool {
        status == .ready
    }
}

public enum SnippetPreviewService {
    public static func preview(
        snippet: Snippet,
        context: ExpansionContext = .preview,
        library: JanusLibrary? = nil,
        defaultPrefix: String = ":",
        triggerInput: String = "",
        actionPolicy: ActionExecutionPolicy = ActionExecutionPolicy()
    ) -> SnippetPreviewReport {
        let effectiveTrust = context.trustState ?? snippet.trust
        let rendered = ExpansionRenderer.render(
            snippet: snippet,
            context: context,
            library: library,
            defaultPrefix: defaultPrefix
        )
        let appScopeEvaluation = AppScopeEvaluationService.evaluate(
            snippet: snippet,
            focusedApplication: context.focusedApplication
        )
        let effectiveTriggers = snippet.triggers.map {
            CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: defaultPrefix)
        }
        let matchedTrigger = triggerInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil
            : matchedTriggerText(
                for: snippet,
                triggerInput: triggerInput,
                defaultPrefix: defaultPrefix
            )

        let actionReview = actionReview(
            for: snippet,
            effectiveTrust: effectiveTrust,
            policy: actionPolicy
        )
        let evaluation = evaluate(
            rendered: rendered,
            appScopeEvaluation: appScopeEvaluation,
            effectiveTrust: effectiveTrust,
            triggerInput: triggerInput,
            matchedTrigger: matchedTrigger,
            actionReview: actionReview
        )

        return SnippetPreviewReport(
            snippetID: snippet.id,
            rendered: rendered,
            appScopeEvaluation: appScopeEvaluation,
            effectiveTriggers: effectiveTriggers,
            triggerInput: triggerInput,
            matchedTrigger: matchedTrigger,
            effectiveTrust: effectiveTrust,
            pasteMode: context.pasteMode,
            actionReview: actionReview,
            status: evaluation.status,
            messages: evaluation.messages
        )
    }

    private static func evaluate(
        rendered: RenderedInsertion,
        appScopeEvaluation: AppScopeEvaluation,
        effectiveTrust: TrustState,
        triggerInput: String,
        matchedTrigger: String?,
        actionReview: ActionReviewSummary?
    ) -> (status: SnippetPreviewStatus, messages: [String]) {
        var messages: [String] = []

        if !triggerInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, matchedTrigger == nil {
            messages.append("Typed trigger input does not match this snippet.")
            return (.triggerMismatch, messages)
        }

        if effectiveTrust != .trusted {
            messages.append("Snippet requires trust before insertion.")
            return (.trustDenied, messages)
        }

        if !appScopeEvaluation.isAllowed {
            messages.append(appScopeEvaluation.message)
            return (.appScopeDenied, messages)
        }

        if let actionReview, actionReview.validation.status != .succeeded {
            messages.append(actionReview.validation.message)
            return (.actionDenied, messages)
        }

        if !rendered.requiredFormIDs.isEmpty {
            messages.append("Required form values are missing.")
            return (.requiresFormValues, messages)
        }
        if !rendered.validationErrors.isEmpty {
            messages.append(contentsOf: rendered.validationErrors)
            return (.validationFailed, messages)
        }

        messages.append("Preview is ready for insertion.")
        return (.ready, messages)
    }

    private static func actionReview(
        for snippet: Snippet,
        effectiveTrust: TrustState,
        policy: ActionExecutionPolicy
    ) -> ActionReviewSummary? {
        guard snippet.insertionMode == .action || snippet.action != nil else { return nil }
        var previewSnippet = snippet
        previewSnippet.trust = effectiveTrust
        return ActionExecutionService.reviewSummary(for: previewSnippet, policy: policy)
    }

    private static func matchedTriggerText(
        for snippet: Snippet,
        triggerInput: String,
        defaultPrefix: String
    ) -> String? {
        for trigger in snippet.triggers {
            let effectiveTrigger = CompiledSnippetMatcher.effectiveTrigger(trigger, defaultPrefix: defaultPrefix)
            switch trigger.kind {
            case .prefix, .exact:
                guard triggerInput.hasSuffix(effectiveTrigger) else { continue }
                if trigger.wordBoundary, !hasWordBoundary(before: effectiveTrigger, in: triggerInput) {
                    continue
                }
                return effectiveTrigger
            case .regex:
                guard let regex = try? NSRegularExpression(pattern: effectiveTrigger) else { continue }
                let range = NSRange(triggerInput.startIndex..<triggerInput.endIndex, in: triggerInput)
                guard let match = regex.matches(in: triggerInput, range: range).last,
                      match.range.location + match.range.length == range.length,
                      let swiftRange = Range(match.range, in: triggerInput)
                else {
                    continue
                }
                return String(triggerInput[swiftRange])
            }
        }

        return nil
    }

    private static func hasWordBoundary(before trigger: String, in buffer: String) -> Bool {
        guard buffer.count > trigger.count else { return true }
        let index = buffer.index(buffer.endIndex, offsetBy: -trigger.count - 1)
        return !buffer[index].isLetter && !buffer[index].isNumber
    }
}
