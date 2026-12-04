import CoreGraphics
import Foundation

/// Box nudging, decided causally as each mark arrives: a labelled box that piles onto another labelled box moves to
/// nearby empty paper, and what belongs to it follows. Intended overlaps stay.
public struct MarkLayout: Sendable {
    private struct Shape: Sendable {
        enum Test: Sendable {
            case rectangle(Edges)
            case ellipse(cx: Double, cy: Double, rx: Double, ry: Double)
            case polygon([CGPoint])
        }

        enum Kind: Sendable { case box, round, poly }

        var kind: Kind
        var b: Edges
        var area: Double
        var test: Test
        /// How far the shape has moved since it was described.
        var moved = CGPoint.zero

        func contains(_ px: Double, _ py: Double) -> Bool {
            let x = px - Double(moved.x), y = py - Double(moved.y)
            switch test {
            case .rectangle(let e):
                return x >= e.x0 && x <= e.x1 && y >= e.y0 && y <= e.y1
            case .ellipse(let cx, let cy, let rx, let ry):
                let u = (x - cx) / rx, v = (y - cy) / ry
                return u * u + v * v <= 1
            case .polygon(let pts):
                var inside = false
                var j = pts.count - 1
                for i in 0..<pts.count {
                    let pi = pts[i], pj = pts[j]
                    if (Double(pi.y) > y) != (Double(pj.y) > y) {
                        let rise = Double(pj.y - pi.y)
                        if x < Double(pj.x - pi.x) * (y - Double(pi.y)) / (rise == 0 ? 1e-9 : rise) + Double(pi.x) { inside.toggle() }
                    }
                    j = i
                }
                return inside
            }
        }
    }

    private struct Container: Sendable {
        var shape: Shape
        var index: Int
        var step: Double?
        var stepKey: String?
        var labelled = false
        var label = ""
        var opaque: Bool
    }

    private struct Group: Sendable {
        var orig: Edges
        var dx: Double
        var dy: Double
        var stepKey: String?
        var index: Int
    }

    public let width: Double
    public let height: Double

    private var containers: [Container] = []
    private var texts: [(box: Edges, index: Int)] = []
    private var points: [(x: Double, y: Double, index: Int)] = []
    private var areas: [(box: Edges, index: Int)] = []
    private var group: Group?

    public private(set) var warnings: [String] = []
    public private(set) var overlaps = 0
    public private(set) var moved = 0
    public private(set) var covered = 0

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    /// What an erase takes off the paper.
    public mutating func forget(_ indices: Set<Int>) {
        guard !indices.isEmpty else { return }
        containers.removeAll { indices.contains($0.index) }
        texts.removeAll { indices.contains($0.index) }
        points.removeAll { indices.contains($0.index) }
        areas.removeAll { indices.contains($0.index) }
        if let group, indices.contains(group.index) { self.group = nil }
    }

    /// `startOver`: the paper is empty again.
    public mutating func reset() {
        containers.removeAll()
        texts.removeAll()
        points.removeAll()
        areas.removeAll()
        group = nil
    }

    private func shape(of m: Mark) -> Shape? {
        if m.under == true { return nil }
        if m.kind == .rect, let at = m.at, let rawW = m.w, let rawH = m.h, rawW.isFinite, rawH.isFinite {
            var x = Double(at.x), y = Double(at.y), w = rawW, h = rawH
            if w < 0 {
                x += w
                w = -w
            }
            if h < 0 {
                y += h
                h = -h
            }
            let e = Edges(x, y, x + w, y + h)
            return Shape(kind: .box, b: e, area: w * h, test: .rectangle(e))
        }
        if m.kind == .circle || m.kind == .ellipse, let at = m.at {
            var rx = (m.r.truthy ?? m.rx) ?? 0, ry = (m.r.truthy ?? m.ry) ?? 0
            guard rx > 0, ry > 0 else { return nil }
            if m.rot.truthy != nil {
                rx = Swift.max(rx, ry)
                ry = rx
            }
            let cx = Double(at.x), cy = Double(at.y)
            return Shape(kind: .round, b: Edges(cx - rx, cy - ry, cx + rx, cy + ry), area: Double.pi * rx * ry, test: .ellipse(cx: cx, cy: cy, rx: rx, ry: ry))
        }
        if m.kind == .window, let at = m.at, let w = m.w, let h = m.h, w > 0, h > 0 {
            let e = Edges(Double(at.x), Double(at.y), Double(at.x) + w, Double(at.y) + h)
            return Shape(kind: .poly, b: e, area: w * h, test: .rectangle(e))
        }
        if m.kind == .poly, let pts = m.pts, pts.count >= 3, m.close != false {
            var area = 0.0
            var x0 = Double.infinity, y0 = Double.infinity, x1 = -Double.infinity, y1 = -Double.infinity
            for i in 0..<pts.count {
                let p = pts[i], q = pts[(i + 1) % pts.count]
                area += Double(p.x) * Double(q.y) - Double(q.x) * Double(p.y)
                x0 = Swift.min(x0, Double(p.x))
                y0 = Swift.min(y0, Double(p.y))
                x1 = Swift.max(x1, Double(p.x))
                y1 = Swift.max(y1, Double(p.y))
            }
            return Shape(kind: .poly, b: Edges(x0, y0, x1, y1), area: abs(area) / 2, test: .polygon(pts))
        }
        return nil
    }

    private func isContainer(_ m: Mark, _ s: Shape?) -> Bool {
        guard let s else { return false }
        guard s.b.x1 - s.b.x0 >= 36, s.b.y1 - s.b.y0 >= 22, s.area < 0.4 * width * height else { return false }
        return m.outline != false || (m.fill.truthy != nil && (m.fillAlpha == nil || m.fillAlpha! >= 0.5))
    }

    private func isOpaque(_ m: Mark) -> Bool {
        guard let fill = m.fill.truthy, fill != "none" else { return false }
        return m.fillAlpha == nil || m.fillAlpha! >= 0.7
    }

    /// Overlap area of `a` displaced by `(dx, dy)` and `b`, sampled on a 14×14 grid.
    private func intersection(_ a: Shape, _ b: Shape, _ dx: Double = 0, _ dy: Double = 0) -> Double {
        let x0 = Swift.max(a.b.x0 + dx, b.b.x0), y0 = Swift.max(a.b.y0 + dy, b.b.y0)
        let x1 = Swift.min(a.b.x1 + dx, b.b.x1), y1 = Swift.min(a.b.y1 + dy, b.b.y1)
        if x1 <= x0 || y1 <= y0 { return 0 }
        let n = 14
        var hit = 0
        for i in 0..<n {
            for j in 0..<n {
                let px = x0 + (Double(i) + 0.5) * (x1 - x0) / Double(n)
                let py = y0 + (Double(j) + 0.5) * (y1 - y0) / Double(n)
                if a.contains(px - dx, py - dy), b.contains(px, py) { hit += 1 }
            }
        }
        return Double(hit) / Double(n * n) * (x1 - x0) * (y1 - y0)
    }

    /// An unintended partial overlap between two labelled containers.
    private func clash(_ a: Shape, _ b: Shape, _ dx: Double = 0, _ dy: Double = 0) -> Bool {
        let i = intersection(a, b, dx, dy)
        if i == 0 { return false }
        let small = Swift.min(a.area, b.area), big = Swift.max(a.area, b.area)
        if i >= 0.8 * a.area || i >= 0.8 * b.area { return false }
        if i < 0.1 * small { return false }
        if a.kind != b.kind || a.kind == .poly || small / big < 0.2 { return false }
        return true
    }

    private func textBox(_ m: Mark, at: CGPoint) -> Edges {
        let size = m.size.truthy ?? (m.style == TextStyle.title ? 24 : m.style == TextStyle.body ? 17 : 20)
        let estimate = Double(JS.length(m.text ?? "undefined")) * size * (m.style == TextStyle.title ? 0.56 : 0.47)
        let width = m.fit.map { Swift.min($0.width, estimate) } ?? estimate
        let x = Double(at.x) - (m.anchor == .middle ? width / 2 : m.anchor == .end ? width : 0)
        return Edges(x, Double(at.y) - size * 0.8, x + width, Double(at.y) + size * 0.25)
    }

    private func pointsOf(_ m: Mark) -> [CGPoint] {
        if let pts = m.pts { return pts }
        guard let at = m.at else { return [] }
        switch m.kind {
        case .rect, .highlight, .molecule, .stage3d, .image, .window:
            return [at, CGPoint(x: Double(at.x) + (m.w ?? 0), y: Double(at.y) + (m.h ?? 0))]
        case .circle, .ellipse:
            let rx = (m.r.truthy ?? m.rx) ?? 0, ry = (m.r.truthy ?? m.ry) ?? 0
            return [CGPoint(x: Double(at.x) - rx, y: Double(at.y) - ry), CGPoint(x: Double(at.x) + rx, y: Double(at.y) + ry)]
        default:
            return [at]
        }
    }

    private func within(_ p: CGPoint, _ b: Edges, _ pad: Double) -> Bool {
        Double(p.x) >= b.x0 - pad && Double(p.x) <= b.x1 + pad && Double(p.y) >= b.y0 - pad && Double(p.y) <= b.y1 + pad
    }

    private func shift(_ m: inout Mark, _ dx: Double, _ dy: Double, onlyNear near: ((CGPoint) -> Bool)? = nil) {
        let move = { (p: CGPoint) -> CGPoint in
            near == nil || near!(p) ? CGPoint(x: Double(p.x) + dx, y: Double(p.y) + dy) : p
        }
        if let at = m.at { m.at = move(at) }
        if let pts = m.pts { m.pts = pts.map(move) }
        if m.kind == .path {
            m.shift = CGPoint(x: Double(m.shift?.x ?? 0) + dx, y: Double(m.shift?.y ?? 0) + dy)
        }
    }

    /// Takes a mark as it arrives, and moves it if it must. Edits and dropped marks pass through untouched.
    public mutating func add(_ mark: inout Mark, index i: Int) {
        if mark.kind == .edit || mark.isDropped { return }
        let key = mark.stepKey
        // Marks that belong to a box already moved come along with it.
        if let g = group {
            if key != g.stepKey {
                group = nil
            } else {
                let s0 = shape(of: mark), pts = pointsOf(mark)
                if isContainer(mark, s0), let s0, !(within(CGPoint(x: s0.b.x0, y: s0.b.y0), g.orig, 3) && within(CGPoint(x: s0.b.x1, y: s0.b.y1), g.orig, 3)) {
                    group = nil
                } else if !pts.isEmpty, mark.kind == .line || mark.kind == .arrow {
                    let orig = g.orig
                    shift(&mark, g.dx, g.dy, onlyNear: { p in Double(p.x) >= orig.x0 - 12 && Double(p.x) <= orig.x1 + 12 && Double(p.y) >= orig.y0 - 12 && Double(p.y) <= orig.y1 + 12 })
                } else if !pts.isEmpty, pts.allSatisfy({ within($0, g.orig, 3) }) {
                    shift(&mark, g.dx, g.dy)
                }
            }
        }
        // Occupancy: a box may only be nudged into empty paper.
        if mark.kind == .line || mark.kind == .arrow, let p = mark.pts {
            for k in 0..<p.count {
                points.append((Double(p[k].x), Double(p[k].y), i))
                if k > 0 {
                    let dx = Double(p[k].x - p[k - 1].x), dy = Double(p[k].y - p[k - 1].y)
                    let length = hypot(dx, dy)
                    var q = 1.0
                    while q < length / 8 {
                        points.append((Double(p[k - 1].x) + dx * q * 8 / length, Double(p[k - 1].y) + dy * q * 8 / length, i))
                        q += 1
                    }
                }
            }
        } else if mark.kind == .dot, let at = mark.at {
            points.append((Double(at.x), Double(at.y), i))
        } else if mark.kind == .path {
            let d = mark.d ?? ""
            if !JS.hasLowercaseCommands(mark.d ?? "undefined") {
                let numbers = JS.numbers(in: d)
                var k = 0
                while k + 1 < numbers.count {
                    points.append((numbers[k] + Double(mark.shift?.x ?? 0), numbers[k + 1] + Double(mark.shift?.y ?? 0), i))
                    k += 2
                }
            }
        } else if mark.kind != .text {
            let s = shape(of: mark), p = pointsOf(mark)
            var box = s?.b
            if box == nil, p.count == 2 {
                box = Edges(Swift.min(Double(p[0].x), Double(p[1].x)), Swift.min(Double(p[0].y), Double(p[1].y)), Swift.max(Double(p[0].x), Double(p[1].x)), Swift.max(Double(p[0].y), Double(p[1].y)))
            }
            if let box, box.width * box.height < 0.4 * width * height { areas.append((box, i)) }
        }
        // A text labels the most recent container it sits in.
        if mark.kind == .text, let at = mark.at, mark.text != nil {
            let box = textBox(mark, at: at)
            let c = box.centre
            texts.append((box, i))
            for k in containers.indices.reversed() where containers[k].shape.contains(Double(c.x), Double(c.y)) {
                containers[k].labelled = true
                if containers[k].label.isEmpty { containers[k].label = JS.prefix(mark.text ?? "", 24) }
                break
            }
            return
        }
        // A new container is checked against the labelled ones drawn before.
        guard let s = shape(of: mark), isContainer(mark, s) else { return }
        var c = Container(shape: s, index: i, step: mark.step, stepKey: key, opaque: isOpaque(mark))
        if let hit = containers.first(where: { $0.labelled && clash(c.shape, $0.shape) }) {
            let maxShift = 0.22 * Swift.min(width, height)
            var candidates: [(Double, Double)] = []
            var r = 8.0
            while r <= maxShift {
                for (ux, uy) in [(0.0, 1.0), (1, 0), (-1, 0), (0, -1), (1, 1), (-1, 1), (1, -1), (-1, -1)] { candidates.append((ux * r, uy * r)) }
                r += 8
            }
            candidates.append((hit.shape.b.x1 + 10 - c.shape.b.x0, 0))
            candidates.append((hit.shape.b.x0 - 10 - c.shape.b.x1, 0))
            candidates.append((0, hit.shape.b.y1 + 10 - c.shape.b.y0))
            candidates.append((0, hit.shape.b.y0 - 10 - c.shape.b.y1))
            let sorted = candidates.filter { hypot($0.0, $0.1) <= maxShift * 1.1 }.stableSorted { hypot($0.0, $0.1) }
            if let best = sorted.first(where: { canLand(c, index: i, $0.0, $0.1) }) {
                let orig = c.shape.b
                shift(&mark, best.0, best.1)
                c.shape.b = Edges(orig.x0 + best.0, orig.y0 + best.1, orig.x1 + best.0, orig.y1 + best.1)
                c.shape.moved = CGPoint(x: Double(c.shape.moved.x) + best.0, y: Double(c.shape.moved.y) + best.1)
                group = Group(orig: orig, dx: best.0, dy: best.1, stepKey: key, index: i)
                moved += 1
                warnings.append("moved a box \(JS.string(JS.round(best.0))),\(JS.string(JS.round(best.1))) so it no longer covers the box \"\(hit.label)\"")
            } else {
                overlaps += 1
                warnings.append("the box at \(JS.string(JS.round(c.shape.b.x0))),\(JS.string(JS.round(c.shape.b.y0))) overlaps the box \"\(hit.label)\"")
            }
        } else if c.opaque {
            let cover = containers.first { o in
                guard o.labelled, o.stepKey != c.stepKey else { return false }
                let i = intersection(c.shape, o.shape)
                return i > 0.2 * o.shape.area && i < 0.8 * o.shape.area && i < 0.8 * c.shape.area
            }
            if let cover {
                covered += 1
                warnings.append("a shape in step \(c.step.map(JS.string) ?? "undefined") covers part of the labelled shape \"\(cover.label)\" from step \(cover.step.map(JS.string) ?? "undefined")")
            }
        }
        containers.append(c)
    }

    private func overlap(_ a: Edges, _ b: Edges) -> Double {
        Swift.max(0, Swift.min(a.x1, b.x1) - Swift.max(a.x0, b.x0)) * Swift.max(0, Swift.min(a.y1, b.y1) - Swift.max(a.y0, b.y0))
    }

    private func canLand(_ c: Container, index i: Int, _ dx: Double, _ dy: Double) -> Bool {
        let s = c.shape
        let box = Edges(s.b.x0 + dx, s.b.y0 + dy, s.b.x1 + dx, s.b.y1 + dy)
        guard box.x0 >= 6, box.y0 >= 6, box.x1 <= width - 6, box.y1 <= height - 6 else { return false }
        for o in containers {
            if o.labelled, clash(s, o.shape, dx, dy) { return false }
            let lap = intersection(s, o.shape, dx, dy)
            if lap > 0.12 * s.area, lap < 0.8 * o.shape.area { return false }
        }
        if points.contains(where: { within(CGPoint(x: $0.x, y: $0.y), box, 4) }) { return false }
        for a in areas where a.index != i {
            let there = overlap(a.box, box)
            if there > 0.08 * s.area, !(there >= 0.95 * s.area && overlap(a.box, s.b) >= 0.95 * s.area) { return false }
        }
        for t in texts {
            let x0 = Swift.max(t.box.x0, box.x0), x1 = Swift.min(t.box.x1, box.x1)
            let y0 = Swift.max(t.box.y0, box.y0), y1 = Swift.min(t.box.y1, box.y1)
            if x1 > x0, y1 > y0, (x1 - x0) * (y1 - y0) > 0.3 * t.box.width * t.box.height { return false }
        }
        return true
    }
}
