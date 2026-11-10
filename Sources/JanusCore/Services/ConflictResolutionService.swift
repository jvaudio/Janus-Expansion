import Foundation

public enum ConflictResolutionService {
    public static func conflict(
        containing snippetID: UUID,
        in library: JanusLibrary
    ) -> TriggerConflict? {
        ConflictDetector.report(for: library)
            .triggerConflicts
            .first { $0.snippetIDs.contains(snippetID) }
    }

    @discardableResult
    public static func renameConflictingTrigger(
        snippetID: UUID,
        conflictTrigger: String,
        in library: inout JanusLibrary,
        now: Date = Date()
    ) -> String? {
        guard let snippetIndex = library.snippets.firstIndex(where: { $0.id == snippetID }),
              let triggerIndex = matchingTriggerIndex(
                in: library.snippets[snippetIndex],
                conflictTrigger: conflictTrigger,
                defaultPrefix: library.manifest.settings.defaultPrefix
              )
        else {
            return nil
        }

        let oldTrigger = library.snippets[snippetIndex].triggers[triggerIndex]
        let newValue = nextAvailableTriggerValue(
            basedOn: oldTrigger,
            conflictTrigger: conflictTrigger,
            excluding: snippetID,
            in: library
        )
        library.snippets[snippetIndex].triggers[triggerIndex].value = newValue
        library.snippets[snippetIndex].updatedAt = now
        return CompiledSnippetMatcher.effectiveTrigger(
            library.snippets[snippetIndex].triggers[triggerIndex],
            defaultPrefix: library.manifest.settings.defaultPrefix
        )
    }

    @discardableResult
    public static func disableSnippet(
        snippetID: UUID,
        in library: inout JanusLibrary,
        now: Date = Date()
    ) -> Bool {
        guard let index = library.snippets.firstIndex(where: { $0.id == snippetID }) else {
            return false
        }
        library.snippets[index].trust = .disabled
        library.snippets[index].updatedAt = now
        return true
    }

    @discardableResult
    public static func scopeSnippetToFocusedApp(
        snippetID: UUID,
        focusedApplication: FocusedApplication,
        in library: inout JanusLibrary,
        now: Date = Date()
    ) -> Bool {
        guard let index = library.snippets.firstIndex(where: { $0.id == snippetID }) else {
            return false
        }

        let scope = AppScopeRule(
            bundleIdentifier: focusedApplication.bundleIdentifier,
            processNameRegex: focusedApplication.bundleIdentifier == nil ? NSRegularExpression.escapedPattern(for: focusedApplication.processName) : nil,
            windowTitleRegex: nil,
            isEnabled: true
        )
        guard !library.snippets[index].appScopes.contains(scope) else {
            return false
        }

        library.snippets[index].appScopes.append(scope)
        library.snippets[index].updatedAt = now
        return true
    }

    @discardableResult
    public static func keepTrustedLocal(
        conflict: TriggerConflict,
        in library: inout JanusLibrary,
        now: Date = Date()
    ) -> [UUID] {
        let trustedLocalIDs = conflict.snippetIDs.filter { snippetID in
            guard let snippet = library.snippets.first(where: { $0.id == snippetID }) else { return false }
            return snippet.packageProvenance == nil && snippet.trust == .trusted
        }
        guard !trustedLocalIDs.isEmpty else { return [] }

        var disabledIDs: [UUID] = []
        for snippetID in conflict.snippetIDs where !trustedLocalIDs.contains(snippetID) {
            guard let index = library.snippets.firstIndex(where: { $0.id == snippetID }) else { continue }
            library.snippets[index].trust = .disabled
            library.snippets[index].updatedAt = now
            disabledIDs.append(snippetID)
        }
        return disabledIDs
    }

    private static func matchingTriggerIndex(
        in snippet: Snippet,
        conflictTrigger: String,
        defaultPrefix: String
    ) -> Int? {
        snippet.triggers.firstIndex { trigger in
            CompiledSnippetMatcher.effectiveTrigger(trigger, defaultPrefix: defaultPrefix).compare(conflictTrigger, options: .caseInsensitive) == .orderedSame
        }
    }

    private static func nextAvailableTriggerValue(
        basedOn trigger: SnippetTrigger,
        conflictTrigger: String,
        excluding snippetID: UUID,
        in library: JanusLibrary
    ) -> String {
        let defaultPrefix = library.manifest.settings.defaultPrefix
        let base = rawTriggerBase(trigger: trigger, conflictTrigger: conflictTrigger, defaultPrefix: defaultPrefix)
        let occupied = Set(library.snippets.filter { $0.id != snippetID }.flatMap { snippet in
            snippet.triggers.map {
                CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: defaultPrefix)
            }
        })

        for suffix in 2...999 {
            let candidate = "\(base)-\(suffix)"
            let probe = SnippetTrigger(kind: trigger.kind, value: candidate, usesDefaultPrefix: trigger.usesDefaultPrefix)
            let effective = CompiledSnippetMatcher.effectiveTrigger(probe, defaultPrefix: defaultPrefix)
            if !occupied.contains(effective) {
                return candidate
            }
        }

        return "\(base)-\(UUID().uuidString.prefix(6))"
    }

    private static func rawTriggerBase(
        trigger: SnippetTrigger,
        conflictTrigger: String,
        defaultPrefix: String
    ) -> String {
        if trigger.usesDefaultPrefix, conflictTrigger.hasPrefix(defaultPrefix) {
            return String(conflictTrigger.dropFirst(defaultPrefix.count))
        }
        return trigger.value
    }
}
