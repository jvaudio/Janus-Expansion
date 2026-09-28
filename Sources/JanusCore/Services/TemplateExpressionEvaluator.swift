import Foundation

public enum TemplateValue: Equatable, Sendable {
    case number(Double), boolean(Bool), string(String), list([TemplateValue])

    public var stringValue: String {
        switch self {
        case .number(let value):
            if value.isFinite, value.rounded() == value, let integer = Int(exactly: value) {
                return String(integer)
            }
            return String(value)
        case .boolean(let value): return value ? "true" : "false"
        case .string(let value): return value
        case .list(let values): return values.map(\.stringValue).joined(separator: ", ")
        }
    }
    public var boolValue: Bool {
        switch self { case .boolean(let v): v; case .number(let v): v != 0; case .string(let v): !v.isEmpty && v != "false"; case .list(let v): !v.isEmpty }
    }
}

public enum TemplateExpressionError: Error, Equatable, LocalizedError {
    case invalid(String), unknownIdentifier(String), divisionByZero, depthLimit
    public var errorDescription: String? {
        switch self { case .invalid(let m): m; case .unknownIdentifier(let n): "Unknown identifier \(n)."; case .divisionByZero: "Division by zero."; case .depthLimit: "Expression nesting limit exceeded." }
    }
}

public enum TemplateExpressionEvaluator {
    public static func evaluate(_ expression: String, variables: [String: String], depthLimit: Int = 32) throws -> TemplateValue {
        var parser = Parser(expression, variables: variables, depthLimit: depthLimit)
        let value = try parser.expression()
        try parser.requireEnd()
        return value
    }
}

private struct Parser {
    enum Token: Equatable { case number(Double), string(String), identifier(String), symbol(String), end }
    var tokens: [Token]; var index = 0; let variables: [String: String]; let depthLimit: Int; var depth = 0
    init(_ source: String, variables: [String: String], depthLimit: Int) {
        self.tokens = Lexer.tokens(source); self.variables = variables; self.depthLimit = depthLimit
    }
    mutating func expression() throws -> TemplateValue { try or() }
    mutating func or() throws -> TemplateValue { var v = try and(); while take("||") { let r = try and(); v = .boolean(v.boolValue || r.boolValue) }; return v }
    mutating func and() throws -> TemplateValue { var v = try equality(); while take("&&") { let r = try equality(); v = .boolean(v.boolValue && r.boolValue) }; return v }
    mutating func equality() throws -> TemplateValue { var v = try comparison(); while true { if take("==") { v = .boolean(v.stringValue == (try comparison()).stringValue) } else if take("!=") { v = .boolean(v.stringValue != (try comparison()).stringValue) } else { return v } } }
    mutating func comparison() throws -> TemplateValue { var v = try term(); while true { var op: String?; for candidate in [">=", "<=", ">", "<"] where op == nil { if take(candidate) { op = candidate } }; guard let op else { return v }; let r = try term(); guard let a = number(v), let b = number(r) else { throw TemplateExpressionError.invalid("Comparison requires numbers.") }; v = .boolean(op == ">" ? a > b : op == "<" ? a < b : op == ">=" ? a >= b : a <= b) } }
    mutating func term() throws -> TemplateValue { var v = try factor(); while true { if take("+") { let r = try factor(); if let a = number(v), let b = number(r) { v = .number(a+b) } else { v = .string(v.stringValue+r.stringValue) } } else if take("-") { v = .number(try numeric(v, factor(), -)) } else { return v } } }
    mutating func factor() throws -> TemplateValue { var v = try unary(); while true { if take("*") { v = .number(try numeric(v, unary(), *)) } else if take("/") { let r = try unary(); guard number(r) != 0 else { throw TemplateExpressionError.divisionByZero }; v = .number(try numeric(v, r, /)) } else { return v } } }
    mutating func unary() throws -> TemplateValue {
        depth += 1
        defer { depth -= 1 }
        guard depth <= depthLimit else { throw TemplateExpressionError.depthLimit }
        if take("!") { return .boolean(!(try unary()).boolValue) }
        if take("-") {
            guard let value = number(try unary()) else {
                throw TemplateExpressionError.invalid("Unary minus requires a number.")
            }
            return .number(-value)
        }
        return try primary()
    }
    mutating func primary() throws -> TemplateValue {
        depth += 1; defer { depth -= 1 }; guard depth <= depthLimit else { throw TemplateExpressionError.depthLimit }
        let token = advance()
        switch token {
        case .number(let v): return .number(v)
        case .string(let v): return .string(v)
        case .identifier(let name):
            if name == "true" || name == "false" { return .boolean(name == "true") }
            if take("(") { var args: [TemplateValue] = []; if !take(")") { repeat { args.append(try expression()) } while take(","); try require(")") }; return try call(name, args) }
            guard let raw = variables[name] else { throw TemplateExpressionError.unknownIdentifier(name) }
            if let n = Double(raw) { return .number(n) }; if raw == "true" || raw == "false" { return .boolean(raw == "true") }; return .string(raw)
        case .symbol("("): let v = try expression(); try require(")"); return v
        case .symbol("["):
            var values: [TemplateValue] = []
            if !take("]") { repeat { values.append(try expression()) } while take(","); try require("]") }
            return .list(values)
        default: throw TemplateExpressionError.invalid("Expected a value.")
        }
    }
    func call(_ name: String, _ a: [TemplateValue]) throws -> TemplateValue {
        switch name {
        case "round": return .number(Foundation.round(try argNumber(a, 0)))
        case "floor": return .number(Foundation.floor(try argNumber(a, 0)))
        case "ceil": return .number(Foundation.ceil(try argNumber(a, 0)))
        case "length": return .number(Double(a.first?.stringValue.count ?? 0))
        case "upper": return .string(a.first?.stringValue.uppercased() ?? "")
        case "lower": return .string(a.first?.stringValue.lowercased() ?? "")
        case "trim": return .string(a.first?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        case "join": guard case .list(let values) = a.first else { throw TemplateExpressionError.invalid("join requires a list.") }; return .string(values.map(\.stringValue).joined(separator: a.count > 1 ? a[1].stringValue : ", "))
        case "formatNumber", "formatCurrency": let n = try argNumber(a, 0); let f = NumberFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.numberStyle = name == "formatCurrency" ? .currency : .decimal; if a.count > 1 { f.currencyCode = a[1].stringValue }; return .string(f.string(from: NSNumber(value: n)) ?? String(n))
        case "dateAdd":
            guard a.count >= 2,
                  let days = Double(a[1].stringValue),
                  days.isFinite,
                  let dayCount = Int(exactly: days),
                  let date = Self.iso.date(from: a[0].stringValue),
                  let result = Calendar(identifier: .gregorian).date(byAdding: .day, value: dayCount, to: date)
            else { throw TemplateExpressionError.invalid("dateAdd requires an ISO date and day count.") }
            return .string(Self.iso.string(from: result))
        default: throw TemplateExpressionError.invalid("Unknown function \(name).")
        }
    }
    func argNumber(_ args: [TemplateValue], _ i: Int) throws -> Double { guard args.indices.contains(i), let n = number(args[i]) else { throw TemplateExpressionError.invalid("Function requires a numeric argument.") }; return n }
    func number(_ v: TemplateValue) -> Double? { if case .number(let n) = v { return n }; return Double(v.stringValue) }
    func numeric(_ lhs: TemplateValue, _ rhs: @autoclosure () throws -> TemplateValue, _ op: (Double, Double)->Double) throws -> Double { guard let a = number(lhs), let b = number(try rhs()) else { throw TemplateExpressionError.invalid("Arithmetic requires numbers.") }; return op(a,b) }
    mutating func take(_ s: String) -> Bool { if tokens[index] == .symbol(s) { index += 1; return true }; return false }
    mutating func advance() -> Token { defer { index += 1 }; return tokens[index] }
    mutating func require(_ s: String) throws { guard take(s) else { throw TemplateExpressionError.invalid("Expected \(s).") } }
    mutating func requireEnd() throws { guard tokens[index] == .end else { throw TemplateExpressionError.invalid("Unexpected input.") } }
    static let iso: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT: 0); f.dateFormat = "yyyy-MM-dd"; return f }()
}

private enum Lexer {
    static func tokens(_ source: String) -> [Parser.Token] {
        var result: [Parser.Token] = []; var i = source.startIndex
        while i < source.endIndex {
            if source[i].isWhitespace { i = source.index(after: i); continue }
            if source[i].isNumber { let start=i; while i < source.endIndex && (source[i].isNumber || source[i] == ".") { i=source.index(after:i) }; result.append(.number(Double(source[start..<i]) ?? 0)); continue }
            if source[i].isLetter || source[i] == "_" { let start=i; while i < source.endIndex && (source[i].isLetter || source[i].isNumber || source[i] == "_" || source[i] == ".") { i=source.index(after:i) }; result.append(.identifier(String(source[start..<i]))); continue }
            if source[i] == "\"" { i=source.index(after:i); let start=i; while i < source.endIndex && source[i] != "\"" { i=source.index(after:i) }; result.append(.string(String(source[start..<i]))); if i < source.endIndex { i=source.index(after:i) }; continue }
            let next = source.index(after:i); if next < source.endIndex { let pair=String(source[i...next]); if ["==","!=",">=","<=","&&","||"].contains(pair) { result.append(.symbol(pair)); i=source.index(after:next); continue } }
            result.append(.symbol(String(source[i]))); i=next
        }
        result.append(.end); return result
    }
}
