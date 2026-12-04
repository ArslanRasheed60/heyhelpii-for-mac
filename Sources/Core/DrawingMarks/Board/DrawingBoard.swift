import CoreGraphics
import Foundation

/// A program's text and which statement made which marks, as the runtime knows them. Offsets count UTF-16 units.
public struct ProgramText: Sendable, Hashable {
    public struct Statement: Sendable, Hashable {
        public var start: Int
        public var end: Int
        public var firstMark: Int
        public var endMark: Int

        public init(start: Int, end: Int, firstMark: Int, endMark: Int) {
            self.start = start
            self.end = end
            self.firstMark = firstMark
            self.endMark = endMark
        }
    }

    public var code: String
    public var statements: [Statement]
    /// Helpers defined before this offset are not listed.
    public var helpersFrom: Int

    public init(code: String = "", statements: [Statement] = [], helpersFrom: Int = 0) {
        self.code = code
        self.statements = statements
        self.helpersFrom = helpersFrom
    }
}

public struct MarkReport: Sendable, Hashable {
    public var errors: [String] = []
    public var warnings: [String] = []
    public init() {}
}

/// `surface`: the screen canvas always passes `none`, which is what turns on readable colours and the multiply blend.
public enum DrawingSurface: String, Sendable, Hashable {
    case none, card, sky
}

/// What arrived, for the pacer: `natural` is the plain estimate, `sequential` what the screen canvas hands it.
public struct ArrivedMark: Sendable, Hashable {
    public var index: Int
    public var natural: MarkDuration
    public var sequential: MarkDuration
}

/// `[start, end]` of a painted mark on the board's clock, rounded to milliseconds. An arrow's end measures only its
/// head.
public struct PlacedRange: Sendable, Hashable, Codable {
    public var start: Double
    public var end: Double
}

/// The result of drawing one mark.
public struct DrawResult: Sendable, Hashable {
    /// Nil when an earlier edit took the mark off first.
    public var painted: PaintedMark?
    public var placed: PlacedRange?
    public var windowUpdates: [WindowUpdate] = []
    /// Set when the mark is an edit.
    public var edit: EditOutcome?
    public var warnings: [String] = []
    public var sound = MarkSound()
}

/// A painted mark of the board, the live data behind every paint-time rule: ground tracking, label dodging, window growth, edits, cards and state.
///
/// A program's marks arrive with `arrive`; the pacer's releases paint with `draw`. Everything returned is a descriptor
/// with exact numbers.
public struct DrawingBoard: Sendable {
    public let config: CanvasConfig
    public let host: CanvasHost
    public let pen: PenConfig
    public var surface: DrawingSurface
    /// `__helpiiCardType === true`: Library cards are set in Barlow.
    public var usesCardType = false
    /// Set by the runtime before marks arrive; parts and edit ids derive from it.
    public var program = ProgramText()
    public var says: [ProgramSay] = []

    public private(set) var marks: [Mark] = []
    /// Marks an edit made, by index from 2000.
    public private(set) var editMarks: [Int: Mark] = [:]
    public private(set) var report = MarkReport()
    public private(set) var layout: MarkLayout
    public private(set) var grounds = GroundTracker()
    public private(set) var placed: [Int: PlacedRange] = [:]
    public private(set) var flights = PenFlightTracker()

    struct WindowRecord: Sendable, Hashable {
        var markIndex: Int
        var nodeID: Int?
        var contentLeft: Double?
        var contentBottom: Double?
    }

    var windows: [WindowRecord] = []
    var nodesByMark: [Int: [PaintNode]] = [:]
    var masksByMark: [Int: [PenMask]] = [:]
    var depthKeys: [Int: Double] = [:]

    private var nextMaskID = 1
    private var nextNodeID = 1
    private var clock = 0.15
    private var pace = 1.0
    private var delayBase = 0.0
    private var lastStep: String?
    private var isRepainting = false
    private var pendingUpdates: [WindowUpdate] = []
    private var pendingEdit: EditOutcome?
    private var drawnCardBoxes: [Edges] = []
    var currentNow = 0.0

    var nextEditMark = PainterConstants.editMarkBase
    var nextAddedPart = 0
    var addedParts: [DrawingPart] = []
    var lastChange: String?
    var userCards: [Set<Int>] = []

    public init(config: CanvasConfig, host: CanvasHost = CanvasHost(), pen: PenConfig = .screen, surface: DrawingSurface = .none) {
        self.config = config
        self.host = host
        self.pen = pen
        self.surface = surface
        layout = MarkLayout(width: config.width, height: config.height)
    }

    var width: Double { config.width }
    var height: Double { config.height }

    // MARK: Lookup

    public func mark(_ i: Int) -> Mark? {
        if i >= PainterConstants.editMarkBase { return editMarks[i] }
        return marks.indices.contains(i) ? marks[i] : nil
    }

    mutating func updateMark(_ i: Int, _ change: (inout Mark) -> Void) {
        if i >= PainterConstants.editMarkBase {
            if editMarks[i] != nil { change(&editMarks[i]!) }
        } else if marks.indices.contains(i) {
            change(&marks[i])
        }
    }

    /// Has live nodes and is not erased.
    public func isDrawn(_ i: Int) -> Bool {
        guard let nodes = nodesByMark[i], !nodes.isEmpty, let m = mark(i) else { return false }
        return !m.isErased
    }

    /// Under 2000, not painted, not skipped.
    public func isPending(_ i: Int) -> Bool {
        i < PainterConstants.editMarkBase && marks.indices.contains(i) && nodesByMark[i] == nil && !marks[i].isSkipped
    }

    /// The live box: the union of the mark's drawn nodes, nudged and transformed.
    public func drawnBox(_ i: Int) -> Edges? {
        guard let nodes = nodesByMark[i] else { return nil }
        var out: Edges?
        for node in nodes where !node.isGone {
            guard let r = node.bounds, r.w != 0 || r.h != 0 else { continue }
            let nudge = node.textNode?.nudge
            let xf = node.transform ?? .identity
            let x0 = (r.x + Double(nudge?.x ?? 0)) * xf.k + xf.tx, y0 = (r.y + Double(nudge?.y ?? 0)) * xf.k + xf.ty
            let box = Edges(x0, y0, x0 + r.w * xf.k, y0 + r.h * xf.k)
            out = out?.union(box) ?? box
        }
        return out
    }

    /// `box(i)`: the drawn box when drawn, else the estimate.
    public func box(_ i: Int) -> Edges? {
        if isDrawn(i), let live = drawnBox(i) { return live }
        return mark(i).flatMap(MarkBoxes.markBox)
    }

    public func nodes(of i: Int) -> [PaintNode] { nodesByMark[i] ?? [] }

    public func masks(of i: Int) -> [PenMask] { masksByMark[i] ?? [] }

    // MARK: Arrival

    /// A mark as it arrives from the program: edits are planned, others pass through box nudging. Returns what the
    /// pacer needs.
    @discardableResult
    public mutating func arrive(_ incoming: Mark) -> ArrivedMark {
        let index = marks.count
        var m = incoming
        if m.kind == .edit {
            if m.op?.kind != .turn { plan(&m, index: index) }
        } else {
            layout.add(&m, index: index)
        }
        marks.append(m)
        return ArrivedMark(index: index, natural: MarkTiming.natural(m, pen: pen), sequential: MarkTiming.sequential(m, pen: pen))
    }

    /// A whole program at once, for `drawWhole`: every mark known up front, marks an earlier turn never drew dropped,
    /// then the layout pass.
    public mutating func loadWhole(_ all: [Mark]) {
        marks = all
        for i in marks.indices {
            guard marks[i].op?.kind == .turn, let keep = marks[i].op?.keep else { continue }
            for k in Swift.max(0, keep)..<Swift.max(Swift.max(0, keep), i) where marks[k].op?.kind != .turn {
                marks[k].isSkipped = true
                marks[k].isErased = true
                marks[k].isDropped = true
            }
        }
        for i in marks.indices {
            var m = marks[i]
            if m.kind == .edit {
                if m.op?.kind != .turn { plan(&m, index: i) }
            } else {
                layout.add(&m, index: i)
            }
            marks[i] = m
        }
    }

    /// Marks of earlier turns in `[keep, upTo)` that were never drawn leave for good. `isReleased` says which the
    /// painter already has.
    @discardableResult
    public mutating func dropUnreleased(keep: Int, upTo: Int, isReleased: (Int) -> Bool) -> [Int] {
        var gone: [Int] = []
        for i in Swift.max(0, keep)..<Swift.max(Swift.max(0, keep), Swift.min(upTo, marks.count)) {
            if isReleased(i) || marks[i].op?.kind == .turn { continue }
            marks[i].isSkipped = true
            marks[i].isErased = true
            marks[i].isDropped = true
            gone.append(i)
        }
        layout.forget(Set(gone))
        return gone
    }

    // MARK: Drawing

    /// A paced release: `now` is the board's time, `pace` the pacer's. The pen flight and its barrier run here.
    public mutating func draw(_ index: Int, now: Double, pace releasePace: Double?) -> DrawResult {
        currentNow = now
        clock = now + 0.02
        delayBase = now
        guard marks.indices.contains(index) else { return DrawResult() }
        if marks[index].isSkipped {
            marks[index].isPassed = true
            var skipped = DrawResult()
            skipped.sound = soundForDrawn(index, now: now)
            return skipped
        }
        pace = releasePace ?? 1
        if let key = marks[index].stepKey { lastStep = key }
        snapTieIfNeeded(index)
        clock = flights.start(for: marks[index], clock: clock)
        return drawNow(index)
    }

    /// A precomputed schedule entry: start and pace known in advance.
    public mutating func draw(_ index: Int, scheduledAt start: Double, pace schedulePace: Double?) -> DrawResult {
        guard marks.indices.contains(index) else { return DrawResult() }
        if marks[index].isSkipped {
            marks[index].isPassed = true
            return DrawResult()
        }
        clock = start
        currentNow = delayBase
        pace = schedulePace ?? 1
        if let key = marks[index].stepKey { lastStep = key }
        snapTieIfNeeded(index)
        return drawNow(index)
    }

    /// A whole program at once on the engine's own schedule, with no voice and no pen flights: `pace = min(1,
    /// 2.6/stepTotal)`, +0.3 s when the step changes.
    public mutating func drawWhole() -> [DrawResult] {
        var totals: [String: Double] = [:]
        let keyOf = { (m: Mark) in m.step != nil ? (m.stepKey ?? "0") : "0" }
        for m in marks { totals[keyOf(m), default: 0] += MarkTiming.stepEstimate(m) }
        var out: [DrawResult] = []
        for i in marks.indices {
            if marks[i].isSkipped {
                marks[i].isPassed = true
                continue
            }
            let m = marks[i]
            let total = totals[keyOf(m)] ?? 0
            pace = Swift.min(1, MarkTiming.unpacedStepBudget / (total == 0 ? 1 : total))
            if let key = m.stepKey, m.step != nil {
                if let last = lastStep, key != last { clock += 0.3 }
                lastStep = key
            }
            snapTieIfNeeded(i)
            out.append(drawNow(i))
        }
        return out
    }

    private mutating func snapTieIfNeeded(_ i: Int) {
        guard marks[i].tieTo != nil, (marks[i].pts?.count ?? 0) >= 2, !marks[i].isTied else { return }
        marks[i].isTied = true
        snapTie(i)
    }

    private mutating func drawNow(_ i: Int) -> DrawResult {
        let start = clock
        var warnings: [String] = []
        if let pts = marks[i].pts, pts.contains(where: { Double($0.x) < -width * 0.1 || Double($0.x) > width * 1.1 || Double($0.y) < -height * 0.1 || Double($0.y) > height * 1.1 }) {
            warnings.append("\(marks[i].id ?? String(i)): a point of this \(marks[i].kind.rawValue) is far outside the card")
        }
        var capture = Capture(markIndex: i, depth: depthKeys[i] ?? Double(i), role: marks[i].role)
        var m = marks[i]
        let duration = paint(&m, index: i, capture: &capture)
        updateMark(i) { stored in
            stored.at = m.at
            stored.isAligned = m.isAligned
        }
        if let xf = mark(i)?.xf {
            for k in capture.nodes.indices { capture.nodes[k].transform = xf }
        }
        nodesByMark[i] = capture.nodes
        masksByMark[i] = capture.masks
        fitWindows(to: i)
        let range = PlacedRange(start: JS.fixed(start, 3), end: JS.fixed(start + duration * Swift.max(pace, 0.35), 3))
        placed[i] = range
        clock += duration * (marks[i].kind == .dot ? 0.5 : 0.7) * pace
        warnings.forEach { report.warnings.append($0) }
        var result = DrawResult()
        result.painted = PaintedMark(index: i, nodes: capture.nodes, masks: capture.masks, duration: duration, start: start)
        result.placed = range
        result.windowUpdates = pendingUpdates
        result.edit = pendingEdit
        result.warnings = warnings
        result.sound = soundForDrawn(i, now: currentNow)
        pendingUpdates = []
        pendingEdit = nil
        return result
    }

    /// `startsIn(i)`: when mark i starts, in seconds from `now`, and for how long. Used for sound scheduling.
    public func startsIn(_ i: Int, now: Double) -> (delay: Double, duration: Double)? {
        guard let p = placed[i] else { return nil }
        return (p.start - now, p.end - p.start)
    }

    /// A mark's sound as it lands: a card mark first joins the boxes a stroke's texture is judged against, and
    /// `startOver` empties them.
    private mutating func soundForDrawn(_ i: Int, now: Double) -> MarkSound {
        guard let m = mark(i) else { return MarkSound() }
        if m.isCardMark, let b = MarkBoxes.markBox(m) { drawnCardBoxes.append(b) }
        if m.kind == .edit, m.op?.kind == .startOver { drawnCardBoxes = [] }
        var sound = MarkSound.of(m, drawnCardBoxes: drawnCardBoxes)
        let when = startsIn(i, now: now) ?? (0.02, 0.4)
        sound.delay = Swift.max(0, when.delay)
        sound.duration = Swift.max(0, when.duration)
        return sound
    }

    // MARK: Paint

    struct Capture {
        var markIndex: Int
        var depth: Double
        var role: MarkRole?
        var nodes: [PaintNode] = []
        var masks: [PenMask] = []
    }

    private func animation(_ name: AnimationName, _ duration: Double, delay: Double) -> AnimationSpec {
        AnimationSpec(name: name, duration: JS.fixed(duration * Swift.max(pace, 0.35), 2), delay: JS.fixed(delay - delayBase, 2),
                      curve: name == .pen ? pen.curve : .easeOut, unscaledDuration: duration)
    }

    @discardableResult
    private mutating func add(_ content: PaintContent, group: PaintGroup, animation: AnimationSpec?, bounds: Box?, to capture: inout Capture) -> Int {
        let id = nextNodeID
        nextNodeID += 1
        capture.nodes.append(PaintNode(id: id, markIndex: capture.markIndex, depth: capture.depth, group: group, role: capture.role, content: content, animation: animation, bounds: bounds))
        return id
    }

    private mutating func stroke(_ centre: [CGPoint], taper: Double, m: Mark, colour: String, size: Double, group: PaintGroup, to capture: inout Capture) -> Double {
        guard let ring = HandGeometry.outline(centre, size: size, taper: taper) else { return 0 }
        let length = HandGeometry.length(centre)
        let duration = pen.duration(forLength: length)
        let id = nextMaskID
        nextMaskID += 1
        let maskWidth = size * 2 + 4
        capture.masks.append(PenMask(id: id, centreline: HandGeometry.rounded(centre), strokeWidth: maskWidth, animation: animation(.pen, duration, delay: clock), penDuration: duration, length: length))
        let brush = m.brush ?? .pen
        let halo = pen.halo(forColour: colour)
        let path = PaintPath.polygon(ring, closed: true)
        let bounds = path.bounds
        for band in halo ?? [] {
            add(.halo(HaloNode(path: path, band: band, maskID: id)), group: group, animation: nil, bounds: bounds, to: &capture)
        }
        var glow: InkGlow?
        if halo == nil, let g = m.glow, g.opacity > 0, g.radius > 0 {
            glow = InkGlow(opacity: Swift.min(1, JS.fixed(g.opacity, 3)), radius: JS.fixed(g.radius, 2), maskWidth: maskWidth + JS.fixed(g.radius, 2))
        }
        add(.ink(InkNode(path: path, colour: colour, opacity: m.alpha ?? brush.alpha, maskID: id, glow: glow, grain: m.brush == .pencil)), group: group, animation: nil, bounds: bounds, to: &capture)
        return duration
    }

    /// A plain stroke unless a restyle dashed it.
    private mutating func edge(_ c: [CGPoint], m: Mark, colour: String, size: Double, group: PaintGroup, to capture: inout Capture) -> Double {
        guard let dash = m.dashOverride else {
            return stroke(c, taper: m.taper ?? 1, m: m, colour: colour, size: size, group: group, to: &capture)
        }
        let on = dash.onLength(size: size)
        return dashed(c, on: on, off: on * 0.75, m: m, colour: colour, size: size, group: group, to: &capture)
    }

    /// Dash k is stroked at `clock₀ + span·k/count`, each with its own mask and pen duration.
    private mutating func dashed(_ c: [CGPoint], on: Double, off: Double, m: Mark, colour: String, size: Double, group: PaintGroup, to capture: inout Capture) -> Double {
        let pieces = HandGeometry.dashes(c, on: on, off: off)
        let start = clock
        let span = Swift.min(0.9, 0.2 + HandGeometry.length(c) / 900)
        let taper = m.taper == 0 ? 0 : 0.3
        for (k, piece) in pieces.enumerated() {
            clock = start + span * Double(k) / Double(Swift.max(1, pieces.count))
            _ = stroke(piece, taper: taper, m: m, colour: colour, size: size, group: group, to: &capture)
        }
        clock = start
        return span
    }

    /// Runs only if `m.fill`. The tint fades independent of the pen, `+0.18` when outlined.
    private mutating func wash(_ path: PaintPath, m: Mark, group: PaintGroup, translate: CGPoint? = nil, to capture: inout Capture) {
        guard let fill = m.fill.truthy else { return }
        let colour = Tones.resolve(fill)
        let opacity = m.fillAlpha ?? 1
        let bounds = path.bounds
        if let box = m.marquee, m.outline == false {
            let quantized = MarqueeBox(x: JS.fixed(box.x, 2), y: JS.fixed(box.y, 2), w: JS.fixed(box.w, 2), h: JS.fixed(box.h, 2), radius: JS.fixed(box.radius, 2))
            add(.marqueeTint(MarqueeTintNode(box: quantized, colour: colour, opacity: opacity)), group: group, animation: animation(.marquee, MarkTiming.marqueeDuration, delay: clock), bounds: bounds, to: &capture)
            return
        }
        let washed = WashFilter.isWashed(m, pen: pen)
        let spec = animation(.fadein, WashFilter.fadeDuration, delay: clock + (m.outline == false ? 0 : WashFilter.outlinedFadeDelay))
        add(.fill(FillNode(path: path, colour: colour, opacity: opacity, washed: washed, translate: translate)), group: group, animation: spec, bounds: bounds, to: &capture)
    }

    private func family(_ style: String?) -> String { TextFaces.family(forStyle: style, usesCardType: usesCardType) }

    /// One mark at the current clock and pace; returns how long its pen takes, unscaled.
    private mutating func paint(_ m: inout Mark, index i: Int, capture: inout Capture) -> Double {
        alignToWindow(&m)
        let fillEdge = Readability.fillEdge(m)
        var noise = SeededNoise.forMark(id: m.id, index: i)
        let defaultInk = surface == .sky ? "white" : "ink"
        let baseColour = Tones.resolve(m.tone, fallback: Tones.screen[defaultInk])
        let colour = fillEdge ?? Readability.readableColour(m, colour: baseColour, grounds: grounds, surfaceIsNone: surface == .none, lumFor: host.lumFor, mark: { self.mark($0) })
        let size = m.size.truthy ?? (fillEdge != nil ? 1.6 : (m.brush ?? .pen).size)
        grounds.note(m, index: i)
        let group: PaintGroup = m.under == true ? .under : .main
        var duration = 0.3

        switch m.kind {
        case .line, .arrow:
            let pts = m.pts ?? []
            var c: [CGPoint]
            if m.smooth == false {
                c = HandGeometry.handSegments(pts, closed: false, noise: &noise, amount: m.wobble ?? 0.6, penBow: m.bow == "pen", jitter: m.jitter ?? 0, unitPoints: config.unitPoints)
            } else if m.bow == "pen" {
                c = HandGeometry.catmull(HandGeometry.handSegments(pts, closed: false, noise: &noise, amount: m.wobble ?? 1, penBow: true, jitter: m.jitter ?? 0, unitPoints: config.unitPoints), closed: false, seg: 2)
            } else {
                c = HandGeometry.catmull(pts, closed: false)
            }
            if m.kind == .arrow, let bend = m.bend, let a = pts.first, let b = pts.last {
                c = bentCentreline(a, b, bend: bend, index: i, id: m.id)
            }
            if let dash = m.dash, let box = m.marquee {
                let on = dash.onLength(size: size)
                let off = m.dashGap.truthy ?? on * 0.75
                let quantized = MarqueeBox(x: JS.fixed(box.x, 2), y: JS.fixed(box.y, 2), w: JS.fixed(box.w, 2), h: JS.fixed(box.h, 2), radius: JS.fixed(box.radius, 2))
                let node = MarqueeLineNode(box: quantized, colour: colour, strokeWidth: size, dashOn: JS.fixed(on, 2), dashOff: JS.fixed(off, 2))
                add(.marqueeLine(node), group: group, animation: animation(.marquee, MarkTiming.marqueeDuration, delay: clock), bounds: PaintPath.polygon(HandGeometry.rounded(pts), closed: false).bounds, to: &capture)
                duration = MarkTiming.marqueeDuration
            } else if let dash = m.dash {
                let on = dash.onLength(size: size)
                duration = dashed(c, on: on, off: m.dashGap.truthy ?? on * 0.75, m: m, colour: colour, size: size, group: group, to: &capture)
            } else {
                duration = stroke(c, taper: m.taper ?? 1, m: m, colour: colour, size: size, group: group, to: &capture)
            }
            if m.kind == .arrow, let end = c.last {
                let before = c[Swift.max(0, c.count - 6)]
                let a = atan2(Double(end.y - before.y), Double(end.x - before.x))
                let hl = m.head.truthy ?? Swift.max(9, size * 3)
                let ha = m.headAngle.truthy ?? 0.5
                clock += duration
                let barbs = [CGPoint(x: Double(end.x) - hl * cos(a - ha), y: Double(end.y) - hl * sin(a - ha)), end, CGPoint(x: Double(end.x) - hl * cos(a + ha), y: Double(end.y) - hl * sin(a + ha))]
                duration = stroke(barbs, taper: m.taper == 0 ? 0 : 0.4, m: m, colour: colour, size: size, group: group, to: &capture)
                if let label = m.label.truthy {
                    let mid = c[c.count / 2]
                    addArrowLabel(label, at: mid, m: m, colour: colour, group: group, delay: clock + duration, to: &capture)
                }
            }

        case .path:
            let shift = m.shift
            let moved = { (run: [CGPoint]) -> [CGPoint] in
                guard let shift else { return run }
                return run.map { CGPoint(x: Double($0.x) + Double(shift.x), y: Double($0.y) + Double(shift.y)) }
            }
            var runs: [[CGPoint]] = []
            for piece in DrawingBoard.pathPieces(m.d ?? "") {
                let n = Swift.max(40, Swift.min(400, Int(JS.round(Double(JS.length(piece)) / 2))))
                let samples = SVGPath(piece).samples(n)
                let total = HandGeometry.length(samples)
                if total < 0.5 {
                    let start = JS.numbers(in: piece)
                    if start.count >= 2 { runs.append([CGPoint(x: start[0], y: start[1])]) }
                    continue
                }
                let step = total / Double(n)
                var run = [samples[0]]
                for k in 1..<samples.count {
                    if MarkMath.distance(samples[k - 1], samples[k]) > step * 1.5 + 0.5 {
                        runs.append(run)
                        run = []
                    }
                    run.append(samples[k])
                }
                runs.append(run)
            }
            wash(.data(m.d ?? ""), m: m, group: group, translate: shift.map { CGPoint(x: Double($0.x) + 0.8, y: Double($0.y) + 1) }, to: &capture)
            if m.outline != false, !runs.isEmpty {
                let start = clock
                var total = 0.0
                for run in runs.map(moved) {
                    clock = start + total
                    if run.count < 2 || HandGeometry.length(run) < 0.5 {
                        let r = Swift.max(1.5, size * 0.6)
                        let node = DiscNode(centre: run[0], radius: r, colour: colour)
                        add(.disc(node), group: group, animation: animation(.pop, 0.2, delay: clock), bounds: Box(Double(run[0].x) - r, Double(run[0].y) - r, 2 * r, 2 * r), to: &capture)
                        total += 0.04
                    } else {
                        total += edge(run, m: m, colour: colour, size: size, group: group, to: &capture)
                    }
                }
                clock = start
                duration = total
            } else {
                duration = 0.3
            }

        case .circle, .ellipse:
            let at = m.at ?? .zero
            let rx = (m.r.truthy ?? m.rx) ?? 0, ry = (m.r.truthy ?? m.ry) ?? 0
            let rawRot = m.rot.truthy ?? 0
            let rot = rawRot * (abs(rawRot) > 6.3 ? Double.pi / 180 : 1)
            let c = HandGeometry.ellipsePoints(cx: Double(at.x), cy: Double(at.y), rx: rx, ry: ry, rot: rot, noise: &noise, wobble: m.wobble ?? 1, overshoot: m.outline != false)
            var washNoise = SeededNoise.forEllipseWash(index: i)
            let washPath = HandGeometry.ellipsePoints(cx: Double(at.x), cy: Double(at.y), rx: rx, ry: ry, rot: rot, noise: &washNoise, wobble: 0.5, overshoot: false)
            wash(.polygon(HandGeometry.rounded(washPath), closed: true), m: m, group: group, to: &capture)
            duration = m.outline == false ? 0.3 : edge(c, m: m, colour: colour, size: size, group: group, to: &capture)

        case .rect:
            let at = m.at ?? .zero
            let x = Double(at.x), y = Double(at.y), w = m.w ?? 0, h = m.h ?? 0
            let cr = Swift.max(0, Swift.min(m.r.truthy ?? 0, abs(w) / 2, abs(h) / 2))
            let pts: [CGPoint]
            if cr != 0 {
                let corner = { (cx: Double, cy: Double, a0: Double) -> [CGPoint] in
                    (0..<7).map { k in
                        let a = a0 + Double(k) * Double.pi / 12
                        return CGPoint(x: cx + cos(a) * cr, y: cy + sin(a) * cr)
                    }
                }
                pts = corner(x + w - cr, y + cr, -Double.pi / 2) + corner(x + w - cr, y + h - cr, 0) + corner(x + cr, y + h - cr, Double.pi / 2) + corner(x + cr, y + cr, Double.pi)
            } else {
                pts = HandGeometry.corners(x, y, w, h)
            }
            wash(.polygon(HandGeometry.rounded(pts), closed: true), m: m, group: group, to: &capture)
            if m.outline == false {
                duration = 0.3
            } else {
                let c: [CGPoint]
                if cr != 0 {
                    c = HandGeometry.handSegments(pts, closed: true, noise: &noise, amount: 1, unitPoints: config.unitPoints)
                } else {
                    let overrun = [CGPoint(x: x, y: y), CGPoint(x: x + Swift.min(6, abs(w) * 0.06), y: y + 1)]
                    c = HandGeometry.handSegments(pts + overrun, closed: false, noise: &noise, amount: 1, unitPoints: config.unitPoints)
                }
                duration = edge(c, m: m, colour: colour, size: size, group: group, to: &capture)
            }

        case .poly:
            let pts = m.pts ?? []
            let closed = m.close != false
            let isSmooth = m.smooth == true
            let fillPoints = isSmooth ? HandGeometry.catmull(pts, closed: true) : pts
            wash(.polygon(HandGeometry.rounded(fillPoints), closed: true), m: m, group: group, to: &capture)
            let c = isSmooth ? HandGeometry.catmull(pts, closed: closed)
                : HandGeometry.handSegments(pts, closed: closed, noise: &noise, amount: m.wobble ?? 0.7, penBow: m.bow == "pen", jitter: m.jitter ?? 0, unitPoints: config.unitPoints)
            duration = m.outline == false ? 0.3 : edge(c, m: m, colour: colour, size: size, group: group, to: &capture)

        case .dot:
            let at = m.at ?? .zero
            let r = m.r.truthy ?? 3
            let node = DiscNode(centre: at, radius: r, colour: colour)
            add(.disc(node), group: group, animation: animation(.pop, 0.25, delay: clock), bounds: Box(Double(at.x) - r, Double(at.y) - r, 2 * r, 2 * r), to: &capture)
            duration = 0.12

        case .highlight:
            let at = m.at ?? .zero
            let x = Double(at.x), y = Double(at.y), w = m.w ?? 0, h = m.h ?? 0
            let s = JS.string
            let d = "M\(s(x)) \(s(y + 2)) Q\(s(x + w / 2)) \(s(y - 1)) \(s(x + w)) \(s(y + 1)) L\(s(x + w - 1)) \(s(y + h)) Q\(s(x + w / 2)) \(s(y + h + 2)) \(s(x + 1)) \(s(y + h - 1)) Z"
            let path = PaintPath.data(d)
            let node = HighlightNode(path: path, colour: Tones.resolve(m.tone.truthy ?? PainterConstants.highlightDefaultTone), opacity: PainterConstants.highlightOpacity, multiply: surface != .sky, origin: at)
            add(.highlight(node), group: m.under == true ? .under : .hl, animation: animation(.swipe, 0.35, delay: clock), bounds: path.bounds, to: &capture)
            duration = 0.35

        case .text:
            duration = paintText(m, index: i, colour: colour, group: group, capture: &capture)

        case .edit:
            let took = runEditMark(index: i, startAt: clock, pace: pace)
            duration = took / Swift.max(pace, 0.35)

        case .molecule:
            let at = m.at ?? .zero
            report.errors.append("molecule pieces require SmilesDrawer to be loaded")
            add(.molecule(MoleculeNode(box: Box(Double(at.x), Double(at.y), m.w ?? 0, m.h ?? 0), smiles: m.smiles ?? "")), group: group, animation: animation(.fadein, 0.6, delay: clock), bounds: nil, to: &capture)
            duration = 0.6

        case .image:
            let at = m.at ?? .zero
            let node = PhotoNode(box: Box(Double(at.x), Double(at.y), m.w ?? 0, m.h ?? 0), query: m.query ?? "", radius: m.r.truthy ?? 0, rotation: m.rot.truthy ?? 0)
            add(.photo(node), group: group, animation: animation(.fadein, 0.5, delay: clock), bounds: nil, to: &capture)
            duration = 0.5

        case .window:
            let at = m.at ?? .zero
            let node = WindowNode(box: Box(Double(at.x), Double(at.y), m.w ?? 0, m.h ?? 0), header: m.header ?? 0, title: m.title.truthy, board: m.board.truthy ?? "plain", background: m.bg, tint: m.tint, tintAlpha: m.tintAlpha)
            let id = add(.window(node), group: group, animation: animation(.fadein, 0.45, delay: clock), bounds: nil, to: &capture)
            if let k = windows.firstIndex(where: { $0.markIndex == i }) {
                windows[k].nodeID = id
            } else {
                windows.append(WindowRecord(markIndex: i, nodeID: id))
            }
            duration = 0.45

        case .stage3d:
            if let card = m.cardWindow, let k = windows.firstIndex(where: { record in
                guard let inner = mark(record.markIndex)?.inner else { return false }
                return abs(inner.x - card.x) < 1 && abs(inner.y - card.y) < 1
            }), mark(windows[k].markIndex)?.board != "plain" {
                let target = windows[k]
                updateMark(target.markIndex) { $0.board = "plain" }
                if var nodes = nodesByMark[target.markIndex], let n = nodes.firstIndex(where: { $0.id == target.nodeID }), case .window(var node) = nodes[n].content {
                    node.board = "plain"
                    nodes[n].content = .window(node)
                    nodesByMark[target.markIndex] = nodes
                }
                if let w = mark(target.markIndex), let box = MarkBoxes.markBox(w) {
                    pendingUpdates.append(WindowUpdate(markIndex: target.markIndex, nodeID: target.nodeID, box: box.box, board: "plain"))
                }
            }
            let at = m.at ?? .zero
            let node = Scene3DNode(id: m.id, box: Box(Double(at.x), Double(at.y), m.w ?? 0, m.h ?? 0), ink: m.ink, camera: m.camera ?? .object(MarkOptions()), card: m.card, canvas: CGSize(width: width, height: height), look: m.look)
            add(.scene3D(node), group: group, animation: animation(.fadein, 0.35, delay: clock), bounds: nil, to: &capture)
            duration = 0.12

        case .part3d:
            var part: MarkOptions = [:]
            part["id"] = m.id.map { .string($0) }
            part["kind"] = m.partKind.map { .string($0) }
            part["params"] = m.params
            part["at"] = m.pos
            part["rotate"] = m.rotate3
            part["scale"] = m.scale3
            part["material"] = m.material
            part["parent"] = m.parent.map { .string($0) }
            part["three"] = m.three
            part["recipe"] = m.recipe
            part["name"] = m.name.map { .string($0) }
            add(.part3D(Part3DNode(stage: m.stage, part: .object(part))), group: group, animation: animation(.grow, 0.65, delay: clock), bounds: nil, to: &capture)
            duration = 0.12

        case .label3d:
            var label: MarkOptions = [:]
            label["id"] = m.id.map { .string($0) }
            label["point"] = m.point
            label["follow"] = m.follow
            label["text"] = m.text.map { .string($0) }
            label["side"] = m.side
            let n = Double(JS.length(m.text ?? "undefined"))
            let node = Label3DNode(stage: m.stage, label: .object(label), fill: Tones.resolve(m.tone, fallback: colour), family: TextFaces.hand, size: m.size.truthy ?? 19)
            add(.label3D(node), group: .words, animation: animation(.write, 0.4 + n * 0.015, delay: clock), bounds: nil, to: &capture)
            duration = 0.35 + n * 0.012

        case .tick3d:
            add(.marker3D(Marker3DNode(kind: .tick3d, stage: m.stage, data: m.id.map { .string($0) } ?? .null)), group: group, animation: animation(.set, 0.01, delay: clock), bounds: nil, to: &capture)
            duration = 0

        case .motion3d, .camera3d:
            add(.marker3D(Marker3DNode(kind: m.kind, stage: m.stage, data: m.motion ?? .object(MarkOptions()))), group: group, animation: animation(.set, 0.01, delay: clock), bounds: nil, to: &capture)
            duration = 0

        default:
            report.errors.append("unknown mark \"\(m.kind.rawValue)\" (\(m.id ?? String(i)))")
        }
        return duration
    }

    /// `bend` overrides the centreline: mid control `(a+b)/2 + (−Δy, Δx)·k`, through three points.
    private mutating func bentCentreline(_ a: CGPoint, _ b: CGPoint, bend: ArrowBend, index i: Int, id: String?) -> [CGPoint] {
        let rawLength = MarkMath.distance(a, b)
        let length = rawLength == 0 ? 1 : rawLength
        var k: Double
        switch bend {
        case .automatic: k = 0.15
        case .amount(let amount): k = amount
        }
        if abs(k) > 1 { k /= length }
        if abs(k) > 0.6 {
            let limit = (k < 0 ? -1.0 : 1.0) * 0.6
            let asked: String
            switch bend {
            case .automatic: asked = "true"
            case .amount(let amount): asked = JS.string(amount)
            }
            report.warnings.append("\(id ?? String(i)): bend \(asked) is too strong, used \(JS.string(limit))")
            k = limit
        }
        let mid = CGPoint(x: Double(a.x + b.x) / 2 - Double(b.y - a.y) * k, y: Double(a.y + b.y) / 2 + Double(b.x - a.x) * k)
        return HandGeometry.catmull([a, mid, b], closed: false)
    }

    private mutating func addArrowLabel(_ label: String, at mid: CGPoint, m: Mark, colour: String, group: PaintGroup, delay: Double, to capture: inout Capture) {
        let x = Double(mid.x) + (m.labelDx.truthy ?? 0), y = Double(mid.y) - 8 + (m.labelDy.truthy ?? 0)
        let size = m.labelSize.truthy ?? 15
        let description = TextDescription(family: family(TextStyle.hand), size: size, weight: 400, anchor: .middle, baseline: "auto", x: x, y: y, lines: [TextDescription.Line(x: x, dy: 0, text: label)])
        let box = host.textMeasure.box(of: description)
        let node = TextNode(description: description, fill: colour, weight: nil, rotation: nil, rotationCentre: nil, knockoutColour: nil, knockoutWidth: nil, nudge: nil, box: box)
        add(.text(node), group: group, animation: animation(.fadein, 0.3, delay: delay), bounds: box, to: &capture)
    }

    /// `d` split before each uppercase `M`.
    static func pathPieces(_ d: String) -> [String] {
        var pieces: [String] = []
        var current = ""
        for character in d {
            if character == "M", !current.isEmpty {
                pieces.append(current)
                current = ""
            }
            current.append(character)
        }
        pieces.append(current)
        return pieces.map(JS.trim).filter { !$0.isEmpty }
    }

    /// Text: caps, floor, knockout, wrap, lift, shrink, dodge, `write`.
    private mutating func paintText(_ original: Mark, index i: Int, colour: String, group: PaintGroup, capture: inout Capture) -> Double {
        var m = original
        let style = m.style.truthy ?? TextStyle.hand
        var fs = m.size.truthy ?? TextFaces.defaultSize(forStyle: style)
        let sourceText = m.text ?? "undefined"
        var writeLength = JS.length(sourceText)
        if style == TextStyle.caps {
            writeLength = TextFaces.capsLength(sourceText)
            m.text = TextFaces.capsText(sourceText)
            if m.weight == nil { m.weight = 600 }
        }
        let shown = m.text ?? "undefined"
        let minSize = TextFaces.minimumSize(forStyle: style, unitPoints: config.unitPoints)
        if fs < minSize {
            report.warnings.append("\(m.id ?? String(i)): text size \(JS.string(fs)) is too small to read, used \(JS.string(JS.round(minSize)))")
            fs = minSize
        }
        let lineHeight = (m.lineHeight ?? 0) > 0.8 ? m.lineHeight! : MarkBoxes.lineHeight
        let knockout = grounds.knockoutColour(for: m, mark: { self.mark($0) })
        let haloWidth = Swift.max(5, fs * 0.45)
        let at = m.at ?? .zero
        let x = Double(at.x)
        var y = Double(at.y)
        let family = family(style)
        let writtenWeight: Int? = style == TextStyle.title ? 600 : m.weight?.value
        let weight = writtenWeight ?? 400
        let baseline = m.top == true ? "alphabetic" : (m.baseline.truthy ?? "auto")
        var lines = shown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let maxWidth = m.wrap.truthy ?? m.fit.flatMap { $0.width != 0 ? $0.width : nil }
        if let maxWidth, lines.count == 1 {
            let measure = host.textMeasure
            let size = fs
            lines = TextFaces.wrapped(lines[0], maxWidth: maxWidth) { measure.width(of: $0, family: family, size: size, weight: weight) }
        }
        if lines.count > 1, m.fit != nil || m.wrap.truthy != nil, m.top != true, (m.baseline.truthy ?? "auto") == "auto" {
            y = Double(at.y) - Double(lines.count - 1) * fs * lineHeight / 2
        }
        let describe = { (size: Double, dy: Double) -> TextDescription in
            let list: [TextDescription.Line]
            if lines.count > 1 {
                list = lines.enumerated().map { k, line in TextDescription.Line(x: x, dy: k == 0 ? 0 : dy, text: line) }
            } else {
                list = [TextDescription.Line(x: x, dy: 0, text: shown)]
            }
            return TextDescription(family: family, size: size, weight: weight, anchor: m.anchor ?? .start, baseline: baseline, x: x, y: y, lines: list)
        }
        var finalSize = fs
        var description = describe(fs, fs * lineHeight)
        if let fit = m.fit {
            var f = fs
            var box = host.textMeasure.box(of: description)
            while box.w > fit.width || box.h > fit.height, f > Swift.min(8, minSize) {
                f *= 0.92
                finalSize = JS.fixed(f, 1)
                description = describe(finalSize, f * lineHeight)
                box = host.textMeasure.box(of: description)
            }
            if f < fs * 0.7 { report.warnings.append("\(m.id ?? String(i)): text shrank to \(JS.string(JS.round(f)))px to fit, shorten it") }
        }
        let box = host.textMeasure.box(of: description)
        var nudge: CGPoint?
        if m.place != false, m.under != true, !isRepainting, box.w != 0 {
            nudge = placeLabel(box: box, multipleLines: lines.count > 1, shown: shown)
        }
        let textGroup: PaintGroup = m.under == true ? group : .words
        let node = TextNode(description: description, fill: colour, weight: writtenWeight, rotation: m.rot.truthy, rotationCentre: m.rot.truthy != nil ? at : nil,
                            knockoutColour: knockout, knockoutWidth: knockout != nil ? JS.fixed(haloWidth, 2) : nil, nudge: nudge, box: box)
        let n = Double(writeLength)
        add(.text(node), group: textGroup, animation: animation(.write, 0.4 + n * 0.015, delay: clock), bounds: box, to: &capture)
        return 0.35 + n * 0.012
    }

    /// Every live text in the `words` group, nudged and transformed, in document order: a tie between equally long rows goes to the first.
    func liveTextBoxes(excludingRolesFor roles: Set<MarkRole> = []) -> [Box] {
        var found: [(depth: Double, id: Int, box: Box)] = []
        for nodes in nodesByMark.values {
            for node in nodes where !node.isGone && node.group == .words {
                guard let text = node.textNode else { continue }
                if let role = node.role, roles.contains(role) { continue }
                found.append((node.depth, node.id, Placement.liveBox(text.box, nudge: text.nudge, transform: node.transform)))
            }
        }
        found.sort { $0.depth != $1.depth ? $0.depth < $1.depth : $0.id < $1.id }
        return found.map(\.box)
    }

    private mutating func placeLabel(box: Box, multipleLines: Bool, shown: String) -> CGPoint? {
        let others = liveTextBoxes()
        var shapes: [Box] = []
        for nodes in nodesByMark.values {
            for node in nodes where !node.isGone && node.group == .main && !node.isHalo && node.role != .tie && node.role != .paper {
                switch node.content {
                case .ink, .fill, .marqueeTint, .marqueeLine, .disc:
                    guard let r = node.bounds, r.w != 0 || r.h != 0 else { continue }
                    shapes.append(node.transform.map { $0.apply(r) } ?? r)
                default:
                    continue
                }
            }
        }
        let placement = Placement.placeLabel(box: box, hasMultipleLines: multipleLines, otherTexts: others, shapes: shapes, width: width, height: height)
        if placement.moved { report.warnings.append("moved label \"\(JS.prefix(shown, 20))\" off another label or shape") }
        return placement.shift == .zero ? nil : placement.shift
    }

    /// A window's credits line up with its content and go under it, once.
    private func alignToWindow(_ m: inout Mark) {
        guard let tag = m.onWindow, !m.isAligned, let at = m.at else { return }
        let record = windows.first { record in
            guard let inner = mark(record.markIndex)?.inner else { return false }
            return abs(inner.x - Double(tag.x)) < 1 && abs(inner.y - Double(tag.y)) < 1
        }
        var x = Double(at.x), y = Double(at.y)
        if let record, let w = mark(record.markIndex), let inner = w.inner {
            if let left = record.contentLeft, left.isFinite, left > inner.x + 1 { x += left - inner.x }
            if let bottom = record.contentBottom, bottom.isFinite, let line = m.sourceLine {
                let size = m.sourceSize.truthy ?? 13
                let gap = Swift.max(24, w.pad.truthy ?? 0)
                let lineTop = line - size * 0.82
                let shift = bottom + gap - lineTop
                if shift > 0 { y += shift }
            }
        }
        m.at = CGPoint(x: x, y: y)
        m.isAligned = true
    }

    /// A mark on a window grows it to keep the padding around the mark. Only the first matching window changes.
    private mutating func fitWindows(to i: Int) {
        guard !windows.isEmpty, let m = mark(i) else { return }
        if m.kind == .window || m.kind == .edit || m.role == .tie || m.role == .photo || m.role == .paper || m.stage != nil || m.kind.is3D || m.pointsAtScreen { return }
        var raw: Edges?
        for node in nodesByMark[i] ?? [] where !node.isGone && !node.isHalo {
            guard let r = node.bounds, r.w != 0 || r.h != 0 else { continue }
            let nudge = node.textNode?.nudge
            let q = Edges(r.x + Double(nudge?.x ?? 0), r.y + Double(nudge?.y ?? 0), r.x + Double(nudge?.x ?? 0) + r.w, r.y + Double(nudge?.y ?? 0) + r.h)
            raw = raw?.union(q) ?? q
        }
        if let current = raw, let xf = m.xf { raw = current.applying(xf) }
        if raw == nil { raw = MarkBoxes.markBox(m) }
        guard let box = raw, box.x1 > box.x0, box.y1 > box.y0 else { return }
        for k in windows.indices {
            guard let wm = mark(windows[k].markIndex), !wm.isErased, let at = wm.at, let ww = wm.w, let wh = wm.h else { continue }
            let xf = wm.xf ?? .identity
            let scale = xf.k == 0 ? 1 : xf.k
            let b = Edges((box.x0 - xf.tx) / scale, (box.y0 - xf.ty) / scale, (box.x1 - xf.tx) / scale, (box.y1 - xf.ty) / scale)
            let x0 = Double(at.x), y0 = Double(at.y), x1 = x0 + ww, y1 = y0 + wh
            let pad = wm.pad.truthy ?? 0, head = wm.header.truthy ?? 0
            var tagged = false
            if let tag = m.onWindow, let inner = wm.inner { tagged = abs(Double(tag.x) - inner.x) < 1 && abs(Double(tag.y) - inner.y) < 1 }
            if !Placement.belongsToWindow(b, x0: x0, y0: y0, x1: x1, y1: y1, tagged: tagged) { continue }
            if !tagged {
                windows[k].contentLeft = Swift.min(windows[k].contentLeft ?? .infinity, b.x0)
                windows[k].contentBottom = Swift.max(windows[k].contentBottom ?? -.infinity, b.y1)
            }
            let nx0 = Swift.max(2, Swift.min(x0, b.x0 - pad)), nx1 = Swift.min(width - 2, Swift.max(x1, b.x1 + pad))
            let ny0 = Swift.max(2, Swift.min(y0, b.y0 - pad - head)), ny1 = Swift.min(height - 2, Swift.max(y1, b.y1 + pad))
            if nx0 >= x0 - 0.5, nx1 <= x1 + 0.5, ny0 >= y0 - 0.5, ny1 <= y1 + 0.5 { continue }
            let index = windows[k].markIndex
            updateMark(index) {
                $0.at = CGPoint(x: nx0, y: ny0)
                $0.w = nx1 - nx0
                $0.h = ny1 - ny0
            }
            if var nodes = nodesByMark[index], let n = nodes.firstIndex(where: { $0.id == windows[k].nodeID }), case .window(var node) = nodes[n].content {
                node.box = Box(nx0, ny0, nx1 - nx0, ny1 - ny0)
                nodes[n].content = .window(node)
                nodesByMark[index] = nodes
            }
            pendingUpdates.append(WindowUpdate(markIndex: index, nodeID: windows[k].nodeID, box: Box(nx0, ny0, nx1 - nx0, ny1 - ny0), board: nil))
            break
        }
    }

    /// Once only: a tie's start snaps to where its row's words really end.
    private mutating func snapTie(_ i: Int) {
        guard let t = marks[i].tieTo, let from = marks[i].pts?.first else { return }
        let b = t.box
        guard [b.x, b.y, b.w, b.h, Double(from.x), Double(from.y)].allSatisfy(\.isFinite) else { return }
        let fromX = Double(from.x), fromY = Double(from.y)
        let toRight = b.x + b.w / 2 > fromX
        var best: Box?
        for o in liveTextBoxes(excludingRolesFor: [.photo, .tie, .source]) {
            if o.w == 0 || abs(o.y + o.h / 2 - fromY) > Swift.max(o.h, 20) { continue }
            if toRight ? (o.x > fromX + 20 || o.x + o.w > b.x - t.gap) : (o.x + o.w < fromX - 20 || o.x < b.x + b.w + t.gap) { continue }
            if best == nil || (toRight ? o.x + o.w > best!.x + best!.w : o.x < best!.x) { best = o }
        }
        guard let best else { return }
        let pad = t.pad == 0 ? 8 : t.pad
        let startX = toRight ? best.x + best.w + pad : best.x - pad, startY = best.y + best.h / 2
        let cx = b.x + b.w / 2, cy = b.y + b.h / 2, dx = startX - cx, dy = startY - cy
        let gap = t.gap == 0 ? 6 : t.gap
        if dx == 0, dy == 0 { return }
        let reach = TieGeometry.reach(box: b, dx: dx, dy: dy, gap: gap)
        if reach >= 1 { return }
        marks[i].pts = [CGPoint(x: startX, y: startY), CGPoint(x: cx + dx * reach, y: cy + dy * reach)]
    }

    // MARK: Used by the editor

    /// Paints a mark anew: `at` seconds from now, at pace `p`; the board's own clock is left alone.
    mutating func paintAt(_ i: Int, depth: Double, at: Double, pace p: Double, repaint: Bool) -> (painted: PaintedMark, duration: Double, advance: Double) {
        let saved = (clock, pace, delayBase)
        delayBase = currentNow
        clock = currentNow + at
        pace = p
        isRepainting = repaint
        var capture = Capture(markIndex: i, depth: depth, role: mark(i)?.role)
        var m = mark(i) ?? Mark(kind: "")
        let duration = paint(&m, index: i, capture: &capture)
        updateMark(i) { stored in
            stored.at = m.at
            stored.isAligned = m.isAligned
        }
        isRepainting = false
        (clock, pace, delayBase) = saved
        if let xf = mark(i)?.xf {
            for k in capture.nodes.indices { capture.nodes[k].transform = xf }
        }
        nodesByMark[i] = capture.nodes
        masksByMark[i] = capture.masks
        fitWindows(to: i)
        let scaled = duration * Swift.max(p, 0.35)
        let advance = duration * (mark(i)?.kind == .dot ? 0.5 : 0.7) * p
        return (PaintedMark(index: i, nodes: capture.nodes, masks: capture.masks, duration: duration, start: currentNow + at), scaled, advance)
    }

    mutating func addReportWarning(_ text: String) { report.warnings.append(text) }

    mutating func takePendingWindowUpdates() -> [WindowUpdate] {
        defer { pendingUpdates = [] }
        return pendingUpdates
    }

    mutating func setPendingEdit(_ outcome: EditOutcome) { pendingEdit = outcome }

    mutating func forgetFromLayout(_ indices: [Int]) { layout.forget(Set(indices)) }
    mutating func resetLayout() { layout.reset() }

    /// Adds a mark made by an edit.
    mutating func addEditMark(_ m: Mark) -> Int {
        let i = nextEditMark
        nextEditMark += 1
        editMarks[i] = m
        return i
    }
}
