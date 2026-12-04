import Foundation

/// SVG path data to outlines. y flips, because SVG's y runs down and a shape's y runs up.
enum SVGPathData {
    /// Parsing stops at this much text and this many command steps.
    static let maximumLength = 20000
    static let maximumSteps = 20000

    private enum Token: Equatable {
        case letter(UInt8)
        case number(Double)
    }

    /// A single letter, or a number with an optional leading `-`, digits and decimals, and a lowercase `e` exponent.
    /// Anything else, including commas, spaces and a leading `+`, separates tokens.
    private static func tokens(_ data: String) -> [Token] {
        let units = Array(data.utf16.prefix(maximumLength))
        var out: [Token] = []
        var index = 0
        func isDigit(_ i: Int) -> Bool { i < units.count && units[i] >= 0x30 && units[i] <= 0x39 }

        /// The end of a number starting at `start`, or nil when no number starts there.
        func numberEnd(_ start: Int) -> Int? {
            var i = start
            if i < units.count, units[i] == 0x2D { i += 1 }
            if isDigit(i) {
                while isDigit(i) { i += 1 }
                if i < units.count, units[i] == 0x2E {
                    i += 1
                    while isDigit(i) { i += 1 }
                }
            } else if i < units.count, units[i] == 0x2E, isDigit(i + 1) {
                i += 1
                while isDigit(i) { i += 1 }
            } else {
                return nil
            }
            if i < units.count, units[i] == 0x65 {
                var e = i + 1
                if e < units.count, units[e] == 0x2B || units[e] == 0x2D { e += 1 }
                if isDigit(e) {
                    while isDigit(e) { e += 1 }
                    i = e
                }
            }
            return i
        }

        while index < units.count {
            let unit = units[index]
            if (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A) {
                out.append(.letter(UInt8(unit)))
                index += 1
            } else if let end = numberEnd(index) {
                let text = String(decoding: units[index..<end], as: UTF16.self)
                out.append(.number(parseDecimal(text)))
                index = end
            } else {
                index += 1
            }
        }
        return out
    }

    /// Fills `collector` from `data`, scaling by `unit`.
    static func parse(_ data: String, unit: Double, into collector: inout OutlineCollector) throws {
        let tokens = tokens(data)
        var index = 0
        var command: UInt8 = 0
        var x = 0.0, y = 0.0
        var startX = 0.0, startY = 0.0
        var lastControlX: Double?, lastControlY: Double?
        var lastClass: UInt8 = 0

        func scaled(_ px: Double, _ py: Double) -> Vec2 { Vec2(px * unit, -py * unit) }

        func nextNumber() -> Double {
            defer { index += 1 }
            guard index < tokens.count, case .number(let value) = tokens[index] else { return .nan }
            return value
        }

        func isNumberNext() -> Bool {
            guard index < tokens.count, case .number = tokens[index] else { return false }
            return true
        }

        var steps = 0
        while index < tokens.count, steps < maximumSteps {
            steps += 1
            if case .letter(let letter) = tokens[index] {
                command = letter
                index += 1
            } else if command == 0 {
                index += 1
                continue
            }
            let relative = command >= 0x61
            let upper = relative ? command - 0x20 : command
            func absoluteX(_ value: Double) -> Double { relative ? x + value : value }
            func absoluteY(_ value: Double) -> Double { relative ? y + value : value }

            if upper == UInt8(ascii: "Z") {
                if collector.hasCurrentPath {
                    try collector.editCurrent("closePath") { try $0.closePath() }
                }
                x = startX
                y = startY
                lastClass = upper
                continue
            }
            guard isNumberNext() else { continue }

            switch upper {
            case UInt8(ascii: "M"):
                x = absoluteX(nextNumber())
                y = absoluteY(nextNumber())
                startX = x
                startY = y
                collector.moveTo(scaled(x, y))
                command = relative ? UInt8(ascii: "l") : UInt8(ascii: "L")
                lastClass = upper
            case UInt8(ascii: "L"):
                x = absoluteX(nextNumber())
                y = absoluteY(nextNumber())
                try collector.editCurrent("lineTo") { $0.lineTo(scaled(x, y)) }
                lastClass = UInt8(ascii: "L")
            case UInt8(ascii: "H"):
                x = absoluteX(nextNumber())
                try collector.editCurrent("lineTo") { $0.lineTo(scaled(x, y)) }
                lastClass = UInt8(ascii: "L")
            case UInt8(ascii: "V"):
                y = absoluteY(nextNumber())
                try collector.editCurrent("lineTo") { $0.lineTo(scaled(x, y)) }
                lastClass = UInt8(ascii: "L")
            case UInt8(ascii: "C"), UInt8(ascii: "S"):
                let control1X: Double, control1Y: Double
                if upper == UInt8(ascii: "C") {
                    control1X = absoluteX(nextNumber())
                    control1Y = absoluteY(nextNumber())
                } else if lastClass == UInt8(ascii: "C"), let lastX = lastControlX, let lastY = lastControlY {
                    control1X = 2 * x - lastX
                    control1Y = 2 * y - lastY
                } else {
                    control1X = x
                    control1Y = y
                }
                let control2X = absoluteX(nextNumber()), control2Y = absoluteY(nextNumber())
                let endX = absoluteX(nextNumber()), endY = absoluteY(nextNumber())
                try collector.editCurrent("bezierCurveTo") {
                    $0.cubicTo(scaled(control1X, control1Y), scaled(control2X, control2Y), scaled(endX, endY))
                }
                lastControlX = control2X
                lastControlY = control2Y
                x = endX
                y = endY
                lastClass = UInt8(ascii: "C")
            case UInt8(ascii: "Q"), UInt8(ascii: "T"):
                let controlX: Double, controlY: Double
                if upper == UInt8(ascii: "Q") {
                    controlX = absoluteX(nextNumber())
                    controlY = absoluteY(nextNumber())
                } else if lastClass == UInt8(ascii: "Q"), let lastX = lastControlX, let lastY = lastControlY {
                    controlX = 2 * x - lastX
                    controlY = 2 * y - lastY
                } else {
                    controlX = x
                    controlY = y
                }
                let endX = absoluteX(nextNumber()), endY = absoluteY(nextNumber())
                try collector.editCurrent("quadraticCurveTo") { $0.quadraticTo(scaled(controlX, controlY), scaled(endX, endY)) }
                lastControlX = controlX
                lastControlY = controlY
                x = endX
                y = endY
                lastClass = UInt8(ascii: "Q")
            case UInt8(ascii: "A"):
                let rx = abs(nextNumber()), ry = abs(nextNumber())
                let rotation = nextNumber() * Double.pi / 180
                let large = nextNumber(), sweep = nextNumber()
                let endX = absoluteX(nextNumber()), endY = absoluteY(nextNumber())
                try collector.editCurrent("bezierCurveTo") {
                    addArc(to: &$0, fromX: x, fromY: y, rx: rx, ry: ry, rotation: rotation,
                           large: large != 0 && !large.isNaN, sweep: sweep != 0 && !sweep.isNaN,
                           toX: endX, toY: endY, scaled: scaled)
                }
                x = endX
                y = endY
                lastClass = UInt8(ascii: "A")
            default:
                index += 1
            }
            if !x.isFinite || !y.isFinite { break }
        }
    }

    /// SVG's endpoint arc through its center parameterization, as cubic segments of at most a quarter turn. A zero
    /// radius is a line. Radii too small to reach are scaled up by √λ.
    private static func addArc(to path: inout OutlinePath, fromX x1: Double, fromY y1: Double, rx requestedRX: Double, ry requestedRY: Double,
                               rotation: Double, large: Bool, sweep: Bool, toX x2: Double, toY y2: Double,
                               scaled: (Double, Double) -> Vec2) {
        var rx = requestedRX, ry = requestedRY
        if rx == 0 || rx.isNaN || ry == 0 || ry.isNaN {
            path.lineTo(scaled(x2, y2))
            return
        }
        let cosine = cos(rotation), sine = sin(rotation)
        let dx = (x1 - x2) / 2, dy = (y1 - y2) / 2
        let x1p = cosine * dx + sine * dy
        let y1p = -sine * dx + cosine * dy
        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1 {
            let grow = lambda.squareRoot()
            rx *= grow
            ry *= grow
        }
        let sign: Double = large == sweep ? -1 : 1
        let numerator = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p
        let denominator = rx * rx * y1p * y1p + ry * ry * x1p * x1p
        let ratio = jsMax(0, numerator / (denominator == 0 || denominator.isNaN ? 1 : denominator))
        let coefficient = sign * ratio.squareRoot()
        let cxp = coefficient * (rx * y1p) / ry
        let cyp = coefficient * -(ry * x1p) / rx
        let cx = cosine * cxp - sine * cyp + (x1 + x2) / 2
        let cy = sine * cxp + cosine * cyp + (y1 + y2) / 2

        func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let startAngle = angle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
        var delta = angle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
        if !sweep && delta > 0 {
            delta -= 2 * Double.pi
        } else if sweep && delta < 0 {
            delta += 2 * Double.pi
        }
        let segments = jsMax(1, (abs(delta) / (Double.pi / 2)).rounded(.up))
        guard !segments.isNaN else { return }
        let count = Int(segments)
        let step = delta / segments
        let k = 4.0 / 3.0 * tan(step / 4)

        func point(_ t: Double) -> Vec2 {
            Vec2(cx + rx * cos(t) * cosine - ry * sin(t) * sine, cy + rx * cos(t) * sine + ry * sin(t) * cosine)
        }
        func derivative(_ t: Double) -> Vec2 {
            Vec2(-rx * sin(t) * cosine - ry * cos(t) * sine, -rx * sin(t) * sine + ry * cos(t) * cosine)
        }
        for segment in 0..<count {
            let a = startAngle + Double(segment) * step
            let b = a + step
            let pa = point(a), pb = point(b), da = derivative(a), db = derivative(b)
            path.cubicTo(scaled(pa.x + k * da.x, pa.y + k * da.y), scaled(pb.x - k * db.x, pb.y - k * db.y), scaled(pb.x, pb.y))
        }
    }
}
