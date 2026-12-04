import Foundation

/// The connection a spoken turn uses, opened ahead of the first press and released when idle.
@MainActor
public protocol VoiceWarmSession: AnyObject {
    var isOpen: Bool { get }
    /// The line-reading ("mouth") session stays warm for 1,200 s instead of 300 s.
    var isMouthSession: Bool { get }
    /// Opens it. True when it is ready.
    func open() async -> Bool
    func close()
    /// The keep-alive tick between turns: touches the hosts again so their connections stay up.
    func keepAlive() async
}

/// - The shared gate: signed in, onboarding done, the tour not running, always-on voice off, and a session opened by a
///   person within seven days. It does not check the microphone.
/// - Opened from launch, wake, the retry loop and a provider change; the tour opens it without the gate and without
///   retries.
/// - The open runs only with no session and no prewarm in flight; ready arms the idle timer, a failure starts the retry
///   loop when asked.
/// - Retries after a drop: 10, 30, 90 and 240 s, each skipped once a session exists and each through the gate; after
///   the last nothing more. A new drop starts again at 10 s.
/// - Idle: a one-shot 300 s (1,200 s for the mouth) armed when the session is ready and whenever voice goes back to
///   idle; skipped while always-on voice is on or an agent is working. When it fires it closes the session only if
///   voice is still idle and no agent is working.
/// - The keep-alive: every 55 s (tolerance 10 s) and on wake, only within the seven days.
/// - The seven-day stamp is written when a person uses voice, never by a prewarm.
@MainActor
public final class VoiceSessionKeeper {
    public struct Conditions {
        public var isSignedIn: () -> Bool
        public var isOnboardingDone: () -> Bool
        public var isTourActive: () -> Bool
        public var isAlwaysOn: () -> Bool
        public var isAgentBusy: () -> Bool
        public var isVoiceIdle: () -> Bool
        public var now: () -> Date

        public init(
            isSignedIn: @escaping () -> Bool, isOnboardingDone: @escaping () -> Bool, isTourActive: @escaping () -> Bool,
            isAlwaysOn: @escaping () -> Bool, isAgentBusy: @escaping () -> Bool, isVoiceIdle: @escaping () -> Bool,
            now: @escaping () -> Date = Date.init
        ) {
            self.isSignedIn = isSignedIn
            self.isOnboardingDone = isOnboardingDone
            self.isTourActive = isTourActive
            self.isAlwaysOn = isAlwaysOn
            self.isAgentBusy = isAgentBusy
            self.isVoiceIdle = isVoiceIdle
            self.now = now
        }
    }

    public static let retryDelays: [TimeInterval] = [10, 30, 90, 240]
    public static let keepAliveInterval: TimeInterval = 55
    public static let keepAliveTolerance: TimeInterval = 10

    private let session: any VoiceWarmSession
    private let preferences: VoicePreferences
    private let sleeper: any VoiceSleeper
    private let keepAliveSleeper: any VoiceSleeper
    private let conditions: Conditions
    private let log: (String) -> Void

    private var prewarmTask: Task<Void, Never>?
    private var prewarmGeneration = 0
    private var retryTask: Task<Void, Never>?
    private var retryGeneration = 0
    private var idleTask: Task<Void, Never>?
    private var idleGeneration = 0
    private var keepAliveTask: Task<Void, Never>?
    private var lastAgentBusy = false

    public init(
        session: any VoiceWarmSession, preferences: VoicePreferences, sleeper: any VoiceSleeper, keepAliveSleeper: (any VoiceSleeper)? = nil,
        conditions: Conditions, log: @escaping (String) -> Void = { _ in }
    ) {
        self.session = session
        self.preferences = preferences
        self.sleeper = sleeper
        self.keepAliveSleeper = keepAliveSleeper ?? sleeper
        self.conditions = conditions
        self.log = log
    }

    public var isPrewarming: Bool { prewarmTask != nil }
    public var isRetrying: Bool { retryTask != nil }
    public var isIdleTimerArmed: Bool { idleTask != nil }

    public var gatePasses: Bool {
        conditions.isSignedIn() && conditions.isOnboardingDone() && !conditions.isTourActive() && !conditions.isAlwaysOn()
            && preferences.shouldPrewarmAtLaunch(now: conditions.now())
    }

    // MARK: Triggers

    public func launch() {
        gatedPrewarm(reason: "launch prewarm")
        startKeepAlive()
    }

    public func systemDidWake() {
        gatedPrewarm(reason: "system woke")
        Task { [weak self] in await self?.keepAliveTick() }
    }

    /// The tour's steps open it without the gate and without retries.
    public func tourPrewarm() {
        prewarm(reason: "tutorial prewarm", retryOnFailure: false)
    }

    /// A provider or its key changed: what the session reaches changed, so it opens again once any prewarm in flight is done.
    public func providersChanged() {
        let running = prewarmTask
        Task { [weak self] in
            await running?.value
            guard let self else { return }
            self.cancelIdle()
            self.session.close()
            self.gatedPrewarm(reason: "re-prewarm after a provider change")
        }
    }

    /// A press began: the person used voice, so the stamp moves; the press opens the session if none is up.
    public func pressBegan() {
        preferences.noteSessionOpened(at: conditions.now())
        cancelIdle()
        if !session.isOpen { prewarm(reason: "press", retryOnFailure: false) }
    }

    /// A typed turn: the stamp only.
    public func typedTurnStarted() {
        preferences.noteSessionOpened(at: conditions.now())
    }

    /// Voice went back to idle: a turn finished, a silent release or a short tap.
    public func voiceBecameIdle() {
        guard session.isOpen else { return }
        armIdle()
    }

    /// The connection failed under a turn.
    public func transportDropped(reason: String) {
        log("transportDidFail: \(reason) — tearing down")
        cancelIdle()
        session.close()
        startRetries()
    }

    /// An agent stopped working while voice is idle and the session is up with no timer: the timer starts.
    public func agentBusyChanged(_ busy: Bool) {
        defer { lastAgentBusy = busy }
        guard lastAgentBusy, !busy, conditions.isVoiceIdle(), session.isOpen, idleTask == nil else { return }
        armIdle()
    }

    public func stop() {
        prewarmGeneration += 1
        prewarmTask?.cancel()
        prewarmTask = nil
        retryGeneration += 1
        retryTask?.cancel()
        retryTask = nil
        cancelIdle()
        keepAliveTask?.cancel()
        keepAliveTask = nil
        session.close()
    }

    // MARK: Open

    private func gatedPrewarm(reason: String, retryOnFailure: Bool = true) {
        guard gatePasses else { return }
        prewarm(reason: reason, retryOnFailure: retryOnFailure)
    }

    private func prewarm(reason: String, retryOnFailure: Bool) {
        guard !session.isOpen, prewarmTask == nil else { return }
        log("\(reason): warming a session before the first press")
        prewarmGeneration += 1
        let generation = prewarmGeneration
        prewarmTask = Task { [weak self, session] in
            let ready = await session.open()
            guard let self, generation == self.prewarmGeneration else { return }
            self.prewarmTask = nil
            if ready {
                self.log("\(reason): session ready")
                self.armIdle()
            } else {
                self.log("\(reason): failed (the press path retries with full error handling)")
                if retryOnFailure { self.startRetries() }
            }
        }
    }

    /// Each attempt goes through the gate.
    private func startRetries() {
        retryGeneration += 1
        let generation = retryGeneration
        retryTask?.cancel()
        retryTask = Task { [weak self, sleeper] in
            for delay in Self.retryDelays {
                await sleeper.sleep(seconds: delay)
                guard let self, generation == self.retryGeneration, !Task.isCancelled else { return }
                if self.session.isOpen { break }
                self.log("retrying the warm session after the connection died, after waiting \(Int(delay))s)")
                self.gatedPrewarm(reason: "warm session retry after the connection died", retryOnFailure: false)
                await self.prewarmTask?.value
                guard generation == self.retryGeneration else { return }
                if self.session.isOpen { break }
            }
            guard let self, generation == self.retryGeneration else { return }
            self.retryTask = nil
        }
    }

    // MARK: Idle

    private func armIdle() {
        cancelIdle()
        if conditions.isAlwaysOn() {
            log("idle teardown skipped — always-on mode active")
            return
        }
        if conditions.isAgentBusy() {
            log("idle teardown skipped — agent activity in flight")
            return
        }
        let seconds = session.isMouthSession ? VoiceSessionPolicy.mouthIdleTeardownSeconds : VoiceSessionPolicy.idleTeardownSeconds
        idleGeneration += 1
        let generation = idleGeneration
        idleTask = Task { [weak self, sleeper] in
            await sleeper.sleep(seconds: seconds)
            guard let self, generation == self.idleGeneration, !Task.isCancelled else { return }
            self.idleTask = nil
            self.idleDeadline(seconds: seconds)
        }
    }

    private func idleDeadline(seconds: TimeInterval) {
        guard conditions.isVoiceIdle(), session.isOpen else { return }
        if conditions.isAgentBusy() {
            log("idle deadline hit but agent is busy — staying warm")
            return
        }
        log("idle for \(Int(seconds))s — tearing down session to release mic")
        session.close()
    }

    private func cancelIdle() {
        idleGeneration += 1
        idleTask?.cancel()
        idleTask = nil
    }

    // MARK: Keep-alive

    private func startKeepAlive() {
        keepAliveTask?.cancel()
        keepAliveTask = Task { [weak self, keepAliveSleeper] in
            while !Task.isCancelled {
                await keepAliveSleeper.sleep(seconds: Self.keepAliveInterval)
                guard let self, !Task.isCancelled else { return }
                await self.keepAliveTick()
            }
        }
    }

    /// Each tick touches the hosts only within the seven days.
    private func keepAliveTick() async {
        guard preferences.shouldPrewarmAtLaunch(now: conditions.now()) else { return }
        await session.keepAlive()
    }
}
