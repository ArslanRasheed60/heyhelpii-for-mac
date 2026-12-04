import CoreGraphics
import Foundation

/// Axes in data units, with anchors. All its marks carry `piece: 'graph'`.
public struct GraphHandle: Sendable {
    public let box: Box
    /// `[ay, ax]`: the pixel column of the y axis and the pixel row of the x axis.
    public let origin: CGPoint
    public let xRange: (Double, Double)
    public let yRange: (Double, Double)

    private var ax: Double { Double(origin.y) }
    private var ay: Double { Double(origin.x) }

    /// The pixel column for a data x.
    public func x(_ v: Double) -> Double {
        let span = xRange.1 - xRange.0
        return box.x + (v - xRange.0) / (span == 0 ? 1 : span) * box.w
    }

    /// The pixel row for a data y.
    public func y(_ v: Double) -> Double {
        let span = yRange.1 - yRange.0
        return box.y + box.h - (v - yRange.0) / (span == 0 ? 1 : span) * box.h
    }

    public func at(_ u: Double, _ v: Double) -> CGPoint { CGPoint(x: x(u), y: y(v)) }

    /// A drawn line's anchors.
    public struct Series: Sendable {
        public var data: [CGPoint]
        public var tone: String
        public var size: Double
        public var straight: Bool
        public var label: String?
        public var start: CGPoint
        public var end: CGPoint
        public var mid: CGPoint
        public var midData: CGPoint
        public var pts: [CGPoint]
        private let handle: GraphHandle

        init(data: [CGPoint], tone: String, size: Double, straight: Bool, label: String?, start: CGPoint, end: CGPoint, mid: CGPoint, midData: CGPoint, pts: [CGPoint], handle: GraphHandle) {
            self.data = data
            self.tone = tone
            self.size = size
            self.straight = straight
            self.label = label
            self.start = start
            self.end = end
            self.mid = mid
            self.midData = midData
            self.pts = pts
            self.handle = handle
        }

        /// The data y at data x `u`, or nil outside the line.
        public func y(_ u: Double) -> Double? {
            for k in 1..<Swift.max(1, data.count) {
                let a = data[k - 1], b = data[k]
                let ax = Double(a.x), bx = Double(b.x)
                if (u - ax) * (u - bx) <= 0, ax != bx { return Double(a.y) + Double(b.y - a.y) * (u - ax) / (bx - ax) }
            }
            return nil
        }

        /// The pixel point at data x `u`, or nil.
        public func at(_ u: Double) -> CGPoint? { y(u).map { handle.at(u, $0) } }
    }

    private func inRange(_ p: CGPoint) -> Bool {
        let u = Double(p.x), v = Double(p.y)
        return u >= xRange.0 - 1e-9 && u <= xRange.1 + 1e-9 && v >= Swift.min(yRange.0, yRange.1) - 1e-9 && v <= Swift.max(yRange.0, yRange.1) + 1e-9
    }

    /// Where the segment a→b (a inside) leaves the data box, by 24 bisections.
    private func clip(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        var lo = 0.0, hi = 1.0
        let point = { (t: Double) in CGPoint(x: Double(a.x) + Double(b.x - a.x) * t, y: Double(a.y) + Double(b.y - a.y) * t) }
        for _ in 0..<24 {
            let m = (lo + hi) / 2
            if inRange(point(m)) { lo = m } else { hi = m }
        }
        return point(lo)
    }

    /// The data point halfway along the drawn line.
    private func midOf(_ data: [CGPoint]) -> CGPoint {
        let pixels = data.map { at(Double($0.x), Double($0.y)) }
        let total = HandGeometry.length(pixels)
        var acc = 0.0
        for k in 1..<Swift.max(1, pixels.count) {
            let d = MarkMath.distance(pixels[k - 1], pixels[k])
            if acc + d >= total / 2, d != 0 {
                let t = (total / 2 - acc) / d
                return CGPoint(x: Double(data[k - 1].x) + Double(data[k].x - data[k - 1].x) * t, y: Double(data[k - 1].y) + Double(data[k].y - data[k - 1].y) * t)
            }
            acc += d
        }
        return data.first ?? .zero
    }

    private func series(_ rawData: [CGPoint], _ po: MarkOptions, straight: Bool, on canvas: inout MarkCanvas) throws -> Series {
        let data = rawData.filter { $0.x.isFinite && $0.y.isFinite }
        var pieces: [[CGPoint]] = []
        var current: [CGPoint] = []
        for k in 0..<data.count {
            let p = data[k]
            if inRange(p) {
                if current.isEmpty, k > 0, !inRange(data[k - 1]) { current.append(clip(p, data[k - 1])) }
                current.append(p)
            } else if !current.isEmpty {
                current.append(clip(data[k - 1], p))
                pieces.append(current)
                current = []
            }
        }
        if !current.isEmpty { pieces.append(current) }
        let tone = po.truthyString("tone") ?? "blue", size = po.truthyNumber("size") ?? 4
        for piece in pieces where piece.count >= 2 {
            var o: MarkOptions = ["tone": .string(tone), "size": .number(size), "piece": "graph"]
            if straight { o["smooth"] = false }
            if let dash = po["dash"] { o["dash"] = dash }
            try canvas.line(piece.map { at(Double($0.x), Double($0.y)) }, o)
        }
        if pieces.isEmpty { canvas.warn("graph: one line falls entirely outside the graph ranges") }
        let lastRun = pieces.last ?? data, firstRun = pieces.first ?? data
        let endData = lastRun.last ?? .zero, startData = firstRun.first ?? .zero
        let end = at(Double(endData.x), Double(endData.y)), start = at(Double(startData.x), Double(startData.y))
        let label = po.truthyString("label")
        if let label {
            let lw = Double(JS.length(label)) * 18 * 0.47
            let atStart = po["labelAt"]?.asString == "start"
            let p = atStart ? start : end
            var lx = Double(p.x) + (atStart ? -8 : 8), ly = Double(p.y) + 6
            var anchor = atStart ? "end" : "start"
            if !atStart, lx + lw > canvas.width - 8 {
                lx = Double(p.x) - 4
                ly = Double(p.y) - 14
                anchor = "end"
            }
            if atStart, lx - lw < 8 {
                lx = Double(p.x) + 4
                ly = Double(p.y) - 14
                anchor = "start"
            }
            if Double(p.y) <= ax, ly > ax - 12 { ly = Double(p.y) - 12 }
            try canvas.text(lx, Swift.max(22, Swift.min(canvas.height - 8, ly)), label,
                            ["anchor": .string(anchor), "size": .number(po.truthyNumber("labelSize") ?? 18), "tone": .string(po.truthyString("labelTone") ?? tone), "piece": "graph"])
        }
        let mid = midOf(data)
        return Series(data: data, tone: tone, size: size, straight: straight, label: label, start: start, end: end, mid: at(Double(mid.x), Double(mid.y)), midData: mid, pts: data.map { at(Double($0.x), Double($0.y)) }, handle: self)
    }

    /// The data points `plot(fn, po)` samples: `from`…`to` over `samples or 64`, skipping non-finite values. Sample before touching the canvas when `f`
    /// calls back into a program.
    public func samples(_ f: (Double) -> Double?, _ po: MarkOptions = [:]) -> [CGPoint] {
        let a = po.present("from")?.numberValue ?? xRange.0, b = po.present("to")?.numberValue ?? xRange.1
        let n = Int(po.truthyNumber("samples") ?? 64)
        var data: [CGPoint] = []
        for k in 0...Swift.max(0, n) {
            let u = a + (b - a) * Double(k) / Double(n)
            if let v = f(u), v.isFinite { data.append(CGPoint(x: u, y: v)) }
        }
        return data
    }

    /// `plot(fn, po)` with its samples already taken: drawn smooth.
    @discardableResult
    public func plot(samples: [CGPoint], _ po: MarkOptions = [:], on canvas: inout MarkCanvas) throws -> Series {
        try series(samples, po, straight: false, on: &canvas)
    }

    @discardableResult
    public func plot(_ f: (Double) -> Double?, _ po: MarkOptions = [:], on canvas: inout MarkCanvas) throws -> Series {
        try plot(samples: samples(f, po), po, on: &canvas)
    }

    /// `plot(points, po)`: straight when `smooth` is not true and (`straight`, if given, else at most 8 points).
    @discardableResult
    public func plot(points: [CGPoint], _ po: MarkOptions = [:], on canvas: inout MarkCanvas) throws -> Series {
        let straight: Bool
        if po["smooth"] == .bool(true) {
            straight = false
        } else if let given = po.present("straight") {
            straight = given.isTruthy
        } else {
            straight = points.count <= 8
        }
        return try series(points, po, straight: straight, on: &canvas)
    }

    /// `line(p1, p2, po)`: two points joined straight.
    @discardableResult
    public func line(_ p1: CGPoint, _ p2: CGPoint, _ po: MarkOptions = [:], on canvas: inout MarkCanvas) throws -> Series {
        var o: MarkOptions = ["straight": true]
        o = o.merging(po)
        return try plot(points: [p1, p2], o, on: &canvas)
    }

    /// `shift(s, dx, dy, po)`: a shifted copy, with an arrow from 18% to 82% between the midpoints unless `arrow: false`.
    @discardableResult
    public func shift(_ s: Series, dx: Double, dy: Double, _ po: MarkOptions = [:], on canvas: inout MarkCanvas) throws -> Series {
        let data = s.data.map { CGPoint(x: Double($0.x) + dx, y: Double($0.y) + dy) }
        var o: MarkOptions = ["size": .number(s.size)]
        o = o.merging(po)
        o["tone"] = .string(po.truthyString("tone") ?? s.tone)
        let moved = try series(data, o, straight: s.straight, on: &canvas)
        if po["arrow"] != .bool(false), !data.isEmpty {
            let m0 = midOf(s.data)
            let a = at(Double(m0.x), Double(m0.y)), b = at(Double(m0.x) + dx, Double(m0.y) + dy)
            if MarkMath.distance(a, b) > 14 {
                try canvas.arrow([MarkMath.along(a, b, 0.18), MarkMath.along(a, b, 0.82)], ["tone": .string(po.truthyString("arrowTone") ?? "ink"), "size": 3, "head": 9, "piece": "graph"])
            }
        }
        return moved
    }

    /// The first intersection in segment order, in data units. None warns.
    public func cross(_ s1: Series, _ s2: Series, on canvas: inout MarkCanvas) -> CGPoint? {
        let A = s1.data, B = s2.data
        for i in 1..<Swift.max(1, A.count) {
            for j in 1..<Swift.max(1, B.count) {
                let px = Double(A[i - 1].x), py = Double(A[i - 1].y), qx = Double(B[j - 1].x), qy = Double(B[j - 1].y)
                let rx = Double(A[i].x) - px, ry = Double(A[i].y) - py, sx = Double(B[j].x) - qx, sy = Double(B[j].y) - qy
                let den = rx * sy - ry * sx
                if abs(den) < 1e-12 { continue }
                let t = ((qx - px) * sy - (qy - py) * sx) / den, u = ((qx - px) * ry - (qy - py) * rx) / den
                if t >= -1e-9, t <= 1 + 1e-9, u >= -1e-9, u <= 1 + 1e-9 { return CGPoint(x: px + rx * t, y: py + ry * t) }
            }
        }
        canvas.warn("graph: the two lines never meet within the graph")
        return nil
    }

    /// `point(a, b, po)`: a marked data point with optional guides and labels. Returns its pixel position.
    @discardableResult
    public func point(_ a: Double, _ b: Double, _ po: MarkOptions = [:], on canvas: inout MarkCanvas) throws -> CGPoint? {
        guard a.isFinite, b.isFinite else {
            canvas.warn("graph: point() received no point (did cross() return one?)")
            return nil
        }
        let p = at(a, b)
        let cx = Double(p.x), cy = Double(p.y)
        if po.isTruthy("guides") {
            let guide: MarkOptions = ["tone": .string(po.truthyString("guideTone") ?? "grey"), "size": 2.4, "dash": true, "smooth": false, "piece": "graph"]
            try canvas.line([p, CGPoint(x: cx, y: ax)], guide)
            try canvas.line([p, CGPoint(x: ay, y: cy)], guide)
        }
        let tone = po.truthyString("tone")
        try canvas.dot(cx, cy, po.truthyNumber("r") ?? 6.5, ["tone": .string(tone ?? "ink"), "piece": "graph"])
        let tickTone = MarkValue.string(po.truthyString("tickTone") ?? tone ?? "ink")
        if let xTick = po.truthyString("xTick") { try canvas.text(cx, ax + 24, xTick, ["anchor": "middle", "size": 16, "tone": tickTone, "piece": "graph"]) }
        if let yTick = po.truthyString("yTick") { try canvas.text(ay - 10, cy + 5, yTick, ["anchor": "end", "size": 16, "tone": tickTone, "piece": "graph"]) }
        if let label = po.truthyString("label") {
            try canvas.text(cx + 12, cy - 12, label, ["size": .number(po.truthyNumber("labelSize") ?? 17), "tone": .string(po.truthyString("labelTone") ?? tone ?? "ink"), "piece": "graph"])
        }
        return p
    }
}

/// Dated marks with picture slots. All its marks carry `piece: 'timeline'`.
public struct TimelineHandle: Sendable {
    public struct Slot: Sendable, Hashable {
        public var x: Double
        public var y: Double
        public var w: Double
        public var h: Double
        public var cx: Double
        public var cy: Double
    }

    public struct Event: Sendable, Hashable {
        public var date: MarkValue
        public var label: String
        public var x: Double
        public var y: Double
        public var at: CGPoint
        public var slot: Slot
    }

    public let events: [Event]
    public let start: CGPoint
    public let end: CGPoint
    fileprivate let numeric: Bool
    fileprivate let order: [Int]
    fileprivate let positions: [Double]
    fileprivate let dates: [MarkValue]
    fileprivate let lo: Double
    fileprivate let hi: Double
    fileprivate let span: Double
    fileprivate let tx: Double
    fileprivate let ty: Double

    /// The marks and slots by index.
    public func slot(_ i: Int) -> Slot? { events.indices.contains(i) ? events[i].slot : nil }

    /// A number interpolates between marks and extrapolates at the ends; anything else finds an exact match, or `tx`.
    public func at(_ d: MarkValue) -> CGPoint {
        guard numeric, let wanted = d.asNumber else {
            if let k = dates.firstIndex(of: d) { return CGPoint(x: positions[k], y: ty) }
            return CGPoint(x: tx, y: ty)
        }
        let s = order.map { (date: dates[$0].asNumber ?? 0, x: positions[$0]) }
        guard let first = s.first, let last = s.last else { return CGPoint(x: tx, y: ty) }
        let range = hi - lo == 0 ? 1 : hi - lo
        if wanted <= first.date { return CGPoint(x: first.x - (first.date - wanted) / range * span, y: ty) }
        for k in 1..<s.count where wanted <= s[k].date {
            let gap = s[k].date - s[k - 1].date
            return CGPoint(x: s[k - 1].x + (s[k].x - s[k - 1].x) * (wanted - s[k - 1].date) / (gap == 0 ? 1 : gap), y: ty)
        }
        return CGPoint(x: last.x + (wanted - last.date) / range * span, y: ty)
    }
}

extension MarkCanvas {
    private static func niceTicks(_ a: Double, _ b: Double) -> [Double] {
        let n = 5.0, lo = Swift.min(a, b), hi = Swift.max(a, b)
        let span = hi - lo == 0 ? 1 : hi - lo
        let mag = pow(10, floor(log10(span / n)))
        var st = mag
        for k in [1, 2, 2.5, 5, 10] {
            st = k * mag
            if span / st <= n { break }
        }
        var out: [Double] = []
        var v = ceil(lo / st - 1e-9) * st
        while v <= hi + 1e-9 {
            out.append(JS.fixed(v, 10))
            v += st
        }
        return out
    }

    private static func tickLabel(_ v: Double) -> String {
        let short = { (d: Double, unit: String) -> String in
            let quotient = v / d
            let decimals = abs(quotient) < 10 && v.truncatingRemainder(dividingBy: d) != 0 ? 1 : 0
            return JS.string(JS.fixed(quotient, decimals)) + unit
        }
        if abs(v) >= 1e6 { return short(1e6, "M") }
        if abs(v) >= 10000 { return short(1000, "k") }
        if v == v.rounded(.towardZero) || abs(v) >= 100 { return JS.string(JS.round(v)) }
        return JS.string(JS.fixed(v, 2))
    }

    private func axisTicks(_ list: MarkValue?, _ lo: Double, _ hi: Double, _ o: MarkOptions) -> [(value: Double, label: String)] {
        if let items = list?.asArray {
            return items.compactMap { item in
                if let pair = item.asArray, let value = pair.first?.numberValue {
                    return (value, pair.count > 1 ? pair[1].stringValue : "undefined")
                }
                return item.numberValue.map { ($0, MarkCanvas.tickLabel($0)) }
            }
        }
        if list == .bool(true) || o.isTruthy("ticks") { return MarkCanvas.niceTicks(lo, hi).map { ($0, MarkCanvas.tickLabel($0)) } }
        return []
    }

    /// Draws axes and returns the handle whose methods plot on them.
    public mutating func graph(_ gx: Double, _ gy: Double, _ gw: Double, _ gh: Double, _ o: MarkOptions = [:]) throws -> GraphHandle {
        let range = { (key: String) -> (Double, Double) in
            guard let list = o[key]?.asArray, list.count >= 2, let a = list[0].numberValue, let b = list[1].numberValue else { return (0, 10) }
            return (a, b)
        }
        let xr = range("x"), yr = range("y")
        let spanX = xr.1 - xr.0 == 0 ? 1 : xr.1 - xr.0, spanY = yr.1 - yr.0 == 0 ? 1 : yr.1 - yr.0
        let X = { (v: Double) in gx + (v - xr.0) / spanX * gw }
        let Y = { (v: Double) in gy + gh - (v - yr.0) / spanY * gh }
        let ink = MarkValue.string(o.truthyString("tone") ?? "ink")
        let ax = yr.0 < 0 && yr.1 > 0 ? Y(0) : gy + gh, ay = xr.0 < 0 && xr.1 > 0 ? X(0) : gx
        let piece: MarkValue = "graph"
        let xt = axisTicks(o["xTicks"], xr.0, xr.1, o), yt = axisTicks(o["yTicks"], yr.0, yr.1, o)
        if o.isTruthy("grid") {
            let style: MarkOptions = ["tone": "grey", "size": 1.4, "alpha": 0.4, "smooth": false, "piece": piece]
            for t in xt { try line([CGPoint(x: X(t.value), y: gy), CGPoint(x: X(t.value), y: gy + gh)], style) }
            for t in yt { try line([CGPoint(x: gx, y: Y(t.value)), CGPoint(x: gx + gw, y: Y(t.value))], style) }
        }
        let axis: MarkOptions = ["tone": ink, "size": 1.8, "head": 8, "piece": piece]
        try arrow([CGPoint(x: Swift.min(gx, ay) - 6, y: ax), CGPoint(x: gx + gw + 12, y: ax)], axis)
        try arrow([CGPoint(x: ay, y: Swift.max(gy + gh, ax) + 6), CGPoint(x: ay, y: gy - 12)], axis)
        let tick: MarkOptions = ["tone": ink, "size": 1.6, "smooth": false, "piece": piece]
        for t in xt {
            if t.value == 0, ay == X(0) { continue }
            try line([CGPoint(x: X(t.value), y: ax - 4), CGPoint(x: X(t.value), y: ax + 4)], tick)
            try text(X(t.value), ax + 22, t.label, ["anchor": "middle", "size": 14, "tone": "grey", "piece": piece])
        }
        for t in yt {
            if t.value == 0, ax == Y(0) { continue }
            try line([CGPoint(x: ay - 4, y: Y(t.value)), CGPoint(x: ay + 4, y: Y(t.value))], tick)
            try text(ay - 9, Y(t.value) + 5, t.label, ["anchor": "end", "size": 14, "tone": "grey", "piece": piece])
        }
        let labelSize = MarkValue.number(o.truthyNumber("labelSize") ?? 18)
        if let xLabel = o.truthyString("xLabel") { try text(gx + gw + 12, ax + (xt.isEmpty ? 30 : 48), xLabel, ["anchor": "end", "size": labelSize, "piece": piece]) }
        if let yLabel = o.truthyString("yLabel") { try text(ay - 4, gy - 24, yLabel, ["anchor": "start", "size": labelSize, "piece": piece]) }
        return GraphHandle(box: Box(gx, gy, gw, gh), origin: CGPoint(x: ay, y: ax), xRange: xr, yRange: yr)
    }

    /// `events` entries are `[date, label, show]`, `{date or at or index, label or text, show}`, or a bare date.
    public mutating func timeline(_ tx: Double, _ ty: Double, _ tw: Double, _ rawEvents: [MarkValue], _ o: MarkOptions = [:]) throws -> TimelineHandle {
        struct Entry {
            var date: MarkValue
            var label: String
            var show: MarkValue?
        }
        let ev: [Entry] = rawEvents.enumerated().map { i, e in
            if let list = e.asArray {
                return Entry(date: list.first ?? .null, label: list.count > 1 && !list[1].isNull ? list[1].stringValue : "", show: list.count > 2 ? list[2] : nil)
            }
            if let object = e.asObject {
                let date = object.present("date") ?? object.present("at") ?? .number(Double(i))
                return Entry(date: date, label: object.truthyString("label") ?? object.truthyString("text") ?? "", show: object["show"])
            }
            return Entry(date: e, label: "", show: nil)
        }
        let n = ev.count
        let tone = MarkValue.string(o.truthyString("tone") ?? "ink")
        let piece: MarkValue = "timeline"
        try arrow([CGPoint(x: tx, y: ty), CGPoint(x: tx + tw, y: ty)], ["tone": tone, "size": 2, "head": 9, "piece": piece])
        guard n > 0 else {
            warn("timeline: no events")
            return TimelineHandle(events: [], start: CGPoint(x: tx, y: ty), end: CGPoint(x: tx + tw, y: ty), numeric: false, order: [], positions: [], dates: [], lo: 0, hi: 0, span: 0, tx: tx, ty: ty)
        }
        let numeric = ev.allSatisfy { $0.date.asNumber.map(\.isFinite) ?? false }
        let inset = o.present("inset")?.numberValue ?? Swift.min(60, tw / (2 * Double(n)))
        let span = tw - 2 * inset - 12
        let dateValues = ev.map { $0.date.asNumber ?? 0 }
        let lo = numeric ? (o.present("from")?.numberValue ?? dateValues.min()!) : 0
        let hi = numeric ? (o.present("to")?.numberValue ?? dateValues.max()!) : Double(n - 1)
        let hasBounds = o.present("from") != nil && o.present("to") != nil
        let range = hi - lo == 0 ? 1 : hi - lo
        let scale = { (d: Double) in tx + inset + (n == 1 && !hasBounds ? span / 2 : (d - lo) / range * span) }
        let even = o.isTruthy("even")
        var xs = ev.enumerated().map { i, _ in
            numeric && !even ? scale(dateValues[i]) : tx + inset + (n == 1 ? span / 2 : Double(i) * span / Double(n - 1))
        }
        let slotsMode = o["slots"]?.asString
        let alt = slotsMode == "alternate"
        let minGap = Swift.min(o.truthyNumber("minGap") ?? (alt ? 70 : 96), span / Double(Swift.max(1, n - 1)))
        let order = Array(0..<n).stableSorted { xs[$0] }
        if n > 1 {
            for k in 1..<n { xs[order[k]] = Swift.max(xs[order[k]], xs[order[k - 1]] + minGap) }
        }
        for k in stride(from: n - 1, through: 0, by: -1) {
            xs[order[k]] = Swift.min(xs[order[k]], k == n - 1 ? tx + inset + span : xs[order[k + 1]] - minGap)
        }
        if numeric, !even, xs.indices.contains(where: { abs(xs[$0] - scale(dateValues[$0])) > 12 }) {
            warn("timeline: dates sat too close together, so their marks were pushed apart")
        }
        let room = { (i: Int) -> Double in
            let sorted = order.map { xs[$0] }
            let k = sorted.firstIndex(of: xs[i])!
            let l = k > 0 ? xs[i] - sorted[k - 1] : 1e9, r = k < n - 1 ? sorted[k + 1] - xs[i] : 1e9
            let g = Swift.min(l, r)
            return g > 1e8 ? tw / 2 : g
        }
        var events: [TimelineHandle.Event] = []
        for (i, e) in ev.enumerated() {
            let x = xs[i]
            let wordsBelow = slotsMode == "below" ? false : alt ? i % 2 == 0 : true
            let slotBelow = alt ? wordsBelow : slotsMode == "below"
            try line([CGPoint(x: x, y: ty - 9), CGPoint(x: x, y: ty + 9)], ["tone": tone, "size": 3, "smooth": false, "piece": piece])
            try dot(x, ty, 5.5, ["tone": .string(o.truthyString("dotTone") ?? "coral"), "piece": piece])
            let ds: String
            if let show = e.show, !show.isNull {
                ds = show.stringValue
            } else if numeric {
                ds = MarkCanvas.tickLabel(dateValues[i])
            } else {
                ds = e.date.stringValue
            }
            let lw = Swift.min(190, (alt ? 1.85 : 0.96) * room(i))
            let sw = o.truthyNumber("slotW") ?? Swift.min(150, (alt ? 1.8 : 0.9) * room(i))
            let ls = o.truthyNumber("labelSize") ?? 17, dsz = o.truthyNumber("dateSize") ?? 18
            let two = !e.label.isEmpty && Double(JS.length(e.label)) * ls * 0.47 > lw - 6
            let dateStyle: MarkOptions = ["anchor": "middle", "size": .number(dsz), "tone": .string(o.truthyString("dateTone") ?? tone.stringValue), "piece": piece]
            let labelStyle: MarkOptions = ["anchor": "middle", "size": .number(ls), "fit": MarkValue([lw - 6, 44]), "piece": piece]
            if wordsBelow {
                try text(x, ty + 30, ds, dateStyle)
                if !e.label.isEmpty { try text(x, ty + (two ? 64 : 56), e.label, labelStyle) }
            } else {
                try text(x, ty - 18, ds, dateStyle)
                if !e.label.isEmpty { try text(x, ty - (two ? 54 : 44), e.label, labelStyle) }
            }
            let far = alt
            let space = slotBelow ? height - 10 - (ty + (far ? 90 : 16)) : ty - (far ? 92 : 16) - 60
            let sh = o.truthyNumber("slotH") ?? Swift.max(40, Swift.min(far ? 110 : 150, space))
            let sy = slotBelow ? ty + (far ? 90 : 16) : ty - (far ? 92 : 16) - sh
            let slot = TimelineHandle.Slot(x: x - sw / 2, y: sy, w: sw, h: sh, cx: x, cy: sy + sh / 2)
            events.append(TimelineHandle.Event(date: e.date, label: e.label, x: x, y: ty, at: CGPoint(x: x, y: ty), slot: slot))
        }
        return TimelineHandle(events: events, start: CGPoint(x: tx, y: ty), end: CGPoint(x: tx + tw, y: ty), numeric: numeric, order: order, positions: xs, dates: ev.map(\.date), lo: lo, hi: hi, span: span, tx: tx, ty: ty)
    }
}
