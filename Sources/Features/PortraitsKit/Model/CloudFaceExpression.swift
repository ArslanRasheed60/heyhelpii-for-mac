import CoreGraphics

/// Eye pose of the legacy cloud. Presets also decide the rig expression on the current path.
public struct CloudFaceExpression: Sendable, Hashable {
    public var leftEyeTiltDegrees: Double
    public var rightEyeTiltDegrees: Double
    public var leftEyeScale: CGSize
    public var rightEyeScale: CGSize
    public var gazeOffset: CGSize
    public var eyeSpacingScale: Double
    public var headRollDegrees: Double

    public init(
        leftEyeTiltDegrees: Double = 0,
        rightEyeTiltDegrees: Double = 0,
        leftEyeScale: CGSize = CGSize(width: 1, height: 1),
        rightEyeScale: CGSize = CGSize(width: 1, height: 1),
        gazeOffset: CGSize = .zero,
        eyeSpacingScale: Double = 1,
        headRollDegrees: Double = 0
    ) {
        self.leftEyeTiltDegrees = leftEyeTiltDegrees
        self.rightEyeTiltDegrees = rightEyeTiltDegrees
        self.leftEyeScale = leftEyeScale
        self.rightEyeScale = rightEyeScale
        self.gazeOffset = gazeOffset
        self.eyeSpacingScale = eyeSpacingScale
        self.headRollDegrees = headRollDegrees
    }

    public static let neutral = CloudFaceExpression()
    public static let listening = CloudFaceExpression(
        leftEyeScale: CGSize(width: 1.1, height: 1.25),
        rightEyeScale: CGSize(width: 1.1, height: 1.25),
        gazeOffset: CGSize(width: 0, height: -0.008),
        eyeSpacingScale: 1.04
    )
    public static let happy = CloudFaceExpression(
        leftEyeTiltDegrees: 14,
        rightEyeTiltDegrees: -14,
        leftEyeScale: CGSize(width: 1.05, height: 0.72),
        rightEyeScale: CGSize(width: 1.05, height: 0.72),
        gazeOffset: CGSize(width: 0, height: -0.006)
    )
    public static let focused = CloudFaceExpression(
        leftEyeTiltDegrees: 9,
        rightEyeTiltDegrees: -9,
        leftEyeScale: CGSize(width: 1, height: 0.62),
        rightEyeScale: CGSize(width: 1, height: 0.62)
    )
    public static let quizzical = CloudFaceExpression(
        leftEyeScale: CGSize(width: 1.08, height: 1.15),
        rightEyeScale: CGSize(width: 0.94, height: 0.9),
        gazeOffset: CGSize(width: 0.03, height: 0),
        headRollDegrees: -7
    )
    public static let surprised = CloudFaceExpression(
        leftEyeScale: CGSize(width: 1.18, height: 1.45),
        rightEyeScale: CGSize(width: 1.18, height: 1.45),
        gazeOffset: CGSize(width: 0, height: -0.012),
        eyeSpacingScale: 1.08
    )
    public static let happySoft = CloudFaceExpression(
        leftEyeTiltDegrees: 8,
        rightEyeTiltDegrees: -8,
        leftEyeScale: CGSize(width: 1, height: 0.7),
        rightEyeScale: CGSize(width: 1, height: 0.7),
        gazeOffset: CGSize(width: 0, height: -0.015)
    )

    /// Rig expression for an override. Anything unrecognised reads as curious.
    public var rigExpression: HelpiiPortraitExpression {
        switch self {
        case .listening: return .listening
        case .happy, .happySoft: return .happy
        case .focused: return .determined
        case .surprised: return .surprised
        default: return .curious
        }
    }
}

/// External eye control of a character portrait (`eyeAnimationOverride`).
public struct HelpiiEyeAnimationOverride: Sendable, Hashable {
    public var gazeTargetNormalized: CGPoint?
    public var isBlinking: Bool

    public init(gazeTargetNormalized: CGPoint? = nil, isBlinking: Bool = false) {
        self.gazeTargetNormalized = gazeTargetNormalized
        self.isBlinking = isBlinking
    }
}
