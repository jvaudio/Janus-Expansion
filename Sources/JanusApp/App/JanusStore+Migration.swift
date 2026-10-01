import AppKit
import Foundation
import JanusCore
import UniformTypeIdentifiers

/// Import & Migrate (C1, A9) for TextExpander, Typinator, aText, Alfred, Raycast, and CSV.
/// Espanso keeps its own importer. Reading a file only builds a report; `commitMigration`
/// adds the snippets.
extension JanusStore {
    /// Asks for an export file for `source`.
    func chooseMigrationFile(for source: MigrationSource) -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Import from \(source.label)"
        panel.message = "Choose a \(source.label) export. Janus reads it as data — scripts never run during import."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = source.fileExtensions.compactMap { UTType(filenameExtension: $0) } + [.commaSeparatedText, .tabSeparatedText, .json, .propertyList, .zip]
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    func migrationReport(for source: MigrationSource, at url: URL) throws -> MigrationReport {
        try MigrationImporter.report(source: source, contentsOf: url, defaultPrefix: library.manifest.settings.defaultPrefix)
    }

    /// Adds the report's snippets, plus any accepted conversions, and selects them.
    @discardableResult
    func commitMigration(_ report: MigrationReport, conversions: [UUID: String]) -> Int {
        var copy = library
        let imported = MigrationCommitService.commit(report, conversions: conversions, into: &copy)
        guard !imported.isEmpty else { return 0 }
        library = copy

        selectedFolderID = nil
        selectedTagID = nil
        selectedPackageID = nil
        selectedChannelID = nil
        selectedSmartCollectionID = nil
        if let first = imported.first {
            selectSnippet(first)
            selectedSnippetIDs = Set(imported)
        }
        importWarnings = report.warnings
        packageImportStatus = "Imported \(imported.count) snippets from \(report.source.label)"
        isImportSheetPresented = false
        expansionService.reconfigure()
        return imported.count
    }

    /// Whether the on-device model may suggest conversions.
    var canSuggestMigrationConversionsWithAI: Bool {
        library.manifest.settings.onDeviceAI.writingCommandsEnabled
            && AppleFoundationModelMaintenanceService.availability().isAvailable
    }

    /// A suggested conversion for an unsupported item: fixed mappings first, then the
    /// on-device model when allowed, else the unsupported parts removed. It arrives disabled
    /// and review-required when committed.
    func suggestMigrationConversion(for item: MigrationItem, source: MigrationSource) async -> (template: String, usedAI: Bool) {
        if let deterministic = MigrationConversionService.deterministicConversion(for: item) {
            return (deterministic, false)
        }
        if canSuggestMigrationConversionsWithAI,
           let proposal = await AppleFoundationModelMaintenanceService.suggestConversion(
               original: item.originalText,
               converted: item.snippet.markdown,
               unsupported: item.unsupportedFragments,
               sourceApp: source.label
           ),
           let validated = MigrationConversionService.validatedAIConversion(proposal, for: item) {
            return (validated, true)
        }
        return (MigrationConversionService.removalConversion(for: item), false)
    }
}
