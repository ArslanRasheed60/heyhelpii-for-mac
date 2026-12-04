import CoreGraphics

/// How a guided follow-up ended, which decides what happens to the voice state.
public enum GuidedFollowUpEnd: Sendable, Equatable {
    /// The reply was presented: idle, whatever the state.
    case finished
    /// It threw: idle, whatever the state.
    case failed
    /// No next step could be had, or a quiet exit: idle only from processing or responding.
    case unavailable
    case quiet
    /// Cancelled: nothing is written.
    case cancelled
}
import CursorMotionKit
import Foundation

/// What a guided follow-up asks the model for.
public struct GuidedNextStepRequest: Sendable, Equatable {
    public var requestID: UUID
    public var context: GuidedFollowUpContext
    public var turnText: String
    public var realtimeMessage: String
    public var promptProfile: GuidedPromptProfile
    public var source: GuidedTargetSource
}

public struct GuidedNextStepResponse: Sendable {
    public var beats: Int
    public var visuals: Int
    /// The host's own rendition of the reply, handed back to `presentNextStep`.
    public var payload: any Sendable

    public init(beats: Int, visuals: Int, payload: any Sendable = ()) {
        self.beats = beats
        self.visuals = visuals
        self.payload = payload
    }
}

/// The model side. It must capture a fresh screen for each call and must not render: the coordinator decides after the
/// reply whether to refresh or stay quiet.
public protocol GuidedNextStepRequesting: Sendable {
    /// Realtime path. `nil` means unavailable, and the plain request follows.
    func realtimeNextStep(_ request: GuidedNextStepRequest) async throws -> GuidedNextStepResponse?
    func plainNextStep(_ request: GuidedNextStepRequest) async throws -> GuidedNextStepResponse
}

public enum GuidanceAnalyticsEvent: Sendable, Equatable {
    case targetArmed, targetHit, targetMissed, targetIdleTimeout, followUpStarted
}

/// The app side. All geometry is global AppKit points.
@MainActor
public protocol GuidanceHost: AnyObject {
    var frontmostApplicationBundleIdentifier: String? { get }
    var ownBundleIdentifier: String? { get }
    var mouseLocation: CGPoint { get }
    var isCanvasUp: Bool { get }
    /// `_guidedClickTarget` changed. Feed cursor flights (see `GuidedFlightRouter`) and the pulse surface from here.
    func guidedTargetDidChange(_ target: GuidedClickTarget?)
    func clearGuidanceVisuals()
    /// Visuals retire for the new step.
    func retireCanvasForNextStep()
    /// Overlay and working voice state.
    func followUpDidBegin()
    /// Clears and hides the overlay.
    func followUpDidEnd(_ end: GuidedFollowUpEnd)
    func addConversationNote(_ note: String)
    /// Realtime sync of the completed step.
    func syncCompletedStep(_ text: String)
    /// Consulted when `annotationWalkthroughSpeechEnded` is set; the host decides.
    func allowsVisualAfterSpeechEnded() -> Bool
    /// Show or speak the reply, also when it has no visual (the finishing sentence). Arm its target through `arm(_:)`
    /// with `request.context.followUpRound`.
    func presentNextStep(_ response: GuidedNextStepResponse, for request: GuidedNextStepRequest) async
    func guidanceLog(_ line: String)
    func guidanceAnalytics(_ event: GuidanceAnalyticsEvent)
}

/// The walkthrough: arm a one-shot target, detect the click or rest, ask again on a fresh screen. There is no card and
/// no Continue, Stop or Done. It observes clicks and never consumes or performs them.
@MainActor
public final class GuidanceCoordinator {
    public private(set) var target: GuidedClickTarget?
    public private(set) var log = GuidedWalkthroughLog()
    public private(set) var followUp = GuidedFollowUpState()
    public private(set) var maximumRounds = GuidanceConstants.defaultMaximumRounds
    public private(set) var isNarrationActive = false
    public private(set) var walkthroughForegroundBundleIdentifier: String?
    /// `guidedAnnotationSessionStartedFromTypedTurn`. Stored for the turn builder.
    public private(set) var sessionStartedFromTypedTurn = false
    public var annotationWalkthroughSpeechEnded = false

    private unowned let host: any GuidanceHost
    private let requester: any GuidedNextStepRequesting
    private let settler: any GuidedScreenSettling
    private let clock: any GuidanceClock
    private let scheduler: any CursorScheduling
    private let makeID: () -> UUID
    private var hoverWatcher: (any CursorScheduledTask)?
    private var hoverRest: TimeInterval = 0
    private var followUpTask: Task<Void, Never>?
    private var armedSource = GuidedTargetSource.legacyTag

    public init(
        host: any GuidanceHost, requester: any GuidedNextStepRequesting, settler: any GuidedScreenSettling,
        clock: any GuidanceClock, scheduler: any CursorScheduling, makeID: @escaping () -> UUID = UUID.init
    ) {
        self.host = host
        self.requester = requester
        self.settler = settler
        self.clock = clock
        self.scheduler = scheduler
        self.makeID = makeID
    }

    // MARK: Rounds

    /// `guidedMaxRounds`: accepted only above 0. This is the local config entry.
    public func updateMaximumRounds(_ value: Int) {
        guard value > 0 else { return }
        host.guidanceLog("guided round limit changed by server \(maximumRounds) → \(value)")
        maximumRounds = value
    }

    // MARK: Arm and disarm

    /// A drawing or tag target. Returns whether one is now armed.
    @discardableResult
    public func arm(_ request: GuidedTargetRequest) -> Bool {
        if annotationWalkthroughSpeechEnded, !host.allowsVisualAfterSpeechEnded() { return false }
        let label = request.label ?? GuidanceConstants.logLabelFallback
        guard request.followUpRound < maximumRounds else {
            host.guidanceLog("guided target skipped at round limit label=\(label) round=\(request.followUpRound)")
            disarm()
            return false
        }
        cancelHoverWatcher()
        let armed = request.makeTarget(id: makeID(), now: clock.now)
        target = armed
        armedSource = request.source
        let front = host.frontmostApplicationBundleIdentifier
        walkthroughForegroundBundleIdentifier = front == host.ownBundleIdentifier ? nil : front
        host.guidedTargetDidChange(armed)
        host.guidanceLog(
            "guided target arm label=\(label) x=\(armed.screenLocation.x) y=\(armed.screenLocation.y) "
                + "radius=\(armed.radius) round=\(armed.followUpRound) hover=\(armed.isHoverTarget)")
        host.guidanceAnalytics(.targetArmed)
        if armed.isHoverTarget { startHoverWatcher() }
        return true
    }

    /// The last beat of a drawing: record the line, arm, and narration goes idle.
    @discardableResult
    public func armFromDrawing(_ request: GuidedTargetRequest, line: String?, task: String?) -> Bool {
        if let line { recordStep(line: line, task: task, fallbackTask: nil, countsAsStep: true) }
        let armed = arm(request)
        if armed { isNarrationActive = false }
        return armed
    }

    /// Non-target annotations retire an armed target.
    public func otherAnnotationShown() {
        disarm()
    }

    /// Leaves the walkthrough log alone.
    public func disarm() {
        cancelHoverWatcher()
        guard let current = target else { return }
        host.guidanceLog("guided target disarm label=\(current.logLabel) round=\(current.followUpRound)")
        target = nil
        host.guidedTargetDidChange(nil)
    }

    // MARK: Detection

    /// Wire to the left mouse down observer.
    public func leftMouseDown(at point: CGPoint) {
        if !evaluate(point, hoverRest: false) { noteClickActivity() }
    }

    /// False only when nothing is armed.
    private func evaluate(_ point: CGPoint, hoverRest: Bool) -> Bool {
        guard let current = target else { return false }
        let now = clock.now
        if now.timeIntervalSince(current.activatedAt) > GuidanceConstants.targetExpiry
            || current.followUpRound >= maximumRounds {
            host.guidanceLog("🎯 Guided target expired or maxed out")
            host.guidanceAnalytics(.targetIdleTimeout)
            disarm()
            return true
        }
        guard current.isOnTargetDisplay(point), current.hitTest(point) else {
            endOffTarget(current)
            return true
        }
        let distance = hypot(point.x - current.screenLocation.x, point.y - current.screenLocation.y)
        host.guidanceLog("guided target hit label=\(current.logLabel) distance=\(distance) hoverRest=\(hoverRest)")
        host.guidanceAnalytics(.targetHit)
        host.syncCompletedStep(log.recordCompletion(of: current, hoverRest: hoverRest, now: now))
        startFollowUp(from: current, hoverRest: hoverRest, at: point)
        return true
    }

    /// No nag and no follow-up; the cursor stays parked.
    private func endOffTarget(_ current: GuidedClickTarget) {
        host.guidanceLog("🎯 Guided target off-target click — ending guide (no nag), cursor stays parked")
        host.guidanceAnalytics(.targetMissed)
        host.addConversationNote(
            "In a guided step I pointed at \"\(current.promptLabel)\" for them to click, but their click landed "
                + "elsewhere, so the guide stopped and that step probably isn't done.")
        host.clearGuidanceVisuals()
        disarm()
    }

    // MARK: Hover rest

    /// The watcher does not test age; expiry is judged when the rest completes.
    private func startHoverWatcher() {
        hoverRest = 0
        hoverWatcher = scheduler.every(GuidanceConstants.hoverPollInterval) { [weak self] in
            MainActor.assumeIsolated { self?.hoverTick() }
        }
    }

    private func cancelHoverWatcher() {
        hoverWatcher?.cancel()
        hoverWatcher = nil
    }

    private func hoverTick() {
        guard let current = target, current.isHoverTarget else {
            cancelHoverWatcher()
            return
        }
        let mouse = host.mouseLocation
        if current.isOnTargetDisplay(mouse), current.hitTest(mouse) {
            hoverRest += GuidanceConstants.hoverPollInterval
        } else {
            hoverRest = 0
        }
        if hoverRest >= GuidanceConstants.hoverRestDuration {
            host.guidanceLog("🎯 Guided hover-rest complete — advancing")
            cancelHoverWatcher()
            _ = evaluate(mouse, hoverRest: true)
        }
    }

    // MARK: Walkthrough log

    /// `countsAsStep` is true for lines of a walkthrough profile, or when the scan found `waitForUser`.
    public func recordStep(
        line: String, task: String?, fallbackTask: String?, countsAsStep: Bool, startedFromTypedTurn: Bool? = nil
    ) {
        if let startedFromTypedTurn { sessionStartedFromTypedTurn = startedFromTypedTurn }
        log.recordStepLine(line, task: task, fallbackTask: fallbackTask, countsAsStep: countsAsStep, now: clock.now)
        host.guidanceLog(
            "guided step logged live=\(isNarrationActive) entries=\(log.entries.count) "
                + "hasTaskLabel=\(task != nil)")
    }

    public func recordSpokenLine(_ line: String) { log.recordSpokenLine(line, now: clock.now) }
    public func recordUserSaid(_ text: String) { log.recordUserSaid(text, now: clock.now) }
    public func resetLog() { log.reset() }

    /// Narration started or ended, and in which app.
    public func setNarration(active: Bool, foregroundBundleIdentifier: String? = nil) {
        isNarrationActive = active
        // A return to the guided app is then not a step-away. Seen live: with this app in front the earlier value
        // stayed, so an app from a past turn (a Keychain prompt) counted as the guided one and every later switch
        // cleared that turn's visuals, captions included. Each narration starts afresh.
        if let foregroundBundleIdentifier {
            walkthroughForegroundBundleIdentifier = foregroundBundleIdentifier == host.ownBundleIdentifier ? nil : foregroundBundleIdentifier
        }
    }

    // MARK: Follow-up

    private func startFollowUp(from completed: GuidedClickTarget, hoverRest: Bool, at point: CGPoint) {
        let label = completed.logLabel
        let verb = hoverRest ? "Hovered" : "Clicked"
        if followUp.isInFlight { host.guidanceLog("replacing in-flight request") }
        followUpTask?.cancel()
        let round = completed.followUpRound + 1
        host.guidanceLog(
            "guided target follow-up begin label=\(label) round=\(completed.followUpRound) clickX=\(point.x) clickY=\(point.y)")
        host.guidanceAnalytics(.followUpStarted)
        let id = makeID()
        let source = armedSource
        disarm()
        if host.isCanvasUp { host.retireCanvasForNextStep() }
        followUp.begin(requestID: id, sourceApplication: host.frontmostApplicationBundleIdentifier, now: clock.now)
        host.followUpDidBegin()
        let turnText = "\(verb) guided target: \(label)"
        followUpTask = Task { [weak self] in
            await self?.runFollowUp(
                id: id, completed: completed, source: source, hoverRest: hoverRest, point: point, round: round,
                turnText: turnText)
        }
    }

    private func isCurrent(_ id: UUID) -> Bool { followUp.requestID == id && followUp.isInFlight }

    private enum Stop: Error { case quiet }

    private func runFollowUp(
        id: UUID, completed: GuidedClickTarget, source: GuidedTargetSource, hoverRest: Bool, point: CGPoint, round: Int,
        turnText: String
    ) async {
        let label = completed.logLabel
        func settle() async throws {
            host.guidanceLog("guided target fresh capture queued")
            let result = try await settler.settle(around: point, fallbackDelay: GuidanceConstants.settleFallbackDelay)
            try Task.checkCancellation()
            if !result.fellBack { host.guidanceLog(result.logLine) }
            host.guidanceLog("guided target fresh capture done label=\(label) captures=\(result.samples)")
        }
        /// Tag flow: quit quietly. Drawing flow: re-ask on a fresh screen after an app or Space change when still in
        /// the source app or this app.
        func checkBeforeAsking() async throws {
            guard source == .screenDrawing else {
                if quietExitIfNeeded(id: id, stage: "after_capture") { throw Stop.quiet }
                return
            }
            while followUp.shouldFinishQuietly {
                let reason = followUp.quietExitReason ?? ""
                let spoken: String? = reason == "app_switch" ? "app switch" : reason == "space_change" ? "space change" : nil
                guard let spoken else {
                    host.guidanceLog("guided drawing follow-up quiet stop label=\(label) reason=\(reason)")
                    finishQuietly(id: id)
                    throw Stop.quiet
                }
                let frontmost = host.frontmostApplicationBundleIdentifier
                guard frontmost == followUp.sourceApplicationBundleIdentifier || frontmost == host.ownBundleIdentifier
                else {
                    host.guidanceLog(
                        "guided drawing follow-up quiet stop label=\(label) reason=left_app frontmost=\(frontmost ?? "")")
                    finishQuietly(id: id)
                    throw Stop.quiet
                }
                followUp.clearQuietExit()
                host.guidanceLog("guided drawing follow-up asking again on a new screen label=\(label) reason=\(spoken)")
                try await settle()
            }
        }
        func ask() async throws -> (GuidedNextStepRequest, GuidedNextStepResponse) {
            let context = GuidedFollowUpContext(
                target: completed, followUpRound: round, maximumRounds: maximumRounds, hoverRest: hoverRest,
                userActed: followUp.userActed, log: log)
            let request = GuidedNextStepRequest(
                requestID: id, context: context, turnText: turnText,
                realtimeMessage: GuidedFollowUpContext.realtimeMessage(label: context.targetLabel, hoverRest: hoverRest),
                promptProfile: completed.promptProfile, source: source)
            host.guidanceLog("guided target live next-step ask label=\(label) round=\(round) attempt=1")
            if let response = try await requester.realtimeNextStep(request) {
                try Task.checkCancellation()
                host.guidanceLog(
                    "guided target realtime next-step response beats=\(response.beats) visuals=\(response.visuals)")
                return (request, response)
            }
            host.guidanceLog("guided target live next-step not available")
            let response = try await requester.plainNextStep(request)
            try Task.checkCancellation()
            return (request, response)
        }
        do {
            try await settle()
            try await checkBeforeAsking()
            var (request, response) = try await ask()
            if followUp.takeRefreshIfDue() {
                host.guidanceLog("🎯 Guided follow-up capturing again after user activity — asking for the next step again")
                try await settle()
                try await checkBeforeAsking()
                (request, response) = try await ask()
            }
            guard isCurrent(id) else { return }
            if quietExitIfNeeded(id: id, stage: "before_render") { return }
            if response.visuals == 0 {
                host.guidanceLog("guided target next-step complete/no-visual label=\(label)")
            }
            await host.presentNextStep(response, for: request)
            finish(id: id, end: Task.isCancelled ? .cancelled : .finished)
        } catch Stop.quiet {
            return
        } catch is CancellationError {
            host.guidanceLog("guided target follow-up stopped label=\(label)")
            finish(id: id, end: .cancelled)
        } catch {
            guard isCurrent(id) else { return }
            host.guidanceLog("⚠️ Guided target follow-up failed: \(error)")
            finish(id: id, end: Task.isCancelled ? .cancelled : .failed)
        }
    }

    /// No speech.
    private func quietExitIfNeeded(id: UUID, stage: String) -> Bool {
        guard followUp.shouldFinishQuietly else { return false }
        host.guidanceLog("guided follow-up quiet exit stage=\(stage) reason=\(followUp.quietExitReason ?? "")")
        finishQuietly(id: id)
        return true
    }

    private func finishQuietly(id: UUID) {
        guard isCurrent(id) else { return }
        host.clearGuidanceVisuals()
        finish(id: id, end: .quiet)
    }

    /// The voice state is settled while the request still counts as in flight, then the flag clears, so a drain that
    /// lands in between leaves the state to the follow-up.
    private func finish(id: UUID, end: GuidedFollowUpEnd) {
        guard isCurrent(id) else { return }
        host.followUpDidEnd(end)
        followUp.finish()
    }

    /// A guided follow-up is between its click and its end. The voice drain leaves the state alone meanwhile.
    public var isFollowUpInFlight: Bool { followUp.isInFlight }

    /// Stops a running follow-up: interrupt, Esc. The cancelled task reports through `followUpDidEnd`.
    public func cancelFollowUp() {
        followUpTask?.cancel()
    }

    /// Awaitable for tests and shutdown.
    public func waitForFollowUp() async {
        await followUpTask?.value
    }

    // MARK: Activity and staleness

    private func noteClickActivity() {
        switch followUp.noteClickActivity(now: clock.now) {
        case .notInFlight: break
        case let .ignoredDuringGrace(remaining):
            host.guidanceLog("ignored activity during post-target grace reason=click remainingMs=\(Int(remaining * 1000))")
        case .consumedAfterQuietExit: host.guidanceLog("activity absorbed after the quiet stop")
        case .coalescedAfterRefresh: host.guidanceLog("activity merged after refresh")
        case .coalescedWhileWaiting: host.guidanceLog("activity merged while waiting")
        case .noted:
            host.guidanceLog(
                "🎯 Guided follow-up saw user activity while waiting — will capture again before the next visual")
        }
    }

    private func passiveExit(reason: String) {
        switch followUp.passiveExit(reason: reason, now: clock.now) {
        case .notInFlight: break
        case .ignoredDuringGrace:
            host.guidanceLog("passive exit (\(reason)) during post-target grace — step caused it")
        case .finishingQuietly:
            host.guidanceLog("quiet passive exit")
            host.guidanceLog("🎯 Guided follow-up passive exit (\(reason)) — staying quiet")
            host.clearGuidanceVisuals()
        }
    }

    /// Frontmost app changed.
    public func applicationDidSwitch(toBundleIdentifier bundleID: String?, name: String? = nil) {
        // Both handlers return for this process (they compare pids; one bundle runs one instance, `LiveSingleInstance`).
        if let own = host.ownBundleIdentifier, bundleID == own { return }
        if followUp.isInFlight, bundleID != followUp.sourceApplicationBundleIdentifier {
            host.guidanceLog(
                "guided follow-up app switch to \(name ?? "") (\(bundleID ?? "")) from \(followUp.sourceApplicationBundleIdentifier ?? "")")
            passiveExit(reason: "app_switch")
        }
        guard bundleID != walkthroughForegroundBundleIdentifier else { return }
        guard walkthroughForegroundBundleIdentifier != nil else {
            walkthroughForegroundBundleIdentifier = bundleID
            return
        }
        if isNarrationActive {
            host.guidanceLog(
                "🧭 Guided walkthrough step-away to \(name ?? "") (\(bundleID ?? "")) from \(walkthroughForegroundBundleIdentifier ?? "") — clearing visuals, narration keeps going")
            host.clearGuidanceVisuals()
            disarm()
        } else if target != nil, !followUp.isInFlight {
            host.guidanceLog("🎯 Guided parked target — ending on app_switch; cursor stays parked")
            host.clearGuidanceVisuals()
            disarm()
        }
    }

    public func activeSpaceDidChange() {
        host.clearGuidanceVisuals()
        disarm()
        passiveExit(reason: "space_change")
    }

    public func clear() {
        host.clearGuidanceVisuals()
        disarm()
    }
}

/// One display's flight receiver. `CursorOverlayMachine` conforms.
public protocol GuidedFlightReceiving: AnyObject {
    func guidedTargetChanged(_ target: GuidedTargetFlight?)
}

extension CursorOverlayMachine: GuidedFlightReceiving {}

/// Sends the armed target to the machine of its display and nil to the others.
public final class GuidedFlightRouter {
    private var displays: [(frame: CGRect, receiver: any GuidedFlightReceiving)] = []

    public init() {}

    public func setDisplays(_ displays: [(frame: CGRect, receiver: any GuidedFlightReceiving)]) {
        self.displays = displays
    }

    public func route(_ target: GuidedClickTarget?) {
        for display in displays {
            display.receiver.guidedTargetChanged(target?.displayFrame == display.frame ? target?.flight : nil)
        }
    }
}
