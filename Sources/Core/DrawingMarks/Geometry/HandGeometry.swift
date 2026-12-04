import CoreGraphics
import Foundation

/// The hand-drawn geometry: pure functions of canvas-unit points.
public enum HandGeometry {
    public static let hand = 1.0

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(Double(b.x - a.x), Double(b.y - a.y)) }

    public static func catmull(_ pts: [CGPoint], closed: Bool, seg: Int = 10) -> [CGPoint] {
        if pts.count < 2 { return pts }
        if pts.count == 2, !closed { return densify(pts, step: 12) }
        let control = closed ? [pts[pts.count - 1]] + pts + [pts[0], pts[1]] : [pts[0]] + pts + [pts[pts.count - 1]]
        var out: [CGPoint] = []
        for i in 1..<(control.count - 2) {
            let p0 = control[i - 1], p1 = control[i], p2 = control[i + 1], p3 = control[i + 2]
            let n = Swift.max(2, Swift.min(seg * 3, Int(ceil(distance(p1, p2) / 4))))
            for s in 0..<n {
                let t = Double(s) / Double(n)
                out.append(CGPoint(x: catmullAxis(Double(p0.x), Double(p1.x), Double(p2.x), Double(p3.x), t),
                                   y: catmullAxis(Double(p0.y), Double(p1.y), Double(p2.y), Double(p3.y), t)))
            }
        }
        out.append(closed ? pts[0] : pts[pts.count - 1])
        return out
    }

    private static func catmullAxis(_ p0: Double, _ p1: Double, _ p2: Double, _ p3: Double, _ t: Double) -> Double {
        let t2 = t * t, t3 = t2 * t
        let linear = 2 * p1 + (-p0 + p2) * t
        let square = (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2
        let cube = (-p0 + 3 * p1 - 3 * p2 + p3) * t3
        return 0.5 * (linear + square + cube)
    }

    /// The first point, then each segment split into `max(1, ceil(len/step))` equal parts.
    public static func densify(_ pts: [CGPoint], step: Double = 6) -> [CGPoint] {
        guard let first = pts.first else { return [] }
        var out = [first]
        for i in 1..<Swift.max(1, pts.count) {
            let a = pts[i - 1], b = pts[i]
            let n = Swift.max(1, Int(ceil(distance(a, b) / step)))
            for s in 1...n {
                let k = Double(s)
                out.append(CGPoint(x: Double(a.x) + Double(b.x - a.x) * k / Double(n), y: Double(a.y) + Double(b.y - a.y) * k / Double(n)))
            }
        }
        return out
    }

    /// Cuts a centreline into dashes by walking arc length.
    public static func dashes(_ pts: [CGPoint], on: Double, off: Double) -> [[CGPoint]] {
        let dense = densify(pts, step: 2)
        guard let first = dense.first else { return [] }
        var out: [[CGPoint]] = []
        var accumulated = 0.0
        var current = [first]
        var penDown = true
        for i in 1..<Swift.max(1, dense.count) {
            accumulated += distance(dense[i - 1], dense[i])
            if penDown {
                current.append(dense[i])
                if accumulated >= on {
                    out.append(current)
                    penDown = false
                    accumulated = 0
                }
            } else if accumulated >= off {
                penDown = true
                accumulated = 0
                current = [dense[i]]
            }
        }
        if penDown, current.count > 1 { out.append(current) }
        return out
    }

    /// Straight edges drawn by hand: each bows once along a sine.
    public static func handSegments(_ points: [CGPoint], closed: Bool, noise: inout SeededNoise, amount: Double = 1,
                                     penBow: Bool = false, jitter: Double = 0, unitPoints: Double = 1) -> [CGPoint] {
        guard !points.isEmpty else { return [] }
        let unit = unitPoints > 0 ? unitPoints : 1
        var pts = points
        if jitter != 0 {
            pts = points.map { p in
                let x = Double(p.x) + (noise.next() * 2 - 1) * jitter / unit
                let y = Double(p.y) + (noise.next() * 2 - 1) * jitter / unit
                return CGPoint(x: x, y: y)
            }
        }
        let source = closed ? pts + [pts[0]] : pts
        var out = [source[0]]
        for i in 1..<Swift.max(1, source.count) {
            let a = source[i - 1], b = source[i]
            let ax = Double(a.x), ay = Double(a.y), dx = Double(b.x) - ax, dy = Double(b.y) - ay
            let length = hypot(dx, dy)
            let n = Swift.max(2, Int(ceil(length / 5)))
            let bow: Double
            if penBow {
                let lengthInPoints = length * unit
                let reach = lengthInPoints < 24 ? lengthInPoints * 0.03 : Swift.min(Swift.max(lengthInPoints * 0.03, 2), 7)
                let sign: Double = noise.next() < 0.5 ? -1 : 1
                let spread = 0.6 + 0.4 * noise.next()
                bow = sign * reach * spread / unit * amount
            } else {
                bow = (noise.next() - 0.5) * Swift.min(3.2, length * 0.03) * amount * hand
            }
            let safe = length == 0 ? 1 : length
            let nx = -dy / safe, ny = dx / safe
            for s in 1...n {
                let t = Double(s) / Double(n)
                let k = sin(Double.pi * t) * bow
                out.append(CGPoint(x: ax + dx * t + nx * k, y: ay + dy * t + ny * k))
            }
        }
        return out
    }

    /// A wobbly ellipse; with `overshoot` the pen passes its start by 6% and spirals out 2%. Draws `start`, `p1`, `p2`.
    public static func ellipsePoints(cx: Double, cy: Double, rx: Double, ry: Double, rot: Double, noise: inout SeededNoise,
                                     wobble: Double = 1, overshoot: Bool = true) -> [CGPoint] {
        let n = Swift.max(28, Int(JS.round((rx + ry) / 2.2)))
        let start = noise.next() * Double.pi * 2
        let span = Double.pi * 2 * (overshoot ? 1.06 : 1)
        let p1 = noise.next() * 6, p2 = noise.next() * 6
        var out: [CGPoint] = []
        out.reserveCapacity(n + 1)
        let cosRot = cos(rot), sinRot = sin(rot)
        for i in 0...n {
            let a = start + span * Double(i) / Double(n)
            let harmonics = 0.018 * sin(a * 2 + p1) + 0.012 * sin(a * 3 + p2)
            let spiral = overshoot ? 0.02 * wobble * Double(i) / Double(n) : 0
            let k = 1 + wobble * hand * harmonics + spiral
            let x = cos(a) * rx * k, y = sin(a) * ry * k
            out.append(CGPoint(x: cx + x * cosRot - y * sinRot, y: cy + x * sinRot + y * cosRot))
        }
        return out
    }

    /// The tapered closed ink polygon around a centreline, rounded to 0.1 unit; nil under two points. `taper` 0 is the
    /// even outline.
    public static func outline(_ pts: [CGPoint], size: Double, taper: Double = 1) -> [CGPoint]? {
        let n = pts.count
        if n < 2 { return nil }
        if taper == 0 { return evenOutline(pts, halfWidth: size / 2) }
        var along = [0.0]
        along.reserveCapacity(n)
        for i in 1..<n { along.append(along[i - 1] + distance(pts[i - 1], pts[i])) }
        let total = along[n - 1] == 0 ? 1 : along[n - 1]
        let rawRamp = Swift.min(total * 0.3, size * 5) * taper
        let ramp = rawRamp == 0 || rawRamp.isNaN ? 1e-6 : rawRamp
        var left: [CGPoint] = [], right: [CGPoint] = []
        left.reserveCapacity(n)
        right.reserveCapacity(n)
        for i in 0..<n {
            let a = pts[Swift.max(0, i - 1)], b = pts[Swift.min(n - 1, i + 1)]
            let raw = distance(a, b)
            let d = raw == 0 ? 1 : raw
            let nx = -Double(b.y - a.y) / d, ny = Double(b.x - a.x) / d
            let u = along[i]
            let press = Swift.min(1, 0.35 + 0.65 * Swift.min(u, total - u) / ramp)
            let w = size / 2 * press * (0.94 + 0.06 * sin(u / 7))
            left.append(CGPoint(x: Double(pts[i].x) + nx * w, y: Double(pts[i].y) + ny * w))
            right.append(CGPoint(x: Double(pts[i].x) - nx * w, y: Double(pts[i].y) - ny * w))
        }
        return rounded(left + right.reversed())
    }

    /// A constant half-width ring with a round cap of 7 points at each end, rounded to 0.1 unit.
    public static func evenOutline(_ pts: [CGPoint], halfWidth w: Double) -> [CGPoint]? {
        let n = pts.count
        if n < 2 { return nil }
        var left: [CGPoint] = [], right: [CGPoint] = [], normal: [CGPoint] = []
        for i in 0..<n {
            let a = pts[Swift.max(0, i - 1)], b = pts[Swift.min(n - 1, i + 1)]
            let raw = distance(a, b)
            let d = raw == 0 ? 1 : raw
            let nx = -Double(b.y - a.y) / d, ny = Double(b.x - a.x) / d
            normal.append(CGPoint(x: nx, y: ny))
            left.append(CGPoint(x: Double(pts[i].x) + nx * w, y: Double(pts[i].y) + ny * w))
            right.append(CGPoint(x: Double(pts[i].x) - nx * w, y: Double(pts[i].y) - ny * w))
        }
        let cap = { (p: CGPoint, nrm: CGPoint, from: Double) -> [CGPoint] in
            let a0 = atan2(Double(nrm.y), Double(nrm.x)) + from
            return (1..<8).map { k in
                let a = a0 - Double.pi * Double(k) / 8
                return CGPoint(x: Double(p.x) + cos(a) * w, y: Double(p.y) + sin(a) * w)
            }
        }
        return rounded(left + cap(pts[n - 1], normal[n - 1], 0) + right.reversed() + cap(pts[0], normal[0], Double.pi))
    }

    /// Polyline length.
    public static func length(_ pts: [CGPoint]) -> Double {
        var total = 0.0
        for i in 1..<Swift.max(1, pts.count) { total += distance(pts[i - 1], pts[i]) }
        return total
    }

    /// `toFixed(1)` on every coordinate: every path keeps one decimal.
    public static func rounded(_ pts: [CGPoint]) -> [CGPoint] {
        pts.map { CGPoint(x: JS.fixed(Double($0.x), 1), y: JS.fixed(Double($0.y), 1)) }
    }

    /// Path text for a polyline, each coordinate to one decimal, as the painter writes it.
    public static func pathData(_ pts: [CGPoint], closed: Bool = false) -> String {
        let body = pts.map { JS.fixedString(Double($0.x), 1) + " " + JS.fixedString(Double($0.y), 1) }.joined(separator: " L")
        return "M" + body + (closed ? " Z" : "")
    }

    /// The four corners of `__rect`.
    public static func corners(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [CGPoint] {
        [CGPoint(x: x, y: y), CGPoint(x: x + w, y: y), CGPoint(x: x + w, y: y + h), CGPoint(x: x, y: y + h)]
    }

    /// 28 points, 7 per corner, top-right first; `r` clamped to `0…min(w,h)/2`.
    public static func roundRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ radius: Double) -> [CGPoint] {
        let r = Swift.max(0, Swift.min(radius, w / 2, h / 2))
        var pts: [CGPoint] = []
        pts.reserveCapacity(28)
        for (cx, cy, a0) in [(x + w - r, y + r, -Double.pi / 2), (x + w - r, y + h - r, 0), (x + r, y + h - r, Double.pi / 2), (x + r, y + r, Double.pi)] {
            for k in 0...6 {
                let a = a0 + Double(k) * Double.pi / 12
                pts.append(CGPoint(x: cx + cos(a) * r, y: cy + sin(a) * r))
            }
        }
        return pts
    }

    /// The capsule: a rounded rectangle whose radius is half its height.
    public static func capsule(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [CGPoint] { roundRect(x, y, w, h, h / 2) }

    /// The top `fraction` of a capsule, cut straight across, keeping the rounded ends. 11 points per arc.
    public static func capsuleTop(_ x: Double, _ y: Double, _ w: Double, _ h: Double, fraction: Double) -> [CGPoint] {
        let r = h / 2
        let cutY = y + h * Swift.max(0.02, Swift.min(1, fraction))
        let cut = asin(Swift.max(-1, Swift.min(1, (cutY - y - r) / r)))
        var pts: [CGPoint] = []
        pts.reserveCapacity(22)
        for k in 0...10 {
            let a = -Double.pi / 2 + (cut + Double.pi / 2) * Double(k) / 10
            pts.append(CGPoint(x: x + w - r + r * cos(a), y: y + r + r * sin(a)))
        }
        for k in 0...10 {
            let a = Double.pi - cut + (cut + Double.pi / 2) * Double(k) / 10
            pts.append(CGPoint(x: x + r + r * cos(a), y: y + r + r * sin(a)))
        }
        return pts
    }

    /// Points turned about their own bounding box's centre, in degrees.
    public static func tilt(_ pts: [CGPoint], degrees: Double) -> [CGPoint] {
        guard let first = pts.first else { return [] }
        var x0 = Double(first.x), x1 = x0, y0 = Double(first.y), y1 = y0
        for p in pts {
            x0 = Swift.min(x0, Double(p.x))
            x1 = Swift.max(x1, Double(p.x))
            y0 = Swift.min(y0, Double(p.y))
            y1 = Swift.max(y1, Double(p.y))
        }
        let c = CGPoint(x: x0 + (x1 - x0) / 2, y: y0 + (y1 - y0) / 2)
        let radians = degrees * Double.pi / 180
        return pts.map { MarkMath.rotate($0, about: c, by: radians) }
    }
}
