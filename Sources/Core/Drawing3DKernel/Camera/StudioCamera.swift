import Foundation

/// A `camera3d` op, from `f.view(op)`. Unlike creation, spin is not clamped here.
public struct CameraOp: Sendable, Equatable {
    public var tilt: Double?
    public var fieldOfView: Double?
    public var spin: Double?
    public var target: SIMD3<Double>?
    public var turn: Double?
    public var zoom: Double?

    public init(options: [String: RecipeValue]) {
        tilt = options["tilt"]?.finiteNumber.map { $0.clamped(to: StageCamera.tiltRange) }
        fieldOfView = options["fov"]?.finiteNumber
        spin = options["spin"]?.finiteNumber
        target = options["target"]?.vector3
        turn = options["turn"]?.finiteNumber.map { $0.clamped(to: -180...180) }
        zoom = options["zoom"]?.finiteNumber.map { $0.clamped(to: StudioCamera.zoomRange) }
    }
}

/// The camera's turntable math. Resting, front swing, cut sway, framing and fitting are not implemented here.
public enum StudioCamera {
    public static let zoomRange = 0.5...3.0

    /// Turntable speed at spin 1: 2.5 rpm.
    public static let rpmPerSpinUnit = 2.5

    /// Turntable frame rate.
    public static let defaultTurnFramesPerSecond = 30.0
    /// `CANVAS_3D_REST_YAW` default, degrees.
    public static let defaultRestYawDegrees = -20.0
    /// `CANVAS_3D_CUT_SWAY` default, degrees.
    public static let defaultCutSwayDegrees = 28.0

    /// φ = π/2 − tilt·π/180.
    public static func elevation(tiltDegrees: Double) -> Double {
        Double.pi / 2 - tiltDegrees * Double.pi / 180
    }

    /// A zoom is applied when above 0, clamped to 0.5...3 again. `nil` leaves the zoom alone.
    public static func appliedZoom(_ zoom: Double) -> Double? {
        zoom > 0 ? zoom.clamped(to: zoomRange) : nil
    }

    /// Radians per second: (2π/60)·spin·2.5·spinScale. `spinScale` is a scene field the stage sets, 1 at reset.
    public static func turntableRate(spin: Double, spinScale: Double = 1) -> Double {
        2 * Double.pi / 60 * spin * rpmPerSpinUnit * spinScale
    }

    /// Spin 0.7 is about 34.3 s a turn, 0.5 is 48 s, 2 is 12 s, and 0.3 is 80 s.
    public static func secondsPerTurn(spin: Double, spinScale: Double = 1) -> Double {
        2 * Double.pi / turntableRate(spin: spin, spinScale: spinScale)
    }

    /// The frame update's step count: elapsed seconds at 60 per second, clamped to 0...4.
    public static func frameSteps(elapsed: Double) -> Double {
        (elapsed * 60).clamped(to: 0...4)
    }

    /// What a frame subtracts from the orbit's theta delta: (2π/3600)·spin·2.5·spinScale·steps. The turntable moves
    /// theta downward.
    public static func thetaStep(spin: Double, spinScale: Double = 1, steps: Double) -> Double {
        2 * Double.pi / 3600 * (spin * rpmPerSpinUnit) * spinScale * steps
    }

    /// The eye: target + radius·(sin φ sin θ, cos φ, sin φ cos θ).
    public static func eyePosition(target: SIMD3<Double>, radius: Double, theta: Double, phi: Double) -> SIMD3<Double> {
        target + radius * SIMD3(sin(phi) * sin(theta), cos(phi), sin(phi) * cos(theta))
    }
}
