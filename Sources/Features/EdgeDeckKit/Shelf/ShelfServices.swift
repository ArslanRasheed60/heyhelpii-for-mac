import CoreGraphics
import Foundation

/// Chimes this package plays. Map onto `HelpiiSound.ChimePlayer` in the app.
public enum EdgeDeckChime: String, Sendable {
    case skillUp, skillDown, agentLaunch, textSend, textOpen
}

/// Implemented by the app over HelpiiSound.
@MainActor
public protocol EdgeDeckSoundPlaying: AnyObject {
    func playChime(_ chime: EdgeDeckChime, volume: Float)
    func prepareDrawingSounds()
    func scheduleDrawingClip(_ name: String, after delay: TimeInterval, volume: Float)
}

/// Local analytics sink.
@MainActor
public protocol EdgeDeckAnalytics: AnyObject {
    func record(_ action: String, _ properties: [String: String])
}

/// What the shelf reads from the notch. Implemented by the app over NotchCore.
@MainActor
public protocol EdgeShelfNotchState: AnyObject {
    var isTabHome: Bool { get }
    /// `NotchPresenter`'s live event is `agentPeek`.
    var isLiveEventAgentPeek: Bool { get }
    /// The app ORs every condition that holds the shelf open.
    var isHeldOpen: Bool { get }
    /// `notifyNotch` argument of close.
    func shelfDidClose(reason: String)
}

/// Work actions behind the shelf. Implemented by the app over JobsKit and its roster.
@MainActor
public protocol EdgeShelfWork: AnyObject {
    func noteInteraction(key: String)
    /// Load in `HelpiiAppStore`.
    func loadHelpii(slug: String)
    func startRosterStore()
    func refreshNotchFileIndex()
    /// Clean up a window's composing state.
    func cleanUpComposing(key: String)
    /// Stop or close, mark job seen.
    func markHandled(key: String)
    func stopHelpii(slug: String)
    /// Mark seen and dismiss.
    func dismissJob(id: String)
    /// Mark seen, open in chat.
    func openJobInChat(id: String)
    func pinJob(id: String)
    func openHome()
    /// Re-read membership after a removal or pin.
    func rebuildItems() -> [DeckItem]
}

/// Whatever drives evaluations. In the app: `CursorMotionKit.HelpiiPointerEvaluationDriver(60, 1, ...)`.
@MainActor
public protocol EdgeShelfPointerDriving: AnyObject {
    func start()
    func stop()
    func requestEvaluation()
    func requestEvaluation(atTime time: TimeInterval)
}

/// Spring and curve data, separate from SwiftUI so the engine can be tested on values.
public enum ShelfMotion: Equatable, Sendable {
    case spring(response: Double, damping: Double)
    case disabled

    public static let openAndFocus = ShelfMotion.spring(response: 0.32, damping: 0.86)
    public static let autoPresent = ShelfMotion.spring(response: 0.36, damping: 0.86)
    public static let removal = ShelfMotion.spring(response: 0.38, damping: 0.86)
    public static let close = ShelfMotion.spring(response: 0.3, damping: 0.92)
    public static let tuck = ShelfMotion.spring(response: 0.34, damping: 0.9)
}

@MainActor
public protocol ShelfAnimating: AnyObject {
    func perform(_ motion: ShelfMotion, _ body: () -> Void)
}

/// Close reasons as logged, and their analytics slugs.
public enum ShelfReason {
    public static let tourShowing = "notch in use by the welcome tour"
    public static let notchOpenOnHome = "notch open on Home"
    public static let notchNotOnHome = "notch not on Home"
    public static let pointerOnWindow = "pointer on a window"
    public static let deckTurned = "the deck turned to it"
    public static let besideRemoved = "neighbour of a removed window"
    public static let shrankBack = "a window shrank back"
    public static let pointerLeft = "pointer moved off both arc and notch"
    public static let autoPresented = "a window surfaced on its own"
    public static let pinnedRedButton = "a pinned window's red button"
    public static let redButton = "a window's red button"
    public static let lastRemoved = "no windows left in the dock"
    public static let jobOpened = "job opened in Home"
    public static let jobDismissed = "job dismissed"
    public static let otherDisplay = "notch opened on a different display"
    public static let notchGear = "the notch's gear"
    public static let notchFolded = "the notch folded away"
    public static let fileOpened = "a window's file opened"
    public static let showMe = "Show me on a finished job"
    public static let topEdgeTucked = "pointer on the top edge while tucked"
    public static let tabPrefix = "notch tab → "

    public enum Hide {
        public static let stopped = "dock stopped"
        public static let off = "dock turned off"
        public static let notShown = "dock hidden (setup unfinished or signed out)"
        public static let suppressed = "HeyHelpii visuals are hidden"
    }

    public static func slug(_ reason: String) -> String {
        if reason.hasPrefix(tabPrefix) {
            return "notch_tab_" + reason.dropFirst(tabPrefix.count).lowercased()
        }
        if reason.hasPrefix("panel hidden: ") {
            switch reason.dropFirst("panel hidden: ".count) {
            case Hide.stopped: return "panel_hidden_dock_stopped"
            case Hide.off: return "panel_hidden_dock_off"
            case Hide.notShown: return "panel_hidden_dock_not_shown"
            case Hide.suppressed: return "panel_hidden_visuals_suppressed"
            default: return "panel_hidden"
            }
        }
        switch reason {
        case notchOpenOnHome: return "notch_home"
        case topEdgeTucked: return "top_edge_while_tucked"
        case tourShowing: return "tour_showcase"
        case autoPresented: return "auto_presented"
        case pointerOnWindow, deckTurned, besideRemoved: return "window"
        case pointerLeft: return "pointer_left"
        case notchGear: return "notch_settings"
        case notchFolded: return "notch_folded"
        case otherDisplay: return "moved_to_other_display"
        case pinnedRedButton, redButton: return "red_button"
        case lastRemoved: return "last_window_removed"
        case jobOpened: return "job_opened"
        case jobDismissed: return "job_dismissed"
        case fileOpened: return "file_opened"
        case showMe: return "show_me"
        default: return "other"
        }
    }
}

public enum EdgeShelfGate {
    public static func hideReason(isRunning: Bool, isDockEnabled: Bool = true, isSetupDone: Bool, areVisualsSuppressed: Bool) -> String? {
        if !isRunning { return ShelfReason.Hide.stopped }
        if !isDockEnabled { return ShelfReason.Hide.off }
        if !isSetupDone { return ShelfReason.Hide.notShown }
        if areVisualsSuppressed { return ShelfReason.Hide.suppressed }
        return nil
    }
}
