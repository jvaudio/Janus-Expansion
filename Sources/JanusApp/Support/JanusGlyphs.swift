import SwiftUI

/// The prototype's custom 16×16 line icons, drawn from their SVG path data so they match exactly.
enum JanusGlyph {
    /// Save Selection as Snippet: a corner-bracket frame with a plus.
    case capture
    /// Rewrite Selection: three lines and a pencil.
    case rewrite
    /// Template Builder pill: two bars and a plus.
    case templateBuilder
    /// Smart collection funnel.
    case funnel
    /// Recently Deleted.
    case trash
    /// Filled star for pinned snippets.
    case star
    /// Undo the last expansion.
    case undo
    /// Accent arrow in chips and compatibility rows.
    case arrowRight
    /// Backup archive box.
    case archive
    /// Week picker header.
    case calendar

    fileprivate var elements: [GlyphElement] {
        switch self {
        case .capture:
            [.stroke("M5.5 2.5h-2a1 1 0 0 0-1 1v2M10.5 2.5h2a1 1 0 0 1 1 1v2M5.5 13.5h-2a1 1 0 0 1-1-1v-2M10.5 13.5h2a1 1 0 0 0 1-1v-2M8 5.5v5M5.5 8h5", width: 1.4)]
        case .rewrite:
            [
                .stroke("M2.5 4h7M2.5 7.5h5M2.5 11h3.5", width: 1.4),
                .stroke("m9 13 .6-2.2 3.6-3.6a1.1 1.1 0 0 1 1.6 1.6l-3.6 3.6Z", width: 1.3)
            ]
        case .templateBuilder:
            [
                .rect(CGRect(x: 2, y: 2.5, width: 12, height: 4), radius: 1.3, width: 1.4),
                .rect(CGRect(x: 2, y: 9.5, width: 7, height: 4), radius: 1.3, width: 1.4),
                .stroke("M12 9.5v4M10 11.5h4", width: 1.4)
            ]
        case .funnel:
            [.stroke("M2.5 3.5h11l-4.2 5v4l-2.6 1.2V8.5Z", width: 1.35)]
        case .trash:
            [.stroke("M3 4.5h10M6.5 4.5V3h3v1.5M4.5 4.5l.6 8.3a1 1 0 0 0 1 .9h3.8a1 1 0 0 0 1-.9l.6-8.3", width: 1.35)]
        case .star:
            [.fill("M8 1.8l1.9 3.9 4.3.6-3.1 3 .7 4.3L8 11.6l-3.8 2 .7-4.3-3.1-3 4.3-.6Z")]
        case .undo:
            [
                .stroke("M5.5 4 2.5 7l3 3", width: 1.5),
                .stroke("M2.8 7H10a3.5 3.5 0 0 1 0 7H7", width: 1.5)
            ]
        case .arrowRight:
            [.stroke("M3 8h9M8.5 4.5 12 8l-3.5 3.5", width: 1.6)]
        case .archive:
            [
                .rect(CGRect(x: 2, y: 3, width: 12, height: 3.5), radius: 1, width: 1.3),
                .stroke("M3 6.5V12a1 1 0 0 0 1 1h8a1 1 0 0 0 1-1V6.5M6.5 9h3", width: 1.3)
            ]
        case .calendar:
            [
                .rect(CGRect(x: 2, y: 3, width: 12, height: 11), radius: 2, width: 1.4),
                .stroke("M2 6.5h12M5.5 1.8v2.4M10.5 1.8v2.4", width: 1.4)
            ]
        }
    }
}

private enum GlyphElement {
    case stroke(String, width: CGFloat)
    case fill(String)
    case rect(CGRect, radius: CGFloat, width: CGFloat)
}

/// Draws a `JanusGlyph` at `size` points in the current foreground color.
struct JanusGlyphView: View {
    var glyph: JanusGlyph
    var size: CGFloat

    var body: some View {
        Canvas { context, canvasSize in
            let scale = canvasSize.width / 16
            let transform = CGAffineTransform(scaleX: scale, y: scale)
            for element in glyph.elements {
                switch element {
                case let .stroke(data, width):
                    let path = SVGPathParser.path(data).applying(transform)
                    context.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: width * scale, lineCap: .round, lineJoin: .round))
                case let .fill(data):
                    context.fill(SVGPathParser.path(data).applying(transform), with: .foreground)
                case let .rect(rect, radius, width):
                    let path = Path(roundedRect: rect, cornerRadius: radius).applying(transform)
                    context.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: width * scale))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A small SVG path-data parser: M, L, H, V, C, A, and Z, absolute and relative.
enum SVGPathParser {
    static func path(_ data: String) -> Path {
        var path = Path()
        var tokens = Tokenizer(data)
        var current = CGPoint.zero
        var start = CGPoint.zero
        var command: Character = "M"

        while let next = tokens.nextCommandOrNumber() {
            if case let .command(character) = next {
                command = character
                if character == "Z" || character == "z" {
                    path.closeSubpath()
                    current = start
                    continue
                }
            } else {
                tokens.pushBack()
            }

            let isRelative = command.isLowercase
            let base = isRelative ? current : .zero
            switch command.uppercased().first ?? "M" {
            case "M":
                guard let x = tokens.number(), let y = tokens.number() else { return path }
                current = CGPoint(x: base.x + x, y: base.y + y)
                start = current
                path.move(to: current)
                // Further pairs after a move are implicit line-tos.
                command = isRelative ? "l" : "L"
            case "L":
                guard let x = tokens.number(), let y = tokens.number() else { return path }
                current = CGPoint(x: base.x + x, y: base.y + y)
                path.addLine(to: current)
            case "H":
                guard let x = tokens.number() else { return path }
                current = CGPoint(x: (isRelative ? current.x : 0) + x, y: current.y)
                path.addLine(to: current)
            case "V":
                guard let y = tokens.number() else { return path }
                current = CGPoint(x: current.x, y: (isRelative ? current.y : 0) + y)
                path.addLine(to: current)
            case "C":
                guard let x1 = tokens.number(), let y1 = tokens.number(),
                      let x2 = tokens.number(), let y2 = tokens.number(),
                      let x = tokens.number(), let y = tokens.number() else { return path }
                let end = CGPoint(x: base.x + x, y: base.y + y)
                path.addCurve(
                    to: end,
                    control1: CGPoint(x: base.x + x1, y: base.y + y1),
                    control2: CGPoint(x: base.x + x2, y: base.y + y2)
                )
                current = end
            case "A":
                guard let rx = tokens.number(), let ry = tokens.number(), let rotation = tokens.number(),
                      let largeArc = tokens.flag(), let sweep = tokens.flag(),
                      let x = tokens.number(), let y = tokens.number() else { return path }
                let end = CGPoint(x: base.x + x, y: base.y + y)
                addArc(to: &path, from: current, to: end, rx: rx, ry: ry, rotation: rotation, largeArc: largeArc, sweep: sweep)
                current = end
            default:
                return path
            }
        }
        return path
    }

    /// SVG endpoint arcs converted to cubic Béziers (rotation is ignored; the glyphs use none).
    private static func addArc(
        to path: inout Path,
        from p0: CGPoint,
        to p1: CGPoint,
        rx rawRX: CGFloat,
        ry rawRY: CGFloat,
        rotation: CGFloat,
        largeArc: Bool,
        sweep: Bool
    ) {
        var rx = abs(rawRX)
        var ry = abs(rawRY)
        guard rx > 0, ry > 0, p0 != p1 else {
            path.addLine(to: p1)
            return
        }
        let dx = (p0.x - p1.x) / 2
        let dy = (p0.y - p1.y) / 2
        let lambda = (dx * dx) / (rx * rx) + (dy * dy) / (ry * ry)
        if lambda > 1 {
            rx *= sqrt(lambda)
            ry *= sqrt(lambda)
        }
        let numerator = rx * rx * ry * ry - rx * rx * dy * dy - ry * ry * dx * dx
        let denominator = rx * rx * dy * dy + ry * ry * dx * dx
        var coefficient = sqrt(max(0, numerator / denominator))
        if largeArc == sweep { coefficient = -coefficient }
        let cxPrime = coefficient * rx * dy / ry
        let cyPrime = -coefficient * ry * dx / rx
        let center = CGPoint(x: cxPrime + (p0.x + p1.x) / 2, y: cyPrime + (p0.y + p1.y) / 2)

        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let sign: CGFloat = ux * vy - uy * vx < 0 ? -1 : 1
            let dot = (ux * vx + uy * vy) / (hypot(ux, uy) * hypot(vx, vy))
            return sign * acos(min(1, max(-1, dot)))
        }
        let startAngle = angle(1, 0, (dx - cxPrime) / rx, (dy - cyPrime) / ry)
        var delta = angle((dx - cxPrime) / rx, (dy - cyPrime) / ry, (-dx - cxPrime) / rx, (-dy - cyPrime) / ry)
        if !sweep, delta > 0 { delta -= 2 * .pi }
        if sweep, delta < 0 { delta += 2 * .pi }

        let segments = max(1, Int(ceil(abs(delta) / (.pi / 2))))
        let step = delta / CGFloat(segments)
        var theta = startAngle
        for _ in 0..<segments {
            let alpha = 4 / 3 * tan(step / 4)
            let cos1 = cos(theta), sin1 = sin(theta)
            let cos2 = cos(theta + step), sin2 = sin(theta + step)
            let q1 = CGPoint(x: center.x + rx * cos1, y: center.y + ry * sin1)
            let q2 = CGPoint(x: center.x + rx * cos2, y: center.y + ry * sin2)
            path.addCurve(
                to: q2,
                control1: CGPoint(x: q1.x - alpha * rx * sin1, y: q1.y + alpha * ry * cos1),
                control2: CGPoint(x: q2.x + alpha * rx * sin2, y: q2.y - alpha * ry * cos2)
            )
            theta += step
        }
    }

    private struct Tokenizer {
        enum Token {
            case command(Character)
            case number(CGFloat)
        }

        private let characters: [Character]
        private var index = 0
        private var lastIndex = 0

        init(_ data: String) {
            characters = Array(data)
        }

        mutating func nextCommandOrNumber() -> Token? {
            skipSeparators()
            lastIndex = index
            guard index < characters.count else { return nil }
            let character = characters[index]
            if character.isLetter {
                index += 1
                return .command(character)
            }
            return number().map { .number($0) }
        }

        mutating func pushBack() {
            index = lastIndex
        }

        mutating func flag() -> Bool? {
            skipSeparators()
            guard index < characters.count else { return nil }
            let character = characters[index]
            guard character == "0" || character == "1" else { return nil }
            index += 1
            return character == "1"
        }

        mutating func number() -> CGFloat? {
            skipSeparators()
            var text = ""
            var sawDot = false
            var sawExponent = false
            while index < characters.count {
                let character = characters[index]
                if character.isNumber {
                    text.append(character)
                } else if character == "." , !sawDot, !sawExponent {
                    sawDot = true
                    text.append(character)
                } else if character == "-" || character == "+" {
                    guard text.isEmpty || text.last == "e" else { break }
                    text.append(character)
                } else if character == "e", !sawExponent, !text.isEmpty {
                    sawExponent = true
                    text.append(character)
                } else {
                    break
                }
                index += 1
            }
            return Double(text).map { CGFloat($0) }
        }

        private mutating func skipSeparators() {
            while index < characters.count, characters[index] == " " || characters[index] == "," {
                index += 1
            }
        }
    }
}
