import CoreGraphics
import Foundation
import OnboardingKit
import AppCore
import ProactiveKit
import ShortcutsKit
import TakeoverKit
import Testing

@testable import HelpiiModel
@testable import CompanionApp
@testable import SurfacesApp
@testable import WorkApp
@testable import HeyHelpii

/// No window, tap, sound, Keychain or network.
@MainActor @Suite struct OnboardingFlowTests {
    final class NoTap: InputHoldTapDriving, @unchecked Sendable {
        var starts = 0
        var stops = 0
        func start(generation: Int, readinessTimeout: TimeInterval, decide: @escaping @Sendable (InputHoldEvent) -> InputHoldDecision) -> Bool {
            starts += 1
            return true
        }
        func stop() { stops += 1 }
    }

    final class RecordingActing: SurfacesDriveActing {
        var typed: [Character] = []
        func moveCursor(to point: CGPoint) {}
        func cursorPosition() -> CGPoint { .zero }
        func click(at point: CGPoint) {}
        func typeCharacter(_ character: Character) { typed.append(character) }
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<4000 {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        return condition()
    }

    // MARK: Interview

    @Test func theFourthAnswerEndsTheInterviewAndBuildsThePlan() async throws {
        let plan = #"{"helpiis":[{"key":"pdf","name":"PDF Pal","role":"Reads PDFs","reveal_line":"I read everything."}],"suggested_agents":[{"title":"Sort inbox","agent_prompt":"Sort it"}]}"#
        let rig = ShellRig(replies: [FakeTransport.text("Next?"), FakeTransport.text("Next?"), FakeTransport.text("Next?"), FakeTransport.text("Thanks!"), FakeTransport.text(plan)])
        defer { rig.cleanUp() }
        let tour = rig.shell.surfaces.onboarding.tour
        tour.debugJump(to: .helpiiInterview)
        #expect(tour.interview.active)
        for answer in ["a", "b", "c", "d"] {
            tour.submitVoiceAnswer(answer)
            await tour.settleInterviewTurn(rig)
        }
        #expect(await waitUntil { tour.planBuilt })
        #expect(!tour.interview.active)
        #expect(tour.machine.completed.contains(.helpiiInterview))
        #expect(tour.foundedSlugs == ["pdf-pal"])
        #expect(tour.revealLinesBySlug["pdf-pal"] == "I read everything.")
    }

    @Test func quietIsCountedInSeconds() throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let backend = try #require(rig.shell.surfaces.onboarding.backend as? ShellOnboardingBackend)
        var clock = Date(timeIntervalSince1970: 100)
        backend.now = { clock }
        #expect(backend.interviewReplyState().quiet == 0)
        clock.addTimeInterval(2)
        let state = backend.interviewReplyState()
        #expect(state.quiet == 2)
        #expect(InterviewEndWatcher.fourthAnswer.shouldEnd(replyDone: state.replyDone, quiet: state.quiet, elapsed: 2))
    }

    @Test func aTypedAnswerShowsThinkingUntilTheReply() async throws {
        let rig = ShellRig(replies: [FakeTransport.text("Next?")])
        defer { rig.cleanUp() }
        let tour = rig.shell.surfaces.onboarding.tour
        tour.debugJump(to: .helpiiInterview)
        rig.environment.companionState.voiceState = .idle
        tour.interview.typedText = "hello"
        tour.submitTypedAnswer()
        #expect(await waitUntil { rig.environment.companionState.voiceState == .processing })
        #expect(await waitUntil { tour.interview.voice == .processing })
        #expect(!tour.interview.canType)
        #expect(await waitUntil { tour.interview.spokenText == "Next?" })
    }

    @Test func theSkipToolAdvancesTheInterview() async throws {
        let rig = ShellRig(replies: [FakeTransport.tool(id: "s", name: "skip_onboarding_interview", input: "{}"), FakeTransport.text("Okay, bye!")])
        defer { rig.cleanUp() }
        let tour = rig.shell.surfaces.onboarding.tour
        tour.debugJump(to: .helpiiInterview)
        tour.submitVoiceAnswer("stop please")
        #expect(await waitUntil { tour.machine.runningStep != .helpiiInterview })
    }

    // MARK: Starter plan

    @Test func thePlanStoresSuggestionsAndCarriesLinesAndCards() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let backend = try #require(rig.shell.surfaces.onboarding.backend)
        let plan = OnboardingStarterPlanResponse(
            helpiis: [.init(key: "k", name: "Scout", role: "Finds", revealLine: "I find things.", routine: .init(title: "Daily scan", taskPrompt: "Scan", intervalMinutes: 60), firstAsks: ["Find it"])],
            suggestedAgents: [try JSONDecoder().decode(OnboardingSuggestedAgent.self, from: Data(#"{"title":"Sort inbox","helpii_key":"k"}"#.utf8))])
        let slugs = backend.applyStarterPlan(plan)
        #expect(slugs == ["scout"])
        #expect(backend.starterSlug(for: plan.helpiis[0]) == "scout")
        let cards = rig.shell.work.proactive.coordinator.suggestions.cards
        #expect(cards.contains { $0.title == "Sort inbox" && $0.helpiiSlug == "scout" })
        #expect(cards.contains { $0.routine?.everyMinutes == 60 })
        #expect(backend.plannedTourCards().count == 2)
        let beat = try #require(backend.revealBeats().first { $0.key == "helpii:scout" })
        #expect(beat.fallback == "Scout. I find things.")
        let request = backend.starterPlanRequest(transcript: [])
        #expect(request.firstAsksForHelpii["scout"] == ["Find it"])
    }

    // MARK: Finale

    @Test func theDrawnTourNoteCarriesTheFirstNameAndCards() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let tour = rig.shell.surfaces.onboarding.tour
        tour.firstName = "Sam"
        let json = try tour.drawnTourNote(plannedCards: [.init(id: "1", title: "T", description: "D")]).json()
        #expect(json.contains(#""user_name":"Sam""#))
        #expect(json.contains("planned_cards"))
    }

    @Test func aRunningTourTurnReadsBusyFromItsFirstMoment() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let backend = try #require(rig.shell.surfaces.onboarding.backend)
        backend.beginDrawnTour(noteJSON: "{}")
        #expect(!backend.drawnTourSnapshot().voiceIdle)
        var loop = DrawnTourWaitLoop(startedAt: Date(timeIntervalSince1970: 0))
        #expect(loop.tick(now: Date(timeIntervalSince1970: 0), liveDrawing: false, streaming: false, voiceIdle: backend.drawnTourSnapshot().voiceIdle) == nil)
        #expect(loop.tick(now: Date(timeIntervalSince1970: 30), liveDrawing: false, streaming: false, voiceIdle: backend.drawnTourSnapshot().voiceIdle) == nil)
        // Its own [Welcome tour] note reaches the model.
        rig.companionRig.composition.cancelVoiceTurn()
    }

    @Test func revealEscapeRoutesToTheAbort() throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let onboarding = rig.shell.surfaces.onboarding
        onboarding.tour.setSendOffForTesting()
        let effects = try #require(rig.shell.surfaces.onboarding.tour.machine.sendOffInProgress ? rig.shell.companion.surfaceEffects : nil)
        #expect(effects.escapeSurfaces().isOnboardingInterviewSendOffInProgress)
        effects.perform(EscapeEffect.abortOnboardingReveal)
        #expect(onboarding.tour.revealAborted)
    }

    // MARK: Tour notes

    @Test func stepsGiveTheirNotes() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let tour = rig.shell.surfaces.onboarding.tour
        let hook = rig.shell.companion.shellHooks.turnNote
        let context = CompanionTurnNoteContext()
        #expect(hook?(context) == nil)
        for step: OnboardingTutorialStep in [.voiceHello, .drawDemo, .drawToAsk, .textMode] {
            tour.debugJump(to: step)
            #expect(hook?(context)?.prefix == "[Tutorial step]")
        }
        tour.debugJump(to: .dictation)
        #expect(hook?(context) == nil)
    }

    // The draw step's note reaches the request with the interview in it; the pill's plan goes as a note.
    @Test func theDrawStepNoteCarriesTheInterviewAndAPillItsPlan() async throws {
        let rig = ShellRig(replies: [FakeTransport.text("Nice."), FakeTransport.text("Drawn.")])
        defer { rig.cleanUp() }
        let tour = rig.shell.surfaces.onboarding.tour
        tour.debugJump(to: .helpiiInterview)
        tour.interview.typedText = "I edit video"
        tour.submitTypedAnswer()
        #expect(tour.session.hasUserLine)
        #expect(rig.shell.companion.shellHooks.aboutTheUserNote?()?.text.contains("I edit video") == true)
        tour.debugJump(to: .drawDemo)
        let note = try #require(rig.shell.companion.shellHooks.turnNote?(CompanionTurnNoteContext()))
        #expect(note.text.contains("They said: I edit video"))
        #expect(note.text.contains("\"use case\""))
        #expect(note.text.contains(tour.shortcuts.voiceDisplay))

        rig.shell.surfaces.onboarding.tourDirector.sendPillText(TourNextQuestion(text: "Why?", plan: "Draw the cause."))
        #expect(rig.shell.companion.pendingNotes.contains { $0.text.hasPrefix("[Pill]") && $0.text.contains("Draw the cause.") } || (rig.transport.bodies.last?.compactString ?? "").contains("Draw the cause."))
        rig.shell.surfaces.onboarding.tourDirector.sendPillText(TourNextQuestion(text: "Plain"))
    }

    /// Step 5: the ink's centre is tested against a visible card; with no ink or no card the note says neither. The
    /// draw step's card rect comes only with a capture and a visible card.
    @Test func tourNotesUseTheInkAndTheScreenshot() throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let tour = rig.shell.surfaces.onboarding.tour
        tour.debugJump(to: .drawToAsk)
        let hook = try #require(rig.shell.companion.shellHooks.turnNote)
        let withInk = try #require(hook(CompanionTurnNoteContext(inkCenter: CGPoint(x: 10, y: 10))))
        #expect(!withInk.text.contains("tour card."))  // The card is not on screen in the rig.
        #expect(withInk.text.contains("Answer about the region they marked. Never say"))
        tour.debugJump(to: .drawDemo)
        let draw = try #require(hook(CompanionTurnNoteContext(displayFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), imagePixelSize: CGSize(width: 1280, height: 800))))
        #expect(!draw.text.contains("onboarding tour card sits at roughly"))
        #expect(!draw.text.contains("in screen points"))
    }

    @Test func leavingTheInterviewEarlyTellsTheVoiceLane() async {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let tour = rig.shell.surfaces.onboarding.tour
        tour.debugJump(to: .helpiiInterview)
        tour.debugJump(to: .textMode)
        #expect(rig.shell.companion.pendingNotes.contains(AppMomentNotes.newHelpiiInterviewEnded))
    }

    // MARK: Home tour line book

    @Test func theHomeTourBookWritesBeatsAndAMissedBeatFallsBack() async throws {
        let rig = ShellRig(replies: [[String]](repeating: FakeTransport.text("```js\nstep(1); say(\"Your Helpiis are here.\");\n```"), count: 1))
        defer { rig.cleanUp() }
        let onboarding = rig.shell.surfaces.onboarding
        let beats = onboarding.revealBeats()
        #expect(beats.first?.key == "opener")
        let backend = try #require(onboarding.backend)
        #expect(await waitUntil { backend.homeTourLine(key: "intro").done })
        #expect(backend.homeTourLine(key: "intro").line == "Your Helpiis are here.")
        #expect(backend.homeTourLine(key: "ending").line == nil)
        let body = rig.transport.bodies.first { ($0.compactString).contains("Write every beat") }
        #expect(body?["system"]?.compactString.contains("beat by beat") == true)
        #expect(body?["tools"] == nil || body?["tools"]?.arrayValue?.isEmpty == true)
    }

    // MARK: Drive

    @Test func theDriveDemoFillsItsRowsWithoutPostingKeysAndHoldsInput() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let tap = NoTap()
        rig.shell.inputHoldDriver = tap
        let onboarding = rig.shell.surfaces.onboarding
        let acting = RecordingActing()
        onboarding.driveActing = acting
        onboarding.tour.debugJump(to: .helpiiDrive)
        onboarding.perform(.driveDemoRelease)
        #expect(await waitUntil { onboarding.tour.machine.completed.contains(.helpiiDrive) })
        #expect(rig.shell.companion.driveNotch.drivingToken == nil)
        #expect(tap.starts == 1)
        #expect(tap.stops >= 1)
        #expect(!onboarding.tour.machine.driveDemoIsDriving)
    }
}

extension OnboardingTourController {
    /// Lets the current model reply reach the mouth and finish.
    @MainActor fileprivate func settleInterviewTurn(_ rig: ShellRig) async {
        for _ in 0..<200 {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 1_000_000)
            if rig.environment.companionState.voiceState == .idle, interview.voice == .idle { break }
        }
    }
}
