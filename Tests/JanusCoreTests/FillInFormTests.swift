import Foundation
import Testing
@testable import JanusCore

@Suite("Fill-in form values, profiles, and sessions")
struct FillInFormTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    /// Wednesday, September 30, 2026, 10:00 in New York.
    private var wednesday: Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: 30, hour: 10))!
    }

    private let recipient = FormFieldDefinition(id: "name", label: "Recipient", kind: .singleLine, isRequired: true, defaultValue: "profile.name")
    private let topic = FormFieldDefinition(id: "topic", label: "Topic", kind: .singleLine, isRequired: true)

    @Test("precedence is typed, captured, profile, remembered, then the field default")
    func precedence() {
        let field = FormFieldDefinition(id: "project", label: "Project", kind: .singleLine, defaultValue: "Launch")
        var inputs = FormValueInputs(
            typed: ["project": "Typed"],
            captured: ["project": "Captured"],
            profileVariables: ["project": "From profile"],
            remembered: ["project": "Remembered"],
            referenceDate: wednesday
        )

        #expect(FormValueResolver.resolve(field, inputs: inputs, calendar: calendar) == ResolvedFormValue(value: "Typed", layer: .typed))
        inputs.typed = [:]
        #expect(FormValueResolver.resolve(field, inputs: inputs, calendar: calendar)?.layer == .captured)
        #expect(FormValueResolver.resolve(field, inputs: inputs, calendar: calendar)?.source == .captured)
        inputs.captured = [:]
        #expect(FormValueResolver.resolve(field, inputs: inputs, calendar: calendar) == ResolvedFormValue(value: "From profile", layer: .profile))
        inputs.profileVariables = [:]
        #expect(FormValueResolver.resolve(field, inputs: inputs, calendar: calendar) == ResolvedFormValue(value: "Remembered", layer: .remembered))
        inputs.remembered = [:]
        #expect(FormValueResolver.resolve(field, inputs: inputs, calendar: calendar) == ResolvedFormValue(value: "Launch", layer: .fieldDefault))
    }

    @Test("a cleared field stays cleared instead of snapping back to the profile")
    func typedEmptyWins() {
        let inputs = FormValueInputs(typed: ["name": ""], profileVariables: ["name": "Priya Shah"], referenceDate: wednesday)
        #expect(FormValueResolver.resolve(recipient, inputs: inputs, calendar: calendar) == ResolvedFormValue(value: "", layer: .typed))
    }

    @Test("session values rank below captures and above the profile, and skip sensitive fields")
    func sessionLayer() {
        var inputs = FormValueInputs(session: ["name": "Priya"], profileVariables: ["name": "Priya Shah"], referenceDate: wednesday)
        let resolved = FormValueResolver.resolve(recipient, inputs: inputs, calendar: calendar)
        #expect(resolved?.layer == .session)
        #expect(resolved?.source == .typed)

        inputs.captured = ["name": "Diego"]
        #expect(FormValueResolver.resolve(recipient, inputs: inputs, calendar: calendar)?.layer == .captured)

        let secret = FormFieldDefinition(id: "pin", label: "PIN", kind: .singleLine, isSensitive: true)
        #expect(FormValueResolver.resolve(secret, inputs: FormValueInputs(session: ["pin": "1234"]), calendar: calendar) == nil)
    }

    @Test("fields match profile variables by default or by id")
    func profileMatching() {
        let variables = ["name": "Priya Shah", "Org": "Acme Corporation"]
        let org = FormFieldDefinition(id: "org", label: "Organization", kind: .singleLine)
        let other = FormFieldDefinition(id: "topic", label: "Topic", kind: .singleLine)

        #expect(FormValueResolver.profileKey(for: recipient, profileVariables: variables) == "name")
        #expect(FormValueResolver.profileKey(for: org, profileVariables: variables) == "Org")
        #expect(FormValueResolver.profileKey(for: other, profileVariables: variables) == nil)
        #expect(FormValueResolver.resolve(org, inputs: FormValueInputs(profileVariables: variables), calendar: calendar)?.value == "Acme Corporation")
        #expect(FormValueResolver.isProfileBacked(recipient, profileVariables: [:]))
    }

    @Test("defaults resolve dates, checkboxes, sections, and dropdown options")
    func defaults() {
        let due = FormFieldDefinition(id: "due", label: "Due", kind: .date, defaultValue: "+3bd", format: "MMM d")
        let plain = FormFieldDefinition(id: "when", label: "When", kind: .date)
        let check = FormFieldDefinition(id: "cc", label: "CC", kind: .checkbox, defaultValue: "on")
        let section = FormFieldDefinition(id: "attach", label: "Attachment", kind: .optionalSection)
        let choice = FormFieldDefinition(id: "kind", label: "Kind", kind: .dropdown, options: ["Kickoff", "Review"], defaultValue: "review")
        let badChoice = FormFieldDefinition(id: "kind", label: "Kind", kind: .dropdown, options: ["Kickoff", "Review"], defaultValue: "Retro")

        #expect(FormValueResolver.defaultValue(for: due, referenceDate: wednesday, calendar: calendar) == "2026-10-05")
        #expect(FormValueResolver.defaultValue(for: plain, referenceDate: wednesday, calendar: calendar) == "2026-09-30")
        #expect(FormValueResolver.defaultValue(for: check, referenceDate: wednesday, calendar: calendar) == "true")
        #expect(FormValueResolver.defaultValue(for: section, referenceDate: wednesday, calendar: calendar) == "false")
        #expect(FormValueResolver.defaultValue(for: choice, referenceDate: wednesday, calendar: calendar) == "Review")
        #expect(FormValueResolver.defaultValue(for: badChoice, referenceDate: wednesday, calendar: calendar) == nil)
        #expect(FormValueResolver.defaultValue(for: recipient, referenceDate: wednesday, calendar: calendar) == nil)
    }

    @Test("remembered values skip sensitive and profile-backed fields")
    func remembering() {
        let secret = FormFieldDefinition(id: "account", label: "Account", kind: .singleLine, isSensitive: true)
        let kind = FormFieldDefinition(id: "kind", label: "Meeting type", kind: .dropdown, options: ["Kickoff", "Review"])
        let due = FormFieldDefinition(id: "due", label: "Due", kind: .date)

        #expect(FormValueResolver.isRememberable(topic, profileVariables: [:]))
        #expect(FormValueResolver.isRememberable(kind, profileVariables: [:]))
        #expect(!FormValueResolver.isRememberable(secret, profileVariables: [:]))
        #expect(!FormValueResolver.isRememberable(recipient, profileVariables: [:]))
        #expect(!FormValueResolver.isRememberable(due, profileVariables: [:]))
        #expect(FormValueResolver.resolve(recipient, inputs: FormValueInputs(remembered: ["name": "Old"]), calendar: calendar) == nil)

        #expect(FormCopy.rememberSummary([recipient, topic, kind], profileVariables: ["name": "Priya Shah"])
            == "Topic and meeting type. Recipient always comes from the profile.")
        #expect(FormCopy.rememberSummary([topic, secret], profileVariables: [:])
            == "Topic. Account is sensitive and never remembered.")
        #expect(FormCopy.sessionSummary([recipient, topic, kind, secret], minutes: 10)
            == "The next snippet you insert in 10 min reuses Recipient and Topic.")
        #expect(FormCopy.list(["Topic", "URL", "Meeting type"], lowercasingFollowing: true) == "Topic, URL, and meeting type")
    }

    @Test("conditional fields count only while their section is on")
    func conditionalFields() {
        let section = FormFieldDefinition(id: "attach", label: "Attachment reminder", kind: .optionalSection)
        let attachment = FormFieldDefinition(id: "attachment", label: "Attachment name", kind: .singleLine, isRequired: true, parentSectionID: "attach")
        let fields = [topic, section, attachment]

        #expect(FormSubmission.missingRequiredFieldIDs(fields, values: ["topic": "Q4", "attach": "false"]).isEmpty)
        #expect(FormSubmission.missingRequiredFieldIDs(fields, values: ["topic": "Q4", "attach": "true"]) == ["attachment"])
        #expect(FormSubmission.missingRequiredFieldIDs(fields, values: ["topic": " ", "attach": "true", "attachment": "deck.pdf"]) == ["topic"])

        let submitted = FormSubmission.values(fields, resolved: ["topic": "Q4", "attach": "false", "attachment": "x"], profileVariables: ["name": "Priya"])
        #expect(submitted == ["topic": "Q4", "attach": "false", "profile.name": "Priya"])
    }

    @Test("submitted values render every field, section, and profile token")
    func submissionRenders() {
        let markdown = "Hi {{field:name|label=Recipient|required|default=profile.name}}, re {{field:topic|required}} on {{date:due|+3bd|MMM d}}.{{#optional attach|label=Attachment reminder}} See {{field:attachment|required}}.{{/optional}}{{check:cal|label=Calendar link|on= Cal}} — {{profile.name}}"
        let snippet = Snippet(title: "Follow-up", triggers: [SnippetTrigger(kind: .prefix, value: "mfu", usesDefaultPrefix: true)], markdown: markdown)
        let fields = ExpansionRenderer.formFields(snippet: snippet)
        let profile = ["name": "Priya Shah"]
        let resolved = FormValueResolver.resolveAll(fields, inputs: FormValueInputs(typed: ["topic": "Q4 plan"], profileVariables: profile, referenceDate: wednesday), calendar: calendar)
        let values = FormSubmission.values(fields, resolved: resolved.mapValues(\.value), profileVariables: profile)
        let rendered = ExpansionRenderer.render(snippet: snippet, context: ExpansionContext(currentDate: wednesday, localeIdentifier: "en_US", mockedValues: values))

        #expect(rendered.requiredFormIDs.isEmpty)
        #expect(rendered.validationErrors.isEmpty)
        #expect(rendered.text == "Hi Priya Shah, re Q4 plan on Oct 5. — Priya Shah")
    }

    @Test("the initial profile follows the target app, then the default")
    func initialProfile() {
        let acme = JanusProfile(name: "Acme Corp", colorHex: "#0A84FF", suggestInBundleIDs: ["com.apple.mail"])
        let personal = JanusProfile(name: "Personal", colorHex: "#BF5AF2", isDefault: true)
        let profiles = [personal, acme]

        #expect(ProfileSelection.initialProfile(profiles, bundleIdentifier: "com.apple.Mail")?.id == acme.id)
        #expect(ProfileSelection.initialProfile(profiles, bundleIdentifier: "com.apple.Notes")?.id == personal.id)
        #expect(ProfileSelection.initialProfile([], bundleIdentifier: nil) == nil)
        #expect(ProfileSelection.normalizedDefaults([personal, JanusProfile(name: "Other", colorHex: "#FF9F0A", isDefault: true)]).filter(\.isDefault).count == 1)
        #expect(ProfileSelection.normalizedDefaults([acme]).first?.isDefault == true)
        #expect(ProfileSelection.uniqueName("Personal", existing: ["Personal", "Personal 2"]) == "Personal 3")
    }

    @Test("usage counts the current calendar month")
    func usage() {
        let id = UUID()
        let records = [
            ProfileUsageRecord(profileID: id, date: wednesday),
            ProfileUsageRecord(profileID: id, date: calendar.date(byAdding: .day, value: -1, to: wednesday)!),
            ProfileUsageRecord(profileID: id, date: calendar.date(byAdding: .month, value: -1, to: wednesday)!),
            ProfileUsageRecord(profileID: id, date: calendar.date(byAdding: .month, value: -3, to: wednesday)!),
            ProfileUsageRecord(profileID: UUID(), date: wednesday)
        ]

        #expect(ProfileUsage.monthlyCount(records, profileID: id, now: wednesday, calendar: calendar) == 2)
        #expect(ProfileUsage.pruned(records, now: wednesday, calendar: calendar).count == 4)
    }

    @Test("sessions expire and restart their clock when extended")
    func sessions() {
        let session = InvocationSession(values: ["topic": "Q4"], expiresAt: wednesday.addingTimeInterval(60))
        #expect(session.activeValues(at: wednesday) == ["topic": "Q4"])
        #expect(session.activeValues(at: wednesday.addingTimeInterval(120)).isEmpty)

        let extended = session.extended(with: ["name": "Priya"], minutes: 10, at: wednesday)
        #expect(extended.values == ["topic": "Q4", "name": "Priya"])
        #expect(extended.expiresAt == wednesday.addingTimeInterval(600))

        let restarted = session.extended(with: ["name": "Diego"], minutes: 5, at: wednesday.addingTimeInterval(3_600))
        #expect(restarted.values == ["name": "Diego"])
    }

    @Test("private values never leave through sync, and local private values survive a merge")
    func profileSync() throws {
        let id = UUID()
        let local = JanusProfile(id: id, name: "Acme", colorHex: "#0A84FF", variables: [
            ProfileVariable(key: "name", value: "Priya Shah"),
            ProfileVariable(key: "phone", value: "+1 555", isPrivate: true)
        ], isDefault: true)

        let mirror = ProfileSync.mirror([local])
        #expect(mirror[0].variables.map(\.key) == ["name"])

        var remote = mirror[0]
        remote.variables = [
            ProfileVariable(key: "name", value: "Priya S."),
            ProfileVariable(key: "phone", value: "leaked", isPrivate: true)
        ]
        let other = JanusProfile(name: "Northwind", colorHex: "#30B0C7", variables: [ProfileVariable(key: "pin", value: "9", isPrivate: true)], isDefault: true)
        let merged = ProfileSync.merge(local: [local], incoming: [remote, other])

        #expect(merged.count == 2)
        #expect(merged[0].variableValues == ["name": "Priya S.", "phone": "+1 555"])
        #expect(merged[1].variables.isEmpty)
        #expect(merged.filter(\.isDefault).count == 1)

        var manifest = LibraryManifest()
        manifest.profiles = [local]
        let decoded = try JSONDecoder().decode(LibraryManifest.self, from: JSONEncoder().encode(manifest))
        #expect(decoded.profiles.first?.variables.contains(where: \.isPrivate) == false)
        let legacy = try JSONDecoder().decode(LibraryManifest.self, from: Data(#"{"schemaVersion":3}"#.utf8))
        #expect(legacy.profiles.isEmpty)

        var localLibrary = JanusLibrary()
        localLibrary.manifest.profiles = mirror
        var remoteLibrary = JanusLibrary()
        remoteLibrary.manifest.profiles = [remote, other]
        let synced = LibraryTrustSanitizer.merge(local: localLibrary, remote: remoteLibrary, remoteURL: "https://example.com/janus.git")
        #expect(synced.manifest.profiles.map(\.id) == [id, other.id])
        #expect(synced.manifest.profiles.allSatisfy { !$0.variables.contains(where: \.isPrivate) })
    }
}

@Suite("Fill from Selection")
struct SelectionExtractionTests {
    private let selection = "Hi — we’re moving the Q4 launch plan review to Friday, Oct 2 — can you confirm? Ticket JAN-4821, budget $4,800."

    private var topic: FormFieldDefinition { FormFieldDefinition(id: "topic", label: "Topic", kind: .singleLine, isRequired: true) }
    private var due: FormFieldDefinition { FormFieldDefinition(id: "due", label: "Next sync", kind: .date) }

    @Test("dates, IDs, amounts, and options are copied verbatim from the selection")
    func deterministic() {
        let fields = [
            topic,
            due,
            FormFieldDefinition(id: "ticket", label: "Ticket", kind: .singleLine),
            FormFieldDefinition(id: "budget", label: "Budget", kind: .singleLine),
            FormFieldDefinition(id: "kind", label: "Meeting type", kind: .dropdown, options: ["Kickoff", "Review", "Check-in"])
        ]
        let result = SelectionValueExtractor.extract(selection: selection, fields: fields)

        #expect(result.proposals["due"]?.evidence.contains("Oct 2") == true)
        #expect(result.proposals["due"]?.value.hasSuffix("-10-02") == true)
        #expect(result.proposals["ticket"]?.value == "JAN-4821")
        #expect(result.proposals["budget"]?.value == "$4,800")
        #expect(result.proposals["kind"]?.value == "Review")
        #expect(result.proposals["kind"]?.evidence == "review")
        #expect(result.proposals["topic"] == nil)

        for candidate in result.proposals.values {
            #expect((selection as NSString).substring(with: candidate.evidenceSpan.range) == candidate.evidence)
        }
    }

    @Test("ambiguous dates are offered as choices instead of filled")
    func ambiguousDates() {
        let text = "Either Monday, Oct 5 or Tuesday, Oct 6 works for the review."
        let result = SelectionValueExtractor.extract(selection: text, fields: [due])

        #expect(result.proposals["due"] == nil)
        #expect(result.choices["due"]?.count == 2)

        let twoFields = SelectionValueExtractor.extract(selection: "Ship on Oct 5.", fields: [due, FormFieldDefinition(id: "start", label: "Start", kind: .date)])
        #expect(twoFields.proposals.isEmpty)
        #expect(twoFields.choices["due"]?.count == 1)
    }

    @Test("a field's own pattern finds its value; unusable patterns are ignored")
    func fieldPatterns() {
        let order = FormFieldDefinition(id: "code", label: "Code", kind: .singleLine, pattern: "[A-Z]{3}-\\d{4}")
        let greedy = FormFieldDefinition(id: "note", label: "Note", kind: .singleLine, pattern: ".*")
        let result = SelectionValueExtractor.extract(selection: selection, fields: [order, greedy])

        #expect(result.proposals["code"]?.value == "JAN-4821")
        #expect(result.proposals["note"] == nil)
        #expect(result.choices["note"] == nil)
    }

    @Test("model proposals need verbatim evidence and can't invent numbers")
    func modelValidation() {
        let name = FormFieldDefinition(id: "name", label: "Recipient", kind: .singleLine)
        let ticket = FormFieldDefinition(id: "ticket", label: "Ticket", kind: .singleLine)
        let kind = FormFieldDefinition(id: "kind", label: "Meeting type", kind: .dropdown, options: ["Kickoff", "Review"])
        let fields = [topic, name, ticket, kind]
        let accepted = SelectionValueExtractor.validateModelProposals([
            ModelFieldProposal(fieldID: "topic", value: "Q4 launch plan", evidence: "the Q4 launch plan review"),
            ModelFieldProposal(fieldID: "name", value: "Priya", evidence: "Hi Priya"),
            ModelFieldProposal(fieldID: "ticket", value: "JAN-4821", evidence: "Ticket JAN-4821"),
            ModelFieldProposal(fieldID: "kind", value: "review", evidence: "plan review"),
            ModelFieldProposal(fieldID: "unknown", value: "x", evidence: "Hi")
        ], selection: selection, fields: fields)

        #expect(accepted["topic"]?.value == "Q4 launch plan")
        #expect((selection as NSString).substring(with: accepted["topic"]!.highlightSpan.range) == "Q4 launch plan")
        #expect(accepted["name"] == nil, "evidence isn't in the selection")
        #expect(accepted["ticket"] == nil, "IDs are deterministic only")
        #expect(accepted["kind"]?.value == "Review")
        #expect(accepted["unknown"] == nil)

        let invented = SelectionValueExtractor.validateModelProposals([
            ModelFieldProposal(fieldID: "topic", value: "Q5 launch plan", evidence: "the Q4 launch plan review"),
            ModelFieldProposal(fieldID: "name", value: "Priya Shah", evidence: "Hi")
        ], selection: selection, fields: fields)
        #expect(invented.isEmpty)
    }

    @Test("the banner quote highlights evidence and trims long selections")
    func excerpt() {
        let text = "Thanks for the notes yesterday. After a long discussion with the team about priorities and staffing, we’re moving the Q4 launch plan review to Friday, Oct 2 — can you confirm?"
        let ns = text as NSString
        let spans = [SelectionSpan(ns.range(of: "Q4 launch plan")), SelectionSpan(ns.range(of: "Friday, Oct 2"))]
        let segments = EvidenceExcerpt.segments(selection: text, highlights: spans, context: 30)

        #expect(segments.first?.text.hasPrefix("…") == true)
        #expect(segments.filter(\.isEvidence).map(\.text) == ["Q4 launch plan", "Friday, Oct 2"])
        #expect(segments.last?.text.hasSuffix("confirm?") == true)

        let short = EvidenceExcerpt.segments(selection: "Line one\nline two", highlights: [])
        #expect(short == [EvidenceExcerptSegment(text: "Line one line two", isEvidence: false)])
    }
}
