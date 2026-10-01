import Foundation

public enum AIHealthResolutionKind: String, Codable, Sendable {
    case triggerConflict
    case missingMetadata
}

public struct AIHealthResolutionSnippet: Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var body: String
    public var effectiveTriggers: [String]
    public var successfulUseCount: Int
    public var snapshotFingerprint: String

    public init(
        id: UUID,
        title: String,
        body: String,
        effectiveTriggers: [String],
        successfulUseCount: Int,
        snapshotFingerprint: String
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.effectiveTriggers = effectiveTriggers
        self.successfulUseCount = successfulUseCount
        self.snapshotFingerprint = snapshotFingerprint
    }
}

public struct AIHealthResolutionRequest: Equatable, Sendable {
    public var suggestionID: String
    public var kind: AIHealthResolutionKind
    public var snippets: [AIHealthResolutionSnippet]
    public var preservedSnippetID: UUID?
    public var originalConflictTrigger: String?
    public var defaultPrefix: String
    public var occupiedTriggers: [String]
    public var snapshotFingerprint: String

    public init(
        suggestionID: String,
        kind: AIHealthResolutionKind,
        snippets: [AIHealthResolutionSnippet],
        preservedSnippetID: UUID? = nil,
        originalConflictTrigger: String? = nil,
        defaultPrefix: String,
        occupiedTriggers: [String],
        snapshotFingerprint: String
    ) {
        self.suggestionID = suggestionID
        self.kind = kind
        self.snippets = snippets
        self.preservedSnippetID = preservedSnippetID
        self.originalConflictTrigger = originalConflictTrigger
        self.defaultPrefix = defaultPrefix
        self.occupiedTriggers = occupiedTriggers
        self.snapshotFingerprint = snapshotFingerprint
    }
}

public enum AIHealthResolutionChange: Equatable, Sendable {
    case replaceTrigger(snippetID: UUID, currentTrigger: String, proposedTrigger: String)
    case setMetadata(snippetID: UUID, proposedTitle: String, proposedTrigger: String)

    public var snippetID: UUID {
        switch self {
        case let .replaceTrigger(snippetID, _, _), let .setMetadata(snippetID, _, _): snippetID
        }
    }
}

public struct AIHealthResolutionProposal: Equatable, Sendable {
    public var suggestionID: String
    public var snapshotFingerprint: String
    public var changes: [AIHealthResolutionChange]
    public var rationale: String

    public init(
        suggestionID: String,
        snapshotFingerprint: String,
        changes: [AIHealthResolutionChange],
        rationale: String = ""
    ) {
        self.suggestionID = suggestionID
        self.snapshotFingerprint = snapshotFingerprint
        self.changes = changes
        self.rationale = rationale
    }
}

public enum AIHealthResolutionValidatedChange: Equatable, Sendable {
    case replaceTrigger(snippetID: UUID, currentTrigger: String, proposedTrigger: String)
    case setMetadata(snippetID: UUID, proposedTitle: String, proposedTrigger: String)
}

public struct ValidatedAIHealthResolutionProposal: Equatable, Sendable {
    public var suggestionID: String
    public var changes: [AIHealthResolutionValidatedChange]
    public var rationale: String

    public init(
        suggestionID: String,
        changes: [AIHealthResolutionValidatedChange],
        rationale: String
    ) {
        self.suggestionID = suggestionID
        self.changes = changes
        self.rationale = rationale
    }
}

public enum AIHealthResolutionValidationError: Error, Equatable, Sendable {
    case staleLibrary
    case unknownSnippetID
    case incompleteProposal
    case invalidTitle
    case invalidTrigger
    case triggerCollision
    case protectedSnippet
}

public enum AIHealthResolutionConfigurationState: Equatable, Sendable {
    case disabled
    case appleIntelligenceRequired
    case incomplete
    case modelUnavailable
    case ready
}

public enum AIHealthResolutionService {
    public static func configurationState(
        settings: AIAssistanceSettings,
        isSystemModelAvailable: Bool
    ) -> AIHealthResolutionConfigurationState {
        guard settings.isEnabled else { return .disabled }
        guard settings.usesAppleFoundationModels else { return .appleIntelligenceRequired }
        guard settings.isConfigured else { return .incomplete }
        guard isSystemModelAvailable else { return .modelUnavailable }
        return .ready
    }

    public static func request(
        for suggestion: SnippetSuggestion,
        in library: JanusLibrary
    ) -> AIHealthResolutionRequest? {
        switch suggestion.kind {
        case .conflictWarning:
            guard SnippetSuggestionResolutionService.plan(for: suggestion, in: library) == nil else {
                return nil
            }
            let requestedIDs = Set(suggestion.relatedSnippetIDs)
            guard requestedIDs.count > 1,
                  let conflict = ConflictDetector.report(for: library).triggerConflicts.first(where: {
                      Set($0.snippetIDs) == requestedIDs
                  }),
                  let preservedSnippetID = SnippetSuggestionResolutionService.canonicalSurvivor(
                      in: conflict.snippetIDs,
                      library: library
                  )
            else {
                return nil
            }

            let snippets = library.snippets.filter { requestedIDs.contains($0.id) }
            guard snippets.count == requestedIDs.count,
                  snippets.allSatisfy(isEligibleTextSnippet),
                  snippets.allSatisfy({ snippet in
                      snippet.triggers.filter {
                          CompiledSnippetMatcher.effectiveTrigger(
                              $0,
                              defaultPrefix: library.manifest.settings.defaultPrefix
                          ) == conflict.trigger
                      }.count == 1
                  })
            else {
                return nil
            }

            let changedIDs = requestedIDs.subtracting([preservedSnippetID])
            let occupied = occupiedTriggers(
                in: library,
                excluding: conflict.trigger,
                from: changedIDs
            )
            return makeRequest(
                suggestionID: suggestion.id,
                kind: .triggerConflict,
                snippets: snippets,
                preservedSnippetID: preservedSnippetID,
                originalConflictTrigger: conflict.trigger,
                defaultPrefix: library.manifest.settings.defaultPrefix,
                occupiedTriggers: occupied,
                library: library
            )

        case .missingMetadata:
            guard let snippetID = suggestion.snippetID,
                  let snippet = library.snippets.first(where: { $0.id == snippetID }),
                  isEligibleTextSnippet(snippet),
                  snippet.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !snippet.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                return nil
            }
            return makeRequest(
                suggestionID: suggestion.id,
                kind: .missingMetadata,
                snippets: [snippet],
                defaultPrefix: library.manifest.settings.defaultPrefix,
                occupiedTriggers: occupiedTriggers(in: library),
                library: library
            )

        case .exactDuplicate, .suggestedTrigger, .similarSnippet, .unusedCleanup, .staleCleanup, .reviewRequired:
            return nil
        }
    }

    public static func validate(
        _ proposal: AIHealthResolutionProposal,
        for request: AIHealthResolutionRequest,
        in library: JanusLibrary
    ) throws -> ValidatedAIHealthResolutionProposal {
        guard proposal.suggestionID == request.suggestionID,
              proposal.snapshotFingerprint == request.snapshotFingerprint,
              snapshotIsCurrent(request, in: library)
        else {
            throw AIHealthResolutionValidationError.staleLibrary
        }

        let allowedIDs = Set(request.snippets.map(\.id))
        guard proposal.changes.allSatisfy({ allowedIDs.contains($0.snippetID) }) else {
            throw AIHealthResolutionValidationError.unknownSnippetID
        }
        guard Set(proposal.changes.map(\.snippetID)).count == proposal.changes.count else {
            throw AIHealthResolutionValidationError.incompleteProposal
        }

        // Triggers are normalized with the request's prefix, so a changed prefix is stale too.
        guard library.manifest.settings.defaultPrefix == request.defaultPrefix else {
            throw AIHealthResolutionValidationError.staleLibrary
        }
        // Re-read occupied triggers: another snippet may have taken one while the model ran.
        var proposedTriggers = Set<String>()
        let occupiedTriggers: Set<String>
        switch request.kind {
        case .triggerConflict:
            let changedIDs = Set(request.snippets.map(\.id)).subtracting(request.preservedSnippetID.map { [$0] } ?? [])
            occupiedTriggers = Self.occupiedTriggers(in: library, excluding: request.originalConflictTrigger, from: changedIDs)
        case .missingMetadata:
            occupiedTriggers = Self.occupiedTriggers(in: library)
        }
        var validatedChanges: [AIHealthResolutionValidatedChange] = []

        switch request.kind {
        case .triggerConflict:
            guard let preservedSnippetID = request.preservedSnippetID,
                  let currentTrigger = request.originalConflictTrigger
            else {
                throw AIHealthResolutionValidationError.incompleteProposal
            }
            let expectedIDs = allowedIDs.subtracting([preservedSnippetID])
            guard Set(proposal.changes.map(\.snippetID)) == expectedIDs else {
                throw AIHealthResolutionValidationError.incompleteProposal
            }

            for change in proposal.changes {
                guard case let .replaceTrigger(snippetID, proposedCurrentTrigger, rawProposedTrigger) = change,
                      proposedCurrentTrigger == currentTrigger,
                      let proposedTrigger = normalizedEffectiveTrigger(
                          rawProposedTrigger,
                          defaultPrefix: request.defaultPrefix
                      )
                else {
                    throw AIHealthResolutionValidationError.incompleteProposal
                }
                guard proposedTrigger.count <= 64 else {
                    throw AIHealthResolutionValidationError.invalidTrigger
                }
                guard !occupiedTriggers.contains(proposedTrigger),
                      proposedTriggers.insert(proposedTrigger).inserted
                else {
                    throw AIHealthResolutionValidationError.triggerCollision
                }
                validatedChanges.append(.replaceTrigger(
                    snippetID: snippetID,
                    currentTrigger: currentTrigger,
                    proposedTrigger: proposedTrigger
                ))
            }

        case .missingMetadata:
            guard proposal.changes.count == 1,
                  let expectedID = request.snippets.first?.id,
                  case let .setMetadata(snippetID, rawTitle, rawProposedTrigger) = proposal.changes[0],
                  snippetID == expectedID
            else {
                throw AIHealthResolutionValidationError.incompleteProposal
            }
            let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, title.count <= 120, !title.contains(where: \.isNewline) else {
                throw AIHealthResolutionValidationError.invalidTitle
            }
            guard let proposedTrigger = normalizedEffectiveTrigger(
                rawProposedTrigger,
                defaultPrefix: request.defaultPrefix
            ), proposedTrigger.count <= 64 else {
                throw AIHealthResolutionValidationError.invalidTrigger
            }
            guard !occupiedTriggers.contains(proposedTrigger) else {
                throw AIHealthResolutionValidationError.triggerCollision
            }
            validatedChanges.append(.setMetadata(
                snippetID: snippetID,
                proposedTitle: title,
                proposedTrigger: proposedTrigger
            ))
        }

        return ValidatedAIHealthResolutionProposal(
            suggestionID: proposal.suggestionID,
            changes: validatedChanges,
            rationale: String(proposal.rationale.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        )
    }

    @discardableResult
    public static func apply(
        _ proposal: AIHealthResolutionProposal,
        for request: AIHealthResolutionRequest,
        to library: inout JanusLibrary,
        now: Date = Date()
    ) throws -> ValidatedAIHealthResolutionProposal {
        let validated = try validate(proposal, for: request, in: library)
        let defaultPrefix = request.defaultPrefix

        for change in validated.changes {
            switch change {
            case let .replaceTrigger(snippetID, currentTrigger, proposedTrigger):
                guard let snippetIndex = library.snippets.firstIndex(where: { $0.id == snippetID }),
                      let triggerIndex = library.snippets[snippetIndex].triggers.firstIndex(where: {
                          CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: defaultPrefix) == currentTrigger
                      })
                else {
                    throw AIHealthResolutionValidationError.staleLibrary
                }
                let originalKind = library.snippets[snippetIndex].triggers[triggerIndex].kind
                if originalKind == .prefix {
                    library.snippets[snippetIndex].triggers[triggerIndex].value = storedPrefixValue(
                        proposedTrigger,
                        defaultPrefix: defaultPrefix
                    )
                    library.snippets[snippetIndex].triggers[triggerIndex].usesDefaultPrefix = true
                } else {
                    library.snippets[snippetIndex].triggers[triggerIndex].value = proposedTrigger
                    library.snippets[snippetIndex].triggers[triggerIndex].usesDefaultPrefix = false
                }
                library.snippets[snippetIndex].updatedAt = now

            case let .setMetadata(snippetID, proposedTitle, proposedTrigger):
                guard let snippetIndex = library.snippets.firstIndex(where: { $0.id == snippetID }) else {
                    throw AIHealthResolutionValidationError.staleLibrary
                }
                library.snippets[snippetIndex].title = proposedTitle
                library.snippets[snippetIndex].triggers.append(SnippetTrigger(
                    kind: .prefix,
                    value: storedPrefixValue(proposedTrigger, defaultPrefix: defaultPrefix),
                    usesDefaultPrefix: true
                ))
                library.snippets[snippetIndex].updatedAt = now
            }
        }

        return validated
    }

    private static func makeRequest(
        suggestionID: String,
        kind: AIHealthResolutionKind,
        snippets: [Snippet],
        preservedSnippetID: UUID? = nil,
        originalConflictTrigger: String? = nil,
        defaultPrefix: String,
        occupiedTriggers: Set<String>,
        library: JanusLibrary
    ) -> AIHealthResolutionRequest {
        let metricByID = Dictionary(
            library.usageMetrics.map { ($0.snippetID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let summaries = snippets
            .sorted { $0.id.uuidString < $1.id.uuidString }
            .map { snippet in
                AIHealthResolutionSnippet(
                    id: snippet.id,
                    title: snippet.title,
                    body: snippet.markdown,
                    effectiveTriggers: snippet.triggers.map {
                        CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: defaultPrefix)
                    }.sorted(),
                    successfulUseCount: metricByID[snippet.id]?.expansionCount ?? 0,
                    snapshotFingerprint: fingerprint(snippet)
                )
            }
        return AIHealthResolutionRequest(
            suggestionID: suggestionID,
            kind: kind,
            snippets: summaries,
            preservedSnippetID: preservedSnippetID,
            originalConflictTrigger: originalConflictTrigger,
            defaultPrefix: defaultPrefix,
            occupiedTriggers: occupiedTriggers.sorted(),
            snapshotFingerprint: fingerprint(
                summaries.map { "\($0.id.uuidString):\($0.snapshotFingerprint)" }.joined(separator: "|")
            )
        )
    }

    private static func snapshotIsCurrent(
        _ request: AIHealthResolutionRequest,
        in library: JanusLibrary
    ) -> Bool {
        request.snippets.allSatisfy { summary in
            guard let snippet = library.snippets.first(where: { $0.id == summary.id }) else { return false }
            return fingerprint(snippet) == summary.snapshotFingerprint
        }
    }

    private static func isEligibleTextSnippet(_ snippet: Snippet) -> Bool {
        snippet.packageProvenance == nil
            && snippet.builtInKind == nil
            && snippet.action == nil
            && snippet.insertionMode != .action
            && snippet.trust == .trusted
    }

    private static func occupiedTriggers(
        in library: JanusLibrary,
        excluding excludedTrigger: String? = nil,
        from excludedSnippetIDs: Set<UUID> = []
    ) -> Set<String> {
        var triggers = Set<String>()
        for snippet in library.snippets {
            for trigger in snippet.triggers {
                let effective = CompiledSnippetMatcher.effectiveTrigger(
                    trigger,
                    defaultPrefix: library.manifest.settings.defaultPrefix
                )
                if excludedSnippetIDs.contains(snippet.id), effective == excludedTrigger {
                    continue
                }
                triggers.insert(effective)
            }
        }
        return triggers
    }

    private static func normalizedEffectiveTrigger(_ value: String, defaultPrefix: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        if defaultPrefix.isEmpty || trimmed.hasPrefix(defaultPrefix) {
            return trimmed
        }
        return defaultPrefix + trimmed
    }

    private static func storedPrefixValue(_ effectiveTrigger: String, defaultPrefix: String) -> String {
        guard !defaultPrefix.isEmpty, effectiveTrigger.hasPrefix(defaultPrefix) else {
            return effectiveTrigger
        }
        return String(effectiveTrigger.dropFirst(defaultPrefix.count))
    }

    private static func fingerprint(_ snippet: Snippet) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(snippet) else { return "unavailable" }
        return fingerprint(data)
    }

    private static func fingerprint(_ value: String) -> String {
        fingerprint(Data(value.utf8))
    }

    private static func fingerprint(_ data: Data) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in data {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(hash, radix: 16)
    }
}
