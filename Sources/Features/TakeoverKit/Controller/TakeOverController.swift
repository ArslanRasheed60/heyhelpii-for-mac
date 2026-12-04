import CoreGraphics
import Foundation

/// The brain take-over: offer, consent, drive, take-back and teardown.
///
/// The brain client feeds it tool calls (`handleTool`), computer calls (`runCalls`), narrated lines and turn
/// failures. The shortcut layer feeds it Escape; the voice layer feeds it user speech.
@MainActor
public final class TakeOverController {
    public struct Dependencies {
        public var clock: any TakeoverClock
        public var screens: any DriveScreenProviding
        public var actuator: ScreenActuator
        public var overlay: any TakeOverOverlaying
        public var consentCard: ConsentCard
        public var chimes: any TakeOverChimePlaying
        public var inputMonitor: any UserInputMonitoring
        public var settleWaiter: ScreenSettleWaiter
        public var analytics: (any TakeOverAnalyticsRecording)?
        public var accent: @MainActor () -> DriveColor
        public var log: @MainActor (String) -> Void

        public init(
            clock: any TakeoverClock, screens: any DriveScreenProviding, actuator: ScreenActuator,
            overlay: any TakeOverOverlaying, consentCard: ConsentCard, chimes: any TakeOverChimePlaying,
            inputMonitor: any UserInputMonitoring, settleWaiter: ScreenSettleWaiter,
            analytics: (any TakeOverAnalyticsRecording)? = nil,
            accent: @escaping @MainActor () -> DriveColor,
            log: @escaping @MainActor (String) -> Void = { _ in }
        ) {
            self.clock = clock
            self.screens = screens
            self.actuator = actuator
            self.overlay = overlay
            self.consentCard = consentCard
            self.chimes = chimes
            self.inputMonitor = inputMonitor
            self.settleWaiter = settleWaiter
            self.analytics = analytics
            self.accent = accent
            self.log = log
        }
    }

    public nonisolated static let offerToolName = "offer_screen_takeover"
    public nonisolated static let startToolName = "start_screen_takeover"
    public nonisolated static let endToolName = "end_screen_takeover"
    public nonisolated static let computerToolName = "computer"
    public nonisolated static let takeOverToolNames: Set<String> = [offerToolName, startToolName, endToolName]

    let deps: Dependencies
    public weak var host: (any TakeOverHost)?

    // Phase and drive.
    public internal(set) var phase: TakeOverPhase = .idle
    public internal(set) var overlayStatus = TakeOverCopy.gettingStarted
    public internal(set) var stepCapture: DriveScreenCapture?
    public internal(set) var targetBundleID: String?
    public internal(set) var endSummary: String?
    public internal(set) var actionLog: [String] = []
    public internal(set) var lastCallResults: [ComputerCallResult] = []
    public internal(set) var driveEnding: TakeOverEnding = .finished
    var stoppedShort = false
    public internal(set) var driveIdentifier: UUID?

    var loopTask: Task<Void, Never>?
    var driveStartedAt: Date?
    var lastTakeOverEndedAt: Date?
    var driveKind: TakeOverDriveKind = .user
    var pendingKind: TakeOverDriveKind?

    var actuatingUntil: Date?
    var movesIgnoredUntil: Date?
    var tracker = MovementTracker()
    public internal(set) var isShowingUserMouseHint = false
    public internal(set) var userMousePauseCount = 0
    var userMouseHintClearTask: Task<Void, Never>?
    public internal(set) var hasHelpiiActedThisDrive = false

    var offerAnsweredBySpeaking: (goal: String, at: Date)?
    var offeredThen: String?
    var driveThen: String?
    public internal(set) var currentTurnProgramSpoke = false
    var spokeForSilentTurn = false

    var agentDriveEnded: (@MainActor (AgentDriveOutcome) -> Void)?
    var agentDriveHelpiiName: String?

    var pendingOrigin: String?
    var driveOrigin = ""
    var pendingThreadID: String?
    public internal(set) var driveThreadID: String?
    var driveTakenBackBy: TakeBackReason?

    public init(dependencies: Dependencies, host: (any TakeOverHost)?) {
        deps = dependencies
        self.host = host
    }

    // MARK: State reads

    public var isDriving: Bool {
        if case .driving = phase { return true }
        return false
    }

    public var isIdle: Bool {
        phase == .idle
    }

    public var isOffered: Bool {
        if case .offered = phase { return true }
        return false
    }

    public var isJobStep: Bool { agentDriveEnded != nil }

    // MARK: Turn bookkeeping

    /// A new brain turn began.
    public func noteBrainTurnBegan() {
        currentTurnProgramSpoke = false
        spokeForSilentTurn = false
    }

    /// The current turn's drawing program spoke.
    public func noteProgramSpoke() {
        currentTurnProgramSpoke = true
    }

    /// A narrated line from the brain stream becomes the status.
    public func noteNarratedLine(_ line: String) {
        guard isDriving else { return }
        overlayStatus = line
        deps.overlay.updateStatus(line)
    }

    /// The brain turn failed. Only marks the ending; the turn's return finishes the drive.
    public func noteBrainTurnFailed() {
        if isDriving, driveEnding == .finished {
            driveEnding = .failed
        }
    }

    public func noteDriveStoppedShort() {
        if isDriving, driveEnding == .finished {
            driveEnding = .failed
            stoppedShort = true
        }
    }

    // MARK: Analytics

    func record(_ action: String, _ properties: TakeoverJSONObject = [:]) {
        deps.analytics?.record(TakeOverAnalyticsEvent(action: action, properties: properties))
    }

    func recordOfferAnswered(_ answer: String) {
        record("offer_answered", ["answer": .string(answer)])
    }

    // MARK: Interrupts

    /// Third in the global Escape chain. True when consumed.
    public func handleEscape() -> Bool {
        switch phase {
        case .offered:
            deps.consentCard.dismiss(animated: true)
            decline(reason: "no_escape")
            return true
        case .driving:
            takeBack(.escape)
            return true
        case .idle:
            return false
        }
    }

    /// The user began speaking. An offer stands answered for 30 s (start rule b); a drive hands back with no spoken
    /// line.
    public func userStartedSpeaking() {
        switch phase {
        case .offered(let goal):
            recordOfferAnswered("dismissed_by_voice")
            deps.consentCard.dismiss(animated: true)
            phase = .idle
            offerAnsweredBySpeaking = (goal, deps.clock.now)
        case .driving:
            driveEnding = .userTookOver
            driveTakenBackBy = .voice
            host?.stopVoiceOutput()
            host?.cancelDrawingAndPointing()
            teardown()
        case .idle:
            break
        }
    }

    /// One event from the global monitor.
    public func handleUserInput(_ kind: UserInputKind, at location: CGPoint) {
        switch routeUserInput(
            kind, isDriving: isDriving, now: deps.clock.now, actuatingUntil: actuatingUntil,
            movesIgnoredUntil: movesIgnoredUntil)
        {
        case .ignore:
            break
        case .takeBack(let reason):
            takeBack(reason)
        case .feedTracker:
            let outcome = tracker.observeMove(to: location, at: deps.clock.now, hasHelpiiActed: hasHelpiiActedThisDrive)
            if outcome.takeBack {
                takeBack(.mouseMove)
                return
            }
            if outcome.startNudge {
                showUserMouseHint()
            }
            if isShowingUserMouseHint {
                restartUserMouseHintClear()
            }
        }
    }

    private func showUserMouseHint() {
        if !isShowingUserMouseHint {
            isShowingUserMouseHint = true
            userMousePauseCount += 1
            deps.log("[take-over] mouse moved by the user; waiting until it settles")
        }
        deps.overlay.setWaitingForUserMouse(true)
    }

    private func restartUserMouseHintClear() {
        userMouseHintClearTask?.cancel()
        let clock = deps.clock
        userMouseHintClearTask = Task { [weak self] in
            do {
                try await clock.sleep(seconds: TakeOverConstants.mouseHintClearDelay)
            } catch {
                return
            }
            self?.clearUserMouseHint()
        }
    }

    private func clearUserMouseHint() {
        userMouseHintClearTask = nil
        isShowingUserMouseHint = false
        deps.overlay.setWaitingForUserMouse(false)
    }

    /// The physical take-back.
    public func takeBack(_ reason: TakeBackReason) {
        guard isDriving else { return }
        deps.log("[take-over] control returned to the user (\(reason.rawValue))")
        driveEnding = .userTookOver
        driveTakenBackBy = reason
        host?.stopVoiceOutput()
        host?.cancelDrawingAndPointing()
        host?.stopSpeech()
        deps.chimes.play(.agentClose, volume: TakeOverConstants.takeBackChimeVolume)
        teardown()
        host?.speak(TakeOverCopy.allYours)
    }

    func resetMovementState() {
        deps.inputMonitor.stop()
        tracker.reset()
        userMouseHintClearTask?.cancel()
        userMouseHintClearTask = nil
        isShowingUserMouseHint = false
    }
}
