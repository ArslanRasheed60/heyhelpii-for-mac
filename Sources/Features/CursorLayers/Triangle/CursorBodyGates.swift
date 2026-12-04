import CoreGraphics
import CursorMotionKit

/// Inputs the gates read beyond the motion kit's.
public struct CursorBodyExtras: Sendable, Equatable {
    public var isNotchHoverDwelling: Bool
    public var isOnboardingInterviewSendOffInProgress: Bool

    public init(isNotchHoverDwelling: Bool = false, isOnboardingInterviewSendOffInProgress: Bool = false) {
        self.isNotchHoverDwelling = isNotchHoverDwelling
        self.isOnboardingInterviewSendOffInProgress = isOnboardingInterviewSendOffInProgress
    }
}

/// Which body piece draws. The triangle is replaced, not joined, while listening or processing.
public struct CursorBodyGates: Sendable, Equatable {
    public var inputs: CursorVisibilityInputs
    public var extras: CursorBodyExtras
    public var isHelpiiDockFlightActive: Bool
    public var isHelpiiDockSettleActive: Bool

    public init(
        inputs: CursorVisibilityInputs, extras: CursorBodyExtras = CursorBodyExtras(),
        isHelpiiDockFlightActive: Bool = false, isHelpiiDockSettleActive: Bool = false
    ) {
        self.inputs = inputs
        self.extras = extras
        self.isHelpiiDockFlightActive = isHelpiiDockFlightActive
        self.isHelpiiDockSettleActive = isHelpiiDockSettleActive
    }

    private var companion: CompanionCursorState { inputs.companion }
    private var voice: CompanionVoiceState { companion.voiceState }
    private var isFollowing: Bool { inputs.mode == .followingCursor }

    public var active: Bool { inputs.isPresent }
    public var alwaysOnBars: Bool { inputs.isAlwaysOnVoiceOwning }
    public var dockedHidden: Bool { inputs.isDockedHidden }
    public var triangleOpacity: Double { inputs.triangleStageOpacity }
    public var pieceOpacity: Double { inputs.triangleOpacity }

    public var dotsThinking: Bool {
        active && !inputs.isShowingPermissionCoach && voice == .processing && !dockedHidden && !alwaysOnBars
            && isFollowing && !companion.isHelpiiCursorFlying && !companion.showStreamedCursorBubble
    }

    public var dwellRingShows: Bool {
        extras.isNotchHoverDwelling && active && !inputs.isShowingPermissionCoach && isFollowing
            && !companion.isCursorDetached && !companion.isHelpiiCursorFlying && !companion.showStreamedCursorBubble
            && (voice == .idle || extras.isOnboardingInterviewSendOffInProgress)
    }

    public var waveformShows: Bool {
        active && !inputs.isShowingPermissionCoach && (voice == .listening || alwaysOnBars)
            && (dockedHidden ? alwaysOnBars : true)
    }

    public var stopHover: Bool {
        voice == .listening && companion.lastRecordingStartSource == .detachedClick && companion.isDetachedCursorHovered
    }

    public var pillShows: Bool {
        active && voice == .listening && companion.lastRecordingStartSource == .detachedClick
    }

    public var dotsShow: Bool { dotsThinking || (inputs.isThinkingDotsHoldingCursorBody && active) }

    public var mergesIntoTriangleWhenDone: Bool {
        !inputs.isShowingPermissionCoach && !inputs.isScreenDrawingPenOnCanvas && isFollowing
            && !companion.isHelpiiCursorFlying && !dockedHidden && !alwaysOnBars && voice != .listening
    }

    public var waveformScale: CGFloat { companion.lastRecordingStartSource == .detachedClick ? 1.3 : 1 }

    /// Detached 1.2 × hover 1.083, on the dots slot.
    public var dotsScale: CGFloat {
        (companion.isCursorDetached ? CursorConstants.detachedBloomScale : 1)
            * (companion.isCursorDetached && companion.isDetachedCursorHovered ? CursorConstants.detachedHoverScale : 1)
    }
}

/// The triangle's style for one state: frame, rotation, glow and scale.
public struct CursorTriangleStyle: Sendable, Equatable {
    public static let frameSide: CGFloat = 16
    public static let restingRotationDegrees = CursorConstants.restingRotationDegrees
    public static let restingGlowRadius: CGFloat = 8
    public static let detachedGlowAddend: CGFloat = 6
    public static let glowSlope: CGFloat = 20
    public static let detachedBloomOpacity = 0.45
    public static let detachedBloomRadius: CGFloat = 28

    public var rotationDegrees: Double
    /// Tint at full opacity.
    public var glowRadius: CGFloat
    public var bloomOpacity: Double
    public var bloomRadius: CGFloat
    public var scale: CGFloat

    public init(rotationDegrees rotation: Double, flightScale: CGFloat, isDetached: Bool, isHovered: Bool) {
        let hovered = isDetached && isHovered
        rotationDegrees = rotation + (hovered ? CursorConstants.detachedHoverRotationDegrees : 0)
        glowRadius = Self.glowRadius(flightScale: flightScale, isDetached: isDetached)
        bloomOpacity = isDetached ? Self.detachedBloomOpacity : 0
        bloomRadius = isDetached ? Self.detachedBloomRadius : 0
        scale =
            flightScale * (isDetached ? CursorConstants.detachedBloomScale : 1)
            * (hovered ? CursorConstants.detachedHoverScale : 1)
    }

    public static func glowRadius(flightScale: CGFloat, isDetached: Bool) -> CGFloat {
        restingGlowRadius + (flightScale - 1) * glowSlope + (isDetached ? detachedGlowAddend : 0)
    }

    public enum RotationAnimation: Sendable, Equatable {
        case none
        case easeInOut(Double)
    }

    public static func rotationAnimation(
        isIdentityJump: Bool, isHelpiiDockSettleActive: Bool, mode: BuddyNavigationMode
    ) -> RotationAnimation {
        if isIdentityJump { return .none }
        if isHelpiiDockSettleActive { return .easeInOut(0.28) }
        if mode == .navigatingToTarget { return .none }
        return .easeInOut(0.3)
    }
}
