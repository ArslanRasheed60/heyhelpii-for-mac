import CoreGraphics

/// Per-expression constants of `rig.apply`.
public extension HelpiiPortraitExpression {
    /// Head roll in radians.
    var roll: CGFloat {
        switch self {
        case .curious: return -0.035
        case .listening: return 0.035
        case .thinking: return -0.06
        case .sleepy: return 0.07
        case .skeptical: return -0.085
        case .shy, .sad: return 0.075
        case .laughing: return -0.03
        case .happy, .surprised, .excited, .determined, .loving: return 0
        }
    }

    /// Eye `transform.scale.y`. Curious and skeptical differ per eye.
    func eyeScaleY(eye index: Int) -> CGFloat {
        switch self {
        case .curious: return index == 0 ? 1 : 0.96
        case .listening: return 1.06
        case .thinking, .shy: return 0.86
        case .happy: return 0.92
        case .sleepy, .laughing: return 0.06
        case .surprised, .excited: return 1.09
        case .skeptical: return index == 0 ? 0.66 : 1.02
        case .determined: return 0.82
        case .loving: return 1
        case .sad: return 0.85
        }
    }

    /// Normalized gaze when nothing drives it.
    var restingGaze: CGPoint {
        switch self {
        case .thinking: return CGPoint(x: -0.35, y: -0.25)
        case .skeptical: return CGPoint(x: -0.3, y: 0)
        case .shy: return CGPoint(x: 0.32, y: 0.3)
        case .sad: return CGPoint(x: 0, y: 0.3)
        default: return .zero
        }
    }

    /// Mouth curve parameters.
    var mouth: (width: CGFloat, top: CGFloat, bottom: CGFloat) {
        switch self {
        case .curious, .listening, .determined: return (18, 4, 2)
        case .thinking, .skeptical: return (18, 0, -1)
        case .happy, .loving: return (22, 5, 2)
        case .sleepy: return (13, 1, 0)
        case .surprised: return (17, 13, -13)
        case .shy: return (14, 5, 3)
        case .excited, .laughing: return (32, 19, -3)
        case .sad: return (18, -5, -3)
        }
    }

    /// Caret eye height. Skeptical differs per eye.
    func caretHeight(eye index: Int) -> CGFloat {
        switch self {
        case .listening: return 17
        case .thinking: return 9
        case .surprised: return 20
        case .skeptical: return index == 0 ? 4 : 16
        case .shy: return 12
        case .excited, .loving: return 18
        case .determined: return 8
        case .sad: return -14
        case .curious, .happy, .sleepy, .laughing: return 16
        }
    }

    /// Sleepy and laughing keep the eyes shut for every pack.
    var closesEyes: Bool { self == .sleepy || self == .laughing }

    /// Cheek opacity before the storybook floor (rig.apply).
    var cheekOpacity: Float {
        switch self {
        case .shy, .loving, .laughing: return 0.6
        case .happy: return 0.22
        default: return 0
        }
    }

    var showsBrowsOutsideKiCrew: Bool { self == .skeptical || self == .determined || self == .surprised }

    /// Brow rotation (rig.apply): determined angles inward, everything else has a resting asymmetry.
    func browRotation(eye index: Int) -> CGFloat {
        if self == .determined { return index == 0 ? 0.28 : -0.28 }
        return index == 0 ? -0.12 : 0.08
    }

    var browTranslationY: CGFloat { self == .surprised ? -8 : 5 }
}
