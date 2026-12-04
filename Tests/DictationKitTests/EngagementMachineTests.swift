import Foundation
import Testing
@testable import DictationKit

/// Press and Release tables, without a controller.
@Suite struct EngagementMachineTests {
    private func holding(at start: Date = t0) -> DictationEngagementMachine {
        var machine = DictationEngagementMachine()
        #expect(machine.press(now: start) == [.attemptStart(.hold)])
        #expect(machine.sessionStarted(.hold, now: start) == [])
        #expect(machine.engagement == .holding)
        #expect(machine.holdPressStartTime == start)
        return machine
    }

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    @Test func constantsMatchTheContract() {
        #expect(DictationEngagementMachine.bounceThreshold == 0.08)
        #expect(DictationEngagementMachine.quickTapWindow == 0.4)
        #expect(DictationEngagementMachine.missingStartHold == 1.4)
    }

    @Test func aHoldOfExactlyTheQuickTapWindowFinishes() {
        var machine = holding()
        #expect(machine.release(now: at(0.4), isDedicatedHandsFree: false, isOnboardingTutorialActive: false) == [.finishSession])
        #expect(machine.engagement == .idle)
        #expect(machine.holdPressStartTime == nil)
    }

    @Test func aHoldJustUnderTheWindowWaitsForASecondPress() {
        var machine = holding()
        #expect(machine.release(now: at(0.399), isDedicatedHandsFree: false, isOnboardingTutorialActive: false) == [.scheduleQuickTapFinish(after: 0.4)])
        #expect(machine.engagement == .holding)
        #expect(machine.isQuickTapFinishPending)
        #expect(machine.holdPressStartTime == nil)
    }

    @Test func aHoldUnderTheBounceThresholdDefersTheRelease() {
        var machine = holding()
        #expect(machine.release(now: at(0.0799), isDedicatedHandsFree: false, isOnboardingTutorialActive: false) == [.scheduleBounceRelease(after: 0.08)])
        #expect(machine.isBounceReleasePending)
        #expect(machine.holdPressStartTime == t0)
    }

    @Test func aHoldOfExactlyTheBounceThresholdIsNotABounce() {
        var machine = holding()
        #expect(machine.release(now: at(0.08), isDedicatedHandsFree: false, isOnboardingTutorialActive: false) == [.scheduleQuickTapFinish(after: 0.4)])
    }

    @Test func aPressDuringTheBounceWindowKeepsHolding() {
        var machine = holding()
        _ = machine.release(now: at(0.05), isDedicatedHandsFree: false, isOnboardingTutorialActive: false)
        #expect(machine.press(now: at(0.07)) == [.cancelBounceRelease, .log("ignored a key bounce; the hold continues")])
        #expect(machine.engagement == .holding)
        #expect(machine.holdPressStartTime == t0, "The original press start stands")
        #expect(!machine.isBounceReleasePending)
    }

    @Test func theDeferredReleaseRunsTheReleaseAgain() {
        var machine = holding()
        _ = machine.release(now: at(0.05), isDedicatedHandsFree: false, isOnboardingTutorialActive: false)
        let effects = machine.bounceReleaseFired(now: at(0.13), isDedicatedHandsFree: false, isOnboardingTutorialActive: false)
        #expect(effects == [.scheduleQuickTapFinish(after: 0.4)])
        #expect(!machine.isBounceReleasePending)
    }

    @Test func aSecondReleaseWithABouncePendingSkipsTheBounceRule() {
        var machine = holding()
        _ = machine.release(now: at(0.02), isDedicatedHandsFree: false, isOnboardingTutorialActive: false)
        #expect(machine.release(now: at(0.04), isDedicatedHandsFree: false, isOnboardingTutorialActive: false) == [.scheduleQuickTapFinish(after: 0.4)])
    }

    @Test func aMissingPressStartCountsAs1Point4Seconds() {
        var machine = holding()
        _ = machine.release(now: at(0.2), isDedicatedHandsFree: false, isOnboardingTutorialActive: false)
        // Start is now cleared and engagement is still holding, inside the quick-tap window.
        #expect(machine.holdPressStartTime == nil)
        #expect(machine.release(now: at(0.21), isDedicatedHandsFree: false, isOnboardingTutorialActive: false) == [.finishSession])
    }

    @Test func aDedicatedShortcutFinishesOnAnyHoldPastTheBounce() {
        var machine = holding()
        #expect(machine.release(now: at(0.1), isDedicatedHandsFree: true, isOnboardingTutorialActive: false) == [.finishSession])
        #expect(machine.engagement == .idle)
    }

    @Test func theOnboardingTutorialFinishesOnAnyHoldPastTheBounce() {
        var machine = holding()
        #expect(machine.release(now: at(0.1), isDedicatedHandsFree: false, isOnboardingTutorialActive: true) == [.finishSession])
    }

    @Test func aPressInsideTheQuickTapWindowLocksHandsFree() {
        var machine = holding()
        _ = machine.release(now: at(0.1), isDedicatedHandsFree: false, isOnboardingTutorialActive: false)
        #expect(machine.press(now: at(0.2)) == [.cancelQuickTapFinish, .showHandsFreeLabel(playLockChime: true)])
        #expect(machine.engagement == .handsFreeLocked)
        #expect(machine.usedHandsFree)
        #expect(machine.holdPressStartTime == nil)
        #expect(!machine.isQuickTapFinishPending)
    }

    @Test func theQuickTapFinishEndsTheSession() {
        var machine = holding()
        _ = machine.release(now: at(0.1), isDedicatedHandsFree: false, isOnboardingTutorialActive: false)
        #expect(machine.quickTapFinishFired() == [.finishSession])
        #expect(machine.engagement == .idle)
        #expect(!machine.isQuickTapFinishPending)
    }

    @Test func aPressWhileLockedStopsAndTheNextReleaseIsIgnored() {
        var machine = holding()
        _ = machine.release(now: at(0.1), isDedicatedHandsFree: false, isOnboardingTutorialActive: false)
        _ = machine.press(now: at(0.2))
        #expect(machine.release(now: at(0.3), isDedicatedHandsFree: false, isOnboardingTutorialActive: false) == [], "Releasing the locking press does nothing")
        #expect(machine.press(now: at(5)) == [.finishSession])
        #expect(machine.engagement == .idle)
        #expect(machine.shouldIgnoreNextRelease)
        #expect(machine.release(now: at(5.1), isDedicatedHandsFree: false, isOnboardingTutorialActive: false) == [])
        #expect(!machine.shouldIgnoreNextRelease, "The flag clears itself")
    }

    @Test func aPressWhileHoldingDoesNothing() {
        var machine = holding()
        #expect(machine.press(now: at(0.5)) == [])
        #expect(machine.engagement == .holding)
    }

    @Test func aReleaseWhileIdleDoesNothing() {
        var machine = DictationEngagementMachine()
        #expect(machine.release(now: at(1), isDedicatedHandsFree: false, isOnboardingTutorialActive: false) == [])
    }

    @Test func theToggleFromIdleAsksToStartAndLocksWithoutTheChime() {
        var machine = DictationEngagementMachine()
        #expect(machine.handsFreeToggle() == [.attemptStart(.handsFreeToggle)])
        #expect(machine.engagement == .idle, "Nothing changes until a session is active")
        #expect(machine.sessionStarted(.handsFreeToggle, now: t0) == [.showHandsFreeLabel(playLockChime: false)])
        #expect(machine.engagement == .handsFreeLocked)
        #expect(machine.usedHandsFree)
    }

    @Test func theToggleWhileHoldingLocksWithTheChime() {
        var machine = holding()
        #expect(machine.handsFreeToggle() == [.showHandsFreeLabel(playLockChime: true)])
        #expect(machine.engagement == .handsFreeLocked)
        #expect(machine.holdPressStartTime == nil)
    }

    @Test func theToggleCancelsAPendingQuickTap() {
        var machine = holding()
        _ = machine.release(now: at(0.1), isDedicatedHandsFree: false, isOnboardingTutorialActive: false)
        #expect(machine.handsFreeToggle() == [.cancelQuickTapFinish, .showHandsFreeLabel(playLockChime: true)])
        #expect(!machine.isQuickTapFinishPending)
    }

    @Test func theToggleWhileLockedFinishesWithoutIgnoringARelease() {
        var machine = DictationEngagementMachine()
        _ = machine.handsFreeToggle()
        _ = machine.sessionStarted(.handsFreeToggle, now: t0)
        #expect(machine.handsFreeToggle() == [.finishSession])
        #expect(machine.engagement == .idle)
        #expect(!machine.shouldIgnoreNextRelease)
    }

    @Test func resetClearsPressStateButKeepsUsedHandsFree() {
        var machine = holding()
        _ = machine.release(now: at(0.1), isDedicatedHandsFree: false, isOnboardingTutorialActive: false)
        _ = machine.press(now: at(0.2))
        machine.resetPressState()
        #expect(machine.engagement == .idle)
        #expect(machine.holdPressStartTime == nil)
        #expect(!machine.isQuickTapFinishPending)
        #expect(!machine.isBounceReleasePending)
        #expect(!machine.shouldIgnoreNextRelease)
        #expect(machine.usedHandsFree, "Delivery reports it after the reset")
        machine.sessionWillStart()
        #expect(!machine.usedHandsFree)
    }

    @Test func theDefaultsAreNotDedicated() {
        let fnControl: UInt = 0x800000 | 0x40000
        #expect(!DictationHandsFreeRouting.isDedicated(
            handsFree: DictationShortcutDescriptor(modifierMask: fnControl, isDoubleTap: true),
            dictation: DictationShortcutDescriptor(modifierMask: fnControl, isDoubleTap: false)
        ))
    }

    @Test func anyOtherHandsFreeShortcutIsDedicated() {
        let fnControl: UInt = 0x800000 | 0x40000
        let dictation = DictationShortcutDescriptor(modifierMask: fnControl, isDoubleTap: false)
        #expect(DictationHandsFreeRouting.isDedicated(handsFree: DictationShortcutDescriptor(modifierMask: 0x80000, isDoubleTap: true), dictation: dictation))
        #expect(DictationHandsFreeRouting.isDedicated(handsFree: DictationShortcutDescriptor(modifierMask: fnControl, isDoubleTap: false), dictation: dictation))
    }
}

@Suite struct PressGateTests {
    @Test func theRevealRefusesWhateverThePhase() {
        for phase in [DictationTutorialPhase.inactive, .invitePresented, .running(.dictation)] {
            #expect(DictationPressGate.decide(phase: phase, isRevealInProgress: true) == .refuseDuringReveal)
        }
    }

    @Test func inactiveAllows() {
        #expect(DictationPressGate.decide(phase: .inactive, isRevealInProgress: false) == .allow)
    }

    @Test func theInviteIsEndedThenAllowed() {
        #expect(DictationPressGate.decide(phase: .invitePresented, isRevealInProgress: false) == .endInviteThenAllow)
    }

    @Test func onlyTheDictationAndFinaleStepsAllow() {
        for step in DictationTutorialStep.allCases {
            let expected: DictationPressGateDecision = step == .dictation || step == .finale ? .allow : .refuseTutorialStep
            #expect(DictationPressGate.decide(phase: .running(step), isRevealInProgress: false) == expected, "\(step)")
        }
    }

    @Test func stepValuesMatchTheEnum() {
        let names: [DictationTutorialStep] = [.micCheck, .speakerCheck, .voiceHello, .helpiiInterview, .drawDemo, .drawToAsk, .helpiiDrive, .textMode, .emailDraft, .dictation, .finale]
        #expect(names.map(\.rawValue) == Array(0...10))
    }

    @Test func theTutorialCountsAsActiveExceptAtFinaleAndInterview() {
        for step in DictationTutorialStep.allCases {
            let expected = step != .finale && step != .helpiiInterview
            #expect(DictationTutorialPhase.running(step).isOnboardingTutorialActive == expected, "\(step)")
        }
        #expect(!DictationTutorialPhase.inactive.isOnboardingTutorialActive)
        #expect(!DictationTutorialPhase.invitePresented.isOnboardingTutorialActive)
    }

    @Test func theDictationStepFlagIsStepNineOnly() {
        for step in DictationTutorialStep.allCases {
            #expect(DictationTutorialPhase.running(step).isDictationStepActive == (step.rawValue == 9), "\(step)")
        }
    }

    @Test func theRefusalBubbleShowsAtMostOnceIn6Seconds() {
        let throttle = DictationRevealRefusalThrottle()
        #expect(throttle.shouldShow(now: t0))
        #expect(!throttle.shouldShow(now: t0.addingTimeInterval(5.999)))
        #expect(throttle.shouldShow(now: t0.addingTimeInterval(6)))
        #expect(!throttle.shouldShow(now: t0.addingTimeInterval(11.9)))
    }
}

@Suite struct ChimeEventTests {
    @Test func everyEventMatchesTheMap() {
        let map: [(DictationChimeEvent, String, String, Float, String)] = [
            (.sessionStartCue, "textOpen", "helpii-text-open.wav", 0.35, "C"),
            (.handsFreeLocked, "textOpen", "helpii-text-open.wav", 0.22, "A"),
            (.transcribing, "textReceive", "helpii-text-receive.wav", 0.6, "A"),
            (.cancelled, "textClose", "helpii-text-close.wav", 0.5, "A"),
            (.delivered, "textSend", "helpii-text-send.wav", 0.5, "B"),
            (.learnedWord, "textReceive", "helpii-text-receive.wav", 0.35, "B"),
        ]
        #expect(map.count == DictationChimeEvent.allCases.count)
        for (event, chime, file, volume, entry) in map {
            #expect(event.chimeName == chime)
            #expect(event.fileName == file)
            #expect(event.volume == volume)
            #expect(event.entryPoint == entry)
        }
    }
}
