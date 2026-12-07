import DrawingPacing
import Foundation

/// The voice as the narrator polls it. `arrivedCount` and `beganCount` are monotonic response counters; one speak call
/// makes one response. The app adapts its speech to this.
@MainActor public protocol NarrationVoice: AnyObject {
    var arrivedCount: Int { get }
    var beganCount: Int { get }
    var completedResponseCount: Int { get }
    /// Responses queued and not finished.
    var pendingCount: Int { get }
    var lastCompletedAudioSeconds: Double? { get }
    func completedAudioSeconds(response: Int) -> Double?
    func speak(_ text: String)
    /// Narration stopped with lines handed ahead: discard the queued one and arm the cut at the next playback began.
    /// Audio already playing goes on.
    func cut()
    /// The default is for voices with no audio count.
    var drainingCount: Int { get }
    /// `nil`: no client. A new value means the client changed.
    var clientID: Int? { get }
    /// Moves on any sign of life from the synthesizer. Only ever compared with an earlier reading.
    var activityMark: Double? { get }
    /// Stop the client and open a new one.
    func reopenMouth()
}

extension NarrationVoice {
    public var drainingCount: Int { pendingCount }
    public var clientID: Int? { nil }
    public var activityMark: Double? { nil }
    public func reopenMouth() {}
}

public struct NarrationReport: Sendable, Equatable {
    public var outcome: NarrationOutcome
    public var saidLines: [String]
    public var unsaidLines: [String]
    public var reason: StaleReason?
    public var failure: String?
    public var spokenFailureLine: String?
    /// The whole drawing is gone (the canvas went stale or holds no live drawing), rather than only its screen marks.
    public var drawingGone = true
}

/// Task B: voice hand-off, 40 ms polls, release of `line(k)` once playback has begun. The mouth-opening wait has no
/// counterpart: a local synthesizer does not open.
@MainActor public final class DrawingNarrator {
    public struct Hooks {
        /// Typed text and notch state as a line is heard.
        public var onLineHeard: ((Int, String) -> Void)?
        /// The line's other actions, click targets and photos, after the timed ones. Return true when a click target
        /// armed and narration should wait on the user.
        public var runActions: (([ProgramAction]) async -> Bool)?
        /// Timed actions not yet run whose beat has been heard. Each runs once, from any of the waits, so one that
        /// streams in late still runs.
        public var runTimedActions: (([ProgramAction]) async -> Void)?
        /// Pen flies home and the save offer goes up. Step 13.
        public var onFinishedKeepingDrawing: (() -> Void)?
        public var onReport: ((NarrationReport) -> Void)?
        public var voiceCaptionsEnabled: () -> Bool = { false }
        public var speechRate: () -> Double = { 1 }
        /// Nil means the canvas caption.
        public var presentTextOnlyLine: ((String, _ reveal: Double, _ hold: Double) -> Void)?
        public var clearsWhenDone = false
        public var isBrainTurn = false
        /// Whether the wait for line 1 may say a filler.
        public var speaksFillers: Bool?
        public var log: (String) -> Void = { _ in }

        public init() {}
    }

    private let canvas: DrawingCanvas
    private let driver: DrawingStreamDriver
    private let voice: (any NarrationVoice)?
    private let time: any DriverTime
    private let hooks: Hooks
    private var fillerIndex = 0
    private var webFillerIndex = 0
    private var state: DrawingStreamState { driver.state }
    private var textOnly: Bool { state.answersInTextOnly }

    private var textHanded: [String] = []
    private var textBegan = 0
    private var textDeadline = 0.0

    // Real length delivery: (line, response number).
    private var pendingLengths: [(line: Int, response: Int)] = []
    private var nextResponse: Int
    private var deliveredLengths: Set<Int> = []

    public var isAlive: () -> Bool

    public static let timedActionRoles: Set<String> = ["type", "copy", "open", "handoff", "button", "link", "tourjob", "tourtuck", "tourasks", "tournotch", "tourfade"]
    /// The last line released, -1 before any.
    private var lastHeardLine = -1
    /// The handled Set of. Keyed by mark index, which identifies an action as its position does and survives a longer
    /// analysis.
    private var handledActions: Set<Int> = []

    public init(canvas: DrawingCanvas, driver: DrawingStreamDriver, voice: (any NarrationVoice)?, time: any DriverTime = WallDriverTime(), hooks: Hooks = Hooks()) {
        self.canvas = canvas
        self.driver = driver
        self.voice = voice
        self.time = time
        self.hooks = hooks
        nextResponse = voice?.completedResponseCount ?? 0
        isAlive = { !Task.isCancelled && driver.isAlive() }
    }

    /// Polls every 40 ms; `cond` at the deadline; false if not alive.
    @discardableResult
    func wait(_ timeout: Double, catchesUp: Bool = false, _ cond: () -> Bool) async -> Bool {
        var deadline = time.now() + timeout
        while true {
            guard isAlive() else { return false }
            advanceTextOnly()
            deliverLengths()
            if catchesUp {
                let before = time.now()
                await runTimedActions()
                deadline += time.now() - before
                guard isAlive() else { return false }
            }
            if cond() { return true }
            if time.now() >= deadline { return cond() }
            await time.sleep(NarrationTiming.poll)
        }
    }

    private var isStale: Bool { canvas.isStale }
    private var linesReady: Bool { state.lines.count > state.firstLineIndex || state.finished || isStale }
    /// The answer has begun to stream in, though its first line is not complete yet.
    private var answerHasStarted: Bool { !state.programSoFar.isEmpty }

    private var arrived: Int { textOnly ? textHanded.count : (voice?.arrivedCount ?? 0) }
    private var began: Int { textOnly ? textBegan : (voice?.beganCount ?? 0) }

    /// Runs one answer to its end, then ends the narration on the canvas.
    public func run(id: Int) async {
        var fillers = 0
        let hasVoice = voice != nil && !textOnly
        // The wait and the filler need `!textOnly && client != nil && !oneBrainTurn`.
        let speaksFillers = hasVoice && (hooks.speaksFillers ?? !hooks.isBrainTurn)
        if speaksFillers {
            await wait(NarrationTiming.beforeFillerWait) { self.linesReady || self.state.isSearchingTheWeb || self.answerHasStarted }
            // A filler speaks only while there is still nothing to say: no line yet and no answer coming in. A web search
            // gets its own line, since it is a real wait.
            if !state.lines.indices.contains(state.firstLineIndex), !state.finished, !isStale, state.isSearchingTheWeb || !answerHasStarted {
                let filler = state.isSearchingTheWeb ? nextWebFiller() : nextFiller()
                voice?.speak(filler)
                fillers += 1
                nextResponse += 1
                hooks.log("spoke a filler before line 1: \"\(filler)\"")
            }
        }
        let baseArrived = arrived, baseBegan = began
        await waitForFirstLine(fillerSpoke: fillers > 0, speaksFillers: speaksFillers)

        var k = state.firstLineIndex
        var baselineA = baseArrived, baselineB = baseBegan
        if fillers > 0, hasVoice {
            await wait(NarrationTiming.fillerArrivalWait) { self.arrived >= baseArrived + fillers }
            baselineA = max(arrived, baseArrived + fillers)
            baselineB = max(began, baseBegan + fillers)
        }

        var handedOut = k
        var stopped = false
        var armed = false
        if state.lines.indices.contains(k), !isStale, isAlive() {
            handOff(k)
            handedOut = k + 1
            if hasVoice, hooks.isBrainTurn, await mouthNeverAnswered(baseline: baselineA) {
                hooks.log("no voice reply to line 1: the connection seems open but is dead, so a new one is opened")
                voice?.reopenMouth()
                pendingLengths.removeAll()
                nextResponse = voice?.completedResponseCount ?? 0
                baselineA = arrived
                baselineB = began
                handOff(k)
            }
        }

        while state.lines.indices.contains(k), isAlive() {
            // Step 9.
            let current = k
            _ = await wait(current == state.firstLineIndex ? NarrationTiming.firstLineArrivalWait : NarrationTiming.laterLineArrivalWait) {
                self.arrived > baselineA || self.isStale
            }
            if isStale { stopped = true; break }
            guard arrived > baselineA else { break }

            await wait(NarrationTiming.playbackBeganWait, catchesUp: true) {
                if handedOut == current + 1, self.state.lines.indices.contains(current + 1), !self.hasPointerAction(current),
                   (self.voice?.pendingCount ?? 0) == 0, !self.textOnly, !self.isStale {
                    self.handOff(current + 1)
                    handedOut = current + 2
                }
                return self.began > baselineB || self.isStale
            }
            if isStale, began <= baselineB { stopped = true; break }
            guard began > baselineB else { break }
            baselineA += 1
            baselineB += 1

            lastHeardLine = current
            canvas.line(current)
            let text = state.lines[current]
            // A spoken line gets no length when it starts; the pacer's 2.6 words a second stands until the voice
            // reports the real audio length.
            hooks.onLineHeard?(current, text)
            if !textOnly, hooks.voiceCaptionsEnabled() {
                let reveal = NarrationTiming.voiceCaptionReveal(text, rate: hooks.speechRate())
                canvas.showLiveCaption(text, reveal: reveal, hold: NarrationTiming.voiceCaptionHold(reveal: reveal))
            }
            await runTimedActions()
            // Timed first, then the click target wait as its own step.
            let actions = state.pointers.filter { $0.line == current && !Self.timedActionRoles.contains($0.role) }
            if !actions.isEmpty, await hooks.runActions?(actions) == true { armed = true }

            k += 1
            if handedOut <= k {
                await wait(NarrationTiming.nextLineWait, catchesUp: true) { self.state.lines.count > k || self.state.finished }
                if state.lines.indices.contains(k), !isStale, isAlive() {
                    handOff(k)
                    handedOut = k + 1
                }
            }
        }

        // Step 10.
        let lines = state.lines
        if stopped {
            // Only lines handed beyond those heard. `VoiceLineDriver.endLoop` tests the same.
            if !textOnly, k < handedOut { voice?.cut() }
        } else if !stopped, !state.finished {
            await wait(NarrationTiming.unfinishedProgramWait, catchesUp: true) { self.state.finished || self.isStale }
        }

        finishReport(stopped: stopped, armed: armed, saidThrough: k)

        // Step 12.
        if isAlive() {
            var idle = 0
            await wait(NarrationTiming.voiceIdleWait) {
                idle = (self.voice?.drainingCount ?? 0) == 0 ? idle + 1 : 0
                return idle > NarrationTiming.voiceIdlePolls
            }
            if let released = canvas.latestLineReleasedAt, let seconds = voice?.lastCompletedAudioSeconds {
                canvas.narrationAudioEndsAt = released + seconds
            }
            canvas.finish()
            await time.sleep(NarrationTiming.afterFinishSleep)
            driver.cancelProgram()
            canvas.endNarration(id: id)
            if isAlive() {
                if hooks.clearsWhenDone {
                    canvas.clear(fade: true)
                } else {
                    hooks.onFinishedKeepingDrawing?()
                }
            }
        } else {
            canvas.endNarration(id: id)
        }
    }

    /// Every timed action with `firstLine <= line <= heard`, not yet handled. It reads the actions afresh, so one that
    /// arrived after its beat was heard runs now.
    private func runTimedActions() async {
        let first = state.firstLineIndex
        let due = state.pointers.filter {
            Self.timedActionRoles.contains($0.role) && first <= $0.line && $0.line <= lastHeardLine && !handledActions.contains($0.i)
        }
        guard !due.isEmpty else { return }
        due.forEach { handledActions.insert($0.i) }
        await hooks.runTimedActions?(due)
    }

    /// 6 s for line 1's audio. True when nothing arrived, the client is unchanged and the synthesizer gave no sign of
    /// life.
    private func mouthNeverAnswered(baseline: Int) async -> Bool {
        let client = voice?.clientID
        let mark = voice?.activityMark
        let answered = await wait(NarrationTiming.firstLineAudioWait) {
            self.arrived > baseline || self.isStale || self.voice?.activityMark != mark
        }
        return !answered && isAlive() && voice?.clientID == client
    }

    private func waitForFirstLine(fillerSpoke: Bool, speaksFillers: Bool) async {
        let limit = fillerSpoke ? NarrationTiming.firstLineDeadlineAfterFiller : NarrationTiming.firstLineDeadline
        var lastFiller = time.now()
        await wait(limit) {
            // Rule partly read: `Almost there.` a long while after the last filler.
            if speaksFillers, self.time.now() - lastFiller >= NarrationTiming.pacingFillerGap {
                self.voice?.speak(NarrationTiming.pacingFiller)
                self.nextResponse += 1
                lastFiller = self.time.now() + NarrationTiming.pacingFillerAdds
            }
            return self.linesReady
        }
    }

    private func nextFiller() -> String {
        defer { fillerIndex = (fillerIndex + 1) % NarrationTiming.fillers.count }
        return NarrationTiming.fillers[fillerIndex]
    }

    private func nextWebFiller() -> String {
        defer { webFillerIndex = (webFillerIndex + 1) % NarrationTiming.webSearchFillers.count }
        return NarrationTiming.webSearchFillers[webFillerIndex]
    }

    private func hasPointerAction(_ line: Int) -> Bool {
        state.pointers.contains { $0.line == line && $0.role != "photo" && $0.role != "link" }
    }

    private func handOff(_ k: Int) {
        let text = state.lines[k]
        if textOnly {
            textHanded.append(text)
            canvas.lineLength(k, seconds: NarrationTiming.estimate(text))
        } else if let voice {
            nextResponse += 1
            pendingLengths.append((k, nextResponse))
            voice.speak(text)
        }
        if k == state.firstLineIndex { hooks.log("line 1 handed to the voice") }
    }

    /// The next text-only line begins when the last one's estimate has run out.
    private func advanceTextOnly() {
        guard textOnly, textBegan < textHanded.count, time.now() > textDeadline else { return }
        let text = textHanded[textBegan]
        textBegan += 1
        let estimate = NarrationTiming.estimate(text)
        textDeadline = time.now() + estimate
        let reveal = NarrationTiming.textOnlyReveal(text)
        let hold = NarrationTiming.textOnlyHold(text)
        if let present = hooks.presentTextOnlyLine {
            present(text, reveal, hold)
        } else {
            canvas.showLiveCaption(text, reveal: reveal, hold: hold)
        }
    }

    private func deliverLengths() {
        guard let voice else { return }
        pendingLengths.removeAll { entry in
            guard voice.completedResponseCount >= entry.response, let seconds = voice.completedAudioSeconds(response: entry.response), seconds > 0 else { return false }
            canvas.lineLength(entry.line, seconds: seconds)
            deliveredLengths.insert(entry.line)
            return true
        }
    }

    private func finishReport(stopped: Bool, armed: Bool, saidThrough k: Int) {
        let first = state.firstLineIndex
        let lines = state.lines
        let said = k > first ? Array(lines[first..<min(k, lines.count)]) : []
        let unsaid = k < lines.count ? Array(lines[max(first, k)...]) : []
        let outcome: NarrationOutcome
        var spoken: String?
        if !isAlive() {
            outcome = .superseded
        } else if armed {
            outcome = .targetArmed
        } else if said.isEmpty, lines.count <= first {
            if isStale {
                outcome = .droppedBeforeFirstLine
            } else {
                outcome = .failed
            }
            hooks.log("no line to tell: stale=\(isStale) reason=\(canvas.staleReason.map { $0.rawValue } ?? "-") finished=\(state.finished) first=\(first) lines=\(lines.count) programChars=\(state.programSoFar.count) marks=\(state.markCount) failure=\(state.failure ?? "-")")
            // A reply with no program is plain words, and the turn speaks those. Only a program that told nothing is a drawing that failed.
            if isStale || state.failure != nil || !state.programSoFar.isEmpty {
                spoken = NarrationFailureLine.line(failure: state.failure, isStale: isStale, staleReason: canvas.staleReason, isBrainTurn: hooks.isBrainTurn)
                if !textOnly, let spoken { voice?.speak(spoken) }
            }
        } else if stopped {
            outcome = said.isEmpty ? .droppedBeforeFirstLine : .stoppedMidway
        } else if said.isEmpty {
            // The voice never delivered the first line: steps 9's quiet exit, with nothing heard.
            outcome = .failed
        } else {
            outcome = .completed
        }
        var report = NarrationReport(outcome: outcome, saidLines: said, unsaidLines: unsaid, reason: canvas.staleReason, failure: state.failure, spokenFailureLine: spoken)
        report.drawingGone = isStale || canvas.liveDrawing == nil  // Stale, else no live drawing
        hooks.onReport?(report)
    }
}

/// Lines are joined with a space and quoted.
public enum NarrationContextMessage {
    public static func text(for report: NarrationReport) -> String? {
        let said = report.saidLines.joined(separator: " ")
        let unsaid = report.unsaidLines.joined(separator: " ")
        let why = report.reason?.modelText ?? "the screen changed"
        switch report.outcome {
        case .completed:
            return "[helpii drawing] You have just drawn on the user's screen while saying: \"\(said)\" That is finished; repeat it only if asked. The drawing remains on screen until it is cleared or the screen changes, so they can ask for changes to it."
        case .droppedBeforeFirstLine:
            let wouldHave = unsaid.isEmpty ? "" : " It was going to say: \"\(unsaid)\""
            return "[helpii drawing] The drawing never started because \(why); nothing was spoken.\(wouldHave)"
        case .stoppedMidway:
            let gone = report.drawingGone ? "the drawing has been removed." : "its on-screen marks have been removed (its cards remain)."
            let toCome = unsaid.isEmpty ? "" : " Not yet said: \"\(unsaid)\""
            return "[helpii drawing] While drawing on the user's screen you said: \"\(said)\" It halted there because \(why), and \(gone)\(toCome) Should the user ask you to continue, pass it to the drawing lane so the remainder is drawn over what the screen shows now."
        case .failed, .targetArmed, .superseded:
            return nil
        }
    }
}
