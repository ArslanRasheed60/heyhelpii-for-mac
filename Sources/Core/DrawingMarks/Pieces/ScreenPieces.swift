import CoreGraphics
import Foundation

/// The marks that point at the real screen: every one in Helpii's ink, sized in points.
extension MarkCanvas {
    /// Helpii's screen pen: an even 3.5pt line with round ends and a soft glow.
    var screenPen: MarkOptions {
        ["size": .number(pt(3.5)), "taper": 0, "glow": MarkValue([0.65, pt(12)])]
    }

    private func screenPen(_ extra: MarkOptions) -> MarkOptions { screenPen.merging(extra) }

    private var inkTone: MarkValue { .string(palette.ink) }

    // MARK: Gel and pills

    /// Six stacked capsule layers: shadow, rim, low, mid, top, gloss.
    mutating func gel(_ x: Double, _ y: Double, _ w: Double, _ h: Double, role: MarkRole) throws {
        let m = pt(1), g = Swift.max(pt(1.5), h * 0.09)
        let roleValue = MarkValue.string(role.rawValue)
        let sound: String
        switch role {
        case .num: sound = "badge-pop"
        case .cheer: sound = "boing"
        case .button: sound = "button-appear"
        default: sound = "gel-pop"
        }
        func layer(_ fill: String, _ alpha: Double, together: Bool = true, snd: String? = nil) -> MarkOptions {
            var o: MarkOptions = ["fill": .string(fill), "fillAlpha": .number(alpha), "outline": false, "wash": false, "role": roleValue, "together": .bool(together)]
            if let snd { o["snd"] = .string(snd) }
            return o
        }
        try poly(HandGeometry.capsule(x, y + pt(1), w, h), layer(InkPalette.shadow, 0.1, snd: sound))
        try poly(HandGeometry.capsule(x - m, y - m, w + 2 * m, h + 2 * m), layer(palette.gelRim, 1))
        try poly(HandGeometry.capsule(x, y, w, h), layer(palette.gelLow, 1))
        try poly(HandGeometry.capsuleTop(x, y, w, h, fraction: 0.78), layer(palette.gelMid, 1))
        try poly(HandGeometry.capsuleTop(x, y, w, h, fraction: 0.42), layer(palette.gelTop, 0.75))
        try poly(HandGeometry.capsuleTop(x + g, y + g * 0.6, w - 2 * g, h - 2 * g, fraction: 0.5), layer("#FFFFFF", 0.6, together: false))
    }

    /// A name pill, its top-left at x, y (`anchor: 'middle'` centres it). Empty text draws nothing.
    @discardableResult
    public mutating func label(_ x: Double, _ y: Double, _ rawText: String?, _ o: MarkOptions = [:]) throws -> Box? {
        let str = JS.trim(rawText ?? "")
        if str.isEmpty { return nil }
        let size = o.truthyNumber("size") ?? pt(12)
        let (w, h) = Placement.pillSize(str, size: size)
        let anchored = o["anchor"]?.asString == "middle"
        var b = clampBox(Box(anchored ? x - w / 2 : x, y, w, h))
        let cleared = clearOfFigures(b.x, b.y, w, h)
        b.x = Double(cleared.x)
        b.y = Double(cleared.y)
        if Placement.overlaps(b, pills) {
            let tries = [1.0, 2, 3, -1, -2, -3].map { clampBox(Box(b.x, b.y + $0 * (h + pt(4)), w, h)) }
            b = tries.first { !Placement.overlaps($0, pills) } ?? b
        }
        pills.append(b)
        let role = MarkRole(rawValue: o.truthyString("role") ?? MarkRole.label.rawValue)
        try gel(b.x, b.y, w, h, role: role)
        try text(b.x + w / 2, b.y + h * 0.68, str, ["style": "ui", "weight": 600, "size": .number(size), "tone": .string(InkPalette.darkText), "anchor": "middle",
                                                     "fit": MarkValue([w - size, h]), "place": false, "role": .string(role.rawValue)])
        return b
    }

    /// `tag`: the same pill as `label`.
    @discardableResult
    public mutating func tag(_ x: Double, _ y: Double, _ str: String?) throws -> Box? { try label(x, y, str) }

    /// The pill naming a mark: beside it on the calmest free spot, never on another pill. Empty text only records the
    /// box.
    @discardableResult
    mutating func nameMark(_ box: Box, _ rawName: String?, labelSize: Double? = nil) throws -> Box? {
        guard let rawName, !JS.trim(rawName).isEmpty else {
            marked.append(box)
            return nil
        }
        let size = labelSize.truthy ?? pt(12)
        let (w, h) = Placement.pillSize(JS.trim(rawName), size: size)
        let (bx, by, bw, bh) = (box.x, box.y, box.w, box.h)
        let gap = pt(5)
        let midY = by + bh / 2 - h / 2
        let far = gap * 3 + h
        let spots: [(Double, Double)] = [
            (bx, by - h - gap), (bx, by + bh + gap), (bx + bw + gap, midY), (bx - w - gap, midY),
            (bx + bw - w, by - h - gap), (bx + bw - w, by + bh + gap),
            (bx + bw + gap, by - h - gap), (bx + bw + gap, by + bh + gap), (bx - w - gap, by - h - gap), (bx - w - gap, by + bh + gap),
            (bx, by - 2 * h - 2 * gap), (bx, by + bh + h + 2 * gap),
            (bx, by - h - far), (bx, by + bh + far), (bx + bw + far, midY), (bx - w - far, midY),
        ]
        let others = marked.filter { !($0.x == bx && $0.y == by && $0.w == bw && $0.h == bh) }
        let free = spots.map { Box($0.0, $0.1, w, h) }.filter { isOnCanvas($0) && !Placement.overlaps($0, pills) && !Placement.overlaps($0, others) }
        marked.append(box)
        let busy = host.busyFor
        let cost = { (b: Box) -> Double in
            let k = spots.firstIndex { $0.0 == b.x && $0.1 == b.y } ?? -1
            return busy(b.x, b.y, w, h) + Double(k) * 0.004 + (k >= spots.count - 4 ? 0.02 : 0)
        }
        var pick = free.first
        var pickCost = pick.map(cost) ?? .infinity
        for b in free {
            let c = cost(b)
            if c < pickCost {
                pick = b
                pickCost = c
            }
        }
        let chosen = pick ?? clampBox(Box(spots[0].0, spots[0].1, w, h))
        return try label(chosen.x, chosen.y, rawName, ["size": .number(size)])
    }

    // MARK: Pointing

    /// Rings the exact spot, named in a pill.
    public mutating func point(_ x: Double, _ y: Double, _ name: String? = nil) throws {
        let r = pt(12)
        var o = screenPen(["tone": inkTone, "role": "point", "wobble": 0.4])
        if let name { o["label"] = .string(name) }
        try circle(x, y, r, o)
        try dot(x, y, pt(3), ["tone": inkTone, "fill": inkTone, "role": "point"])
        try nameMark(Box(x - r, y - r, 2 * r, 2 * r), name)
    }

    private mutating func pointer(_ role: MarkRole, centre: CGPoint, radius: Double, box: Box?, name: String?) throws {
        var o: MarkOptions = ["tone": .string(InkPalette.lightText), "fillAlpha": 0, "outline": false, "role": .string(role.rawValue), "ring": .number(radius)]
        o["box"] = box?.asValue ?? .null
        if let name { o["label"] = .string(name) }
        try dot(Double(centre.x), Double(centre.y), 0.1, o)
    }

    /// `target(x, y, w, h, name)`: the control itself, by its box. The app outlines it and waits for the click.
    public mutating func target(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ name: String? = nil) throws {
        try pointer(.target, centre: CGPoint(x: x + w / 2, y: y + h / 2), radius: Swift.min(w, h) / 2 + 6, box: Box(x, y, w, h), name: name)
    }

    /// `target(x, y, r, name)`: the older centre form, `r` defaulting to 22.
    public mutating func target(x: Double, y: Double, r: Double?, name: String? = nil) throws {
        try pointer(.target, centre: CGPoint(x: x, y: y), radius: r.truthy ?? 22, box: nil, name: name)
    }

    public mutating func hover(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ name: String? = nil) throws {
        try pointer(.hover, centre: CGPoint(x: x + w / 2, y: y + h / 2), radius: Swift.min(w, h) / 2 + 6, box: Box(x, y, w, h), name: name)
    }

    public mutating func hover(x: Double, y: Double, r: Double?, name: String? = nil) throws {
        try pointer(.hover, centre: CGPoint(x: x, y: y), radius: r.truthy ?? 22, box: nil, name: name)
    }

    private func outlineRadius(_ w: Double, _ h: Double, r: Double?, fallback: Double) -> Double {
        let wanted = r ?? (w > 2.5 * h && h < pt(60) ? h / 2 : fallback)
        return Swift.max(0, Swift.min(wanted, w / 2, h / 2))
    }

    /// An area: a faint tint and a dashed outline the host drags open from its top-left corner.
    public mutating func frame(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ name: String? = nil, _ o: MarkOptions = [:]) throws {
        let p = pt(3), bx = x - p, by = y - p, bw = w + 2 * p, bh = h + 2 * p
        let radius = outlineRadius(bw, bh, r: o.number("r").map { $0 + p }, fallback: pt(8))
        let pts = HandGeometry.roundRect(bx, by, bw, bh, radius)
        let marquee = MarkValue([bx, by, bw, bh, radius])
        try poly(pts, ["fill": inkTone, "fillAlpha": 0.07, "outline": false, "wash": false, "role": "frame", "marquee": marquee])
        var line = screenPen(["tone": inkTone, "dash": .number(pt(8)), "dashGap": .number(pt(5)), "smooth": false, "wobble": 0, "role": "frame", "marquee": marquee])
        if let name { line["label"] = .string(name) }
        try self.line(pts + [pts[0]], line)
        try nameMark(Box(x - p, y - p, w + 2 * p, h + 2 * p), name)
    }

    /// A loop around one thing, hugging its shape, running a little past where it started.
    public mutating func ring(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ name: String? = nil, _ o: MarkOptions = [:]) throws {
        let p = pt(4), bw = w + 2 * p, bh = h + 2 * p
        let radius = o.number("r").map { $0 + p } ?? Placement.ringRadius(bw, bh, config: config)
        let pts = HandGeometry.roundRect(x - p, y - p, bw, bh, radius)
        var pen = screenPen(["tone": inkTone, "bow": "pen", "role": "ring"])
        if let name { pen["label"] = .string(name) }
        try line(pts + [pts[0], pts[1]], pen)
        try nameMark(Box(x - p, y - p, bw, bh), name)
    }

    /// A line in the screen pen; `arrow` and `curve` pick the form, `label` names it. Arrow defaults: head 16pt, π/7 either side.
    @discardableResult
    public mutating func ink(_ pts: [CGPoint], _ o: MarkOptions = [:]) throws -> Mark {
        var opts = screenPen.merging(o)
        opts["tone"] = .string(o.truthyString("tone") ?? palette.ink)
        opts["arrow"] = nil
        opts["curve"] = nil
        opts["label"] = nil
        let isArrow = o.isTruthy("arrow")
        if isArrow, !opts.isTruthy("head") { opts["head"] = .number(pt(16)) }
        if isArrow, !opts.isTruthy("headAngle") { opts["headAngle"] = .number(Double.pi / 7) }
        let mark = isArrow ? try arrow(pts, opts) : o.isTruthy("curve") ? try curve(pts, opts) : try line(pts, opts)
        if let name = o.truthyString("label") {
            let middle = pts.isEmpty ? nil : pts[Swift.min(pts.count - 1, Int(JS.round(Double(pts.count - 1) / 2)))]
            let (w, h) = Placement.pillSize(name, size: pt(12))
            if let middle { try nameMark(Box(Double(middle.x) - w / 2, Double(middle.y) - h / 2, w, h), name) }
        }
        return mark
    }

    @discardableResult
    public mutating func inkCircle(_ x: Double, _ y: Double, _ r: Double, _ o: MarkOptions = [:]) throws -> Mark {
        var opts = screenPen.merging(o)
        opts["tone"] = .string(o.truthyString("tone") ?? palette.ink)
        return try circle(x, y, r, opts)
    }

    /// Free words on calm space, in the ink that reads there.
    public mutating func write(_ x: Double, _ y: Double, _ str: String, _ o: MarkOptions = [:]) throws {
        let s = o.truthyNumber("size") ?? 24
        let w = Double(JS.length(str)) * s * 0.5
        let anchor = o["anchor"]?.asString
        let x0 = anchor == "middle" ? x - w / 2 : anchor == "end" ? x - w : x
        var opts: MarkOptions = ["style": "hand", "size": .number(s)]
        opts = opts.merging(o)
        let width = w == 0 ? 1 : w, height = s * 1.25 == 0 ? 1 : s * 1.25
        opts["tone"] = .string(o.truthyString("tone") ?? host.inkFor(x0, y - s, width, height))
        try text(x, y, str, opts)
    }

    // MARK: Teaching on the content

    /// A numbered badge. On a card, one that starts a row lines up with the card's left edge.
    public mutating func num(_ rawX: Double, _ y: Double, _ n: String, _ o: MarkOptions = [:]) throws {
        let r = o.truthyNumber("r") ?? pt(9)
        var x = rawX
        let board = boards.filter { b in x - r < b.x && x >= b.x - r - pt(2) && y >= b.y - r && y <= b.y + b.h + pt(48) }.last
        if let board { x = board.x + r }
        pills.append(Box(x - r, y - r, 2 * r, 2 * r))
        try gel(x - r, y - r, 2 * r, 2 * r, role: .num)
        let size = r * 1.15
        let allOnes = !n.isEmpty && n.allSatisfy { $0 == "1" }
        let dx = allOnes ? size * 0.032 : 0
        try text(x + dx, y + size * 0.355 + pt(0.8), n, ["style": "ui", "weight": 700, "size": .number(size), "tone": .string(InkPalette.darkText), "anchor": "middle", "place": false, "role": "num"])
    }

    /// A thin pen line under the words that matter; `y` is the bottom of the letters.
    @discardableResult
    public mutating func underline(_ x: Double, _ y: Double, _ w: Double, _ o: MarkOptions = [:]) throws -> Mark {
        let yy = y + pt(3)
        var opts = screenPen(["size": .number(pt(3)), "smooth": false, "wobble": 0.3]).merging(o)
        opts["tone"] = .string(o.truthyString("tone") ?? palette.ink)
        opts["role"] = "underline"
        return try line([CGPoint(x: x, y: yy), CGPoint(x: x + w, y: yy)], opts)
    }

    /// A curved arrow from one real thing to another nearby.
    @discardableResult
    public mutating func connect(_ a: CGPoint, _ b: CGPoint, _ o: MarkOptions = [:]) throws -> Mark {
        var opts: MarkOptions = ["arrow": true, "bend": 0.2]
        opts = opts.merging(o)
        opts["role"] = "connect"
        return try ink([a, b], opts)
    }

    /// A closed outline around an irregular thing. `fill: true` leaves `fillAlpha` and paints no tint.
    @discardableResult
    public mutating func trace(_ pts: [CGPoint], _ o: MarkOptions = [:]) throws -> Mark {
        let shape: MarkOptions = o.isTruthy("straight") ? ["smooth": false, "bow": "pen", "jitter": 2, "wobble": 1] : ["smooth": true]
        var opts = screenPen.merging(shape)
        if o["fill"] == .bool(true) { opts = opts.merging(["fill": inkTone, "fillAlpha": 0.18, "wash": false]) }
        opts = opts.merging(o)
        opts["tone"] = .string(o.truthyString("tone") ?? palette.ink)
        opts["role"] = "trace"
        opts["straight"] = nil
        opts["label"] = nil
        if opts["fill"] == .bool(true) { opts["fill"] = nil }
        let mark = try poly(pts, opts)
        if let name = o.truthyString("label"), !pts.isEmpty {
            let xs = pts.map { Double($0.x) }, ys = pts.map { Double($0.y) }
            try nameMark(Box(xs.min()!, ys.min()!, xs.max()! - xs.min()!, ys.max()! - ys.min()!), name)
        }
        return mark
    }

    @discardableResult
    public mutating func check(_ x: Double, _ y: Double, _ size: Double? = nil) throws -> Mark {
        let s = size ?? pt(12)
        return try line([CGPoint(x: x - s * 0.6, y: y), CGPoint(x: x - s * 0.15, y: y + s * 0.5), CGPoint(x: x + s * 0.7, y: y - s * 0.6)],
                        screenPen(["tone": inkTone, "smooth": false, "role": "check"]))
    }

    public mutating func cross(_ x: Double, _ y: Double, _ size: Double? = nil) throws {
        let s = size ?? pt(10)
        let pen = screenPen(["tone": inkTone, "role": "cross"])
        try line([CGPoint(x: x - s / 2, y: y - s / 2), CGPoint(x: x + s / 2, y: y + s / 2)], pen)
        try line([CGPoint(x: x + s / 2, y: y - s / 2), CGPoint(x: x - s / 2, y: y + s / 2)], pen)
    }

    /// A line through words; `y` is the middle of the letters.
    @discardableResult
    public mutating func strike(_ x: Double, _ y: Double, _ w: Double) throws -> Mark {
        try line([CGPoint(x: x - 2, y: y), CGPoint(x: x + w + 2, y: y)], screenPen(["tone": inkTone, "size": .number(pt(3)), "smooth": false, "role": "strike"]))
    }

    /// "Scroll here": a double chevron arrow, named.
    public mutating func scroll(_ x: Double, _ y: Double, direction: String = "down", _ name: String? = nil) throws {
        let up = direction == "up"
        let s: Double = up ? -1 : 1, l = pt(22), c = pt(7)
        try arrow([CGPoint(x: x, y: y - s * l), CGPoint(x: x, y: y + s * l)], screenPen(["tone": inkTone, "head": .number(pt(10)), "headAngle": .number(Double.pi / 7), "role": "scroll"]))
        try line([CGPoint(x: x - c, y: y + s * (l * 0.45)), CGPoint(x: x, y: y + s * (l * 0.45 + c)), CGPoint(x: x + c, y: y + s * (l * 0.45))],
                 screenPen(["tone": inkTone, "smooth": false, "role": "scroll"]))
        try nameMark(Box(x - c, y - l, 2 * c, 2 * l), name ?? "scroll " + (up ? "up" : "down"))
    }

    /// One little face in a pill, once per program.
    @discardableResult
    public mutating func cheer(_ x: Double, _ y: Double, _ face: String = "(^_^)v") throws -> Box? {
        if cheered { return nil }
        cheered = true
        return try label(x, y, face, ["role": "cheer"])
    }

    /// The lights go down on the whole screen except an opening around one real thing. `spotlight()` with no box dims
    /// it all.
    @discardableResult
    public mutating func spotlight(_ box: Box? = nil, _ o: MarkOptions = [:]) throws -> PieceBox {
        let opening = box.flatMap { $0.x.isFinite && $0.y.isFinite && $0.w > 0 && $0.h > 0 ? $0 : nil }
        let pad = o.present("pad")?.numberValue ?? 10, r = o.present("r")?.numberValue ?? 14
        let hx = opening.map { $0.x - pad } ?? 0, hy = opening.map { $0.y - pad } ?? 0
        let hw = opening.map { $0.w + 2 * pad } ?? 0, hh = opening.map { $0.h + 2 * pad } ?? 0
        let w = JS.string(width), h = JS.string(height)
        var d = "M0,0 L\(w),0 L\(w),\(h) L0,\(h) Z"
        if opening != nil {
            let hole = HandGeometry.roundRect(hx, hy, hw, hh, r).reversed()
            d += " M" + hole.map { JS.fixedString(Double($0.x), 1) + "," + JS.fixedString(Double($0.y), 1) }.joined(separator: " L") + " Z"
        }
        try path(d, ["fill": "#0B0D11", "fillAlpha": .number(o.present("alpha")?.numberValue ?? 0.84), "outline": false, "wash": false, "role": "stage", "snd": "whoosh"])
        return PieceBox(box: Box(hx, hy, hw, hh))
    }
}
