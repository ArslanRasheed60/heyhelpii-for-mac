import Combine
import Foundation

/// Draws the good-morning bubble.
@MainActor
public protocol MorningGreetingPresenting: AnyObject {
    func ensureOverlayWindows()
    func streamGreeting(text: String, holdSeconds: Double)
}

/// The live morning greeting. Not behind `suggestionsOn`.
@MainActor
public final class MorningGreetingController: ObservableObject {
    public private(set) var isArmed = false
    public private(set) var isFiring = false
    /// Also runs the slot check once its guards pass.
    public var onTriggerPassed: () -> Void = {}

    private let store: ProactiveKeyValueStore
    private let clock: ProactiveClock
    private let calendar: Calendar
    private let random: ProactiveRandomSource
    private let appState: ProactiveAppStateProviding
    private let idle: ProactiveIdleTimeProviding
    private let presenter: MorningGreetingPresenting
    private let events: ProactiveEventSink

    private var timerTask: Task<Void, Never>?
    private var armTask: Task<Void, Never>?

    public init(
        store: ProactiveKeyValueStore,
        clock: ProactiveClock,
        calendar: Calendar,
        random: ProactiveRandomSource,
        appState: ProactiveAppStateProviding,
        idle: ProactiveIdleTimeProviding,
        presenter: MorningGreetingPresenting,
        events: ProactiveEventSink = SilentProactiveEventSink()
    ) {
        self.store = store
        self.clock = clock
        self.calendar = calendar
        self.random = random
        self.appState = appState
        self.idle = idle
        self.presenter = presenter
        self.events = events
    }

    deinit {
        timerTask?.cancel()
        armTask?.cancel()
    }

    public func greetedToday(now: Date) -> Bool {
        store.text(ProactiveKeys.lastGreetedDay) == SuggestionPolicy.dayKey(for: now, calendar: calendar)
    }

    private func triggerState(now: Date) -> MorningGreetingPolicy.TriggerState {
        MorningGreetingPolicy.TriggerState(
            snapshot: appState.snapshot,
            isArmed: isArmed,
            isFiring: isFiring,
            greetedToday: greetedToday(now: now),
            idleSeconds: idle.secondsSinceLastInput(),
            now: now
        )
    }

    // MARK: Timer

    /// Starts the one-shot timer. Wake goes through `handleWake()`.
    public func start() {
        scheduleTimer()
    }

    public func stop() {
        timerTask?.cancel()
        timerTask = nil
        armTask?.cancel()
        armTask = nil
        isArmed = false
        isFiring = false
    }

    private func scheduleTimer() {
        timerTask?.cancel()
        let now = clock.now
        let delay = MorningGreetingPolicy.nextDelay(now: now, greetedToday: greetedToday(now: now), calendar: calendar)
        let clock = clock
        timerTask = Task { [weak self] in
            do {
                try await clock.sleep(seconds: delay)
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.timerTask = nil
            self.evaluateTrigger()
            self.scheduleTimer()
        }
    }

    public func handleWake() {
        evaluateTrigger()
    }

    // MARK: Trigger and fire

    /// Returns why it stopped; nil means armed.
    @discardableResult
    public func evaluateTrigger() -> MorningGreetingPolicy.Bail? {
        let now = clock.now
        if let bail = MorningGreetingPolicy.triggerBail(triggerState(now: now), calendar: calendar) {
            events.record("greeting_trigger_bail", properties: ["reason": bail.rawValue])
            return bail
        }
        onTriggerPassed()
        arm(dayKey: SuggestionPolicy.dayKey(for: now, calendar: calendar))
        return nil
    }

    private func arm(dayKey: String) {
        isArmed = true
        let clock = clock
        armTask = Task { [weak self] in
            do {
                try await clock.sleep(seconds: ProactiveConstants.greetingArmDelay)
            } catch {
                self?.isArmed = false
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.fire(armedDayKey: dayKey)
        }
    }

    /// Returns why it stopped; nil means the bubble streamed.
    @discardableResult
    public func fire(armedDayKey: String) -> MorningGreetingPolicy.Bail? {
        isArmed = false
        armTask = nil
        let now = clock.now
        if let bail = MorningGreetingPolicy.fireBail(triggerState(now: now), armedDayKey: armedDayKey, calendar: calendar) {
            events.record("greeting_fire_bail", properties: ["reason": bail.rawValue])
            return bail
        }
        isFiring = true
        defer { isFiring = false }
        store.set(SuggestionPolicy.dayKey(for: now, calendar: calendar), forKey: ProactiveKeys.lastGreetedDay)
        store.set(now, forKey: ProactiveKeys.lastPresentedAt)
        let snapshot = appState.snapshot
        if !snapshot.voiceBubbleShowing, !snapshot.compatibilityMode {
            presenter.ensureOverlayWindows()
        }
        presenter.streamGreeting(
            text: MorningGreetingPolicy.greetingText(random: random),
            holdSeconds: ProactiveConstants.greetingBubbleHold
        )
        return nil
    }
}
