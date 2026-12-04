import Foundation
import simd

/// What a tick set on a part: its pose this frame. Unset fields stay `nil`.
public struct PartPose: Sendable, Equatable {
    public var pos: SIMD3<Double>?
    public var rot: SIMD3<Double>?
    public var scale: Double?
    public var show: Bool?
    public var glow: Double?
    public var color: String?

    public init(pos: SIMD3<Double>? = nil, rot: SIMD3<Double>? = nil, scale: Double? = nil, show: Bool? = nil,
                glow: Double? = nil, color: String? = nil) {
        self.pos = pos
        self.rot = rot
        self.scale = scale
        self.show = show
        self.glow = glow
        self.color = color
    }
}

/// `sink.anim`: poses by part id, in first-touched order. Reading a pose creates an empty entry, which later yields a
/// mask-0 record.
public struct PartPoseStore: Sendable, Equatable {
    private var order: [String] = []
    private var poses: [String: PartPose] = [:]

    public init() {}

    public var ids: [String] { order }

    public subscript(id: String) -> PartPose? { poses[id] }

    @discardableResult
    public mutating func touch(_ id: String) -> PartPose {
        if let pose = poses[id] { return pose }
        order.append(id)
        poses[id] = PartPose()
        return PartPose()
    }

    public mutating func edit(_ id: String, _ change: (inout PartPose) -> Void) {
        touch(id)
        change(&poses[id]!)
    }
}

/// One part's pose in the 14-number frame record.
public struct TickRecord: Sendable, Equatable {
    public static let stride = 14

    public struct Mask: OptionSet, Sendable, Equatable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let position = Mask(rawValue: 1)
        public static let rotation = Mask(rawValue: 2)
        public static let scale = Mask(rawValue: 4)
        public static let show = Mask(rawValue: 8)
        public static let glow = Mask(rawValue: 16)
        public static let color = Mask(rawValue: 32)
    }

    public var partNumber: Int
    public var mask: Mask
    public var position: SIMD3<Float>
    /// Degrees.
    public var rotation: SIMD3<Float>
    public var scale: Float
    public var shown: Float
    public var glow: Float
    /// sRGB 0..1.
    public var color: SIMD3<Float>

    public init(partNumber: Int, pose: PartPose) {
        self.partNumber = partNumber
        var mask: Mask = []
        if pose.pos != nil { mask.insert(.position) }
        if pose.rot != nil { mask.insert(.rotation) }
        if pose.scale != nil { mask.insert(.scale) }
        if pose.show != nil { mask.insert(.show) }
        if pose.glow != nil { mask.insert(.glow) }
        var rgb = SIMD3<Float>.zero
        if let color = pose.color, let parsed = Self.parseSixDigitColor(color) {
            rgb = parsed
            mask.insert(.color)
        }
        self.mask = mask
        position = SIMD3<Float>(pose.pos ?? .zero)
        rotation = SIMD3<Float>(pose.rot ?? .zero)
        scale = Float(pose.scale ?? 1)
        shown = pose.show == false ? 0 : 1
        glow = Float(pose.glow ?? 0)
        color = rgb
    }

    /// `^#?[0-9a-f]{6}$`, case-insensitive after trimming. Named or malformed strings leave the bit clear.
    static func parseSixDigitColor(_ text: String) -> SIMD3<Float>? {
        var digits = Substring(jsTrimmed(text))
        if digits.first == "#" { digits.removeFirst() }
        guard digits.utf8.count == 6, digits.count == 6 else { return nil }
        var value = 0
        for character in digits {
            guard let digit = character.hexDigitValue else { return nil }
            value = value * 16 + digit
        }
        return SIMD3(Float(Double((value >> 16) & 255) / 255), Float(Double((value >> 8) & 255) / 255), Float(Double(value & 255) / 255))
    }

    public var flat: [Float] {
        [Float(partNumber), Float(mask.rawValue), position.x, position.y, position.z, rotation.x, rotation.y, rotation.z,
         scale, shown, glow, color.x, color.y, color.z]
    }

    public init(flat values: ArraySlice<Float>) {
        precondition(values.count >= Self.stride)
        let v = Array(values.prefix(Self.stride))
        partNumber = v[0].isFinite ? Int(v[0]) : 0
        mask = Mask(rawValue: v[1].isFinite ? Int(v[1]) : 0)
        position = SIMD3(v[2], v[3], v[4])
        rotation = SIMD3(v[5], v[6], v[7])
        scale = v[8]
        shown = v[9]
        glow = v[10]
        color = SIMD3(v[11], v[12], v[13])
    }

    /// A frame's flat array to its records. A trailing partial record is ignored.
    public static func decode(_ flat: [Float]) -> [TickRecord] {
        var out: [TickRecord] = []
        var cursor = 0
        while cursor + stride <= flat.count {
            out.append(TickRecord(flat: flat[cursor..<(cursor + stride)]))
            cursor += stride
        }
        return out
    }
}

/// The caller adds the part to the scene's ticked set and refits on its own schedule.
extension PartNodeState {
    public mutating func apply(_ record: TickRecord) {
        if record.mask.contains(.position) { tickPosition = record.position }
        if record.mask.contains(.rotation) { tickRotation = eulerQuaternion(degrees: record.rotation) }
        if record.mask.contains(.scale) { tickScale = max(0.0001, record.scale) }
        if record.mask.contains(.show) { isHiddenByTick = record.shown < 0.5 }
        if record.mask.contains(.glow) { tickGlow = min(1, max(0, record.glow)) }
        if record.mask.contains(.color) {
            tickColor = SIMD3(sRGBToLinear(record.color.x), sRGBToLinear(record.color.y), sRGBToLinear(record.color.z))
        }
    }

    /// After a frame's motions ran, a ticked part's tick pose overrides them.
    public mutating func applyTickPoseOverride() {
        if let tickPosition { position = tickPosition }
        if let tickRotation { rotation = tickRotation }
    }
}

/// The over-budget rule of a tick function.
public struct TickStrikes: Sendable, Equatable {
    /// A run longer than this, in whole milliseconds as `Date.now()` measures it, is a strike.
    public static let budgetMilliseconds: Int64 = 8
    /// The test is `> 5`: the sixth over-budget run stops the tick.
    public static let allowedStrikes = 5

    private var strikes: [String: Int] = [:]

    public init() {}

    public func count(for id: String) -> Int { strikes[id] ?? 0 }

    /// Records one run. Strikes are cumulative and never decay. True when the tick must stop.
    public mutating func record(id: String, elapsedMilliseconds: Int64) -> Bool {
        guard elapsedMilliseconds > Self.budgetMilliseconds else { return false }
        let total = (strikes[id] ?? 0) + 1
        strikes[id] = total
        return total > Self.allowedStrikes
    }

    /// `clearNow` is the only reset.
    public mutating func reset() { strikes.removeAll() }
}

/// One entry of a frame: a tick the stage has started, and the seconds since its beat was drawn.
public struct TickEntry: Sendable, Equatable {
    public var id: String
    public var seconds: Double

    public init(id: String, seconds: Double) {
        self.id = id
        self.seconds = seconds
    }
}

extension FigureRun {
    /// `helpiiCanvas.tick3d({stage, ticks, dt})`: runs the listed ticks, then emits every part of this stage ever
    /// posed, not only those written this frame, so a stopped tick's last pose persists. `nil` when the run has no
    /// ticks at all.
    ///
    /// Parameters
    /// - strikes: the session's strike ledger, which survives across runs until `clearNow`.
    /// - nowMilliseconds: `Date.now()`.
    /// - log: receives `tick <id> stopped: <reason>`.
    /// - call: runs the tick's function with `isInTick` on. A throw stops that tick for good.
    public mutating func tickFrame(stage: String, entries: [TickEntry], dt: Double?, strikes: inout TickStrikes,
                                   nowMilliseconds: () -> Int64, log: (String) -> Void,
                                   call: (_ id: String, _ t: Double, _ dt: Double, _ run: inout FigureRun) throws -> Void) -> [Float]? {
        guard liveTicks != nil else { return nil }
        for entry in entries {
            guard liveTicks?.contains(entry.id) == true else { continue }
            let started = nowMilliseconds()
            isInTick = true
            do {
                let seconds = entry.seconds.isNaN ? 0 : entry.seconds
                let step = dt.flatMap { $0 == 0 || $0.isNaN ? nil : $0 } ?? 1.0 / 60.0
                try call(entry.id, seconds, step, &self)
                isInTick = false
            } catch {
                isInTick = false
                liveTicks?.remove(entry.id)
                log("tick \(entry.id) stopped: \(error)")
                continue
            }
            if strikes.record(id: entry.id, elapsedMilliseconds: nowMilliseconds() - started) {
                liveTicks?.remove(entry.id)
                log("tick \(entry.id) stopped: too slow")
            }
        }
        return Self.frameRecords(stage: stage, poses: poses)
    }

    /// The flat Float array of a frame, 14 numbers per posed part of `stage`.
    static func frameRecords(stage: String, poses: PartPoseStore) -> [Float] {
        let prefix = stage + "p"
        var out: [Float] = []
        for id in poses.ids where id.hasPrefix(prefix) {
            guard let number = Int(id.dropFirst(prefix.count)), number > 0, let pose = poses[id] else { continue }
            out.append(contentsOf: TickRecord(partNumber: number, pose: pose).flat)
        }
        return out
    }
}
