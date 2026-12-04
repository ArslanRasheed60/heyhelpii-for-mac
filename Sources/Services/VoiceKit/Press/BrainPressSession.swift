import Foundation

/// The numbers and decisions at press end.
public enum PressEndPolicy {
    public static let tailSeconds = 0.150
    public static let muteSettleSeconds = 0.030
    public static let deadAirHoldSeconds = 1.5
    public static let deadAirHoldSecondsBluetooth = 3.0
    public static let deadAirPressesBeforeFailover = 2
    public static let silenceHoldSeconds = 1.0
    public static let silenceLevel = 0.003
    public static let pressAudioByteCap = 5_760_000  // 120 s at 24 kHz PCM16

    public enum DeadAirAction: Sendable, Equatable {
        case none
        case troubleNotice
        case failover
    }

    public struct DeadAirDecision: Sendable, Equatable {
        public var count: Int
        public var action: DeadAirAction
        public var isDeadAir: Bool
    }

    public static func deadAir(
        heldSeconds: TimeInterval, deliveredBuffers: Int, isBluetooth: Bool, previousCount: Int
    ) -> DeadAirDecision {
        guard deliveredBuffers == 0 else {
            return DeadAirDecision(count: 0, action: .none, isDeadAir: false)
        }
        let threshold = isBluetooth ? deadAirHoldSecondsBluetooth : deadAirHoldSeconds
        guard heldSeconds > threshold else {
            return DeadAirDecision(count: previousCount, action: .none, isDeadAir: false)
        }
        let count = previousCount + 1
        return DeadAirDecision(
            count: count, action: count < deadAirPressesBeforeFailover ? .troubleNotice : .failover, isDeadAir: true)
    }

    /// Transcript empty, ears fine, no trouble shown, held at least 1 s, some audio, and all of it under 0.003.
    public static func isSilentPress(
        transcript: String, earsFailed: Bool, troubleShown: Bool, heldSeconds: TimeInterval, pressAudio: Data
    ) -> Bool {
        guard transcript.isEmpty, !earsFailed, !troubleShown, heldSeconds >= silenceHoldSeconds, !pressAudio.isEmpty,
            let level = VoiceAudioMath.level(pcm16: pressAudio)
        else { return false }
        return level < silenceLevel
    }

    public static func deadAirLog(heldSeconds: TimeInterval) -> String {
        String(format: "%.1f s hold, no audio from the mic", heldSeconds)
    }

    public static func silenceLog(heldSeconds: TimeInterval) -> String {
        String(format: "%.1f s hold, the mic sent nothing but silence", heldSeconds)
    }
}

public struct PressOutcome: Sendable, Equatable {
    /// Trimmed. `nil` or empty means nothing was heard.
    public var transcript: String?
    public var earsFailed: Bool
    public var heldSeconds: TimeInterval
    public var showedMicrophoneTrouble: Bool
    public var heardAudioSeconds: TimeInterval?

    public init(
        transcript: String?, earsFailed: Bool, heldSeconds: TimeInterval, showedMicrophoneTrouble: Bool = false,
        heardAudioSeconds: TimeInterval? = nil
    ) {
        self.transcript = transcript
        self.earsFailed = earsFailed
        self.heldSeconds = heldSeconds
        self.showedMicrophoneTrouble = showedMicrophoneTrouble
        self.heardAudioSeconds = heardAudioSeconds
    }
}

/// The voice part of `OneBrainVoice`: one press from microphone start to the words that came out. It owns the press
/// audio, the level, dead air, the tail, silence detection and the Bluetooth hold.
@MainActor
public final class BrainPressSession {
    private let microphone: MicrophoneCapture
    private let makeEars: @MainActor (EarsRequest) -> any SpeechEars
    private let fallback: (any EarsFallback)?
    private let clock: any VoiceClock
    private let sleeper: any VoiceSleeper
    private let scheduler: any VoiceScheduler
    private let telemetry: VoiceTelemetry
    private let preferences: VoicePreferences
    private let availableDevices: @MainActor () -> [MicrophoneDevice]
    private let hop: VoiceMainHop

    private var pressMicrophoneEars: (any SpeechEars)?
    /// `ears.start` threw: this press has no transcriber, so its end is an ears failure at once.
    private var pressEarsStartFailed = false
    /// Between the stop and the 30 ms settle: late chunks still reach the ears and the press audio, not the meter.
    private var isSettlingTail = false
    private var finishingEars: (any SpeechEars)?
    private var currentRequest = EarsRequest()
    private var strayConfirmation = StrayPressConfirmation()
    /// An account refusal from the hosted ears sends presses to the fallback for 10 minutes.
    public var accountFallback = ListenerAccountFallback.shared
    /// The Mac's own languages, which the stray-word filter allows.
    public var systemLanguages: () -> [String] = { SystemLanguages.shared.current() }
    private var listeningStartedAt: TimeInterval?
    private var levelModel = VoiceLevelModel()
    private var failover = MicrophoneFailoverState()
    private var hold: BluetoothHold?
    private var holdPoll: (any VoiceCancellable)?

    public private(set) var earsPressID = 0
    public private(set) var pressAudio = Data()
    public private(set) var deliveredBufferCount = 0
    public private(set) var pressWasRefused = false
    public private(set) var microphoneDidStart = false
    public private(set) var consecutiveDeadAirPressCount = 0
    public private(set) var lastPressEarsFailed = false
    public private(set) var lastPressHeldSeconds: TimeInterval = 0
    public private(set) var lastPressShowedMicrophoneTrouble = false
    public private(set) var hasReportedIrrecoverableMicrophone = false
    public private(set) var heardAudioSecondsForNextTurn: TimeInterval?
    public private(set) var warmEars = WarmEarsState()

    public var currentLevel: Double { levelModel.level }

    /// Each chunk's decayed level, and 0 at press end.
    public var onLevel: ((Double) -> Void)?
    public var onPartialTranscript: ((String) -> Void)?
    public var onNotice: ((MicrophoneTroubleNotice) -> Void)?
    /// `(replyStarted, audioIsPlaying)` for the Bluetooth hold.
    public var replyStatus: () -> (replyStarted: Bool, audioIsPlaying: Bool) = { (false, false) }
    public var onMicrophoneRunning: (() -> Void)?

    public init(
        microphone: MicrophoneCapture,
        makeEars: @escaping @MainActor (EarsRequest) -> any SpeechEars,
        fallback: (any EarsFallback)? = nil,
        availableDevices: @escaping @MainActor () -> [MicrophoneDevice],
        clock: any VoiceClock = SystemVoiceClock(),
        sleeper: any VoiceSleeper = TaskVoiceSleeper(),
        scheduler: any VoiceScheduler,
        preferences: VoicePreferences = VoicePreferences(),
        telemetry: VoiceTelemetry = .system,
        hop: @escaping VoiceMainHop = voiceMainQueueHop
    ) {
        self.microphone = microphone
        self.makeEars = makeEars
        self.fallback = fallback
        self.availableDevices = availableDevices
        self.clock = clock
        self.sleeper = sleeper
        self.scheduler = scheduler
        self.preferences = preferences
        self.telemetry = telemetry
        self.hop = hop

        microphone.onChunk = { [weak self] chunk in
            hop { [weak self] in self?.microphoneChunk(chunk) }
        }
        microphone.onRebuildLadderExhausted = { [weak self] _ in
            hop { [weak self] in self?.performFailover() }
        }
    }

    // MARK: Press start

    /// `false` when the microphone would not start. The release then idles.
    @discardableResult
    public func begin(_ request: EarsRequest) -> Bool {
        pressWasRefused = false
        deliveredBufferCount = 0
        heardAudioSecondsForNextTurn = nil
        preferences.noteEarsUsed(at: Date())
        currentRequest = request
        if warmEars.canReuse(for: request, now: clock.now()) {
            telemetry.log("ears: on the warm socket")
        }
        closeHold(.newPress)
        earsPressID += 1
        pressAudio = Data()
        levelModel.reset()
        listeningStartedAt = clock.now()
        pressEarsStartFailed = false
        isSettlingTail = false

        let ears = makeEars(request)
        ears.onPartial = { [weak self] text in self?.onPartialTranscript?(text) }
        do {
            try ears.start()
        } catch {
            pressEarsStartFailed = true
            telemetry.log("ears could not start: \(error)")
        }
        pressMicrophoneEars = ears
        do {
            if microphone.isRunning { microphone.stop() }
            try microphone.start()
            microphoneDidStart = true
            onMicrophoneRunning?()
        } catch {
            microphoneDidStart = false
            telemetry.log("microphone could not start: \(error)")
        }
        return microphoneDidStart
    }

    public func refuse() {
        pressWasRefused = true
    }

    func microphoneChunk(_ chunk: Data) {
        guard pressMicrophoneEars != nil else { return }
        pressMicrophoneEars?.append(pcm16: chunk)
        if pressAudio.count < PressEndPolicy.pressAudioByteCap {
            pressAudio.append(chunk)
        }
        deliveredBufferCount += 1
        if !isSettlingTail, let level = VoiceAudioMath.level(pcm16: chunk) {
            levelModel.update(level)
            onLevel?(levelModel.level)
        }
    }

    // MARK: Press end

    /// Runs the whole end: dead air, tail, stop or hold, the wait for words, the fallback and the silence check.
    public func end() async -> PressOutcome {
        let pressID = earsPressID
        let heldSeconds = clock.now() - (listeningStartedAt ?? clock.now())
        lastPressHeldSeconds = heldSeconds
        lastPressShowedMicrophoneTrouble = false
        lastPressEarsFailed = false
        let ears = pressMicrophoneEars
        ears?.onPartial = nil

        let isBluetooth = microphone.isCapturingFromBluetoothDevice
        let deadAir = PressEndPolicy.deadAir(
            heldSeconds: heldSeconds, deliveredBuffers: deliveredBufferCount, isBluetooth: isBluetooth,
            previousCount: consecutiveDeadAirPressCount)
        consecutiveDeadAirPressCount = deadAir.count
        if deadAir.isDeadAir {
            telemetry.log(PressEndPolicy.deadAirLog(heldSeconds: heldSeconds))
            lastPressShowedMicrophoneTrouble = true
        }
        switch deadAir.action {
        case .none: break
        case .troubleNotice: onNotice?(.notSendingAudio(device: microphone.device?.name))
        case .failover: performFailover()
        }

        await sleeper.sleep(seconds: PressEndPolicy.tailSeconds)
        guard earsPressID == pressID else {
            ears?.cancel()
            return PressOutcome(
                transcript: nil, earsFailed: false, heldSeconds: heldSeconds,
                showedMicrophoneTrouble: lastPressShowedMicrophoneTrouble)
        }
        // The stop flushes the tail chunk through a main-queue hop, so the ears stay attached for the 30 ms settle.
        isSettlingTail = true
        stopOrHoldMicrophone(isBluetooth: isBluetooth)
        levelModel.reset()
        onLevel?(0)
        await sleeper.sleep(seconds: PressEndPolicy.muteSettleSeconds)
        if earsPressID == pressID {
            pressMicrophoneEars = nil
            isSettlingTail = false
        }

        let result: EarsResult
        if pressEarsStartFailed {
            ears?.cancel()
            result = EarsResult(transcript: "", failed: true)
        } else {
            result = await ears?.finish() ?? EarsResult(transcript: "", failed: true)
        }
        lastPressEarsFailed = result.failed
        if result.failed, accountFallback.noteFailure(message: result.message) {
            telemetry.log(ListenerAccountFallback.logLine(service: "Deepgram"))
        }
        var transcript = result.transcript.trimmingCharacters(in: .whitespacesAndNewlines)

        if transcript.isEmpty, result.failed, !pressAudio.isEmpty, let fallback {
            let wav = VoiceWAV.file(pcm16: pressAudio)
            if let heard = try? await fallback.transcribe(wav: wav, language: currentRequest.language) {
                transcript = heard.trimmingCharacters(in: .whitespacesAndNewlines)
                if !transcript.isEmpty {
                    telemetry.log("speech recognition failed; the backup listener heard the press")
                }
            }
        }
        // A whole press dropped twice in three minutes in the same script is believed.
        let heard = preferences.heardScripts
        if !transcript.isEmpty, heard.hasLearned {
            let allowed = EarsLanguage.allowedScripts(
                languages: currentRequest.languages + preferences.fixedDictationLanguages, history: heard.load(), systemLanguages: systemLanguages())
            let judged = strayConfirmation.judge(transcript, allowed: allowed, now: Date())
            if let learn = judged.learn { heard.record(learn) }
            if let dropped = judged.dropped { telemetry.log(EarsLanguage.logLine(dropped)) }
            transcript = judged.text
        }
        // The scripts of what was kept are remembered.
        if !transcript.isEmpty { heard.record(text: transcript) }
        if !transcript.isEmpty {
            heardAudioSecondsForNextTurn = VoiceAudioMath.lineAudioSeconds(bytes: pressAudio.count)
        }

        if PressEndPolicy.isSilentPress(
            transcript: transcript, earsFailed: result.failed, troubleShown: lastPressShowedMicrophoneTrouble,
            heldSeconds: heldSeconds, pressAudio: pressAudio)
        {
            telemetry.log(PressEndPolicy.silenceLog(heldSeconds: heldSeconds))
            lastPressShowedMicrophoneTrouble = true
            onNotice?(.notSendingAudio(device: microphone.device?.name))
        }

        if !transcript.isEmpty && !result.failed {
            warmEars.rewarm(for: currentRequest, now: clock.now())
        }
        return PressOutcome(
            transcript: transcript.isEmpty ? nil : transcript, earsFailed: result.failed, heldSeconds: heldSeconds,
            showedMicrophoneTrouble: lastPressShowedMicrophoneTrouble, heardAudioSeconds: heardAudioSecondsForNextTurn)
    }

    /// A short tap or Escape: nothing is sent and nothing lingers.
    public func cancel() {
        earsPressID += 1
        isSettlingTail = false
        pressMicrophoneEars?.cancel()
        pressMicrophoneEars = nil
        pressAudio = Data()
        levelModel.reset()
        onLevel?(0)
        closeHold(.newCaptureStarting)
        if microphone.isRunning { microphone.stop() }
    }

    /// The Mac woke: the warm state is stale.
    public func systemDidWake() {
        warmEars.invalidate()
    }

    /// The user picked another microphone.
    public func microphoneSelectionChanged() {
        if failover.pinnedDeviceID != nil {
            telemetry.log(MicrophoneSelection.droppedFailoverPinLog)
            microphone.pin(deviceID: nil)
        }
        failover.selectionChanged()
        hasReportedIrrecoverableMicrophone = false
    }

    // MARK: Failover and hold

    func performFailover() {
        let failing = microphone.device
        switch failover.decide(failingDevice: failing, devices: availableDevices()) {
        case .pinBuiltIn(let deviceID, let notice):
            telemetry.event(VoiceAnalyticsEvent.micCaptureFailoverToBuiltIn, ["device": failing?.name ?? ""])
            microphone.pin(deviceID: deviceID)
            onNotice?(notice)
        case .irrecoverable(let notice):
            hasReportedIrrecoverableMicrophone = true
            telemetry.event(VoiceAnalyticsEvent.micCaptureIrrecoverable, ["device": failing?.name ?? ""])
            onNotice?(notice)
        case .alreadyReported:
            break
        }
    }

    private func stopOrHoldMicrophone(isBluetooth: Bool) {
        guard isBluetooth, microphone.isRunning else {
            if microphone.isRunning { microphone.stop() }
            return
        }
        microphone.muteDeliveriesHoldingSession()
        hold = BluetoothHold(startedAt: clock.now())
        scheduleHoldPoll()
    }

    private func scheduleHoldPoll() {
        holdPoll = scheduler.after(BluetoothHold.pollSeconds) { [weak self] in
            guard let self, self.hold != nil else { return }
            let status = self.replyStatus()
            if let reason = self.hold?.poll(
                now: self.clock.now(), replyStarted: status.replyStarted, audioIsPlaying: status.audioIsPlaying)
            {
                self.closeHold(reason)
            } else {
                self.scheduleHoldPoll()
            }
        }
    }

    private func closeHold(_ reason: BluetoothHold.CloseReason) {
        guard hold != nil else { return }
        holdPoll?.cancel()
        holdPoll = nil
        hold = nil
        telemetry.log("closing held Bluetooth capture: \(reason.logText(lane: .brain))")
        if microphone.isRunning { microphone.stop() }
    }

    public var isHoldingBluetoothCapture: Bool { hold != nil }
}
