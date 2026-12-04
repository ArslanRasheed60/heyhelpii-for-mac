import CoreGraphics
import Foundation

/// The companion manager's published values that the cursor reads, as one snapshot.
public struct CompanionCursorState: Sendable, Equatable {
    public var voiceState: CompanionVoiceState = .idle
    public var lastRecordingStartSource: RecordingStartSource = .hotkey

    public var isHelpiiCursorEnabled = true
    public var isHelpiiCursorDocked = false
    public var isHelpiiCursorFlying = false
    public var isHelpiiCursorSayingGoodbye = false
    public var helpiiCursorGoodbyeOpacity = 1.0
    public var helpiiCursorUndockForcedStart: CGPoint?
    public var helpiiCursorUndockFlightTargetScreenPosition: CGPoint?

    public var isCursorDetached = false
    public var isDetachedCursorHovered = false
    public var isShakeToDetachEnabled = false

    public var hasUserCompletedFirstVoiceTurn = false
    public var showStreamedCursorBubble = false
    public var streamedCursorBubbleOpacity = 1.0
    public var isAlwaysOnVoiceModeEnabled = false
    public var isNotchTextInputActive = false

    /// Suppress the overlay entirely and make dock and undock immediate. motion hidden features
    public var isSecureCommerceCompatibilityModeActive = false
    public var isSystemCaptureCompatibilityModeActive = false

    public var cursorColor = OverlayCursorColorChoice.fallback

    public var detectedElementScreenLocation: CGPoint?
    public var detectedElementDisplayFrame: CGRect?
    public var detectedElementBubbleText: String?
    public var activeAnnotationDisplayFrame: CGRect?
    public var shouldHoldAnnotationVisuals = false

    /// Identity of the drawn shape, highlight and guided target the view is showing; a flight leg ends quietly when its
    /// target is no longer current.
    public var activeAnnotationShapeID: UUID?
    public var activeAnnotationHighlightID: UUID?
    public var activeGuidedTargetID: UUID?

    /// Placements are recomputed only when one of these panels exists.
    public var hasOnboardingVideoPlayer = false
    public var showOnboardingPrompt = false

    public init() {}

    public var isCompatibilityModeActive: Bool {
        isSecureCommerceCompatibilityModeActive || isSystemCaptureCompatibilityModeActive
    }

    public var needsPanelPlacements: Bool {
        hasOnboardingVideoPlayer || showOnboardingPrompt || showStreamedCursorBubble
    }
}

/// Any change of these forces a pointer tick with `isMoved = false`.
public struct PerformanceCursorFollowRuleInputs: Sendable, Equatable {
    public var buddyNavigationMode: BuddyNavigationMode
    public var isReturningToCursor: Bool
    public var isParkedAtAnnotationMark: Bool
    public var isCursorDetached: Bool
    public var isHelpiiCursorDocked: Bool
    public var isHelpiiCursorFlying: Bool
    public var hasUserCompletedFirstVoiceTurn: Bool
    public var voiceState: CompanionVoiceState
    public var showStreamedCursorBubble: Bool
}
