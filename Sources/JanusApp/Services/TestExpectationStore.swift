import Foundation
import JanusCore

/// Approved expectations for the Test Harness's suggested cases, kept on this Mac in
/// `Application Support/Janus/TestExpectations.json`. They're separate from the library and
/// from AI draft records, so they never sync.
@MainActor
final class TestExpectationStore: ObservableObject {
    static let shared = TestExpectationStore()

    private struct Stored: Codable {
        var expectations: [String: ApprovedTestExpectation] = [:]
        /// Model-proposed cases that were approved, so they stay listed.
        var approvedAICases: [String: [SuggestedTestCase]] = [:]
    }

    @Published private(set) var expectations: [String: ApprovedTestExpectation] = [:]
    @Published private(set) var approvedAICases: [UUID: [SuggestedTestCase]] = [:]
    /// Model-proposed cases from this session, not yet approved.
    @Published private(set) var proposedAICases: [UUID: [SuggestedTestCase]] = [:]
    @Published private(set) var suggestingSnippetIDs: Set<UUID> = []

    private let fileURL: URL

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Janus", isDirectory: true)
            .appendingPathComponent("TestExpectations.json")
        load()
    }

    func expectation(for snippetID: UUID, caseID: String) -> ApprovedTestExpectation? {
        expectations[key(snippetID, caseID)]
    }

    func approve(_ result: SuggestedTestResult, snippetID: UUID) {
        let approval = SuggestedTestCaseService.approval(for: result, snippetID: snippetID)
        expectations[key(snippetID, result.testCase.id)] = approval
        if result.testCase.intent == .aiSuggested {
            var cases = approvedAICases[snippetID] ?? []
            cases.removeAll { $0.id == result.testCase.id }
            cases.append(result.testCase)
            approvedAICases[snippetID] = cases
            proposedAICases[snippetID]?.removeAll { $0.id == result.testCase.id }
        }
        save()
    }

    func clearExpectation(snippetID: UUID, caseID: String) {
        expectations[key(snippetID, caseID)] = nil
        if let cases = approvedAICases[snippetID], let testCase = cases.first(where: { $0.id == caseID }) {
            approvedAICases[snippetID] = cases.filter { $0.id != caseID }
            proposedAICases[snippetID, default: []].append(testCase)
        }
        save()
    }

    /// Deterministic cases, then approved and proposed model cases.
    func cases(for snippet: Snippet, library: JanusLibrary, referenceDate: Date) -> [SuggestedTestCase] {
        var cases = SuggestedTestCaseService.suggestions(
            for: snippet,
            library: library,
            referenceDate: referenceDate,
            defaultPrefix: library.manifest.settings.defaultPrefix
        )
        for extra in (approvedAICases[snippet.id] ?? []) + (proposedAICases[snippet.id] ?? []) where !cases.contains(where: { $0.id == extra.id }) {
            cases.append(extra)
        }
        return cases
    }

    /// Asks the on-device model for extra inputs; they arrive needing an expectation.
    func requestAICases(for snippet: Snippet, library: JanusLibrary) {
        guard !suggestingSnippetIDs.contains(snippet.id),
              library.manifest.settings.onDeviceAI.writingCommandsEnabled,
              AppleFoundationModelMaintenanceService.availability().isAvailable
        else { return }
        let fields = ExpansionRenderer.formFields(snippet: snippet, library: library, defaultPrefix: library.manifest.settings.defaultPrefix)
        guard !fields.isEmpty else { return }
        suggestingSnippetIDs.insert(snippet.id)
        let title = snippet.title
        let snippetID = snippet.id
        Task { [weak self] in
            let proposals = await AppleFoundationModelMaintenanceService.suggestTestInputs(title: title, fields: fields)
            guard let self else { return }
            let validated = proposals.compactMap {
                SuggestedTestCaseService.aiSuggestedCase(name: $0.name, fieldID: $0.fieldID, value: $0.value, expectsRejection: $0.expectsRejection, fields: fields)
            }
            var existing = self.proposedAICases[snippetID] ?? []
            for testCase in validated where !existing.contains(where: { $0.id == testCase.id }) {
                existing.append(testCase)
            }
            self.proposedAICases[snippetID] = Array(existing.prefix(3))
            self.suggestingSnippetIDs.remove(snippetID)
        }
    }

    private func key(_ snippetID: UUID, _ caseID: String) -> String {
        "\(snippetID.uuidString)|\(caseID)"
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode(Stored.self, from: data)
        else { return }
        expectations = stored.expectations
        approvedAICases = Dictionary(uniqueKeysWithValues: stored.approvedAICases.compactMap { key, value in
            UUID(uuidString: key).map { ($0, value) }
        })
    }

    private func save() {
        let stored = Stored(
            expectations: expectations,
            approvedAICases: Dictionary(uniqueKeysWithValues: approvedAICases.map { ($0.key.uuidString, $0.value) })
        )
        do {
            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(stored).write(to: fileURL, options: [.atomic, .completeFileProtection])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            NSLog("Janus could not save test expectations: \(error.localizedDescription)")
        }
    }
}
