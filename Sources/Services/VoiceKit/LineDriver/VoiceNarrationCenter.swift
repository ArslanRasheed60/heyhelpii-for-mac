import Foundation

/// The app's side of a narration: the stream, the canvas and the surfaces.
@MainActor
public protocol VoiceNarrationHost: AnyObject {
    /// Stream, canvas and turn facts. The center fills in the voice fields.
    func narrationSnapshot() -> VoiceLineSnapshot
    /// Forward to the drawing session. A stale canvas ignores `line`.
    func narrationCanvasEvent(_ event: VoiceLineEvent)
    /// Everything that is not voice or canvas: notch, beats, captions, notes, thinking state.
    func narrationPerform(_ effect: VoiceLineEffect)
    func narrationFinished(_ outcome: ScreenDrawingNarrationOutcome)
}

/// What a press over a speaking answer leaves behind.
public struct VoiceInterruptRecord: Sendable, Equatable {
    /// `[App] The user interrupted this answer at this point.`, for the brain thread as a developer item.
    public var cutOffNote: String
    public var heardLines: [String]
    public var truncation: MouthTruncation?

    /// The assistant text to keep: lines heard in full, then the heard part of the line that was cut.
    public var savedAssistantText: String {
        var parts = heardLines
        if let partial = truncation?.heardText, !partial.isEmpty, truncation?.text != heardLines.last {
            parts.append(partial)
        }
        return parts.joined(separator: " ")
    }
}

@MainActor
public final class VoiceNarrationCenter {
    public let mouth: VoiceMouth
    private let scheduler: any VoiceScheduler
    private let clock: any VoiceClock
    private let telemetry: VoiceTelemetry
    private var droppedCut = DroppedLineCut()
    private var active: VoiceNarrationRunner?

    public private(set) var fillers = VoiceFillerState()
    /// `realtimeVoiceTurnGeneration`. The app moves it on every new turn.
    public var turnGeneration = 0
    public var mouthOpeningCount = 0
    /// `latestTurnHeardLines`, kept when a narration ends or is interrupted.
    public private(set) var latestTurnHeardLines: [String] = []
    public private(set) var lastOutcome: ScreenDrawingNarrationOutcome?

    /// Forwarded after the center's own handling of the mouth's callbacks.
    public var onResponseAudioDidStart: (() -> Void)?
    public var onResponseAudioPlaybackDidBegin: (() -> Void)?

    public init(
        mouth: VoiceMouth, scheduler: any VoiceScheduler, clock: any VoiceClock = SystemVoiceClock(),
        telemetry: VoiceTelemetry = .system
    ) {
        self.mouth = mouth
        self.scheduler = scheduler
        self.clock = clock
        self.telemetry = telemetry
        mouth.callbacks.responseAudioDidStart = { [weak self] in self?.onResponseAudioDidStart?() }
        mouth.callbacks.responseAudioPlaybackDidBegin = { [weak self] in self?.playbackDidBegin() }
    }

    public var isNarrating: Bool { active != nil }

    /// Starts a narration. The previous one, if any, stops polling: its turn has moved on.
    @discardableResult
    public func narrate(
        host: any VoiceNarrationHost, configuration: VoiceLineDriver.Configuration = VoiceLineDriver.Configuration()
    ) -> VoiceNarrationRunner {
        active?.cancel()
        let runner = VoiceNarrationRunner(
            center: self, host: host, scheduler: scheduler, clock: clock, telemetry: telemetry,
            driver: VoiceLineDriver(configuration: configuration, fillers: fillers))
        active = runner
        runner.start()
        return runner
    }

    /// The press path: stop the narration, interrupt the mouth, and report what was heard. `nil` when nothing was
    /// talking.
    @discardableResult
    public func interruptForPress() -> VoiceInterruptRecord? {
        let wasTalking = mouth.isResponseInFlight || mouth.outstandingBufferCount > 0 || mouth.hasPendingLine
        let heard = active?.driver.spokenLines ?? latestTurnHeardLines
        active?.cancel()
        active = nil
        guard wasTalking else { return nil }
        let truncation = mouth.interrupt()
        latestTurnHeardLines = heard
        return VoiceInterruptRecord(cutOffNote: VoiceCopy.userCutOffNote, heardLines: heard, truncation: truncation)
    }

    public func stopNarration() {
        latestTurnHeardLines = active?.driver.spokenLines ?? latestTurnHeardLines
        active?.cancel()
        active = nil
    }

    fileprivate func armDroppedLineCut() {
        mouth.discardQueuedLine()
        droppedCut.arm(generation: turnGeneration, now: clock.now())
    }

    fileprivate func runnerFinished(_ runner: VoiceNarrationRunner, outcome: ScreenDrawingNarrationOutcome) {
        fillers = runner.driver.fillers
        latestTurnHeardLines = runner.driver.spokenLines
        lastOutcome = outcome
        if active === runner { active = nil }
    }

    /// A line handed before a drawing stopped must not talk over it.
    private func playbackDidBegin() {
        if droppedCut.consume(generation: turnGeneration, now: clock.now()) {
            scheduler.nextTask { [weak self] in self?.mouth.interrupt() }
        }
        onResponseAudioPlaybackDidBegin?()
    }
}

/// Polls one narration every 40 ms on the main actor.
@MainActor
public final class VoiceNarrationRunner {
    private weak var center: VoiceNarrationCenter?
    private weak var host: (any VoiceNarrationHost)?
    private let scheduler: any VoiceScheduler
    private let clock: any VoiceClock
    private let telemetry: VoiceTelemetry
    private var nextPoll: (any VoiceCancellable)?
    private var isCancelled = false

    public private(set) var driver: VoiceLineDriver

    init(
        center: VoiceNarrationCenter, host: any VoiceNarrationHost, scheduler: any VoiceScheduler,
        clock: any VoiceClock, telemetry: VoiceTelemetry, driver: VoiceLineDriver
    ) {
        self.center = center
        self.host = host
        self.scheduler = scheduler
        self.clock = clock
        self.telemetry = telemetry
        self.driver = driver
    }

    func start() {
        poll()
    }

    public func cancel() {
        isCancelled = true
        nextPoll?.cancel()
        nextPoll = nil
    }

    private func poll() {
        guard !isCancelled, let center, let host else { return }
        var snapshot = host.narrationSnapshot()
        let mouth = center.mouth
        snapshot.clientID = mouth.clientGeneration
        snapshot.arrivedCount = mouth.audioArrivedCount
        snapshot.beganCount = mouth.playbackBeganCount
        snapshot.completedResponseCount = mouth.completedResponseCount
        snapshot.completedResponseSeconds = mouth.completedResponseAudioSecondsByNumber
        snapshot.isResponseInFlight = mouth.isResponseInFlight
        snapshot.hasPendingLine = mouth.hasPendingLine
        snapshot.mouthOpeningCount = center.mouthOpeningCount
        snapshot.outstandingBufferCount = mouth.outstandingBufferCount
        snapshot.lastVoiceActivityAt = mouth.lastSynthesisEventAt

        for effect in driver.poll(snapshot, now: clock.now()) {
            perform(effect, center: center, host: host)
        }
        guard !driver.isDone else { return }
        nextPoll = scheduler.after(VoiceLineDriver.pollSeconds) { [weak self] in self?.poll() }
    }

    private func perform(_ effect: VoiceLineEffect, center: VoiceNarrationCenter, host: any VoiceNarrationHost) {
        switch effect {
        case .speak(let text, let lessonLine):
            center.mouth.speakVerbatim(text, lessonLine: lessonLine)
        case .openSessionAndSpeak(let text):
            center.mouth.speakVerbatim(text)
        case .reopenMouth:
            center.mouth.reopen()
        case .dropHandedAheadLines:
            center.armDroppedLineCut()
        case .canvas(let event):
            host.narrationCanvasEvent(event)
        case .log(let message):
            telemetry.log(message)
        case .analytics(let name):
            telemetry.event(name, [:])
        case .finished(let outcome):
            center.runnerFinished(self, outcome: outcome)
            host.narrationFinished(outcome)
        default:
            host.narrationPerform(effect)
        }
    }
}
