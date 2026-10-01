import Foundation

/// Writes, renders, and validates the property form of template fields. Every surface that
/// generates template syntax (Template Builder, Capture, importers) writes through here, so its
/// output always parses with `TemplateParser`.
public enum TemplateSyntax {
    // MARK: Writing

    /// The directive for `field`, for example `{{field:name|label=Recipient|required|default=profile.name}}`.
    public static func directive(for field: FormFieldDefinition) -> String {
        var parts: [String] = []
        let prefix: String
        switch field.kind {
        case .singleLine, .multiLine, .optionalSection:
            prefix = "field"
        case .dropdown:
            prefix = "choice"
        case .multiSelect:
            prefix = "multi"
        case .date:
            prefix = "date"
        case .checkbox:
            prefix = "check"
        }
        parts.append(escaped(field.id))

        switch field.kind {
        case .dropdown, .multiSelect:
            parts.append(field.options.map { escaped($0.replacingOccurrences(of: ",", with: " ")) }.joined(separator: ","))
        case .date:
            if let defaultValue = field.defaultValue, isDateOffset(defaultValue) {
                parts.append(defaultValue)
            }
            if let format = field.format, !format.isEmpty {
                parts.append(escaped(format))
            }
        case .multiLine:
            parts.append("multiline")
        default:
            break
        }

        if field.label != humanizedLabel(for: field.id) {
            parts.append("label=\(escaped(field.label))")
        }
        if field.isRequired {
            parts.append("required")
        }
        if let defaultValue = field.defaultValue, !defaultValue.isEmpty,
           !(field.kind == .date && isDateOffset(defaultValue)) {
            parts.append("default=\(escaped(defaultValue))")
        }
        if let helpText = field.helpText, !helpText.isEmpty {
            parts.append("help=\(escaped(helpText))")
        }
        if let placeholder = field.placeholder, !placeholder.isEmpty {
            parts.append("placeholder=\(escaped(placeholder))")
        }
        if let maxLength = field.maxLength {
            parts.append("max=\(maxLength)")
        }
        if let minimum = field.minimum, !minimum.isEmpty {
            parts.append("min=\(escaped(minimum))")
        }
        if let pattern = field.pattern, !pattern.isEmpty {
            parts.append("pattern=\(escaped(pattern))")
        }
        if let checkedText = field.checkedText, !checkedText.isEmpty {
            parts.append("on=\(escaped(checkedText))")
        }
        if let uncheckedText = field.uncheckedText, !uncheckedText.isEmpty {
            parts.append("off=\(escaped(uncheckedText))")
        }
        if field.isSensitive {
            parts.append("sensitive")
        }
        // A bare `field:id` or `date:id` reads back as legacy syntax (a required field labeled
        // with its id, or a date format), so keep at least one property.
        if parts.count == 1, prefix == "field" || prefix == "date" {
            parts.append("optional")
        }
        return "{{\(prefix):\(parts.joined(separator: "|"))}}"
    }

    /// An optional section block, for example `{{#optional attach|label=Attachment reminder}}…{{/optional}}`.
    public static func optionalSection(id: String, label: String, defaultOn: Bool = false, body: String) -> String {
        var header = escaped(id)
        if label != humanizedLabel(for: id) {
            header += "|label=\(escaped(label))"
        }
        if defaultOn {
            header += "|default=on"
        }
        return "{{#optional \(header)}}\(body){{/optional}}"
    }

    /// A readable label for an identifier: `due_date` and `dueDate` become "Due date".
    public static func humanizedLabel(for id: String) -> String {
        var words: [String] = []
        var current = ""
        for character in id {
            if character == "_" || character == "-" || character == "." || character == " " {
                if !current.isEmpty { words.append(current) }
                current = ""
            } else if character.isUppercase, !current.isEmpty, current.last?.isLowercase == true {
                words.append(current)
                current = String(character)
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { words.append(current) }
        let sentence = words.map { $0.lowercased() }.joined(separator: " ")
        guard let first = sentence.first else { return id }
        return first.uppercased() + sentence.dropFirst()
    }

    /// A field id derived from a label: "Due date" becomes `due_date`.
    public static func identifier(from label: String) -> String {
        let words = label
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        var id = words.joined(separator: "_")
        if let first = id.first, first.isNumber {
            id = "field_" + id
        }
        return id.isEmpty ? "field" : id
    }

    private static func escaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "}}", with: "} }")
    }

    // MARK: Dates

    /// `today`, `tomorrow`, or a signed offset such as `+3d`, `+3bd` (business days), `+1w`, `-1m`.
    public static func isDateOffset(_ value: String) -> Bool {
        dateOffset(value) != nil
    }

    /// Resolves a date default relative to `date`. Returns nil for values that are not offsets.
    public static func resolveDate(_ value: String, from date: Date, calendar: Calendar = .current) -> Date? {
        guard let offset = dateOffset(value) else { return nil }
        let start = calendar.startOfDay(for: date)
        switch offset.unit {
        case .day:
            return calendar.date(byAdding: .day, value: offset.amount, to: start)
        case .week:
            return calendar.date(byAdding: .day, value: offset.amount * 7, to: start)
        case .month:
            return calendar.date(byAdding: .month, value: offset.amount, to: start)
        case .businessDay:
            var remaining = abs(offset.amount)
            let step = offset.amount >= 0 ? 1 : -1
            var cursor = start
            while remaining > 0 {
                guard let next = calendar.date(byAdding: .day, value: step, to: cursor) else { return nil }
                cursor = next
                if !calendar.isDateInWeekend(cursor) {
                    remaining -= 1
                }
            }
            return cursor
        }
    }

    /// Form values for date fields are `yyyy-MM-dd`, independent of locale.
    public static func isoDateString(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 1, parts.day ?? 1)
    }

    public static func date(fromISO value: String, calendar: Calendar = .current) -> Date? {
        let parts = value.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2])
        else { return nil }
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    private enum OffsetUnit {
        case day
        case businessDay
        case week
        case month
    }

    private static func dateOffset(_ raw: String) -> (amount: Int, unit: OffsetUnit)? {
        let value = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if value == "today" { return (0, .day) }
        if value == "tomorrow" { return (1, .day) }
        if value == "yesterday" { return (-1, .day) }
        guard let sign = value.first, sign == "+" || sign == "-" else { return nil }
        let body = value.dropFirst()
        let digits = body.prefix { $0.isNumber }
        guard !digits.isEmpty, let amount = Int(digits) else { return nil }
        let unit: OffsetUnit
        switch body.dropFirst(digits.count) {
        case "", "d": unit = .day
        case "bd": unit = .businessDay
        case "w": unit = .week
        case "m": unit = .month
        default: return nil
        }
        return (sign == "-" ? -amount : amount, unit)
    }

    // MARK: Rendering and validation

    /// The text a field contributes for a form value.
    public static func renderedValue(_ value: String, for field: FormFieldDefinition, context: ExpansionContext) -> String {
        switch field.kind {
        case .date:
            // Legacy date fields have no format and insert the value as typed.
            guard let format = field.format, !format.isEmpty else { return value }
            var calendar = Calendar.current
            calendar.locale = Locale(identifier: context.localeIdentifier)
            guard let date = date(fromISO: value, calendar: calendar) else { return value }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: context.localeIdentifier)
            formatter.calendar = calendar
            formatter.dateFormat = format
            return formatter.string(from: date)
        case .checkbox:
            let isOn = value == "true"
            return (isOn ? field.checkedText : field.uncheckedText) ?? ""
        default:
            return value
        }
    }

    /// Constraint failures for a submitted value. Required-but-empty is left to the form.
    public static func validationErrors(_ value: String, for field: FormFieldDefinition, context: ExpansionContext) -> [String] {
        guard !value.isEmpty else { return [] }
        var errors: [String] = []

        if let maxLength = field.maxLength, value.count > maxLength {
            errors.append("\(field.label) must be \(maxLength) characters or fewer.")
        }

        if let pattern = field.pattern, !pattern.isEmpty {
            if let regex = try? NSRegularExpression(pattern: "^(?:\(pattern))$") {
                let range = NSRange(value.startIndex..<value.endIndex, in: value)
                if regex.firstMatch(in: value, range: range) == nil {
                    errors.append("\(field.label) is not in the expected format.")
                }
            }
        }

        if field.kind == .date, let minimum = field.minimum, let date = date(fromISO: value) {
            let calendar = Calendar.current
            let floor: Date? = minimum.lowercased() == "today"
                ? calendar.startOfDay(for: context.currentDate)
                : resolveDate(minimum, from: context.currentDate) ?? self.date(fromISO: minimum)
            if let floor, date < floor {
                errors.append(minimum.lowercased() == "today"
                    ? "\(field.label) can’t be in the past."
                    : "\(field.label) is earlier than allowed.")
            }
        }

        return errors
    }
}
