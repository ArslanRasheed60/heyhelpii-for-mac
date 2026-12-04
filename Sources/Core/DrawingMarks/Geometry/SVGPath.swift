import CoreGraphics
import Foundation

/// SVG path data parsed, flattened and measured: the `pathLength`, `pathPoint` and `pathBox` a host answers.
///
/// Segments are move, line, quad, cubic and close; arcs become cubics
/// of at most a quarter turn; a curve flattens to `clamp(ceil(control polygon length / 0.5), 16, 1024)` parts, equal in its parameter; the box is
/// Core Graphics' tight path box.
public struct SVGPath: Sendable, Hashable {
    public enum Segment: Sendable, Hashable {
        case move(CGPoint)
        case line(CGPoint)
        case quad(CGPoint, CGPoint)
        case cubic(CGPoint, CGPoint, CGPoint)
        case close
    }

    public let segments: [Segment]
    private let runs: [Run]
    private let firstPoint: CGPoint?
    public let length: Double

    private struct Run: Sendable, Hashable {
        var from: CGPoint
        var to: CGPoint
        var along: Double
        var length: Double
    }

    private static func curveParts(_ control: [CGPoint]) -> Int {
        let parts = (HandGeometry.length(control) / 0.5).rounded(.up)
        return Swift.max(16, Swift.min(1024, parts.isFinite ? Int(Swift.min(parts, 1_000_000)) : 1024))
    }

    public init(_ d: String) {
        segments = SVGPath.parse(d)
        var runs: [Run] = []
        var along = 0.0
        var current = CGPoint.zero
        var start = CGPoint.zero
        var first: CGPoint?
        let add = { (to: CGPoint) in
            if first == nil { first = current }
            let length = hypot(Double(to.x - current.x), Double(to.y - current.y))
            if length > 0 {
                runs.append(Run(from: current, to: to, along: along, length: length))
                along += length
            }
            current = to
        }
        for segment in segments {
            switch segment {
            case .move(let p):
                current = p
                start = p
            case .line(let p):
                add(p)
            case .quad(let c, let p):
                let p0 = current
                let n = SVGPath.curveParts([p0, c, p])
                for i in 1...n {
                    let t = Double(i) / Double(n), u = 1 - t
                    add(CGPoint(x: u * u * Double(p0.x) + u * 2 * t * Double(c.x) + t * t * Double(p.x),
                                y: u * u * Double(p0.y) + u * 2 * t * Double(c.y) + t * t * Double(p.y)))
                }
            case .cubic(let c1, let c2, let p):
                let p0 = current
                let n = SVGPath.curveParts([p0, c1, c2, p])
                for i in 1...n {
                    let t = Double(i) / Double(n), u = 1 - t
                    let a = u * u * u, b = u * 3 * u * t, c = u * 3 * t * t, e = t * t * t
                    add(CGPoint(x: a * Double(p0.x) + b * Double(c1.x) + c * Double(c2.x) + e * Double(p.x),
                                y: a * Double(p0.y) + b * Double(c1.y) + c * Double(c2.y) + e * Double(p.y)))
                }
            case .close:
                add(start)
            }
        }
        if first == nil, case .move(let p)? = segments.first { first = p }
        firstPoint = first
        self.runs = runs
        length = along
    }

    /// `getPointAtLength`: the first point at or before 0, the last at or past the end, jumping across moves.
    public func point(atLength target: Double) -> CGPoint {
        guard let first = runs.first, let last = runs.last else { return firstPoint ?? .zero }
        if target <= 0 { return first.from }
        if target >= length { return last.to }
        var lo = 0, hi = runs.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if target < runs[mid].along { hi = mid - 1 } else { lo = mid }
        }
        let run = runs[lo]
        return MarkMath.along(run.from, run.to, (target - run.along) / run.length)
    }

    /// `n + 1` equal-arc samples, `i/n` of the total length.
    public func samples(_ n: Int = 120) -> [CGPoint] {
        (0...n).map { point(atLength: length * Double($0) / Double(n)) }
    }

    /// The path as Core Graphics draws it.
    public var cgPath: CGPath {
        let path = CGMutablePath()
        for segment in segments {
            switch segment {
            case .move(let p): path.move(to: p)
            case .line(let p): path.addLine(to: p)
            case .quad(let c, let p): path.addQuadCurve(to: p, control: c)
            case .cubic(let c1, let c2, let p): path.addCurve(to: p, control1: c1, control2: c2)
            case .close: path.closeSubpath()
            }
        }
        return path
    }

    /// `pathBox`: Core Graphics' tight box, nil for an empty path.
    public var bounds: Box? {
        let path = cgPath
        guard !path.isEmpty else { return nil }
        let b = path.boundingBoxOfPath
        return Box(Double(b.origin.x), Double(b.origin.y), Double(b.size.width), Double(b.size.height))
    }

    private static func parse(_ d: String) -> [Segment] {
        var scanner = PathScanner(d)
        var out: [Segment] = []
        var current = CGPoint.zero
        var start = CGPoint.zero
        var lastCubicControl: CGPoint?
        var lastQuadControl: CGPoint?
        var command: UInt8 = 0
        while let next = scanner.nextCommand(previous: command) {
            command = next
            let relative = command >= 97
            let upper = relative ? command - 32 : command
            let origin = relative ? current : .zero
            let shifted = { (x: Double, y: Double) in CGPoint(x: Double(origin.x) + x, y: Double(origin.y) + y) }
            var resetsCubic = true, resetsQuad = true
            switch upper {
            case 77:
                guard let x = scanner.number(), let y = scanner.number() else { return out }
                current = shifted(x, y)
                start = current
                out.append(.move(current))
                command = relative ? 108 : 76
            case 76:
                guard let x = scanner.number(), let y = scanner.number() else { return out }
                current = shifted(x, y)
                out.append(.line(current))
            case 72:
                guard let x = scanner.number() else { return out }
                current = CGPoint(x: Double(origin.x) + x, y: Double(current.y))
                out.append(.line(current))
            case 86:
                guard let y = scanner.number() else { return out }
                current = CGPoint(x: Double(current.x), y: Double(origin.y) + y)
                out.append(.line(current))
            case 67:
                guard let a = scanner.number(), let b = scanner.number(), let c = scanner.number(), let e = scanner.number(), let x = scanner.number(), let y = scanner.number() else { return out }
                let c2 = shifted(c, e)
                let p = shifted(x, y)
                out.append(.cubic(shifted(a, b), c2, p))
                lastCubicControl = c2
                resetsCubic = false
                current = p
            case 83:
                guard let c = scanner.number(), let e = scanner.number(), let x = scanner.number(), let y = scanner.number() else { return out }
                let c1 = lastCubicControl.map { CGPoint(x: 2 * Double(current.x) - Double($0.x), y: 2 * Double(current.y) - Double($0.y)) } ?? current
                let c2 = shifted(c, e)
                let p = shifted(x, y)
                out.append(.cubic(c1, c2, p))
                lastCubicControl = c2
                resetsCubic = false
                current = p
            case 81:
                guard let a = scanner.number(), let b = scanner.number(), let x = scanner.number(), let y = scanner.number() else { return out }
                let c = shifted(a, b)
                let p = shifted(x, y)
                out.append(.quad(c, p))
                lastQuadControl = c
                resetsQuad = false
                current = p
            case 84:
                guard let x = scanner.number(), let y = scanner.number() else { return out }
                let c = lastQuadControl.map { CGPoint(x: 2 * Double(current.x) - Double($0.x), y: 2 * Double(current.y) - Double($0.y)) } ?? current
                let p = shifted(x, y)
                out.append(.quad(c, p))
                lastQuadControl = c
                resetsQuad = false
                current = p
            case 65:
                guard let rx = scanner.number(), let ry = scanner.number(), let rotation = scanner.number(), let large = scanner.flag(), let sweep = scanner.flag(), let x = scanner.number(), let y = scanner.number() else { return out }
                let p = shifted(x, y)
                out.append(contentsOf: arc(from: current, to: p, rx: rx, ry: ry, rotation: rotation, large: large, sweep: sweep))
                current = p
            case 90:
                out.append(.close)
                current = start
            default:
                return out
            }
            if resetsCubic { lastCubicControl = nil }
            if resetsQuad { lastQuadControl = nil }
        }
        return out
    }

    /// The SVG implementation note's centre parameterization, split into cubics of at most a quarter turn.
    private static func arc(from p0: CGPoint, to p1: CGPoint, rx rawRx: Double, ry rawRy: Double, rotation: Double, large: Bool, sweep: Bool) -> [Segment] {
        if p0 == p1 { return [] }
        var rx = abs(rawRx), ry = abs(rawRy)
        if rx == 0 || ry == 0 { return [.line(p1)] }
        let phi = rotation * Double.pi / 180
        let cosPhi = cos(phi), sinPhi = sin(phi)
        let hx = Double(p0.x - p1.x) / 2, hy = Double(p0.y - p1.y) / 2
        let x1 = cosPhi * hx + sinPhi * hy, y1 = -sinPhi * hx + cosPhi * hy
        let scale = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
        if scale > 1 {
            rx *= scale.squareRoot()
            ry *= scale.squareRoot()
        }
        let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
        let root = (large == sweep ? -1.0 : 1.0) * Swift.max(0, numerator / denominator).squareRoot()
        let cxp = root * rx * y1 / ry, cyp = -root * ry * x1 / rx
        let cx = cosPhi * cxp - sinPhi * cyp + Double(p0.x + p1.x) / 2
        let cy = sinPhi * cxp + cosPhi * cyp + Double(p0.y + p1.y) / 2
        let theta0 = atan2((y1 - cyp) / ry, (x1 - cxp) / rx)
        var delta = atan2((-y1 - cyp) / ry, (-x1 - cxp) / rx) - theta0
        if sweep, delta < 0 { delta += 2 * Double.pi }
        if !sweep, delta > 0 { delta -= 2 * Double.pi }
        let pieces = Swift.max(1, Int(ceil(abs(delta) / (Double.pi / 2))))
        let step = delta / Double(pieces)
        let k = 4.0 / 3 * tan(step / 4)
        let map = { (x: Double, y: Double) in CGPoint(x: cx + cosPhi * rx * x - sinPhi * ry * y, y: cy + sinPhi * rx * x + cosPhi * ry * y) }
        return (0..<pieces).map { i in
            let a = theta0 + Double(i) * step, b = a + step
            let end = i == pieces - 1 ? p1 : map(cos(b), sin(b))
            return .cubic(map(cos(a) - k * sin(a), sin(a) + k * cos(a)), map(cos(b) + k * sin(b), sin(b) - k * cos(b)), end)
        }
    }
}

private struct PathScanner {
    private let bytes: [UInt8]
    private var i = 0

    init(_ d: String) { bytes = Array(d.utf8) }

    private mutating func skipSeparators() {
        while i < bytes.count, bytes[i] == 32 || bytes[i] == 44 || bytes[i] == 9 || bytes[i] == 10 || bytes[i] == 13 || bytes[i] == 12 { i += 1 }
    }

    /// The next command letter, or the previous one repeating when a number follows it.
    mutating func nextCommand(previous: UInt8) -> UInt8? {
        skipSeparators()
        guard i < bytes.count else { return nil }
        let c = bytes[i]
        if (c >= 65 && c <= 90) || (c >= 97 && c <= 122) {
            i += 1
            return c
        }
        if previous == 0 || previous == 90 || previous == 122 { return nil }
        return previous
    }

    mutating func number() -> Double? {
        skipSeparators()
        let start = i
        var j = i
        if j < bytes.count, bytes[j] == 43 || bytes[j] == 45 { j += 1 }
        var digits = 0
        while j < bytes.count, bytes[j] >= 48, bytes[j] <= 57 {
            j += 1
            digits += 1
        }
        if j < bytes.count, bytes[j] == 46 {
            j += 1
            while j < bytes.count, bytes[j] >= 48, bytes[j] <= 57 {
                j += 1
                digits += 1
            }
        }
        guard digits > 0 else { return nil }
        if j < bytes.count, bytes[j] == 101 || bytes[j] == 69 {
            var k = j + 1
            if k < bytes.count, bytes[k] == 43 || bytes[k] == 45 { k += 1 }
            if k < bytes.count, bytes[k] >= 48, bytes[k] <= 57 {
                while k < bytes.count, bytes[k] >= 48, bytes[k] <= 57 { k += 1 }
                j = k
            }
        }
        i = j
        return Double(String(decoding: bytes[start..<j], as: UTF8.self))
    }

    /// An arc flag: exactly one digit, which may run straight into the next number.
    mutating func flag() -> Bool? {
        skipSeparators()
        guard i < bytes.count, bytes[i] == 48 || bytes[i] == 49 else { return nil }
        defer { i += 1 }
        return bytes[i] == 49
    }
}
