import Foundation

/// What a cut line reached, for trimming saved assistant text. There is no `conversation.item.truncate` to send:
/// nothing remote holds this answer.
public struct MouthTruncation: Sendable, Equatable {
    public var audioEndMilliseconds: Int
    public var receivedMilliseconds: Int
    public var text: String
    public var lessonLine: Int?

    public init(audioEndMilliseconds: Int, receivedMilliseconds: Int, text: String, lessonLine: Int? = nil) {
        self.audioEndMilliseconds = audioEndMilliseconds
        self.receivedMilliseconds = receivedMilliseconds
        self.text = text
        self.lessonLine = lessonLine
    }

    /// The part of the line that was heard, by the share of audio played, cut at a word.
    public var heardText: String {
        guard receivedMilliseconds > 0 else { return text }
        let share = min(1, max(0, Double(audioEndMilliseconds) / Double(receivedMilliseconds)))
        let keep = Int((Double(text.count) * share).rounded(.down))
        let prefix = String(text.prefix(keep))
        if keep >= text.count { return text }
        guard let lastSpace = prefix.lastIndex(where: \.isWhitespace) else { return "" }
        return String(prefix[..<lastSpace])
    }
}

/// The mouth half of `RealtimeVoiceClient`: one response per line, with the router's bookkeeping, over a local
/// synthesizer and a playback sink instead of a socket. Cloud voices and the Worker are recorded as an external
/// difference.
@MainActor
public final class VoiceMouth {
    public static let lineGapSeconds = 0.35
    public static let queuedLineFallbackSeconds = 12.0
    public static let writeFallbackSeconds: TimeInterval = 600
    /// How many it keeps was not resolved.
    public static let retainedCompletedResponses = 64

    public struct Callbacks {
        public var responseDidStart: (() -> Void)?
        public var responseAudioDidStart: (() -> Void)?
        public var responseAudioPlaybackDidBegin: (() -> Void)?
        /// Asked on a line's first audio. `false` cancels it.
        public var responseAudioWillStart: (() -> Bool)?
        public var responseDidFinish: (() -> Void)?
        public var shouldSuppressResponseAudioForSilentSpeaker: (() -> Bool)?
        public var responseAudioWasSuppressedForSilentSpeaker: (() -> Void)?
        public var responseCancellationScopeID: (() -> Int?)?
        /// Lesson capture, keyed by `helpii_lesson_line`. It runs even when the speaker is silent.
        public var onLessonNarrationAudio: ((Int, Data) -> Void)?
        public var assistantTranscriptPlaybackProgress: ((_ location: Int, _ length: Int) -> Void)?
        public init() {}
    }

    private struct LinePayload {
        var text: String
        var lessonLine: Int?
        var scope: Int?
        var prepared: PreparedSpeech?
    }

    private struct ActiveResponse {
        var payload: LinePayload
        var firstAudioEnqueuedAt: TimeInterval?
        var playedBaseline: Int64
        weak var sink: (any VoiceAudioSink)?
        var chunkCount = 0
        var byteCount = 0
        var measuredSeconds: Double?
        var isDone = false
        var suppressSilentSpeaker = false
        var suppressCancelled = false
        var audioDidStartFired = false
        var isExternal = false
    }

    private var sink: any VoiceAudioSink
    private let writer: any LineSynthesizer
    private let speaker: (any LineSynthesizer)?
    private let clock: any VoiceClock
    private let scheduler: any VoiceScheduler
    private let telemetry: VoiceTelemetry

    private var response: ActiveResponse?
    private var pendingLine: LinePayload?
    private var pendingFallback: (any VoiceCancellable)?
    private var cancelledScopes = Set<Int>()
    private var activeSynthesizer: (any LineSynthesizer)?
    private var writeUnavailableUntil: TimeInterval?
    private var pendingSpeedUpdate: Double?
    private var transcriptAwaitingFirstAudio: [(location: Int, length: Int)] = []
    private var playbackRate: Double

    public var callbacks = Callbacks()
    public var voiceIdentifier: String? {
        didSet { if !isResponseInFlight, oldValue != voiceIdentifier { applyRate(localRate) } }
    }
    /// Whether a voice is generated at the chosen speed by its service instead of being stretched on the Mac. Set by
    /// the app.
    public var serviceGeneratesSpeed: (String?) -> Bool = { _ in false }
    /// `RealtimeVoiceClientConfig.spokenLanguageCodes`: handed to the speaking voice with every line.
    public var spokenLanguageCodes: [String] = []
    /// How the local rate reaches the player. Injected so the mouth does not own the engine.
    public var applyPlaybackRate: ((Double) -> Void)?
    private var lastAppliedLocalRate: Double?

    private func applyRate(_ rate: Double) {
        lastAppliedLocalRate = rate
        applyPlaybackRate?(rate)
    }

    /// The app set the player's starting rate itself.
    public func notePlayerRate(_ rate: Double) { lastAppliedLocalRate = rate }

    public private(set) var isResponseInFlight = false
    public private(set) var spokenLineAwaitingResponseCreated = false
    public private(set) var completedResponseCount = 0
    public private(set) var lastCompletedResponseAudioSeconds = 0.0
    public private(set) var completedResponseAudioSecondsByNumber: [Int: Double] = [:]
    public private(set) var transcriptPlaybackGeneration = 0
    public private(set) var preparedReplayGeneration = 0
    /// `realtimeResponseAudioArrivedCount`. Never reset; a narration takes a baseline.
    public private(set) var audioArrivedCount = 0
    public private(set) var playbackBeganCount = 0
    /// Bumped by `reopen`. A changed client clears the driver's pending lengths.
    public private(set) var clientGeneration = 0
    /// `lastServerMessageReceivedAt`: any sign of life from the synthesizer.
    public private(set) var lastSynthesisEventAt: TimeInterval?

    public init(
        sink: any VoiceAudioSink,
        writer: any LineSynthesizer,
        speaker: (any LineSynthesizer)? = nil,
        clock: any VoiceClock = SystemVoiceClock(),
        scheduler: any VoiceScheduler,
        speechSpeed: Double = VoiceSpeechSpeed.defaultMultiplier,
        telemetry: VoiceTelemetry = .system
    ) {
        self.sink = sink
        self.writer = writer
        self.speaker = speaker
        self.clock = clock
        self.scheduler = scheduler
        self.playbackRate = VoicePlaybackRate.clamped(speechSpeed)
        self.telemetry = telemetry
    }

    public var hasPendingLine: Bool { pendingLine != nil }
    public var outstandingBufferCount: Int { sink.outstandingBufferCount }
    public var currentPlaybackRate: Double { playbackRate }
    /// What the Mac's player stretches by: 1 for a voice the service speeds itself, else the chosen speed.
    public var localRate: Double { serviceGeneratesSpeed(voiceIdentifier) ? 1 : playbackRate }
    public var isUsingSpeakFallback: Bool { usesSpeakFallback(now: clock.now()) }

    /// `completedResponseCount + (isResponseInFlight ? 1 : 0) + (pendingAnnouncement ? 1 : 0)`: the number a line
    /// handed now will have, minus one.
    public var responseNumberBase: Int {
        completedResponseCount + (isResponseInFlight ? 1 : 0) + (pendingLine != nil ? 1 : 0)
    }

    /// Swaps the sink, as the hands-free lane does when echo cancellation is promoted.
    public func setSink(_ newSink: any VoiceAudioSink) {
        sink = newSink
    }

    // MARK: Speaking

    public func speakVerbatim(_ text: String, lessonLine: Int? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        hand(LinePayload(text: trimmed, lessonLine: lessonLine, scope: callbacks.responseCancellationScopeID?()))
    }

    /// Plays a line rendered ahead, through the same bookkeeping as a live one.
    public func speakPrepared(_ prepared: PreparedSpeech, lessonLine: Int? = nil) {
        hand(
            LinePayload(
                text: prepared.text, lessonLine: lessonLine, scope: callbacks.responseCancellationScopeID?(),
                prepared: prepared))
    }

    private func hand(_ payload: LinePayload) {
        sink.prepare()
        if isResponseInFlight || spokenLineAwaitingResponseCreated {
            telemetry.log("narration line queued: a response is still in flight")
            pendingLine = payload
            armQueuedLineFallback()
        } else {
            spokenLineAwaitingResponseCreated = true
            send(payload)
        }
    }

    /// After 12 s the queued line goes anyway. A socket can take a second response; a local synthesizer cannot, so the
    /// stuck line is ended first.
    private func armQueuedLineFallback() {
        pendingFallback?.cancel()
        pendingFallback = scheduler.after(Self.queuedLineFallbackSeconds) { [weak self] in
            guard let self, let line = self.pendingLine else { return }
            self.pendingLine = nil
            self.pendingFallback = nil
            if self.isResponseInFlight {
                self.activeSynthesizer?.stop()
                self.finishResponse(deferDidFinish: true)
            }
            self.spokenLineAwaitingResponseCreated = true
            self.send(line)
        }
    }

    /// Drops the queued line, so a line handed early cannot talk over a stopped drawing.
    public func discardQueuedLine() {
        guard pendingLine != nil else { return }
        telemetry.log("dropping the queued announcement.response.create")
        pendingLine = nil
        pendingFallback?.cancel()
        pendingFallback = nil
    }

    // MARK: Response lifecycle

    private func send(_ payload: LinePayload) {
        spokenLineAwaitingResponseCreated = false
        transcriptPlaybackGeneration += 1
        transcriptAwaitingFirstAudio = []
        isResponseInFlight = true
        response = ActiveResponse(
            payload: payload, playedBaseline: sink.totalPlayedFrames, sink: sink)
        if let scope = payload.scope, cancelledScopes.contains(scope) {
            // `response.cancel` on a cancelled scope. It still counts, so line numbering stays true.
            response?.suppressCancelled = true
            finishResponse()
            return
        }
        sink.prepare()
        callbacks.responseDidStart?()

        if let prepared = payload.prepared {
            for chunk in prepared.chunks { handleEvent(.audio(chunk), generation: transcriptPlaybackGeneration) }
            handleEvent(.finished, generation: transcriptPlaybackGeneration)
            return
        }
        let useSpeak = usesSpeakFallback(now: clock.now())
        let synthesizer = useSpeak ? (speaker ?? writer) : writer
        response?.isExternal = useSpeak && speaker != nil
        activeSynthesizer = synthesizer
        let generation = transcriptPlaybackGeneration
        let request = LineSynthesisRequest(
            text: payload.text, voiceIdentifier: voiceIdentifier, speedMultiplier: playbackRate, languages: spokenLanguageCodes,
            serviceSpeed: serviceGeneratesSpeed(voiceIdentifier) ? playbackRate : 1)
        synthesizer.synthesize(request) { [weak self] event in
            self?.handleEvent(event, generation: generation)
        }
    }

    private func handleEvent(_ event: LineSynthesisEvent, generation: Int) {
        guard generation == transcriptPlaybackGeneration, response?.isDone == false else { return }
        lastSynthesisEventAt = clock.now()
        switch event {
        case .audio(let data):
            audioDelta(data)
        case .word(let location, let length):
            transcriptProgress(location: location, length: length)
        case .finished:
            finishResponse()
        case .failed(let message):
            lineFailed(message)
        case .externalPlaybackBegan:
            externalPlaybackBegan()
        case .finishedExternally(let seconds):
            response?.measuredSeconds = seconds
            finishResponse()
        }
    }

    private func audioDelta(_ data: Data) {
        guard var current = response else { return }
        let isFirst = current.firstAudioEnqueuedAt == nil
        if isFirst {
            current.firstAudioEnqueuedAt = clock.now()
            if callbacks.shouldSuppressResponseAudioForSilentSpeaker?() == true {
                current.suppressSilentSpeaker = true
                response = current
                callbacks.responseAudioWasSuppressedForSilentSpeaker?()
                current = response ?? current
            }
        }
        current.chunkCount += 1
        current.byteCount += data.count
        response = current
        if let line = current.payload.lessonLine {
            callbacks.onLessonNarrationAudio?(line, data)
        }
        guard !current.suppressSilentSpeaker, !current.suppressCancelled else { return }
        if isFirst {
            if callbacks.responseAudioWillStart?() == false {
                response?.suppressCancelled = true
                interrupt(reason: "response audio refused")
                return
            }
            if sink.outstandingBufferCount > 0 {
                sink.enqueue(pcm16: Data(count: VoiceAudioMath.lineGapBytes))
            }
            let scope = current.payload.scope
            sink.addTail { [weak self] in
                guard let self, self.callbacks.responseCancellationScopeID?() == scope,
                    self.response?.suppressCancelled != true
                else { return }
                self.playbackBeganCount += 1
                self.callbacks.responseAudioPlaybackDidBegin?()
            }
        }
        sink.enqueue(pcm16: data)
        drainTranscriptAwaitingFirstAudio()
        if !current.audioDidStartFired {
            response?.audioDidStartFired = true
            audioArrivedCount += 1
            callbacks.responseAudioDidStart?()
        }
    }

    /// The `speak` fallback has no buffers: the system begins by itself, and that is both arrival and playback began.
    private func externalPlaybackBegan() {
        guard var current = response, current.firstAudioEnqueuedAt == nil else { return }
        current.firstAudioEnqueuedAt = clock.now()
        response = current
        guard callbacks.shouldSuppressResponseAudioForSilentSpeaker?() != true else {
            response?.suppressSilentSpeaker = true
            activeSynthesizer?.stop()
            callbacks.responseAudioWasSuppressedForSilentSpeaker?()
            response?.measuredSeconds = 0
            finishResponse()
            return
        }
        if callbacks.responseAudioWillStart?() == false {
            response?.suppressCancelled = true
            interrupt(reason: "response audio refused")
            return
        }
        response?.audioDidStartFired = true
        audioArrivedCount += 1
        callbacks.responseAudioDidStart?()
        playbackBeganCount += 1
        callbacks.responseAudioPlaybackDidBegin?()
    }

    private func transcriptProgress(location: Int, length: Int) {
        guard let current = response, !current.suppressCancelled else { return }
        guard current.audioDidStartFired else {
            transcriptAwaitingFirstAudio.append((location, length))
            return
        }
        if current.isExternal {
            callbacks.assistantTranscriptPlaybackProgress?(location, length)
        } else {
            let generation = transcriptPlaybackGeneration
            sink.addTail { [weak self] in
                guard let self, self.transcriptPlaybackGeneration == generation,
                    self.response?.suppressCancelled != true
                else { return }
                self.callbacks.assistantTranscriptPlaybackProgress?(location, length)
            }
        }
    }

    private func drainTranscriptAwaitingFirstAudio() {
        guard !transcriptAwaitingFirstAudio.isEmpty else { return }
        let waiting = transcriptAwaitingFirstAudio
        transcriptAwaitingFirstAudio = []
        let generation = transcriptPlaybackGeneration
        sink.addTail { [weak self] in
            guard let self, self.transcriptPlaybackGeneration == generation else { return }
            for item in waiting { self.callbacks.assistantTranscriptPlaybackProgress?(item.location, item.length) }
        }
    }

    /// No audio yet: 0.3 s of silence so the turn can finish, and the next lines use `speak` for 10 minutes. After
    /// first audio: only a note that it was cut off.
    private func lineFailed(_ message: String) {
        guard let current = response else { return }
        if current.byteCount == 0 {
            telemetry.log("system voice line failed (\(message)) — the next lines use the speak fallback")
            telemetry.event(VoiceAnalyticsEvent.mouthLineFailed, ["reason": message])
            writeUnavailableUntil = clock.now() + Self.writeFallbackSeconds
            audioDelta(VoiceAudioMath.silence(seconds: VoiceAudioMath.failedLineSilenceSeconds))
        } else {
            telemetry.log("system voice line cut off (\(message))")
            telemetry.event(VoiceAnalyticsEvent.mouthLineCutOff, ["reason": message])
        }
        finishResponse()
    }

    private func usesSpeakFallback(now: TimeInterval) -> Bool {
        guard let until = writeUnavailableUntil else { return false }
        return now < until
    }

    private func finishResponse(deferDidFinish: Bool = false) {
        guard var current = response, !current.isDone else { return }
        current.isDone = true
        response = current
        isResponseInFlight = false
        spokenLineAwaitingResponseCreated = false

        let seconds =
            current.measuredSeconds
            ?? VoiceAudioMath.lineAudioSeconds(bytes: current.byteCount, localRate: localRate)
        // Computed first: a speed change queued during this line must not change the length of the audio it already played.
        applyPendingSpeedUpdate()
        // A voice changed during the line takes its own kind of speed from here.
        if lastAppliedLocalRate != localRate { applyRate(localRate) }
        completedResponseCount += 1
        completedResponseAudioSecondsByNumber[completedResponseCount] = seconds
        lastCompletedResponseAudioSeconds = seconds
        completedResponseAudioSecondsByNumber = completedResponseAudioSecondsByNumber.filter {
            $0.key > completedResponseCount - Self.retainedCompletedResponses
        }

        if let line = pendingLine {
            pendingFallback?.cancel()
            pendingFallback = nil
            pendingLine = nil
            spokenLineAwaitingResponseCreated = true
            send(line)
        }

        guard !deferDidFinish else { return }
        let outstanding = sink.outstandingBufferCount
        if outstanding > 0 {
            telemetry.log("\(outstanding) buffer(s) still scheduled — deferring responseDidFinish until player drains")
            sink.setDrain { [weak self] in
                guard let self else { return }
                guard !self.isResponseInFlight else {
                    self.telemetry.log("player drained but a fresh response is now in flight — skipping")
                    return
                }
                self.callbacks.responseDidFinish?()
            }
        } else {
            callbacks.responseDidFinish?()
        }
    }

    // MARK: Interrupt

    /// Returns where the current line stopped, when it can be known.
    @discardableResult
    public func interrupt(reason: String = "manual interrupt") -> MouthTruncation? {
        transcriptPlaybackGeneration += 1
        preparedReplayGeneration += 1
        if let scope = callbacks.responseCancellationScopeID?() {
            if pendingLine?.scope == scope { discardQueuedLine() }
            cancelledScopes.insert(scope)
        }
        response?.suppressCancelled = true
        let truncation = truncate(reason: reason)
        if isResponseInFlight {
            activeSynthesizer?.stop()
            finishResponse(deferDidFinish: true)
        }
        sink.stop()
        return truncation
    }

    /// A new turn's scope is live again. The press machine moves the scope forward on each turn.
    public func forgetCancelledScopes() {
        cancelledScopes = []
    }

    /// `playedMs = max(0, totalPlayed − baseline) × 1000 / 24000`; only when `0 < played < received`.
    private func truncate(reason: String) -> MouthTruncation? {
        guard let current = response, current.firstAudioEnqueuedAt != nil else { return nil }
        guard let lineSink = current.sink, lineSink === sink else {
            telemetry.log("truncate (\(reason)): the sink changed mid-response, skipping")
            return nil
        }
        let played = sink.totalPlayedFrames - current.playedBaseline
        guard
            let end = VoiceAudioMath.truncationEndMilliseconds(playedFrames: played, receivedBytes: current.byteCount)
        else { return nil }
        response?.firstAudioEnqueuedAt = nil
        return MouthTruncation(
            audioEndMilliseconds: end, receivedMilliseconds: VoiceAudioMath.receivedMilliseconds(bytes: current.byteCount),
            text: current.payload.text, lessonLine: current.payload.lessonLine)
    }

    // MARK: Silence-safe stop and reopen

    /// Closes and reopens the "session": the synthesizers are told to stop and the client generation moves, which is
    /// what the driver's "client changed" means.
    public func reopen() {
        activeSynthesizer?.stop()
        if isResponseInFlight {
            response?.isDone = true
            isResponseInFlight = false
        }
        spokenLineAwaitingResponseCreated = false
        pendingLine = nil
        pendingFallback?.cancel()
        pendingFallback = nil
        transcriptPlaybackGeneration += 1
        clientGeneration += 1
    }

    // MARK: Speed

    /// Queued during a line, so that line's length stays true.
    public func setSpeechSpeed(_ multiplier: Double) {
        let clamped = VoicePlaybackRate.clamped(multiplier)
        if isResponseInFlight {
            pendingSpeedUpdate = clamped
        } else {
            playbackRate = clamped
            applyRate(localRate)
        }
    }

    private func applyPendingSpeedUpdate() {
        guard let update = pendingSpeedUpdate else { return }
        pendingSpeedUpdate = nil
        playbackRate = update
        applyRate(localRate)
    }
}
