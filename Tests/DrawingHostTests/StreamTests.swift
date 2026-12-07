@testable import DrawingPacing
import Foundation
import Testing
@testable import DrawingHost

@MainActor final class StreamRig {
    let rig = Rig()
    let time = ManualTime()
    lazy var driver = DrawingStreamDriver(canvas: rig.canvas, time: time)
    let second = DrawingCapture(displayFrame: CGRect(x: 1440, y: 0, width: 1000, height: 800), screenshotWidthInPixels: 1000, screenshotHeightInPixels: 800)
}

@MainActor @Suite struct StreamDriverTests {
    @Test func singleDisplayOpensAtOnce() async {
        let s = StreamRig()
        let result = await s.driver.begin(DrawingTurnRequest(captures: [s.rig.capture]))
        #expect(result.status == "ok")
        #expect(result.appSpokenGuidance)
        #expect(result.answer == "")
        #expect(s.rig.engine.calls == ["begin"])
    }
    @Test func hidesLoneSourcesOnlyTextOnlyWithNotch() async {
        let s = StreamRig()
        _ = await s.driver.begin(DrawingTurnRequest(captures: [s.rig.capture], answersInTextOnly: true, notchPresents: true))
        #expect(s.rig.engine.lastHides == true)
        _ = await s.driver.begin(DrawingTurnRequest(captures: [s.rig.capture], answersInTextOnly: true))
        #expect(s.rig.engine.lastHides == false)
    }
    @Test func openFailureGivesFailureResult() async {
        let s = StreamRig()
        s.rig.engine.opens = true
        let canvas = DrawingCanvas(services: .init(makeEngine: { nil }, panel: s.rig.panel, makeStaleWatch: { _, _ in nil }))
        let driver = DrawingStreamDriver(canvas: canvas, time: s.time)
        let result = await driver.begin(DrawingTurnRequest(captures: [s.rig.capture]))
        #expect(result.status == "error")
        #expect(!result.opened)
        #expect(result.message == "The drawing canvas failed to open. Say sorry in a single short line and suggest another try.")
    }
    /// Only pointer actions with role `photo`, by their query, empty ones dropped.
    @Test func photoQueriesComeFromPhotoActions() {
        let actions = [
            ProgramAction(role: "photo", x: 0, y: 0, r: 0, box: nil, label: nil, text: "golden retriever", line: 0, i: 1),
            ProgramAction(role: "open", x: 0, y: 0, r: 0, box: nil, label: nil, text: "https://example.com", line: 0, i: 2),
            ProgramAction(role: "photo", x: 0, y: 0, r: 0, box: nil, label: nil, text: "", line: 1, i: 3),
        ]
        #expect(DrawingStreamDriver.photoQueries(actions) == ["golden retriever"])
    }

    @Test func severalDisplaysWaitForFirstStatement() async {
        let s = StreamRig()
        _ = await s.driver.begin(DrawingTurnRequest(captures: [s.rig.capture, s.second]))
        #expect(s.rig.engine.calls.isEmpty)
        await s.driver.handleChunk("onScr", done: false)
        #expect(s.rig.engine.calls.isEmpty)
        #expect(s.rig.engine.fed.isEmpty)
        await s.driver.handleChunk("onScreen(2);\nline(0,0,1,1);", done: false)
        #expect(s.rig.engine.calls == ["begin"])
        #expect(s.driver.state.capture == s.second)
        #expect(s.driver.state.drewOnOtherDisplay)
        #expect(s.rig.engine.fed.count == 1)
    }
    @Test func startOverClearsSleepsAndReopens() async {
        let s = StreamRig()
        s.rig.open()
        s.rig.engine.calls = []
        s.rig.engine.continuation = ContinuationResult(firstLine: 1, marks: 3, code: "c", keep: 3, turn: 2, start: 3, releasedIndices: [])
        _ = await s.driver.begin(DrawingTurnRequest(captures: [s.rig.capture]))
        #expect(s.driver.state.firstLineIndex == 1)
        #expect(!s.driver.state.isContinuationDecided)
        await s.driver.handleChunk("start", done: false)
        #expect(s.rig.engine.fed.count == 1)
        await s.driver.handleChunk("startOver();", done: false)
        #expect(s.time.sleeps.contains(0.45))
        #expect(s.rig.engine.calls.contains("fade0.45"))
        #expect(s.rig.engine.calls.last == "begin")
        #expect(s.driver.state.firstLineIndex == 0)
        #expect(s.driver.state.earlierCode == nil)
        #expect(s.rig.engine.fed.count == 2)
    }
    @Test func buildOnFeedsWithoutClearing() async {
        let s = StreamRig()
        s.rig.open()
        s.rig.engine.calls = []
        s.rig.engine.continuation = ContinuationResult(firstLine: 1, marks: 3, code: "c", keep: 3, turn: 2, start: 3, releasedIndices: [])
        _ = await s.driver.begin(DrawingTurnRequest(captures: [s.rig.capture]))
        await s.driver.handleChunk("say('next');", done: false)
        #expect(s.rig.engine.calls == ["continue"])
        #expect(s.driver.state.isContinuationDecided)
    }
    @Test func reopenStopsWhenGenerationChanged() async {
        let s = StreamRig()
        s.rig.open()
        s.rig.engine.continuation = ContinuationResult(firstLine: 1, marks: 3, code: "c", keep: 3, turn: 2, start: 3, releasedIndices: [])
        _ = await s.driver.begin(DrawingTurnRequest(captures: [s.rig.capture]))
        s.driver.isAlive = { false }
        let opens = s.rig.engine.calls.filter { $0 == "begin" }.count
        await s.driver.handleChunk("startOver();", done: false)
        #expect(s.rig.engine.calls.filter { $0 == "begin" }.count == opens)
    }
    @Test func successFeedsDoneAndFailureDoesNot() async {
        let s = StreamRig()
        _ = await s.driver.begin(DrawingTurnRequest(captures: [s.rig.capture]))
        await s.driver.run(chunks: AsyncThrowingStream { c in
            c.yield("a;")
            c.yield("a;b;")
            c.finish()
        })
        #expect(s.rig.engine.fed.map(\.done) == [false, false, true])
        #expect(s.rig.engine.fed.last?.code == "a;b;")
        #expect(s.driver.state.finished)

        let f = StreamRig()
        _ = await f.driver.begin(DrawingTurnRequest(captures: [f.rig.capture]))
        struct Boom: Error {}
        await f.driver.run(chunks: AsyncThrowingStream { c in
            c.yield("a;")
            c.finish(throwing: Boom())
        })
        #expect(f.rig.engine.fed.map(\.done) == [false])
        #expect(f.driver.state.finished)
        #expect(f.driver.state.failure != nil)
        #expect(!f.rig.engine.calls.contains("clear"))
    }
}

@MainActor final class NarratorRig {
    let s = StreamRig()
    let voice = FakeVoice()
    var hooks = DrawingNarrator.Hooks()
    var reports: [NarrationReport] = []
    init(lines: [String], textOnly: Bool = false) {
        s.rig.engine.nextAnalysis = { _, _ in analysis(lines: lines, marks: 3) }
        s.driver.state.answersInTextOnly = textOnly
        hooks.onReport = { [unowned self] in self.reports.append($0) }
        s.rig.canvas.beginStream(s.rig.capture)
        if let a = s.rig.canvas.feed(code: "x;", done: true) { s.driver.state.absorb(a) }
        s.driver.state.finished = true
    }
    func run() async {
        let id = s.rig.canvas.beginNarration()
        let narrator = DrawingNarrator(canvas: s.rig.canvas, driver: s.driver, voice: voice, time: s.time, hooks: hooks)
        await narrator.run(id: id)
    }
    /// Arrives and begins `delay` seconds after each speak, then completes `length` later.
    func script(delay: Double = 0.1, length: Double = 1) {
        voice.onSpeak = { [time = s.time] _, voice in
            voice.pendingCount += 1
            let at = time.now() + delay
            time.at(at) { voice.arrivedCount += 1; voice.beganCount += 1 }
            time.at(at + length) {
                voice.completedResponseCount += 1
                voice.pendingCount -= 1
                voice.lengths[voice.completedResponseCount] = length
                voice.lastCompletedAudioSeconds = length
            }
        }
    }
}

@MainActor @Suite struct NarratorTests {
    @Test func releasesEachLineAfterPlaybackBegan() async {
        let n = NarratorRig(lines: ["one two", "three"])
        n.script()
        var lineAt: [Double] = []
        n.hooks.onLineHeard = { [time = n.s.time] _, _ in lineAt.append(time.now()) }
        await n.run()
        #expect(n.voice.spoken == ["one two", "three"])
        #expect(n.s.rig.engine.calls.contains("line0"))
        #expect(n.s.rig.engine.calls.contains("line1"))
        #expect(n.s.rig.engine.calls.contains("finish"))
        // At most one poll after began.
        #expect(lineAt[0] >= 0.1 && lineAt[0] <= 0.1 + 0.040 + 1e-9)
        #expect(n.reports.first?.outcome == .completed)
        #expect(n.reports.first?.saidLines == ["one two", "three"])
        #expect(!n.s.rig.canvas.isStreamingNarration)
        #expect(n.s.time.sleeps.contains(1.2))
        #expect(n.s.time.sleeps.filter { $0 == 0.04 }.count > 3)
    }
    /// The real length is the only one a spoken line gets (no estimate first).
    @Test func realLengthIsTheOnlyLength() async {
        let n = NarratorRig(lines: ["one two"])
        n.script(length: 2.5)
        await n.run()
        let lengths = n.s.rig.engine.calls.filter { $0.hasPrefix("length0") }
        #expect(lengths == ["length0=2.50"])
    }
    @Test func notArrivedLeavesWithoutStopping() async {
        let n = NarratorRig(lines: ["a", "b"])
        await n.run()  // voice never reports
        #expect(n.voice.spoken == ["a"])
        #expect(!n.s.rig.engine.calls.contains("line0"))
        #expect(n.s.time.time >= 20)
        #expect(n.voice.cuts == 0)
        #expect(n.reports.first?.unsaidLines == ["a", "b"])
        #expect(n.reports.first?.outcome == .failed)
    }
    @Test func arrivedButNotBegunLeavesAfterSixty() async {
        let n = NarratorRig(lines: ["a"])
        n.voice.onSpeak = { [time = n.s.time] _, voice in time.at(time.now() + 1) { voice.arrivedCount += 1 } }
        await n.run()
        #expect(n.s.time.time >= 61)
        #expect(!n.s.rig.engine.calls.contains("line0"))
    }
    @Test func staleStopsAndCuts() async {
        let n = NarratorRig(lines: ["a", "b"])
        n.script()
        n.s.rig.canvas.line(0)  // first line released, so the told window still holds through streaming
        n.s.rig.engine.calls = []
        n.voice.onSpeak = { [time = n.s.time, canvas = n.s.rig.canvas] _, _ in
            time.at(time.now() + 0.5) {
                canvas.endNarration(id: canvas.streamingNarrationID)
                canvas.handleStale(.windowClosed)
            }
        }
        await n.run()
        #expect(n.voice.cuts == 1)
        #expect(n.reports.first?.outcome == .droppedBeforeFirstLine)
        #expect(n.reports.first?.reason == .windowClosed)
    }
    @Test func fillerWhenNothingToSayYet() async {
        let n = NarratorRig(lines: [])
        n.s.driver.state.finished = false
        n.script()
        n.s.time.at(3) {
            n.s.rig.engine.nextAnalysis = { _, _ in analysis(lines: ["real"], marks: 1) }
            if let a = n.s.rig.canvas.feed(code: "y;", done: true) { n.s.driver.state.absorb(a) }
            n.s.driver.state.finished = true
        }
        await n.run()
        #expect(n.voice.spoken == [NarrationTiming.fillers[0], "real"])
        #expect(n.s.rig.engine.calls.contains("line0"))
    }
    @Test func noFillerWhenLinesAreReady() async {
        let n = NarratorRig(lines: ["a"])
        n.script()
        await n.run()
        #expect(n.voice.spoken == ["a"])
    }
    @Test func emptyProgramFailureSpeaksOnce() async {
        let n = NarratorRig(lines: [])
        n.s.driver.state.failure = "HTTP 429"
        n.hooks.isBrainTurn = true
        await n.run()
        #expect(n.reports.first?.outcome == .failed)
        #expect(n.voice.spoken == [NarrationFailureLine.rateLimited])
    }
    /// A spoken line gets no estimated length when it starts, only the real audio length when the voice reports it;
    /// until then the pacer's 2.6 words a second stands.
    @Test func aSpokenLineGetsOnlyItsRealLength() async {
        let n = NarratorRig(lines: ["one two three four five six seven eight nine ten"])
        n.script(length: 2.5)
        await n.run()
        let lengths = n.s.rig.engine.calls.filter { $0.hasPrefix("length0=") }
        #expect(lengths == ["length0=2.50"])
    }

    @Test func textOnlyUsesEstimatesAndNoVoice() async {
        let n = NarratorRig(lines: ["one", "two three"], textOnly: true)
        var presented: [(String, Double, Double)] = []
        n.hooks.presentTextOnlyLine = { presented.append(($0, $1, $2)) }
        await n.run()
        #expect(n.voice.spoken.isEmpty)
        #expect(n.s.rig.engine.calls.contains("line1"))
        #expect(n.s.rig.engine.calls.contains("length0=1.60"))
        #expect(presented.count == 2)
        #expect(presented[0].2 == 2.8)
        // The second line waits out the first's 1.6 s estimate.
        #expect(n.s.time.time > 1.6)
    }
    @Test func supersededWhenTurnGenerationChanges() async {
        let n = NarratorRig(lines: ["a"])
        n.script()
        n.voice.onSpeak = { [driver = n.s.driver] _, _ in driver.isAlive = { false } }
        await n.run()
        #expect(n.reports.first?.outcome == .superseded)
        #expect(!n.s.rig.canvas.isStreamingNarration)
        #expect(!n.s.rig.engine.calls.contains("finish"))
    }
    @Test func clearFlagFadesAtEnd() async {
        let n = NarratorRig(lines: ["a"])
        n.script()
        n.hooks.clearsWhenDone = true
        await n.run()
        #expect(n.s.rig.engine.calls.contains("fade0.45"))
    }
    @Test func keepsDrawingByDefault() async {
        let n = NarratorRig(lines: ["a"])
        n.script()
        var kept = false
        n.hooks.onFinishedKeepingDrawing = { kept = true }
        await n.run()
        #expect(kept)
        #expect(n.s.rig.canvas.liveDrawing != nil)
    }
    @Test func contextMessages() {
        func report(_ outcome: NarrationOutcome, said: [String], unsaid: [String], gone: Bool = true) -> NarrationReport {
            var r = NarrationReport(outcome: outcome, saidLines: said, unsaidLines: unsaid, reason: nil, failure: nil, spokenFailureLine: nil)
            r.drawingGone = gone
            return r
        }
        #expect(NarrationContextMessage.text(for: report(.completed, said: ["One.", "Two."], unsaid: []))
            == "[helpii drawing] You have just drawn on the user's screen while saying: \"One. Two.\" That is finished; repeat it only if asked. The drawing remains on screen until it is cleared or the screen changes, so they can ask for changes to it.")
        #expect(NarrationContextMessage.text(for: report(.droppedBeforeFirstLine, said: [], unsaid: ["Look."]))
            == "[helpii drawing] The drawing never started because the screen changed; nothing was spoken. It was going to say: \"Look.\"")
        #expect(NarrationContextMessage.text(for: report(.droppedBeforeFirstLine, said: [], unsaid: []))
            == "[helpii drawing] The drawing never started because the screen changed; nothing was spoken.")
        let stopped = NarrationContextMessage.text(for: report(.stoppedMidway, said: ["One."], unsaid: ["Two."], gone: false))
        #expect(stopped == "[helpii drawing] While drawing on the user's screen you said: \"One.\" It halted there because the screen changed, and its on-screen marks have been removed (its cards remain). Not yet said: \"Two.\" Should the user ask you to continue, pass it to the drawing lane so the remainder is drawn over what the screen shows now.")
        let gone = NarrationContextMessage.text(for: report(.stoppedMidway, said: ["One."], unsaid: [], gone: true))
        #expect(gone == "[helpii drawing] While drawing on the user's screen you said: \"One.\" It halted there because the screen changed, and the drawing has been removed. Should the user ask you to continue, pass it to the drawing lane so the remainder is drawn over what the screen shows now.")
        #expect(NarrationContextMessage.text(for: report(.failed, said: [], unsaid: [])) == nil)
    }
}

/// The brain-lane branches and the end of the answer. Over a fake voice: they prove the logic, not real synthesis timing.
@MainActor @Suite struct NarratorBrainTurnTests {
    @Test func aBrainTurnSpeaksNoFillerWhileItWaits() async {
        let n = NarratorRig(lines: [])
        n.hooks.isBrainTurn = true
        n.s.driver.state.finished = false
        n.s.driver.state.isSearchingTheWeb = true
        n.script()
        n.s.time.at(200) {
            n.s.rig.engine.nextAnalysis = { _, _ in analysis(lines: ["real"], marks: 1) }
            if let a = n.s.rig.canvas.feed(code: "y;", done: true) { n.s.driver.state.absorb(a) }
            n.s.driver.state.finished = true
        }
        await n.run()
        #expect(!n.voice.spoken.contains { NarrationTiming.fillers.contains($0) || NarrationTiming.webSearchFillers.contains($0) || $0 == NarrationTiming.pacingFiller })
    }

    @Test func aBrainTurnThatAsksForFillersSaysOne() async {
        let n = NarratorRig(lines: [])
        n.hooks.isBrainTurn = true
        n.hooks.speaksFillers = true
        n.s.driver.state.finished = false
        n.script()
        n.s.time.at(3) {
            n.s.rig.engine.nextAnalysis = { _, _ in analysis(lines: ["real"], marks: 1) }
            if let a = n.s.rig.canvas.feed(code: "y;", done: true) { n.s.driver.state.absorb(a) }
            n.s.driver.state.finished = true
        }
        await n.run()
        #expect(n.voice.spoken.first == NarrationTiming.fillers[0])
        #expect(n.voice.spoken.last == "real")
    }

    @Test func anAnswerThatStartsWithinTheWaitHasNoFiller() async {
        #expect(NarrationTiming.beforeFillerWait == 2.5)
        let n = NarratorRig(lines: [])
        n.hooks.isBrainTurn = true
        n.hooks.speaksFillers = true
        n.s.driver.state.finished = false
        n.script()
        n.s.time.at(2.4) {
            n.s.rig.engine.nextAnalysis = { _, _ in analysis(lines: ["real"], marks: 1) }
            if let a = n.s.rig.canvas.feed(code: "y;", done: true) { n.s.driver.state.absorb(a) }
            n.s.driver.state.finished = true
        }
        await n.run()
        #expect(n.voice.spoken == ["real"])
    }

    @Test func anAnswerAlreadyStreamingHasNoFillerEvenIfItsFirstLineIsSlow() async {
        let n = NarratorRig(lines: [])
        n.hooks.isBrainTurn = true
        n.hooks.speaksFillers = true
        n.s.driver.state.finished = false
        n.script()
        n.s.time.at(1) { n.s.driver.state.programSoFar = "say(\"Here" }
        n.s.time.at(5) {
            n.s.rig.engine.nextAnalysis = { _, _ in analysis(lines: ["real"], marks: 1) }
            if let a = n.s.rig.canvas.feed(code: "y;", done: true) { n.s.driver.state.absorb(a) }
            n.s.driver.state.finished = true
        }
        await n.run()
        #expect(!n.voice.spoken.contains { NarrationTiming.fillers.contains($0) })
        #expect(n.voice.spoken.last == "real")
    }

    @Test func theFillersAreTheSoftOnes() {
        #expect(NarrationTiming.fillers == ["Mm, let me see.", "One sec."])
    }

    @Test func webFillersGoRoundRobin() async {
        let n = NarratorRig(lines: [])
        n.s.driver.state.finished = false
        n.s.driver.state.isSearchingTheWeb = true
        n.script()
        n.s.time.at(2) {
            n.s.rig.engine.nextAnalysis = { _, _ in analysis(lines: ["real"], marks: 1) }
            if let a = n.s.rig.canvas.feed(code: "y;", done: true) { n.s.driver.state.absorb(a) }
            n.s.driver.state.finished = true
        }
        await n.run()
        #expect(n.voice.spoken.first == NarrationTiming.webSearchFillers[0])
    }

    @Test func aSilentMouthIsReopenedAndLineOneGoesAgainAfterSixSeconds() async {
        let n = NarratorRig(lines: ["a"])
        n.hooks.isBrainTurn = true
        n.voice.clientID = 1
        var reopenedAt: Double?
        n.voice.onReopen = { [time = n.s.time] voice in
            reopenedAt = time.now()
            voice.clientID = 2
        }
        n.voice.onSpeak = { [time = n.s.time] _, voice in
            guard voice.spoken.count == 2 else { return }
            time.at(time.now() + 0.1) {
                voice.arrivedCount += 1
                voice.beganCount += 1
            }
        }
        await n.run()
        #expect(reopenedAt.map { $0 >= 6 && $0 < 6.1 } == true)
        #expect(n.voice.spoken == ["a", "a"])
        #expect(n.s.rig.engine.calls.contains("line0"))
    }

    @Test func aSignOfLifeKeepsTheSilentMouthCheckQuiet() async {
        let n = NarratorRig(lines: ["a"])
        n.hooks.isBrainTurn = true
        n.voice.clientID = 1
        n.voice.activityMark = 1
        n.voice.onSpeak = { [time = n.s.time] _, voice in
            time.at(time.now() + 1) { voice.activityMark = 2 }
            time.at(time.now() + 8) {
                voice.arrivedCount += 1
                voice.beganCount += 1
            }
        }
        await n.run()
        #expect(n.voice.reopens == 0)
        #expect(n.voice.spoken == ["a"])
    }

    @Test func aTypedOrNonBrainTurnHasNoSilentMouthCheck() async {
        let n = NarratorRig(lines: ["a"])
        n.voice.clientID = 1
        await n.run()
        #expect(n.voice.reopens == 0)
    }

    @Test func finishWaitsForTheAudioNotTheResponses() async {
        let n = NarratorRig(lines: ["a"])
        n.script()
        n.voice.draining = 2
        var finishedAt: Double?
        n.hooks.onFinishedKeepingDrawing = { [time = n.s.time] in finishedAt = time.now() }
        n.s.time.at(5) { n.voice.draining = 0 }
        await n.run()
        #expect(finishedAt.map { $0 >= 5 + 5 * 0.04 } == true)
    }

    private func timed(_ role: String, line: Int, i: Int) -> ProgramAction {
        ProgramAction(role: role, x: 0, y: 0, r: 0, box: nil, label: nil, text: "t", line: line, i: i)
    }

    @Test func aTimedActionThatArrivesAfterItsLineStillRunsOnce() async {
        let n = NarratorRig(lines: ["a", "b"])
        n.script(delay: 0.5, length: 0.2)
        var ran: [(Int, Double)] = []
        let time = n.s.time
        n.hooks.runTimedActions = { actions in ran += actions.map { ($0.i, time.now()) } }
        var heardFirstAt = 0.0
        n.hooks.onLineHeard = { [driver = n.s.driver] k, _ in
            guard k == 0 else { return }
            heardFirstAt = time.now()
            // The piece before step 2's say belongs to beat 0, and it completes only now.
            time.at(time.now() + 0.08) { driver.state.pointers = [ProgramAction(role: "copy", x: 0, y: 0, r: 0, box: nil, label: nil, text: "t", line: 0, i: 7)] }
        }
        await n.run()
        #expect(ran.map(\.0) == [7])
        #expect((ran.first?.1 ?? 0) >= heardFirstAt)
    }

    @Test func aTimedActionNeverRunsBeforeItsLineIsHeard() async {
        let n = NarratorRig(lines: ["a", "b"])
        n.script(delay: 0.5, length: 0.2)
        n.s.driver.state.pointers = [timed("copy", line: 1, i: 3)]
        var heard: [Int] = []
        var heardWhenRun: [Int] = []
        n.hooks.onLineHeard = { k, _ in heard.append(k) }
        n.hooks.runTimedActions = { _ in heardWhenRun = heard }
        await n.run()
        #expect(heardWhenRun == [0, 1])
    }

    @Test func aTimedActionArrivingDuringTheProgramEndWaitRuns() async {
        let n = NarratorRig(lines: ["a"])
        n.script(delay: 0.1, length: 0.2)
        n.s.driver.state.finished = false
        let driver = n.s.driver
        n.hooks.onLineHeard = { [time = n.s.time] _, _ in
            time.at(time.now() + 1) { driver.state.pointers = [ProgramAction(role: "handoff", x: 0, y: 0, r: 0, box: nil, label: nil, text: "t", line: 0, i: 5)] }
            time.at(time.now() + 2) { driver.state.finished = true }
        }
        var ran: [Int] = []
        n.hooks.runTimedActions = { ran += $0.map(\.i) }
        await n.run()
        #expect(ran == [5])
    }

    @Test func actionsBeforeTheFirstLineOfTheTurnAreLeftAlone() async {
        let n = NarratorRig(lines: ["a", "b"])
        n.script(delay: 0.1, length: 0.2)
        n.s.driver.state.firstLineIndex = 1
        n.s.driver.state.pointers = [timed("copy", line: 0, i: 1), timed("copy", line: 1, i: 2)]
        var ran: [Int] = []
        n.hooks.runTimedActions = { ran += $0.map(\.i) }
        await n.run()
        #expect(ran == [2])
    }

    @Test func aClickTargetRunsAfterTheBeatsTimedActions() async {
        let n = NarratorRig(lines: ["a"])
        n.script(delay: 0.1, length: 0.2)
        n.s.driver.state.pointers = [timed("target", line: 0, i: 1), timed("tourjob", line: 0, i: 2)]
        var order: [String] = []
        n.hooks.runTimedActions = { order += $0.map(\.role) }
        n.hooks.runActions = { actions in
            order += actions.map(\.role)
            return false
        }
        await n.run()
        #expect(order == ["tourjob", "target"])
    }

    @Test func aStopWithNothingHandedAheadCutsNothing() async {
        let n = NarratorRig(lines: ["a", "b"])
        n.script()
        // A pointer on line a keeps line b from being handed ahead.
        n.s.driver.state.pointers = [ProgramAction(role: "point", x: 0, y: 0, r: 0, box: nil, label: nil, text: nil, line: 0, i: 0)]
        n.hooks.onLineHeard = { [canvas = n.s.rig.canvas] _, _ in
            canvas.endNarration(id: canvas.streamingNarrationID)
            canvas.handleStale(.windowClosed)
        }
        await n.run()
        #expect(n.voice.spoken == ["a"])
        #expect(n.voice.cuts == 0)
    }
}
