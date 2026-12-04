import CoreGraphics
import Foundation

public enum CursorDefaultsKeys {
    public static let docked = "helpii.cursor.docked.v2"
    public static let shakeToDetach = "isShakeToDetachEnabled"
    public static let cursorEnabled = "isHelpiiCursorEnabled"
    public static let cursorColor = OverlayCursorColorChoice.userDefaultsKey
}

/// The part of `UserDefaults` the cursor reads and writes.
public protocol CursorDefaults: AnyObject {
    func hasValue(forKey key: String) -> Bool
    func bool(forKey key: String) -> Bool
    func string(forKey key: String) -> String?
    func set(_ value: Bool, forKey key: String)
}

extension UserDefaults: CursorDefaults {
    public func hasValue(forKey key: String) -> Bool { object(forKey: key) != nil }
}

/// What the manager asks of the rest of the app.
public enum CompanionCursorOutput: Sendable, Equatable {
    /// Show the streamed bubble, then call `goodbyeFadeBegan` when its fade starts and `goodbyeBubbleFinished` when it
    /// is done.
    case showGoodbyeBubble(text: String, hold: Double, fade: Double)
    /// The state already holds zero; this is how to get there.
    case animateGoodbyeOpacity(CursorValueAnimation)
    /// Detaching while the overlay is hidden shows it: `hasShownOverlayBefore = true`, then `show`.
    case showOverlayForDetach
    case cancelTransientHide
    case showDetachedClickPanel(frame: CGRect)
    case hideDetachedClickPanel
    /// At the end of every reattach.
    case didReattach
    /// `lastRecordingStartSource = detachedClick` is already in the state.
    case startRecordingFromDetachedClick
    case stopRecording
    case analytics(String)
}

/// The cursor state owned by the companion manager: dock, undock, goodbye, detach and reattach. One per app.
///
/// Confined to one thread, the main thread in the app. Fan `onStateChange` out to each display's
/// `CursorOverlayMachine.update(companion:)`, and wire `requestDetach` and `undockFlightFinished` back here.
public final class CompanionCursorModel {
    public struct Environment {
        public var scheduler: any CursorScheduling
        public var mouseLocation: () -> CGPoint
        /// The display holding the point, else the main one.
        public var displayForUndock: (CGPoint) -> CursorDisplay?
        public var defaults: any CursorDefaults

        public init(
            scheduler: any CursorScheduling, mouseLocation: @escaping () -> CGPoint,
            displayForUndock: @escaping (CGPoint) -> CursorDisplay?, defaults: any CursorDefaults
        ) {
            self.scheduler = scheduler
            self.mouseLocation = mouseLocation
            self.displayForUndock = displayForUndock
            self.defaults = defaults
        }
    }

    public private(set) var state: CompanionCursorState
    public var isOverlayVisible = false
    public var output: ((CompanionCursorOutput) -> Void)?
    public var onStateChange: ((CompanionCursorState) -> Void)?

    private let environment: Environment
    private var reattachTask: (any CursorScheduledTask)?

    /// Reads the persisted flags.
    public init(environment: Environment, initial: CompanionCursorState = CompanionCursorState()) {
        self.environment = environment
        state = initial
        let defaults = environment.defaults
        state.isHelpiiCursorDocked = defaults.bool(forKey: CursorDefaultsKeys.docked)
        state.isShakeToDetachEnabled = Self.readBool(defaults, CursorDefaultsKeys.shakeToDetach, default: false)
        state.isHelpiiCursorEnabled = Self.readBool(defaults, CursorDefaultsKeys.cursorEnabled, default: true)
        state.cursorColor = .matching(hex: defaults.string(forKey: CursorDefaultsKeys.cursorColor))
    }

    private static func readBool(_ defaults: any CursorDefaults, _ key: String, default fallback: Bool) -> Bool {
        defaults.hasValue(forKey: key) ? defaults.bool(forKey: key) : fallback
    }

    /// Changes made outside this model's flows: voice, bubbles, targets and the rest of the snapshot.
    public func mutate(_ change: (inout CompanionCursorState) -> Void) {
        let before = state
        change(&state)
        if state != before { onStateChange?(state) }
    }

    private func send(_ output: CompanionCursorOutput) { self.output?(output) }

    private func setDocked(_ docked: Bool) {
        environment.defaults.set(docked, forKey: CursorDefaultsKeys.docked)
        mutate { $0.isHelpiiCursorDocked = docked }
    }

    // MARK: Dock

    /// The "Hide floating cursor" setting.
    public func toggleDocked() {
        if state.isHelpiiCursorDocked {
            undock()
        } else {
            dock()
        }
    }

    /// There is no flight into the notch; it says goodbye and fades in place.
    public func dock() {
        guard !state.isHelpiiCursorDocked, !state.isHelpiiCursorFlying else { return }
        if !state.isHelpiiCursorEnabled || state.isCompatibilityModeActive {
            setDocked(true)
            return
        }
        guard !state.isHelpiiCursorSayingGoodbye else { return }
        mutate {
            $0.isHelpiiCursorSayingGoodbye = true
            $0.helpiiCursorGoodbyeOpacity = 1
        }
        send(
            .showGoodbyeBubble(
                text: CursorConstants.goodbyeBubbleText, hold: CursorConstants.goodbyeBubbleHold,
                fade: CursorConstants.goodbyeBubbleFade))
    }

    public func goodbyeFadeBegan() {
        mutate { $0.helpiiCursorGoodbyeOpacity = 0 }
        send(
            .animateGoodbyeOpacity(
                CursorValueAnimation(target: 0, duration: CursorConstants.goodbyeFadeDuration, curve: .easeOut)))
    }

    public func goodbyeBubbleFinished() {
        guard state.isHelpiiCursorSayingGoodbye else { return }
        setDocked(true)
        mutate {
            $0.isHelpiiCursorSayingGoodbye = false
            $0.helpiiCursorGoodbyeOpacity = 1
        }
    }

    public func undock() {
        guard state.isHelpiiCursorDocked, !state.isHelpiiCursorFlying else { return }
        if !state.isHelpiiCursorEnabled || state.isCompatibilityModeActive {
            setDocked(false)
            return
        }
        let mouse = environment.mouseLocation()
        let start = Self.undockForcedStart(mouse: mouse, display: environment.displayForUndock(mouse))
        environment.defaults.set(false, forKey: CursorDefaultsKeys.docked)
        mutate {
            $0.helpiiCursorUndockForcedStart = start
            $0.helpiiCursorUndockFlightTargetScreenPosition = mouse
            $0.isHelpiiCursorDocked = false
            $0.isHelpiiCursorFlying = true
        }
    }

    /// The right edge of the notch at its vertical centre, global: `(midX + w/2, maxY − h/2)`. The mouse itself when no
    /// display is known.
    public static func undockForcedStart(mouse: CGPoint, display: CursorDisplay?) -> CGPoint {
        guard let display else { return mouse }
        return CGPoint(
            x: display.frame.midX + display.notchSize.width / 2,
            y: display.frame.maxY - display.notchSize.height / 2)
    }

    public func undockFlightFinished() {
        mutate {
            $0.isHelpiiCursorFlying = false
            $0.helpiiCursorUndockForcedStart = nil
            $0.helpiiCursorUndockFlightTargetScreenPosition = nil
        }
    }

    // MARK: Detach

    public func setShakeToDetachEnabled(_ enabled: Bool) {
        mutate { $0.isShakeToDetachEnabled = enabled }
        environment.defaults.set(enabled, forKey: CursorDefaultsKeys.shakeToDetach)
        if !enabled, state.isCursorDetached { reattach() }
    }

    public func detach(globalRect: CGRect) {
        guard state.voiceState == .idle, !state.isCursorDetached else { return }
        if state.isHelpiiCursorEnabled, !isOverlayVisible {
            isOverlayVisible = true
            send(.showOverlayForDetach)
        }
        send(.cancelTransientHide)
        mutate {
            $0.isCursorDetached = true
            $0.isDetachedCursorHovered = false
        }
        send(.showDetachedClickPanel(frame: DetachedCursorClickPanelConfiguration.frame(around: globalRect)))
        startReattachTask()
        send(.analytics("cursor_detached"))
    }

    private func startReattachTask() {
        reattachTask?.cancel()
        reattachTask = environment.scheduler.after(CursorConstants.reattachDelay) { [weak self] in
            guard let self, self.state.isCursorDetached, self.state.voiceState == .idle else { return }
            self.send(.analytics("cursor_detached_auto_reattach"))
            self.reattach()
        }
    }

    public func reattach() {
        guard state.isCursorDetached else { return }
        mutate {
            $0.isCursorDetached = false
            $0.isDetachedCursorHovered = false
        }
        reattachTask?.cancel()
        reattachTask = nil
        send(.hideDetachedClickPanel)
        send(.didReattach)
    }

    /// `mouseEntered` and `mouseExited` of the click catcher.
    public func detachedHoverChanged(_ isHovered: Bool) {
        mutate { $0.isDetachedCursorHovered = isHovered }
    }

    /// `mouseDown` of the click catcher: starts or stops voice.
    public func detachedCursorClicked() {
        reattachTask?.cancel()
        reattachTask = nil
        switch state.voiceState {
        case .idle:
            send(.analytics("cursor_detached_click_start"))
            mutate { $0.lastRecordingStartSource = .detachedClick }
            send(.startRecordingFromDetachedClick)
        case .listening:
            send(.analytics("cursor_detached_click_stop"))
            send(.stopRecording)
            reattach()
        case .processing, .responding:
            reattach()
        }
    }
}
