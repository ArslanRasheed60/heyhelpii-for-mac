import AppKit
import Foundation
import PortraitsKit
import SwiftUI
import Testing
@testable import OnboardingKit

private let now = Date(timeIntervalSince1970: 100)

private func runningMachine(at step: OnboardingTutorialStep = .micCheck) -> OnboardingTutorialMachine {
    var m = OnboardingTutorialMachine()
    _ = m.presentInvite()
    _ = m.start()
    if step != .micCheck { _ = m.debugJump(to: step) }
    return m
}

private func hasBubble(_ effects: [TutorialEffect]) -> Bool {
    effects.contains { if case .cursorBubble = $0 { return true } else { return false } }
}

@Suite struct StepTableTests {
    @Test func tableMatchesContract() {
        let ptt: [OnboardingTutorialStep] = [.voiceHello, .helpiiInterview, .drawDemo, .drawToAsk, .helpiiDrive, .emailDraft]
        #expect(OnboardingTutorialStep.allCases.filter(\.allowsPushToTalk) == ptt)
        #expect(OnboardingTutorialStep.allCases.filter(\.completesOnTurn) == [.voiceHello, .drawToAsk])
        #expect(OnboardingTutorialStep.allCases.filter(\.autoAdvances) == [.speakerCheck, .drawToAsk, .dictation, .finale])
        #expect(OnboardingTutorialStep.allCases.filter { $0.autoAdvanceDelay == 3.6 } == [.textMode, .emailDraft, .dictation])
        #expect(OnboardingTutorialStep.drawDemo.completionLine == nil)
        #expect(OnboardingTutorialStep.finale.completionLine == nil)
    }

    @Test func rawValuesAndEventNamesStayFixed() {
        #expect(OnboardingTutorialStep.finale.rawValue == 10)
        #expect(OnboardingTutorialStep.emailDraft.analyticsName == "email_draft")
    }
}

@Suite struct NavigationTests {
    @Test func normalVolumeWalksNineVisibleSteps() {
        var m = runningMachine()
        var walked = [OnboardingTutorialStep.micCheck]
        while let step = m.runningStep, step != .finale {
            _ = m.advance(from: step, volume: 0.6, now: now, shortcut: "x")
            walked.append(m.runningStep!)
        }
        #expect(walked == [.micCheck, .voiceHello, .helpiiInterview, .drawDemo, .drawToAsk, .helpiiDrive, .textMode, .dictation, .finale])
        #expect(m.railSteps.count == 9)
    }

    @Test func speakerStepAtOrBelowThreshold() {
        for (volume, shown) in [(Float(0.02), true), (0.0, true), (0.03, false)] {
            var m = runningMachine()
            _ = m.advance(from: .micCheck, volume: volume, now: now, shortcut: "x")
            #expect((m.runningStep == .speakerCheck) == shown)
            #expect(m.didShowSpeakerCheck == shown)
            #expect(m.railSteps.count == (shown ? 10 : 9))
        }
    }

    @Test func nilVolumeReadsAsFull() {
        var m = runningMachine()
        _ = m.advance(from: .micCheck, volume: nil, now: now, shortcut: "x")
        #expect(m.runningStep == .voiceHello)
    }

    @Test func demoRunHidesDrawSteps() {
        var m = runningMachine()
        m.isDemoRun = true
        #expect(m.nextVisible(after: .helpiiInterview) == .helpiiDrive)
        #expect(!m.railSteps.contains(.drawDemo))
    }

    @Test func backKeepsCompletedAndSkipsUnshownSpeaker() {
        var m = runningMachine()
        _ = m.complete(.micCheck)
        _ = m.advance(from: .micCheck, volume: 1, now: now, shortcut: "x")
        #expect(m.previousForBack == .micCheck)
        _ = m.back()
        #expect(m.runningStep == .micCheck)
        #expect(m.canContinue)
        #expect(m.previousForBack == nil)
    }

    @Test func jumpRequiresReachedAndDifferentStep() {
        var m = runningMachine()
        _ = m.advance(from: .micCheck, volume: 1, now: now, shortcut: "x")
        #expect(m.jump(to: .finale).isEmpty)
        #expect(m.jump(to: .voiceHello).isEmpty)
        #expect(m.jump(to: .speakerCheck).isEmpty)
        #expect(!m.jump(to: .micCheck).isEmpty)
        #expect(m.runningStep == .micCheck)
        #expect(m.furthestRaw == 2)
    }

    @Test func lastStepHidesSkipAndAllowsContinue() {
        var m = runningMachine()
        _ = m.advance(from: .micCheck, volume: 1, now: now, shortcut: "x")
        _ = m.debugJump(to: .finale)
        #expect(!m.showsSkip)
        #expect(m.canContinue)
    }

    @Test func displayedStepFallsBackToVoiceHello() {
        #expect(OnboardingTutorialMachine().displayedStep == .voiceHello)
    }
}

@Suite struct CompletionTests {
    @Test func completeOrder() {
        var m = runningMachine()
        let e = m.complete(.micCheck)
        #expect(e[1] == .chime(.textReceive, volume: 0.3))
        #expect(e[2] == .cursorBubble("loud and clear ٩(◕‿◕)۶", duration: 2.5))
        #expect(e.count == 3)
    }

    @Test func wrongOrRepeatedStepIsIgnored() {
        var m = runningMachine()
        #expect(m.complete(.finale).isEmpty)
        _ = m.complete(.micCheck)
        #expect(m.complete(.micCheck).isEmpty)
    }

    @Test func autoAdvanceDelays() {
        var m = runningMachine(at: .drawToAsk)
        #expect(m.complete(.drawToAsk).contains(.scheduleAdvance(.drawToAsk, after: 1.6)))
        m = runningMachine(at: .dictation)
        #expect(m.complete(.dictation).contains(.scheduleAdvance(.dictation, after: 3.6)))
    }

    @Test func textStepLineIsSuppressedOnComplete() {
        var m = runningMachine(at: .textMode)
        #expect(!hasBubble(m.complete(.textMode)))
    }

    @Test func drawDemoHasNoBubble() {
        var m = runningMachine(at: .drawDemo)
        #expect(!hasBubble(m.complete(.drawDemo)))
    }
}

@Suite struct EndTests {
    @Test func skipWritesKeyClosesAndTeases() {
        var m = runningMachine()
        let e = m.skip(now: now, shortcut: "Control + Option")
        #expect(m.phase == .inactive)
        #expect(e.contains(.writeTutorialCompletedAt))
        #expect(e.contains(.closeTourWindow))
        #expect(e.contains(.cursorBubble("skipping? bold move. good luck out there. whenever you need me, press control + option", duration: 5)))
        #expect(!e.contains(.chime(.agentDone, volume: 0.4)))
    }

    @Test func finishedChimesAndUsesFinishLine() {
        var m = runningMachine(at: .finale)
        let e = m.advance(from: .finale, volume: 1, now: now, shortcut: "CTRL")
        #expect(e.contains(.chime(.agentDone, volume: 0.4)))
        #expect(e.contains(.cursorBubble("that's it! i'm all yours now. hold ctrl and im here. pick up a new skill, get notes on a design, start a research agent, anything!", duration: 5)))
    }

    @Test func revealTakesOverFinale() {
        var m = runningMachine(at: .finale)
        _ = m.advance(from: .finale, volume: 1, now: now, shortcut: "x") { true }
        #expect(m.runningStep == .finale)
    }

    @Test func popupSuppressedStillWritesKey() {
        var m = OnboardingTutorialMachine()
        _ = m.presentInvite()
        _ = m.start()
        let e = m.windowPresented(false, now: now, shortcut: "x")
        #expect(e.contains(.writeTutorialCompletedAt))
        #expect(m.phase == .inactive)
    }

    @Test func revealEndHasNoFarewell() {
        var m = runningMachine(at: .finale)
        let e = m.end(.finished, now: now, shortcut: "x", reveal: true, revealFlag: true)
        #expect(e.contains(.revealFinished(flag: true)))
        #expect(!hasBubble(e))
    }

    @Test func startResetsRunState() {
        var m = runningMachine()
        _ = m.complete(.micCheck)
        _ = m.skip(now: now, shortcut: "x")
        _ = m.presentInvite()
        _ = m.start()
        #expect(m.completed.isEmpty)
        #expect(m.furthestRaw == 0)
    }

    @Test func inviteOnlyFromInactive() {
        var m = runningMachine()
        #expect(m.presentInvite().isEmpty)
    }

    @Test func offerGate() {
        #expect(OnboardingTutorialMachine.shouldOffer(skipKey: false, connected: true, completedAtPresent: false))
        #expect(!OnboardingTutorialMachine.shouldOffer(skipKey: true, connected: true, completedAtPresent: false))
        #expect(!OnboardingTutorialMachine.shouldOffer(skipKey: false, connected: false, completedAtPresent: false))
        #expect(!OnboardingTutorialMachine.shouldOffer(skipKey: false, connected: true, completedAtPresent: true))
    }
}

@Suite struct ObserverTests {
    @Test func phaseObserver() {
        let o = OnboardingTutorialMachine.observerEffects
        #expect(o(.running(.helpiiInterview), .running(.voiceHello), false).contains(.interviewEntered))
        #expect(o(.running(.drawDemo), .running(.helpiiInterview), false).contains(.interviewLeft))
        #expect(o(.running(.drawToAsk), .running(.drawDemo), false).contains(.clearCanvasIfDrawingVisible))
        #expect(o(.running(.finale), .running(.dictation), false).contains(.startFinalePrefetch))
        #expect(o(.inactive, .running(.finale), false).contains(.discardFinalePrefetch(reason: "the tour ended")))
        #expect(!o(.inactive, .running(.finale), true).contains(.discardFinalePrefetch(reason: "the tour ended")))
        #expect(o(.running(.voiceHello), .running(.micCheck), false) == [])
        #expect(o(.running(.drawDemo), .running(.helpiiInterview), false).contains(.voiceResetPrewarmedState))
    }
}

@Suite struct GateTests {
    @Test func bypassDoesNotWriteKey() {
        for reason in ["ptt", "text", "dictation"] {
            var m = OnboardingTutorialMachine()
            _ = m.presentInvite()
            let gate: OnboardingTutorialMachine.GateResult
            switch reason {
            case "ptt": gate = m.pushToTalkStart(now: now)
            case "text": gate = m.textOpenRequested(now: now)
            default: gate = m.dictationRequested(now: now)
            }
            #expect(gate.allowed)
            #expect(m.phase == .inactive)
            #expect(!gate.effects.contains(.writeTutorialCompletedAt))
            #expect(gate.effects.contains(.event(.init("onboarding_tutorial_resolved", ["outcome": "invite_bypassed_by_\(reason)"]))))
        }
    }

    @Test func pttPerStep() {
        var m = runningMachine()
        #expect(!m.pushToTalkStart(now: now).allowed)
        m = runningMachine(at: .voiceHello)
        #expect(m.pushToTalkStart(now: now).allowed)
        #expect(m.turnStartedOn == .voiceHello)
        m = runningMachine(at: .finale)
        #expect(m.pushToTalkStart(now: now).allowed)
        m = runningMachine(at: .helpiiDrive)
        m.driveDemoIsDriving = true
        #expect(!m.pushToTalkStart(now: now).allowed)
    }

    @Test func drawStartsStageOnce() {
        var m = runningMachine(at: .drawDemo)
        #expect(m.pushToTalkStart(now: now).effects == [.startDrawStage])
        #expect(m.pushToTalkStart(now: now).effects == [])
    }

    @Test func textAndDictationOnlyOnTheirSteps() {
        var m = runningMachine(at: .textMode)
        #expect(m.textOpenRequested(now: now).allowed)
        #expect(!m.dictationRequested(now: now).allowed)
        m = runningMachine(at: .dictation)
        #expect(m.dictationRequested(now: now).allowed)
        #expect(!m.textOpenRequested(now: now).allowed)
        m = runningMachine(at: .finale)
        #expect(m.dictationRequested(now: now).allowed)
        #expect(m.textOpenRequested(now: now).allowed)
    }

    @Test func refusalRateLimitedSixSeconds() {
        var m = runningMachine(at: .finale)
        m.sendOffInProgress = true
        #expect(hasBubble(m.pushToTalkStart(now: now).effects))
        #expect(!hasBubble(m.pushToTalkStart(now: now.addingTimeInterval(5.9)).effects))
        #expect(hasBubble(m.pushToTalkStart(now: now.addingTimeInterval(6)).effects))
    }

    @Test func composerRefusal() {
        var m = runningMachine(at: .voiceHello)
        let gate = m.composerSendRequested(now: now)
        #expect(!gate.allowed)
        #expect(gate.effects == [.cursorBubble(TourLines.composerRefusal, duration: 2.5)])
    }

    @Test func releaseConsumedOnDriveAfterHold() {
        var m = runningMachine(at: .helpiiDrive)
        #expect(!m.pushToTalkRelease(heldFor: 0.49).allowed)
        let gate = m.pushToTalkRelease(heldFor: 0.5)
        #expect(gate.allowed)
        #expect(gate.effects.contains(.driveDemoRelease))
    }

    @Test func tourLock() {
        #expect(!OnboardingTutorialMachine().isTourLocked)
        #expect(runningMachine().isTourLocked)
        #expect(!runningMachine(at: .helpiiInterview).isTourLocked)
        #expect(!runningMachine(at: .finale).isTourLocked)
        var m = OnboardingTutorialMachine()
        _ = m.presentInvite()
        #expect(m.isTourLocked)
    }
}

@Suite struct StepBehaviorTests {
    @Test func turnEndCompletesOnTurnSteps() {
        var m = runningMachine(at: .voiceHello)
        _ = m.pushToTalkStart(now: now)
        #expect(!m.turnEnded().isEmpty)
        #expect(m.completed.contains(.voiceHello))
        #expect(m.turnEnded().isEmpty)
    }

    @Test func turnEndWithoutTurnDoesNothing() {
        var m = runningMachine(at: .voiceHello)
        #expect(m.turnEnded().isEmpty)
        #expect(!m.completed.contains(.voiceHello))
    }

    @Test func drawTurnEndNeedsPresentation() {
        var m = runningMachine(at: .drawDemo)
        _ = m.pushToTalkStart(now: now)
        m.drawStageExists = false
        #expect(m.turnEnded().isEmpty)
        m.drawDidPresent = true
        #expect(m.turnEnded() == [.drawTurnEnded])
    }

    @Test func speakerPollThreshold() {
        var m = runningMachine(at: .speakerCheck)
        #expect(m.speakerPoll(volume: 0.05).isEmpty)
        let e = m.speakerPoll(volume: 0.051)
        #expect(e.contains(.event(.init("onboarding_tutorial_speaker_volume_fixed", ["source": "self"]))))
        #expect(e.contains(.scheduleAdvance(.speakerCheck, after: 1.6)))
    }

    @Test func composerAutoDismiss() {
        var m = runningMachine(at: .textMode)
        let open = m.composerOpened(now: now)
        #expect(open.contains(.scheduleComposerDismiss(armedAt: now, after: 3)))
        #expect(m.completed.contains(.textMode))
        #expect(m.composerDismissFired(armedAt: now.addingTimeInterval(1), inputActive: true).isEmpty)
        let fired = m.composerDismissFired(armedAt: now, inputActive: true)
        #expect(fired.contains(.closeComposer))
        #expect(fired.contains(.chime(.textClose, volume: 0.3)))
        #expect(fired.contains(.scheduleAdvance(.textMode, after: 2)))
        #expect(hasBubble(fired))
    }

    @Test func typingDisarms() {
        var m = runningMachine(at: .textMode)
        _ = m.composerOpened(now: now)
        let blank = m.composerTyped(text: "")
        let typed = m.composerTyped(text: "h")
        #expect(blank.isEmpty)
        #expect(typed == [.cancelComposerDismiss])
        #expect(m.composerArmedAt == nil)
        #expect(m.composerDismissFired(armedAt: now, inputActive: true).isEmpty)
    }

    @Test func navigatingAwayClosesComposer() {
        var m = runningMachine(at: .textMode)
        _ = m.composerOpened(now: now)
        let e = m.back()
        #expect(e.contains(.closeComposer))
        #expect(e.contains(.chime(.textClose, volume: 0.3)))
    }

    @Test func dictationAppendsAndCompletes() {
        var m = runningMachine(at: .dictation)
        let first = m.dictationTranscript("hello")
        #expect(first.consumed)
        #expect(m.dictationText == "hello")
        _ = m.dictationTranscript("there")
        #expect(m.dictationText == "hello there")
        m = runningMachine(at: .voiceHello)
        #expect(!m.dictationTranscript("x").consumed)
    }

    @Test func typingCompletesDictationUnlessBlank() {
        var m = runningMachine(at: .dictation)
        #expect(m.dictationTextChanged("  ").isEmpty)
        #expect(!m.dictationTextChanged("a").isEmpty)
    }
}

@Suite struct RuleTests {
    @Test func levelNormalization() {
        #expect(MicLevelRule.normalizedLevel(averagePowerDB: -60) == 0)
        #expect(MicLevelRule.normalizedLevel(averagePowerDB: -25) == 0.5)
        #expect(MicLevelRule.normalizedLevel(averagePowerDB: 3) == 1)
    }

    @Test func sampleDuration() {
        #expect(MicLevelRule.sampleDuration(.nan) == 0.02)
        #expect(MicLevelRule.sampleDuration(0) == 0.02)
        #expect(MicLevelRule.sampleDuration(2) == 0.5)
        #expect(MicLevelRule.sampleDuration(0.1) == 0.1)
    }

    @Test func sustainedRule() {
        var rule = MicLevelRule()
        _ = rule.ingest(level: 0.3, duration: 0.2)
        #expect(!rule.hasHeardSustainedLoudInput)
        _ = rule.ingest(level: 0.25, duration: 0.2) // exactly the threshold is not loud
        #expect(abs(rule.netLoudSeconds - 0.1) < 1e-9)
        _ = rule.ingest(level: 0.3, duration: 0.15)
        #expect(rule.hasHeardSustainedLoudInput)
    }

    @Test func netNeverNegative() {
        var rule = MicLevelRule()
        _ = rule.ingest(level: 0, duration: 0.5)
        #expect(rule.netLoudSeconds == 0)
    }

    @Test func meterDecay() {
        var rule = MicLevelRule()
        let first = rule.ingest(level: 1, duration: 0.02)
        let second = rule.ingest(level: 0, duration: 0.02)
        #expect(first == 1)
        #expect(abs(second - 0.82) < 1e-9)
    }

    @Test func meterBars() {
        #expect(MicMeterGeometry.effectiveLevel(0.14) == 0)
        #expect(MicMeterGeometry.effectiveLevel(1) == 1)
        let idle = MicMeterGeometry.bar(index: 0, effective: 0)
        #expect(!idle.isLit && idle.height == 26)
        #expect(idle.center == CGPoint(x: 4.5, y: 66))
        #expect(MicMeterGeometry.bar(index: 15, effective: 0).center.x == 229.5)
        let centre = MicMeterGeometry.bar(index: 7, effective: 1)
        let d = 0.5 / 7.5
        #expect(centre.isLit)
        #expect(abs(centre.height - (30 + 24 + (1 - d) * 56)) < 1e-9)
        // d * 0.85 = 0.85 at the edge: lit only above that.
        #expect(!MicMeterGeometry.bar(index: 0, effective: 0.85).isLit)
        #expect(MicMeterGeometry.bar(index: 0, effective: 0.86).isLit)
        #expect(CGFloat(MicMeterGeometry.barCount) * 15 - 6 == MicMeterGeometry.totalWidth)
        #expect(MicMeterGeometry.litColor(choice: 3) == (0.149, 0.761, 0.506))
        #expect(MicMeterGeometry.litColor(choice: 4) == (0.557, 0.361, 0.969))
        #expect(MicMeterGeometry.litColor(choice: 7) == (0.078, 0.722, 0.769))
    }

    @Test func windowSizes() {
        // Top padding 24, page 416 (440 on the interview step), gap 22, footer 34, bottom padding 24.
        #expect(TourWindowMetrics.totalHeight(step: .voiceHello) == 520)
        #expect(TourWindowMetrics.totalHeight(step: .helpiiInterview) == 544)
        #expect(TourWindowMetrics.totalHeight(step: .finale) == 520)
        #expect(TourWindowMetrics.pageHeight(step: .micCheck) == 416)
        #expect(TourWindowMetrics.pageHeight(step: .helpiiInterview) == 440)
        #expect(TourWindowMetrics.footerTop == 22)
        #expect(TourWindowMetrics.footerHeight == 34)
        #expect(TourWindowMetrics.outerPadding == 24)
        // The step list takes 150 of the width, which leaves the page 500, or 650 on the interview step.
        #expect(TourWindowMetrics.width(step: .micCheck) == 650)
        #expect(TourWindowMetrics.width(step: .finale) == 650)
        #expect(TourWindowMetrics.width(step: .helpiiInterview) == 800)
        #expect(OnboardingStyle.railWidth == 150)
        #expect(OnboardingPanelSpec.tutorial.contentSize.width == 650)
        // The tour's page is set out like the intro's: the same padding, and a footer row as tall as its buttons.
        #expect(TourWindowMetrics.outerPadding == OnboardingStyle.pagePadding)
        #expect(TourWindowMetrics.footerHeight == OnboardingStyle.controlHeight)
    }

    @Test func recenterThreshold() {
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)
        #expect(!TourWindowMetrics.needsRecenter(frame: CGRect(x: 250.5, y: 200, width: 500, height: 400), visibleFrame: visible))
        #expect(TourWindowMetrics.needsRecenter(frame: CGRect(x: 251, y: 200, width: 500, height: 400), visibleFrame: visible))
    }

    @Test func visibility() {
        let panel = CGRect(x: 0, y: 0, width: 100, height: 100)
        #expect(TourWindowVisibility.isVisible(panelFrame: panel, windowsAbove: nil))
        let cover = { (w: CGFloat, a: Double, l: Int) in TourWindowVisibility.Other(frame: CGRect(x: 0, y: 0, width: w, height: 100), alpha: a, layer: l) }
        #expect(TourWindowVisibility.isVisible(panelFrame: panel, windowsAbove: [cover(15, 1, 0)]))
        #expect(!TourWindowVisibility.isVisible(panelFrame: panel, windowsAbove: [cover(16, 1, 0)]))
        #expect(TourWindowVisibility.isVisible(panelFrame: panel, windowsAbove: [cover(100, 0.04, 0), cover(100, 1, 25)]))
    }

    @Test func modifierKeys() {
        #expect(TutorialModifierKey.keycapOrder(for: [.shift, .option, .control, .fn]) == [.fn, .control, .option, .shift])
        #expect(TutorialModifierKeyState(flags: 0x40000 | 0x80000).isPressed(.option))
        #expect(!TutorialModifierKeyState(flags: 0x40000).isPressed(.fn))
        #expect(HelpiiModifierFlagsChangeMonitor.pollInterval(trusted: true) == 0.5)
        #expect(HelpiiModifierFlagsChangeMonitor.pollInterval(trusted: false) == 0.05)
    }
}

@Suite struct TourRailTests {
    @Test func railTitles() {
        let titles = OnboardingTutorialStep.allCases.map { TourCopy.railTitle($0) }
        #expect(titles == [
            "Mic check", "Sound", "Talk to me", "About you", "Watch me", "Circle to ask", "Let me drive",
            "Type instead", "Screen dictation", "Dictate", "One more",
        ])
    }

    /// A row of the step list has 84 points for its title. A longer one is drawn smaller than its neighbours, so
    /// every title a run can show fits at full size, in the heavier weight the current row uses. The tour's and the
    /// intro's lists are the same list.
    @Test func everyTitleShownFitsItsRowAtFullSize() {
        #expect(TourRail.titleRoom == OnboardingStyle.railWidth - 2 * 10 - 2 * 8 - 14 - 2 * 8)
        let font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        func width(_ title: String) -> CGFloat { (title as NSString).size(withAttributes: [.font: font]).width }
        let shown = OnboardingTutorialStep.allCases.filter { !$0.isHidden(demoRun: false) || !$0.isHidden(demoRun: true) }
        #expect(shown.count == 10)
        for step in shown {
            let title = TourCopy.railTitle(step)
            #expect(width(title) <= TourRail.titleRoom, "\(title) is \(width(title)) wide")
        }
        for step in PreSignInIntroFlow(languageStepEnabled: true).railSteps {
            let title = IntroCopy.railTitles[step] ?? ""
            #expect(width(title) <= TourRail.titleRoom, "\(title) is \(width(title)) wide")
        }
    }

    @Test func rowsFollowTheStepOnShow() {
        var m = runningMachine()
        _ = m.advance(from: .micCheck, volume: 1, now: now, shortcut: "x")
        _ = m.advance(from: .voiceHello, volume: 1, now: now, shortcut: "x")
        #expect(m.runningStep == .helpiiInterview)
        let items = TourRail.items(for: m)
        let progress: [OnboardingRailItem.Progress] = [.done, .done, .current, .upcoming, .upcoming, .upcoming, .upcoming, .upcoming, .upcoming]
        #expect(items.map(\.title) == [
            "Mic check", "Talk to me", "About you", "Watch me", "Circle to ask", "Let me drive", "Type instead",
            "Dictate", "One more",
        ])
        #expect(items.map(\.id) == [0, 2, 3, 4, 5, 6, 7, 9, 10])
        #expect(items.map(\.progress) == progress)
        #expect(items.map(\.isReachable) == [true, true, true, false, false, false, false, false, false])
    }

    @Test func goingBackLeavesReachedStepsPickable() {
        var m = runningMachine()
        _ = m.advance(from: .micCheck, volume: 1, now: now, shortcut: "x")
        _ = m.advance(from: .voiceHello, volume: 1, now: now, shortcut: "x")
        _ = m.back()
        #expect(m.runningStep == .voiceHello)
        let items = TourRail.items(for: m)
        let progress: [OnboardingRailItem.Progress] = [.done, .current, .upcoming, .upcoming]
        #expect(Array(items.map(\.progress).prefix(4)) == progress)
        #expect(Array(items.map(\.isReachable).prefix(4)) == [true, true, true, false])
    }

    @Test func soundRowShowsOnlyWhenTheStepWasShown() {
        var m = runningMachine()
        #expect(!TourRail.items(for: m).contains { $0.title == "Sound" })
        _ = m.advance(from: .micCheck, volume: 0, now: now, shortcut: "x")
        let items = TourRail.items(for: m)
        #expect(items.count == 10)
        #expect(items[1].title == "Sound")
        #expect(items[1].progress == .current)
        #expect(items[0].progress == .done)
    }

    @Test func demoRunLeavesOutTheDrawRows() {
        var m = runningMachine()
        m.isDemoRun = true
        let titles = TourRail.items(for: m).map(\.title)
        #expect(titles == ["Mic check", "Talk to me", "About you", "Let me drive", "Type instead", "Dictate", "One more"])
    }

    @Test func rowMapsBackToItsStep() {
        let m = runningMachine()
        #expect(TourRail.items(for: m).compactMap { TourRail.step(for: $0) } == m.railSteps)
        #expect(TourRail.step(for: OnboardingRailItem(id: 99, title: "", progress: .upcoming)) == nil)
    }

    @Test func stepLabelCountsTheStepsOfThisRun() {
        var m = runningMachine()
        #expect(TourCopy.stepLabel(.micCheck, in: m.railSteps) == "Step 1 of 9")
        #expect(TourCopy.stepLabel(.voiceHello, in: m.railSteps) == "Step 2 of 9")
        #expect(TourCopy.stepLabel(.finale, in: m.railSteps) == "Step 9 of 9")
        #expect(TourCopy.stepLabel(.emailDraft, in: m.railSteps) == nil)
        _ = m.advance(from: .micCheck, volume: 0, now: now, shortcut: "x")
        #expect(TourCopy.stepLabel(.speakerCheck, in: m.railSteps) == "Step 2 of 10")
    }
}

private final class QuietMic: MicLevelSource {
    func start(deviceID: String?, onLevel: @escaping @Sendable (Double, Double) -> Void) {}
    func stop() {}
}

/// Offscreen layout only: hosting views are never placed in a window.
@MainActor @Suite struct TourLookTests {
    private func fit<V: View>(_ view: V) -> CGSize {
        let host = NSHostingView(rootView: view)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    private let environment = TourPageEnvironment(accent: .blue, accentCG: NSColor.blue.cgColor, microphoneName: "Built-in Microphone")
    private let appearance = InterviewAppearanceSource(appearance: OverlayCursorColorChoice.blue.classicAppearance)
    private let plainSteps: [OnboardingTutorialStep] = [.micCheck, .speakerCheck, .voiceHello, .drawDemo, .drawToAsk, .helpiiDrive, .textMode, .dictation, .finale]

    private func runningTour() -> OnboardingTourController {
        let tour = OnboardingTourController(host: TourHost(), defaults: MemoryDefaults(), clock: TestClock(), planBuilder: StubPlanBuilder())
        tour.presentInvite()
        tour.start()
        return tour
    }

    /// The size the view reports to its panel on each step. The view fixes this size itself, so this guards the
    /// numbers; what fills that size is measured in the two tests after this one.
    @Test func windowReportsItsSizeOnEveryStep() {
        let tour = runningTour()
        let window = OnboardingTutorialView(
            tour: tour, mic: TutorialMicLevelMonitor(source: QuietMic()), modifiers: HelpiiModifierFlagsChangeMonitor(),
            drive: nil, environment: environment, interviewAppearance: appearance)
        for step in plainSteps {
            tour.debugJump(to: step)
            #expect(fit(window) == CGSize(width: 650, height: 520), "step \(step)")
        }
        tour.debugJump(to: .helpiiInterview)
        #expect(fit(window) == CGSize(width: 800, height: 544))
    }

    /// The page side measured by itself, with nothing fixing its height from outside: the step's area, the gap, the
    /// footer row and the padding come to the window's height on every step. The footer keeps its height on the last
    /// step, where it has no Continue, and on the interview step, where Continue is hidden.
    @Test func pageColumnComesToTheWindowsHeightByItself() {
        let tour = runningTour()
        let drive = OnboardingDriveDemo(host: DriveHost(), clock: TestClock())
        for step in plainSteps + [.helpiiInterview] {
            tour.debugJump(to: step)
            let column = TourPageColumn(
                tour: tour, mic: TutorialMicLevelMonitor(source: QuietMic()), modifiers: HelpiiModifierFlagsChangeMonitor(),
                drive: drive, environment: environment, interviewAppearance: appearance)
            let width = TourWindowMetrics.width(step: step) - OnboardingStyle.railWidth
            #expect(fit(column.frame(width: width)).height == TourWindowMetrics.totalHeight(step: step), "step \(step)")
        }
    }

    /// The step list measured by itself needs less height than the window has, with all ten rows and "Skip tour"
    /// showing, so it never asks the window to grow. It is exactly as wide as the room the window leaves it.
    @Test func stepListFitsBesideThePage() {
        // Volume at zero adds the Sound row: the longest list a run has.
        let host = TourHost()
        host.volume = 0
        let tour = OnboardingTourController(host: host, defaults: MemoryDefaults(), clock: TestClock(), planBuilder: StubPlanBuilder())
        tour.presentInvite()
        tour.start()
        tour.advance(from: .micCheck)
        #expect(tour.machine.railSteps.count == 10 && tour.machine.showsSkip)
        let list = fit(TourStepList(tour: tour, accent: .blue))
        #expect(list.width == OnboardingStyle.railWidth)
        #expect(list.height <= TourWindowMetrics.totalHeight(step: .micCheck), "the list needs \(list.height)")
        #expect(list.height > 10 * 28)
    }

    /// The panel takes its size from this view. Offered more room than it needs, the view still asks for exactly its
    /// own size: the step list stretches to any height, and a window that followed it would keep the interview
    /// step's extra height on the steps after it.
    @Test func windowAsksForItsOwnSizeWhenOfferedMore() {
        let tour = runningTour()
        let window = OnboardingTutorialView(
            tour: tour, mic: TutorialMicLevelMonitor(source: QuietMic()), modifiers: HelpiiModifierFlagsChangeMonitor(),
            drive: nil, environment: environment, interviewAppearance: appearance)
        let roomy = CGSize(width: 2000, height: 2000)
        #expect(NSHostingController(rootView: window).sizeThatFits(in: roomy) == CGSize(width: 650, height: 520))
        tour.debugJump(to: .helpiiInterview)
        #expect(NSHostingController(rootView: window).sizeThatFits(in: roomy) == CGSize(width: 800, height: 544))
        tour.debugJump(to: .drawDemo)
        #expect(NSHostingController(rootView: window).sizeThatFits(in: roomy) == CGSize(width: 650, height: 520))
    }

    /// A page is given a fixed area: 416 points high, and 452 wide (the window's 650 less the 150 step list and 24
    /// of padding on each side). Its header and what it shows under it have to fit in that.
    @Test func everyPageFitsItsArea() {
        let tour = runningTour()
        let drive = OnboardingDriveDemo(host: DriveHost(), clock: TestClock())
        for step in plainSteps {
            tour.debugJump(to: step)
            let page = TourPage(
                tour: tour, mic: TutorialMicLevelMonitor(source: QuietMic()), modifiers: HelpiiModifierFlagsChangeMonitor(),
                drive: drive, environment: environment, interviewAppearance: appearance)
            #expect(fit(page.frame(width: 452)).height <= 416, "step \(step)")
        }
    }

    /// The lip under a key and the key's travel when held must not change the room the key takes.
    @Test func heldKeyKeepsItsSize() {
        for size in TutorialKeyCap.CapSize.allCases {
            let s = fit(TutorialKeyCap(symbol: "⌥", name: "option", isPressed: true, accent: .blue, size: size))
            #expect(s == CGSize(width: size.side, height: size.side))
        }
    }

    @Test func circleDrawingHasItsFixedSize() {
        #expect(fit(CircleAndAskIllustration(accent: .blue)) == CGSize(width: 300, height: 150))
        #expect(CircleAndAskIllustration.size == CGSize(width: 300, height: 150))
    }
}

@Suite struct DrawStageTests {
    private let t0 = Date(timeIntervalSince1970: 0)

    @Test func fadesOnFirstActivityAndPresentsAtDeadline() {
        var loop = DrawStageLoop(startedAt: t0)
        var s = DrawStageSnapshot()
        s.voiceIdle = false
        s.liveDrawingVisible = true
        do { let a = loop.tick(now: t0.addingTimeInterval(1), snapshot: s); #expect(a == .fadePanel(duration: 0.45)) }
        do { let a = loop.tick(now: t0.addingTimeInterval(2), snapshot: s); #expect(a == .keepGoing) }
        s.narrationAudioEndsAt = t0.addingTimeInterval(20)
        s.latestLineReleasedAt = t0.addingTimeInterval(5)
        do { let a = loop.tick(now: t0.addingTimeInterval(19.3), snapshot: s); #expect(a == .keepGoing) }
        do { let a = loop.tick(now: t0.addingTimeInterval(19.4), snapshot: s); #expect(a == .finish(presented: true)) }
    }

    @Test func lineAfterNarrationPushesDeadline() {
        var loop = DrawStageLoop(startedAt: t0)
        var s = DrawStageSnapshot()
        s.liveDrawingVisible = true
        s.voiceIdle = false
        _ = loop.tick(now: t0.addingTimeInterval(1), snapshot: s)
        s.narrationAudioEndsAt = t0.addingTimeInterval(5)
        s.latestLineReleasedAt = t0.addingTimeInterval(10)
        do { let a = loop.tick(now: t0.addingTimeInterval(12.4), snapshot: s); #expect(a == .keepGoing) }
        do { let a = loop.tick(now: t0.addingTimeInterval(12.6), snapshot: s); #expect(a == .finish(presented: true)) }
    }

    @Test func idleBreakBeforeAnyActivityWaitsEligibility() {
        var loop = DrawStageLoop(startedAt: t0)
        let idle = DrawStageSnapshot()
        do { let a = loop.tick(now: t0.addingTimeInterval(2.4), snapshot: idle); #expect(a == .keepGoing) }
        do { let a = loop.tick(now: t0.addingTimeInterval(2.5), snapshot: idle); #expect(a == .keepGoing) }
        do { let a = loop.tick(now: t0.addingTimeInterval(3.8), snapshot: idle); #expect(a == .keepGoing) }
        do { let a = loop.tick(now: t0.addingTimeInterval(3.91), snapshot: idle); #expect(a == .finish(presented: false)) }
    }

    @Test func steppedAsideIdleBreaksFast() {
        var loop = DrawStageLoop(startedAt: t0)
        var s = DrawStageSnapshot()
        s.streamingNarration = true
        _ = loop.tick(now: t0.addingTimeInterval(1), snapshot: s)
        s.streamingNarration = false
        do { let a = loop.tick(now: t0.addingTimeInterval(2), snapshot: s); #expect(a == .keepGoing) }
        do { let a = loop.tick(now: t0.addingTimeInterval(2.16), snapshot: s); #expect(a == .finish(presented: false)) }
    }

    @Test func limit() {
        var loop = DrawStageLoop(startedAt: t0)
        do { let a = loop.tick(now: t0.addingTimeInterval(240), snapshot: DrawStageSnapshot()); #expect(a == .finish(presented: false)) }
    }

    @Test func stageManagerHandoff() {
        var loop = DrawStageLoop(startedAt: t0)
        do { let a = loop.stageManagerHandoff(stageManagerEnabled: false, appActive: true, knowsLiveUserApp: true); #expect(a == nil) }
        do { let a = loop.stageManagerHandoff(stageManagerEnabled: true, appActive: true, knowsLiveUserApp: true); #expect(a == 0.7) }
        #expect(loop.steppedAside && loop.activatedUsersApp)
        do { let a = loop.stageManagerHandoff(stageManagerEnabled: true, appActive: true, knowsLiveUserApp: true); #expect(a == nil) }
    }
}
