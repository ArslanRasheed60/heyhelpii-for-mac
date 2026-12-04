import CoreGraphics
import Foundation

/// Everything the visibility and opacity rules read for one display.
public struct CursorVisibilityInputs: Sendable, Equatable {
    public var companion: CompanionCursorState
    public var mode: BuddyNavigationMode
    public var display: CursorDisplay
    public var isCursorOnThisScreen: Bool
    public var isScreenDrawingPenOnCanvas: Bool
    public var isShowingPermissionCoach: Bool
    public var isThinkingDotsHoldingCursorBody: Bool
    public var cursorOpacity: Double
    public var systemCursorVisibilityOpacity: Double

    public init(
        companion: CompanionCursorState, mode: BuddyNavigationMode, display: CursorDisplay,
        isCursorOnThisScreen: Bool, isScreenDrawingPenOnCanvas: Bool = false, isShowingPermissionCoach: Bool = false,
        isThinkingDotsHoldingCursorBody: Bool = false, cursorOpacity: Double = 1,
        systemCursorVisibilityOpacity: Double = 1
    ) {
        self.companion = companion
        self.mode = mode
        self.display = display
        self.isCursorOnThisScreen = isCursorOnThisScreen
        self.isScreenDrawingPenOnCanvas = isScreenDrawingPenOnCanvas
        self.isShowingPermissionCoach = isShowingPermissionCoach
        self.isThinkingDotsHoldingCursorBody = isThinkingDotsHoldingCursorBody
        self.cursorOpacity = cursorOpacity
        self.systemCursorVisibilityOpacity = systemCursorVisibilityOpacity
    }

    public var isPresent: Bool {
        guard mode == .followingCursor else { return true }
        if let annotation = companion.activeAnnotationDisplayFrame, !display.matches(displayFrame: annotation) {
            return false
        }
        if companion.detectedElementScreenLocation != nil { return false }
        return isCursorOnThisScreen
    }

    public var isDockedHidden: Bool {
        companion.isHelpiiCursorDocked
            && (!companion.hasUserCompletedFirstVoiceTurn || companion.voiceState != .idle)
    }

    public var isAlwaysOnVoiceOwning: Bool {
        companion.isAlwaysOnVoiceModeEnabled && mode == .followingCursor && !companion.isHelpiiCursorFlying
            && !companion.isNotchTextInputActive
    }

    /// Docked after the first turn, doing nothing: the triangle is gone unless a streamed bubble shows.
    public var isDockedIdle: Bool {
        companion.isHelpiiCursorDocked && !companion.isHelpiiCursorFlying && mode == .followingCursor
            && companion.hasUserCompletedFirstVoiceTurn && companion.voiceState == .idle
    }

    /// Hiding applies only while idle, following, not flying and with no streamed bubble.
    public var triangleOpacity: Double {
        let voice = companion.voiceState
        if companion.isHelpiiCursorSayingGoodbye, voice == .idle {
            return cursorOpacity * companion.helpiiCursorGoodbyeOpacity
        }
        if isDockedIdle {
            return companion.showStreamedCursorBubble ? cursorOpacity * companion.streamedCursorBubbleOpacity : 0
        }
        if voice == .idle, mode == .followingCursor, !companion.isHelpiiCursorFlying,
            !companion.showStreamedCursorBubble
        {
            return cursorOpacity * systemCursorVisibilityOpacity
        }
        return cursorOpacity
    }

    private var isTriangleEligible: Bool {
        isPresent && !isScreenDrawingPenOnCanvas && !isShowingPermissionCoach && !isAlwaysOnVoiceOwning
            && (companion.voiceState == .idle || companion.voiceState == .responding || isDockedHidden
                || mode != .followingCursor || companion.isHelpiiCursorFlying || companion.showStreamedCursorBubble)
    }

    /// Opacity of the Core Animation stand-in on the body stage.
    public var standInOpacity: Double { isTriangleEligible ? triangleOpacity : 0 }

    /// Opacity of the SwiftUI triangle. The stand-in's rule, plus zero while the thinking dots hold the body.
    public var triangleStageOpacity: Double {
        isTriangleEligible && !isThinkingDotsHoldingCursorBody ? triangleOpacity : 0
    }

    public var isBodyFrozenByFollowRule: Bool {
        companion.isCursorDetached
            || (companion.isHelpiiCursorDocked && !companion.isHelpiiCursorFlying
                && companion.hasUserCompletedFirstVoiceTurn && companion.voiceState == .idle
                && !companion.showStreamedCursorBubble)
    }
}
