#if canImport(MetricKit) && canImport(StateReporting)
import Foundation
import MetricKit
import StateReporting

@MainActor
final class JanusMetricsService {
    private var runtime: AnyObject?
    private var lastConfiguredEnabled: Bool?

    func configure(enabled: Bool, expansionEnabled: Bool) {
        guard #available(macOS 27.0, *) else { return }

        guard enabled else {
            (runtime as? JanusMetricsRuntime)?.stop()
            runtime = nil
            if lastConfiguredEnabled != false {
                Task { await JanusMetricArchive.clear() }
            }
            lastConfiguredEnabled = false
            return
        }
        lastConfiguredEnabled = true

        if let runtime = runtime as? JanusMetricsRuntime {
            runtime.reportExpansionState(isEnabled: expansionEnabled)
            return
        }

        let runtime = JanusMetricsRuntime(expansionEnabled: expansionEnabled)
        self.runtime = runtime
        runtime.start()
    }
}

@available(macOS 27.0, *)
@MainActor
private final class JanusMetricsRuntime {
    private static let expansionDomain = "com.janusapp.expansion"

    private let manager: MetricManager
    private let stateReporter = StateReporter<Never, Never>.reporter(for: expansionDomain)
    private var metricTask: Task<Void, Never>?
    private var diagnosticTask: Task<Void, Never>?
    private var lastExpansionState: Bool?

    init(expansionEnabled: Bool) {
        manager = MetricManager(enabledStateReportingDomains: [StateReportingDomain(rawValue: Self.expansionDomain)])
        reportExpansionState(isEnabled: expansionEnabled)
    }

    func start() {
        metricTask = Task { [manager] in
            for await report in manager.metricReports {
                guard !Task.isCancelled else { return }
                await JanusMetricArchive.store(report, category: "metrics")
            }
        }
        diagnosticTask = Task { [manager] in
            for await report in manager.diagnosticReports {
                guard !Task.isCancelled else { return }
                await JanusMetricArchive.store(report, category: "diagnostics")
            }
        }
    }

    func reportExpansionState(isEnabled: Bool) {
        guard lastExpansionState != isEnabled else { return }
        lastExpansionState = isEnabled
        stateReporter.reportTransition(to: isEnabled ? "enabled" : "paused")
    }

    func stop() {
        stateReporter.reportTransition(to: nil)
        metricTask?.cancel()
        diagnosticTask?.cancel()
        metricTask = nil
        diagnosticTask = nil
    }
}

@available(macOS 27.0, *)
private enum JanusMetricArchive {
    private static let maximumFilesPerCategory = 5

    static func store<Value: Encodable & Sendable>(_ value: Value, category: String) async {
        await Task.detached(priority: .utility) {
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try encoder.encode(value)
                try write(data, category: category)
            } catch {
                NSLog("Janus could not archive a local system diagnostic report.")
            }
        }.value
    }

    static func clear() async {
        await Task.detached(priority: .utility) {
            let directory = diagnosticsDirectory
            guard FileManager.default.fileExists(atPath: directory.path) else { return }
            do {
                try FileManager.default.removeItem(at: directory)
            } catch {
                NSLog("Janus could not clear its local system diagnostic archive.")
            }
        }.value
    }

    private static func write(_ data: Data, category: String) throws {
        let directory = diagnosticsDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

        let fileURL = directory.appendingPathComponent("\(category)-\(UUID().uuidString).json")
        try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        try prune(category: category, in: directory)
    }

    private static func prune(category: String, in directory: URL) throws {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        let files = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        )
            .filter { $0.lastPathComponent.hasPrefix("\(category)-") && $0.pathExtension == "json" }
            .sorted {
                let left = try? $0.resourceValues(forKeys: keys).contentModificationDate
                let right = try? $1.resourceValues(forKeys: keys).contentModificationDate
                return (left ?? .distantPast) > (right ?? .distantPast)
            }

        for file in files.dropFirst(maximumFilesPerCategory) {
            try FileManager.default.removeItem(at: file)
        }
    }

    private static var diagnosticsDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Janus", isDirectory: true)
            .appendingPathComponent("Diagnostics", isDirectory: true)
    }
}
#else
@MainActor
final class JanusMetricsService {
    func configure(enabled: Bool, expansionEnabled: Bool) {}
}
#endif
