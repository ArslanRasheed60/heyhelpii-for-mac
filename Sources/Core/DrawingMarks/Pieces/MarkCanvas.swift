import CoreGraphics
import Foundation

/// A line the program said, and where its marks start.
public struct ProgramSay: Sendable, Hashable, Codable {
    public var text: String
    /// The mark count when it was said.
    public var at: Int
    public var step: Double
    public var turn: Int?

    public init(text: String, at: Int, step: Double, turn: Int? = nil) {
        self.text = text
        self.at = at
        self.step = step
        self.turn = turn
    }
}

public enum MarkProgramError: Error, Equatable, CustomStringConvertible {
    case tooManyMarks

    public var description: String {
        switch self {
        case .tooManyMarks: return "too many marks (the limit is \(PainterConstants.markLimit))"
        }
    }
}

/// `{box}`, what `photo` and `dreamMedal` return.
public struct PieceBox: Sendable, Hashable {
    public var box: Box
    public init(box: Box) { self.box = box }
}

/// The writing area `paper` returns, where the program draws.
public struct PaperArea: Sendable, Hashable {
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
}

/// What `jobTicket` returns.
public struct JobTicketResult: Sendable, Hashable {
    public var box: Box
    public var button: Box?
}

/// The program-time canvas: the state a drawing program builds its marks against, and every primitive and piece of its
/// vocabulary.
///
/// To get the marks a call made, wrap it in `capturing`.
public struct MarkCanvas: Sendable {
    public let config: CanvasConfig
    public let host: CanvasHost

    public internal(set) var marks: [Mark] = []
    public private(set) var says: [ProgramSay] = []
    public private(set) var warnings: [String] = []

    private var currentStep = 1.0
    private var currentTurn = 0
    private var cue: String?
    private var noise = SeededNoise.forProgram()

    // Module state of the pieces, reset per program run.
    public internal(set) var pills: [Box] = []
    public internal(set) var marked: [Box] = []
    public internal(set) var boards: [Box] = []
    var cheered = false
    var photoPages: Set<String> = []
    public internal(set) var stageBoxes: [Box] = []
    var stageCount = 0

    public init(config: CanvasConfig, host: CanvasHost = CanvasHost()) {
        self.config = config
        self.host = host
    }

    public var width: Double { config.width }
    public var height: Double { config.height }
    public var palette: InkPalette { config.palette }

    func pt(_ v: Double) -> Double { config.pt(v) }

    /// Runs a piece and returns its result along with the marks it pushed.
    public mutating func capturing<Output>(_ body: (inout MarkCanvas) throws -> Output) rethrows -> (output: Output, marks: [Mark]) {
        let first = marks.count
        let output = try body(&self)
        return (output, Array(marks[first...]))
    }

    /// Up to 40 distinct warnings.
    mutating func warn(_ text: String) {
        if warnings.count < PainterConstants.warningLimit, !warnings.contains(text) { warnings.append(text) }
    }

    /// `random()` / `Math.random()`: seeded, so the same program always draws the same picture.
    public mutating func random() -> Double { noise.next() }

    @discardableResult
    mutating func push(_ base: Mark, _ options: MarkOptions = [:]) throws -> Mark {
        if marks.count >= PainterConstants.markLimit { throw MarkProgramError.tooManyMarks }
        var m = base
        m.apply(options)
        if m.step == nil { m.step = currentStep }
        if currentTurn != 0, m.turn == nil { m.turn = currentTurn }
        if let c = cue, !c.isEmpty, m.say.truthy == nil, m.kind != .edit {
            m.say = c
            cue = nil
        }
        marks.append(m)
        return m
    }

    /// Replaces the mark just pushed: `const m = push(...); m.look = …`.
    mutating func amendLast(_ change: (inout Mark) -> Void) {
        guard !marks.isEmpty else { return }
        change(&marks[marks.count - 1])
    }

    // MARK: Control

    public mutating func step(_ n: Double) { currentStep = n }

    public mutating func say(_ text: String) {
        cue = text
        says.append(ProgramSay(text: text, at: marks.count, step: currentStep, turn: currentTurn != 0 ? currentTurn : nil))
    }

    // MARK: Primitives.

    @discardableResult
    public mutating func line(_ pts: [CGPoint], _ options: MarkOptions = [:]) throws -> Mark {
        var m = Mark(kind: .line)
        m.pts = pts
        return try push(m, options)
    }

    @discardableResult
    public mutating func curve(_ pts: [CGPoint], _ options: MarkOptions = [:]) throws -> Mark {
        var m = Mark(kind: .line)
        m.pts = pts
        m.smooth = true
        return try push(m, options)
    }

    @discardableResult
    public mutating func circle(_ x: Double, _ y: Double, _ r: Double, _ options: MarkOptions = [:]) throws -> Mark {
        var m = Mark(kind: .circle)
        m.at = CGPoint(x: x, y: y)
        m.r = r
        return try push(m, options)
    }

    @discardableResult
    public mutating func ellipse(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ options: MarkOptions = [:]) throws -> Mark {
        var m = Mark(kind: .ellipse)
        m.at = CGPoint(x: x, y: y)
        m.rx = rx
        m.ry = ry
        return try push(m, options)
    }

    @discardableResult
    public mutating func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ options: MarkOptions = [:]) throws -> Mark {
        var m = Mark(kind: .rect)
        m.at = CGPoint(x: x, y: y)
        m.w = w
        m.h = h
        return try push(m, options)
    }

    @discardableResult
    public mutating func poly(_ pts: [CGPoint], _ options: MarkOptions = [:]) throws -> Mark {
        var m = Mark(kind: .poly)
        m.pts = pts
        return try push(m, options)
    }

    @discardableResult
    public mutating func path(_ d: String, _ options: MarkOptions = [:]) throws -> Mark {
        var m = Mark(kind: .path)
        m.d = d
        return try push(m, options)
    }

    @discardableResult
    public mutating func text(_ x: Double, _ y: Double, _ text: String, _ options: MarkOptions = [:]) throws -> Mark {
        var m = Mark(kind: .text)
        m.at = CGPoint(x: x, y: y)
        let linked = LinkedText(text)
        m.text = linked.text
        m.link = linked.link
        return try push(m, options)
    }

    @discardableResult
    public mutating func arrow(_ pts: [CGPoint], _ options: MarkOptions = [:]) throws -> Mark {
        var m = Mark(kind: .arrow)
        m.pts = pts
        return try push(m, options)
    }

    /// The marker band. `highlight(id, colour)` is the edit of the same name.
    @discardableResult
    public mutating func highlight(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ options: MarkOptions = [:]) throws -> Mark {
        var m = Mark(kind: .highlight)
        m.at = CGPoint(x: x, y: y)
        m.w = w
        m.h = h
        return try push(m, options)
    }

    @discardableResult
    public mutating func dot(_ x: Double, _ y: Double, _ r: Double, _ options: MarkOptions = [:]) throws -> Mark {
        var m = Mark(kind: .dot)
        m.at = CGPoint(x: x, y: y)
        m.r = r
        return try push(m, options)
    }

    /// A real photo found for `query`, filling the box.
    @discardableResult
    public mutating func image(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ options: MarkOptions = [:]) throws -> Mark {
        var m = Mark(kind: .image)
        m.at = CGPoint(x: x, y: y)
        m.w = w
        m.h = h
        return try push(m, options)
    }

    /// `__window`: the pieces call it, never a program directly.
    @discardableResult
    public mutating func window(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ options: MarkOptions = [:]) throws -> Mark {
        var m = Mark(kind: .window)
        m.at = CGPoint(x: x, y: y)
        m.w = w
        m.h = h
        return try push(m, options)
    }

    /// Paints an empty group in this build: no SMILES drawer ships.
    @discardableResult
    public mutating func molecule(_ smiles: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ options: MarkOptions = [:]) throws -> Mark {
        var m = Mark(kind: .molecule)
        m.smiles = smiles
        m.at = CGPoint(x: x, y: y)
        m.w = w
        m.h = h
        return try push(m, options)
    }

    /// A 3D mark the stage builder made (`part3d`, `label3d`, `tick3d`, `motion3d`, `camera3d`), or any other prepared mark.
    @discardableResult
    public mutating func add(_ mark: Mark) throws -> Mark { try push(mark) }

    // MARK: Edits as marks.

    @discardableResult
    private mutating func edit(_ op: EditOp) throws -> Mark {
        if op.target?.isMissing ?? true, op.kind != .startOver, op.kind != .turn {
            warn("\(op.kind.rawValue)() needs a part id like \"p3\"")
        }
        var m = Mark(kind: .edit)
        m.op = op
        return try push(m)
    }

    @discardableResult
    public mutating func erase(_ id: EditTarget) throws -> Mark { try edit(EditOp(kind: .erase, target: id)) }

    /// `colour` is a word or hex, or an object with `color`, `fill`, `line`, `tone`.
    @discardableResult
    public mutating func recolor(_ id: EditTarget, _ colour: MarkValue) throws -> Mark {
        let options = colour.asObject ?? ["color": colour]
        return try edit(EditOp(kind: .recolor, target: id, options: options))
    }

    @discardableResult
    public mutating func restyle(_ id: EditTarget, _ options: MarkOptions = [:]) throws -> Mark {
        try edit(EditOp(kind: .restyle, target: id, options: options))
    }

    @discardableResult
    public mutating func move(_ id: EditTarget, _ dx: Double, _ dy: Double) throws -> Mark {
        var op = EditOp(kind: .move, target: id)
        op.dx = dx.isNaN ? 0 : dx
        op.dy = dy.isNaN ? 0 : dy
        return try edit(op)
    }

    /// A coordinate left nil stays where it is.
    @discardableResult
    public mutating func moveTo(_ id: EditTarget, _ x: Double?, _ y: Double?) throws -> Mark {
        var op = EditOp(kind: .moveTo, target: id)
        op.x = x
        op.y = y
        return try edit(op)
    }

    @discardableResult
    public mutating func scale(_ id: EditTarget, _ k: Double) throws -> Mark {
        var op = EditOp(kind: .scale, target: id)
        op.k = k
        return try edit(op)
    }

    /// Marks a part that is already there. `colour` is a word, or an object with `color`.
    @discardableResult
    public mutating func highlight(_ id: EditTarget, _ colour: MarkValue? = nil) throws -> Mark {
        var op = EditOp(kind: .highlight, target: id)
        let word = colour?.asObject.map { $0["color"] ?? .null } ?? colour
        if let word, !word.isNull { op.options["color"] = word }
        return try edit(op)
    }

    /// Everything already on the card un-draws; the rest of the program is a fresh drawing.
    @discardableResult
    public mutating func startOver() throws -> Mark { try edit(EditOp(kind: .startOver)) }

    /// `__turn(n, keep)`, written by the canvas when a drawing continues, never by the model.
    @discardableResult
    public mutating func beginTurn(_ n: Int?, keep: Int?) throws -> Mark {
        currentTurn = n.flatMap { $0 == 0 ? nil : $0 } ?? currentTurn + 1
        currentStep = 1
        cue = nil
        var op = EditOp(kind: .turn)
        op.turn = currentTurn
        op.keep = keep
        return try edit(op)
    }

    // MARK: Shared geometry helpers

    func clampBox(_ b: Box) -> Box { Placement.clamp(b, width: width, height: height) }
    func isOnCanvas(_ b: Box) -> Bool { Placement.onCanvas(b, width: width, height: height) }

    /// `clearOfFigures`, recording its warning.
    public mutating func clearOfFigures(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGPoint {
        let result = Placement.clearOfFigures(x: x, y: y, w: w, h: h, stageBoxes: stageBoxes, width: width, height: height, busyFor: host.busyFor)
        if let warning = result.warning { warn(warning) }
        return result.point
    }

    public var inkBoxes: [Box] { MarkBoxes.inkBoxes(marks) }
}

/// A link written into card text is shown as its short name, and the mark keeps the address.
struct LinkedText {
    var text: String
    var link: String?

    private static let markdown = try! NSRegularExpression(pattern: "\\[([^\\]\\n]{1,80})\\]\\((https?://[^\\s)]+)\\)", options: [.caseInsensitive])
    private static let bare = try! NSRegularExpression(pattern: "https?://[^\\s)\\]]+", options: [.caseInsensitive])
    private static let longURL = 32

    init(_ value: String) {
        text = value
        guard value.range(of: "https?://", options: [.regularExpression, .caseInsensitive]) != nil else { return }
        var link: String?
        var shown = value as NSString
        for match in LinkedText.markdown.matches(in: shown as String, range: NSRange(location: 0, length: shown.length)).reversed() {
            let label = shown.substring(with: match.range(at: 1))
            shown = shown.replacingCharacters(in: match.range, with: label) as NSString
        }
        if let first = LinkedText.markdown.firstMatch(in: value, range: NSRange(location: 0, length: (value as NSString).length)) {
            link = (value as NSString).substring(with: first.range(at: 2))
        }
        let bareMatches = LinkedText.bare.matches(in: shown as String, range: NSRange(location: 0, length: shown.length))
        if link == nil, let first = bareMatches.first { link = shown.substring(with: first.range) }
        for match in bareMatches.reversed() {
            let url = shown.substring(with: match.range)
            if JS.length(url) <= LinkedText.longURL { continue }
            shown = shown.replacingCharacters(in: match.range, with: LinkedText.short(url)) as NSString
        }
        if let link {
            text = shown as String
            self.link = link
        }
    }

    private static func short(_ url: String) -> String {
        let schemeEnd = url.range(of: "://")!.upperBound
        let rest = url[schemeEnd...]
        let hostEnd = rest.firstIndex { $0 == "/" || $0 == "?" || $0 == "#" } ?? rest.endIndex
        var host = String(rest[..<hostEnd])
        if host.lowercased().hasPrefix("www.") { host = String(host.dropFirst(4)) }
        let tail = rest[hostEnd...]
        return host + (tail.utf16.count > 1 ? "/…" : "")
    }
}
