import Foundation
import simd

public enum MotionKind: String, Sendable {
    case spin, bob, orbit, path, pulse, tween, set
}

/// A `motion3d` op as the engine writes it: only the fields of its kind are set.
public struct MotionOp: Sendable, Equatable {
    public var target: String
    public var kind: MotionKind
    public var axis: SIMD3<Double>?
    public var period: Double?
    public var amount: Double?
    public var center: SIMD3<Double>?
    public var points: [SIMD3<Double>]?
    public var closed: Bool?
    public var once: Bool?
    public var to: SIMD3<Double>?
    public var rot: SIMD3<Double>?
    public var scale: Double?
    public var show: Bool?
    public var glow: Double?
    public var color: String?

    public init(target: String, kind: MotionKind, axis: SIMD3<Double>? = nil, period: Double? = nil, amount: Double? = nil,
                center: SIMD3<Double>? = nil, points: [SIMD3<Double>]? = nil, closed: Bool? = nil, once: Bool? = nil,
                to: SIMD3<Double>? = nil, rot: SIMD3<Double>? = nil, scale: Double? = nil, show: Bool? = nil,
                glow: Double? = nil, color: String? = nil) {
        self.target = target
        self.kind = kind
        self.axis = axis
        self.period = period
        self.amount = amount
        self.center = center
        self.points = points
        self.closed = closed
        self.once = once
        self.to = to
        self.rot = rot
        self.scale = scale
        self.show = show
        self.glow = glow
        self.color = color
    }
}

/// A part's moving state in the stage. Its scales multiply.
public struct PartNodeState: Sendable, Equatable {
    public var position: SIMD3<Float>
    public var rotation: simd_quatf
    /// The part's own scale (`scale3`).
    public var fullScale: Float
    public var growScale: Float = 1
    public var pulseScale: Float = 1
    public var tickPosition: SIMD3<Float>?
    public var tickRotation: simd_quatf?
    public var tickScale: Float = 1
    public var isHiddenByTick = false
    public var tickGlow: Float = 0
    public var tickColor: SIMD3<Float>?

    public init(position: SIMD3<Float>, rotation: simd_quatf, fullScale: Float = 1) {
        self.position = position
        self.rotation = rotation
        self.fullScale = fullScale
    }

    /// fullScale × tickScale × growScale × pulseScale.
    public var scale: Float { fullScale * tickScale * growScale * pulseScale }

    /// The same without the transient grow and pulse, which framing ignores.
    public var settledScale: Float { fullScale * tickScale }

    /// The floor under the grow-in, so a part just starting is never scaled to nothing.
    public static let growFloor = 0.0001

    /// Grow-in: 1 − (1 − t)³ with t = clamp((now − start) / duration, 0, 1), floored.
    public static func growScale(now: Double, growStart: Double, growDuration: Double) -> Float {
        let t = min(1, max(0, (now - growStart) / growDuration))
        return Float(max(growFloor, 1 - pow(1 - t, 3)))
    }
}

/// A motion in progress on one part, as the stage holds it. Built when its op arrives: the base pose is the node's pose
/// at that moment.
public struct ActiveMotion: Sendable {
    /// Periods below this are raised.
    public static let minimumPeriod = 0.05

    public let kind: MotionKind
    public let axis: SIMD3<Float>
    public let period: Double
    public let amount: Float
    public let center: SIMD3<Float>
    public let start: Double
    public let basePosition: SIMD3<Float>
    public let baseRotation: simd_quatf
    /// The point a spin turns about.
    public let spinPivot: SIMD3<Float>?
    public let once: Bool
    public let targetPosition: SIMD3<Float>?
    public let targetRotation: simd_quatf?
    public let setShown: Bool?
    public let setGlow: Float?
    public let setColor: SIMD3<Float>?
    public let setScale: Float?
    private let path: ArcLengthCurve<CatmullRomCurve>?

    /// Parameters
    /// - start: when the motion begins; the `set` mark's begin time in the stage.
    /// - node: the part as the op arrives.
    /// - parseColor: a `set` colour string to linear rgb.
    public init(op: MotionOp, start: Double, node: PartNodeState, spinPivot: SIMD3<Float>? = nil,
                parseColor: StudioMaterial.ColorParser = MaterialColor.parseHexLinear) {
        kind = op.kind
        self.start = start
        basePosition = node.position
        baseRotation = node.rotation
        self.spinPivot = op.kind == .spin ? spinPivot : nil

        let requestedAxis = op.axis.map { SIMD3<Float>($0) } ?? SIMD3(0, 1, 0)
        let axisLength = length(requestedAxis)
        axis = axisLength > 0 ? requestedAxis / axisLength : SIMD3(0, 1, 0)
        period = Double(max(Float(Self.minimumPeriod), Float(op.period ?? 6)))
        amount = op.amount.map(Float.init) ?? 0.1
        center = op.center.map { SIMD3<Float>($0) } ?? .zero

        let isOnce = op.once == true
        once = isOnce
        if op.kind == .path, var points = op.points, points.count >= 2 {
            // A one-time path that starts at the origin is relative to where the part already stands.
            if isOnce, vLength(points[0]) < 0.0001, length(node.position) > 0.001 {
                let offset = Vec3(node.position)
                points = points.map { $0 + offset }
            }
            path = ArcLengthCurve(CatmullRomCurve(points: points, closed: !isOnce && op.closed != false))
        } else {
            path = nil
        }

        targetPosition = op.kind == .tween ? op.to.map { SIMD3<Float>($0) } : nil
        targetRotation = op.kind == .tween ? op.rot.map { eulerQuaternion(degrees: SIMD3<Float>($0)) } : nil
        setShown = op.kind == .set ? op.show : nil
        setGlow = op.kind == .set ? op.glow.map(Float.init) : nil
        setColor = op.kind == .set ? op.color.flatMap(parseColor) : nil
        setScale = op.kind == .set ? op.scale.map(Float.init) : nil
    }

    /// φ = 2π·(now − start)/period.
    public func phase(now: Double) -> Float {
        Float((now - start) / period * 2 * Double.pi)
    }

    /// Writes this motion's effect on the node at `now`. A later motion on the same part overwrites position and
    /// rotation, each from its own base. `isTicked` parts ignore `set`, because their ticks own those fields.
    public func apply(to node: inout PartNodeState, now: Double, isTicked: Bool = false) {
        let phi = phase(now: now)
        switch kind {
        case .spin:
            let turn = simd_quatf(ix: axis.x * sin(phi / 2), iy: axis.y * sin(phi / 2), iz: axis.z * sin(phi / 2), r: cos(phi / 2))
            node.rotation = turn * baseRotation
            if let spinPivot {
                node.position = spinPivot + turn.act(basePosition - spinPivot)
            }
        case .bob:
            node.position = basePosition + axis * (sin(phi) * amount)
        case .orbit:
            let turn = simd_quatf(ix: axis.x * sin(phi / 2), iy: axis.y * sin(phi / 2), iz: axis.z * sin(phi / 2), r: cos(phi / 2))
            node.position = center + turn.act(basePosition - center)
        case .path:
            guard let path else { return }
            let u = (now - start) / period
            let along: Float
            if once {
                let clamped = Float(min(1, max(0, u)))
                along = clamped * clamped * (3 - 2 * clamped)
            } else {
                along = Float(u - u.rounded(.down))
            }
            node.position = SIMD3<Float>(path.point(atFraction: Double(along)))
        case .pulse:
            node.pulseScale = amount * (0.5 - cos(phi) * 0.5) + 1
        case .set:
            guard start <= now, !isTicked else { return }
            if let setShown { node.isHiddenByTick = !setShown }
            if let setGlow { node.tickGlow = setGlow }
            if let setColor { node.tickColor = setColor }
            if let setScale { node.tickScale = setScale }
        case .tween:
            let u = Float(min(1, max(0, (now - start) / period)))
            let eased = u * u * (3 - 2 * u)
            guard start <= now else { return }
            if let targetPosition {
                node.position = basePosition + (targetPosition - basePosition) * eased
            }
            if let targetRotation {
                node.rotation = simd_slerp(baseRotation, targetRotation, eased)
            }
        }
    }
}

/// A rot in degrees to a quaternion: three.js's Euler 'XYZ', Rx·Ry·Rz.
public func eulerQuaternion(degrees: SIMD3<Float>) -> simd_quatf {
    let half = degrees * (Float.pi / 360)
    let c1 = cos(half.x), c2 = cos(half.y), c3 = cos(half.z)
    let s1 = sin(half.x), s2 = sin(half.y), s3 = sin(half.z)
    return simd_quatf(ix: s1 * c2 * c3 + c1 * s2 * s3,
                      iy: c1 * s2 * c3 - s1 * c2 * s3,
                      iz: c1 * c2 * s3 + s1 * s2 * c3,
                      r: c1 * c2 * c3 - s1 * s2 * s3)
}
