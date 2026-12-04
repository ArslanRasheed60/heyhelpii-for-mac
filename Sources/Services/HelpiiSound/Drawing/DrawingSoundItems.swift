import Foundation

/// A CSS-style cubic easing with control points (x1, y1), (x2, y2) on the unit square.
public struct UnitBezierTiming: Sendable, Equatable {
    public var x1: Double
    public var y1: Double
    public var x2: Double
    public var y2: Double

    public init(x1: Double, y1: Double, x2: Double, y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    public static let linear = UnitBezierTiming(x1: 0, y1: 0, x2: 1, y2: 1)

    /// dY/dX at `X = progress`: five Newton steps from `u = progress`, stopping if dX/du is nearly flat.
    public func slope(atProgress progress: Double) -> Double {
        var u = progress
        for _ in 0..<5 {
            let inverse = 1 - u
            let x = 3 * inverse * inverse * u * x1 + 3 * inverse * u * u * x2 + u * u * u
            let dxdu = Self.derivative(u, c1: x1, c2: x2)
            if abs(dxdu) < 1e-6 { break }
            u = min(1, max(0, u - (x - progress) / dxdu))
        }
        let dxdu = Self.derivative(u, c1: x1, c2: x2)
        let dydu = Self.derivative(u, c1: y1, c2: y2)
        return max(0, dydu / max(dxdu, 0.001))
    }

    private static func derivative(_ u: Double, c1: Double, c2: Double) -> Double {
        let inverse = 1 - u
        return 3 * inverse * inverse * c1 + 6 * inverse * u * (c2 - c1) + 3 * u * u * (1 - c2)
    }
}

public struct DrawingSoundStrokeItem: Sendable, Equatable {
    public var texture: DrawingSoundTexture
    public var beginTime: TimeInterval
    public var duration: TimeInterval
    public var lengthInPoints: Double
    public var timing: UnitBezierTiming

    public init(texture: DrawingSoundTexture, beginTime: TimeInterval, duration: TimeInterval, lengthInPoints: Double, timing: UnitBezierTiming) {
        self.texture = texture
        self.beginTime = beginTime
        self.duration = duration
        self.lengthInPoints = lengthInPoints
        self.timing = timing
    }

    /// The stand-in for ink with no usable pen strokes: a steady 450 points per second.
    public static let fallbackPointsPerSecond = 450.0

    public static func fallback(texture: DrawingSoundTexture, beginTime: TimeInterval, duration: TimeInterval) -> DrawingSoundStrokeItem {
        DrawingSoundStrokeItem(texture: texture, beginTime: beginTime, duration: duration, lengthInPoints: fallbackPointsPerSecond * duration, timing: .linear)
    }
}

public struct DrawingSoundEventItem: Sendable, Equatable {
    public var soundID: String
    public var beginTime: TimeInterval
    public var gain: Float

    public init(soundID: String, beginTime: TimeInterval, gain: Float) {
        self.soundID = soundID
        self.beginTime = beginTime
        self.gain = gain
    }
}

/// What the mixer schedules. Times are on the host clock (`CACurrentMediaTime`).
public enum DrawingSoundItem: Sendable, Equatable {
    case stroke(DrawingSoundStrokeItem)
    case event(DrawingSoundEventItem)
}

/// Whoever scheduled a voice. `stop(owner:)` fades only that owner's voices.
public struct DrawingSoundOwner: Sendable, Hashable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    public init(_ object: AnyObject) {
        rawValue = UInt(bitPattern: ObjectIdentifier(object))
    }
}

/// `HelpiiScreenDrawingSounds` and `HelpiiScreenDrawingPenSounds`. No Settings UI and no writer was found, so only
/// `defaults write` changes them.
public struct DrawingSoundPreferences: Sendable, Equatable {
    public static let soundsKey = "HelpiiScreenDrawingSounds"
    public static let penSoundsKey = "HelpiiScreenDrawingPenSounds"

    public var soundsEnabled: Bool
    /// Pen beds are off when unset, and off whenever `soundsEnabled` is off.
    public var penSoundsEnabled: Bool

    public init(soundsValue: Bool?, penSoundsValue: Bool?) {
        soundsEnabled = soundsValue ?? true
        penSoundsEnabled = soundsEnabled && (penSoundsValue ?? false)
    }

    public init(defaults: UserDefaults = .standard) {
        self.init(
            soundsValue: defaults.object(forKey: Self.soundsKey) as? Bool,
            penSoundsValue: defaults.object(forKey: Self.penSoundsKey) as? Bool
        )
    }
}
