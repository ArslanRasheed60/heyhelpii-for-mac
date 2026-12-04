import Foundation
import Testing
@testable import ShortcutsKit

private func surface(_ build: (inout EscapeSurfaceState) -> Void) -> EscapeSurfaceState {
    var state = EscapeSurfaceState()
    build(&state)
    return state
}

private let rows: [(step: Int, consumed: Bool, set: (inout EscapeSurfaceState) -> Void)] = [
    (1, false, { $0.isSystemOverlayInteractionActive = true }),
    (2, true, { $0.takeOver = .driving }),
    (4, true, { $0.isOnboardingInterviewSendOffInProgress = true }),
    (5, true, { $0.isLessonPlaying = true }),
    (6, true, { $0.isProactiveAdjustmentListening = true }),
    (7, true, { $0.isPushToTalkHeld = true }),
    (8, true, { $0.isAgentFollowUpVoiceCaptureActive = true }),
    (9, true, { $0.isDictationActive = true }),
    (10, true, { $0.isNotchDocumentTabShown = true }),
    (11, true, { $0.isExpandedReplyShown = true }),
    (12, false, { $0.isOnboardingTurnInFlight = true; $0.isVoiceActive = true }),
    (13, true, { $0.isNotchChatSessionOpen = true }),
    (15, true, { $0.isNotchTextInputShowing = true }),
]

struct EscapePriorityOrderTests {
    @Test func theFirstMatchWinsAtEveryRow() {
        for index in rows.indices {
            var state = EscapeSurfaceState()
            for row in rows[index...] { row.set(&state) }
            var arms = EscapeArmState()
            let decision = EscapePriorityChain.decide(state, arms: &arms, now: 0)
            #expect(decision.step == rows[index].step, "row \(rows[index].step)")
            #expect(decision.consumed == rows[index].consumed, "row \(rows[index].step)")
        }
    }

    @Test func nothingActivePassesEscapeThrough() {
        var arms = EscapeArmState()
        let decision = EscapePriorityChain.decide(EscapeSurfaceState(), arms: &arms, now: 0)
        #expect(decision == EscapeDecision(step: 16, consumed: false))
    }

    @Test func eachRowHasItsEffect() {
        func decide(_ state: EscapeSurfaceState) -> EscapeDecision {
            var arms = EscapeArmState()
            return EscapePriorityChain.decide(state, arms: &arms, now: 0)
        }
        #expect(decide(surface { $0.isSystemOverlayInteractionActive = true }).effects.isEmpty)
        #expect(decide(surface { $0.takeOver = .offered }).effects == [.declineTakeOverOffer(reason: "no_escape")])
        #expect(decide(surface { $0.takeOver = .driving }).effects == [.takeBackFromTakeOver(reason: "escape")])
        #expect(decide(surface { $0.isLessonPlaying = true }).effects == [.stopLesson])
        #expect(decide(surface { $0.isProactiveAdjustmentListening = true }).effects == [.cancelProactiveAdjustment])
        #expect(decide(surface { $0.isPushToTalkHeld = true }).effects == [.cancelPushToTalk])
        #expect(decide(surface { $0.isAgentFollowUpVoiceCaptureActive = true }).effects == [.cancelAgentFollowUpVoiceCapture])
        #expect(decide(surface { $0.isDictationActive = true }).effects == [.cancelDictation])
        #expect(decide(surface { $0.isNotchDocumentTabShown = true }).effects == [.closeNotchDocument])
        #expect(decide(surface { $0.isExpandedReplyShown = true }).effects == [.collapseExpandedReply])
    }

    @Test func theOnboardingTurnRowNeedsBothConditions() {
        var arms = EscapeArmState()
        let inFlightOnly = surface { $0.isOnboardingTurnInFlight = true }
        #expect(EscapePriorityChain.decide(inFlightOnly, arms: &arms, now: 0).step == 16)
        // Voice active without an onboarding turn falls through to row 15.
        let voiceOnly = surface { $0.isVoiceActive = true }
        #expect(EscapePriorityChain.decide(voiceOnly, arms: &arms, now: 0).step == 15)
    }
}

struct EscapeChatSessionRowTests {
    @Test func withNothingRunningItClosesTheChatWithTheChime() {
        var arms = EscapeArmState()
        let decision = EscapePriorityChain.decide(surface { $0.isNotchChatSessionOpen = true }, arms: &arms, now: 0)
        #expect(decision.step == 13)
        #expect(decision.consumed)
        #expect(decision.effects == [.closeNotchChatSession(reason: "escape"), .playChime(kind: 3, volume: 0.7)])
    }

    @Test func withAResponseOrVoiceItInterruptsAndKeepsTheChatOpen() {
        for state in [
            surface { $0.isNotchChatSessionOpen = true; $0.isNotchTextResponseInProgress = true },
            surface { $0.isNotchChatSessionOpen = true; $0.isVoiceActive = true },
        ] {
            var arms = EscapeArmState()
            let decision = EscapePriorityChain.decide(state, arms: &arms, now: 0)
            #expect(decision.step == 13)
            #expect(decision.effects == [.cancelNotchTextResponse, .fullInterruptIfActive, .clearLiveReply])
        }
    }
}

struct EscapeDoublePressTests {
    private let reveal = surface { $0.isOnboardingInterviewSendOffInProgress = true }
    private let video = surface { $0.isOnboardingVideoShowing = true }

    @Test func revealAbortNeedsTwoPressesWithinTwoSeconds() {
        var arms = EscapeArmState()
        let first = EscapePriorityChain.decide(reveal, arms: &arms, now: 10)
        #expect(first == EscapeDecision(step: 4, consumed: true))
        #expect(arms.onboardingRevealEscapeArmedAt == 10)

        let second = EscapePriorityChain.decide(reveal, arms: &arms, now: 12)
        #expect(second == EscapeDecision(step: 4, consumed: true, effects: [.abortOnboardingReveal]))
        #expect(arms.onboardingRevealEscapeArmedAt == nil)
    }

    @Test func aLateSecondRevealPressArmsAgain() {
        var arms = EscapeArmState()
        _ = EscapePriorityChain.decide(reveal, arms: &arms, now: 10)
        let late = EscapePriorityChain.decide(reveal, arms: &arms, now: 12.01)
        #expect(late.effects.isEmpty)
        #expect(arms.onboardingRevealEscapeArmedAt == 12.01)
    }

    @Test func videoSkipArmsThenConfirmsWithinTwoSeconds() {
        var arms = EscapeArmState()
        let first = EscapePriorityChain.decide(video, arms: &arms, now: 5)
        #expect(first.step == 14)
        #expect(first.consumed)
        #expect(first.effects == [.noteOnboardingVideoEscapePress(pressType: "armed_skip")])
        #expect(arms.isOnboardingSkipEscapeArmed)

        let second = EscapePriorityChain.decide(video, arms: &arms, now: 7)
        #expect(second.step == 14)
        #expect(second.effects == [.noteOnboardingVideoEscapePress(pressType: "confirmed_skip"), .skipOnboardingVideo])
        #expect(!arms.isOnboardingSkipEscapeArmed)
    }

    @Test func aLateSecondVideoPressArmsAgain() {
        var arms = EscapeArmState()
        _ = EscapePriorityChain.decide(video, arms: &arms, now: 5)
        let late = EscapePriorityChain.decide(video, arms: &arms, now: 7.01)
        #expect(late.effects == [.noteOnboardingVideoEscapePress(pressType: "armed_skip")])
        #expect(arms.onboardingSkipEscapeArmedAt == 7.01)
    }

    @Test func theDisarmClearsOnlyTheDateItWasArmedFor() {
        var arms = EscapeArmState()
        _ = EscapePriorityChain.decide(video, arms: &arms, now: 5)
        arms.disarmSkip(ifArmedAt: 4)
        #expect(arms.isOnboardingSkipEscapeArmed)
        arms.disarmSkip(ifArmedAt: 5)
        #expect(!arms.isOnboardingSkipEscapeArmed)
    }

    @Test func videoWithOtherActivityIsRowFifteenAndSkipsAtOnce() {
        for state in [
            surface { $0.isOnboardingVideoShowing = true; $0.isNotchTextInputShowing = true },
            surface { $0.isOnboardingVideoShowing = true; $0.isNotchTextResponseInProgress = true },
            surface { $0.isOnboardingVideoShowing = true; $0.isResponseCardShowing = true },
            surface { $0.isOnboardingVideoShowing = true; $0.isAlwaysOnVoiceModeActive = true },
            surface { $0.isOnboardingVideoShowing = true; $0.isRealtimeFollowUpActive = true },
            surface { $0.isOnboardingVideoShowing = true; $0.isVoiceActive = true },
            surface { $0.isOnboardingVideoShowing = true; $0.isLiveDrawingVisible = true },
        ] {
            var arms = EscapeArmState()
            let decision = EscapePriorityChain.decide(state, arms: &arms, now: 0)
            #expect(decision.step == 15)
            #expect(decision.effects.first == .skipOnboardingVideo)
            #expect(!arms.isOnboardingSkipEscapeArmed)
        }
    }

    /// Rows 1 to 7, 10 and 11 keep the skip arm; rows 8, 9, 12, 13, 15 and 16 clear it.
    @Test func skipArmClearingFollowsTheTable() {
        let keeps: [EscapeSurfaceState] = [
            surface { $0.isSystemOverlayInteractionActive = true },
            surface { $0.takeOver = .driving },
            surface { $0.isOnboardingInterviewSendOffInProgress = true },
            surface { $0.isLessonPlaying = true },
            surface { $0.isProactiveAdjustmentListening = true },
            surface { $0.isPushToTalkHeld = true },
            surface { $0.isNotchDocumentTabShown = true },
            surface { $0.isExpandedReplyShown = true },
        ]
        let clears: [EscapeSurfaceState] = [
            surface { $0.isAgentFollowUpVoiceCaptureActive = true },
            surface { $0.isDictationActive = true },
            surface { $0.isOnboardingTurnInFlight = true; $0.isVoiceActive = true },
            surface { $0.isNotchChatSessionOpen = true },
            surface { $0.isNotchTextInputShowing = true },
            EscapeSurfaceState(),
        ]
        for state in keeps {
            var arms = EscapeArmState()
            _ = EscapePriorityChain.decide(video, arms: &arms, now: 0)
            _ = EscapePriorityChain.decide(state, arms: &arms, now: 1)
            #expect(arms.isOnboardingSkipEscapeArmed)
        }
        for state in clears {
            var arms = EscapeArmState()
            _ = EscapePriorityChain.decide(video, arms: &arms, now: 0)
            _ = EscapePriorityChain.decide(state, arms: &arms, now: 1)
            #expect(!arms.isOnboardingSkipEscapeArmed)
        }
    }
}

struct EscapeRowFifteenTests {
    @Test func effectsRunInTheContractOrder() {
        var arms = EscapeArmState()
        let everything = surface {
            $0.isOnboardingVideoShowing = true
            $0.isNotchTextInputShowing = true
            $0.isAlwaysOnVoiceModeActive = true
            $0.isLiveDrawingVisible = true
        }
        let decision = EscapePriorityChain.decide(everything, arms: &arms, now: 0)
        #expect(decision.step == 15)
        #expect(decision.consumed)
        #expect(decision.effects == [
            .skipOnboardingVideo,
            .closeNotchTextInputIfShowing,
            .stopNotchTextAndCards,
            .stopAlwaysOnOrFollowUp,
            .playPageClearIfDrawingVisible,
            .fullInterruptIfActive,
        ])
    }

    @Test func aPlainDrawingFadesWithOnePress() {
        var arms = EscapeArmState()
        let drawing = surface { $0.isLiveDrawingVisible = true }
        let decision = EscapePriorityChain.decide(drawing, arms: &arms, now: 0)
        #expect(decision.consumed)
        let resolved = decision.effects.flatMap { $0.resolved(against: drawing) }
        #expect(resolved == [.playPageClear(volume: 0.55), .fullInterrupt])
    }

    @Test func compositesExpandAgainstTheStateTheyAreGiven() {
        #expect(EscapeEffect.closeNotchTextInputIfShowing.resolved(against: surface { $0.isNotchTextInputShowing = true }) == [.closeNotchTextInput])
        #expect(EscapeEffect.closeNotchTextInputIfShowing.resolved(against: EscapeSurfaceState()).isEmpty)

        #expect(EscapeEffect.stopNotchTextAndCards.resolved(against: EscapeSurfaceState()).isEmpty)
        #expect(EscapeEffect.stopNotchTextAndCards.resolved(against: surface { $0.isNotchTextResponseInProgress = true })
            == [.cancelNotchTextResponse, .cancelCurrentResponseTask])
        #expect(EscapeEffect.stopNotchTextAndCards.resolved(against: surface { $0.isResponseCardShowing = true })
            == [.dismissResponseCard, .cancelCurrentResponseTask])

        #expect(EscapeEffect.playPageClearIfDrawingVisible.resolved(against: EscapeSurfaceState()).isEmpty)
        let soundsOff = surface { $0.isLiveDrawingVisible = true; $0.areDrawingSoundsEnabled = false }
        #expect(EscapeEffect.playPageClearIfDrawingVisible.resolved(against: soundsOff).isEmpty)

        #expect(EscapeEffect.stopLesson.resolved(against: EscapeSurfaceState()) == [.stopLesson])
    }

    @Test func theFullInterruptRunsOnlyIfSomethingIsActive() {
        #expect(EscapeEffect.fullInterruptIfActive.resolved(against: EscapeSurfaceState()).isEmpty)
        for state in [
            surface { $0.isVoiceActive = true },
            surface { $0.isLiveDrawingVisible = true },
            surface { $0.hasGuidedTargetOrAnnotation = true },
        ] {
            #expect(EscapeEffect.fullInterruptIfActive.resolved(against: state) == [.fullInterrupt])
        }
    }
}

struct PushToTalkHoldTrackerTests {
    @Test func aHoldUnderHalfASecondSendsNothing() {
        var tracker = PushToTalkHoldTracker()
        tracker.press(now: 1)
        #expect(tracker.isHeld)
        #expect(tracker.release(now: 1.49) == .tooShort(held: 1.49 - 1))
        #expect(!tracker.isHeld)
    }

    @Test func aHoldOfHalfASecondSends() {
        var tracker = PushToTalkHoldTracker()
        tracker.press(now: 1)
        #expect(tracker.release(now: 1.5) == .send(held: 0.5))
    }

    @Test func aReleaseWithNoPressIsIgnored() {
        var tracker = PushToTalkHoldTracker()
        #expect(tracker.release(now: 1) == .noPress)
    }

    @Test func escapeSwallowsTheNextReleaseOnly() {
        var tracker = PushToTalkHoldTracker()
        tracker.press(now: 1)
        tracker.cancelForEscape()
        #expect(!tracker.isHeld)
        #expect(tracker.release(now: 3) == .suppressedAfterEscape)
        #expect(tracker.release(now: 4) == .noPress)
    }

    @Test func aNewPressClearsAStaleSuppression() {
        var tracker = PushToTalkHoldTracker()
        tracker.press(now: 1)
        tracker.cancelForEscape()
        tracker.press(now: 2)
        #expect(tracker.release(now: 3) == .send(held: 1))
    }
}

@MainActor
struct EscapeInterruptCoordinatorTests {
    private final class Shell: DeckArrowKeyHandling {
        var state = EscapeSurfaceState()
        var performed: [EscapeEffect] = []
        var onPerform: ((EscapeEffect) -> Void)?
        var arrowResult = false
        var arrows: [Int] = []

        func handleArrowKey(direction: Int) -> Bool {
            arrows.append(direction)
            return arrowResult
        }
    }

    private func make() -> (EscapeInterruptCoordinator, Shell, TestClock, ManualTimers) {
        let shell = Shell()
        let clock = TestClock(100)
        let timers = ManualTimers()
        let coordinator = EscapeInterruptCoordinator(
            clock: { clock.now },
            timers: timers,
            surfaces: { shell.state },
            perform: { effect in
                shell.performed.append(effect)
                shell.onPerform?(effect)
            }
        )
        coordinator.deck = shell
        return (coordinator, shell, clock, timers)
    }

    @Test func nothingActiveIsNotConsumedAndPerformsNothing() {
        let (coordinator, shell, _, _) = make()
        #expect(!coordinator.decideEscape())
        #expect(shell.performed.isEmpty)
    }

    @Test func escapeDuringAHoldCancelsItAndSuppressesTheRelease() {
        let (coordinator, shell, clock, _) = make()
        coordinator.pushToTalk.press(now: clock.now)
        #expect(coordinator.decideEscape())
        #expect(shell.performed == [.cancelPushToTalk])
        #expect(coordinator.pushToTalk.release(now: clock.now + 5) == .suppressedAfterEscape)
    }

    @Test func aShellWithItsOwnPressMachineIsHonoredAndTheTrackerStaysOutOfIt() {
        let (coordinator, shell, clock, _) = make()
        shell.state.isPushToTalkHeld = true
        #expect(coordinator.decideEscape())
        #expect(shell.performed == [.cancelPushToTalk])
        #expect(coordinator.pushToTalk.release(now: clock.now) == .noPress)
    }

    @Test func compositesSeeTheStateLeftByEarlierEffects() {
        let (coordinator, shell, _, _) = make()
        shell.state.isRealtimeFollowUpActive = true
        shell.state.isVoiceActive = true
        shell.onPerform = { effect in
            if effect == .stopAlwaysOnOrFollowUp { shell.state.isVoiceActive = false }
        }
        #expect(coordinator.decideEscape())
        #expect(shell.performed == [.stopAlwaysOnOrFollowUp])
    }

    @Test func armingMirrorsAndStartsTheTwoSecondDisarm() {
        let (coordinator, shell, _, timers) = make()
        var mirrored: [Bool] = []
        coordinator.onSkipArmedChanged = { mirrored.append($0) }
        shell.state.isOnboardingVideoShowing = true

        #expect(coordinator.decideEscape())
        #expect(mirrored == [true])
        #expect(timers.live.map(\.delay) == [2.0])

        timers.fireLive()
        #expect(!coordinator.arms.isOnboardingSkipEscapeArmed)
        #expect(mirrored == [true, false])
    }

    @Test func aSecondPressWithinTheWindowSkipsAndCancelsTheDisarm() {
        let (coordinator, shell, clock, timers) = make()
        shell.state.isOnboardingVideoShowing = true
        _ = coordinator.decideEscape()
        clock.now += 1.5
        #expect(coordinator.decideEscape())
        #expect(shell.performed.last == .skipOnboardingVideo)
        #expect(timers.live.isEmpty)
    }

    @Test func aDisarmFromAnEarlierArmCannotClearALaterOne() {
        let (coordinator, shell, clock, timers) = make()
        shell.state.isOnboardingVideoShowing = true
        _ = coordinator.decideEscape()
        let firstDisarm = timers.handles[0]

        clock.now += 3 // Past the window: this press arms again with a new date.
        _ = coordinator.decideEscape()
        #expect(coordinator.arms.isOnboardingSkipEscapeArmed)

        firstDisarm.action()
        #expect(coordinator.arms.isOnboardingSkipEscapeArmed)
    }

    @Test func arrowsAreOfferedToTheDeck() {
        let (coordinator, shell, _, _) = make()
        #expect(!coordinator.decideArrow(direction: 1))
        shell.arrowResult = true
        #expect(coordinator.decideArrow(direction: -1))
        #expect(shell.arrows == [1, -1])
    }

    @Test func withoutADeckArrowsPass() {
        let (coordinator, _, _, _) = make()
        coordinator.deck = nil
        #expect(!coordinator.decideArrow(direction: 1))
    }

    @Test func theScreenshotShortcutIsForwarded() {
        let (coordinator, _, _, _) = make()
        var notes = 0
        coordinator.onScreenshotShortcut = { notes += 1 }
        coordinator.noteScreenshotShortcut()
        #expect(notes == 1)
    }
}
