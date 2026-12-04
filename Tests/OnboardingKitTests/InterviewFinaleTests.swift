import AppKit
import Foundation
import PortraitsKit
import SwiftUI
import Testing
@testable import OnboardingKit

@Suite struct PaginationTests {
    private func pages(_ text: String) -> InterviewBubblePagination {
        var p = InterviewBubblePagination()
        p.update(with: text)
        return p
    }

    @Test func splitsSentences() {
        #expect(pages("Hello there. How are you?").bubbles == ["Hello there.", "How are you?"])
    }

    @Test func newlineSplits() {
        #expect(pages("One\n\nTwo").bubbles == ["One", "Two"])
    }

    @Test func abbreviationsDoNotSplit() {
        #expect(pages("Ask Dr. Who now.").bubbles == ["Ask Dr. Who now."])
        #expect(pages("Try e.g. this").bubbles == ["Try e.g. this"])
    }

    @Test func closingMarks() {
        #expect(pages("He said \"go.\" Then left.").bubbles == ["He said \"go.\"", "Then left."])
        #expect(InterviewBubblePagination.endsSentence("wow！"))
        #expect(InterviewBubblePagination.endsSentence("(really?)"))
        #expect(!InterviewBubblePagination.endsSentence("nope"))
    }

    @Test func incrementalEqualsWhole() {
        let text = "So, I'm here. What's next? Tell me."
        var p = InterviewBubblePagination()
        for end in 1...text.count { p.update(with: String(text.prefix(end))) }
        #expect(p == pages(text))
    }

    @Test func nonPrefixResets() {
        var p = pages("First one.")
        p.update(with: "Other text.")
        #expect(p.bubbles == ["Other text."])
    }

    @Test func audibleReveals() {
        let p = pages("One two. Three four.")
        #expect(p.bubbleStartOffsets == [0, 9])
        #expect(p.visibleBubbles(audibleCount: nil).count == 2)
        #expect(p.visibleBubbles(audibleCount: 8).count == 1)
        #expect(p.visibleBubbles(audibleCount: 9).count == 2)
    }

    @Test func fixedOpenerMakesTwoSections() {
        let bubbles = pages(InterviewSessionState.opener).bubbles
        #expect(bubbles.first?.hasPrefix("So, I'm HeyHelpii!") == true)
        #expect(bubbles.count >= 3)
        #expect(InterviewSessionState.opener.contains("\n\n"))
    }
}

@Suite struct InterviewInputTests {
    private func inputs(_ edit: (inout InterviewPageInputs) -> Void) -> InterviewPageInputs {
        var i = InterviewPageInputs()
        i.active = true
        edit(&i)
        return i
    }

    @Test func voiceStateTable() {
        #expect(inputs { _ in }.stageVoiceState == .preparing)
        #expect(inputs { $0.hasHeardFirstQuestion = true }.stageVoiceState == .idle)
        #expect(inputs { $0.voice = .listening }.stageVoiceState == .listening)
        #expect(inputs { $0.voice = .processing }.stageVoiceState == .thinking)
        #expect(inputs { $0.voice = .responding }.stageVoiceState == .speaking)
        #expect(inputs { $0.wrappingUp = true }.stageVoiceState == .thinking)
        #expect(inputs { $0.starterInFlight = true }.stageVoiceState == .thinking)
        #expect(inputs { $0.active = false; $0.hasHeardFirstQuestion = true; $0.voice = .listening }.stageVoiceState == .idle)
    }

    @Test func answerGates() {
        #expect(!inputs { _ in }.canAnswer)
        #expect(inputs { $0.hasHeardFirstQuestion = true }.canAnswer)
        #expect(!inputs { $0.hasHeardFirstQuestion = true; $0.voice = .responding }.canAnswer)
        #expect(!inputs { $0.hasHeardFirstQuestion = true; $0.wrappingUp = true }.canAnswer)
        #expect(!inputs { $0.hasHeardFirstQuestion = true; $0.stepCompleted = true }.canAnswer)
        let listening = inputs { $0.voice = .listening }
        #expect(listening.canAnswer && !listening.canType)
        #expect(listening.typedFieldOpacity == 0.62)
    }

    @Test func expanded() {
        #expect(!inputs { $0.prefersVoiceAnswer = true; $0.isTypedFocused = true }.typedExpanded)
        #expect(inputs { $0.prefersVoiceAnswer = false; $0.isTypedFocused = true }.typedExpanded)
        #expect(inputs { $0.prefersVoiceAnswer = false; $0.typedText = "a" }.typedExpanded)
        #expect(!inputs { $0.prefersVoiceAnswer = false; $0.typedText = "  " }.typedExpanded)
    }

    @Test func statusLabelPriority() {
        #expect(inputs { $0.active = false; $0.hasHeardFirstQuestion = true }.statusLabel == "You're all set")
        #expect(inputs { $0.voice = .listening }.statusLabel == "Listening… release to send")
        #expect(inputs { $0.voice = .responding }.statusLabel == "HeyHelpii is speaking…")
        #expect(inputs { $0.starterInFlight = true; $0.wrappingUp = true }.statusLabel == "Setting up your space…")
        #expect(inputs { $0.wrappingUp = true }.statusLabel == "Got it…")
        #expect(inputs { $0.voice = .processing }.statusLabel == "Thinking…")
        #expect(inputs { _ in }.statusLabel == "HeyHelpii is getting ready…")
        #expect(inputs { $0.hasHeardFirstQuestion = true; $0.holdKeys = "⌃⌥" }.statusLabel == "Hold ⌃⌥ to answer")
    }

    @Test func statusIcons() {
        #expect(inputs { $0.voice = .listening }.statusIcon == "waveform")
        #expect(inputs { $0.starterInFlight = true }.statusIcon == "sparkles")
        #expect(inputs { _ in }.statusIcon == "mic.fill")
    }

    @Test func normalizeDashes() {
        #expect(InterviewPageInputs.normalizeSpeech(" a — b–c ") == "a, b, c")
    }

    @Test func loadingAndAudible() {
        #expect(inputs { $0.hasHeardFirstQuestion = true }.isLoading)
        #expect(!inputs { $0.hasHeardFirstQuestion = true; $0.spokenText = "x" }.isLoading)
        #expect(!inputs { _ in }.showsBubbles)
        #expect(inputs { $0.spokenText = "hello"; $0.audibleCharacterCount = 3 }.audibleCount == 3)
        #expect(inputs { $0.active = false }.audibleCount == nil)
    }

    @Test func characterTable() {
        #expect(StageVoiceState.listening.stageScale == 1.06)
        #expect(StageVoiceState.speaking.stageOffset == -3)
    }

    @Test func bubbleMetrics() {
        #expect(ThoughtBubbleMetrics.compact.fontSize == 13)
        #expect(ThoughtBubbleMetrics.regular.cornerRadius == 16)
        // The first bubble of a group is rounder, with one small corner on the character's side.
        #expect(ThoughtBubbleMetrics.compact.cornerRadius == 12)
        #expect(ThoughtBubbleMetrics.compact.firstCornerRadius == 14)
        #expect(ThoughtBubbleMetrics.compact.firstAnchorRadius == 4)
    }
}

@Suite struct InterviewSessionTests {
    @Test func fourAnswers() {
        var s = InterviewSessionState()
        var last = s.recordAnswer("1")
        #expect(!last)
        #expect(s.turnNote().contains("3 questions left"))
        _ = s.recordAnswer("2")
        last = s.recordAnswer("3")
        #expect(!last)
        #expect(s.turnNote().contains("ONE question left"))
        last = s.recordAnswer("4")
        #expect(last)
        #expect(s.turnNote().contains("last answer"))
        #expect(s.aboutTheUserNote == "[About the user]\n1\n2\n3\n4")
    }

    @Test func watcherThresholds() {
        let wrap = InterviewEndWatcher.fourthAnswer
        #expect(!wrap.shouldEnd(replyDone: true, quiet: 1.4, elapsed: 2))
        #expect(wrap.shouldEnd(replyDone: true, quiet: 1.5, elapsed: 2))
        #expect(!wrap.shouldEnd(replyDone: false, quiet: 2.9, elapsed: 21))
        #expect(wrap.shouldEnd(replyDone: false, quiet: 3, elapsed: 20))
        let skip = InterviewEndWatcher.skipTool
        #expect(skip.poll == 0.25)
        #expect(skip.shouldEnd(replyDone: true, quiet: 1, elapsed: 0))
        #expect(!skip.shouldEnd(replyDone: false, quiet: 1, elapsed: 7.9))
        #expect(skip.shouldEnd(replyDone: false, quiet: 1, elapsed: 8))
    }
}

@Suite struct StarterPlanTests {
    @Test func decodesBothRoutineShapes() throws {
        let json = #"{"helpiis":[{"key":"k","name":"N","reveal_line":"L","routine":{"title":"T","task_prompt":"P","interval_minutes":60}}],"suggested_agents":[{"title":"A","agent_prompt":"x","helpii_key":"k","routine":{"title":"R","every_minutes":30}}],"agent_familiarity":"familiar","goal_line":"G"}"#
        let plan = try JSONDecoder().decode(OnboardingStarterPlanResponse.self, from: Data(json.utf8))
        #expect(plan.helpiis[0].routine?.intervalMinutes == 60)
        #expect(plan.suggestedAgents[0].routine?.intervalMinutes == 30)
        #expect(plan.userKnowsAgents)
        #expect(plan.goalLine == "G")
    }

    @Test func requestKeys() throws {
        let data = try JSONEncoder().encode(OnboardingStarterPlanRequest(interview: []))
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        #expect(Set(object.keys) == ["interview", "helpiis", "first_asks_for_helpii", "interview_saved", "jobs"])
    }

    @Test func retriesOnceAfterTwoSeconds() async {
        let clock = TestClock()
        let builder = StubPlanBuilder(failures: 1)
        let plan = await StarterPlanRunner.run(.init(interview: []), builder: builder, clock: clock)
        #expect(plan != nil)
        #expect(builder.counter.calls == 2)
        #expect(clock.sleeps == [2])
    }

    @Test func givesUpAfterTwoAttempts() async {
        let builder = StubPlanBuilder(failures: 5)
        let plan = await StarterPlanRunner.run(.init(interview: []), builder: builder, clock: TestClock())
        #expect(plan == nil)
        #expect(builder.counter.calls == 2)
    }
}

@Suite struct FinaleLogicTests {
    @Test func decisionTable() {
        let d = FinaleDecision.decide
        #expect(d(false, true, false, false, false) == .drawnTour)
        #expect(d(false, false, false, false, false) == .endPlainly)
        #expect(d(false, false, false, true, false) == .waitForPlanThenReveal)
        #expect(d(false, false, true, false, false) == .homeReveal)
        #expect(d(false, false, false, false, true) == .homeReveal)
        #expect(FinaleDecision.planWaitLimit(longLimit: true) == 180)
        #expect(FinaleDecision.planWaitLimit(longLimit: false) == 120)
    }

    @Test func noteJSON() throws {
        let empty = DrawnTourNote(notchShowcase: true, firstName: nil, talkKeys: ["control", "option"], interview: [.init(role: .user, text: "hi")], plannedCards: [])
        let object = try JSONSerialization.jsonObject(with: Data(try empty.json().utf8)) as! [String: Any]
        #expect(object["kind"] as? String == "tour_finale")
        #expect(object["user_name"] as? String == "there")
        #expect(object["talk_keys"] as? String == "control + option")
        #expect(object["planned_cards"] == nil)
        let full = DrawnTourNote(notchShowcase: false, firstName: "Ada", talkKeys: [], interview: [], plannedCards: [.init(id: "1", title: "T", description: "D", routine: .init(title: "R", every_minutes: 5))])
        #expect(try full.json().contains(#""every_minutes":5"#))
    }

    @Test func waitLoop() {
        let t0 = Date(timeIntervalSince1970: 0)
        var loop = DrawnTourWaitLoop(startedAt: t0)
        do { let a = loop.tick(now: t0, liveDrawing: true, streaming: true, voiceIdle: false); #expect(a == nil) }
        // A voice state that holds clears the 0.6 s timer, so a turn still speaking never ends here.
        do { let a = loop.tick(now: t0.addingTimeInterval(1), liveDrawing: true, streaming: false, voiceIdle: false); #expect(a == nil) }
        do { let a = loop.tick(now: t0.addingTimeInterval(5), liveDrawing: true, streaming: false, voiceIdle: false); #expect(a == nil) }
        do { let a = loop.tick(now: t0.addingTimeInterval(5.5), liveDrawing: true, streaming: false, voiceIdle: true); #expect(a == nil) }
        do { let a = loop.tick(now: t0.addingTimeInterval(6.1), liveDrawing: true, streaming: false, voiceIdle: true); #expect(a == .finished) }

        var none = DrawnTourWaitLoop(startedAt: t0)
        do { let a = none.tick(now: t0, liveDrawing: false, streaming: false, voiceIdle: true); #expect(a == nil) }
        do { let a = none.tick(now: t0.addingTimeInterval(0.6), liveDrawing: false, streaming: false, voiceIdle: true); #expect(a == .noDrawing) }

        var slow = DrawnTourWaitLoop(startedAt: t0)
        do { let a = slow.tick(now: t0.addingTimeInterval(180), liveDrawing: true, streaming: true, voiceIdle: false); #expect(a == .narrationTimeout) }
    }

    @Test func jobArtAndDecode() throws {
        let json = #"{"title":"Find a flight","pitch":"cheap","new_helpii":{"name":"Fly"},"helpii_slug":"s"}"#
        let job = try JSONDecoder().decode(TourJob.self, from: Data(json.utf8))
        #expect(job.artGroup == .travel)
        #expect(job.newHelpii?.name == "Fly")
        #expect(job.key.hasPrefix("tour-job:"))
        #expect(TourJob(title: "Plan agenda").artGroup == .meetings)
        #expect(TourJob(title: "Zzz").artGroup == nil)
    }

    @Test func cardLayout() {
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 100, height: 100)
        #expect(TourCardLayout.hostedSize(cardSize: size) == CGSize(width: 112, height: 112))
        let first = TourCardLayout.origin(index: 0, cardSize: size, visibleFrame: frame)
        let second = TourCardLayout.origin(index: 1, cardSize: size, visibleFrame: frame)
        #expect(abs(first.x - 854) < 1e-9)
        #expect(abs((first.y - second.y) - 84) < 1e-9)
    }

    @Test func deck() {
        var deck = TourJobDeck()
        let job = TourJob(title: "A")
        let placed = deck.place(job)
        #expect(placed == 0)
        let t = Date(timeIntervalSince1970: 0)
        let toasts = [0, 3.9, 4].map { deck.clickDuringTour(key: job.key, now: t.addingTimeInterval($0)) }
        #expect(toasts == [true, false, true])
        #expect(deck.parkUnstarted() == [job])
        let starts = [deck.start(key: job.key), deck.start(key: job.key)]
        #expect(starts == [true, false])
        #expect(deck.parkUnstarted().isEmpty)
    }

    @Test func revealBeats() {
        let beats = RevealBeat.plan(starterNames: ["X", "Y"], extraCount: 2, helpiis: [(slug: "m", name: "Maker", revealLine: "Hi.")])
        #expect(beats.map(\.key) == ["opener", "intro", "helpii:m", "ending"])
        #expect(beats.map(\.wait) == [12, 30, 12, 45])
        #expect(beats[0].opensNotch && beats[3].foldsNotch)
        #expect(beats[1].fallback.hasPrefix("Arslan made X and Y, which everyone starts with."))
        #expect(beats[1].fallback.hasSuffix("And I made 2 more just for you."))
        #expect(beats[2].fallback == "Maker. Hi.")
        #expect(RevealBeat.plan(starterNames: [], extraCount: 0, helpiis: [])[1].fallback.hasPrefix("Helpiis are AI agents"))
    }
}

@MainActor @Suite struct ControllerTests {
    /// The controller holds its host weakly, as the app's owner does; tests that ignore the host must keep it alive.
    private static var keptHosts: [TourHost] = []

    private func make(failures: Int = 0) -> (OnboardingTourController, TourHost, MemoryDefaults, TestClock) {
        let host = TourHost()
        Self.keptHosts.append(host)
        let defaults = MemoryDefaults()
        let clock = TestClock()
        let tour = OnboardingTourController(host: host, defaults: defaults, clock: clock, planBuilder: StubPlanBuilder(failures: failures))
        return (tour, host, defaults, clock)
    }

    private func startRun(_ tour: OnboardingTourController) {
        tour.presentInvite()
        tour.start()
    }

    private func toInterview(_ tour: OnboardingTourController) {
        startRun(tour)
        tour.advance(from: .micCheck)
        tour.advance(from: .voiceHello)
    }

    @Test func startReachesMic() {
        let (tour, host, _, _) = make()
        startRun(tour)
        #expect(tour.machine.runningStep == .micCheck)
        #expect(host.effects.contains(.showTourWindow))
        #expect(host.effects.contains(.chime(.textOpen, volume: 0.35)))
    }

    @Test func suppressedWindowEnds() {
        let (tour, host, defaults, _) = make()
        host.windowOK = false
        startRun(tour)
        #expect(tour.machine.phase == .inactive)
        #expect(defaults.object(forKey: OnboardingDefaultsKey.tutorialCompletedAt) != nil)
    }

    @Test func skipStoresSecondsSince1970() {
        let (tour, _, defaults, clock) = make()
        startRun(tour)
        tour.skip()
        #expect(defaults.object(forKey: OnboardingDefaultsKey.tutorialCompletedAt) as? Double == clock.now().timeIntervalSince1970)
    }

    @Test func autoAdvanceFiresOnlyIfStillOnStep() async {
        let (tour, _, _, clock) = make()
        startRun(tour)
        _ = tour.machine
        tour.advance(from: .micCheck)
        tour.advance(from: .voiceHello)
        tour.advance(from: .helpiiInterview)
        tour.advance(from: .drawDemo)
        #expect(tour.pushToTalkStart())
        tour.turnEnded()
        await tour.settle()
        #expect(tour.machine.runningStep == .helpiiDrive)
        #expect(clock.sleeps.contains(1.6))
    }

    @Test func interviewFourAnswersBuildsPlan() async {
        let (tour, host, _, _) = make()
        toInterview(tour)
        #expect(host.opener == InterviewSessionState.opener)
        #expect(tour.interview.active)
        tour.interviewSpoken("hi", audible: 2)
        #expect(tour.interview.hasHeardFirstQuestion)
        for text in ["a", "b", "c", "d"] {
            tour.interview.typedText = text + " "
            tour.submitTypedAnswer()
        }
        #expect(host.answers.count == 4)
        #expect(host.answers[0].0 == "a")
        #expect(tour.interview.wrappingUp)
        await tour.settle()
        #expect(!tour.interview.active)
        #expect(tour.planBuilt && !tour.planInFlight)
        #expect(tour.machine.completed.contains(.helpiiInterview))
        #expect(tour.isRevealed)
        #expect(tour.foundedSlugs == ["maker"])
        #expect(tour.goalLine == "Ship it")
        #expect(tour.userKnowsAgents)
        #expect(tour.revealLinesBySlug["maker"] == "I build things.")
        #expect(host.effects.contains(.chime(.agentDone, volume: 0.35)))
    }

    @Test func emptyAnswerIgnored() {
        let (tour, host, _, _) = make()
        toInterview(tour)
        tour.interview.typedText = "   "
        tour.submitTypedAnswer()
        #expect(host.answers.isEmpty)
    }

    @Test func skipToolAdvances() async {
        let (tour, _, _, _) = make()
        toInterview(tour)
        tour.interview.typedText = "only"
        tour.submitTypedAnswer()
        #expect(tour.skipInterviewTool())
        await tour.settle()
        #expect(tour.machine.runningStep == .drawDemo)
        #expect(tour.planBuilt)
    }

    @Test func skipToolRefusedOutsideInterview() {
        let (tour, _, _, _) = make()
        startRun(tour)
        #expect(!tour.skipInterviewTool())
    }

    @Test func leavingWithoutAnswersMakesNoPlan() async {
        let (tour, _, _, _) = make()
        toInterview(tour)
        tour.advance(from: .helpiiInterview)
        await tour.settle()
        #expect(!tour.interview.active)
        #expect(!tour.planInFlight && !tour.planBuilt)
    }

    @Test func greetingFiresOnce() {
        let (tour, _, _, _) = make()
        toInterview(tour)
        tour.interviewVoiceChanged(.responding)
        tour.interviewVoiceChanged(.idle)
        tour.interviewVoiceChanged(.responding)
        #expect(tour.greetingReactionID == 1)
    }

    @Test func plainFinaleEndsFinished() async {
        let (tour, host, _, _) = make()
        startRun(tour)
        _ = tour.jumpForTest(.finale)
        tour.continuePressed()
        #expect(tour.machine.phase == .inactive)
        #expect(host.effects.contains(.chime(.agentDone, volume: 0.4)))
    }

    @Test func drawnTourRunsWhenAnswered() async {
        let (tour, host, _, _) = make()
        toInterview(tour)
        tour.interview.typedText = "hello"
        tour.submitTypedAnswer()
        _ = tour.jumpForTest(.finale)
        await tour.settle()
        host.tourSnapshots = [(true, true, false), (true, false, false), (true, false, false), (true, false, false), (true, false, false), (true, false, false), (true, false, false)]
        tour.continuePressed()
        #expect(tour.machine.sendOffInProgress)
        #expect(host.effects.contains(.chime(.textOpen, volume: 0.4)))
        #expect(host.fades.contains { $0.0 && $0.1 == 1.25 })
        await tour.settle()
        #expect(host.drawnNote?.contains("tour_finale") == true)
        #expect(host.tourOutcome == .finished)
        #expect(tour.machine.phase == .inactive)
        #expect(!tour.machine.sendOffInProgress)
        #expect(host.effects.contains(.revealFinished(flag: false)))
    }

    @Test func homeRevealWithCast() async {
        let (tour, host, _, _) = make()
        host.cast = true
        startRun(tour)
        _ = tour.jumpForTest(.finale)
        tour.continuePressed()
        await tour.settle()
        #expect(host.spokenBeats == ["opener", "intro", "ending"])
        #expect(host.openCount == 1 && host.foldCount == 1)
        #expect(host.effects.contains(.cursorBubble("(^_^) hold control + option and ask me something.", duration: 25)))
        #expect(tour.machine.phase == .inactive)
    }

    @Test func drawStagePresentsCompletesAndAdvances() async {
        let (tour, host, _, clock) = make()
        startRun(tour)
        _ = tour.jumpForTest(.drawDemo)
        var live = DrawStageSnapshot()
        live.liveDrawingVisible = true
        live.voiceIdle = false
        live.narrationAudioEndsAt = clock.now().addingTimeInterval(0.5)
        live.latestLineReleasedAt = clock.now().addingTimeInterval(1)
        host.snapshot = live
        #expect(tour.pushToTalkStart())
        await tour.settle()
        #expect(host.fades.first?.1 == 0.45)
        #expect(host.fades.last?.0 == false)
        #expect(tour.machine.completed.contains(.drawDemo))
        #expect(tour.machine.runningStep == .drawToAsk)
    }

    @Test func drawStageNeverPresentingRestoresPanelOnly() async {
        let (tour, host, _, _) = make()
        startRun(tour)
        _ = tour.jumpForTest(.drawDemo)
        var live = DrawStageSnapshot()
        live.liveDrawingVisible = true
        live.voiceIdle = false
        var done = live
        done.narrationAudioEndsAt = Date(timeIntervalSince1970: 0)
        done.latestLineReleasedAt = Date(timeIntervalSince1970: 1_000_000)
        host.drawSnapshots = [live, done]
        host.snapshot = done
        #expect(tour.pushToTalkStart())
        await tour.settle()
        // The latest line is far in the future, so the 240 s limit ends the loop unpresented and the panel returns.
        #expect(host.fades.first?.1 == 0.45)
        #expect(host.fades.last?.0 == false)
        #expect(tour.machine.runningStep == .drawDemo)
    }

    @Test func composerTurnEndAdvances() async {
        let (tour, host, _, _) = make()
        startRun(tour)
        _ = tour.jumpForTest(.textMode)
        tour.turnEnded()
        await tour.settle()
        #expect(tour.machine.runningStep == .dictation)
        #expect(host.effects.contains(.cursorBubble(OnboardingTutorialStep.textMode.completionLine!, duration: 2.5)))
    }

    @Test func composerAutoDismissRuns() async {
        let (tour, host, _, _) = make()
        startRun(tour)
        _ = tour.jumpForTest(.textMode)
        tour.composerOpened()
        await tour.settle()
        #expect(host.effects.contains(.closeComposer))
        #expect(tour.machine.runningStep == .dictation)
    }

    @Test func revealDoubleEscapeAborts() async {
        let (tour, host, _, _) = make()
        host.cast = true
        startRun(tour)
        _ = tour.jumpForTest(.finale)
        tour.continuePressed()
        tour.revealEscapePressed()
        tour.revealEscapePressed()
        #expect(tour.revealAborted)
        await tour.settle()
        #expect(!host.effects.contains { if case .cursorBubble(let text, _) = $0 { return text.hasPrefix("(^_^)") } else { return false } })
    }
}

extension OnboardingTourController {
    /// Hidden developer jump, used to place tests on a step.
    func jumpForTest(_ step: OnboardingTutorialStep) -> Bool {
        run(testDebugJump(step))
        return true
    }
}

@MainActor final class DriveHost: OnboardingDriveHost {
    var overlay = 0
    var chimes: [OnboardingChime] = []
    var lines: [String] = []
    var typed = ""
    var sounds: [String] = []
    var position = CGPoint.zero
    var events: [String] = []
    func beginTakeOverOverlay(status: String) { overlay += 1 }
    func setTakeOverStatus(_ status: String) { statuses.append(status) }
    func endTakeOverOverlay() { overlay -= 1 }
    func chime(_ chime: OnboardingChime, volume: Float) { chimes.append(chime) }
    func playSound(named name: String, volume: Float) { sounds.append(name) }
    var order: [String] = []
    var statuses: [String] = []
    var limits: [Double] = []
    func speak(_ line: String, limit: Double) async {
        lines.append(line)
        limits.append(limit)
        order.append("speak")
    }
    func waitForVoiceIdle(limit: Double) async { order.append("idle \(limit)") }
    func beginInputHold() { order.append("hold") }
    func moveCursor(to point: CGPoint) { position = point }
    func cursorPosition() -> CGPoint { position }
    func click(at point: CGPoint) {}
    func typeCharacter(_ character: Character) { typed.append(character) }
    func rect(forTarget id: String) -> CGRect? { CGRect(x: 100, y: 100, width: 10, height: 10) }
    func event(_ event: OnboardingEvent) { events.append(event.name) }
}

@MainActor @Suite struct DriveTests {
    @Test func easeCurve() {
        #expect(OnboardingDriveDemo.ease(0) == 0)
        #expect(OnboardingDriveDemo.ease(0.25) == 0.0625)
        #expect(OnboardingDriveDemo.ease(0.5) == 0.5)
        #expect(OnboardingDriveDemo.ease(0.75) == 0.9375)
        #expect(OnboardingDriveDemo.ease(1) == 1)
    }

    @Test func scriptFillsRowsAndTicksTwo() async {
        let host = DriveHost()
        let demo = OnboardingDriveDemo(host: host, clock: TestClock())
        var finished: Bool?
        demo.onFinished = { finished = $0 }
        demo.start(firstName: "Ada")
        await demo.waitUntilFinished()
        #expect(demo.state == .done)
        #expect(demo.rows == OnboardingDriveDemo.rowTexts)
        #expect(demo.checks == [true, true, false])
        #expect(host.lines.first == "Okay Ada, the mouse is mine for a moment. Just watch.")
        #expect(host.lines.last == OnboardingDriveDemo.endLine)
        #expect(host.sounds == ["copy-tick", "copy-tick"])
        #expect(host.chimes == [.agentLaunch, .agentDone])
        #expect(host.overlay == 0)
        #expect(finished == false)
    }

    @Test func theIntroIsHeardOutBeforeTheHoldAndTheStatusFollowsTheLines() async {
        let host = DriveHost()
        let demo = OnboardingDriveDemo(host: host, clock: TestClock())
        demo.start(firstName: nil)
        await demo.waitUntilFinished()
        #expect(Array(host.order.prefix(3)) == ["speak", "idle 5.0", "hold"])
        #expect(host.limits.allSatisfy { $0 == 1.6 })
        #expect(host.statuses == ["Taking over your mouse"] + OnboardingDriveDemo.rowLines + [OnboardingDriveDemo.tickLine, "Done"])
    }

    @Test func aProgramsNewHelpiiDecodes() throws {
        for key in ["newHelpii", "new_helpii"] {
            let json = #"{"title":"T","\#(key)":{"name":"Scout","role":"r"}}"#
            let job = try JSONDecoder().decode(TourJob.self, from: Data(json.utf8))
            #expect(job.newHelpii?.name == "Scout")
        }
    }

    @Test func escapeHandsBack() async {
        let host = DriveHost()
        let demo = OnboardingDriveDemo(host: host, clock: TestClock())
        var finished: Bool?
        demo.onFinished = { finished = $0 }
        demo.start(firstName: nil)
        demo.escape()
        await demo.waitUntilFinished()
        #expect(demo.state == .handedBack)
        #expect(host.chimes.contains(.agentClose))
        #expect(finished == true)
        #expect(host.overlay <= 0)
    }

    @Test func introWithoutName() {
        #expect(OnboardingDriveDemo.introLine(firstName: nil) == "Okay, the mouse is mine for a moment. Just watch.")
    }
}

private final class SilentMic: MicLevelSource {
    func start(deviceID: String?, onLevel: @escaping @Sendable (Double, Double) -> Void) {}
    func stop() {}
}

/// Offscreen layout only: hosting views are never placed in a window.
@MainActor @Suite struct LayoutTests {
    private func fit<V: View>(_ view: V) -> CGSize {
        let host = NSHostingView(rootView: view)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    @Test func keycapSizes() {
        for size in TutorialKeyCap.CapSize.allCases {
            let s = fit(TutorialKeyCap(symbol: "⌃", name: "control", isPressed: false, accent: .blue, size: size))
            #expect(s == CGSize(width: size.side, height: size.side))
        }
    }

    @Test func meterHasSixteenBars() {
        let view = TutorialMicLevelMeterView(frame: CGRect(x: 0, y: 0, width: 234, height: 132))
        #expect(view.barLayers.count == 16)
        #expect(view.barLayers[0].cornerRadius == 4.5)
        view.update(level: 1)
        #expect(view.barLayers[7].bounds.height > 100)
        view.update(level: 0)
        #expect(view.barLayers[7].bounds.height == 26)
    }

    private func tourView(_ tour: OnboardingTourController) -> some View {
        OnboardingTutorialView(
            tour: tour, mic: TutorialMicLevelMonitor(source: SilentMic()), modifiers: HelpiiModifierFlagsChangeMonitor(),
            drive: nil, environment: TourPageEnvironment(accent: .blue, accentCG: NSColor.blue.cgColor, microphoneName: "Built-in"),
            interviewAppearance: InterviewAppearanceSource(appearance: OverlayCursorColorChoice.blue.classicAppearance)
        )
    }

    @Test func tourWindowWidthPerStep() {
        let host = TourHost()
        let tour = OnboardingTourController(host: host, defaults: MemoryDefaults(), clock: TestClock(), planBuilder: StubPlanBuilder())
        tour.presentInvite()
        tour.start()
        for step in [OnboardingTutorialStep.micCheck, .speakerCheck, .voiceHello, .drawDemo, .drawToAsk, .textMode, .dictation, .finale] {
            _ = tour.jumpForTest(step)
            #expect(fit(tourView(tour)).width == 650, "step \(step)")
        }
        _ = tour.jumpForTest(.helpiiInterview)
        #expect(fit(tourView(tour)).width == 800)
    }

    /// The interview's stage keeps room for its tallest pile of bubbles, and with the header above it the page still
    /// fits the area the tour window gives a step.
    @Test func interviewStepFitsItsPage() {
        let host = TourHost()
        let tour = OnboardingTourController(host: host, defaults: MemoryDefaults(), clock: TestClock(), planBuilder: StubPlanBuilder())
        tour.presentInvite()
        tour.start()
        _ = tour.jumpForTest(.helpiiInterview)
        let pageWidth = TourWindowMetrics.width(step: .helpiiInterview) - OnboardingStyle.railWidth - 2 * TourWindowMetrics.outerPadding
        #expect(InterviewStageMetrics.stageWidth <= pageWidth)
        #expect(InterviewStageMetrics.height == 328)
        let page = OnboardingInterviewStepPage(
            tour: tour, appearance: InterviewAppearanceSource(appearance: OverlayCursorColorChoice.blue.classicAppearance), accent: .blue)
        let size = fit(page.frame(width: pageWidth))
        #expect(size.height >= InterviewStageMetrics.height)
        #expect(size.height <= TourWindowMetrics.pageHeight(step: .helpiiInterview))
    }

    /// The welcome page, the model setup, the "how did you find this" page and the colour page are all one width.
    @Test func introWidth() {
        for step in 0..<4 {
            var flow = PreSignInIntroFlow()
            if step > 0 { flow.begin() }
            if step > 1 { flow.continueFromModel(); flow.continueFromVoice() }
            if step > 2 { _ = flow.pick(.x); flow.channelAdvanceFired() }
            let model = PreSignInIntroViewModel(flow: flow, clock: TestClock())
            #expect(fit(PreSignInIntroModalView(model: model, colors: [.red, .blue], accent: .blue)).width == 600, "step \(step)")
        }
    }

    @Test func inviteSizes() {
        #expect(NotchTutorialInviteSurface.size(mode: .invite, showsContinue: true, closedWidth: 200, top: 32) == CGSize(width: 480, height: 166))
        #expect(NotchTutorialInviteSurface.size(mode: .resume, showsContinue: false, closedWidth: 300, top: 32) == CGSize(width: 540, height: 102))
        let surface = NotchTutorialInviteSurface(mode: .resume, showsContinueCTA: false) {}
        #expect(surface.title == "Tour in progress")
        #expect(surface.subtitle == "Pick up where you left off.")
        // The invite is a title and a button, with no line under the title.
        #expect(NotchTutorialInviteSurface(mode: .invite) {}.subtitle == nil)
        #expect(fit(surface).height > 0)
        // Each form fits the content height its size allows: 108 with a button, 44 without.
        #expect(fit(NotchTutorialInviteSurface(mode: .invite) {}).height <= 108)
        #expect(fit(NotchTutorialInviteSurface(mode: .resume) {}).height <= 108)
        #expect(fit(surface).height <= 44)
    }

    @Test func noPermissionCardViewCrashes() {
        var machine = PermissionFlowMachine()
        machine.apply(.openedSystemSettings, to: .microphone)
        let surface = NotchOnboardingCardSurface(block: .permission(.microphone), permissionCard: machine.card)
        #expect(fit(surface).width > 0)
        // The strip is "Step 1 of 4", then four segments of 20 by 3 points, 3 apart.
        #expect(fit(PermissionStepBar(active: 1, total: 4)) == CGSize(width: 4 * 20 + 3 * 3, height: 3))
        #expect(fit(PermissionStepProgressStrip(active: 1, total: 4)).width > 4 * 20 + 3 * 3)
    }

    /// The notch is 440 by 202 points with a card on show. Less its own insets and the row of buttons above the card,
    /// that leaves a card 404 by 152.
    @Test func permissionCardsFitTheNotch() {
        let kinds = PermissionKind.allCases
        for (index, kind) in kinds.enumerated() {
            for status in PermissionStatus.allCases where status != .granted {
                var statuses: [PermissionKind: PermissionStatus] = [:]
                for earlier in kinds.prefix(index) { statuses[earlier] = .granted }
                statuses[kind] = status
                let machine = PermissionFlowMachine(statuses: statuses)
                let surface = NotchOnboardingCardSurface(block: .permission(kind), permissionCard: machine.card)
                #expect(fit(surface.frame(width: 404)).height <= 152, "\(kind) \(status)")
            }
        }
        // A permission just granted shows its badge where the button was.
        var granted = PermissionFlowMachine()
        granted.apply(.alreadyGranted, to: .microphone)
        #expect(granted.card?.showsSuccessTreatment == true)
        #expect(fit(NotchOnboardingCardSurface(block: .permission(.microphone), permissionCard: granted.card).frame(width: 404)).height <= 152)
        for block in [NotchOnboardingBlock.signedOut, .permissionIntro, .meetHelpii] {
            #expect(fit(NotchOnboardingCardSurface(block: block).frame(width: 404)).height <= 152, "\(block)")
        }
    }

    @Test func copy() {
        let shortcuts = TourShortcuts()
        #expect(TourCopy.body(.textMode, shortcuts: shortcuts) == "Double-tap control to type instead.")
        var press = shortcuts
        press.textIsDoubleTap = false
        press.textDisplay = "⌘K"
        #expect(TourCopy.body(.textMode, shortcuts: press) == "Press ⌘K to type instead.")
        // A step's line names the keys to hold and stays short; the mic tip is behind the info button.
        #expect(TourCopy.body(.voiceHello, shortcuts: shortcuts) == "Hold Control + Option, say hi, then let go.")
        #expect(TourCopy.body(.dictation, shortcuts: shortcuts).hasPrefix("Hold fn and speak."))
        for step in OnboardingTutorialStep.allCases {
            #expect(TourCopy.body(step, shortcuts: shortcuts).split(separator: " ").count <= 12, "step \(step)")
        }
        #expect(TourCopy.info(.micCheck)?.contains("Bluetooth") == true)
        #expect(TourCopy.info(.voiceHello) == nil)
        #expect(TourCopy.voiceLine(firstName: nil) == "My name is [your name]")
        #expect(TourCopy.status(voice: .listening, completed: false) == "listening…")
        #expect(TourCopy.status(voice: .listening, completed: true) == "")
    }
}

@Suite struct InterviewStatusIndicatorTests {
    private func inputs(_ edit: (inout InterviewPageInputs) -> Void) -> InterviewPageInputs {
        var i = InterviewPageInputs()
        i.active = true
        i.hasHeardFirstQuestion = true
        edit(&i)
        return i
    }

    @Test func voiceStatesUseBarsAndDots() {
        #expect(inputs { $0.voice = .listening }.statusIndicator == .bars(isEnergetic: false))
        #expect(inputs { $0.voice = .responding }.statusIndicator == .bars(isEnergetic: true))
        #expect(inputs { $0.voice = .processing }.statusIndicator == .dots)
        #expect(inputs { $0.hasHeardFirstQuestion = false }.statusIndicator == .dots)
    }

    @Test func otherStatesKeepTheSymbol() {
        #expect(inputs { _ in }.statusIndicator == .symbol("mic.fill"))
        #expect(inputs { $0.starterInFlight = true }.statusIndicator == .symbol("sparkles"))
        #expect(inputs { $0.wrappingUp = true }.statusIndicator == .symbol("checkmark.circle"))
    }
}
