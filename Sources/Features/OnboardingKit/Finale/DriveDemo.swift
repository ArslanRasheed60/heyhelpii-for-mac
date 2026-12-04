import CoreGraphics
import Foundation

/// Scripted onboarding drive. No model is involved.
@MainActor public protocol OnboardingDriveHost: AnyObject {
    func beginTakeOverOverlay(status: String)
    func setTakeOverStatus(_ status: String)
    func endTakeOverOverlay()
    func chime(_ chime: OnboardingChime, volume: Float)
    func playSound(named name: String, volume: Float)
    /// Says the line and waits up to `limit` seconds for its first audio. It does not wait for the line to end.
    func speak(_ line: String, limit: Double) async
    /// Returns once voice has been idle for 0.25 s, 50 ms poll, or at `limit`.
    func waitForVoiceIdle(limit: Double) async
    /// The 45 s input hold. Starts only after the intro was heard out.
    func beginInputHold()
    func moveCursor(to point: CGPoint)
    func cursorPosition() -> CGPoint
    func click(at point: CGPoint)
    func typeCharacter(_ character: Character)
    /// Screen rect registered by `OnboardingDriveTarget`.
    func rect(forTarget id: String) -> CGRect?
    func event(_ event: OnboardingEvent)
}

@MainActor public final class OnboardingDriveDemo: ObservableObject {
    public enum State: Equatable, Sendable { case idle, driving, done, handedBack }

    public static let rowTexts = ["Let Helpii see what you're doing", "Ask Helpii when you're stuck", "Let Helpii do the clicking"]
    public static let rowLines = ["Let me jot down a short list for you.", "Next row: when to ask me.", "Last one: the clicking."]
    public static let tickLine = "Time to check off the first two."
    public static let endLine = "That was me on your mouse. In any app, just ask and I'll do it for you."
    public static let speechLimit = 1.6
    /// The intro is heard out up to this long before the hold.
    public static let introIdleLimit = 5.0
    /// Sleep between starting the hold and the script.
    public static let holdLeadIn = 0.3
    /// Flight to a row's check.
    public static let checkFlightDuration = 0.55
    /// Row flight durations: 0.85 s for the first row, 0.6 s after.
    public static func defaultFlightDuration(row: Int) -> Double { row == 0 ? 0.85 : 0.6 }
    public static let defaultFrameInterval = 1.0 / 60
    public static let defaultTypingInterval = 0.04

    public static func introLine(firstName: String?) -> String {
        if let firstName, !firstName.isEmpty { return "Okay \(firstName), the mouse is mine for a moment. Just watch." }
        return "Okay, the mouse is mine for a moment. Just watch."
    }

    public static func ease(_ t: Double) -> Double {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    @Published public private(set) var state = State.idle
    @Published public private(set) var rows = ["", "", ""]
    @Published public private(set) var checks = [false, false, false]
    private var task: Task<Void, Never>?
    private var runCount = 0
    private weak var host: OnboardingDriveHost?
    private let clock: OnboardingClock
    public var onFinished: ((_ escaped: Bool) -> Void)?

    public init(host: OnboardingDriveHost, clock: OnboardingClock = SystemOnboardingClock()) {
        self.host = host
        self.clock = clock
    }

    public func start(firstName: String?) {
        guard state != .driving, let host else { return }
        rows = ["", "", ""]
        checks = [false, false, false]
        state = .driving
        host.event(.init("onboarding_drive_started", ["is_repeat": String(runCount > 0)]))
        runCount += 1
        task = Task { [weak self] in await self?.run(firstName: firstName) }
    }

    /// Runs the script to completion; exposed so tests can await it.
    public func waitUntilFinished() async { await task?.value }

    private func run(firstName: String?) async {
        guard let host else { return }
        do {
            host.beginTakeOverOverlay(status: "Getting started")
            host.chime(.agentLaunch, volume: 0.5)
            await say(Self.introLine(firstName: firstName), status: "Taking over your mouse", host: host)
            await host.waitForVoiceIdle(limit: Self.introIdleLimit)
            try Task.checkCancellation()
            host.beginInputHold()
            try await clock.sleep(seconds: Self.holdLeadIn)
            for row in 0..<Self.rowTexts.count {
                try Task.checkCancellation()
                await say(Self.rowLines[row], status: nil, host: host)
                try await fly(toTarget: "row\(row).field", duration: Self.defaultFlightDuration(row: row), host: host)
                try await clock.sleep(seconds: 0.18)
                if let rect = host.rect(forTarget: "row\(row).field") { host.click(at: CGPoint(x: rect.midX, y: rect.midY)) }
                for character in Self.rowTexts[row] {
                    try await clock.sleep(seconds: Self.defaultTypingInterval)
                    try Task.checkCancellation()
                    host.typeCharacter(character)
                    rows[row].append(character)
                }
                try await clock.sleep(seconds: 0.35)
            }
            await say(Self.tickLine, status: nil, host: host)
            for row in 0..<2 {
                try await fly(toTarget: "row\(row).check", duration: Self.checkFlightDuration, host: host)
                try await clock.sleep(seconds: 0.2)
                if let rect = host.rect(forTarget: "row\(row).check") { host.click(at: CGPoint(x: rect.midX, y: rect.midY)) }
                checks[row] = true
                host.playSound(named: "copy-tick", volume: 0.22)
                try await clock.sleep(seconds: 0.4)
            }
            host.chime(.agentDone, volume: 0.55)
            host.setTakeOverStatus("Done")
            try await clock.sleep(seconds: 0.6)
            try Task.checkCancellation()
            state = .done
            host.endTakeOverOverlay()
            host.event(.init("onboarding_drive_completed"))
            await host.speak(Self.endLine, limit: Self.speechLimit)
            onFinished?(false)
        } catch {
            // Cancelled by Escape or by leaving the step; those paths did the teardown.
        }
    }

    /// The status shows the given text, else the line, then the line is said. Row lines pass no status.
    private func say(_ line: String, status: String?, host: OnboardingDriveHost) async {
        host.setTakeOverStatus(status ?? line)
        await host.speak(line, limit: Self.speechLimit)
    }

    private func fly(toTarget id: String, duration: Double, host: OnboardingDriveHost) async throws {
        guard let rect = host.rect(forTarget: id) else { return }
        let target = CGPoint(x: rect.midX, y: rect.midY)
        let start = host.cursorPosition()
        let frames = max(1, Int(duration / Self.defaultFrameInterval))
        for frame in 1...frames {
            let e = Self.ease(Double(frame) / Double(frames))
            host.moveCursor(to: CGPoint(x: start.x + (target.x - start.x) * e, y: start.y + (target.y - start.y) * e))
            try await clock.sleep(seconds: Self.defaultFrameInterval)
        }
    }

    public func escape() {
        guard state == .driving, let host else { return }
        task?.cancel()
        state = .handedBack
        host.chime(.agentClose, volume: 0.5)
        host.endTakeOverOverlay()
        host.event(.init("onboarding_drive_escaped"))
        onFinished?(true)
    }

    /// Leaving the step.
    public func cancelForLeavingStep() {
        guard state == .driving, let host else { return }
        task?.cancel()
        state = .idle
        host.endTakeOverOverlay()
        host.event(.init("onboarding_drive_cancelled"))
    }
}
