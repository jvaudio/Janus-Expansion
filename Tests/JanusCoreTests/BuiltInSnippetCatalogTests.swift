import Foundation
import Testing
@testable import JanusCore

struct BuiltInSnippetCatalogTests {
    @Test("installs all built-ins once and preserves deletion")
    func installsOnce() {
        var library = JanusLibrary()
        BuiltInSnippetCatalog.installIfNeeded(in: &library)

        #expect(library.snippets.compactMap(\.builtInKind).count == BuiltInSnippetKind.allCases.count)
        #expect(library.manifest.settings.installedBuiltInSnippetCatalogVersion == BuiltInSnippetCatalog.currentVersion)

        library.snippets.removeAll { $0.builtInKind == .tomorrow }
        BuiltInSnippetCatalog.installIfNeeded(in: &library)
        #expect(!library.snippets.contains { $0.builtInKind == .tomorrow })
    }

    @Test("uses a deterministic suffix for occupied triggers")
    func avoidsTriggerCollisions() {
        var library = JanusLibrary(snippets: [
            Snippet(
                title: "Existing Date",
                triggers: [SnippetTrigger(kind: .prefix, value: "date", usesDefaultPrefix: true)],
                markdown: "existing"
            )
        ])

        BuiltInSnippetCatalog.installIfNeeded(in: &library)
        let date = library.snippets.first { $0.builtInKind == .date }
        #expect(date?.triggers.first?.value == "date2")
    }

    @Test("refreshes only catalog snippet templates")
    func refreshesTemplates() {
        var library = JanusLibrary()
        BuiltInSnippetCatalog.installIfNeeded(in: &library)
        library.snippets.append(Snippet(
            title: "Personal",
            triggers: [SnippetTrigger(kind: .prefix, value: "personal", usesDefaultPrefix: true)],
            markdown: "{{date:yyyy}}"
        ))
        library.manifest.settings.builtInDateFormat = "MM/dd/yyyy"
        library.manifest.settings.builtInTimeFormat = "HH:mm"

        BuiltInSnippetCatalog.refreshTemplates(in: &library)

        #expect(library.snippets.first { $0.builtInKind == .tomorrow }?.markdown == "{{date+1:MM/dd/yyyy}}")
        #expect(library.snippets.first { $0.builtInKind == .time }?.markdown == "{{time:HH:mm}}")
        #expect(library.snippets.first { $0.title == "Personal" }?.markdown == "{{date:yyyy}}")
    }

    @Test("renders time alias and clamps calendar month offsets")
    func rendersTemporalBuiltIns() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let january31 = calendar.date(from: DateComponents(year: 2024, month: 1, day: 31, hour: 15, minute: 30))!
        let context = ExpansionContext(currentDate: january31, localeIdentifier: "en_US_POSIX")

        let nextMonth = Snippet(
            title: "Next Month",
            triggers: [SnippetTrigger(kind: .prefix, value: "nm")],
            markdown: "{{date+1month:yyyy-MM-dd}}"
        )
        let time = Snippet(
            title: "Time",
            triggers: [SnippetTrigger(kind: .prefix, value: "time")],
            markdown: "{{time:HH:mm}}"
        )

        #expect(ExpansionRenderer.render(snippet: nextMonth, context: context).text == "2024-02-29")
        #expect(ExpansionRenderer.render(snippet: time, context: context).text == "15:30")
    }

    @Test("renders every catalog snippet across month and year boundaries")
    func rendersCatalog() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let now = calendar.date(from: DateComponents(year: 2024, month: 1, day: 31, hour: 15, minute: 30))!
        let context = ExpansionContext(currentDate: now, localeIdentifier: "en_US_POSIX")
        var library = JanusLibrary()
        BuiltInSnippetCatalog.installIfNeeded(in: &library)
        let expected: [BuiltInSnippetKind: String] = [
            .date: "01-31-2024",
            .time: "3:30 PM",
            .tomorrow: "02-01-2024",
            .yesterday: "01-30-2024",
            .nextWeek: "02-07-2024",
            .lastWeek: "01-24-2024",
            .nextMonth: "02-29-2024",
            .lastMonth: "12-31-2023"
        ]

        for kind in BuiltInSnippetKind.allCases {
            let snippet = library.snippets.first { $0.builtInKind == kind }!
            #expect(ExpansionRenderer.render(snippet: snippet, context: context).text == expected[kind])
        }
    }

    @Test("calendar day offsets survive daylight-saving transitions")
    func daylightSavingDayOffset() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        let beforeDST = calendar.date(from: DateComponents(year: 2024, month: 3, day: 9, hour: 12))!
        let snippet = Snippet(
            title: "Tomorrow",
            triggers: [SnippetTrigger(kind: .prefix, value: "tomorrow")],
            markdown: "{{date+1:yyyy-MM-dd}}"
        )

        #expect(ExpansionRenderer.render(
            snippet: snippet,
            context: ExpansionContext(currentDate: beforeDST, localeIdentifier: "en_US_POSIX")
        ).text == "2024-03-10")
    }

    @Test("decodes settings and snippets written before built-ins")
    func decodesLegacyModels() throws {
        let settings = try JSONDecoder().decode(JanusSettings.self, from: Data("{}".utf8))
        #expect(settings.builtInDateFormat == BuiltInSnippetCatalog.defaultDateFormat)
        #expect(settings.installedBuiltInSnippetCatalogVersion == 0)

        let snippetData = try JSONEncoder().encode(Snippet(
            title: "Legacy",
            triggers: [SnippetTrigger(kind: .prefix, value: "legacy")],
            markdown: "text"
        ))
        let decoded = try JSONDecoder().decode(Snippet.self, from: snippetData)
        #expect(decoded.builtInKind == nil)
    }
}
