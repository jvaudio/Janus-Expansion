import Foundation

public enum ExpansionDiagnosticKind: String, Codable, CaseIterable, Sendable {
    case permissionChanged
    case monitorStarted
    case monitorFailed
    case inputObserved
    case matcherMiss
    case matcherHit
    case appScopeMiss
    case trustDenied
    case actionDenied
    case pasteStarted
    case pasteCompleted
    case pasteboardRestored
    case actionCompleted
}

public enum ExpansionDiagnosticSeverity: String, Codable, CaseIterable, Sendable {
    case info
    case warning
    case error
}

public struct ExpansionDiagnosticEvent: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var kind: ExpansionDiagnosticKind
    public var severity: ExpansionDiagnosticSeverity
    public var message: String
    public var snippetID: UUID?
    public var snippetTitle: String?
    public var trigger: String?
    public var focusedApplication: FocusedApplication?
    public var occurredAt: Date

    public init(
        id: UUID = UUID(),
        kind: ExpansionDiagnosticKind,
        severity: ExpansionDiagnosticSeverity = .info,
        message: String,
        snippetID: UUID? = nil,
        snippetTitle: String? = nil,
        trigger: String? = nil,
        focusedApplication: FocusedApplication? = nil,
        occurredAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.severity = severity
        self.message = message
        self.snippetID = snippetID
        self.snippetTitle = snippetTitle
        self.trigger = trigger
        self.focusedApplication = focusedApplication
        self.occurredAt = occurredAt
    }
}

public struct ExpansionDiagnosticBuffer: Equatable, Sendable {
    public private(set) var events: [ExpansionDiagnosticEvent]
    public var capacity: Int

    public init(capacity: Int = 100, events: [ExpansionDiagnosticEvent] = []) {
        self.capacity = max(1, capacity)
        self.events = Array(events.suffix(self.capacity))
    }

    public mutating func append(_ event: ExpansionDiagnosticEvent) {
        events.append(event)
        if events.count > capacity {
            events.removeFirst(events.count - capacity)
        }
    }

    public mutating func clear() {
        events.removeAll()
    }
}

public struct ExpansionHealthSnapshot: Codable, Equatable, Sendable {
    public var isMonitoring: Bool
    public var monitorSource: String
    public var accessibilityTrusted: Bool
    public var inputMonitoringTrusted: Bool
    public var postEventTrusted: Bool
    public var lastStatus: String
    public var activeTriggerCount: Int
    public var conflictCount: Int
    public var reviewRequiredCount: Int
    public var recentEvents: [ExpansionDiagnosticEvent]
    public var recentActionLogs: [ActionExecutionLog]

    public init(
        isMonitoring: Bool = false,
        monitorSource: String = "None",
        accessibilityTrusted: Bool = false,
        inputMonitoringTrusted: Bool = false,
        postEventTrusted: Bool = false,
        lastStatus: String = "Expansion monitor is idle",
        activeTriggerCount: Int = 0,
        conflictCount: Int = 0,
        reviewRequiredCount: Int = 0,
        recentEvents: [ExpansionDiagnosticEvent] = [],
        recentActionLogs: [ActionExecutionLog] = []
    ) {
        self.isMonitoring = isMonitoring
        self.monitorSource = monitorSource
        self.accessibilityTrusted = accessibilityTrusted
        self.inputMonitoringTrusted = inputMonitoringTrusted
        self.postEventTrusted = postEventTrusted
        self.lastStatus = lastStatus
        self.activeTriggerCount = activeTriggerCount
        self.conflictCount = conflictCount
        self.reviewRequiredCount = reviewRequiredCount
        self.recentEvents = recentEvents
        self.recentActionLogs = recentActionLogs
    }
}
