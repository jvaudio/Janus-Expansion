import Foundation

// MARK: - Value layers (C3, C4)

/// The layers a fill-in form reads a field's value from, in precedence order: earlier layers win.
///
/// The Settings → Profiles list shows the five `FormValueSource` levels. `session` is what you
/// typed into an earlier form while "Share values across snippets" is on; it counts as typed text
/// but ranks below this form's typing and explicit captures, and above the active profile.
public enum FormValueLayer: Int, CaseIterable, Comparable, Sendable {
    case typed
    case captured
    case session
    case profile
    case remembered
    case fieldDefault

    public static func < (lhs: FormValueLayer, rhs: FormValueLayer) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// The precedence level shown in Settings → Profiles.
    public var source: FormValueSource {
        switch self {
        case .typed, .session: .typed
        case .captured: .captured
        case .profile: .profile
        case .remembered: .remembered
        case .fieldDefault: .fieldDefault
        }
    }
}

/// A field's value and the layer it came from.
public struct ResolvedFormValue: Equatable, Sendable {
    public var value: String
    public var layer: FormValueLayer

    public init(value: String, layer: FormValueLayer) {
        self.value = value
        self.layer = layer
    }

    public var source: FormValueSource { layer.source }
}

/// Everything a form knows about a field's possible values.
public struct FormValueInputs: Equatable, Sendable {
    /// Values typed in this form. A typed empty string still wins: the user cleared the field.
    public var typed: [String: String]
    /// Values captured from the trigger or proposed by Fill from Selection.
    public var captured: [String: String]
    /// Values shared from earlier forms in the current invocation session.
    public var session: [String: String]
    /// The active profile's variables, keyed by bare key (`name` for `{{profile.name}}`).
    public var profileVariables: [String: String]
    /// Values remembered for this snippet.
    public var remembered: [String: String]
    /// The moment the form opened; relative date defaults resolve from it.
    public var referenceDate: Date

    public init(
        typed: [String: String] = [:],
        captured: [String: String] = [:],
        session: [String: String] = [:],
        profileVariables: [String: String] = [:],
        remembered: [String: String] = [:],
        referenceDate: Date = Date()
    ) {
        self.typed = typed
        self.captured = captured
        self.session = session
        self.profileVariables = profileVariables
        self.remembered = remembered
        self.referenceDate = referenceDate
    }
}

/// Resolves each fill-in field's value through the precedence layers:
/// Typed → Captured from trigger/selection → Active profile → Remembered → Field default.
public enum FormValueResolver {
    /// Resolves one field. Returns nil when no layer has a usable value.
    public static func resolve(
        _ field: FormFieldDefinition,
        inputs: FormValueInputs,
        calendar: Calendar = .current
    ) -> ResolvedFormValue? {
        if let typed = inputs.typed[field.id] {
            return ResolvedFormValue(value: typed, layer: .typed)
        }
        if let captured = usable(inputs.captured[field.id], for: field, calendar: calendar) {
            return ResolvedFormValue(value: captured, layer: .captured)
        }
        if !field.isSensitive, let shared = usable(inputs.session[field.id], for: field, calendar: calendar) {
            return ResolvedFormValue(value: shared, layer: .session)
        }
        if let key = profileKey(for: field, profileVariables: inputs.profileVariables),
           let value = usable(inputs.profileVariables[key], for: field, calendar: calendar) {
            return ResolvedFormValue(value: value, layer: .profile)
        }
        if isRememberable(field, profileVariables: inputs.profileVariables),
           let value = usable(inputs.remembered[field.id], for: field, calendar: calendar) {
            return ResolvedFormValue(value: value, layer: .remembered)
        }
        if let value = defaultValue(for: field, referenceDate: inputs.referenceDate, calendar: calendar) {
            return ResolvedFormValue(value: value, layer: .fieldDefault)
        }
        return nil
    }

    /// Resolves every field, keyed by field id.
    public static func resolveAll(
        _ fields: [FormFieldDefinition],
        inputs: FormValueInputs,
        calendar: Calendar = .current
    ) -> [String: ResolvedFormValue] {
        var resolved: [String: ResolvedFormValue] = [:]
        for field in fields {
            if let value = resolve(field, inputs: inputs, calendar: calendar) {
                resolved[field.id] = value
            }
        }
        return resolved
    }

    // MARK: Profile-backed fields

    /// The profile variable a field reads: its `default=profile.<key>`, or a variable whose key
    /// matches the field id ("matching fields fill themselves").
    public static func profileKey(for field: FormFieldDefinition, profileVariables: [String: String]) -> String? {
        if let key = field.profileDefaultKey {
            return profileVariables.keys.first { $0.caseInsensitiveCompare(key) == .orderedSame } ?? key
        }
        switch field.kind {
        case .singleLine, .multiLine, .dropdown:
            return profileVariables.keys.first { $0.caseInsensitiveCompare(field.id) == .orderedSame }
        default:
            return nil
        }
    }

    /// Whether the active profile supplies this field.
    public static func isProfileBacked(_ field: FormFieldDefinition, profileVariables: [String: String]) -> Bool {
        if field.profileDefaultKey != nil { return true }
        guard let key = profileKey(for: field, profileVariables: profileVariables) else { return false }
        return !(profileVariables[key] ?? "").isEmpty
    }

    // MARK: Remembering and sessions

    /// Fields whose values may be remembered between insertions: never sensitive fields, never
    /// fields the profile supplies, and never dates, checkboxes, or sections (their defaults
    /// matter more than the last answer).
    public static func isRememberable(_ field: FormFieldDefinition, profileVariables: [String: String]) -> Bool {
        guard !field.isSensitive else { return false }
        switch field.kind {
        case .singleLine, .multiLine, .dropdown, .multiSelect:
            return !isProfileBacked(field, profileVariables: profileVariables)
        case .date, .checkbox, .optionalSection:
            return false
        }
    }

    /// Fields whose values are shared with the next snippets in an invocation session.
    public static func isSessionShareable(_ field: FormFieldDefinition) -> Bool {
        guard !field.isSensitive else { return false }
        switch field.kind {
        case .singleLine, .multiLine:
            return true
        default:
            return false
        }
    }

    // MARK: Defaults

    /// A field's own default: dates resolve `today`/`+3bd`/ISO dates (today when unset),
    /// checkboxes and sections read `on`/`off`, dropdowns only accept one of their options.
    public static func defaultValue(
        for field: FormFieldDefinition,
        referenceDate: Date,
        calendar: Calendar = .current
    ) -> String? {
        let raw = field.defaultValue?.trimmingCharacters(in: .whitespaces) ?? ""
        switch field.kind {
        case .date:
            if !raw.isEmpty {
                if let date = TemplateSyntax.resolveDate(raw, from: referenceDate, calendar: calendar) {
                    return TemplateSyntax.isoDateString(date, calendar: calendar)
                }
                if TemplateSyntax.date(fromISO: raw, calendar: calendar) != nil {
                    return raw
                }
            }
            return TemplateSyntax.isoDateString(calendar.startOfDay(for: referenceDate), calendar: calendar)
        case .checkbox, .optionalSection:
            return isOn(raw) ? "true" : "false"
        case .dropdown:
            return canonicalOption(raw, in: field.options)
        case .multiSelect:
            let chosen = raw.split(separator: ",").compactMap { canonicalOption(String($0), in: field.options) }
            return chosen.isEmpty ? nil : chosen.joined(separator: ", ")
        case .singleLine, .multiLine:
            guard !raw.isEmpty, field.profileDefaultKey == nil else { return nil }
            return field.defaultValue
        }
    }

    public static func isOn(_ value: String) -> Bool {
        ["on", "true", "yes", "checked", "1"].contains(value.trimmingCharacters(in: .whitespaces).lowercased())
    }

    /// The option matching `value`, ignoring case, spelled as the template spells it.
    public static func canonicalOption(_ value: String, in options: [String]) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return options.first { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    /// A layer's value if it is non-empty and valid for the field's kind.
    private static func usable(_ value: String?, for field: FormFieldDefinition, calendar: Calendar) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        switch field.kind {
        case .date:
            return TemplateSyntax.date(fromISO: value, calendar: calendar) == nil ? nil : value
        case .dropdown:
            return canonicalOption(value, in: field.options)
        case .checkbox, .optionalSection:
            return isOn(value) ? "true" : "false"
        case .multiSelect:
            let chosen = value.split(separator: ",").compactMap { canonicalOption(String($0), in: field.options) }
            return chosen.isEmpty ? nil : chosen.joined(separator: ", ")
        case .singleLine, .multiLine:
            return value
        }
    }
}

// MARK: - Visibility, completeness, and submission

public enum FormSubmission {
    /// A field shows when every enclosing optional section is on.
    public static func isVisible(
        _ field: FormFieldDefinition,
        fields: [FormFieldDefinition],
        values: [String: String]
    ) -> Bool {
        var parentID = field.parentSectionID
        var visited: Set<String> = [field.id]
        while let id = parentID, !visited.contains(id) {
            visited.insert(id)
            guard values[id] == "true" else { return false }
            parentID = fields.first { $0.id == id }?.parentSectionID
        }
        return true
    }

    /// Visible required fields that are still empty. Checkboxes and sections are never missing.
    public static func missingRequiredFieldIDs(
        _ fields: [FormFieldDefinition],
        values: [String: String]
    ) -> [String] {
        fields.compactMap { field in
            guard field.isRequired, field.kind != .checkbox, field.kind != .optionalSection,
                  isVisible(field, fields: fields, values: values)
            else { return nil }
            let value = values[field.id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return value.isEmpty ? field.id : nil
        }
    }

    /// Constraint failures for each visible, filled field, keyed by field id.
    public static func fieldErrors(
        _ fields: [FormFieldDefinition],
        values: [String: String],
        context: ExpansionContext
    ) -> [String: [String]] {
        var errors: [String: [String]] = [:]
        for field in fields where isVisible(field, fields: fields, values: values) {
            let messages = TemplateSyntax.validationErrors(values[field.id] ?? "", for: field, context: context)
            if !messages.isEmpty {
                errors[field.id] = messages
            }
        }
        return errors
    }

    /// The values sent to the renderer: every visible field (empty when unfilled, so the form
    /// doesn't reopen), sections and checkboxes as `true`/`false`, and the profile's variables
    /// as `profile.<key>` so `{{profile.x}}` renders.
    public static func values(
        _ fields: [FormFieldDefinition],
        resolved: [String: String],
        profileVariables: [String: String]
    ) -> [String: String] {
        var submitted: [String: String] = [:]
        for (key, value) in profileVariables where !key.isEmpty {
            submitted["profile.\(key)"] = value
        }
        for field in fields {
            switch field.kind {
            case .checkbox, .optionalSection:
                submitted[field.id] = resolved[field.id] == "true" ? "true" : "false"
            default:
                guard isVisible(field, fields: fields, values: resolved) else { continue }
                submitted[field.id] = resolved[field.id] ?? ""
            }
        }
        return submitted
    }
}

// MARK: - Profiles

extension JanusProfile {
    /// Variables keyed by bare key; the first variable wins when keys repeat.
    public var variableValues: [String: String] {
        var values: [String: String] = [:]
        for variable in variables where !variable.key.isEmpty && values[variable.key] == nil {
            values[variable.key] = variable.value
        }
        return values
    }
}

public enum ProfileSelection {
    /// The profile a form opens with: one suggested in the target app, else the default, else the first.
    public static func initialProfile(_ profiles: [JanusProfile], bundleIdentifier: String?) -> JanusProfile? {
        if let bundleIdentifier, !bundleIdentifier.isEmpty,
           let suggested = profiles.first(where: { profile in
               profile.suggestInBundleIDs.contains { $0.caseInsensitiveCompare(bundleIdentifier) == .orderedSame }
           }) {
            return suggested
        }
        return profiles.first(where: \.isDefault) ?? profiles.first
    }

    /// Exactly one default profile, when there are any profiles.
    public static func normalizedDefaults(_ profiles: [JanusProfile]) -> [JanusProfile] {
        guard !profiles.isEmpty else { return profiles }
        let defaultID = profiles.first(where: \.isDefault)?.id ?? profiles[0].id
        return profiles.map { profile in
            var copy = profile
            copy.isDefault = profile.id == defaultID
            return copy
        }
    }

    /// "Acme Corp" → "Acme Corp 2" when the name is taken.
    public static func uniqueName(_ base: String, existing: [String]) -> String {
        let taken = Set(existing.map { $0.lowercased() })
        guard taken.contains(base.lowercased()) else { return base }
        var index = 2
        while taken.contains("\(base) \(index)".lowercased()) {
            index += 1
        }
        return "\(base) \(index)"
    }
}

/// One use of a profile by a submitted form.
public struct ProfileUsageRecord: Codable, Equatable, Sendable {
    public var profileID: UUID
    public var date: Date

    public init(profileID: UUID, date: Date) {
        self.profileID = profileID
        self.date = date
    }
}

public enum ProfileUsage {
    /// Uses of `profileID` in the calendar month containing `now`.
    public static func monthlyCount(
        _ records: [ProfileUsageRecord],
        profileID: UUID,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        records.filter { record in
            record.profileID == profileID && calendar.isDate(record.date, equalTo: now, toGranularity: .month)
        }.count
    }

    /// Drops records from before the previous month, so the log stays small.
    public static func pruned(
        _ records: [ProfileUsageRecord],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [ProfileUsageRecord] {
        guard let monthStart = calendar.dateInterval(of: .month, for: now)?.start,
              let cutoff = calendar.date(byAdding: .month, value: -1, to: monthStart)
        else { return records }
        return records.filter { $0.date >= cutoff }
    }
}

public enum ProfileSync {
    /// What leaves this Mac when "Sync profiles" is on: every profile without its private values.
    public static func mirror(_ profiles: [JanusProfile]) -> [JanusProfile] {
        profiles.map(\.withoutPrivateValues)
    }

    /// Applies synced profiles to the local ones. Synced data never carries private values, so
    /// local private variables are kept, and any variable marked private in the synced copy is
    /// dropped. Profiles only on this Mac stay; deletions don't propagate.
    public static func merge(local: [JanusProfile], incoming: [JanusProfile]) -> [JanusProfile] {
        var merged = local
        for remote in incoming {
            let shared = remote.variables.filter { !$0.isPrivate }
            if let index = merged.firstIndex(where: { $0.id == remote.id }) {
                let localPrivate = merged[index].variables.filter(\.isPrivate)
                let privateKeys = Set(localPrivate.map { $0.key.lowercased() })
                var updated = remote
                updated.variables = shared.filter { !privateKeys.contains($0.key.lowercased()) } + localPrivate
                merged[index] = updated
            } else {
                var added = remote
                added.variables = shared
                merged.append(added)
            }
        }
        return ProfileSelection.normalizedDefaults(merged)
    }
}

extension InvocationSession {
    /// This session's values when it is still active, otherwise none.
    public func activeValues(at date: Date = Date()) -> [String: String] {
        isActive(at: date) ? values : [:]
    }

    /// Adds `newValues` and restarts the clock: the session lasts `minutes` from `date`.
    public func extended(with newValues: [String: String], minutes: Int, at date: Date = Date()) -> InvocationSession {
        var merged = activeValues(at: date)
        for (key, value) in newValues {
            merged[key] = value
        }
        return InvocationSession(values: merged, expiresAt: date.addingTimeInterval(TimeInterval(max(1, minutes) * 60)))
    }
}

// MARK: - Copy

public enum FormCopy {
    /// "Topic", "Topic and meeting type", "Topic, meeting type, and project". When
    /// `lowercasingFollowing` is set, labels after the first read in sentence case unless they
    /// start with an acronym.
    public static func list(_ labels: [String], lowercasingFollowing: Bool = false) -> String {
        let words = labels.enumerated().map { index, label in
            index > 0 && lowercasingFollowing ? sentenceCased(label) : label
        }
        switch words.count {
        case 0: return ""
        case 1: return words[0]
        case 2: return "\(words[0]) and \(words[1])"
        default: return words.dropLast().joined(separator: ", ") + ", and " + words[words.count - 1]
        }
    }

    private static func sentenceCased(_ label: String) -> String {
        let characters = Array(label)
        guard let first = characters.first, first.isUppercase else { return label }
        if characters.count > 1, characters[1].isUppercase { return label }
        return first.lowercased() + String(characters.dropFirst())
    }

    /// The sub-line under "Remember non-sensitive values", for example
    /// "Topic and meeting type. Recipient always comes from the profile."
    public static func rememberSummary(
        _ fields: [FormFieldDefinition],
        profileVariables: [String: String]
    ) -> String {
        let remembered = fields.filter { FormValueResolver.isRememberable($0, profileVariables: profileVariables) }.map(\.label)
        let profileBacked = fields.filter { !$0.isSensitive && FormValueResolver.isProfileBacked($0, profileVariables: profileVariables) }.map(\.label)
        let sensitive = fields.filter(\.isSensitive).map(\.label)

        var sentences: [String] = []
        if !remembered.isEmpty {
            sentences.append(list(remembered, lowercasingFollowing: true) + ".")
        } else {
            sentences.append("Nothing in this form is remembered.")
        }
        if !profileBacked.isEmpty {
            sentences.append(list(profileBacked) + (profileBacked.count == 1 ? " always comes from the profile." : " always come from the profile."))
        }
        if !sensitive.isEmpty {
            sentences.append(list(sensitive) + (sensitive.count == 1 ? " is sensitive and never remembered." : " are sensitive and never remembered."))
        }
        return sentences.joined(separator: " ")
    }

    /// The sub-line under "Keep values for this session", for example
    /// "The next snippet you insert in 10 min reuses Recipient and Topic."
    public static func sessionSummary(_ fields: [FormFieldDefinition], minutes: Int) -> String {
        let shared = fields.filter(FormValueResolver.isSessionShareable).map(\.label)
        guard !shared.isEmpty else {
            return "Nothing in this form is shared with the next snippet."
        }
        return "The next snippet you insert in \(minutes) min reuses \(list(shared))."
    }
}
