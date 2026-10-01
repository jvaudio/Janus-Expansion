import AppKit
import Carbon.HIToolbox
import Combine
import Foundation
import JanusCore

// MARK: - Pinned favorites (C8)

extension JanusStore {
    var pinnedSnippets: [Snippet] {
        PinnedSnippetService.pinnedSnippets(in: library)
    }

    func isPinned(_ snippetID: UUID) -> Bool {
        library.manifest.settings.pinnedSnippetIDs.contains(snippetID)
    }

    func togglePinned(_ snippetID: UUID) {
        if let index = library.manifest.settings.pinnedSnippetIDs.firstIndex(of: snippetID) {
            library.manifest.settings.pinnedSnippetIDs.remove(at: index)
        } else {
            library.manifest.settings.pinnedSnippetIDs.append(snippetID)
        }
    }

    /// Pins or unpins several snippets at once, keeping the existing pin order.
    func setPinned(_ snippetIDs: Set<UUID>, pinned: Bool) {
        var ids = library.manifest.settings.pinnedSnippetIDs
        if pinned {
            let ordered = library.snippets.map(\.id).filter { snippetIDs.contains($0) && !ids.contains($0) }
            ids.append(contentsOf: ordered)
        } else {
            ids.removeAll(where: snippetIDs.contains)
        }
        guard ids != library.manifest.settings.pinnedSnippetIDs else { return }
        library.manifest.settings.pinnedSnippetIDs = ids
    }

    /// Registers ⌃1…⌃9 for the pinned snippets, in order, and keeps them registered as pins
    /// change. Also starts the other discovery services: the meaning index and the one-time
    /// default smart collections.
    func installPinnedHotKeys() {
        DiscoveryServices.shared(for: self).start()
    }

    /// ⌃`number`: inserts the pinned snippet into the frontmost app. Snippets that are not
    /// trusted, or are actions, open in Janus for review instead.
    func insertPinnedSnippet(number: Int) {
        guard let snippet = PinnedSnippetService.snippet(forShortcut: number, in: library) else { return }
        guard snippet.trust == .trusted, snippet.insertionMode != .action else {
            revealDiscoverySnippet(snippet.id)
            return
        }
        // The hot key fires while ⌃ is still down; a synthesized paste or typed text would pick
        // it up, so wait (briefly) for the modifiers to be released.
        let snippetID = snippet.id
        Task { @MainActor [weak self] in
            for _ in 0..<40 {
                let held = NSEvent.modifierFlags.intersection([.control, .option, .command, .shift])
                if held.isEmpty { break }
                try? await Task.sleep(for: .milliseconds(25))
            }
            // The snippet may have been edited, distrusted, or deleted during the wait.
            guard let self,
                  let snippet = self.library.snippets.first(where: { $0.id == snippetID }),
                  snippet.trust == .trusted,
                  snippet.insertionMode != .action
            else { return }
            self.expansionService.insertSnippet(
                snippet,
                prefersRichPaste: self.library.manifest.settings.richPasteEnabled,
                focusedApplication: nil
            )
            self.isExpansionFormPresented = self.expansionService.pendingFormRequest != nil
            if self.isExpansionFormPresented {
                self.activateDiscoveryWindow()
            }
        }
    }

    /// Shows a snippet in the library: All Snippets, with the snippet selected.
    fileprivate func revealDiscoverySnippet(_ snippetID: UUID) {
        guard library.snippets.contains(where: { $0.id == snippetID }) else { return }
        selectAllSnippets()
        selectSnippet(snippetID)
        activateDiscoveryWindow()
    }

    fileprivate var discoveryMainWindow: NSWindow? {
        NSApp.windows.first { $0.canBecomeMain && $0.title == "Janus" }
    }

    fileprivate func activateDiscoveryWindow() {
        NSApp.activate(ignoringOtherApps: true)
        guard let window = discoveryMainWindow else { return }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Choice groups (C6)

extension JanusStore {
    func choiceGroup(containing snippetID: UUID) -> ChoiceGroup? {
        library.manifest.choiceGroups.first { $0.memberIDs.contains(snippetID) }
    }

    /// Makes the snippet's trigger a choice group. Other snippets that already share the trigger
    /// join it; when a group for that trigger exists, the snippet joins that group instead.
    func createChoiceGroup(for snippetID: UUID) {
        guard let snippet = library.snippets.first(where: { $0.id == snippetID }),
              let trigger = ChoiceGroupService.groupTrigger(for: snippet, defaultPrefix: library.manifest.settings.defaultPrefix)
        else { return }
        if let existing = ChoiceGroupService.group(forTrigger: trigger, in: library) {
            ChoiceGroupService.addMember(snippetID, toGroup: existing.id, in: &library)
            return
        }
        guard let group = ChoiceGroupService.makeGroup(for: snippet, in: library) else { return }
        var next = library
        for index in next.manifest.choiceGroups.indices {
            next.manifest.choiceGroups[index].memberIDs.removeAll(where: group.memberIDs.contains)
        }
        next.manifest.choiceGroups.removeAll { $0.memberIDs.isEmpty }
        next.manifest.choiceGroups.append(group)
        library = next
    }

    func addChoice(_ snippetID: UUID, toGroup groupID: UUID) {
        ChoiceGroupService.addMember(snippetID, toGroup: groupID, in: &library)
    }

    func removeChoice(_ snippetID: UUID, fromGroup groupID: UUID) {
        ChoiceGroupService.removeMember(snippetID, fromGroup: groupID, in: &library)
    }

    func moveChoice(_ snippetID: UUID, by offset: Int, inGroup groupID: UUID) {
        ChoiceGroupService.moveMember(snippetID, by: offset, inGroup: groupID, in: &library)
    }

    func setChoiceGroupRanking(_ ranking: ChoiceGroupRanking, for groupID: UUID) {
        guard let index = library.manifest.choiceGroups.firstIndex(where: { $0.id == groupID }),
              library.manifest.choiceGroups[index].ranking != ranking
        else { return }
        library.manifest.choiceGroups[index].ranking = ranking
    }

    /// Dissolves the group. Its snippets keep their triggers, so Library Health flags them again.
    func deleteChoiceGroup(_ groupID: UUID) {
        library.manifest.choiceGroups.removeAll { $0.id == groupID }
    }

    /// When `match` is a choice-group trigger, opens Quick Insert as the group's picker and
    /// returns true so the expansion service removes the typed trigger instead of expanding.
    /// Needs at least two trusted choices allowed in the focused app; otherwise the snippet
    /// expands as usual.
    func presentChoiceGroupIfNeeded(for match: MatchResult, focusedApplication: FocusedApplication?) -> Bool {
        // `matchedText` is the trigger as typed; with Ignore or Propagate case it can differ in
        // case from the group trigger, so the lookup compares case-insensitively then.
        guard let group = ChoiceGroupService.group(forMatched: match.trigger, typed: match.matchedText, in: library),
              ChoiceGroupService.ranked(group, in: library, focusedApplication: focusedApplication).count >= 2,
              // The picker lives in the main window; without one, the snippet expands as usual.
              discoveryMainWindow != nil
        else { return false }

        let groupID = group.id
        // The expansion service deletes the typed trigger in the original app first; Janus comes
        // forward only after those keystrokes have landed.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.openChoicePicker(groupID: groupID, focusedApplication: focusedApplication)
        }
        return true
    }

    private func openChoicePicker(groupID: UUID, focusedApplication: FocusedApplication?) {
        guard let group = library.manifest.choiceGroups.first(where: { $0.id == groupID }) else { return }
        let settings = library.manifest.settings
        quickInsertSearch = Self.choiceGroupBareTrigger(group.trigger, defaultPrefix: settings.defaultPrefix)
        quickInsertContext = RecommendationContext(
            focusedApplication: focusedApplication,
            clipboardText: settings.clipboardRecommendationsEnabled ? NSPasteboard.general.string(forType: .string) : nil
        )
        quickInsertChoiceGroupID = groupID
        isQuickInsertPresented = true
        activateDiscoveryWindow()
    }

    /// ":sig" → "sig" with the default prefix ":".
    static func choiceGroupBareTrigger(_ trigger: String, defaultPrefix: String) -> String {
        guard !defaultPrefix.isEmpty, trigger.hasPrefix(defaultPrefix), trigger.count > defaultPrefix.count else { return trigger }
        return String(trigger.dropFirst(defaultPrefix.count))
    }
}

// MARK: - Smart collections (C8)

extension JanusStore {
    /// Adds `collection`, or replaces the one with the same ID.
    func saveSmartCollection(_ collection: SmartCollection) {
        if let index = library.manifest.smartCollections.firstIndex(where: { $0.id == collection.id }) {
            library.manifest.smartCollections[index] = collection
        } else {
            library.manifest.smartCollections.append(collection)
        }
    }

    func deleteSmartCollection(_ collectionID: UUID) {
        if selectedSmartCollectionID == collectionID {
            selectAllSnippets()
        }
        library.manifest.smartCollections.removeAll { $0.id == collectionID }
    }

    /// Adds the default smart collections once, on the first launch of this version, and only
    /// into a library that has none yet (a synced library may already carry them).
    func seedDefaultSmartCollectionsIfNeeded() {
        let key = "janus.smartCollections.defaultsSeeded"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard library.manifest.smartCollections.isEmpty else { return }
        SmartCollectionDefaults.seed(into: &library)
    }
}

// MARK: - Background services

/// Stored state for the discovery features (pinned hot keys, the meaning index), kept out of
/// `JanusStore` itself.
@MainActor
final class DiscoveryServices {
    private static var instances: [ObjectIdentifier: DiscoveryServices] = [:]

    static func shared(for store: JanusStore) -> DiscoveryServices {
        let key = ObjectIdentifier(store)
        if let existing = instances[key] {
            return existing
        }
        let services = DiscoveryServices(store: store)
        instances[key] = services
        return services
    }

    private weak var store: JanusStore?
    private var pinObservation: AnyCancellable?
    private var registeredPins: [UUID] = []

    private init(store: JanusStore) {
        self.store = store
    }

    private static let digitKeyCodes = [
        kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
        kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9
    ]

    func start() {
        guard pinObservation == nil, let store else { return }
        pinObservation = store.$library
            .map { library -> [UUID] in
                // Turned off in Settings → Insertion: no pins means no ⌃-number hot keys.
                guard library.manifest.settings.insertion.pinnedShortcutsEnabled else { return [] }
                return PinnedSnippetService.pinnedSnippets(in: library)
                    .prefix(PinnedSnippetService.maximumShortcuts)
                    .map(\.id)
            }
            .removeDuplicates()
            .sink { [weak self] ids in
                self?.registerPins(ids)
            }

        store.semanticIndex.start()
        DispatchQueue.main.async { [weak store] in
            store?.seedDefaultSmartCollectionsIfNeeded()
        }
    }

    private func registerPins(_ ids: [UUID]) {
        guard ids != registeredPins else { return }
        registeredPins = ids
        let hotKeys = GlobalHotKeyService.shared
        hotKeys.unregisterAll(prefix: "pinned.")
        for number in ids.indices.map({ $0 + 1 }) {
            hotKeys.register("pinned.\(number)", shortcut: .control(Self.digitKeyCodes[number - 1])) { [weak store] in
                store?.insertPinnedSnippet(number: number)
            }
        }
    }
}
