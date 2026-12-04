/// The handle a part's statement returns: motions, and six pose properties. Inside a tick a pose write sets this
/// frame's pose. Anywhere else it happens in its beat, as a timed move: a quick glide for pos and rot, a switch for the
/// rest. Invalid writes are silently ignored.
public struct PartHandle: Sendable, Equatable {
    public let id: String
    public let stage: String
    public let name: String?

    /// How long a pose write outside a tick glides.
    public static let poseGlidePeriod = 0.35

    fileprivate let markPosition: SIMD3<Double>?
    fileprivate let markRotation: SIMD3<Double>?
    fileprivate let markScale: Double?
    fileprivate let markColor: RecipeValue?
    fileprivate var planned = PartPose()

    init(mark: PartMark) {
        id = mark.id
        stage = mark.stage
        name = mark.name
        markPosition = mark.pos
        markRotation = mark.rotate3
        markScale = mark.scale3
        markColor = mark.material["color"]
    }

    /// `f.part(id)`'s handle knows only its id: reads fall back past the mark to the defaults.
    init(id: String, stage: String) {
        self.id = id
        self.stage = stage
        name = nil
        markPosition = nil
        markRotation = nil
        markScale = nil
        markColor = nil
    }

    func push<Sink: FigureMarkSink>(_ op: MotionOp, sink: inout Sink) throws {
        try sink.push(.motion(MotionMark(stage: stage, op: op)))
    }

    // MARK: Motions

    public func spin<Sink: FigureMarkSink>(_ options: [String: RecipeValue] = [:], sink: inout Sink) throws {
        try push(MotionOp(target: id, kind: .spin, axis: FigureRun.axis3(options["axis"], fallback: Vec3(0, 1, 0)),
                          period: options["period"]?.finiteNumber ?? 6), sink: &sink)
    }

    public func bob<Sink: FigureMarkSink>(_ options: [String: RecipeValue] = [:], sink: inout Sink) throws {
        try push(MotionOp(target: id, kind: .bob, axis: FigureRun.axis3(options["axis"], fallback: Vec3(0, 1, 0)),
                          period: options["period"]?.finiteNumber ?? 3, amount: options["amount"]?.finiteNumber ?? 0.1), sink: &sink)
    }

    public func orbit<Sink: FigureMarkSink>(_ options: [String: RecipeValue] = [:], sink: inout Sink) throws {
        try push(MotionOp(target: id, kind: .orbit, axis: FigureRun.axis3(options["axis"], fallback: Vec3(0, 1, 0)),
                          period: options["period"]?.finiteNumber ?? 8, center: options["center"]?.vector3 ?? .zero), sink: &sink)
    }

    /// No op with fewer than 2 valid points. `once` plays through a single time, and never closes.
    public func path<Sink: FigureMarkSink>(points: RecipeValue?, options: [String: RecipeValue] = [:], sink: inout Sink) throws {
        let valid = (points?.arrayValue ?? []).compactMap(\.vector3)
        guard valid.count >= 2 else { return }
        let once = options["once"] == .bool(true)
        try push(MotionOp(target: id, kind: .path, period: options["period"]?.finiteNumber ?? 6, points: valid,
                          closed: !once && options["closed"] != .bool(false), once: once ? true : nil), sink: &sink)
    }

    public func pulse<Sink: FigureMarkSink>(_ options: [String: RecipeValue] = [:], sink: inout Sink) throws {
        let amount = options["amount"]?.finiteNumber.map { $0.clamped(to: -0.5...0.5) } ?? 0.08
        try push(MotionOp(target: id, kind: .pulse, period: options["period"]?.finiteNumber ?? 1, amount: amount), sink: &sink)
    }
}

// MARK: - Pose properties

extension FigureRun {
    /// `part.pos`: the latest pose, else planned, else the mark's value, else the origin.
    public mutating func position(of part: PartHandle) -> SIMD3<Double> {
        poses.touch(part.id).pos ?? part.planned.pos ?? part.markPosition ?? .zero
    }

    /// `part.rot`, in degrees.
    public mutating func rotation(of part: PartHandle) -> SIMD3<Double> {
        poses.touch(part.id).rot ?? part.planned.rot ?? part.markRotation ?? .zero
    }

    /// `part.scale`: a mark's scale of 0 reads as 1.
    public mutating func scale(of part: PartHandle) -> Double {
        if let value = poses.touch(part.id).scale ?? part.planned.scale { return value }
        if let marked = part.markScale, marked != 0 { return marked }
        return 1
    }

    public mutating func isShown(_ part: PartHandle) -> Bool {
        (poses.touch(part.id).show ?? part.planned.show) != false
    }

    public mutating func glow(of part: PartHandle) -> Double {
        (poses.touch(part.id).glow ?? part.planned.glow) ?? 0
    }

    public mutating func color(of part: PartHandle) -> RecipeValue? {
        if let color = poses.touch(part.id).color ?? part.planned.color, !color.isEmpty { return .string(color) }
        if let marked = part.markColor, marked.isTruthy { return marked }
        return nil
    }

    public mutating func setPosition<Sink: FigureMarkSink>(_ part: inout PartHandle, _ value: RecipeValue?, sink: inout Sink) throws {
        guard let position = value?.vector3 else { return }
        if isInTick {
            poses.edit(part.id) { $0.pos = position }
        } else {
            part.planned.pos = position
            try part.push(MotionOp(target: part.id, kind: .tween, period: PartHandle.poseGlidePeriod, to: position), sink: &sink)
        }
    }

    /// `part.rot = value`, in degrees.
    public mutating func setRotation<Sink: FigureMarkSink>(_ part: inout PartHandle, _ value: RecipeValue?, sink: inout Sink) throws {
        guard let rotation = value?.vector3 else { return }
        if isInTick {
            poses.edit(part.id) { $0.rot = rotation }
        } else {
            part.planned.rot = rotation
            try part.push(MotionOp(target: part.id, kind: .tween, period: PartHandle.poseGlidePeriod, rot: rotation), sink: &sink)
        }
    }

    /// `part.scale = value`: finite and at least 0.
    public mutating func setScale<Sink: FigureMarkSink>(_ part: inout PartHandle, _ value: RecipeValue?, sink: inout Sink) throws {
        guard let scale = value?.finiteNumber, scale >= 0 else { return }
        if isInTick {
            poses.edit(part.id) { $0.scale = scale }
        } else {
            part.planned.scale = scale
            try part.push(MotionOp(target: part.id, kind: .set, scale: scale), sink: &sink)
        }
    }

    /// `part.show = value`: any value, coerced to a boolean.
    public mutating func setShown<Sink: FigureMarkSink>(_ part: inout PartHandle, _ value: RecipeValue?, sink: inout Sink) throws {
        let shown = value?.isTruthy ?? false
        if isInTick {
            poses.edit(part.id) { $0.show = shown }
        } else {
            part.planned.show = shown
            try part.push(MotionOp(target: part.id, kind: .set, show: shown), sink: &sink)
        }
    }

    /// `part.glow = value`: anything numeric, clamped to 0...1.
    public mutating func setGlow<Sink: FigureMarkSink>(_ part: inout PartHandle, _ value: RecipeValue?, sink: inout Sink) throws {
        let number = value?.jsNumber ?? .nan
        guard number.isFinite else { return }
        let glow = number.clamped(to: 0...1)
        if isInTick {
            poses.edit(part.id) { $0.glow = glow }
        } else {
            part.planned.glow = glow
            try part.push(MotionOp(target: part.id, kind: .set, glow: glow), sink: &sink)
        }
    }

    /// `part.color = value`: a nonempty string, through the real tones.
    public mutating func setColor<Sink: FigureMarkSink>(_ part: inout PartHandle, _ value: RecipeValue?, sink: inout Sink) throws {
        guard case .string(let text)? = value, !text.isEmpty else { return }
        let color = FigureColors.real(text)
        if isInTick {
            poses.edit(part.id) { $0.color = color }
        } else {
            part.planned.color = color
            try part.push(MotionOp(target: part.id, kind: .set, color: color), sink: &sink)
        }
    }
}
