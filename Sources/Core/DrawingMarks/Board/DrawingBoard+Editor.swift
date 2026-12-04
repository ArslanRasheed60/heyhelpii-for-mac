import CoreGraphics
import Foundation

/// What a program's edit did.
public struct EditOutcome: Sendable, Hashable {
    public var ok = true
    public var error: String?
    public var warning: String?
    public var note: String?
    public var touched: [String] = []
    /// `res.target`: what a highlight marked, so "that one" means the target.
    public var target: String?
    /// How long its animation runs, in seconds from its start.
    public var duration = 0.0
    public var painted: [PaintedMark] = []
    public var motions: [PaintMotion] = []
    public var windowUpdates: [WindowUpdate] = []
}

private struct EditFailure: Error {
    var message: String
}

/// Edits on what is already on the card, each animated in the engine's style. Reachable from a program: `erase`,
/// `recolor`, `restyle`, `move`, `moveTo`, `scale`, `highlight`, `startOver`. The host-only `add`, `redraw` and `undo`
/// are not reachable from the canvas surface, and are not here.
extension DrawingBoard {
    private struct Resolved {
        var marks: [Int]
        var bad: [String]
        var parts: [DrawingPart]
    }

    /// Tokens: a part id gives its visible marks; `m12-m15` or `m12–m15` a range; `m12` one mark. Result de-duplicated,
    /// existing, not erased, not edits.
    private func resolve(_ target: EditTarget, parts: [DrawingPart]) -> Resolved {
        var out: [Int] = [], bad: [String] = [], found: [DrawingPart] = []
        for raw in target.tokens {
            let t = JS.trim(raw)
            if let part = parts.first(where: { $0.id == t }) {
                out.append(contentsOf: part.visible)
                found.append(part)
            } else if let range = DrawingBoard.markRange(t) {
                if range.0 <= range.1 { out.append(contentsOf: range.0...range.1) }
            } else if let single = DrawingBoard.markID(t) {
                out.append(single)
            } else {
                bad.append(t)
            }
        }
        var seen: Set<Int> = []
        let marks = out.filter { i in
            guard seen.insert(i).inserted, let m = mark(i) else { return false }
            return !m.isErased && m.kind != .edit
        }
        return Resolved(marks: marks, bad: bad, parts: found)
    }

    private static func markID(_ t: String) -> Int? {
        guard t.hasPrefix("m"), t.count > 1 else { return nil }
        let digits = t.dropFirst()
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(digits)
    }

    private static func markRange(_ t: String) -> (Int, Int)? {
        guard t.hasPrefix("m"), let dash = t.firstIndex(where: { $0 == "-" || $0 == "–" }) else { return nil }
        let left = t[t.index(after: t.startIndex)..<dash]
        var right = JS.trim(String(t[t.index(after: dash)...]))
        let trimmedLeft = JS.trim(String(left))
        if right.hasPrefix("m") { right.removeFirst() }
        guard !trimmedLeft.isEmpty, !right.isEmpty,
              trimmedLeft.allSatisfy({ $0.isASCII && $0.isNumber }), right.allSatisfy({ $0.isASCII && $0.isNumber }),
              let a = Int(trimmedLeft), let b = Int(right) else { return nil }
        return (a, b)
    }

    /// Everything on the card before mark `before`: what `startOver` un-draws.
    private func everything(before: Int?) -> [Int] {
        var out: [Int] = []
        let n = before.map { Swift.min($0, marks.count) } ?? marks.count
        for i in 0..<n where marks[i].kind != .edit && !marks[i].isErased { out.append(i) }
        for i in editMarks.keys.sorted() where !(editMarks[i]?.isErased ?? true) && isDrawn(i) { out.append(i) }
        return out
    }

    /// What an edit touches as it arrives: its estimate for the pacer, and what it takes off the paper.
    mutating func plan(_ m: inout Mark, index i: Int) {
        guard let op = m.op else { return }
        var touched: [Int] = []
        if op.kind == .startOver {
            touched = everything(before: i)
        } else if let target = op.target {
            let parts = parts().parts
            touched = resolve(target, parts: parts).marks.filter { $0 < i || $0 >= PainterConstants.editMarkBase }
        }
        m.estimate = MarkTiming.editEstimate(kind: op.kind, touched: touched.compactMap { mark($0) }, pen: pen)
        if op.kind == .startOver { resetLayout() } else if op.kind == .erase { forgetFromLayout(touched) }
    }

    /// The pen runs backwards over what has a mask, everything else fades; then all are removed.
    private mutating func unpaint(nodes: [PaintNode], masks: [PenMask], at: Double, duration: Double, into motions: inout [PaintMotion]) {
        let maskIDs = Set(masks.map(\.id))
        var pen: [Int] = [], fades: [Int] = []
        for node in nodes {
            markNodeGone(node)
            if let id = node.maskID, maskIDs.contains(id) {
                if !pen.contains(id) { pen.append(id) }
            } else {
                fades.append(node.id)
            }
        }
        motions.append(.unpaint(masks: pen, fades: fades, nodes: nodes.map(\.id), at: at, duration: duration, curve: .editMotion))
    }

    private mutating func markNodeGone(_ node: PaintNode) {
        guard var list = nodesByMark[node.markIndex], let k = list.firstIndex(where: { $0.id == node.id }) else { return }
        list[k].isGone = true
        nodesByMark[node.markIndex] = list
    }

    /// Last drawn first, with a capped stagger; flags the marks at once. Returns when it is done.
    private mutating func erase(_ ms: [Int], at: Double, brisk: Bool = false, pace: Double = 1, into motions: inout [PaintMotion]) -> Double {
        let order = Array(ms.reversed())
        let n = order.filter(isDrawn).count
        let stagger = MarkTiming.eraseStagger(count: n, brisk: brisk)
        let d = MarkTiming.eraseDuration * pace
        var t = at, end = at
        for i in order {
            if isDrawn(i) {
                unpaint(nodes: nodesByMark[i] ?? [], masks: masksByMark[i] ?? [], at: t, duration: d, into: &motions)
                end = t + d
                t += stagger
            }
            updateMark(i) {
                $0.isErased = true
                $0.isSkipped = true
            }
        }
        return end
    }

    /// Glides each live node of a mark to a new transform. Returns when it is done, or nil with nothing to move.
    private mutating func glide(_ i: Int, to: MarkTransform, at: Double, duration: Double, into motions: inout [PaintMotion]) {
        guard var list = nodesByMark[i] else { return }
        var items: [GlideItem] = []
        for k in list.indices where !list[k].isGone {
            items.append(GlideItem(node: list[k].id, from: list[k].transform ?? .identity, to: to))
            list[k].transform = to
        }
        nodesByMark[i] = list
        if !items.isEmpty { motions.append(.glide(items: items, at: at, duration: duration, curve: .editMotion)) }
    }

    private func clampScale(_ k: Double?) -> Double {
        guard let k, k.isFinite, k > 0 else { return 1 }
        return Swift.max(0.25, Swift.min(4, k))
    }

    /// Marks whose boxes touch, with a little slack, belong together.
    private func clusters(_ ms: [Int]) -> [[Int]] {
        let boxes = ms.map(box)
        guard let all = Edges.union(boxes) else { return [ms] }
        let pad = Swift.max(10, 0.06 * hypot(all.x1 - all.x0, all.y1 - all.y0))
        var parent = Array(ms.indices)
        func find(_ j: Int) -> Int {
            var j = j
            while parent[j] != j {
                parent[j] = parent[parent[j]]
                j = parent[j]
            }
            return j
        }
        for a in ms.indices {
            for b in (a + 1)..<Swift.max(a + 1, ms.count) {
                guard let A = boxes[a], let B = boxes[b] else { continue }
                if A.x0 - pad <= B.x1, B.x0 - pad <= A.x1, A.y0 - pad <= B.y1, B.y0 - pad <= A.y1 { parent[find(a)] = find(b) }
            }
        }
        var groups: [Int: [Int]] = [:]
        var order: [Int] = []
        for (j, i) in ms.enumerated() {
            let root = find(j)
            if groups[root] == nil { order.append(root) }
            groups[root, default: []].append(i)
        }
        return order.sorted().map { groups[$0]! }
    }

    /// Draws the marks again over themselves at their own seed and depth, then lifts the old strokes. Returns when the
    /// last is done.
    private mutating func repaint(_ ms: [Int], pace p: Double, at at0: Double, outcome: inout EditOutcome) -> Double {
        var at = at0, end = at0
        for i in ms where isDrawn(i) {
            guard let m = mark(i) else { continue }
            let oldNodes = nodesByMark[i] ?? [], oldMasks = masksByMark[i] ?? []
            let oldNudge = oldNodes.first(where: { $0.textNode != nil })?.textNode?.nudge
            var result = paintAt(i, depth: depthKeys[i] ?? Double(i), at: at, pace: p, repaint: true)
            if let oldNudge, var list = nodesByMark[i], let k = list.firstIndex(where: { $0.textNode != nil }), case .text(var node) = list[k].content {
                node.nudge = oldNudge
                list[k].content = .text(node)
                nodesByMark[i] = list
                result.painted.nodes = list
            }
            outcome.painted.append(result.painted)
            let cross = m.kind == .text || m.kind == .dot || m.kind == .molecule || m.kind == .highlight
            let liftAt = cross ? at : at + result.duration
            let lift = cross ? Swift.max(0.2, result.duration) : 0.08
            // The new nodes are already stored for this mark, so the old ones are retired by id through the motion alone.
            outcome.motions.append(unpaintMotion(nodes: oldNodes, masks: oldMasks, at: liftAt, duration: lift))
            end = Swift.max(end, at + result.duration, liftAt + lift)
            at += result.advance
        }
        return end
    }

    private func unpaintMotion(nodes: [PaintNode], masks: [PenMask], at: Double, duration: Double) -> PaintMotion {
        let maskIDs = Set(masks.map(\.id))
        var pen: [Int] = [], fades: [Int] = []
        for node in nodes {
            if let id = node.maskID, maskIDs.contains(id) {
                if !pen.contains(id) { pen.append(id) }
            } else {
                fades.append(node.id)
            }
        }
        return .unpaint(masks: pen, fades: fades, nodes: nodes.map(\.id), at: at, duration: duration, curve: .editMotion)
    }

    /// A recolour: colour words normalise first; a plain colour on a filled closed shape sets the fill, with a darker
    /// line if it had a distinct tone.
    static func recolor(_ m: inout Mark, _ o: MarkOptions) {
        if m.kind == .part3d {
            let c = o.present("color") ?? o.present("fill") ?? o.present("line") ?? o.present("tone")
            if let c {
                let word = Tones.normalize(c.stringValue)
                var material = m.material?.asObject ?? MarkOptions()
                material["color"] = .string(m.three?.isTruthy == true ? Tones.resolveReal(word) : Tones.resolve(word))
                m.material = .object(material)
            }
            return
        }
        let text = { (key: String) in o.present(key).map(\.stringValue) }
        let color = Tones.normalize(text("color")), fill = Tones.normalize(text("fill"))
        let line = Tones.normalize(text("line") ?? text("tone"))
        if let fill, m.kind != .text, m.kind != .line, m.kind != .arrow { m.fill = fill }
        if let line { m.tone = line }
        guard let color, fill == nil, line == nil else { return }
        let filled = m.fill.truthy != nil && m.fill != "none" && (m.kind == .circle || m.kind == .ellipse || m.kind == .rect || m.kind == .poly || m.kind == .path)
        if !filled {
            m.tone = color
            return
        }
        let tonal = m.tone.truthy != nil && m.tone != m.fill && m.outline != false
        m.fill = color
        if tonal { m.tone = Tones.darker(color) }
    }

    /// A restyle: text takes font, size 13–72 and weight; other marks width 1–14, dash and brush. A colour field
    /// recolours as well.
    static func restyle(_ m: inout Mark, _ o: MarkOptions) {
        if m.kind == .label3d {
            if let size = o.present("size")?.numberValue, size > 0 { m.size = Swift.max(15, Swift.min(28, size)) }
            if o.present("color") != nil || o.present("fill") != nil || o.present("line") != nil { recolor(&m, o) }
            return
        }
        if m.kind == .text {
            if let font = (o.present("font") ?? o.present("style"))?.stringValue {
                let aliases = ["handwriting": "hand", "handwritten": "hand", "rounded": "title", "bold": "title", "plain": "body", "sans": "body", "typewriter": "mono", "code": "mono"]
                m.style = aliases[font] ?? font
            }
            if let size = o.present("size")?.numberValue, size > 0 { m.size = Swift.max(13, Swift.min(72, size)) }
            if let weight = o.present("weight") {
                switch weight.asString {
                case "bold": m.weight = 700
                case "normal": m.weight = 400
                default: m.weight = TextWeight(label: weight.stringValue)
                }
            }
        } else {
            if let width = (o.present("width") ?? o.present("size"))?.numberValue, width > 0 { m.size = Swift.max(1, Swift.min(14, width)) }
            if let dash = o.present("dash") {
                var on: DashSpec?
                if dash != .bool(false), dash.asString != "none", dash.isTruthy { on = dash.asNumber.map { .length($0) } ?? .automatic }
                if m.kind == .line || m.kind == .arrow {
                    m.dash = on
                } else if m.kind == .circle || m.kind == .ellipse || m.kind == .rect || m.kind == .poly || m.kind == .path {
                    m.dashOverride = on
                }
            }
            if let brush = o["brush"]?.asString.flatMap(Brush.init(rawValue:)) { m.brush = brush }
        }
        if o.present("color") != nil || o.present("fill") != nil || o.present("line") != nil { recolor(&m, o) }
    }

    private mutating func core(_ op: EditOp, parts: [DrawingPart], at: Double, pace: Double, index: Int, outcome: inout EditOutcome) throws -> Double {
        if op.kind == .startOver {
            let ms = everything(before: index)
            if ms.isEmpty {
                outcome.touched = []
                return at
            }
            let end = erase(ms, at: at, brisk: true, pace: pace, into: &outcome.motions)
            outcome.touched = ms.map { "m\($0)" }
            lastChange = "everything (startOver)"
            return end
        }
        let target = op.target ?? .single("")
        var resolved = resolve(target, parts: parts)
        resolved.marks = resolved.marks.filter { $0 < index || $0 >= PainterConstants.editMarkBase }
        if !resolved.bad.isEmpty, resolved.marks.isEmpty { throw EditFailure(message: "unknown id " + resolved.bad.joined(separator: ", ")) }
        if resolved.marks.isEmpty { throw EditFailure(message: "nothing left to change in " + target.quoted) }
        if !resolved.bad.isEmpty { outcome.warning = "unknown id " + resolved.bad.joined(separator: ", ") }
        let ms = resolved.marks
        let label = !resolved.parts.isEmpty ? resolved.parts.map(\.id).joined(separator: ",") : ms.map { "m\($0)" }.joined(separator: ",")
        outcome.touched = !resolved.parts.isEmpty ? resolved.parts.map(\.id) : ms.map { "m\($0)" }
        var end = at
        switch op.kind {
        case .recolor, .restyle:
            let painted = ms.filter { i in
                guard let k = mark(i)?.kind else { return true }
                return k != .stage3d && k != .motion3d && k != .camera3d
            }
            if painted.isEmpty { throw EditFailure(message: "to change a 3D figure, edit its parts (recolor their m-numbers) or its camera") }
            for i in painted {
                updateMark(i) { m in
                    if op.kind == .recolor { DrawingBoard.recolor(&m, op.options) } else { DrawingBoard.restyle(&m, op.options) }
                }
            }
            end = repaint(painted, pace: MarkTiming.repaintPace * pace, at: at, outcome: &outcome)

        case .scale where ms.allSatisfy({ mark($0)?.kind == .part3d }):
            let k3 = clampScale(op.k)
            for i in ms {
                updateMark(i) { $0.scale3 = .number(($0.scale3?.numberValue.flatMap { $0 == 0 ? nil : $0 } ?? 1) * k3) }
            }
            end = repaint(ms, pace: MarkTiming.repaintPace * pace, at: at, outcome: &outcome)

        case .move, .moveTo, .scale:
            guard Edges.union(ms.map(box)) != nil else { throw EditFailure(message: "cannot tell where \(label) is") }
            let kIn = op.kind == .scale ? clampScale(op.k) : 1
            let glideTime = MarkTiming.glideDuration * pace
            let groups = op.kind == .scale ? clusters(ms) : [ms]
            for g in groups {
                guard let b = Edges.union(g.map(box)) else { continue }
                let cx = (b.x0 + b.x1) / 2, cy = (b.y0 + b.y1) / 2
                var dx = op.dx ?? 0, dy = op.dy ?? 0
                let kFit = Swift.min((width - 8) / Swift.max(1, b.x1 - b.x0), (height - 8) / Swift.max(1, b.y1 - b.y0))
                let k = kIn > 1 ? Swift.max(1, Swift.min(kIn, kFit)) : kIn
                if k < kIn { outcome.note = "scale limited to \(JS.fixedString(k, 2)) so it stays on the card" }
                if op.kind == .moveTo {
                    dx = (op.x.flatMap { $0.isFinite ? $0 : nil } ?? cx) - cx
                    dy = (op.y.flatMap { $0.isFinite ? $0 : nil } ?? cy) - cy
                }
                let nb = Edges(cx + (b.x0 - cx) * k + dx, cy + (b.y0 - cy) * k + dy, cx + (b.x1 - cx) * k + dx, cy + (b.y1 - cy) * k + dy)
                if nb.x1 - nb.x0 <= width - 8 {
                    if nb.x0 < 4 { dx += 4 - nb.x0 } else if nb.x1 > width - 4 { dx -= nb.x1 - (width - 4) }
                }
                if nb.y1 - nb.y0 <= height - 8 {
                    if nb.y0 < 4 { dy += 4 - nb.y0 } else if nb.y1 > height - 4 { dy -= nb.y1 - (height - 4) }
                }
                for i in g {
                    let a = mark(i)?.xf ?? .identity
                    let to = MarkTransform(k: a.k * k, tx: k * a.tx + cx * (1 - k) + dx, ty: k * a.ty + cy * (1 - k) + dy)
                    updateMark(i) { $0.xf = to }
                    if isDrawn(i) {
                        glide(i, to: to, at: at, duration: glideTime, into: &outcome.motions)
                        end = at + glideTime
                    }
                }
            }

        case .erase:
            end = erase(ms, at: at, pace: pace, into: &outcome.motions)

        case .highlight:
            guard Edges.union(ms.map(box)) != nil else { throw EditFailure(message: "cannot tell where \(label) is") }
            let tone = Tones.normalize(op.options["color"].flatMap { $0.isTruthy ? $0.stringValue : nil }).truthy ?? "coral"
            var made: [Int] = []
            for g in clusters(ms) {
                guard let b = Edges.union(g.map(box)) else { continue }
                let w = b.x1 - b.x0, h = b.y1 - b.y0
                let members = g.compactMap { mark($0) }
                let thin = members.allSatisfy { ($0.kind == .line || $0.kind == .arrow) && $0.pts != nil } && (g.count <= 3 || Swift.min(w, h) < 0.25 * Swift.max(w, h))
                var additions: [Mark] = []
                if members.allSatisfy({ $0.kind == .text }) {
                    var band = Mark(kind: .highlight)
                    band.at = CGPoint(x: b.x0 - 6, y: b.y0 - 2)
                    band.w = w + 12
                    band.h = h + 4
                    band.tone = tone
                    additions = [band]
                } else if thin {
                    additions = members.map { m in
                        let xf = m.xf ?? .identity
                        var stroke = Mark(kind: .line)
                        stroke.pts = (m.pts ?? []).map(xf.apply)
                        stroke.smooth = m.smooth
                        stroke.brush = .marker
                        stroke.size = 13
                        stroke.alpha = 0.5
                        stroke.tone = tone
                        stroke.taper = 0.4
                        return stroke
                    }
                } else {
                    var loop = Mark(kind: .ellipse)
                    loop.at = CGPoint(x: (b.x0 + b.x1) / 2, y: (b.y0 + b.y1) / 2)
                    loop.rx = Swift.min(width / 2, w / 2 * 1.12 + 12)
                    loop.ry = Swift.min(height / 2, h / 2 * 1.12 + 12)
                    loop.tone = tone
                    loop.size = 4.5
                    loop.wobble = 1.6
                    additions = [loop]
                }
                for m in additions {
                    let i = addEditMark(m)
                    depthKeys[i] = 1_000_000 + Double(i)
                    made.append(i)
                }
            }
            nextAddedPart += 1
            var part = DrawingPart(id: "x\(nextAddedPart)", marks: made)
            part.desc = "coral mark on " + label
            addedParts.append(part)
            var t = at
            end = at
            for i in made {
                if mark(i)?.isSkipped == true { continue }
                let result = paintAt(i, depth: depthKeys[i] ?? Double(i), at: t, pace: 0.8 * pace, repaint: false)
                outcome.painted.append(result.painted)
                end = Swift.max(end, t + result.duration)
                t += result.advance
            }
            outcome.touched = [part.id]
            outcome.target = label

        default:
            throw EditFailure(message: "a program cannot make this edit: \(op.kind.rawValue)")
        }
        lastChange = "\(outcome.target ?? outcome.touched.joined(separator: ",")) (\(op.kind.rawValue))"
        return end
    }

    /// A program's edit mark drawn at `startAt` on the board's clock, at `pace`. Failure is not fatal: it reports a
    /// warning. Returns how long it takes.
    mutating func runEditMark(index i: Int, startAt: Double, pace rawPace: Double) -> Double {
        guard let op = mark(i)?.op else { return 0 }
        if op.kind == .turn { return 0 }
        let at = Swift.max(0, startAt - currentNow)
        let pace = rawPace == 0 ? 1 : rawPace
        var outcome = EditOutcome()
        do {
            let parts = op.kind == .startOver ? [] : parts().parts
            outcome.duration = Swift.max(0, try core(op, parts: parts, at: at, pace: pace, index: i, outcome: &outcome) - at)
        } catch let failure as EditFailure {
            outcome.ok = false
            outcome.error = failure.message
            outcome.duration = 0
        } catch {
            outcome.ok = false
            outcome.error = String(describing: error)
            outcome.duration = 0
        }
        let call = "\(op.kind.rawValue)(\(op.target?.quoted ?? ""))"
        if !outcome.ok {
            addReportWarning("\(call) changed nothing: \(outcome.error ?? "")")
        } else if let warning = outcome.warning {
            addReportWarning("\(call): \(warning)")
        }
        updateMark(i) { $0.result = EditResult(ok: outcome.ok, error: outcome.error, touched: outcome.touched, duration: JS.fixed(outcome.duration, 3)) }
        outcome.windowUpdates = takePendingWindowUpdates()
        setPendingEdit(outcome)
        return outcome.duration
    }

    /// Erases for good, brisk, and flags the marks dropped.
    public mutating func dropNow(_ ms: [Int], now: Double) -> [PaintMotion] {
        currentNow = now
        var motions: [PaintMotion] = []
        _ = erase(ms, at: 0, brisk: true, into: &motions)
        for i in ms { updateMark(i) { $0.isDropped = true } }
        return motions
    }
}
