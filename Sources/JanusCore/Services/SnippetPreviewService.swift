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
        actionPolicy: ActionExecutionPolicy = ActionExecutionPolicy(),
        insertion: InsertionSettings? = nil
    ) -> SnippetPreviewReport {
        let effectiveTrust = context.trustState ?? snippet.trust
        let insertionDefaults = insertion ?? library?.manifest.settings.insertion ?? .default
        // Match first, so regex captures feed the template and a propagated case reaches the output.
        let triggerMatch = triggerInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil
            : matchedTrigger(
                for: snippet,
                triggerInput: triggerInput,
                defaultPrefix: defaultPrefix,
                insertion: insertionDefaults
            )
        var renderContext = context
        if let triggerMatch {
            renderContext.mockedValues = triggerMatch.captures.merging(context.mockedValues) { _, supplied in supplied }
        }
        let rendered = ExpansionRenderer.render(
            snippet: snippet,
            context: renderContext,
            library: library,
            defaultPrefix: defaultPrefix
        ).applying(triggerMatch?.caseStyle ?? .unchanged)
        let appScopeEvaluation = AppScopeEvaluationService.evaluate(
            snippet: snippet,
            focusedApplication: context.focusedApplication
        )
        let effectiveTriggers = snippet.triggers.map {
            CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: defaultPrefix)
        }
        let matchedTrigger = triggerMatch?.matchedText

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

    /// The first trigger of `snippet` that `triggerInput` completes, with the trigger behavior
    /// (letter case, delimiters, captures) the expansion service uses. Trust and app scope are
    /// reported separately, so they don't affect matching here.
    private static func matchedTrigger(
        for snippet: Snippet,
        triggerInput: String,
        defaultPrefix: String,
        insertion: InsertionSettings
    ) -> MatchResult? {
        for trigger in snippet.triggers {
            if let match = CompiledSnippetMatcher.matchTrigger(
                trigger,
                of: snippet,
                input: triggerInput,
                defaultPrefix: defaultPrefix,
                insertion: insertion
            ) {
                return match
            }
        }
        return nil
    }
}
