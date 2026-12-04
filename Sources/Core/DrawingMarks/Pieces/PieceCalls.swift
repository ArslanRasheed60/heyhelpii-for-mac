import CoreGraphics
import Foundation

/// Calling the vocabulary by name with JavaScript-typed arguments, so a runtime has one bridge and one place for argument forms and coercions.
///
/// `graph` and `timeline` return handles with methods and are called on `MarkCanvas` directly. A no-mark call (`plan`, `task`, `seen`, …) returns null.
/// `W`, `H`, `PI` and the `Math` functions are plain values for the runtime to bind; `Math.random` and `random` are both `call("random", [])`.
extension MarkCanvas {
    public enum CallError: Error, Equatable, CustomStringConvertible {
        case unknownCall(String)
        case notAVector(String)

        public var description: String {
            switch self {
            case .unknownCall(let name): return "\(name) is not defined"
            case .notAVector(let name): return "\(name) needs [x, y] points"
            }
        }
    }

    /// Every name `call` answers.
    public static let callableNames: Set<String> = PieceVocabulary.pieceNames.union([
        "line", "curve", "circle", "ellipse", "rect", "poly", "path", "text", "arrow", "highlight", "dot", "image", "molecule", "step", "say", "seen", "noted",
        "erase", "recolor", "restyle", "move", "moveTo", "scale", "startOver", "__turn", "__window", "__inkBoxes", "clearOfFigures", "random",
        "range", "lerp", "polar", "add", "sub", "mul", "mid", "along", "dist", "angle", "perp", "rotate",
    ])

    /// `a[0]`, `a[1]` of an argument: anything but null or nothing reads as numbers, a missing index as NaN.
    private static func vector(_ name: String, _ value: MarkValue?) throws -> (x: Double, y: Double) {
        guard let value, !value.isNull else { throw CallError.notAVector(name) }
        let items = value.asArray ?? []
        return (items.first?.numberValue ?? .nan, items.count > 1 ? items[1].numberValue ?? .nan : .nan)
    }

    private static func pairValue(_ x: Double, _ y: Double) -> MarkValue { .array([.number(x), .number(y)]) }

    private static func points(_ value: MarkValue?) -> [CGPoint] { value?.asArray?.compactMap(\.asPoint) ?? [] }

    private static func options(_ value: MarkValue?) -> MarkOptions { value?.asObject ?? MarkOptions() }

    /// `String(v == null ? '' : v)` and friends leave null and undefined out.
    private static func optionalString(_ value: MarkValue?) -> String? {
        guard let value, !value.isNull else { return nil }
        return value.stringValue
    }

    private static func boxResult(_ box: Box?) -> MarkValue { box?.asValue ?? .null }
    private static func boxObject(_ box: Box) -> MarkValue { ["box": box.asValue] }

    private static func anchorBox(_ value: MarkValue?) -> Box? {
        if let boxed = value?.asObject?["box"] { return Box(boxed) }
        return Box(value)
    }

    /// Runs `name(...args)` and returns what the program gets back. Marks accumulate in `marks`.
    @discardableResult
    public mutating func call(_ name: String, _ args: [MarkValue]) throws -> MarkValue {
        let arg = { (i: Int) -> MarkValue? in args.indices.contains(i) ? args[i] : nil }
        let num = { (i: Int) -> Double in arg(i)?.numberValue ?? .nan }
        let opts = { (i: Int) -> MarkOptions in MarkCanvas.options(arg(i)) }
        let str = { (i: Int) -> String? in MarkCanvas.optionalString(arg(i)) }
        let pts = { (i: Int) -> [CGPoint] in MarkCanvas.points(arg(i)) }
        let pair = { (i: Int) -> CGPoint? in arg(i)?.asPoint }
        switch name {
        // Control
        case "step": step(num(0))
        case "say": say(str(0) ?? "undefined")
        case "seen", "noted", "plan", "lessonTitle", "task", "waitForUser", "onScreen": break
        case "random": return .number(random())
        // The program's arithmetic helpers.
        case "range":
            let n = arg(0)?.numberValue ?? 0
            return .array((0..<(n >= 1 && n.isFinite ? Int(n) : 0)).map { .number(Double($0)) })
        case "lerp": return .number(MarkMath.lerp(num(0), num(1), num(2)))
        case "polar":
            let (cx, cy, r, a) = (num(0), num(1), num(2), num(3))
            return MarkCanvas.pairValue(cx + cos(a) * r, cy + sin(a) * r)
        case "add", "sub", "mid", "dist", "angle", "perp":
            let a = try MarkCanvas.vector(name, arg(0)), b = try MarkCanvas.vector(name, arg(1))
            switch name {
            case "add": return MarkCanvas.pairValue(a.x + b.x, a.y + b.y)
            case "sub": return MarkCanvas.pairValue(a.x - b.x, a.y - b.y)
            case "mid": return MarkCanvas.pairValue((a.x + b.x) / 2, (a.y + b.y) / 2)
            case "dist": return .number(hypot(b.x - a.x, b.y - a.y))
            case "angle": return .number(atan2(b.y - a.y, b.x - a.x))
            default:
                let length = hypot(b.x - a.x, b.y - a.y)
                let d = length == 0 || length.isNaN ? 1 : length
                return MarkCanvas.pairValue(-(b.y - a.y) / d, (b.x - a.x) / d)
            }
        case "mul":
            let a = try MarkCanvas.vector(name, arg(0)), k = num(1)
            return MarkCanvas.pairValue(a.x * k, a.y * k)
        case "along":
            let a = try MarkCanvas.vector(name, arg(0)), b = try MarkCanvas.vector(name, arg(1)), t = num(2)
            return MarkCanvas.pairValue(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
        case "rotate":
            let p = try MarkCanvas.vector(name, arg(0)), c = try MarkCanvas.vector(name, arg(1)), a = num(2)
            let (dx, dy) = (p.x - c.x, p.y - c.y)
            return MarkCanvas.pairValue(c.x + dx * cos(a) - dy * sin(a), c.y + dx * sin(a) + dy * cos(a))
        case "__turn":
            let n = arg(0)?.numberValue.map { Int($0) }
            let keep = arg(1).flatMap { $0.isNull ? nil : $0.numberValue.map { Int($0) } }
            return try beginTurn(n, keep: keep).asValue
        // Primitives
        case "line": return try line(pts(0), opts(1)).asValue
        case "curve": return try curve(pts(0), opts(1)).asValue
        case "circle": return try circle(num(0), num(1), num(2), opts(3)).asValue
        case "ellipse": return try ellipse(num(0), num(1), num(2), num(3), opts(4)).asValue
        case "rect": return try rect(num(0), num(1), num(2), num(3), opts(4)).asValue
        case "poly": return try poly(pts(0), opts(1)).asValue
        case "path": return try path(arg(0)?.stringValue ?? "undefined", opts(1)).asValue
        case "text": return try text(num(0), num(1), str(2) ?? "null", opts(3)).asValue
        case "arrow": return try arrow(pts(0), opts(1)).asValue
        case "dot": return try dot(num(0), num(1), num(2), opts(3)).asValue
        case "image": return try image(num(0), num(1), num(2), num(3), opts(4)).asValue
        case "__window": return try window(num(0), num(1), num(2), num(3), opts(4)).asValue
        case "molecule": return try molecule(str(0) ?? "undefined", num(1), num(2), num(3), num(4), opts(5)).asValue
        case "highlight":
            if arg(0)?.asNumber != nil { return try highlight(num(0), num(1), num(2), num(3), opts(4)).asValue }
            return try highlight(EditTarget(value: arg(0)), arg(1)).asValue
        // Edits
        case "erase": return try erase(EditTarget(value: arg(0))).asValue
        case "recolor": return try recolor(EditTarget(value: arg(0)), arg(1) ?? .null).asValue
        case "restyle": return try restyle(EditTarget(value: arg(0)), opts(1)).asValue
        case "move": return try move(EditTarget(value: arg(0)), arg(1)?.numberValue ?? 0, arg(2)?.numberValue ?? 0).asValue
        case "moveTo": return try moveTo(EditTarget(value: arg(0)), arg(1)?.numberValue, arg(2)?.numberValue).asValue
        case "scale": return try scale(EditTarget(value: arg(0)), num(1)).asValue
        case "startOver": return try startOver().asValue
        // Readers
        case "__inkBoxes": return .array(inkBoxes.map(\.asValue))
        case "clearOfFigures": return MarkValue(clearOfFigures(num(0), num(1), num(2), num(3)))
        // Screen pieces
        case "label": return MarkCanvas.boxResult(try label(num(0), num(1), str(2), opts(3)))
        case "tag": return MarkCanvas.boxResult(try tag(num(0), num(1), str(2)))
        case "point": try point(num(0), num(1), str(2))
        case "target", "hover":
            let isTarget = name == "target"
            if arg(3)?.asNumber != nil {
                if isTarget { try target(num(0), num(1), num(2), num(3), str(4)) } else { try hover(num(0), num(1), num(2), num(3), str(4)) }
            } else {
                let r = arg(2)?.numberValue
                if isTarget { try target(x: num(0), y: num(1), r: r, name: str(3)) } else { try hover(x: num(0), y: num(1), r: r, name: str(3)) }
            }
        case "frame": try frame(num(0), num(1), num(2), num(3), str(4), opts(5))
        case "ring": try ring(num(0), num(1), num(2), num(3), str(4), opts(5))
        case "ink": return try ink(pts(0), opts(1)).asValue
        case "inkCircle": return try inkCircle(num(0), num(1), num(2), opts(3)).asValue
        case "write": try write(num(0), num(1), str(2) ?? "undefined", opts(3))
        case "num": try num_(args)
        case "underline": return try underline(num(0), num(1), num(2), opts(3)).asValue
        case "connect":
            guard let a = pair(0), let b = pair(1) else { return .null }
            return try connect(a, b, opts(2)).asValue
        case "trace": return try trace(pts(0), opts(1)).asValue
        case "check": return try check(num(0), num(1), arg(2)?.numberValue).asValue
        case "cross": try cross(num(0), num(1), arg(2)?.numberValue)
        case "strike": return try strike(num(0), num(1), num(2)).asValue
        case "scroll": try scroll(num(0), num(1), direction: str(2) ?? "down", str(3))
        case "cheer": return MarkCanvas.boxResult(try cheer(num(0), num(1), str(2) ?? "(^_^)v"))
        case "spotlight":
            if let o = arg(0)?.asObject { return MarkCanvas.boxObject(try spotlight(nil, o).box) }
            let box = args.count >= 4 ? Box(num(0), num(1), num(2), num(3)) : nil
            return MarkCanvas.boxObject(try spotlight(box, opts(4)).box)
        // Cards
        case "paper":
            let area = try paper(num(0), num(1), num(2), num(3), opts(4))
            return ["x": .number(area.x), "y": .number(area.y), "w": .number(area.w), "h": .number(area.h)]
        case "receipt":
            let items = (arg(3)?.asArray ?? []).map(\.stringValue)
            try receipt(num(0), num(1), str(2) ?? "undefined", items, opts(4))
        case "clipping": try clipping(num(0), num(1), num(2), str(3) ?? "undefined", str(4) ?? "undefined", str(5), opts(6))
        case "sticky": try sticky(num(0), num(1), str(2) ?? "undefined", str(3) ?? "butter", opts(4))
        case "photo": return MarkCanvas.boxObject(try photo(num(0), num(1), num(2), num(3), str(4), str(5), opts(6)).box)
        case "tie":
            guard let from = pair(0), let box = MarkCanvas.anchorBox(arg(1)) else { return .null }
            return try tie(from, to: box, opts(2))?.asValue ?? .null
        case "source": return try source(num(0), num(1), str(2), str(3) ?? "undefined", opts(4)).asValue
        case "sources":
            let list = (arg(2)?.asArray ?? []).map { entry -> (domain: String?, name: String?) in
                if let pair = entry.asArray { return (pair.first.flatMap(MarkCanvas.optionalString), pair.count > 1 ? MarkCanvas.optionalString(pair[1]) : nil) }
                return (entry.asObject?.truthyString("domain"), entry.asObject?.truthyString("name"))
            }
            try sources(num(0), num(1), list, opts(3))
        case "legend":
            let items = (arg(2)?.asArray ?? []).map { entry -> (tone: String?, words: String?) in
                if let pair = entry.asArray { return (pair.first.flatMap(MarkCanvas.optionalString), pair.count > 1 ? MarkCanvas.optionalString(pair[1]) : nil) }
                return (entry.asObject?.truthyString("tone"), entry.asObject?.truthyString("label"))
            }
            return .number(try legend(num(0), num(1), items, opts(3)))
        // Actions
        case "typeText": return try typeText(num(0), num(1), str(2)).asValue
        case "copyText": return try copyText(str(0)).asValue
        case "openPage": return try openPage(str(0)).asValue
        case "handOff": return try handOff(arg(0)).asValue
        case "sfx": return try sfx(str(0)).asValue
        case "tourJob": return try tourJob(arg(0)).asValue
        case "tuckJobs": return try tuckJobs().asValue
        case "showNotch": return try showNotch(opts(0)).asValue
        case "fadeAway": return try fadeAway().asValue
        case "nextQuestions": return try nextQuestions(arg(0)?.asArray ?? []).asValue
        case "button":
            switch arg(0) {
            case .some(.array), .some(.object):
                guard let anchor = MarkCanvas.anchorBox(arg(0)) else { return .null }
                return MarkCanvas.boxResult(try button(on: anchor, str(1), opts(2)))
            default:
                return MarkCanvas.boxResult(try button(num(0), num(1), str(2), opts(3)))
            }
        case "jobTicket":
            let result = try jobTicket(num(0), num(1), opts(2))
            return ["box": result.box.asValue, "button": MarkCanvas.boxResult(result.button)]
        case "dreamMedal": return MarkCanvas.boxObject(try dreamMedal(num(0), num(1), str(2), opts(3)).box)
        default:
            throw CallError.unknownCall(name)
        }
        return .null
    }

    private mutating func num_(_ args: [MarkValue]) throws {
        let x = args.indices.contains(0) ? args[0].numberValue ?? .nan : .nan
        let y = args.indices.contains(1) ? args[1].numberValue ?? .nan : .nan
        let n = args.indices.contains(2) ? args[2].stringValue : "undefined"
        try num(x, y, n, args.indices.contains(3) ? MarkCanvas.options(args[3]) : MarkOptions())
    }
}
