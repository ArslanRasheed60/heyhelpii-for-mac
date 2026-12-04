/// A figure as `figure()` hands it back: enough to name it in later calls.
public typealias FigureID = String

public enum FigureRunError: Error, Equatable, CustomStringConvertible {
    case unknownFigure(String)

    public var description: String {
        switch self {
        case .unknownFigure(let id): return "no figure \(id) in this run"
        }
    }
}

/// The part of a program run that belongs to 3D: figure and tick numbering, stage boxes, pending auto-names, the live
/// poses and readouts. Ids are per run: `st<n>`, parts `<sid>p<k>`, labels `<sid>l<k>`, ticks `<sid>t<g>` where g is
/// global across the run's figures.
///
/// Everything here is `figure()` and its parts.
public struct FigureRun: Sendable, Equatable {
    public let canvasWidth: Double
    public let canvasHeight: Double

    private var stageCount = 0
    private var tickCount = 0
    private var pendingName: PendingName?
    private var figures: [FigureID: FigureState] = [:]

    /// Every figure's rectangle. Paper pieces step aside from them, and they count as occupied for 2D layout.
    public private(set) var stageBoxes: [FigureRect] = []

    /// `sink.anim`: what ticks have posed, by part id.
    public var poses = PartPoseStore()

    /// The ids of `sink.ticks`: `nil` until the program's first `tick()`, emptied as ticks stop.
    public internal(set) var liveTicks: Set<String>?

    /// `globalThis.__helpiiInTick3d`: pose writes set this frame's pose while it is on, and become timed moves otherwise.
    public var isInTick = false

    /// `sink.readouts`. Nothing in the app reads these yet.
    public private(set) var readouts: [FigureID: [String: String]] = [:]

    private struct PendingName: Sendable, Equatable {
        var name: String
        var at: Int
    }

    private struct FigureState: Sendable, Equatable {
        var ink: String
        var partCount = 0
        var labelCount = 0
        var currentParent: String?
    }

    public init(canvasWidth: Double, canvasHeight: Double) {
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
    }

    // MARK: Standing a figure

    /// `figure(x, y, w, h, o)`. Non-finite values, or a side under 24: a warning and no figure.
    public mutating func figure<Sink: FigureMarkSink>(x: Double?, y: Double?, width: Double?, height: Double?,
                                                      options: [String: RecipeValue] = [:],
                                                      environment: StageEnvironment = StageEnvironment(),
                                                      sink: inout Sink) throws -> StandingFigure? {
        guard let x, let y, let width, let height, x.isFinite, y.isFinite, width.isFinite, height.isFinite,
              width >= 24, height >= 24 else {
            sink.warn("figure() requires x, y, width and height in pixels")
            return nil
        }
        return try standStage(FigureRect(x: x, y: y, width: width, height: height), options: options,
                              environment: environment, sink: &sink)
    }

    /// `figure({…})` with an options object first: a calm default rectangle on the right, and a warning.
    public mutating func figure<Sink: FigureMarkSink>(options: [String: RecipeValue],
                                                      environment: StageEnvironment = StageEnvironment(),
                                                      sink: inout Sink) throws -> StandingFigure? {
        sink.warn("figure() requires x, y, width and height in pixels; put it on the right side")
        return try figure(x: jsRound(canvasWidth * 0.5), y: jsRound(canvasHeight * 0.14),
                          width: jsRound(min(620, canvasWidth * 0.44)), height: jsRound(min(480, canvasHeight * 0.66)),
                          options: options, environment: environment, sink: &sink)
    }

    private mutating func standStage<Sink: FigureMarkSink>(_ rect: FigureRect, options: [String: RecipeValue],
                                                           environment: StageEnvironment, sink: inout Sink) throws -> StandingFigure {
        stageCount += 1
        let id = "st\(stageCount)"
        let card = StageStanding.cardRect(for: rect, canvasWidth: canvasWidth, canvasHeight: canvasHeight)
        let (tiles, busyTiles) = StageStanding.busyTiles(in: rect, busyFor: environment.busyFor)
        let floats = environment.figuresFloat
        let onWindow = floats ? nil : StageStanding.hostWindow(for: rect, among: environment.windows)
        let cardOption = options["card"]
        let busyEnough = tiles > 0 && Double(busyTiles) / Double(tiles) >= StageStanding.busyShare
        let busy = !floats && onWindow == nil && (cardOption == .bool(true) || (cardOption != .bool(false) && busyEnough))
        stageBoxes.append(rect)
        // Its own window is drawn first, so it sits behind the figure.
        var windowed = false
        if busy, let drawCard = environment.drawCard {
            windowed = true
            try drawCard(rect, options)
        }
        let ink: String
        if busy || onWindow != nil {
            ink = FigureColors.tones["ink"]!
        } else {
            ink = environment.inkFor?(rect) ?? "#FFFFFF"
        }
        try sink.push(.stage(StageMark(id: id, rect: rect, ink: ink, card: busy && !windowed ? card : nil,
                                       cardWindow: onWindow?.inner, camera: StageCamera(options: options), look: "studio")))
        figures[id] = FigureState(ink: ink)
        return StandingFigure(id: id, ink: ink, onWindow: onWindow, windowed: windowed)
    }

    /// `clearOfFigures`: a paper piece's new top-left, stepped off the figures with a gap of 10 when it overlaps one.
    public func clearOfFigures<Sink: FigureMarkSink>(x: Double, y: Double, width: Double, height: Double,
                                                     busyFor: ((FigureRect) -> Double)? = nil, sink: inout Sink) -> (x: Double, y: Double) {
        let gap = 10.0
        func overlaps(_ ax: Double, _ ay: Double) -> Bool {
            stageBoxes.contains { box in
                ax < box.x + box.width + gap && ax + width + gap > box.x && ay < box.y + box.height + gap && ay + height + gap > box.y
            }
        }
        if !overlaps(x, y) { return (x, y) }
        func fits(_ ax: Double, _ ay: Double) -> Bool {
            ax >= 4 && ay >= 4 && ax + width <= canvasWidth - 4 && ay + height <= canvasHeight - 4 && !overlaps(ax, ay)
        }
        let clampedY = min(max(4, y), canvasHeight - height - 4)
        var options: [(x: Double, y: Double)] = []
        for box in stageBoxes {
            options.append((box.x + box.width + gap, y))
            options.append((box.x - width - gap, y))
            options.append((x, box.y + box.height + gap))
            options.append((x, box.y - height - gap))
            options.append((box.x + box.width + gap, clampedY))
            options.append((box.x - width - gap, clampedY))
        }
        func busyHere(_ ax: Double, _ ay: Double) -> Double {
            busyFor?(FigureRect(x: ax, y: ay, width: width, height: height)) ?? 0
        }
        let limit = busyHere(x, y) + 0.006
        var best: (x: Double, y: Double)?
        var bestDistance = Double.infinity
        for option in options where fits(option.x, option.y) && busyHere(option.x, option.y) <= limit {
            let distance = jsHypot(option.x - x, option.y - y)
            if distance < bestDistance {
                bestDistance = distance
                best = option
            }
        }
        guard let best else {
            sink.warn("a paper piece overlaps a 3D figure (no free spot next to it)")
            return (x, y)
        }
        sink.warn("shifted a paper piece clear of a 3D figure")
        return best
    }

    // MARK: Parts

    public mutating func pendName<Sink: FigureMarkSink>(_ name: String, sink: inout Sink) {
        pendingName = name.isEmpty ? nil : PendingName(name: name, at: sink.markCount)
    }

    /// The statements a source rewrite auto-names: `const x = f.<method>(`. `arrow` is not one of them.
    public static let autoNamedMethods: Set<String> = [
        "box", "cyl", "cylinder", "cone", "tube", "lathe", "sphere", "torus", "capsule", "pipe", "spring", "gear", "extrude",
        "blob", "poly", "surface", "group",
    ]

    /// The shape methods of a figure, each `part(kind, op)`. `cylinder` goes out as kind `cyl`.
    public static let partMethods = ["box", "cyl", "cylinder", "cone", "tube", "lathe", "sphere", "torus", "capsule", "pipe",
                                     "spring", "gear", "extrude", "blob", "poly", "arrow"]

    /// Returns the first placement's handle only.
    public mutating func part<Sink: FigureMarkSink>(figure: FigureID, kind method: String, params: [String: RecipeValue],
                                                    sink: inout Sink) throws -> PartHandle {
        guard figures[figure] != nil else { throw FigureRunError.unknownFigure(figure) }
        return try place(figure: figure, kind: method == "cylinder" ? "cyl" : method, params: params, sink: &sink)
    }

    private static let placeKeys: Set<String> = ["at", "pos", "rot", "rotate", "scale", "parent", "name", "mat", "from", "to", "mirror",
                                                 "copies", "around", "cut"]
    private static let materialKeySet = Set(FigureColors.materialKeys)
    private static let fromToKinds: Set<String> = ["cyl", "cylinder", "capsule", "cone", "tube"]
    private static let roundKinds: Set<String> = ["cyl", "cylinder", "cone", "tube", "lathe", "sphere", "torus", "capsule", "spring",
                                                  "gear", "poly"]

    private struct Placement {
        var pos: Vec3
        var rotate3: Vec3
        var reflect: Vec3?
    }

    /// `axis3`: a name like 'x' or '-z', else a 3-vector, else the fallback.
    static func axis3(_ value: RecipeValue?, fallback: Vec3?) -> Vec3? {
        if case .string(let text)? = value, let named = namedAxis(text) { return named }
        return value?.vector3 ?? fallback
    }

    private static func isTurned(_ degrees: Vec3) -> Bool {
        abs(degrees.x) > 1e-6 || abs(degrees.y) > 1e-6 || abs(degrees.z) > 1e-6
    }

    private mutating func place<Sink: FigureMarkSink>(figure: FigureID, kind: String, params p: [String: RecipeValue],
                                                      sink: inout Sink) throws -> PartHandle {
        // 1. Name.
        let named = pendingName.flatMap { $0.at == sink.markCount ? $0.name : nil }
        pendingName = nil
        var name = named
        if case .string(let text)? = p["name"] {
            let trimmed = jsTrimmed(text)
            if !trimmed.isEmpty { name = jsPrefix(trimmed, 40) }
        }

        // 2. Pose inputs.
        var pos = p["at"]?.vector3 ?? p["pos"]?.vector3 ?? .zero
        var rotate3 = p["rot"]?.vector3 ?? p["rotate"]?.vector3 ?? .zero
        let stretch = p["scale"]?.vector3

        // 3. Material.
        var material = FigureColors.material(from: p)

        // 4. Shape versus recipe.
        var shape: [String: RecipeValue] = [:]
        for (key, value) in p where !Self.placeKeys.contains(key) && !Self.materialKeySet.contains(key) {
            shape[key] = value
        }
        var recipe = shape

        // 5. from/to.
        let from = p["from"]?.vector3, to = p["to"]?.vector3
        if let from, let to, Self.fromToKinds.contains(kind) {
            let d = to - from
            let length = jsHypot(d.x, d.y, d.z)
            if length > 1e-6 {
                pos = Vec3((from.x + to.x) / 2, (from.y + to.y) / 2, (from.z + to.z) / 2)
                recipe["h"] = .number(length)
                recipe["axis"] = RecipeValue(Vec3(d.x / length, d.y / length, d.z / length))
            }
            shape["from"] = RecipeValue(from)
            shape["to"] = RecipeValue(to)
        }

        // 6. Double-turn correction: the rot alone already points the part along its axis's line.
        if let axisValue = recipe["axis"], axisValue != .null, Self.isTurned(rotate3),
           let along = Self.axis3(axisValue, fallback: nil) {
            let alongLength = jsHypot(along.x, along.y, along.z)
            if alongLength > 1e-6 && (Self.roundKinds.contains(kind) || kind == "extrude") {
                let natural = kind == "gear" || kind == "extrude" ? Vec3(0, 0, 1) : Vec3(0, 1, 0)
                let unit = Vec3(along.x / alongLength, along.y / alongLength, along.z / alongLength)
                let byRot = FigureRotation.turn3(rotate3, natural)
                if abs(vDot(unit, natural)) < 0.999 && abs(vDot(byRot, unit)) > 0.999 {
                    if from != nil && to != nil {
                        rotate3 = .zero
                    } else if kind == "extrude" {
                        recipe["axis"] = nil
                        shape["axis"] = nil
                    } else {
                        let rounded = RecipeValue(Vec3(round3(byRot.x), round3(byRot.y), round3(byRot.z)))
                        recipe["axis"] = rounded
                        shape["axis"] = rounded
                        rotate3 = .zero
                    }
                    sink.warn("\(name ?? kind): axis and rot both apply the same turn; drew it turned once")
                }
            }
        }

        // 7. Right-angle stretch remap: a part turned by right angles stretches along the figure's own axes.
        if var inPart = stretch {
            let rightAngles = (0..<3).allSatisfy { abs(rotate3[$0] / 90 - jsRound(rotate3[$0] / 90)) < 1e-6 }
            if Self.isTurned(rotate3) && rightAngles {
                for axis in 0..<3 {
                    var unit = Vec3.zero
                    unit[axis] = 1
                    let turned = FigureRotation.turn3(rotate3, unit)
                    let source = (0..<3).first { abs(turned[$0]) > 0.5 } ?? axis
                    inPart[axis] = stretch![source]
                }
            }
            recipe["stretch"] = RecipeValue(inPart)
        }

        // 8. Auto-centring: an arrow or pipe given by points stands at their middle.
        if kind == "arrow" || kind == "pipe", p["at"]?.vector3 == nil, p["pos"]?.vector3 == nil,
           let list = recipe["points"]?.arrayValue {
            let points = list.compactMap(\.vector3)
            if points.count >= 2 {
                let sum = points.reduce(Vec3.zero, +)
                let count = Double(points.count)
                let middle = Vec3(round3(sum.x / count), round3(sum.y / count), round3(sum.z / count))
                recipe["points"] = .array(points.map { q in
                    RecipeValue(Vec3(round3(q.x - middle.x), round3(q.y - middle.y), round3(q.z - middle.z)))
                })
                pos = middle
            }
        }

        // 9. Cut.
        let cutValue = p["cut"]
        let cutAxis: RecipeValue?
        switch cutValue {
        case .bool(true)?:
            cutAxis = "z"
        case .object(let fields)?:
            if let axis = fields["axis"], axis.isTruthy {
                cutAxis = axis
            } else {
                cutAxis = "z"
            }
        case .array?:
            cutAxis = "z"
        default:
            cutAxis = cutValue
        }
        if let cutAxis, cutAxis.isTruthy, let normal = Self.axis3(cutAxis, fallback: nil) {
            let length = jsHypot(normal.x, normal.y, normal.z)
            if length > 1e-6 {
                let n = Vec3(normal.x / length, normal.y / length, normal.z / length)
                let at = cutValue?["at"]?.finiteNumber ?? 0
                let side: Double = n.x + n.y + n.z < 0 ? -1 : 1
                let w = round3(at * side * max(abs(n.x), abs(n.y), abs(n.z)))
                material["cut"] = .array([.number(round3(n.x)), .number(round3(n.y)), .number(round3(n.z)), .number(w)])
                if cutValue == .bool(true) { material["cutFacing"] = .bool(true) }
            }
        }

        var placements = [Placement(pos: pos, rotate3: rotate3, reflect: nil)]

        // 10. Copies.
        if kind != "group", let copies = p["copies"], copies.objectValue != nil || copies.arrayValue != nil {
            let count = roundedCount(copies["count"]?.finiteNumber ?? 1, 1, 200)
            let step = copies["step"]?.vector3 ?? .zero
            let turn = copies["turn"]?.vector3 ?? .zero
            for i in stride(from: 1, to: count, by: 1) {
                let n = Double(i)
                placements.append(Placement(
                    pos: Vec3(round3(pos.x + step.x * n), round3(pos.y + step.y * n), round3(pos.z + step.z * n)),
                    rotate3: Vec3(round3(rotate3.x + turn.x * n), round3(rotate3.y + turn.y * n), round3(rotate3.z + turn.z * n)),
                    reflect: nil))
            }
        }

        // 11. Around.
        if kind != "group", let around = p["around"], around.objectValue != nil || around.arrayValue != nil {
            let count = roundedCount(around["count"]?.finiteNumber ?? 1, 1, 240)
            let axis = Self.axis3(around["axis"], fallback: Vec3(0, 1, 0))!
            let center = around["center"]?.vector3 ?? .zero
            let arc = around["arc"]?.finiteNumber.map { $0.clamped(to: -360...360) } ?? 360
            let gap = abs(arc) >= 360 ? arc / Double(count) : arc / Double(max(1, count - 1))
            let row = placements
            for i in stride(from: 1, to: count, by: 1) {
                let q = FigureRotation.quaternion(axis: axis, degrees: gap * Double(i))
                for base in row {
                    let offset = FigureRotation.rotate(q, base.pos - center)
                    placements.append(Placement(
                        pos: Vec3(round3(offset.x + center.x), round3(offset.y + center.y), round3(offset.z + center.z)),
                        rotate3: FigureRotation.euler(FigureRotation.multiply(q, FigureRotation.quaternion(euler: base.rotate3))),
                        reflect: nil))
                }
            }
        }

        // 12. Mirror. Repeated axes add nothing, so masks run over the distinct ones in first-seen order.
        if kind != "group", let mirror = p["mirror"] {
            var requested: [RecipeValue] = []
            if let list = mirror.arrayValue {
                requested = list
            } else if mirror.isTruthy {
                requested = [mirror]
            }
            var axes: [Int] = []
            for value in requested {
                guard case .string(let text) = value else { continue }
                var word = Substring(jsTrimmed(text).lowercased())
                if word.first == "+" || word.first == "-" { word.removeFirst() }
                guard word.count == 1, let axis = ["x", "y", "z"].firstIndex(of: String(word)) else { continue }
                if !axes.contains(axis) { axes.append(axis) }
            }
            if !axes.isEmpty {
                let unmirrored = placements
                for mask in 1..<(1 << axes.count) {
                    var s = Vec3(1, 1, 1)
                    for (bit, axis) in axes.enumerated() where mask & (1 << bit) != 0 { s[axis] = -1 }
                    for base in unmirrored {
                        placements.append(Placement(
                            pos: Vec3(round3(base.pos.x * s.x), round3(base.pos.y * s.y), round3(base.pos.z * s.z)),
                            rotate3: Vec3(round3(base.rotate3.x * s.y * s.z), round3(base.rotate3.y * s.x * s.z),
                                          round3(base.rotate3.z * s.x * s.y)),
                            reflect: s))
                    }
                }
            }
        }

        // 13. Parent.
        var parent = figures[figure]!.currentParent
        if case .string(let id)? = p["parent"]?["id"], !id.isEmpty { parent = id }

        // 14. Marks, each building its shape at once. Copies share one recipe string and so one built mesh; a mirrored
        // copy carries `mirror` and has its own.
        let plainRecipeJSON = RecipeValue.object(recipe).canonicalJSON
        let scale3 = p["scale"]?.finiteNumber ?? 1
        var first: PartMark?
        for (index, placement) in placements.enumerated() {
            let recipeJSON: String
            if let reflect = placement.reflect {
                var own = recipe
                own["mirror"] = RecipeValue(reflect)
                recipeJSON = RecipeValue.object(own).canonicalJSON
            } else {
                recipeJSON = plainRecipeJSON
            }
            figures[figure]!.partCount += 1
            var markName: String?
            if let name {
                markName = index == 0 ? name : "\(name) \(placement.reflect != nil ? "mirror" : String(index + 1))"
            }
            let mark = PartMark(id: "\(figure)p\(figures[figure]!.partCount)", stage: figure, kind: kind, recipe: recipeJSON,
                                pos: placement.pos, rotate3: placement.rotate3, scale3: scale3, material: material,
                                parent: parent, name: markName, params: shape, copyOf: first?.id)
            try sink.push(.part(mark))
            if kind != "group" { sink.requestShape(kind: kind, recipeJSON: recipeJSON) }
            if first == nil { first = mark }
        }
        // 15. The handle of the first placement only.
        return PartHandle(mark: first!)
    }

    // MARK: Other figure members

    /// `f.arrow(points, op)`: a flow arrow through the points, head at the last.
    public mutating func arrow<Sink: FigureMarkSink>(figure: FigureID, points: RecipeValue, params: [String: RecipeValue] = [:],
                                                     sink: inout Sink) throws -> PartHandle {
        var merged = params
        merged["points"] = points
        return try part(figure: figure, kind: "arrow", params: merged, sink: &sink)
    }

    /// `f.surface(fn, op)`: samples `function(u, v)` onto a grid. `nil` with a warning when the function throws.
    public mutating func surface<Sink: FigureMarkSink>(figure: FigureID, options: [String: RecipeValue] = [:], sink: inout Sink,
                                                       function: (Double, Double) throws -> RecipeValue) throws -> PartHandle? {
        func count(_ key: String, _ fallback: Double, _ low: Double, _ high: Double) -> Double {
            let requested = options[key].flatMap { $0.isTruthy ? $0.jsNumber : nil } ?? fallback
            return clampJS(requested, low, high)
        }
        func ends(_ key: String) -> (Double, Double) {
            guard let value = options[key], value.isTruthy else { return (0, 1) }
            guard let list = value.arrayValue else { return (.nan, .nan) }
            return (list.first?.jsNumber ?? .nan, list.count > 1 ? list[1].jsNumber : .nan)
        }
        let segments = count("segments", 80, 4, 160), rows = count("rows", 16, 2, 80)
        let (u0, u1) = ends("u"), (v0, v1) = ends("v")
        var grid: [RecipeValue] = []
        do {
            var j = 0.0
            while j <= rows {
                var row: [RecipeValue] = []
                var i = 0.0
                while i <= segments {
                    let value = try function(u0 + (u1 - u0) * i / segments, v0 + (v1 - v0) * j / rows)
                    let point = value.vector3 ?? .zero
                    row.append(RecipeValue(Vec3(round3(point.x), round3(point.y), round3(point.z))))
                    i += 1
                }
                grid.append(.array(row))
                j += 1
            }
        } catch {
            sink.warn("surface() function failed: \(error)")
            return nil
        }
        var rest = options
        for key in ["segments", "rows", "u", "v"] { rest[key] = nil }
        rest["grid"] = .array(grid)
        return try part(figure: figure, kind: "surface", params: rest, sink: &sink)
    }

    /// `f.group(op)` or `f.group(fn, op)`: a part of kind `group`. With a body, parts made inside have it as parent.
    public mutating func group<Sink: FigureMarkSink>(figure: FigureID, options: [String: RecipeValue] = [:], sink: inout Sink,
                                                     body: ((inout FigureRun, inout Sink) throws -> Void)? = nil) throws -> PartHandle {
        guard figures[figure] != nil else { throw FigureRunError.unknownFigure(figure) }
        let handle = try place(figure: figure, kind: "group", params: options, sink: &sink)
        if let body {
            let saved = figures[figure]!.currentParent
            figures[figure]!.currentParent = handle.id
            defer { figures[figure]!.currentParent = saved }
            try body(&self, &sink)
        }
        return handle
    }

    /// `f.build(fn, {parent})`: runs the body with the parent set.
    public mutating func build<Sink: FigureMarkSink>(figure: FigureID, parent: String? = nil, sink: inout Sink,
                                                     body: (inout FigureRun, inout Sink) throws -> Void) throws {
        guard figures[figure] != nil else { throw FigureRunError.unknownFigure(figure) }
        let saved = figures[figure]!.currentParent
        if let parent { figures[figure]!.currentParent = parent }
        defer { figures[figure]!.currentParent = saved }
        try body(&self, &sink)
    }

    /// `f.part(id)`: a handle by `'st1p3'`, `'p3'` or `3`. The stage prefix is discarded, so it always resolves on this
    /// figure. A non-matching id gives nil.
    public func partHandle(figure: FigureID, id: RecipeValue?) -> PartHandle? {
        let text = jsTrimmed(id.map { $0 == .null ? "" : $0.jsString } ?? "")
        guard let digits = Self.partNumberDigits(text) else { return nil }
        return PartHandle(id: "\(figure)p\(digits)", stage: figure)
    }

    /// `/^(?:st\d+)?p?(\d+)$/`, returning the captured digits. A bare `st12` backtracks to part 2.
    static func partNumberDigits(_ text: String) -> Substring? {
        func isDigits(_ part: Substring) -> Bool { !part.isEmpty && part.allSatisfy { $0.isASCII && $0.isNumber } }
        var rest = Substring(text)
        if rest.hasPrefix("st") {
            let afterPrefix = rest.dropFirst(2)
            let leading = afterPrefix.prefix { $0.isASCII && $0.isNumber }
            let tail = afterPrefix.dropFirst(leading.count)
            if leading.isEmpty { return nil }
            if tail.isEmpty { return leading.count >= 2 ? leading.suffix(1) : nil }
            rest = tail
        }
        if rest.first == "p" { rest = rest.dropFirst() }
        return isDigits(rest) ? rest : nil
    }

    /// `f.label(point, text, op)`. Empty text: no label.
    @discardableResult
    public mutating func label<Sink: FigureMarkSink>(figure: FigureID, point: LabelAnchor, text: RecipeValue?,
                                                     options: [String: RecipeValue] = [:], sink: inout Sink) throws -> LabelMark? {
        guard figures[figure] != nil else { throw FigureRunError.unknownFigure(figure) }
        let trimmed = jsTrimmed(text.map { $0 == .null ? "" : $0.jsString } ?? "")
        guard !trimmed.isEmpty else { return nil }
        figures[figure]!.labelCount += 1
        var fixedPoint: Vec3?
        var follow: String?
        switch point {
        case .part(let id): follow = id
        case .point(let value): fixedPoint = value?.vector3 ?? .zero
        }
        var tone = figures[figure]!.ink
        if let requested = options["tone"], requested.isTruthy, case .string(let word) = requested { tone = word }
        let side = options["side"]?.stringValue.flatMap(LabelSide.init(rawValue:))
        let size = options["size"]?.finiteNumber.map { $0.clamped(to: 15...28) } ?? 19
        let mark = LabelMark(id: "\(figure)l\(figures[figure]!.labelCount)", stage: figure, point: fixedPoint, follow: follow,
                             text: jsPrefix(trimmed, 60), side: side, size: size, tone: tone)
        try sink.push(.label(mark))
        return mark
    }

    /// `f.tick(fn)`: returns the tick's id, which the host keeps its function under. `hasFunction` false stands for a
    /// non-function argument: a warning and no tick. The mark only says when the tick starts.
    @discardableResult
    public mutating func tick<Sink: FigureMarkSink>(figure: FigureID, hasFunction: Bool = true, sink: inout Sink) throws -> String? {
        guard figures[figure] != nil else { throw FigureRunError.unknownFigure(figure) }
        guard hasFunction else {
            sink.warn("tick() expects a function, e.g. tick(t => part.pos = [x, y, z])")
            return nil
        }
        tickCount += 1
        let id = "\(figure)t\(tickCount)"
        try sink.push(.tick(TickMark(id: id, stage: figure)))
        var live = liveTicks ?? []
        live.insert(id)
        liveTicks = live
        return id
    }

    /// `f.readout(values)`: the first 6 keys, key to 24 and value to 32 characters, null deletes.
    public mutating func readout(figure: FigureID, values: [(key: String, value: RecipeValue)]) {
        var current = readouts[figure] ?? [:]
        for (key, value) in values.prefix(6) {
            if value == .null {
                current[key] = nil
            } else {
                current[jsPrefix(key, 24)] = jsPrefix(value.jsString, 32)
            }
        }
        readouts[figure] = current
    }

    /// `f.move(part, {to, rot, secs})`: a glide once, in this beat. `nil` when both targets are invalid or no part is
    /// given.
    @discardableResult
    public func move<Sink: FigureMarkSink>(_ target: PartHandle?, options: [String: RecipeValue] = [:], sink: inout Sink) throws -> PartHandle? {
        guard let target else {
            sink.warn("move() needs a part")
            return nil
        }
        let to = options["to"]?.vector3, rot = options["rot"]?.vector3
        if to == nil && rot == nil { return nil }
        let period = options["secs"]?.finiteNumber.map { max(0.05, $0) } ?? 0.8
        try target.push(MotionOp(target: target.id, kind: .tween, period: period, to: to, rot: rot), sink: &sink)
        return target
    }

    /// `f.view(op)`, also `f.camera(op)`.
    public func view<Sink: FigureMarkSink>(figure: FigureID, options: [String: RecipeValue], sink: inout Sink) throws {
        try sink.push(.camera(CameraMark(stage: figure, op: CameraOp(options: options))))
    }
}

/// What a label follows.
public enum LabelAnchor: Sendable, Equatable {
    case part(String)
    /// A point in figure space. A value that is not a 3-vector reads as the origin.
    case point(RecipeValue?)
}
