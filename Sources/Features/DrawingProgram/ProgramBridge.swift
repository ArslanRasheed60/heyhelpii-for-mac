import CoreGraphics
import Drawing3DKernel
import DrawingMarks
import Foundation
import JavaScriptCore

/// The Swift side of the program API: the one function the prelude calls. JavaScript never holds a Swift object; handles
/// cross as table numbers.
///
/// A JS callback can re-enter this object, so `figures` is never held across one: mutations that call back work on a
/// local copy and hand it to `figures` around the callback. Swift's exclusivity check would otherwise abort the process.
final class ProgramBridge {
    var canvas: MarkCanvas
    private var figures: FigureRun
    private(set) var extraWarnings: [String] = []
    private(set) var directives: [ProgramDirective] = []
    private(set) var shapeRequests: [ShapeRequest] = []
    private var graphs: [GraphHandle] = []
    private var series: [GraphHandle.Series] = []
    private var timelines: [TimelineHandle] = []
    private var parts: [PartHandle] = []
    private var isSampling = false

    /// Tick strikes survive across runs until the canvas clears. 3d
    var strikes = TickStrikes()
    var tickLog: [String] = []

    init(config: CanvasConfig, host: CanvasHost) {
        canvas = MarkCanvas(config: config, host: host)
        figures = FigureRun(canvasWidth: config.width, canvasHeight: config.height)
    }

    struct Failure: Error, CustomStringConvertible {
        var description: String
    }

    /// One call from JavaScript. `=` starts a JSON value, `!` an error message the prelude throws.
    func answer(_ name: String, _ argumentsJSON: String, _ function: JSValue?) -> String {
        do {
            guard case .array(let args) = try ProgramWire.parse(argumentsJSON) else { throw Failure(description: "bad call to \(name)") }
            return "=" + (try dispatch(name, args, function)).jsonString
        } catch {
            return "!\(error)"
        }
    }

    var warnings: [String] {
        var out = canvas.warnings
        for warning in extraWarnings where !out.contains(warning) { out.append(warning) }
        return Array(out.prefix(PainterConstants.warningLimit))
    }

    private func warn(_ text: String) {
        if extraWarnings.count < PainterConstants.warningLimit, !extraWarnings.contains(text) { extraWarnings.append(text) }
    }

    private func dispatch(_ name: String, _ args: [MarkValue], _ function: JSValue?) throws -> MarkValue {
        let colon = name.firstIndex(of: ":")
        guard let colon else {
            if name == "warn" {
                warn(args.first?.stringValue ?? "")
                return .null
            }
            return try canvas.call(name, args)
        }
        let method = String(name[name.index(after: colon)...])
        switch name[..<colon] {
        case "dir":
            directives.append(ProgramDirective(name: method, value: args.first ?? .null, at: canvas.marks.count))
            return .null
        case "g": return try graph(method, args, function)
        case "t": return try timeline(method, args)
        case "f": return try figure(method, args, function)
        case "p": return try part(method, args)
        case "s3": return try scene(method, args)
        default: throw Failure(description: "\(name) is not defined")
        }
    }

    // MARK: Graphs and timelines

    private func options(_ args: [MarkValue], _ i: Int) -> MarkOptions { args.indices.contains(i) ? args[i].asObject ?? MarkOptions() : MarkOptions() }

    private func number(_ args: [MarkValue], _ i: Int) -> Double { args.indices.contains(i) ? args[i].numberValue ?? .nan : .nan }

    private func index(_ args: [MarkValue], _ i: Int, count: Int) throws -> Int {
        let n = number(args, i)
        guard n.isFinite, n >= 0, Int(n) < count else { throw Failure(description: "unknown handle") }
        return Int(n)
    }

    private func pointValue(_ p: CGPoint?) -> MarkValue { p.map { MarkValue($0) } ?? .null }

    private func seriesValue(_ s: GraphHandle.Series) -> MarkValue {
        series.append(s)
        var out = MarkOptions()
        out["sid"] = .number(Double(series.count - 1))
        out["data"] = .array(s.data.map { MarkValue($0) })
        out["tone"] = .string(s.tone)
        out["size"] = .number(s.size)
        out["straight"] = .bool(s.straight)
        out["label"] = s.label.map { .string($0) } ?? .null
        out["start"] = MarkValue(s.start)
        out["end"] = MarkValue(s.end)
        out["mid"] = MarkValue(s.mid)
        out["midData"] = MarkValue(s.midData)
        out["pts"] = .array(s.pts.map { MarkValue($0) })
        return .object(out)
    }

    private func graph(_ method: String, _ args: [MarkValue], _ function: JSValue?) throws -> MarkValue {
        if method == "new" {
            let handle = try canvas.graph(number(args, 0), number(args, 1), number(args, 2), number(args, 3), options(args, 4))
            graphs.append(handle)
            return ["gid": .number(Double(graphs.count - 1)), "box": handle.box.asValue, "origin": MarkValue(handle.origin)]
        }
        if method == "sy" || method == "sat" {
            let s = series[try index(args, 0, count: series.count)]
            if method == "sy" { return s.y(number(args, 1)).map { .number($0) } ?? .null }
            return pointValue(s.at(number(args, 1)))
        }
        let g = graphs[try index(args, 0, count: graphs.count)]
        switch method {
        case "x": return .number(g.x(number(args, 1)))
        case "y": return .number(g.y(number(args, 1)))
        case "at": return MarkValue(g.at(number(args, 1), number(args, 2)))
        case "plotFn":
            let o = options(args, 1)
            let samples = g.samples({ u in
                guard let result = function?.call(withArguments: [u]), result.isNumber else { return nil }
                return result.toDouble()
            }, o)
            if let error = takeException?() { throw Failure(description: error) }
            return seriesValue(try g.plot(samples: samples, o, on: &canvas))
        case "plot":
            let pts = args[1].asArray?.compactMap(\.asPoint) ?? []
            return seriesValue(try g.plot(points: pts, options(args, 2), on: &canvas))
        case "line":
            guard let a = args[1].asPoint, let b = args[2].asPoint else { throw Failure(description: "line() needs two [x, y] points") }
            return seriesValue(try g.line(a, b, options(args, 3), on: &canvas))
        case "shift":
            let s = series[try index(args, 1, count: series.count)]
            return seriesValue(try g.shift(s, dx: number(args, 2), dy: number(args, 3), options(args, 4), on: &canvas))
        case "cross":
            let a = series[try index(args, 1, count: series.count)], b = series[try index(args, 2, count: series.count)]
            return pointValue(g.cross(a, b, on: &canvas))
        case "point":
            return pointValue(try g.point(number(args, 1), number(args, 2), options(args, 3), on: &canvas))
        default:
            throw Failure(description: "graph.\(method) is not defined")
        }
    }

    private func slotValue(_ s: TimelineHandle.Slot) -> MarkValue {
        ["x": .number(s.x), "y": .number(s.y), "w": .number(s.w), "h": .number(s.h), "cx": .number(s.cx), "cy": .number(s.cy)]
    }

    private func timeline(_ method: String, _ args: [MarkValue]) throws -> MarkValue {
        if method == "new" {
            let events = args.indices.contains(3) ? args[3].asArray ?? [] : []
            let handle = try canvas.timeline(number(args, 0), number(args, 1), number(args, 2), events, options(args, 4))
            timelines.append(handle)
            let list: [MarkValue] = handle.events.map { e in
                ["date": e.date, "label": .string(e.label), "x": .number(e.x), "y": .number(e.y), "at": MarkValue(e.at), "slot": slotValue(e.slot)]
            }
            return ["tid": .number(Double(timelines.count - 1)), "events": .array(list), "start": MarkValue(handle.start), "end": MarkValue(handle.end)]
        }
        let t = timelines[try index(args, 0, count: timelines.count)]
        switch method {
        case "at": return MarkValue(t.at(args.indices.contains(1) ? args[1] : .null))
        case "slot": return t.slot(Int(number(args, 1))).map(slotValue) ?? .null
        default: throw Failure(description: "timeline.\(method) is not defined")
        }
    }

    // MARK: Figures

    /// Pushes a figure's marks onto the program's canvas.
    private struct CanvasSink: FigureMarkSink {
        let bridge: ProgramBridge
        var markCount: Int { bridge.canvas.marks.count }
        mutating func push(_ mark: FigureMark) throws { try bridge.canvas.add(ProgramBridge.mark(for: mark)) }
        mutating func warn(_ message: String) { bridge.warn(message) }
        mutating func requestShape(kind: String, recipeJSON: String) {
            bridge.shapeRequests.append(ShapeRequest(kind: kind, recipeJSON: recipeJSON))
        }
    }

    /// `standStage` belongs to the canvas, which has already pushed the stage: this one swallows the run's copy of it.
    private struct RegisterOnlySink: FigureMarkSink {
        var markCount: Int
        mutating func push(_ mark: FigureMark) throws {}
        mutating func warn(_ message: String) {}
        mutating func requestShape(kind: String, recipeJSON: String) {}
    }

    static func mark(for figureMark: FigureMark) -> Mark {
        switch figureMark {
        case .stage(let stage):
            var m = Mark(kind: .stage3d)
            m.id = stage.id
            m.at = CGPoint(x: stage.rect.x, y: stage.rect.y)
            m.w = stage.rect.width
            m.h = stage.rect.height
            m.ink = stage.ink
            return m
        case .part(let part):
            var m = Mark(kind: .part3d)
            m.id = part.id
            m.stage = part.stage
            m.partKind = part.kind
            m.three = .bool(true)
            m.recipe = .string(part.recipe)
            m.pos = MarkValue(part.pos)
            m.rotate3 = MarkValue(part.rotate3)
            m.scale3 = .number(part.scale3)
            m.material = MarkValue(RecipeValue.object(part.material))
            m.parent = part.parent
            m.name = part.name
            m.params = MarkValue(RecipeValue.object(part.params))
            m.copyOf = part.copyOf.map { .string($0) }
            return m
        case .label(let label):
            var m = Mark(kind: .label3d)
            m.id = label.id
            m.stage = label.stage
            m.point = label.point.map { MarkValue($0) }
            m.follow = label.follow.map { .string($0) }
            m.text = label.text
            m.side = label.side.map { .string($0.rawValue) }
            m.size = label.size
            m.tone = label.tone
            return m
        case .tick(let tick):
            var m = Mark(kind: .tick3d)
            m.id = tick.id
            m.stage = tick.stage
            return m
        case .motion(let motion):
            var m = Mark(kind: .motion3d)
            m.stage = motion.stage
            m.motion = value(motion.op)
            return m
        case .camera(let camera):
            var m = Mark(kind: .camera3d)
            m.stage = camera.stage
            m.motion = value(camera.op)
            return m
        }
    }

    private static func value(_ op: MotionOp) -> MarkValue {
        var out = MarkOptions()
        out["target"] = .string(op.target)
        out["kind"] = .string(op.kind.rawValue)
        if let v = op.axis { out["axis"] = MarkValue(v) }
        if let v = op.period { out["period"] = .number(v) }
        if let v = op.amount { out["amount"] = .number(v) }
        if let v = op.center { out["center"] = MarkValue(v) }
        if let v = op.points { out["points"] = .array(v.map { MarkValue($0) }) }
        if let v = op.closed { out["closed"] = .bool(v) }
        if let v = op.once { out["once"] = .bool(v) }
        if let v = op.to { out["to"] = MarkValue(v) }
        if let v = op.rot { out["rot"] = MarkValue(v) }
        if let v = op.scale { out["scale"] = .number(v) }
        if let v = op.show { out["show"] = .bool(v) }
        if let v = op.glow { out["glow"] = .number(v) }
        if let v = op.color { out["color"] = .string(v) }
        return .object(out)
    }

    private static func value(_ op: CameraOp) -> MarkValue {
        var out = MarkOptions()
        if let v = op.tilt { out["tilt"] = .number(v) }
        if let v = op.fieldOfView { out["fov"] = .number(v) }
        if let v = op.spin { out["spin"] = .number(v) }
        if let v = op.target { out["target"] = MarkValue(v) }
        if let v = op.turn { out["turn"] = .number(v) }
        if let v = op.zoom { out["zoom"] = .number(v) }
        return .object(out)
    }

    private func stand(x: Double, y: Double, w: Double, h: Double, _ o: MarkOptions, look: MarkValue?) throws -> (id: String, ink: String) {
        let stood = try canvas.standStage(x, y, w, h, o, look: look)
        var register = RegisterOnlySink(markCount: canvas.marks.count)
        // Floating skips the run's own window logic: the canvas has already decided, and only the numbering and ink matter.
        _ = try figures.figure(
            x: x, y: y, width: w, height: h, options: [:],
            environment: StageEnvironment(figuresFloat: true, inkFor: { _ in stood.ink }), sink: &register)
        return stood
    }

    private func handleValue(_ handle: PartHandle?) -> MarkValue {
        guard let handle else { return .null }
        parts.append(handle)
        return ["h": .number(Double(parts.count - 1)), "id": .string(handle.id), "name": handle.name.map { .string($0) } ?? .null]
    }

    private func figureID(_ args: [MarkValue]) -> String { args.first?.asString ?? "" }

    /// Runs `body` with `figures` free for re-entry, starting from and handing back `run` around it.
    private func reentrant(_ run: inout FigureRun, _ body: () throws -> Void) throws {
        figures = run
        defer { run = figures }
        try body()
    }

    private func callBack(_ function: JSValue?, _ arguments: [Any]) throws {
        _ = function?.call(withArguments: arguments)
        if let error = takeException?() { throw Failure(description: error) }
    }

    /// Set by the scope: the message of an exception a callback just raised, cleared by reading it.
    var takeException: (() -> String?)?

    private func figure(_ method: String, _ args: [MarkValue], _ function: JSValue?) throws -> MarkValue {
        var sink = CanvasSink(bridge: self)
        if isSampling, method != "name" {
            throw Failure(description: "a surface() function cannot build")
        }
        switch method {
        case "name":
            figures.pendName(args.first?.stringValue ?? "", sink: &sink)
            return .null
        case "new":
            let (w, h) = (canvas.width, canvas.height)
            var x = number(args, 0), y = number(args, 1), width = number(args, 2), height = number(args, 3), o = options(args, 4)
            if let first = args.first?.asObject {
                warn("figure() requires x, y, width and height in pixels; put it on the right side")
                o = first
                x = (w * 0.5).rounded()
                y = (h * 0.14).rounded()
                width = min(620, w * 0.44).rounded()
                height = min(480, h * 0.66).rounded()
            } else if ![args.first?.asNumber, args.count > 1 ? args[1].asNumber : nil, args.count > 2 ? args[2].asNumber : nil, args.count > 3 ? args[3].asNumber : nil]
                .allSatisfy({ $0?.isFinite == true }) || width < 24 || height < 24 {
                warn("figure() requires x, y, width and height in pixels")
                return .null
            }
            let stood = try stand(x: x, y: y, w: width, h: height, o, look: "studio")
            return ["id": .string(stood.id), "ink": .string(stood.ink), "box": MarkValue([x, y, width, height])]
        case "shape":
            let kind = args.count > 1 ? args[1].stringValue : ""
            return handleValue(try figures.part(figure: figureID(args), kind: kind, params: args.count > 2 ? args[2].recipeOptions : [:], sink: &sink))
        case "arrow":
            return handleValue(try figures.arrow(figure: figureID(args), points: args[1].recipeValue, params: args.count > 2 ? args[2].recipeOptions : [:], sink: &sink))
        case "surface":
            return try surface(args, function, &sink)
        case "group":
            var run = figures
            defer { figures = run }
            let body: ((inout FigureRun, inout CanvasSink) throws -> Void)? = function.map { fn in
                { inner, _ in try self.reentrant(&inner) { try self.callBack(fn, []) } }
            }
            return handleValue(try run.group(figure: figureID(args), options: args.count > 1 ? args[1].recipeOptions : [:], sink: &sink, body: body))
        case "build":
            var run = figures
            defer { figures = run }
            try run.build(figure: figureID(args), parent: args.count > 1 ? args[1].asString : nil, sink: &sink) { inner, _ in
                try self.reentrant(&inner) { try self.callBack(function, []) }
            }
            return .null
        case "part":
            return handleValue(figures.partHandle(figure: figureID(args), id: args.count > 1 ? args[1].recipeValue : nil))
        case "label":
            let place = args.count > 1 ? args[1].asObject : nil
            let anchor: LabelAnchor
            if let follow = place?["part"]?.asString { anchor = .part(follow) } else { anchor = .point(place?["point"]?.recipeValue) }
            let label = try figures.label(figure: figureID(args), point: anchor, text: args.count > 2 ? args[2].recipeValue : nil,
                                          options: args.count > 3 ? args[3].recipeOptions : [:], sink: &sink)
            return label.map { .object(MarkOptions().merging(["id": .string($0.id), "kind": "label"])) } ?? .null
        case "tick":
            let id = try figures.tick(figure: figureID(args), hasFunction: args.count > 1 && args[1] == .bool(true), sink: &sink)
            return id.map { ["id": .string($0)] } ?? .null
        case "readout":
            let pairs = (args.count > 1 ? args[1].asObject?.fields ?? [] : []).map { (key: $0.key, value: $0.value.recipeValue) }
            figures.readout(figure: figureID(args), values: pairs)
            return .null
        case "move":
            let target = args.first.flatMap { $0.asNumber }.flatMap { $0 >= 0 && Int($0) < parts.count ? parts[Int($0)] : nil }
            return handleValue(try figures.move(target, options: args.count > 1 ? args[1].recipeOptions : [:], sink: &sink))
        case "view":
            try figures.view(figure: figureID(args), options: args.count > 1 ? args[1].recipeOptions : [:], sink: &sink)
            return .null
        default:
            throw Failure(description: "figure.\(method) is not defined")
        }
    }

    private func surface(_ args: [MarkValue], _ function: JSValue?, _ sink: inout CanvasSink) throws -> MarkValue {
        guard let function else {
            warn("surface() function failed: not a function")
            return .null
        }
        var run = figures
        isSampling = true
        defer { isSampling = false }
        let handle = try run.surface(figure: figureID(args), options: args.count > 1 ? args[1].recipeOptions : [:], sink: &sink) { u, v in
            let result = function.call(withArguments: [u, v])
            if let error = self.takeException?() { throw Failure(description: error) }
            guard let result, result.isArray, let text = result.toArray() else { return .null }
            return .array(text.map { ($0 as? NSNumber).map { RecipeValue.number($0.doubleValue) } ?? .null })
        }
        figures = run
        return handleValue(handle)
    }

    private func part(_ method: String, _ args: [MarkValue]) throws -> MarkValue {
        let slot = try index(args, 0, count: parts.count)
        let value = args.count > 2 ? args[2].recipeValue : nil
        let field = args.count > 1 ? args[1].stringValue : ""
        var sink = CanvasSink(bridge: self)
        switch method {
        case "get":
            let handle = parts[slot]
            switch field {
            case "pos": return MarkValue(figures.position(of: handle))
            case "rot": return MarkValue(figures.rotation(of: handle))
            case "scale": return .number(figures.scale(of: handle))
            case "show": return .bool(figures.isShown(handle))
            case "glow": return .number(figures.glow(of: handle))
            case "color": return figures.color(of: handle).map { MarkValue($0) } ?? .null
            default: return .null
            }
        case "set":
            switch field {
            case "pos": try figures.setPosition(&parts[slot], value, sink: &sink)
            case "rot": try figures.setRotation(&parts[slot], value, sink: &sink)
            case "scale": try figures.setScale(&parts[slot], value, sink: &sink)
            case "show": try figures.setShown(&parts[slot], value, sink: &sink)
            case "glow": try figures.setGlow(&parts[slot], value, sink: &sink)
            case "color": try figures.setColor(&parts[slot], value, sink: &sink)
            default: break
            }
            return .null
        case "motion":
            let handle = parts[slot]
            switch field {
            case "spin": try handle.spin(args.count > 2 ? args[2].recipeOptions : [:], sink: &sink)
            case "bob": try handle.bob(args.count > 2 ? args[2].recipeOptions : [:], sink: &sink)
            case "orbit": try handle.orbit(args.count > 2 ? args[2].recipeOptions : [:], sink: &sink)
            case "pulse": try handle.pulse(args.count > 2 ? args[2].recipeOptions : [:], sink: &sink)
            case "path": try handle.path(points: value, options: args.count > 3 ? args[3].recipeOptions : [:], sink: &sink)
            default: break
            }
            return .null
        default:
            throw Failure(description: "part.\(method) is not defined")
        }
    }

    // MARK: scene3d. 3d

    private func scene(_ method: String, _ args: [MarkValue]) throws -> MarkValue {
        switch method {
        case "new":
            let (x, y, w, h) = (number(args, 0), number(args, 1), number(args, 2), number(args, 3))
            let stood = try stand(x: x, y: y, w: w, h: h, options(args, 4), look: nil)
            return ["id": .string(stood.id), "ink": .string(stood.ink)]
        case "tone":
            guard let text = args.first?.asString else { return args.first ?? .null }
            return .string(FigureColors.helpii(text))
        case "mark":
            guard let o = args.first?.asObject, let kind = o["do"]?.asString else { return .null }
            return try canvas.add(Mark(kind: MarkKind(rawValue: kind), options: o)).asValue
        default:
            throw Failure(description: "scene3d.\(method) is not defined")
        }
    }

    // MARK: Ticks. 3d

    func runTicks(stage: String, entries: [TickEntry], dt: Double?, nowMilliseconds: () -> Int64, invoke: (String, Double, Double) throws -> Void) -> [Float]? {
        var run = figures
        var strikes = self.strikes
        var log: [String] = []
        let frame = run.tickFrame(stage: stage, entries: entries, dt: dt, strikes: &strikes, nowMilliseconds: nowMilliseconds, log: { log.append($0) }) { id, t, step, inner in
            try self.reentrant(&inner) { try invoke(id, t, step) }
        }
        figures = run
        self.strikes = strikes
        tickLog += log
        return frame
    }
}
