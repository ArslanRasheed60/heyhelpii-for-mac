import Foundation

/// How far along the drawing is, as the state text's first line says it.
public enum DrawingStatus: Sendable, Hashable {
    /// A turn has been continued: everything from earlier turns is on screen.
    case continued
    case finished
    case paused
    case drawing
    case none

    var text: String {
        switch self {
        case .continued: return "The drawing is complete and fully on screen."
        case .finished: return "The drawing is finished."
        case .paused: return "The drawing is paused partway (more may follow)."
        case .drawing: return "The drawing is still in progress."
        case .none: return ""
        }
    }

    /// `finished or (done and not paused)`: it can read finished while marks still wait.
    public static func computed(isFinished: Bool, isDone: Bool, isPaused: Bool) -> DrawingStatus {
        isFinished || (isDone && !isPaused) ? .finished : isPaused ? .paused : .drawing
    }
}

/// The card as short lines a model can read: every part with its id, what it is, its box and its marks.
public enum DrawingStateText {
    /// The label of one mark in a list.
    public static func label(of m: Mark) -> String {
        switch m.kind {
        case .stage3d: return "3D figure \(m.id ?? "undefined")"
        case .part3d: return "\(m.id ?? "undefined") \(describe3DPart(m, withoutPlace: false))"
        case .label3d: return "3D label \"\(JS.prefix(m.text ?? "undefined", 30))\""
        case .motion3d: return "3D motion \(m.motion?.asObject?["kind"]?.stringValue ?? "") on \(m.motion?.asObject?["target"]?.stringValue ?? "")"
        case .camera3d: return "3D camera"
        case .tick3d: return "3D tick (moves the mechanism each frame)"
        case .text:
            let size = JS.string(JS.round(MarkBoxes.textSize(m)))
            let weight = m.weight.map { " weight \($0.label)" } ?? ""
            return "text \(m.style.truthy ?? "hand") \(size) \(m.tone.truthy ?? "ink")\(weight)"
        case .highlight: return "highlight \(m.tone.truthy ?? "butter")"
        case .window:
            let title = m.title.truthy.map { " \"" + JS.prefix($0, 30) + "\"" } ?? ""
            return "window\(title) \(m.board.truthy ?? "plain") board"
        case .dot: return "dot \(m.tone.truthy ?? "ink")"
        default: break
        }
        let kind = m.kind == .line && m.smooth == true ? "curve" : m.kind.rawValue
        var bits: [String] = []
        if let fill = m.fill.truthy, fill != "none" { bits.append("fill " + fill) }
        if m.outline != false || m.fill.truthy == nil { bits.append((bits.isEmpty ? "" : "line ") + (m.tone.truthy ?? "ink")) }
        if ((m.kind == .line || m.kind == .arrow) && m.dash != nil) || m.dashOverride != nil { bits.append("dashed") }
        return kind + (bits.isEmpty ? "" : " " + bits.joined(separator: " "))
    }

    private static func vector(_ v: MarkValue?) -> String {
        guard let list = v?.asArray else { return "" }
        return "[" + list.map { JS.string(JS.fixed($0.numberValue ?? 0, 2)) }.joined(separator: ",") + "]"
    }

    /// A 3D part in the card's words: kind, size, place, colour.
    static func describe3DPart(_ m: Mark, withoutPlace: Bool) -> String {
        let p = m.params?.asObject ?? MarkOptions()
        var bits = [m.partKind ?? "undefined"]
        let ends = p["from"]?.asArray != nil && p["to"]?.asArray != nil
        for key in ["r", "h", "size", "inner", "outer", "tube", "depth"] {
            guard let value = p.present(key), !(ends && key == "h") else { continue }
            if value.asArray != nil {
                bits.append(key + "=" + vector(value))
            } else {
                bits.append(key + "=" + JS.string(JS.fixed(value.numberValue ?? .nan, 2)))
            }
        }
        if ends, !withoutPlace { bits.append("from " + vector(p["from"]) + " to " + vector(p["to"])) }
        if let points = p["points"]?.asArray { bits.append("\(points.count) points") }
        if let profile = p["profile"]?.asArray { bits.append("profile of \(profile.count) points") }
        let position = m.pos?.asArray
        if !withoutPlace, (m.partKind != "group" && !ends) || (position?.contains { $0.numberValue.map { $0 != 0 } ?? false } ?? false) { bits.append("at " + vector(m.pos)) }
        if !withoutPlace, m.rotate3?.asArray?.contains(where: { $0.numberValue.map { $0 != 0 } ?? false }) ?? false { bits.append("rotate " + vector(m.rotate3)) }
        let material = m.material?.asObject
        if let color = material?.truthyString("color") { bits.append(color) }
        if m.three?.isTruthy == true, let material, material.isTruthy("mat") || material.isTruthy("tint") {
            let words = [material.truthyString("mat"), material.truthyString("tint").map(Tones.name(of:))].compactMap { $0 }
            bits.append(words.joined(separator: " "))
        }
        if let parent = m.parent.truthy { bits.append("in " + parent) }
        let prefix = m.three?.isTruthy == true ? m.name.truthy.map { $0 + ": " } ?? "" : ""
        return prefix + bits.joined(separator: " ")
    }

    struct Context {
        var width: Double
        var height: Double
        var says: [ProgramSay]
        var status: DrawingStatus
        var request: String?
        var last: String?
        var pointed: String?
    }

    /// The text within `maxChars`: past it, parts list their mark ranges only, then the oldest are summed up in one
    /// line.
    static func text(_ list: DrawingPartList, context: Context, maxChars: Int?, mark: (Int) -> Mark?) -> String {
        guard let maxChars, maxChars > 0 else { return render(list, context, brief: false, skip: [], mark: mark) }
        let full = render(list, context, brief: false, skip: [], mark: mark)
        if JS.length(full) <= maxChars { return full }
        var brief = render(list, context, brief: true, skip: [], mark: mark)
        let shown = list.parts.filter { !$0.visible.isEmpty }
        var skip = 1
        while JS.length(brief) > maxChars, skip < shown.count {
            brief = render(list, context, brief: true, skip: Array(shown.prefix(skip)), mark: mark)
            skip += 1
        }
        return brief
    }

    private static func range(_ vis: [Int]) -> String { vis.count > 1 ? "m\(vis[0])–m\(vis[vis.count - 1])" : "m\(vis[0])" }

    private static func markList(_ p: DrawingPart, brief: Bool, mark: (Int) -> Mark?) -> String {
        let plural = p.visible.count > 1 ? "s" : ""
        if p.piece != nil, brief || p.visible.count > 3 || p.visible.contains(where: { mark($0)?.kind == .text }) {
            let words = p.visible.compactMap(mark).filter { $0.kind == .text && ($0.text ?? "undefined") != p.pieceText }.map { "\"" + JS.clip($0.text ?? "undefined", 26) + "\"" }
            let also = words.isEmpty ? "" : ", also says " + words.prefix(4).joined(separator: ", ") + (words.count > 4 ? ", …" : "")
            return "\(p.visible.count) mark\(plural) (\(range(p.visible)))\(also)"
        }
        if brief { return "\(p.visible.count) mark\(plural) (\(range(p.visible)))" }
        if p.statements.count > 1, p.statements.allSatisfy({ $0.call != nil && $0.endMark - $0.firstMark >= 3 }), !p.visible.contains(where: { mark($0)?.kind.is3D == true }) {
            return p.statements.compactMap { t -> String? in
                let v = p.visible.filter { $0 >= t.firstMark && $0 < t.endMark }
                guard let first = v.first, let last = v.last else { return nil }
                return "\(JS.clip(t.call ?? "", 44)) (m\(first)–m\(last))"
            }.joined(separator: " + ")
        }
        struct Run {
            var label: String
            var a: Int
            var b: Int
            var n: Int
            var first: Mark
            var last: Mark
        }
        var runs: [Run] = []
        for i in p.visible {
            guard let m = mark(i) else { continue }
            let label = m.kind == .part3d ? "part3d|" + describe3DPart(m, withoutPlace: true) : self.label(of: m)
            if let r = runs.last, r.label == label, m.kind != .text, r.b == i - 1 {
                runs[runs.count - 1].b = i
                runs[runs.count - 1].n += 1
                runs[runs.count - 1].last = m
            } else {
                runs.append(Run(label: label, a: i, b: i, n: 1, first: m, last: m))
            }
        }
        return runs.map { r in
            if r.label.hasPrefix("part3d|") {
                if r.n > 1 { return "\(r.n)× \(r.first.id ?? "")–\(r.last.id ?? "") \(r.label.dropFirst(7)) (m\(r.a)–m\(r.b))" }
                return "\(self.label(of: r.first)) (m\(r.a))"
            }
            let count = r.n > 1 ? "\(r.n)× " : ""
            let quote = r.first.kind == .text && p.visible.count > 1 ? " \"\(JS.clip(r.first.text ?? "undefined", 30))\"" : ""
            let id = r.n > 1 ? "m\(r.a)–m\(r.b)" : "m\(r.a)"
            return "\(count)\(r.label)\(quote) (\(id))"
        }.joined(separator: " + ")
    }

    private static func render(_ d: DrawingPartList, _ o: Context, brief: Bool, skip: [DrawingPart], mark: (Int) -> Mark?) -> String {
        var out: [String] = []
        var seen: Set<String> = []
        let multi = o.says.contains { ($0.turn ?? 1) > 1 } || d.parts.contains { !$0.visible.isEmpty && $0.turn > 1 }
        let saidIn = { (turn: Int, step: Double?) -> String in
            o.says.filter { ($0.turn ?? 1) == turn && $0.step == step }.map(\.text).joined(separator: " ")
        }
        let request = o.request.map { " Asked for: \"\(JS.clip($0, 160))\"." } ?? ""
        out.append(JS.trim("Card \(JS.string(o.width)) x \(JS.string(o.height)) (x right, y down).\(request) \(o.status.text)"))
        if !d.helpers.isEmpty { out.append("Helper functions defined by the program (you can call them): " + d.helpers.prefix(12).joined(separator: ", ")) }
        if !d.figures.isEmpty {
            out.append("3D figures (constants in the card's code; extend them and never draw a duplicate): " + d.figures.map { "\($0.name) is \($0.stage) (its parts: \($0.stage)p1, \($0.stage)p2, … listed below)" }.joined(separator: "; "))
        }
        let skipped = Set(skip.map(\.id))
        if !skipped.isEmpty {
            struct IDRun {
                var prefix: String
                var a: Int
                var b: Int
            }
            var runs: [IDRun] = []
            for part in skip {
                let letters = part.id.prefix { $0.isLetter }
                guard let n = Int(part.id.dropFirst(letters.count)) else { continue }
                if let last = runs.last, last.prefix == letters, last.b + 1 == n {
                    runs[runs.count - 1].b = n
                } else {
                    runs.append(IDRun(prefix: String(letters), a: n, b: n))
                }
            }
            let text = runs.map { $0.a == $0.b ? "\($0.prefix)\($0.a)" : "\($0.prefix)\($0.a)–\($0.prefix)\($0.b)" }.joined(separator: ", ")
            out.append("(\(skipped.count) older parts not listed: \(text))")
        }
        for p in d.parts {
            if p.visible.isEmpty || skipped.contains(p.id) { continue }
            let isAdded = p.id.hasPrefix("x")
            let key = "\(p.turn)/\(p.step.map(JS.string) ?? "null")"
            if let step = p.step, !seen.contains(key), !isAdded {
                seen.insert(key)
                let said = saidIn(p.turn, step)
                let name = multi ? "Turn \(p.turn), step \(JS.string(step))" : "Step \(JS.string(step))"
                out.append(name + (said.isEmpty ? "" : " · Helpii said: \"\(JS.clip(said, 170))\""))
            }
            if isAdded, !seen.contains("x") {
                seen.insert("x")
                out.append("Added by edits:")
            }
            let pendingNote = p.pending > 0 ? (p.pending == p.visible.count ? " (not drawn yet)" : " (\(p.pending) not drawn yet)") : ""
            out.append("  \(p.id) \(JS.clip(p.desc ?? "", 70)) \(Edges.formatted(p.box)): \(markList(p, brief: brief, mark: mark))\(pendingNote)")
        }
        let newest = d.parts.filter { !$0.visible.isEmpty && $0.pending == 0 }.last
        var tail: [String] = []
        if let newest { tail.append("newest part: \(newest.id)") }
        if let last = o.last { tail.append("last changed: \(last)") }
        if let pointed = o.pointed { tail.append("the user is pointing at: \(pointed)") }
        if !tail.isEmpty { out.append(tail.joined(separator: " · ")) }
        return out.joined(separator: "\n")
    }
}

extension DrawingBoard {
    /// `describe()`: parts over the program so far. `drawnOnly` leaves out marks still waiting for their line.
    public func parts(drawnOnly: Bool = false) -> DrawingPartList {
        PartDescriber.describe(program: program, added: addedParts, width: width, height: height, drawnOnly: drawnOnly, mark: { mark($0) }, box: { box($0) }, pending: { isPending($0) })
    }

    /// `state()`: what is on the card now as short lines for the model, or nil when nothing is drawn. Up to 12000
    /// characters.
    public func stateText(status: DrawingStatus, maxChars: Int? = 12000, request: String? = nil, pointed: String? = nil) -> String? {
        guard visibleCount > 0 else { return nil }
        let context = DrawingStateText.Context(width: width, height: height, says: says, status: status, request: request, last: lastChange, pointed: pointed)
        return DrawingStateText.text(parts(drawnOnly: true), context: context, maxChars: maxChars, mark: { mark($0) })
    }

    /// The last change, as the state text's tail says it.
    public var lastChangeDescription: String? { lastChange }
}

/// What the app reads about a program without painting it: its lines, the actions it will run, and whether it is a
/// picture.
public struct ProgramAnalysis: Sendable, Hashable {
    public struct Action: Sendable, Hashable {
        public var role: String
        public var x: Double
        public var y: Double
        public var r: Double
        public var box: Box?
        public var label: String?
        public var text: String?
        public var line: Int
        public var index: Int
    }

    public var lines: [String]
    public var actions: [Action]
    public var marks: Int
    /// Marks that are not host spots.
    public var inked: Int
    /// A card without `sourcePlate`, or at least 3 sketch strokes.
    public var picture: Bool
    public var firstLine: Int
    public var error: String?
    /// First 5.
    public var warnings: [String]
    public var pointingLines: [Int]
    public var cardLines: [Int]

    private static let actionRoles: Set<MarkRole> = [.point, .target, .hover, .type, .copy, .open, .handoff, .button, .tourJob, .tourTuck, .tourAsks, .tourNotch, .tourFade]

    /// `turnFirstMark` and `firstLine` scope a continued drawing to this turn.
    public init(marks: [Mark], says: [ProgramSay], turnFirstMark: Int = 0, firstLine: Int = 0, error: String? = nil, warnings: [String] = []) {
        lines = says.map(\.text)
        self.marks = marks.count
        self.firstLine = firstLine
        self.error = error
        self.warnings = Array(warnings.prefix(5))
        let lineOf = { (i: Int) in Swift.max(0, says.filter { $0.at <= i }.count - 1) }
        var actions: [Action] = []
        for (i, m) in marks.enumerated() where i >= turnFirstMark {
            let x = Double(m.at?.x ?? 0), y = Double(m.at?.y ?? 0)
            if m.kind == .image, let query = m.query.truthy {
                actions.append(Action(role: "photo", x: x, y: y, r: 0, box: Box(x, y, m.w ?? 0, m.h ?? 0), label: nil, text: query, line: lineOf(i), index: i))
                continue
            }
            if m.kind == .text, let link = m.link.truthy {
                actions.append(Action(role: "link", x: x, y: y, r: 0, box: nil, label: nil, text: link, line: lineOf(i), index: i))
                continue
            }
            guard let role = m.role, ProgramAnalysis.actionRoles.contains(role) else { continue }
            actions.append(Action(role: role.rawValue, x: x, y: y, r: m.ring.truthy ?? 0, box: m.box, label: m.label.truthy, text: m.payload, line: lineOf(i), index: i))
        }
        self.actions = actions
        let cardBoxes = marks.filter(\.isCardMark).compactMap(MarkBoxes.markBox)
        let onACard = Placement.onCardTest(cardBoxes)
        var pointing: Set<Int> = [], cards: Set<Int> = []
        for (i, m) in marks.enumerated() where i >= turnFirstMark {
            let line = lineOf(i)
            if m.isCardMark {
                cards.insert(line)
                continue
            }
            if !m.pointsAtScreen { continue }
            if let b = MarkBoxes.markBox(m), let onACard, onACard(b) { cards.insert(line) } else { pointing.insert(line) }
        }
        pointingLines = pointing.sorted()
        cardLines = cards.sorted()
        inked = marks.filter { !$0.isHostSpot }.count
        let sketchStrokes = marks.filter { m in
            !m.isHostSpot && !m.pointsAtScreen && !(m.role.map(Mark.notAPictureRoles.contains) ?? false) && m.kind != .text && m.kind != .highlight
        }.count
        picture = marks.contains { $0.isCardMark && $0.sourcePlate != true } || sketchStrokes >= 3
    }
}
