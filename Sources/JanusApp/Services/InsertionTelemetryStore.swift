import Foundation
import JanusCore

/// Recorded insertion results per app (C7), kept in Application Support on this Mac and never
/// synced. Expansion Diagnostics and Settings → Insertion build their suggestions from it.
@MainActor
final class InsertionTelemetryStore: ObservableObject {
    @Published private(set) var records: [InsertionTelemetryRecord] = []

    private let fileURL: URL
    private let writeQueue = DispatchQueue(label: "com.janusapp.insertion-telemetry", qos: .utility)

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Janus", isDirectory: true)
            .appendingPathComponent("insertion-telemetry.json")
        load()
    }

    func record(_ record: InsertionTelemetryRecord) {
        records = InsertionTelemetry.pruned(records + [record])
        save()
    }

    func clear() {
        records = []
        save()
    }

    func suggestions(settings: JanusSettings, now: Date = Date()) -> [InsertionFixSuggestion] {
        InsertionTelemetry.suggestions(
            records: records,
            settings: settings.insertion,
            prefersRichPaste: settings.richPasteEnabled,
            now: now
        )
    }

    func recentFailures(bundleIdentifier: String, method: AppInsertionMethod) -> [InsertionTelemetryRecord] {
        InsertionTelemetry.recentFailures(in: records, bundleIdentifier: bundleIdentifier, method: method)
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([InsertionTelemetryRecord].self, from: data)
        else {
            return
        }
        records = InsertionTelemetry.pruned(decoded)
    }

    private func save() {
        let url = fileURL
        let snapshot = records
        writeQueue.async {
            do {
                let directory = url.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: url, options: [.atomic])
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            } catch {
                // Telemetry is advisory; a failed write only loses suggestions.
            }
        }
    }
}
