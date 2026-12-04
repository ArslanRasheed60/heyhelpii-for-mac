import Foundation

public protocol IdleTimeProviding: Sendable {
    func secondsSinceLastPointerEvents() -> [Double]
}

public enum IdleSeconds {
    /// Minimum over pointer event types and, when set, the shortcut monitor's keyboard activity age.
    public static func compute(pointerAges: [Double], keyboardAge: Double?) -> Double {
        (pointerAges + (keyboardAge.map { [$0] } ?? [])).min() ?? .greatestFiniteMagnitude
    }
}

public struct QuietContextEnvironment {
    public var ownMicrophoneUse: @MainActor () -> OwnMicrophoneUse
    public var faceTimePIDs: @MainActor () -> Set<Int32>
    /// Age of `lastObservedKeyboardActivityTime`, supplied by the shortcut monitor.
    public var keyboardActivityAge: @MainActor () -> Double?
    /// Presentation resolver recompute.
    public var onQuietEnded: @MainActor () -> Void
    /// The reason changed to a non-nil one, for consumers that hold the flag.
    public var onQuietBegan: @MainActor () -> Void

    public init(ownMicrophoneUse: @escaping @MainActor () -> OwnMicrophoneUse,
                faceTimePIDs: @escaping @MainActor () -> Set<Int32>,
                keyboardActivityAge: @escaping @MainActor () -> Double?,
                onQuietEnded: @escaping @MainActor () -> Void,
                onQuietBegan: @escaping @MainActor () -> Void = {}) {
        self.ownMicrophoneUse = ownMicrophoneUse
        self.faceTimePIDs = faceTimePIDs
        self.keyboardActivityAge = keyboardActivityAge
        self.onQuietEnded = onQuietEnded
        self.onQuietBegan = onQuietBegan
    }
}

@MainActor
public final class QuietContextMonitor {
    public static let periodSeconds = 20.0
    public static let idleSkipSeconds = 120.0

    public private(set) var lastObservedCallPresenceReason: CallPresenceReason?
    public private(set) var lastObservedFocusModeReason: FocusModeReason?
    public private(set) var lastObservedQuietContextReason: QuietContextReason?
    var task: Task<Void, Never>?

    private let call: CallPresenceDetector
    private let focus: FocusModeDetector
    private let idle: IdleTimeProviding
    private let clock: SystemClock
    private let environment: QuietContextEnvironment
    private let log: ContextLog

    public init(call: CallPresenceDetector, focus: FocusModeDetector, idle: IdleTimeProviding, clock: SystemClock,
                environment: QuietContextEnvironment, log: @escaping ContextLog = SystemContextLog.none) {
        self.call = call
        self.focus = focus
        self.idle = idle
        self.clock = clock
        self.environment = environment
        self.log = log
    }

    public var isQuiet: Bool { lastObservedQuietContextReason != nil }

    /// First evaluation runs at once. While idle over 120 s the stored reason stays as it was.
    public func start() {
        task?.cancel()
        task = Task { @MainActor [weak self, clock] in
            while !Task.isCancelled {
                guard let self else { return }
                let idleSeconds = IdleSeconds.compute(pointerAges: self.idle.secondsSinceLastPointerEvents(),
                                                      keyboardAge: self.environment.keyboardActivityAge())
                if idleSeconds <= Self.idleSkipSeconds { _ = await self.evaluate() }
                try? await clock.sleep(seconds: Self.periodSeconds)
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
        lastObservedQuietContextReason = nil
    }

    /// Delivery paths await this just before deciding. Both detectors always run.
    @discardableResult
    public func evaluate() async -> QuietContextReason? {
        let ignoreMicrophone = environment.ownMicrophoneUse().ignoresMicrophone
        let pids = environment.faceTimePIDs()
        let call = self.call, focus = self.focus, now = clock.now(), log = self.log
        let callReason = await Task.detached(priority: .utility) {
            call.detect(ignoreMicrophone: ignoreMicrophone, faceTimePIDs: pids)
        }.value
        if let callReason { log("CallPresence", "User looks busy on a call: \(callReason.rawValue)") }
        let focusReason = await Task.detached(priority: .utility) { focus.resolve(at: now) }.value
        if let focusReason { log("FocusMode", "User has a Focus on: \(focusReason)") }
        lastObservedCallPresenceReason = callReason
        lastObservedFocusModeReason = focusReason

        let reason = QuietRules.reason(call: callReason, focus: focusReason)
        if reason != lastObservedQuietContextReason {
            log("QuietContext", "Quiet context: \(reason?.logValue ?? "none")")
            lastObservedQuietContextReason = reason
            if reason == nil { environment.onQuietEnded() } else { environment.onQuietBegan() }
        }
        return reason
    }
}
