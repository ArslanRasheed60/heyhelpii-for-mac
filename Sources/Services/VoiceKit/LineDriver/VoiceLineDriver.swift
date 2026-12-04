import Foundation

/// Everything the narration reads each 40 ms poll. The driver holds no references: a test can write this by hand.
public struct VoiceLineSnapshot: Sendable, Equatable {
    /// Task not cancelled and `realtimeVoiceTurnGeneration` unchanged.
    public var isCurrent = true

    // Stream state
    public var lines: [String] = []
    public var finished = false
    public var isSearchingTheWeb = false
    public var runningToolName: String?
    /// Length of the answer text so far. Growth counts as progress while waiting for the next line.
    public var streamCharacterCount = 0
    /// Lines that are pointer steps: they are never handed ahead. `ScreenDrawingStreamState.pointers`
    public var pointerLines: Set<Int> = []
    public var pointingLines: Set<Int> = []
    public var cardLines: Set<Int> = []

    // Canvas
    public var canvasIsStale = false
    public var staleReason: String?
    public var answerScreenChangeReason: String?
    public var answerPointedBeforeScreenChange = false
    /// The stopped drawing kept its cards, so the note says only its marks are gone.
    public var stoppedDrawingKeptCards = false
    /// The host finished its click-target pass for the last `processClickTargets`, and whether it armed one.
    public var isProcessingClickTargets = false
    public var targetArmed = false

    // Voice
    /// `nil`: there is no client. A new value means the client changed.
    public var clientID: Int?
    public var arrivedCount = 0
    public var beganCount = 0
    public var completedResponseCount = 0
    public var completedResponseSeconds: [Int: Double] = [:]
    public var isResponseInFlight = false
    public var hasPendingLine = false
    public var mouthOpeningCount = 0
    public var outstandingBufferCount = 0
    /// Any sign of life from the synthesizer. It keeps the 6 s silent-mouth check quiet.
    public var lastVoiceActivityAt: TimeInterval?

    public init() {}
}

public enum VoiceLineEffect: Sendable, Equatable {
    case speak(String, lessonLine: Int?)
    /// There is no client: open a session and speak.
    case openSessionAndSpeak(String)
    /// Stop the client, then open a new one.
    case reopenMouth
    /// For the canvas: `line`, `lineLength`, `finish`. A stale canvas ignores `line`.
    case canvas(VoiceLineEvent)
    case runBeats(activeLine: Int)
    case processClickTargets(activeLine: Int)
    case updateNotch
    case updateVoiceOrThinkingState
    case showThinking
    case clearThinking
    case clearToolStatus
    case setVoiceState(CompanionVoiceState)
    /// The line is heard: add it to the text list.
    case lineHeard(Int, String)
    case showCaption(String, seconds: Double)
    /// A text-only line is revealed on its date schedule.
    case revealTextLine(String, captionSeconds: Double)
    case lessonLineReleased(Int)
    case firstLineReady
    case firstLineHeard(milliseconds: Int)
    case visibilityLog(String, after: TimeInterval)
    /// Discard the queued line and arm the cut.
    case dropHandedAheadLines
    case note(VoiceNarrationNote)
    /// The words that were said, for history and job reports.
    case spokenText(String)
    case log(String)
    case analytics(String)
    case finished(ScreenDrawingNarrationOutcome)
}

/// The narration loop: hand a line to the voice, reveal it when playback reaches it, and report lengths.
public struct VoiceLineDriver: Sendable {
    public static let pollSeconds = 0.040
    public static let preFillerSeconds = 1.4
    public static let almostThereEarliestSeconds = 10.0
    public static let firstLinePatienceSeconds = 90.0
    public static let firstLinePatienceAfterFillerSeconds = 95.0
    public static let mouthOpeningSeconds = 8.0
    public static let fillerAudioSeconds = 4.0
    public static let almostThereAfterFillerSeconds = 4.0
    public static let firstLineAudioSeconds = 6.0
    public static let arrivalSecondsFirstRound = 20.0
    public static let arrivalSecondsContinuation = 30.0
    public static let playbackSeconds = 60.0
    /// The next-line wait re-checks at this step, gives up after 60 s with no progress or 300 s in all.
    public static let nextLineStepSeconds = 10.0
    public static let nextLineNoProgressSeconds = 60.0
    public static let nextLineTotalSeconds = 300.0
    public static let afterLastSeconds = 45.0
    public static let drainSeconds = 30.0
    /// More than five polls in a row with nothing playing.
    public static let drainedPollsNeeded = 6
    public static let finishHoldSeconds = 1.2
    public static let firstLineVisibilityDelay = 1.5
    /// How long a text turn holds its first reveal.
    public static let textTurnHoldSeconds = 3.0
    /// A polled machine needs a bound.
    public static let reopenWaitSeconds = 8.0

    public struct Configuration: Sendable, Equatable {
        /// `ScreenDrawingStreamState.answersInTextOnly`: the reply shows as text and estimates drive the lines.
        public var answersInTextOnly = false
        /// One brain lane. Fillers only belong to the other lane.
        public var isBrainTurn = true
        public var isActiveTextTurn = false
        public var firstLineIndex = 0
        public var voiceCaptionsEnabled = false
        public var speechSpeed = 1.0
        public var recordsLessonAudio = false
        /// Decision "System speech line length": send the estimate at hand-off, then the real length. Last write wins.
        public var sendsEstimatedLengthForSpokenLines = true
        /// When the tool call or turn that started this narration happened. Defaults to the first poll.
        public var startedAt: TimeInterval?

        public init() {}
    }

    private enum Phase: Sendable, Equatable {
        case start
        case preFiller(deadline: TimeInterval)
        case firstLine(deadline: TimeInterval)
        case mouthOpeningBeforeFirstLine(deadline: TimeInterval)
        case fillerAudio(deadline: TimeInterval)
        case firstLineAudio(deadline: TimeInterval, handedAt: TimeInterval, client: Int?)
        case awaitingReopen(deadline: TimeInterval, old: Int?)
        case arrival(deadline: TimeInterval)
        case playback(deadline: TimeInterval)
        case afterRelease
        case nextLine(step: TimeInterval, lastActivity: TimeInterval, startedAt: TimeInterval, chars: Int, idle: Int)
        case afterNextLineTargets(found: Bool)
        case mouthOpeningBeforeLine(deadline: TimeInterval)
        case afterLast(deadline: TimeInterval)
        case drain(deadline: TimeInterval, polls: Int)
        case hold(until: TimeInterval)
        case done
    }

    public let configuration: Configuration
    public private(set) var fillers: VoiceFillerState

    private var phase = Phase.start
    private var startedAt: TimeInterval = 0
    private var fillerEligible = false
    private var fillerCount = 0
    private var webFillerSaid = false
    private var almostThereSaid = false
    private var lastFillerAt: TimeInterval?
    private var almostThereNotBefore: TimeInterval = 0
    private var textHoldUntil: TimeInterval = 0

    private var arrivedBaseline = 0
    private var beganBaseline = 0
    private var arrivedTarget = 0
    private var beganTarget = 0
    private var current = 0
    private var handedCount = 0
    private var activeLine = -1
    private var spoken: [String] = []
    private var thinkingShown = false
    private var didReleaseFirstLine = false
    private var explicitStopReason: String?
    private var pendingLengths: [(line: Int, response: Int)] = []
    private var lastClientID: Int?
    private var textLines: [String] = []
    private var revealedCount = 0
    private var nextRevealAt = -Double.infinity
    private var pendingOutcome: ScreenDrawingNarrationOutcome?

    public private(set) var outcome: ScreenDrawingNarrationOutcome?

    public init(configuration: Configuration = Configuration(), fillers: VoiceFillerState = VoiceFillerState()) {
        self.configuration = configuration
        self.fillers = fillers
    }

    public var isDone: Bool { phase == .done }
    public var spokenLines: [String] { spoken }
    public var handedLineCount: Int { handedCount }
    public var pendingLengthCount: Int { pendingLengths.count }
    private var textOnly: Bool { configuration.answersInTextOnly }

    public mutating func poll(_ s: VoiceLineSnapshot, now: TimeInterval) -> [VoiceLineEffect] {
        var out: [VoiceLineEffect] = []
        while step(s, now, &out) {}
        return out
    }

    // MARK: Counters

    private func arrived(_ s: VoiceLineSnapshot) -> Int { textOnly ? textLines.count : s.arrivedCount }
    private func began(_ s: VoiceLineSnapshot) -> Int { textOnly ? revealedCount : s.beganCount }

    // MARK: Conditions

    private func isReady(_ s: VoiceLineSnapshot) -> Bool {
        s.lines.count > configuration.firstLineIndex || s.finished || s.canvasIsStale
    }

    private func webFillerDue(_ s: VoiceLineSnapshot) -> Bool {
        fillerEligible && s.isSearchingTheWeb && !webFillerSaid
    }

    private func almostThereDue(now: TimeInterval) -> Bool {
        guard fillerCount > 0, !almostThereSaid else { return false }
        if let last = fillers.lastAlmostThereAt, now - last < VoiceFillerLines.almostThereMinimumSpacing { return false }
        let afterFiller = (lastFillerAt ?? -Double.infinity) + Self.almostThereAfterFillerSeconds
        return now > max(almostThereNotBefore, afterFiller)
    }

    private func shouldRelease(_ k: Int, _ s: VoiceLineSnapshot) -> Bool {
        guard s.answerScreenChangeReason != nil else { return true }
        if s.pointingLines.contains(k) { return false }
        if !s.answerPointedBeforeScreenChange { return true }
        return s.cardLines.contains(k)
    }

    // MARK: Hand-off and lengths

    private mutating func handOff(_ k: Int, _ s: VoiceLineSnapshot, _ out: inout [VoiceLineEffect]) {
        let text = s.lines[k]
        let estimate = VoiceAudioMath.lineEstimateSeconds(text)
        if textOnly {
            textLines.append(text)
            out.append(.canvas(.lineLength(k, estimate)))
            return
        }
        if configuration.sendsEstimatedLengthForSpokenLines {
            out.append(.canvas(.lineLength(k, estimate)))
        }
        guard let client = s.clientID else {
            out.append(.openSessionAndSpeak(text))
            return
        }
        if lastClientID != client {
            pendingLengths.removeAll()
            lastClientID = client
        }
        let base = s.completedResponseCount + (s.isResponseInFlight ? 1 : 0) + (s.hasPendingLine ? 1 : 0)
        pendingLengths.append((line: k, response: base))
        out.append(.speak(text, lessonLine: configuration.recordsLessonAudio ? k : nil))
    }

    private mutating func flushLengths(_ s: VoiceLineSnapshot, _ out: inout [VoiceLineEffect]) {
        guard let client = s.clientID else { return }
        if lastClientID != client {
            pendingLengths.removeAll()
            lastClientID = client
        }
        var kept: [(line: Int, response: Int)] = []
        for pair in pendingLengths {
            let number = pair.response + 1
            guard s.completedResponseCount >= number else {
                kept.append(pair)
                continue
            }
            if let seconds = s.completedResponseSeconds[number], seconds > 0 {
                out.append(.canvas(.lineLength(pair.line, seconds)))
            }
        }
        pendingLengths = kept
    }

    private mutating func revealTextLine(now: TimeInterval, _ out: inout [VoiceLineEffect]) {
        guard textOnly, revealedCount < textLines.count, now > nextRevealAt else { return }
        if configuration.isActiveTextTurn && now < textHoldUntil { return }
        let text = textLines[revealedCount]
        revealedCount += 1
        nextRevealAt = now + VoiceAudioMath.lineEstimateSeconds(text)
        out.append(.revealTextLine(text, captionSeconds: VoiceAudioMath.textOnlyCaptionSeconds(text)))
    }

    // MARK: The machine

    /// `true` means run another step in this poll.
    private mutating func step(_ s: VoiceLineSnapshot, _ now: TimeInterval, _ out: inout [VoiceLineEffect]) -> Bool {
        switch phase {
        case .start:
            startedAt = configuration.startedAt ?? now
            textHoldUntil = now + Self.textTurnHoldSeconds
            out.append(.updateVoiceOrThinkingState)
            fillerEligible = !textOnly && s.clientID != nil && !configuration.isBrainTurn
            if fillerEligible {
                phase = .preFiller(deadline: now + Self.preFillerSeconds)
            } else {
                afterPreFiller(s, now, &out)
            }
            return true

        case .preFiller(let deadline):
            if s.isCurrent { out.append(.updateVoiceOrThinkingState) }
            if !s.isCurrent || isReady(s) || webFillerDue(s) || now >= deadline {
                afterPreFiller(s, now, &out)
                return true
            }
            return false

        case .firstLine(let deadline):
            guard s.isCurrent else {
                afterFirstLine(s, now, &out)
                return true
            }
            out.append(.updateVoiceOrThinkingState)
            if isReady(s) {
                afterFirstLine(s, now, &out)
                return true
            }
            if webFillerDue(s) {
                speakWebFiller(now: now, &out)
                fillerCount += 1
            } else if almostThereDue(now: now), s.clientID != nil {
                out.append(.speak(VoiceFillerLines.almostThere, lessonLine: nil))
                fillers.lastAlmostThereAt = now
                almostThereSaid = true
                lastFillerAt = now
                fillerCount += 1
            }
            if now >= deadline {
                afterFirstLine(s, now, &out)
                return true
            }
            return false

        case .mouthOpeningBeforeFirstLine(let deadline):
            if !s.isCurrent || s.mouthOpeningCount == 0 || now >= deadline {
                beginLines(s, now, &out)
                return true
            }
            return false

        case .fillerAudio(let deadline):
            if !s.isCurrent || arrivedBaseline + fillerCount <= arrived(s) || now >= deadline {
                handFirstLine(s, now, &out)
                return true
            }
            return false

        case .firstLineAudio(let deadline, let handedAt, let client):
            let heard = arrived(s) > arrivedTarget || s.canvasIsStale
                || (s.lastVoiceActivityAt ?? -Double.infinity) > handedAt
            if heard || !s.isCurrent || now >= deadline {
                if !heard, s.isCurrent, s.clientID == client {
                    out.append(
                        .log("no reply to line 1 from the mouth: the connection seems open but is dead; reconnecting"))
                    out.append(.analytics(VoiceAnalyticsEvent.mouthSilentSocket))
                    out.append(.reopenMouth)
                    pendingLengths.removeAll()
                    phase = .awaitingReopen(deadline: now + Self.reopenWaitSeconds, old: client)
                    return false
                }
                afterHandFirstLine(s, now, &out)
                return true
            }
            return false

        case .awaitingReopen(let deadline, let old):
            let reopened = s.clientID != nil && s.clientID != old && s.mouthOpeningCount == 0
            guard reopened || !s.isCurrent || now >= deadline else { return false }
            if s.isCurrent, s.clientID != nil {
                arrivedTarget = arrived(s)
                beganTarget = began(s)
                handOff(configuration.firstLineIndex, s, &out)
            }
            afterHandFirstLine(s, now, &out)
            return true

        case .arrival(let deadline):
            guard s.isCurrent else {
                arrivalDone(found: false, s, now, &out)
                return true
            }
            out.append(.updateNotch)
            if arrived(s) > arrivedTarget || s.canvasIsStale {
                arrivalDone(found: true, s, now, &out)
                return true
            }
            if current == configuration.firstLineIndex {
                out.append(.updateVoiceOrThinkingState)
            } else if thinkingShown {
                out.append(.showThinking)
            }
            if now >= deadline {
                arrivalDone(found: false, s, now, &out)
                return true
            }
            return false

        case .playback(let deadline):
            guard s.isCurrent else {
                playbackDone(found: false, s, now, &out)
                return true
            }
            flushLengths(s, &out)
            out.append(.runBeats(activeLine: activeLine))
            out.append(.updateNotch)
            lookAhead(s, &out)
            revealTextLine(now: now, &out)
            if began(s) > beganTarget || s.canvasIsStale {
                playbackDone(found: true, s, now, &out)
                return phase != .afterRelease
            }
            if now >= deadline {
                playbackDone(found: false, s, now, &out)
                return phase != .afterRelease
            }
            return false

        case .afterRelease:
            guard !s.isProcessingClickTargets else { return false }
            spoken.append(s.lines[current])
            if s.targetArmed {
                endLoop(stale: false, armed: true, s, now, &out)
                return true
            }
            current += 1
            if handedCount == current {
                phase = .nextLine(
                    step: now + Self.nextLineStepSeconds, lastActivity: now, startedAt: now,
                    chars: s.streamCharacterCount, idle: 0)
            } else {
                loopTop(s, now, &out)
            }
            return true

        case .nextLine(var stepAt, var lastActivity, let started, var chars, var idle):
            guard s.isCurrent else {
                out.append(.processClickTargets(activeLine: activeLine))
                phase = .afterNextLineTargets(found: false)
                return false
            }
            flushLengths(s, &out)
            out.append(.runBeats(activeLine: activeLine))
            out.append(.updateNotch)
            if s.lines.count > current || s.finished {
                out.append(.processClickTargets(activeLine: activeLine))
                phase = .afterNextLineTargets(found: true)
                return false
            }
            idle = pendingLengths.isEmpty && (s.clientID == nil || s.outstandingBufferCount == 0) ? idle + 1 : 0
            if idle > 2 {
                thinkingShown = true
                out.append(.showThinking)
            }
            if now >= stepAt {
                if s.canvasIsStale {
                    out.append(.processClickTargets(activeLine: activeLine))
                    phase = .afterNextLineTargets(found: false)
                    return false
                }
                if s.streamCharacterCount != chars || s.isSearchingTheWeb
                    || s.runningToolName != nil
                {
                    lastActivity = now
                    chars = s.streamCharacterCount
                }
                if now - lastActivity >= Self.nextLineNoProgressSeconds || now - started >= Self.nextLineTotalSeconds {
                    out.append(.processClickTargets(activeLine: activeLine))
                    phase = .afterNextLineTargets(found: false)
                    return false
                }
                stepAt = now + Self.nextLineStepSeconds
            }
            phase = .nextLine(step: stepAt, lastActivity: lastActivity, startedAt: started, chars: chars, idle: idle)
            return false

        case .afterNextLineTargets(let found):
            guard !s.isProcessingClickTargets else { return false }
            if s.targetArmed {
                endLoop(stale: false, armed: true, s, now, &out)
                return true
            }
            guard found, current < s.lines.count else {
                endLoop(stale: s.canvasIsStale, armed: false, s, now, &out)
                return true
            }
            if s.canvasIsStale {
                endLoop(stale: true, armed: false, s, now, &out)
                return true
            }
            guard shouldRelease(current, s) else {
                out.append(.log("stopping before line \(current): the screen it refers to has changed"))
                explicitStopReason = s.answerScreenChangeReason
                endLoop(stale: true, armed: false, s, now, &out)
                return true
            }
            if configuration.isBrainTurn && !textOnly {
                phase = .mouthOpeningBeforeLine(deadline: now + Self.mouthOpeningSeconds)
                return true
            }
            handNextLine(s, now, &out)
            return true

        case .mouthOpeningBeforeLine(let deadline):
            if !s.isCurrent || s.mouthOpeningCount == 0 || now >= deadline {
                handNextLine(s, now, &out)
                return true
            }
            return false

        case .afterLast(let deadline):
            guard s.isCurrent else {
                afterLastDone(s, now, &out)
                return true
            }
            out.append(.runBeats(activeLine: activeLine))
            out.append(.updateNotch)
            if s.finished || s.canvasIsStale || now >= deadline {
                afterLastDone(s, now, &out)
                return true
            }
            return false

        case .drain(let deadline, let polls):
            let count = s.outstandingBufferCount == 0 ? polls + 1 : 0
            if !s.isCurrent || count >= Self.drainedPollsNeeded || now >= deadline {
                out.append(.canvas(.finish))
                phase = .hold(until: now + Self.finishHoldSeconds)
                return false
            }
            phase = .drain(deadline: deadline, polls: count)
            return false

        case .hold(let until):
            guard now >= until else { return false }
            out.append(.visibilityLog("end of the answer", after: 0))
            complete(&out)
            return false

        case .done:
            return false
        }
    }

    // MARK: Before the first line

    private mutating func speakWebFiller(now: TimeInterval, _ out: inout [VoiceLineEffect]) {
        let line = fillers.nextWebSearch()
        out.append(.speak(line, lessonLine: nil))
        out.append(.log("filler before line 1 for a web search: \"\(line)\""))
        webFillerSaid = true
        lastFillerAt = now
    }

    private mutating func afterPreFiller(_ s: VoiceLineSnapshot, _ now: TimeInterval, _ out: inout [VoiceLineEffect]) {
        let ready = isReady(s)
        if !ready, s.isCurrent, fillerEligible, s.clientID != nil {
            if webFillerDue(s) {
                speakWebFiller(now: now, &out)
            } else {
                out.append(.speak(fillers.nextGeneral(), lessonLine: nil))
                lastFillerAt = now
            }
            fillerCount = 1
        }
        arrivedBaseline = arrived(s)
        beganBaseline = began(s)
        almostThereNotBefore = now + Self.almostThereEarliestSeconds
        let patience = fillerCount < 1 ? Self.firstLinePatienceSeconds : Self.firstLinePatienceAfterFillerSeconds
        if !ready, s.isCurrent {
            phase = .firstLine(deadline: now + patience)
        } else {
            afterFirstLine(s, now, &out)
        }
    }

    private mutating func afterFirstLine(_ s: VoiceLineSnapshot, _ now: TimeInterval, _ out: inout [VoiceLineEffect]) {
        guard isReady(s), s.isCurrent else {
            beginFinishing(s.isCurrent ? .failed : .superseded, s, now, &out)
            return
        }
        if configuration.isBrainTurn && !textOnly {
            phase = .mouthOpeningBeforeFirstLine(deadline: now + Self.mouthOpeningSeconds)
        } else {
            beginLines(s, now, &out)
        }
    }

    private mutating func beginLines(_ s: VoiceLineSnapshot, _ now: TimeInterval, _ out: inout [VoiceLineEffect]) {
        current = configuration.firstLineIndex
        handedCount = current
        guard !s.canvasIsStale else {
            endLoop(stale: true, armed: false, s, now, &out)
            return
        }
        guard s.lines.count > current else {
            endLoop(stale: false, armed: false, s, now, &out)
            return
        }
        if configuration.isBrainTurn { out.append(.firstLineReady) }
        if fillerCount > 0 {
            phase = .fillerAudio(deadline: now + Self.fillerAudioSeconds)
        } else {
            handFirstLine(s, now, &out)
        }
    }

    private mutating func handFirstLine(_ s: VoiceLineSnapshot, _ now: TimeInterval, _ out: inout [VoiceLineEffect]) {
        arrivedTarget = max(arrived(s), arrivedBaseline + fillerCount)
        beganTarget = max(began(s), beganBaseline + fillerCount)
        handOff(current, s, &out)
        if configuration.isBrainTurn && !textOnly, let client = s.clientID {
            phase = .firstLineAudio(deadline: now + Self.firstLineAudioSeconds, handedAt: now, client: client)
        } else {
            afterHandFirstLine(s, now, &out)
        }
    }

    private mutating func afterHandFirstLine(_ s: VoiceLineSnapshot, _ now: TimeInterval, _ out: inout [VoiceLineEffect]) {
        handedCount = configuration.firstLineIndex + 1
        out.append(.log("line 1 handed to the voice \(Int((now - startedAt) * 1000)) ms after the tool call"))
        loopTop(s, now, &out)
    }

    // MARK: The per-line loop

    private mutating func loopTop(_ s: VoiceLineSnapshot, _ now: TimeInterval, _ out: inout [VoiceLineEffect]) {
        guard s.isCurrent else {
            endLoop(stale: false, armed: false, s, now, &out)
            return
        }
        guard !s.canvasIsStale else {
            endLoop(stale: true, armed: false, s, now, &out)
            return
        }
        out.append(.updateNotch)
        let wait = configuration.firstLineIndex == 0 ? Self.arrivalSecondsFirstRound : Self.arrivalSecondsContinuation
        phase = .arrival(deadline: now + wait)
    }

    private mutating func arrivalDone(
        found: Bool, _ s: VoiceLineSnapshot, _ now: TimeInterval, _ out: inout [VoiceLineEffect]
    ) {
        if current == configuration.firstLineIndex { out.append(.clearToolStatus) }
        if found, thinkingShown {
            thinkingShown = false
            out.append(.clearToolStatus)
            out.append(.clearThinking)
            if s.isCurrent { out.append(.setVoiceState(.responding)) }
        }
        if s.canvasIsStale {
            endLoop(stale: true, armed: false, s, now, &out)
        } else if found {
            arrivedTarget = arrived(s)
            phase = .playback(deadline: now + Self.playbackSeconds)
        } else {
            endLoop(stale: false, armed: false, s, now, &out)
        }
    }

    /// One-line lookahead, in the pump. A line is handed only once the last line's response has completed.
    private mutating func lookAhead(_ s: VoiceLineSnapshot, _ out: inout [VoiceLineEffect]) {
        let next = current + 1
        guard handedCount == next, next < s.lines.count, !s.pointerLines.contains(next) else { return }
        let mouthReady = !configuration.isBrainTurn || textOnly || s.mouthOpeningCount == 0
        let lengthsSettled = pendingLengths.isEmpty || s.clientID == nil
        guard mouthReady, lengthsSettled, !s.canvasIsStale, shouldRelease(next, s) else { return }
        handOff(next, s, &out)
        handedCount = next + 1
    }

    private mutating func playbackDone(
        found: Bool, _ s: VoiceLineSnapshot, _ now: TimeInterval, _ out: inout [VoiceLineEffect]
    ) {
        if s.canvasIsStale, began(s) <= beganTarget {
            endLoop(stale: true, armed: false, s, now, &out)
            return
        }
        guard found else {
            endLoop(stale: false, armed: false, s, now, &out)
            return
        }
        beganTarget = began(s)
        if current == configuration.firstLineIndex {
            let milliseconds = Int((now - startedAt) * 1000)
            out.append(.log("first line heard \(milliseconds) ms after the tool call"))
            out.append(.firstLineHeard(milliseconds: milliseconds))
            out.append(.visibilityLog("line 1", after: Self.firstLineVisibilityDelay))
        }
        guard shouldRelease(current, s) else {
            out.append(.log("line \(current) not drawn: the screen it refers to has changed"))
            explicitStopReason = s.answerScreenChangeReason
            endLoop(stale: true, armed: false, s, now, &out)
            return
        }
        activeLine = current
        let text = s.lines[current]
        out.append(.canvas(.line(current)))
        out.append(.lineHeard(current, text))
        out.append(.updateNotch)
        if !textOnly && configuration.voiceCaptionsEnabled {
            out.append(
                .showCaption(text, seconds: VoiceAudioMath.voiceCaptionSeconds(text, speed: configuration.speechSpeed)))
        }
        out.append(.lessonLineReleased(current))
        if !didReleaseFirstLine {
            didReleaseFirstLine = true
            out.append(.analytics(VoiceAnalyticsEvent.oneBrainTurnTiming))
        }
        out.append(.runBeats(activeLine: activeLine))
        out.append(.processClickTargets(activeLine: activeLine))
        phase = .afterRelease
    }

    private mutating func handNextLine(_ s: VoiceLineSnapshot, _ now: TimeInterval, _ out: inout [VoiceLineEffect]) {
        guard current < s.lines.count else {
            endLoop(stale: false, armed: false, s, now, &out)
            return
        }
        handOff(current, s, &out)
        handedCount = current + 1
        loopTop(s, now, &out)
    }

    // MARK: After the loop

    private var isStaleStop = false
    private var isArmedStop = false

    private mutating func endLoop(
        stale: Bool, armed: Bool, _ s: VoiceLineSnapshot, _ now: TimeInterval, _ out: inout [VoiceLineEffect]
    ) {
        isStaleStop = stale
        isArmedStop = armed
        if thinkingShown {
            thinkingShown = false
            out.append(.clearToolStatus)
            out.append(.clearThinking)
            if s.isCurrent { out.append(.setVoiceState(.idle)) }
        }
        if stale, !textOnly, configuration.firstLineIndex + spoken.count < handedCount {
            out.append(.dropHandedAheadLines)
        }
        if !stale, !armed, activeLine >= 0, !s.finished, s.isCurrent {
            phase = .afterLast(deadline: now + Self.afterLastSeconds)
            return
        }
        afterLastDone(s, now, &out)
    }

    private mutating func afterLastDone(_ s: VoiceLineSnapshot, _ now: TimeInterval, _ out: inout [VoiceLineEffect]) {
        if !isStaleStop, !s.canvasIsStale, s.isCurrent, activeLine >= 0 {
            out.append(.runBeats(activeLine: activeLine))
        }
        flushLengths(s, &out)

        let saying = spoken.joined(separator: " ")
        if !isArmedStop, !spoken.isEmpty, s.isCurrent {
            out.append(.spokenText(saying))
        }

        let result: ScreenDrawingNarrationOutcome
        if isStaleStop {
            let reason = explicitStopReason ?? s.staleReason ?? ScreenChangeReason.phrase(forEvent: "")
            let remaining = s.lines.dropFirst(configuration.firstLineIndex + spoken.count).joined(separator: " ")
            result = spoken.isEmpty ? .droppedBeforeFirstLine(reason: reason) : .stoppedMidway(reason: reason)
            if s.clientID != nil {
                out.append(
                    .note(
                        .contextNote(
                            spoken.isEmpty
                                ? NarrationNotes.droppedBeforeFirstLine(reason: reason, remaining: remaining)
                                : NarrationNotes.stoppedMidway(
                                    spoken: spoken, reason: reason,
                                    keptCards: !s.canvasIsStale && s.stoppedDrawingKeptCards, remaining: remaining))))
            }
            if configuration.isBrainTurn {
                out.append(
                    .note(
                        .brainThreadNote(
                            NarrationNotes.brainThreadStopped(spoken: spoken, reason: reason, remaining: remaining))))
            }
            out.append(.log("narration stopped after \(spoken.count) line(s): \(reason)"))
        } else {
            if isArmedStop {
                result = .targetArmed
            } else {
                result = spoken.isEmpty ? .failed : .completed
            }
            if !spoken.isEmpty, s.clientID != nil {
                out.append(.note(.contextNote(NarrationNotes.completed(spoken: spoken))))
            }
        }
        beginFinishing(result, s, now, &out)
    }

    /// `finish()` only follows a turn that is still current, after the drain wait.
    private mutating func beginFinishing(
        _ result: ScreenDrawingNarrationOutcome, _ s: VoiceLineSnapshot, _ now: TimeInterval,
        _ out: inout [VoiceLineEffect]
    ) {
        pendingOutcome = result
        if s.isCurrent {
            phase = .drain(deadline: now + Self.drainSeconds, polls: 0)
        } else {
            complete(&out)
        }
    }

    private mutating func complete(_ out: inout [VoiceLineEffect]) {
        let final = pendingOutcome ?? .failed
        outcome = final
        out.append(.finished(final))
        phase = .done
    }
}
