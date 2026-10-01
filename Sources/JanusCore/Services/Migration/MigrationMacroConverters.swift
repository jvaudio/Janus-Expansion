import Foundation

/// Collects construct hits while converting one snippet.
struct ConversionRecorder {
    var hits: [MigrationConstruct] = []
    var unsupported: [String] = []

    mutating func hit(_ id: String, _ source: String, _ equivalent: String, _ status: MigrationStatus) {
        guard !hits.contains(where: { $0.id == id }) else { return }
        hits.append(MigrationConstruct(id: id, source: source, equivalent: equivalent, status: status))
    }

    mutating func unsupported(_ fragment: String, id: String, equivalent: String) {
        if !unsupported.contains(fragment) { unsupported.append(fragment) }
        hit(id, fragment, equivalent, .unsupported)
    }

    func conversion(_ template: String, reviewReason: String? = nil) -> MigrationConversion {
        MigrationConversion(template: template, hits: hits, unsupportedFragments: unsupported, reviewReason: reviewReason)
    }
}

// MARK: - TextExpander

/// Rewrites TextExpander macros as Janus template syntax: fill-ins become form fields, date
/// codes and date math become date tokens, `%clipboard`, `%|`, and `%snippet:…%` map directly.
/// Keystroke macros (`%key:…%`) have no equivalent inside text and are reported unsupported.
enum TextExpanderMacroConverter {
    static func convert(_ text: String) -> MigrationConversion {
        var recorder = ConversionRecorder()
        let template = convertSegment(text, recorder: &recorder, depth: 0)
        return recorder.conversion(template)
    }

    private static let dateCodes: [String: String] = [
        "Y": "yyyy", "y": "yy", "m": "MM", "1m": "M", "B": "MMMM", "b": "MMM", "d": "dd", "e": "d",
        "A": "EEEE", "a": "EEE", "H": "HH", "1H": "H", "I": "hh", "1I": "h", "M": "mm", "S": "ss",
        "p": "a", "Z": "zzz"
    ]
    private static let timeCodes: Set<String> = ["H", "1H", "I", "1I", "M", "S", "p"]
    private static let dateSeparators: Set<Character> = [" ", "-", "/", ".", ",", ":"]

    private static func convertSegment(_ text: String, recorder: inout ConversionRecorder, depth: Int) -> String {
        var output = ""
        var index = text.startIndex

        while index < text.endIndex {
            let character = text[index]
            guard character == "%" else {
                output.append(character)
                index = text.index(after: index)
                continue
            }
            let rest = text[text.index(after: index)...]

            if rest.hasPrefix("%") {
                output += "%"
                index = text.index(index, offsetBy: 2)
            } else if rest.hasPrefix("|") {
                output += CursorHint.marker
                recorder.hit("te.cursor", "%|", "Cursor position", .supported)
                index = text.index(index, offsetBy: 2)
            } else if rest.hasPrefix("clipboard") {
                output += "{{clipboard}}"
                recorder.hit("te.clipboard", "%clipboard", "Clipboard token", .supported)
                index = text.index(index, offsetBy: 1 + "clipboard".count)
            } else if let macro = closedMacro(rest, name: "snippet:") {
                let abbreviation = macro.argument.trimmingCharacters(in: .whitespaces)
                output += "{{snippet:\(abbreviation)}}"
                recorder.hit("te.snippet", macro.source, "Nested snippet", .supported)
                index = macro.end
            } else if let macro = closedMacro(rest, name: "key:") {
                output += macro.source
                recorder.unsupported(macro.source, id: "te.key", equivalent: "Keystroke inside text — no equivalent")
                index = macro.end
            } else if let macro = closedMacro(rest, name: "filltext:") {
                let field = fillField(macro.argument, kind: .singleLine)
                output += TemplateSyntax.directive(for: field)
                recorder.hit("te.filltext", macro.source, "Text field {{\(field.id)}}", .converted)
                index = macro.end
            } else if let macro = closedMacro(rest, name: "fillarea:") {
                let field = fillField(macro.argument, kind: .multiLine)
                output += TemplateSyntax.directive(for: field)
                recorder.hit("te.fillarea", macro.source, "Multi-line field {{\(field.id)}}", .converted)
                index = macro.end
            } else if let macro = closedMacro(rest, name: "fillpopup:") {
                let field = fillField(macro.argument, kind: .dropdown)
                output += TemplateSyntax.directive(for: field)
                let sample = macro.source.count > 16 ? "%fillpopup:…%" : macro.source
                recorder.hit("te.fillpopup", sample, "Dropdown field", .converted)
                index = macro.end
            } else if let macro = closedMacro(rest, name: "fillpart:"), depth < 8 {
                let bodyStart = macro.end
                let endRange = text[bodyStart...].range(of: "%fillpartend%")
                let body = String(text[bodyStart..<(endRange?.lowerBound ?? text.endIndex)])
                let parameters = fillParameters(macro.argument)
                let label = parameters.name ?? "Optional part"
                let converted = convertSegment(body, recorder: &recorder, depth: depth + 1)
                output += TemplateSyntax.optionalSection(
                    id: TemplateSyntax.identifier(from: label),
                    label: label,
                    defaultOn: ["yes", "on", "true"].contains(parameters.defaultValue?.lowercased() ?? ""),
                    body: converted
                )
                recorder.hit("te.fillpart", "%fillpart%", "Optional section", .converted)
                index = endRange?.upperBound ?? text.endIndex
            } else if rest.hasPrefix("fillpartend%") {
                index = text.index(index, offsetBy: 1 + "fillpartend%".count)
            } else if let date = dateRun(in: text, at: index) {
                output += date.template
                recorder.hit(date.id, date.source, date.equivalent, date.status)
                index = date.end
            } else {
                output.append("%")
                index = text.index(after: index)
            }
        }
        return output
    }

    private struct ClosedMacro {
        var source: String
        var argument: String
        var end: String.Index
    }

    /// `name…%` at the start of `rest` (just after the opening `%`), on one line.
    private static func closedMacro(_ rest: Substring, name: String) -> ClosedMacro? {
        guard rest.hasPrefix(name) else { return nil }
        let argumentStart = rest.index(rest.startIndex, offsetBy: name.count)
        guard let close = rest[argumentStart...].firstIndex(where: { $0 == "%" || $0 == "\n" }), rest[close] == "%" else { return nil }
        let argument = String(rest[argumentStart..<close])
        return ClosedMacro(source: "%\(name)\(argument)%", argument: argument, end: rest.index(after: close))
    }

    private struct FillParameters {
        var name: String?
        var defaultValue: String?
        var options: [String] = []
    }

    private static func fillParameters(_ argument: String) -> FillParameters {
        var parameters = FillParameters()
        for part in argument.split(separator: ":", omittingEmptySubsequences: true).map(String.init) {
            if part.hasPrefix("name=") {
                parameters.name = String(part.dropFirst(5))
            } else if part.hasPrefix("default=") {
                let value = String(part.dropFirst(8))
                parameters.defaultValue = value
                parameters.options.append(value)
            } else if part.hasPrefix("width=") || part.hasPrefix("height=") {
                continue
            } else {
                parameters.options.append(part)
            }
        }
        return parameters
    }

    private static func fillField(_ argument: String, kind: FormFieldKind) -> FormFieldDefinition {
        let parameters = fillParameters(argument)
        let label = parameters.name?.trimmingCharacters(in: .whitespaces).migrationNonEmpty ?? (kind == .dropdown ? "Choice" : "Field")
        let options = kind == .dropdown ? parameters.options.filter { !$0.isEmpty } : []
        return FormFieldDefinition(
            id: TemplateSyntax.identifier(from: label),
            label: label,
            kind: kind,
            options: options,
            defaultValue: parameters.defaultValue?.migrationNonEmpty
        )
    }

    private struct DateRun {
        var template: String
        var source: String
        var id: String
        var equivalent: String
        var status: MigrationStatus
        var end: String.Index
    }

    /// An optional date-math prefix (`%@+3D`) followed by date codes and separators.
    private static func dateRun(in text: String, at start: String.Index) -> DateRun? {
        var cursor = start
        var dayOffset = 0
        var monthOffset = 0
        var droppedTimeOffset = false
        var offsetLabel: String?

        // %@+3D
        let afterPercent = text.index(after: start)
        if afterPercent < text.endIndex, text[afterPercent] == "@" {
            var probe = text.index(after: afterPercent)
            guard probe < text.endIndex, text[probe] == "+" || text[probe] == "-" else { return nil }
            let negative = text[probe] == "-"
            probe = text.index(after: probe)
            let digits = text[probe...].prefix { $0.isNumber }
            guard !digits.isEmpty, let amount = Int(digits) else { return nil }
            probe = text.index(probe, offsetBy: digits.count)
            guard probe < text.endIndex else { return nil }
            let unit = text[probe]
            let signed = negative ? -amount : amount
            switch unit {
            case "D", "d":
                dayOffset = signed
                offsetLabel = "\(negative ? "−" : "+")\(amount) \(amount == 1 ? "day" : "days")"
            case "W", "w":
                dayOffset = signed * 7
                offsetLabel = "\(negative ? "−" : "+")\(amount) \(amount == 1 ? "week" : "weeks")"
            case "M":
                monthOffset = signed
                offsetLabel = "\(negative ? "−" : "+")\(amount) \(amount == 1 ? "month" : "months")"
            case "Y", "y":
                monthOffset = signed * 12
                offsetLabel = "\(negative ? "−" : "+")\(amount) \(amount == 1 ? "year" : "years")"
            case "h", "m", "s":
                droppedTimeOffset = true
            default:
                return nil
            }
            cursor = text.index(after: probe)
        }

        var format = ""
        var pendingLiteral = ""
        var codes: [String] = []
        var committedEnd = cursor
        while cursor < text.endIndex {
            if text[cursor] == "%", let code = dateCode(in: text, after: cursor) {
                if !pendingLiteral.isEmpty {
                    format += pendingLiteral
                    pendingLiteral = ""
                }
                format += dateCodes[code.code] ?? ""
                codes.append(code.code)
                cursor = code.end
                committedEnd = cursor
            } else if !codes.isEmpty, dateSeparators.contains(text[cursor]), pendingLiteral.count < 3 {
                pendingLiteral.append(text[cursor])
                cursor = text.index(after: cursor)
            } else {
                break
            }
        }
        guard !codes.isEmpty else { return nil }

        let source = String(text[start..<committedEnd])
        let token: String
        if monthOffset != 0 {
            token = "{{date\(monthOffset > 0 ? "+" : "-")\(abs(monthOffset))month:\(format)}}"
        } else if dayOffset != 0 {
            token = "{{date\(dayOffset > 0 ? "+" : "-")\(abs(dayOffset)):\(format)}}"
        } else {
            token = "{{date:\(format)}}"
        }

        let isTime = codes.allSatisfy { timeCodes.contains($0) }
        if droppedTimeOffset {
            return DateRun(template: token, source: source, id: "te.timemath", equivalent: "Date · time offset dropped", status: .needsReview, end: committedEnd)
        }
        if let offsetLabel {
            return DateRun(template: token, source: source, id: "te.datemath", equivalent: "Date · \(offsetLabel)", status: .converted, end: committedEnd)
        }
        return DateRun(template: token, source: source, id: isTime ? "te.time" : "te.date", equivalent: isTime ? "Time token" : "Date token", status: .converted, end: committedEnd)
    }

    private static func dateCode(in text: String, after percent: String.Index) -> (code: String, end: String.Index)? {
        let first = text.index(after: percent)
        guard first < text.endIndex else { return nil }
        if text[first] == "1" {
            let second = text.index(after: first)
            if second < text.endIndex, ["m", "H", "I"].contains(text[second]) {
                return ("1\(text[second])", text.index(after: second))
            }
            return nil
        }
        let code = String(text[first])
        guard dateCodes[code] != nil else { return nil }
        // "%a" followed by more letters is prose ("50%and"), not a code.
        let next = text.index(after: first)
        if next < text.endIndex, text[next].isLetter { return nil }
        return (code, next)
    }
}

// MARK: - Alfred

/// Alfred dynamic placeholders: `{clipboard}`, `{cursor}`, `{date}`/`{time}`/`{datetime}`
/// with arithmetic and formats, and `{snippet:keyword}`.
enum AlfredPlaceholderConverter {
    static func convert(_ text: String, keywordPrefix: String = "", keywordSuffix: String = "") -> MigrationConversion {
        var recorder = ConversionRecorder()
        let template = MigrationText.replacePlaceholders(in: text) { body, source in
            let name = body.prefix { $0.isLetter }.lowercased()
            let remainder = body.dropFirst(name.count)
            switch name {
            case "clipboard":
                if remainder.isEmpty {
                    recorder.hit("alfred.clipboard", "{clipboard}", "Clipboard token", .supported)
                } else {
                    recorder.hit("alfred.clipboardhistory", source, "Current clipboard · history isn’t kept", .needsReview)
                }
                return "{{clipboard}}"
            case "cursor":
                recorder.hit("alfred.cursor", "{cursor}", "Cursor position", .supported)
                return CursorHint.marker
            case "date", "time", "datetime", "isodate":
                let token = alfredDate(kind: name, remainder: String(remainder))
                if let token {
                    recorder.hit(token.id, source, token.equivalent, token.status)
                    return token.template
                }
                recorder.unsupported(source, id: "alfred.date.unknown", equivalent: "Date format — no equivalent")
                return source
            case "snippet":
                guard remainder.hasPrefix(":") else { return nil }
                let keyword = remainder.dropFirst().trimmingCharacters(in: .whitespaces)
                recorder.hit("alfred.snippet", source, "Nested snippet", .supported)
                return "{{snippet:\(keywordPrefix)\(keyword)\(keywordSuffix)}}"
            case "random", "uuid", "var", "query", "allvars", "const", "weekday", "year", "month", "day":
                recorder.unsupported(source, id: "alfred.\(name)", equivalent: "Alfred placeholder — no equivalent")
                return source
            default:
                return nil
            }
        }
        return recorder.conversion(template)
    }

    private struct DateToken {
        var template: String
        var id: String
        var equivalent: String
        var status: MigrationStatus
    }

    /// `{date +7d +3h:long}`, `{time:short}`, `{date:yyyy-MM-dd}`.
    private static func alfredDate(kind: String, remainder: String) -> DateToken? {
        var arithmetic = remainder
        var format: String?
        if let colon = remainder.firstIndex(of: ":") {
            arithmetic = String(remainder[..<colon])
            format = String(remainder[remainder.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        var days = 0
        var months = 0
        var droppedTime = false
        for part in arithmetic.split(separator: " ") where !part.isEmpty {
            guard let sign = part.first, sign == "+" || sign == "-" else { return nil }
            let digits = part.dropFirst().prefix { $0.isNumber }
            guard let amount = Int(digits), let unit = part.dropFirst(1 + digits.count).first else { return nil }
            let signed = sign == "-" ? -amount : amount
            switch unit {
            case "d", "D": days += signed
            case "w", "W": days += signed * 7
            case "M": months += signed
            case "y", "Y": months += signed * 12
            case "h", "m", "s": droppedTime = true
            default: return nil
            }
        }

        let icu: String
        switch (kind, format?.lowercased()) {
        case ("isodate", _): icu = "yyyy-MM-dd'T'HH:mm:ssZ"
        case ("time", "short"?), ("time", nil): icu = "h:mm a"
        case ("time", "medium"?): icu = "h:mm:ss a"
        case ("time", "long"?), ("time", "full"?): icu = "h:mm:ss a zzz"
        case ("datetime", "short"?): icu = "M/d/yy, h:mm a"
        case ("datetime", "medium"?), ("datetime", nil): icu = "MMM d, y 'at' h:mm a"
        case ("datetime", "long"?), ("datetime", "full"?): icu = "MMMM d, y 'at' h:mm a"
        case (_, "short"?): icu = "M/d/yy"
        case (_, "medium"?): icu = "MMM d, y"
        case (_, "long"?): icu = "MMMM d, y"
        case (_, "full"?): icu = "EEEE, MMMM d, y"
        case (_, nil): icu = BuiltInSnippetCatalog.defaultDateFormat
        case (_, _): icu = format ?? BuiltInSnippetCatalog.defaultDateFormat
        }

        let template: String
        let label: String
        if months != 0 {
            template = "{{date\(months > 0 ? "+" : "-")\(abs(months))month:\(icu)}}"
            label = "Date · \(months > 0 ? "+" : "−")\(abs(months)) \(abs(months) == 1 ? "month" : "months")"
        } else if days != 0 {
            template = "{{date\(days > 0 ? "+" : "-")\(abs(days)):\(icu)}}"
            label = "Date · \(days > 0 ? "+" : "−")\(abs(days)) \(abs(days) == 1 ? "day" : "days")"
        } else {
            template = "{{date:\(icu)}}"
            label = kind == "time" ? "Time token" : "Date token"
        }
        if droppedTime {
            return DateToken(template: template, id: "alfred.timemath", equivalent: "Date · time offset dropped", status: .needsReview)
        }
        return DateToken(template: template, id: months != 0 || days != 0 ? "alfred.datemath" : "alfred.date", equivalent: label, status: .converted)
    }
}

// MARK: - Raycast

/// Raycast placeholders: `{clipboard}`, `{cursor}`, `{selection}`, `{date format="…" offset="…"}`,
/// `{argument name="…"}`, and `{snippet name="…"}`.
enum RaycastPlaceholderConverter {
    /// `resolveSnippet` maps a referenced snippet name to its trigger, or its converted text
    /// when it has no keyword.
    static func convert(_ text: String, resolveSnippet: (String) -> (trigger: String?, inline: String?)?) -> MigrationConversion {
        var recorder = ConversionRecorder()
        let template = MigrationText.replacePlaceholders(in: text) { body, source in
            let name = body.prefix { $0.isLetter || $0 == "-" }.lowercased()
            let remainder = String(body.dropFirst(name.count))
            let attributes = parseAttributes(remainder)

            if remainder.contains("|") {
                guard ["clipboard", "selection", "argument", "date", "time", "datetime", "day"].contains(name) else { return nil }
                recorder.unsupported(source, id: "raycast.modifier", equivalent: "Text modifier — no equivalent")
                return source
            }

            switch name {
            case "clipboard":
                if attributes["offset"] != nil {
                    recorder.hit("raycast.clipboardhistory", source, "Current clipboard · history isn’t kept", .needsReview)
                } else {
                    recorder.hit("raycast.clipboard", "{clipboard}", "Clipboard token", .supported)
                }
                return "{{clipboard}}"
            case "cursor":
                recorder.hit("raycast.cursor", "{cursor}", "Cursor position", .supported)
                return CursorHint.marker
            case "selection":
                recorder.hit("raycast.selection", "{selection}", "Selected text", .supported)
                return "{{selection}}"
            case "date", "time", "datetime", "day":
                let token = raycastDate(kind: name, attributes: attributes, bareFormat: bareQuoted(remainder))
                recorder.hit(token.id, source, token.equivalent, token.status)
                return token.template
            case "argument":
                let name = attributes["name"]?.migrationNonEmpty ?? "argument"
                let label = TemplateSyntax.humanizedLabel(for: name)
                let options = attributes["options"].map {
                    $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                } ?? []
                let field = FormFieldDefinition(
                    id: TemplateSyntax.identifier(from: name),
                    label: label,
                    kind: options.isEmpty ? .singleLine : .dropdown,
                    options: options,
                    defaultValue: attributes["default"]?.migrationNonEmpty
                )
                recorder.hit(
                    options.isEmpty ? "raycast.argument" : "raycast.argument.options",
                    source,
                    options.isEmpty ? "Text field {{\(field.id)}}" : "Dropdown field",
                    .converted
                )
                return TemplateSyntax.directive(for: field)
            case "snippet":
                let target = attributes["name"] ?? ""
                guard let resolved = resolveSnippet(target) else {
                    recorder.unsupported(source, id: "raycast.snippet.missing", equivalent: "Snippet not in this export — no equivalent")
                    return source
                }
                if let trigger = resolved.trigger {
                    recorder.hit("raycast.snippet", source, "Nested snippet", .supported)
                    return "{{snippet:\(trigger)}}"
                }
                recorder.hit("raycast.snippet.inline", source, "Nested snippet · copied in", .converted)
                return resolved.inline ?? ""
            case "uuid", "browser-tab":
                recorder.unsupported(source, id: "raycast.\(name)", equivalent: "Raycast placeholder — no equivalent")
                return source
            default:
                return nil
            }
        }
        return recorder.conversion(template)
    }

    private static func raycastDate(kind: String, attributes: [String: String], bareFormat: String?) -> (template: String, id: String, equivalent: String, status: MigrationStatus) {
        let format = attributes["format"]?.migrationNonEmpty ?? bareFormat ?? {
            switch kind {
            case "time": return "h:mm a"
            case "datetime": return "d MMM yyyy 'at' HH:mm"
            case "day": return "EEEE"
            default: return "d MMM yyyy"
            }
        }()
        var days = 0
        var months = 0
        var droppedTime = false
        if let offset = attributes["offset"] {
            for part in offset.split(separator: " ") {
                guard let sign = part.first, sign == "+" || sign == "-" else { continue }
                let digits = part.dropFirst().prefix { $0.isNumber }
                guard let amount = Int(digits), let unit = part.dropFirst(1 + digits.count).first else { continue }
                let signed = sign == "-" ? -amount : amount
                switch unit {
                case "d": days += signed
                case "w": days += signed * 7
                case "M": months += signed
                case "y": months += signed * 12
                default: droppedTime = true
                }
            }
        }
        let template: String
        let label: String
        if months != 0 {
            template = "{{date\(months > 0 ? "+" : "-")\(abs(months))month:\(format)}}"
            label = "Date · \(months > 0 ? "+" : "−")\(abs(months)) \(abs(months) == 1 ? "month" : "months")"
        } else if days != 0 {
            template = "{{date\(days > 0 ? "+" : "-")\(abs(days)):\(format)}}"
            label = "Date · \(days > 0 ? "+" : "−")\(abs(days)) \(abs(days) == 1 ? "day" : "days")"
        } else {
            template = "{{date:\(format)}}"
            label = kind == "time" ? "Time token" : "Date token"
        }
        if droppedTime {
            return (template, "raycast.timemath", "Date · time offset dropped", .needsReview)
        }
        return (template, days != 0 || months != 0 ? "raycast.datemath" : "raycast.date", label, .converted)
    }

    static func parseAttributes(_ text: String) -> [String: String] {
        guard let regex = try? NSRegularExpression(pattern: #"([A-Za-z]+)\s*=\s*"([^"]*)""#) else { return [:] }
        var attributes: [String: String] = [:]
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let keyRange = Range(match.range(at: 1), in: text), let valueRange = Range(match.range(at: 2), in: text) else { continue }
            attributes[String(text[keyRange]).lowercased()] = String(text[valueRange])
        }
        return attributes
    }

    /// `{date "yyyy-MM-dd"}`
    private static func bareQuoted(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("\""), trimmed.hasSuffix("\""), trimmed.count >= 2, !trimmed.contains("=") else { return nil }
        return String(trimmed.dropFirst().dropLast()).migrationNonEmpty
    }
}

// MARK: - aText and Typinator

/// aText's CSV export writes its expressions between 【 】; Janus can't read them.
enum ATextExpressionDetector {
    static func convert(_ text: String) -> MigrationConversion {
        var recorder = ConversionRecorder()
        if let regex = try? NSRegularExpression(pattern: "【[^】]{0,80}】") {
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range, in: text) else { continue }
                recorder.unsupported(String(text[range]), id: "atext.expression", equivalent: "aText expression — no equivalent")
            }
        }
        return recorder.conversion(text)
    }
}

/// Typinator markers look like `{…}`; they arrive as text for you to check, since braces are
/// also common in plain text and code.
enum TypinatorMarkerDetector {
    static func convert(_ text: String) -> MigrationConversion {
        var recorder = ConversionRecorder()
        if let regex = try? NSRegularExpression(pattern: #"\{[A-Za-z^#%&/+\-][^{}\s"',;]{0,30}\}"#),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range, in: text) {
            recorder.hit("typinator.marker", String(text[range]), "Kept as text · check the marker", .needsReview)
            return recorder.conversion(text, reviewReason: "Typinator markers were kept as text. Check them before trusting this snippet.")
        }
        return recorder.conversion(text)
    }
}

// MARK: - Shared

/// Replaces `{…}` placeholders one level deep. The transform returns nil to keep the text.
enum MigrationText {
    static func replacePlaceholders(in text: String, transform: (_ body: String, _ source: String) -> String?) -> String {
        var output = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            guard character == "{" else {
                output.append(character)
                index = text.index(after: index)
                continue
            }
            let next = text.index(after: index)
            // Leave Janus's own `{{…}}` syntax alone.
            if next < text.endIndex, text[next] == "{" {
                if let close = text[next...].range(of: "}}") {
                    output += text[index..<close.upperBound]
                    index = close.upperBound
                } else {
                    output.append(character)
                    index = next
                }
                continue
            }
            guard let close = text[next...].firstIndex(where: { $0 == "}" || $0 == "{" || $0 == "\n" }), text[close] == "}" else {
                output.append(character)
                index = next
                continue
            }
            let body = String(text[next..<close])
            let source = "{\(body)}"
            if let replacement = transform(body.trimmingCharacters(in: .whitespaces), source) {
                output += replacement
            } else {
                output += source
            }
            index = text.index(after: close)
        }
        return output
    }
}

extension String {
    var migrationNonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
