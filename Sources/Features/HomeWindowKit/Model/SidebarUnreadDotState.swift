import HelpiiDesign
import Foundation

public struct HomeSpaceSidebarUnreadDotState: Equatable, Sendable {
    public var isBreathing: Bool
    public var needsAttention: Bool
    public var isRoutineMessage: Bool

    public init(isBreathing: Bool = false, needsAttention: Bool = false, isRoutineMessage: Bool = false) {
        self.isBreathing = isBreathing
        self.needsAttention = needsAttention
        self.isRoutineMessage = isRoutineMessage
    }

    /// VoiceOver label and precedence: breathing, then attention, then routine.
    public var accessibilityLabel: String {
        if isBreathing { return "Running" }
        if needsAttention { return "Needs attention" }
        return isRoutineMessage ? "New scheduled message" : "Unread result"
    }

    public enum Fill: Equatable, Sendable {
        /// The white layer pulsing between 0.3 and 0.9 (`HomeSpacePulsingDotView`).
        case breathing
        case red
        case blue
    }

    public var fill: Fill {
        if isBreathing { return .breathing }
        return needsAttention ? .red : .blue
    }

    /// Which rows wear the dot. Work under way breathes, a row waiting on the person or failed is red, an unseen result
    /// is blue.
    public static func forRow(state: HelpiiStickyHeaderState, isRoutineMessage: Bool) -> Self? {
        switch state {
        case .queued, .working, .pinning: Self(isBreathing: true)
        case .needsYou, .failed: Self(needsAttention: true)
        case .new: Self(isRoutineMessage: isRoutineMessage)
        case .stopped, .done, .idle, .suggested: nil
        }
    }
}

/// The breathing animation of `HomeSpacePulsingDotView.DotView`.
public enum HomeSpacePulsingDotMotion {
    public static let animationKey = "breathe"
    public static let keyPath = "opacity"
    public static let values: [Float] = [0.3, 0.9, 0.3]
    public static let keyTimes: [Double] = [0, 0.5, 1]
    public static let duration: Double = 1.6
    /// The layer's own opacity while it breathes, and when it stands still (reduce motion).
    public static let breathingRestOpacity: Float = 0.3
    public static let staticOpacity: Float = 0.9
    public static let sidebarDiameter: Double = 7
}
