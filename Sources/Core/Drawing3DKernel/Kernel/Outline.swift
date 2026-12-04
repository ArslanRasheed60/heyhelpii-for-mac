import Foundation

/// One piece of a flat outline.
enum OutlineCurve {
    case line(Vec2, Vec2)
    case quadratic(Vec2, Vec2, Vec2)
    case cubic(Vec2, Vec2, Vec2, Vec2)
    /// A full or partial circle about `center`, walked with the sign of `delta`.
    case arc(center: Vec2, radius: Double, delta: Double)

    func point(at t: Double) -> Vec2 {
        switch self {
        case .line(let a, let b):
            if t == 1 { return b }
            return Vec2((b.x - a.x) * t + a.x, (b.y - a.y) * t + a.y)
        case .quadratic(let a, let c, let b):
            let k = 1 - t
            func axis(_ p0: Double, _ p1: Double, _ p2: Double) -> Double {
                k * k * p0 + 2 * (1 - t) * t * p1 + t * t * p2
            }
            return Vec2(axis(a.x, c.x, b.x), axis(a.y, c.y, b.y))
        case .cubic(let a, let c1, let c2, let b):
            let k = 1 - t
            func axis(_ p0: Double, _ p1: Double, _ p2: Double, _ p3: Double) -> Double {
                k * k * k * p0 + 3 * k * k * t * p1 + 3 * (1 - t) * t * t * p2 + t * t * t * p3
            }
            return Vec2(axis(a.x, c1.x, c2.x, b.x), axis(a.y, c1.y, c2.y, b.y))
        case .arc(let center, let radius, let delta):
            let angle = t * delta
            return Vec2(center.x + radius * cos(angle), center.y + radius * sin(angle))
        }
    }

    /// Flattening: line 1 segment, circle 2·divisions, others `divisions`. At 4 curve segments the gear's axle hole is
    /// therefore an octagon.
    func resolution(divisions: Int) -> Int {
        switch self {
        case .line: return 1
        case .arc: return divisions * 2
        case .quadratic, .cubic: return divisions
        }
    }
}

/// A flat path: the curves between pen moves. An outline's points are its curves flattened with consecutive equal
/// points removed.
struct OutlinePath {
    var curves: [OutlineCurve] = []
    var currentPoint = Vec2.zero

    init() {}

    init(points: [Vec2]) {
        guard let first = points.first else { return }
        moveTo(first)
        for point in points.dropFirst() { lineTo(point) }
    }

    mutating func moveTo(_ point: Vec2) { currentPoint = point }

    mutating func lineTo(_ point: Vec2) {
        curves.append(.line(currentPoint, point))
        currentPoint = point
    }

    mutating func quadraticTo(_ control: Vec2, _ end: Vec2) {
        curves.append(.quadratic(currentPoint, control, end))
        currentPoint = end
    }

    mutating func cubicTo(_ control1: Vec2, _ control2: Vec2, _ end: Vec2) {
        curves.append(.cubic(currentPoint, control1, control2, end))
        currentPoint = end
    }

    /// A line back to the start unless the path is already there.
    mutating func closePath() throws {
        guard let first = curves.first, let last = curves.last else { throw PartKernelError.pathClosedWithoutSegments }
        let start = first.point(at: 0)
        let end = last.point(at: 1)
        if start != end { curves.append(.line(end, start)) }
    }

    func points(divisions: Int) -> [Vec2] {
        var out: [Vec2] = []
        var last: Vec2?
        for curve in curves {
            let steps = curve.resolution(divisions: divisions)
            for step in 0...steps {
                let point = curve.point(at: Double(step) / Double(steps))
                if let last, last == point { continue }
                out.append(point)
                last = point
            }
        }
        return out
    }
}

/// An outer outline with its holes.
struct OutlineShape {
    var outline: OutlinePath
    var holes: [OutlinePath] = []
}

/// Twice-signed area over two: positive counter-clockwise with y up.
func signedArea(_ contour: [Vec2]) -> Double {
    guard !contour.isEmpty else { return 0 }
    var sum = 0.0
    var previous = contour.count - 1
    for current in contour.indices {
        sum += contour[previous].x * contour[current].y - contour[current].x * contour[previous].y
        previous = current
    }
    return sum * 0.5
}

struct OutlineCollector {
    private(set) var subpaths: [OutlinePath] = []

    /// True once a pen move has opened a path.
    var hasCurrentPath: Bool { !subpaths.isEmpty }

    mutating func moveTo(_ point: Vec2) {
        var path = OutlinePath()
        path.moveTo(point)
        subpaths.append(path)
    }

    /// `bezierCurveTo` for C, S, A; `quadraticCurveTo` for Q, T), which its error names when no M came first.
    mutating func editCurrent(_ method: String, _ edit: (inout OutlinePath) throws -> Void) throws {
        guard let index = subpaths.indices.last else { throw PartKernelError.pathDrawnBeforeMoveTo(method: method) }
        try edit(&subpaths[index])
    }

    private final class Entry {
        let path: OutlinePath
        let points: [Vec2]
        let boxMin: Vec2
        let boxMax: Vec2
        let interior: Vec2
        let absoluteArea: Double
        var winding: Int
        var container: Entry?
        var excluded = false
        var isHole = false

        init(path: OutlinePath, points: [Vec2], boxMin: Vec2, boxMax: Vec2, interior: Vec2, area: Double) {
            self.path = path
            self.points = points
            self.boxMin = boxMin
            self.boxMax = boxMax
            self.interior = interior
            absoluteArea = abs(area)
            winding = area < 0 ? -1 : 1
        }

        func boxContains(_ other: Entry) -> Bool {
            boxMin.x <= other.boxMin.x && other.boxMax.x <= boxMax.x && boxMin.y <= other.boxMin.y && other.boxMax.y <= boxMax.y
        }
    }

    /// Subpaths with at least 3 points and nonzero area, largest first. Each one's container is the nearest previous
    /// subpath whose box and polygon hold its interior point. Winding accumulates under the nonzero rule, a subpath that
    /// does not change inside-ness is dropped, and roles alternate outer, hole.
    func shapes() -> [OutlineShape] {
        var entries: [Entry] = []
        for subpath in subpaths {
            let points = subpath.points(divisions: 12)
            guard points.count >= 3 else { continue }
            let area = signedArea(points)
            guard area != 0 else { continue }
            var low = points[0], high = points[0]
            for point in points {
                low = Vec2(min(low.x, point.x), min(low.y, point.y))
                high = Vec2(max(high.x, point.x), max(high.y, point.y))
            }
            entries.append(Entry(path: subpath, points: points, boxMin: low, boxMax: high,
                                 interior: Self.interiorPoint(points, low, high), area: area))
        }
        // A stable sort by descending area: equal areas keep their source order.
        let sorted = entries.enumerated().sorted {
            $0.element.absoluteArea != $1.element.absoluteArea
                ? $0.element.absoluteArea > $1.element.absoluteArea
                : $0.offset < $1.offset
        }.map(\.element)

        for (index, entry) in sorted.enumerated() {
            var containerWinding = 0
            var candidateIndex = index - 1
            while candidateIndex >= 0 {
                let candidate = sorted[candidateIndex]
                if candidate.boxContains(entry), Self.polygon(candidate.points, contains: entry.interior) {
                    entry.container = candidate.excluded ? candidate.container : candidate
                    containerWinding = candidate.winding
                    entry.winding += containerWinding
                    break
                }
                candidateIndex -= 1
            }
            if (entry.winding != 0) == (containerWinding != 0) { entry.excluded = true }
        }
        for entry in sorted where !entry.excluded {
            entry.isHole = !(entry.container == nil || entry.container!.isHole)
        }

        var shapes: [OutlineShape] = []
        var shapeIndex: [ObjectIdentifier: Int] = [:]
        for entry in sorted where !entry.excluded && !entry.isHole {
            shapeIndex[ObjectIdentifier(entry)] = shapes.count
            shapes.append(OutlineShape(outline: entry.path))
        }
        for entry in sorted where !entry.excluded && entry.isHole {
            guard let container = entry.container, let index = shapeIndex[ObjectIdentifier(container)] else { continue }
            shapes[index].holes.append(entry.path)
        }
        return shapes
    }

    private static func polygon(_ polygon: [Vec2], contains p: Vec2) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    /// The box center if it is inside, else the middle of the first two crossings of the center's horizontal line.
    private static func interiorPoint(_ points: [Vec2], _ low: Vec2, _ high: Vec2) -> Vec2 {
        var center = Vec2((low.x + high.x) * 0.5, (low.y + high.y) * 0.5)
        if polygon(points, contains: center) { return center }
        var crossings: [Double] = []
        for index in points.indices {
            let a = points[index], b = points[(index + 1) % points.count]
            if (a.y > center.y) != (b.y > center.y) {
                crossings.append(a.x + (center.y - a.y) * (b.x - a.x) / (b.y - a.y))
            }
        }
        if crossings.count > 1 {
            crossings.sort()
            center.x = (crossings[0] + crossings[1]) / 2
        }
        return center
    }
}
