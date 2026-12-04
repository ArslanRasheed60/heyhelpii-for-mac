import CoreGraphics
import Foundation

/// One drawable outline in rig space (320 by 400, y down). Value type so data stays free of live paths.
public enum PortraitShape: Sendable, Equatable {
    /// Absolute `M L Q C Z` text.
    case path(String)
    case ellipse(CGFloat, CGFloat, CGFloat, CGFloat)
    case roundedRect(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)
    /// Flat `x y` list closed with a line.
    case polygon([CGFloat])
    /// Flat `x y` list left open.
    case polyline([CGFloat])
    /// Each vertex replaced by a quad pulled in by `radius`, closed.
    case roundedPolygon([CGFloat], radius: CGFloat)
    /// Bumpy closed curve through `8 * lobes` samples.
    case blob(cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat, bump: CGFloat, lobes: Int)
    /// Storybook leaf anchored at (x, y).
    case leaf(x: CGFloat, y: CGFloat)

    public var cgPath: CGPath {
        switch self {
        case .path(let text):
            return PortraitPathParser.path(from: text)
        case .ellipse(let x, let y, let w, let h):
            return CGPath(ellipseIn: CGRect(x: x, y: y, width: w, height: h), transform: nil)
        case .roundedRect(let x, let y, let w, let h, let r):
            return CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
        case .polygon(let values):
            let path = Self.lines(values)
            path.closeSubpath()
            return path
        case .polyline(let values):
            return Self.lines(values)
        case .roundedPolygon(let values, let radius):
            return Self.roundedPolygon(values, radius: radius)
        case .blob(let cx, let cy, let rx, let ry, let bump, let lobes):
            return Self.blob(cx: cx, cy: cy, rx: rx, ry: ry, bump: bump, lobes: lobes)
        case .leaf(let x, let y):
            let path = CGMutablePath()
            path.move(to: CGPoint(x: x, y: y + 26))
            path.addQuadCurve(to: CGPoint(x: x + 30, y: y), control: CGPoint(x: x - 8, y: y))
            path.addQuadCurve(to: CGPoint(x: x, y: y + 26), control: CGPoint(x: x + 37, y: y + 31))
            path.closeSubpath()
            return path
        }
    }

    private static func lines(_ values: [CGFloat]) -> CGMutablePath {
        let path = CGMutablePath()
        guard values.count >= 2 else { return path }
        path.move(to: CGPoint(x: values[0], y: values[1]))
        for index in stride(from: 2, to: values.count - 1, by: 2) {
            path.addLine(to: CGPoint(x: values[index], y: values[index + 1]))
        }
        return path
    }

    private static func roundedPolygon(_ values: [CGFloat], radius: CGFloat) -> CGPath {
        let points = stride(from: 0, to: values.count - 1, by: 2).map { CGPoint(x: values[$0], y: values[$0 + 1]) }
        let path = CGMutablePath()
        for index in points.indices {
            let previous = points[(index + points.count - 1) % points.count]
            let current = points[index]
            let next = points[(index + 1) % points.count]
            let entry = cornerPoint(from: current, toward: previous, radius: radius)
            let exit = cornerPoint(from: current, toward: next, radius: radius)
            if index == 0 {
                path.move(to: entry)
            } else {
                path.addLine(to: entry)
            }
            path.addQuadCurve(to: exit, control: current)
        }
        path.closeSubpath()
        return path
    }

    /// Point at `radius` from `corner`, never past the edge's midpoint.
    private static func cornerPoint(from corner: CGPoint, toward other: CGPoint, radius: CGFloat) -> CGPoint {
        let dx = other.x - corner.x
        let dy = other.y - corner.y
        let t = min(0.5, radius / max(hypot(dx, dy), 0.001))
        return CGPoint(x: corner.x + dx * t, y: corner.y + dy * t)
    }

    private static func blob(cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat, bump: CGFloat, lobes: Int) -> CGPath {
        let count = lobes * 8
        let points: [CGPoint] = (0..<count).map { index in
            let angle = CGFloat(index) * .pi * 2 / CGFloat(count)
            let offset = bump * cos(angle * CGFloat(lobes))
            return CGPoint(x: cx + (rx + offset) * cos(angle), y: cy + (ry + offset) * sin(angle))
        }
        let path = CGMutablePath()
        path.move(to: points[0])
        for index in 0..<count {
            let p0 = points[(index + count - 1) % count]
            let p1 = points[index]
            let p2 = points[(index + 1) % count]
            let p3 = points[(index + 2) % count]
            path.addCurve(
                to: p2,
                control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
                control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            )
        }
        path.closeSubpath()
        return path
    }
}

/// One entry of a hair or outfit list: outline, fill slot and whether it carries the ink stroke.
public struct PortraitPiece: Sendable, Equatable {
    public var shape: PortraitShape
    public var fill: HelpiiPortraitHairFill?
    public var stroked: Bool

    public init(_ shape: PortraitShape, _ fill: HelpiiPortraitHairFill? = .hair, stroked: Bool = true) {
        self.shape = shape
        self.fill = fill
        self.stroked = stroked
    }
}

/// Reads absolute `M L Q C Z` path text, with or without separators, such as the silhouette strings.
enum PortraitPathParser {
    static func path(from text: String) -> CGPath {
        let path = CGMutablePath()
        var reader = Reader(text)
        while let command = reader.nextCommand() {
            switch command {
            case "M":
                guard let point = reader.point() else { return path }
                path.move(to: point)
            case "L":
                guard let point = reader.point() else { return path }
                path.addLine(to: point)
            case "Q":
                guard let control = reader.point(), let to = reader.point() else { return path }
                path.addQuadCurve(to: to, control: control)
            case "C":
                guard let c1 = reader.point(), let c2 = reader.point(), let to = reader.point() else { return path }
                path.addCurve(to: to, control1: c1, control2: c2)
            case "Z":
                path.closeSubpath()
            default:
                return path
            }
        }
        return path
    }

    private struct Reader {
        private let bytes: [UInt8]
        private var index = 0

        init(_ text: String) {
            bytes = Array(text.utf8)
        }

        mutating func nextCommand() -> Character? {
            skipSeparators()
            guard index < bytes.count else { return nil }
            let byte = bytes[index]
            guard byte >= 65, byte <= 90 else { return nil }
            index += 1
            return Character(UnicodeScalar(byte))
        }

        mutating func point() -> CGPoint? {
            guard let x = number(), let y = number() else { return nil }
            return CGPoint(x: x, y: y)
        }

        private mutating func number() -> CGFloat? {
            skipSeparators()
            let start = index
            if index < bytes.count, bytes[index] == 45 { index += 1 }
            while index < bytes.count, (bytes[index] >= 48 && bytes[index] <= 57) || bytes[index] == 46 {
                index += 1
            }
            guard index > start, let text = String(bytes: bytes[start..<index], encoding: .utf8), let value = Double(text) else {
                return nil
            }
            return CGFloat(value)
        }

        private mutating func skipSeparators() {
            while index < bytes.count, [32, 44, 10, 13, 9].contains(bytes[index]) {
                index += 1
            }
        }
    }
}
