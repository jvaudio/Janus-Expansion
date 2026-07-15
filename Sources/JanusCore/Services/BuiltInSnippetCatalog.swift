import Foundation

public enum BuiltInSnippetCatalog {
    public static let currentVersion = 1
    public static let defaultDateFormat = "MM-dd-yyyy"
    public static let defaultTimeFormat = "h:mm a"

    public static let dateFormatPresets = ["MM-dd-yyyy", "MM/dd/yyyy", "yyyy-MM-dd", "MMM d, yyyy", "MMMM d, yyyy"]
    public static let timeFormatPresets = ["h:mm a", "hh:mm a", "HH:mm", "HH:mm:ss"]

    public static func stableID(for kind: BuiltInSnippetKind) -> UUID {
        let suffix: Int
        switch kind {
        case .date: suffix = 1
        case .time: suffix = 2
        case .tomorrow: suffix = 3
        case .yesterday: suffix = 4
        case .nextWeek: suffix = 5
        case .lastWeek: suffix = 6
        case .nextMonth: suffix = 7
        case .lastMonth: suffix = 8
        }
        return UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", 500 + suffix))!
    }

    public static func title(for kind: BuiltInSnippetKind) -> String {
        switch kind {
        case .date: return "Date"
        case .time: return "Time"
        case .tomorrow: return "Tomorrow"
        case .yesterday: return "Yesterday"
        case .nextWeek: return "Next Week"
        case .lastWeek: return "Last Week"
        case .nextMonth: return "Next Month"
        case .lastMonth: return "Last Month"
        }
    }

    public static func defaultTrigger(for kind: BuiltInSnippetKind) -> String {
        switch kind {
        case .date: return "date"
        case .time: return "time"
        case .tomorrow: return "tomorrow"
        case .yesterday: return "yesterday"
        case .nextWeek: return "nextweek"
        case .lastWeek: return "lastweek"
        case .nextMonth: return "nextmonth"
        case .lastMonth: return "lastmonth"
        }
    }

    public static func template(for kind: BuiltInSnippetKind, settings: JanusSettings) -> String {
        switch kind {
        case .date: return "{{date:\(settings.builtInDateFormat)}}"
        case .time: return "{{time:\(settings.builtInTimeFormat)}}"
        case .tomorrow: return "{{date+1:\(settings.builtInDateFormat)}}"
        case .yesterday: return "{{date-1:\(settings.builtInDateFormat)}}"
        case .nextWeek: return "{{date+7:\(settings.builtInDateFormat)}}"
        case .lastWeek: return "{{date-7:\(settings.builtInDateFormat)}}"
        case .nextMonth: return "{{date+1month:\(settings.builtInDateFormat)}}"
        case .lastMonth: return "{{date-1month:\(settings.builtInDateFormat)}}"
        }
    }

    public static func installIfNeeded(in library: inout JanusLibrary) {
        guard library.manifest.settings.installedBuiltInSnippetCatalogVersion < currentVersion else { return }

        var occupied = Set(library.snippets.flatMap(\.triggers).map {
            CompiledSnippetMatcher.effectiveTrigger($0, defaultPrefix: library.manifest.settings.defaultPrefix)
        })

        for kind in BuiltInSnippetKind.allCases where !library.snippets.contains(where: { $0.id == stableID(for: kind) || $0.builtInKind == kind }) {
            let trigger = uniqueTrigger(base: defaultTrigger(for: kind), occupied: &occupied, defaultPrefix: library.manifest.settings.defaultPrefix)
            library.snippets.append(Snippet(
                id: stableID(for: kind),
                title: title(for: kind),
                folderID: SnippetFolder.defaults.last?.id,
                triggers: [SnippetTrigger(kind: .prefix, value: trigger, usesDefaultPrefix: true)],
                markdown: template(for: kind, settings: library.manifest.settings),
                builtInKind: kind
            ))
        }
        library.manifest.settings.installedBuiltInSnippetCatalogVersion = currentVersion
    }

    public static func refreshTemplates(in library: inout JanusLibrary) {
        for index in library.snippets.indices {
            guard let kind = library.snippets[index].builtInKind else { continue }
            library.snippets[index].markdown = template(for: kind, settings: library.manifest.settings)
            library.snippets[index].updatedAt = Date()
        }
    }

    private static func uniqueTrigger(base: String, occupied: inout Set<String>, defaultPrefix: String) -> String {
        var candidate = base
        var suffix = 2
        while occupied.contains(defaultPrefix + candidate) {
            candidate = base + String(suffix)
            suffix += 1
        }
        occupied.insert(defaultPrefix + candidate)
        return candidate
    }
}
