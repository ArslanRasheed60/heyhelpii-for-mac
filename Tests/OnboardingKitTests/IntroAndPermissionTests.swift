import Foundation
import Testing
@testable import OnboardingKit

private extension PreSignInIntroFlow {
    /// Welcome, the model page and the voice page in one go: where every later step is walked from.
    mutating func walkPastSetup() {
        begin()
        continueFromModel()
        continueFromVoice()
    }
}

@Suite struct IntroGraphTests {
    @Test func reachablePathWithoutLanguage() {
        var f = PreSignInIntroFlow()
        #expect(f.step == .whatIsHelpii)
        f.begin()
        #expect(f.step == .modelSetup)
        f.continueFromModel()
        #expect(f.step == .voiceSetup)
        f.continueFromVoice()
        #expect(f.step == .whereHeardAbout)
        let advances = f.pick(.google)
        #expect(advances)
        f.channelAdvanceFired()
        #expect(f.step == .openHelpii)
        f.colorPicked()
        #expect(f.step == .hatched)
    }

    @Test func languageFlag() {
        var f = PreSignInIntroFlow(languageStepEnabled: true)
        f.walkPastSetup()
        _ = f.pick(.friend)
        f.channelAdvanceFired()
        #expect(f.step == .pickLanguage)
        f.continueFromLanguage()
        #expect(f.step == .openHelpii)
        #expect(f.backTarget == .pickLanguage)
    }

    @Test func backTable() {
        var f = PreSignInIntroFlow()
        #expect(f.backTarget == nil)
        f.begin()
        #expect(f.backTarget == .whatIsHelpii)
        f.continueFromModel()
        #expect(f.backTarget == .modelSetup)
        f.continueFromVoice()
        #expect(f.backTarget == .voiceSetup)
        _ = f.pick(.x)
        f.channelAdvanceFired()
        #expect(f.backTarget == .whereHeardAbout)
        f.colorPicked()
        #expect(f.backTarget == nil)
    }

    /// Back walks the same pages the other way, one at a time.
    @Test func backWalksTheSetupPagesTheOtherWay() {
        var f = PreSignInIntroFlow()
        f.walkPastSetup()
        f.goBack()
        #expect(f.step == .voiceSetup)
        f.goBack()
        #expect(f.step == .modelSetup)
        f.goBack()
        #expect(f.step == .whatIsHelpii)
        f.goBack()
        #expect(f.step == .whatIsHelpii)
    }

    /// Each setup page is left only by its own button, from its own page.
    @Test func setupStepsOnlyMoveFromTheirOwnPage() {
        var f = PreSignInIntroFlow()
        f.continueFromModel()
        f.continueFromVoice()
        #expect(f.step == .whatIsHelpii)
        f.begin()
        f.begin()
        f.continueFromVoice()
        #expect(f.step == .modelSetup)
        f.continueFromModel()
        f.continueFromModel()
        #expect(f.step == .voiceSetup)
    }

    @Test func railListsThePagesInWalkingOrder() {
        #expect(PreSignInIntroFlow().railSteps == [.whatIsHelpii, .modelSetup, .voiceSetup, .whereHeardAbout, .openHelpii, .hatched])
        #expect(PreSignInIntroFlow(languageStepEnabled: true).railSteps == [.whatIsHelpii, .modelSetup, .voiceSetup, .whereHeardAbout, .pickLanguage, .openHelpii, .hatched])
        // Every page in the rail has a name, a title and a line under it. The line is short: anything longer is
        // behind the page's info button.
        for step in PreSignInIntroFlow(languageStepEnabled: true).railSteps {
            #expect(IntroCopy.railTitles[step]?.isEmpty == false, "step \(step)")
            #expect(!IntroCopy.title(step, name: nil).isEmpty, "step \(step)")
            #expect(!IntroCopy.subtitle(step).isEmpty, "step \(step)")
            #expect(IntroCopy.subtitle(step).split(separator: " ").count <= 12, "step \(step)")
            #expect(IntroCopy.info(step)?.isEmpty != true, "step \(step)")
        }
        #expect(IntroCopy.info(.modelSetup)?.contains("Keychain") == true)
        #expect(IntroCopy.info(.voiceSetup)?.contains("built-in voice") == true)
        #expect(PreSignInIntroStep.modelSetup.rawValue == 9 && PreSignInIntroStep.voiceSetup.rawValue == 10)
        #expect(PreSignInIntroStep.modelSetup.analyticsName == "model_setup" && PreSignInIntroStep.voiceSetup.analyticsName == "voice_setup")
    }

    @Test func footers() {
        var f = PreSignInIntroFlow()
        #expect(f.hasFooter)
        f.begin()
        #expect(f.hasFooter)
        f.continueFromModel()
        #expect(f.hasFooter)
        f.continueFromVoice()
        #expect(!f.hasFooter)
        let advances = f.pick(.other)
        #expect(!advances)
        #expect(f.hasFooter)
        #expect(f.submitOther() == "skipped")
        #expect(f.step == .openHelpii)
        #expect(!f.hasFooter)
    }

    @Test func otherFilledAndClipped() {
        var f = PreSignInIntroFlow()
        f.walkPastSetup()
        f.setOtherDetail(String(repeating: "a", count: 300))
        #expect(f.otherDetail.count == 280)
        #expect(f.submitOther() == "filled")
    }

    @Test func staleAdvanceIsIgnored() {
        var f = PreSignInIntroFlow()
        f.channelAdvanceFired()
        #expect(f.step == .whatIsHelpii)
    }

    @Test func discoveryOrder() {
        #expect(DiscoveryChannel.allCases.map(\.title) == ["Instagram Ad", "Instagram", "YouTube Ad", "YouTube", "TikTok", "X/Twitter", "LinkedIn", "Reddit", "ChatGPT", "Claude", "Google", "A friend", "Other"])
    }

    @Test func deadSteps() {
        #expect(PreSignInIntroStep.allCases.filter { !$0.isReachable }.map(\.rawValue) == [1, 2, 7, 8])
    }

    @Test func displayName() {
        #expect(IntroCopy.displayName(fullName: "Ada Lovelace", email: nil) == "Ada")
        #expect(IntroCopy.displayName(fullName: nil, email: "john.smith@x.io") == "John")
        #expect(IntroCopy.displayName(fullName: nil, email: "a@x.io") == nil)
        #expect(IntroCopy.title(.hatched, name: nil) == "Hello")
        #expect(IntroCopy.title(.hatched, name: "Ada") == "Hi, Ada")
    }

    @Test func languageLimit() {
        var picked: [String] = []
        for code in ["a", "b", "c", "d", "e", "f"] { picked = PreSignInIntroFlow.toggleLanguage(code, in: picked).picked }
        let full = PreSignInIntroFlow.toggleLanguage("g", in: picked)
        #expect(full.limitReached && full.picked.count == 6)
        #expect(PreSignInIntroFlow.toggleLanguage("a", in: picked).picked.count == 5)
        #expect(PreSignInIntroFlow.languageAnalyticsValue([]) == "automatic")
        #expect(PreSignInIntroFlow.languageAnalyticsValue(["a", "b"]) == "a,b")
    }
}

@Suite struct HatchTests {
    @Test func stagesFullMotion() {
        let s = HatchTimeline.stages(reduceMotion: false)
        #expect(s[0] == HatchStage(.easeOut(0.55), glow: 1, sleep: 0.6))
        #expect(s[1] == HatchStage(.easeOut(0.3), glyph: 1))
        #expect(s[2...5].map(\.progress) == [0.5, 0.34, 0.55, 0.32])
        #expect(s[2...5].map(\.rotation) == [14, -12, 16, -10])
        #expect(s[6] == HatchStage(.easeIn(0.4), progress: 0.22, rotation: -6, sleep: 0.4))
        #expect(s[7] == HatchStage(.spring(response: 0.5, damping: 0.55), progress: 1, rotation: 0, sleep: 0.7))
    }

    @Test func reduceMotion() {
        #expect(HatchTimeline.stages(reduceMotion: true) == [HatchStage(.easeOut(0.6), progress: 1, glyph: 1, glow: 1, sleep: 0.7)])
    }

    @Test func swatchReveal() {
        #expect(HatchTimeline.swatchReveal(amount: 0, index: 0) == 0)
        #expect(HatchTimeline.swatchReveal(amount: 1, index: 0) == 1)
        #expect(abs(HatchTimeline.swatchReveal(amount: 0.5, index: 1) - 0.39 / 0.56) < 1e-9)
    }

    /// The title, the message and the button come in 60 ms apart, 30 with Reduce Motion, on a curve that settles
    /// without overshoot.
    @Test func revealPacing() {
        #expect(HatchTimeline.revealGap(reduceMotion: false) == 0.06)
        #expect(HatchTimeline.revealGap(reduceMotion: true) == 0.03)
        #expect(HatchTimeline.revealAnimation(reduceMotion: false) == .timingCurve(0.23, 1, 0.32, 1, duration: 0.4))
        #expect(OnboardingAnimationSpec.settleCurveControlY == 1)
    }

    /// The mark takes off from the middle of the intro panel's page: the page starts after the 150-point step list,
    /// so that is 75 points right of the panel's own middle, at the panel's mid height.
    @Test func flightStartsInTheMiddleOfThePage() {
        let panel = CGRect(x: 400, y: 300, width: 600, height: 320)
        let start = HatchFlight.startPoint(panelFrame: panel, railWidth: IntroWindowMetrics.railWidth)
        #expect(start == CGPoint(x: 775, y: 460))
        // The same point measured from the panel's left edge: the list, then half the page.
        #expect(start.x - panel.minX == IntroWindowMetrics.railWidth + IntroWindowMetrics.pageWidth / 2)
        // Without a step list it is the panel's own middle.
        #expect(HatchFlight.startPoint(panelFrame: panel, railWidth: 0) == CGPoint(x: panel.midX, y: panel.midY))
    }

    @Test func flightGeometry() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        #expect(HatchFlight.landingPoint(screen: screen, hardwareNotchWidth: 100, hasHardwareNotch: true) == CGPoint(x: 594, y: 784))
        #expect(HatchFlight.landingPoint(screen: screen, hardwareNotchWidth: 300, hasHardwareNotch: false) == CGPoint(x: 659, y: 790))
        let start = CGPoint(x: 100, y: 400)
        let landing = CGPoint(x: 600, y: 16)
        let mid = HatchFlight.mid(start: start, landing: landing)
        #expect(mid.position == CGPoint(x: 328, y: -64))
        #expect(mid.scale == 0.78 && mid.rotation == -14 && mid.glow == 0.78)
        let end = HatchFlight.end(start: start, landing: landing)
        #expect(end.position == CGPoint(x: 556, y: 16))
        #expect(end.scale == 0.26 && end.opacity == 0 && end.rotation == -32 && end.glow == 0.2)
    }

    @Test func flightEventTimes() {
        #expect(HatchFlight.events.map(\.time) == [0.72, 0.96, 3.46, 3.68])
        #expect(HatchFlight.events.map(\.event) == [.notchShouldExpand, .landed, .peekFinishing, .completed])
    }

    @MainActor @Test func flightRunsInOrder() async {
        let clock = TestClock()
        let model = IntroHatchFlightViewModel(start: .zero, landing: CGPoint(x: 100, y: 10), clock: clock)
        var events: [HatchFlight.Event] = []
        await model.run { events.append($0) }
        #expect(events == [.notchShouldExpand, .landed, .peekFinishing, .completed])
        #expect(abs(clock.sleeps.reduce(0, +) - 3.68) < 1e-9)
        #expect(model.pose.opacity == 0)
    }

    @MainActor @Test func hatchRunnerEndsRevealed() async {
        let clock = TestClock()
        var flow = PreSignInIntroFlow()
        flow.walkPastSetup()
        _ = flow.pick(.x)
        flow.channelAdvanceFired()
        flow.colorPicked()
        let model = PreSignInIntroViewModel(flow: flow, isConnected: true, clock: clock)
        var chimes: [OnboardingChime] = []
        model.onChime = { chime, _ in chimes.append(chime) }
        model.stepChanged()
        await model.waitForHatch()
        #expect(chimes == [.hatching])
        #expect(model.hatchProgress == 1 && model.hatchRotation == 0 && model.hatchGlyphOpacity == 1)
        #expect(model.titleReveal == 1 && model.bodyReveal == 1 && model.ctaReveal == 1)
    }

    @MainActor @Test func colorsRevealOnlyOnceTheStepsViewAsks() {
        var flow = PreSignInIntroFlow()
        flow.walkPastSetup()
        _ = flow.pick(.x)
        let model = PreSignInIntroViewModel(flow: flow, clock: TestClock())
        model.revealColors(reduceMotion: true)
        #expect(model.colorReveal == 0)
        model.flow.channelAdvanceFired()
        model.stepChanged()
        #expect(model.colorReveal == 0)
        model.revealColors(reduceMotion: true)
        #expect(model.colorReveal == 1)
    }

    @MainActor @Test func giveHomeHandsOffAfterLanding() async {
        let clock = TestClock()
        var flow = PreSignInIntroFlow()
        flow.walkPastSetup()
        _ = flow.pick(.x)
        flow.channelAdvanceFired()
        flow.colorPicked()
        let model = PreSignInIntroViewModel(flow: flow, clock: clock)
        var chimes: [OnboardingChime] = []
        var handed = 0
        model.onChime = { chime, _ in chimes.append(chime) }
        model.onHandoffToNotch = { handed += 1 }
        await model.giveHome()
        #expect(chimes == [.helpiiQuestion, .helpiiSurprised])
        #expect(handed == 1)
        #expect(model.hatchPowerUpWiggle == 1)
        #expect(clock.sleeps == [0.25, 0.32, 0.75])
        await model.giveHome() // opacity 0 now: guarded
        #expect(handed == 1)
    }

    @Test func panelSpecs() {
        #expect(OnboardingPanelSpec.intro.contentSize == CGSize(width: 600, height: 320))
        #expect(OnboardingPanelSpec.tutorial.contentSize == CGSize(width: 650, height: 420))
        // The intro panel is exactly the step list plus the page.
        #expect(IntroWindowMetrics.railWidth == 150 && IntroWindowMetrics.pageWidth == 450)
        #expect(IntroWindowMetrics.width == OnboardingPanelSpec.intro.contentSize.width)
        #expect(OnboardingPanelSpec.tutorial.collectionBehaviorRaw == 0x100)
        let flight = OnboardingPanelSpec.hatchFlight(screenSize: CGSize(width: 10, height: 10))
        #expect(flight.level == 102 && flight.ignoresMouse && !flight.hasShadow && flight.nonactivating)
        // The two windows are drawn dark in Light mode too, so their panels are dark: spinners, selected text and
        // scroll bars are then made for a dark window. The flight overlay holds nothing the system draws.
        #expect(OnboardingPanelSpec.intro.isDark && OnboardingPanelSpec.tutorial.isDark && !flight.isDark)
    }
}

@Suite struct SequenceTests {
    @Test func introGate() {
        let d = MemoryDefaults()
        #expect(OnboardingFlags(defaults: d, connected: false).shouldShowIntro)
        #expect(OnboardingFlags(defaults: d, connected: true).shouldShowIntro)
        d.set(true, forKey: OnboardingDefaultsKey.onboardingCompleted)
        #expect(!OnboardingFlags(defaults: d, connected: true).shouldShowIntro)
        #expect(OnboardingFlags(defaults: d, connected: false).shouldShowIntro)
        d.set(true, forKey: OnboardingDefaultsKey.introDismissed)
        #expect(!OnboardingFlags(defaults: d, connected: false).shouldShowIntro)
    }

    @Test func notchBlocks() {
        let d = MemoryDefaults()
        #expect(OnboardingFlags(defaults: d, connected: false).notchBlock(pending: nil) == .signedOut)
        #expect(OnboardingFlags(defaults: d, connected: true).notchBlock(pending: .microphone) == .permissionIntro)
        d.set(true, forKey: OnboardingDefaultsKey.permissionIntroAcknowledged)
        #expect(OnboardingFlags(defaults: d, connected: true).notchBlock(pending: .accessibility) == .permission(.accessibility))
        #expect(OnboardingFlags(defaults: d, connected: true).notchBlock(pending: nil) == .meetHelpii)
        d.set(true, forKey: OnboardingDefaultsKey.onboardingCompleted)
        #expect(OnboardingFlags(defaults: d, connected: true).notchBlock(pending: nil) == .ready)
    }

    @Test func completedIsWrittenAtVideoStart() {
        let d = MemoryDefaults()
        var s = OnboardingSequence(defaults: d)
        let e = s.startOnboarding()
        #expect(d.bool(forKey: OnboardingDefaultsKey.onboardingCompleted))
        #expect(e.contains(.showVideoOverlay))
        #expect(s.showOnboardingVideo)
    }

    @Test func escapeArmsThenConfirmsWithinTwoSeconds() {
        var s = OnboardingSequence(defaults: MemoryDefaults())
        _ = s.startOnboarding()
        let t = Date(timeIntervalSince1970: 10)
        _ = s.escapePressed(now: t, secondsRemaining: 5)
        #expect(s.showOnboardingVideo)
        _ = s.escapePressed(now: t.addingTimeInterval(2.5), secondsRemaining: 5)
        #expect(s.showOnboardingVideo) // re-armed
        _ = s.escapePressed(now: t.addingTimeInterval(4.5), secondsRemaining: 5)
        #expect(!s.showOnboardingVideo)
    }

    @Test func replayRemovesDateNotCompleted() {
        let d = MemoryDefaults()
        d.set(true, forKey: OnboardingDefaultsKey.onboardingCompleted)
        d.set(5.0, forKey: OnboardingDefaultsKey.tutorialCompletedAt)
        var s = OnboardingSequence(defaults: d)
        #expect(s.canReplay(connected: true, busy: false, tutorialActive: false))
        #expect(!s.canReplay(connected: true, busy: false, tutorialActive: true))
        let e = s.replay()
        #expect(d.object(forKey: OnboardingDefaultsKey.tutorialCompletedAt) == nil)
        #expect(d.bool(forKey: OnboardingDefaultsKey.onboardingCompleted))
        #expect(s.isReplayFromSettings)
        #expect(e.contains(.showVideoOverlay))
        #expect(!e.contains(.recordFirstLaunchDate))
    }

    @Test func resetClearsKeys() {
        let d = MemoryDefaults()
        d.set(true, forKey: OnboardingDefaultsKey.onboardingCompleted)
        d.set(1.0, forKey: OnboardingDefaultsKey.tutorialCompletedAt)
        d.set(true, forKey: OnboardingDefaultsKey.skipOnboardingVideo)
        var s = OnboardingSequence(defaults: d)
        #expect(s.reset().contains(.postIntroReset))
        #expect(!d.bool(forKey: OnboardingDefaultsKey.onboardingCompleted))
        #expect(d.object(forKey: OnboardingDefaultsKey.skipOnboardingVideo) == nil)
    }

    @Test func storedKeyNamesDoNotChange() {
        #expect(OnboardingDefaultsKey.tutorialCompletedAt == "helpii.onboarding.tutorialCompletedAt.v1")
        #expect(OnboardingDefaultsKey.introDismissed == "helpii.preSignInIntro.dismissed.v2")
        #expect(OnboardingDefaultsKey.languageStepEnabled == "HelpiiOnboardingLanguageStepEnabled")
    }

    @Test func acknowledgeWithWelcome() {
        let d = MemoryDefaults()
        let s = OnboardingSequence(defaults: d)
        let r = s.acknowledgePermissionIntro(introHomeWelcomeActive: true, allPermissionsGranted: false)
        #expect(d.bool(forKey: OnboardingDefaultsKey.permissionIntroAcknowledged))
        #expect(d.bool(forKey: OnboardingDefaultsKey.introDismissed))
        #expect(r.effects.contains(.postShowPanel))
        #expect(!r.startOnboarding)
    }
}

@Suite struct PermissionTests {
    @Test func primaryTitles() {
        let t = PermissionCopy.primaryTitle
        #expect(t(.microphone, .notDetermined) == "Grant Microphone")
        #expect(t(.screenContent, .notDetermined) == "Grant Access")
        #expect(t(.microphone, .prompting) == "Granting…")
        #expect(t(.accessibility, .prompting) == "Waiting…")
        #expect(t(.screenContent, .waitingForPicker) == "Granting…")
        #expect(t(.accessibility, .waitingForPicker) == "Waiting…")
        #expect(t(.microphone, .restartRequired) == "Quit & Reopen HeyHelpii")
        #expect(t(.accessibility, .restartRequired) == "Open")
        #expect(t(.screenRecording, .granted) == "Granted")
        #expect(t(.screenContent, .denied) == "Try Again")
    }

    @Test func privacyLines() {
        let l = PermissionCopy.privacyLine
        #expect(l(.accessibility, .waitingInSettings) == "Add me under Accessibility.")
        #expect(l(.screenRecording, .prompting) == "When asked, pick Open System Settings.")
        #expect(l(.microphone, .prompting) == "Choose Allow when your Mac asks.")
        #expect(l(.screenContent, .denied) == "The test screenshot didn’t work. Try again.")
        #expect(l(.accessibility, .restartRequired) == "Allow me in Settings to wrap up.")
    }

    @Test func settingsURLs() {
        #expect(PermissionKind.microphone.settingsURL == "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        #expect(PermissionKind.screenRecording.settingsURL?.hasSuffix("Privacy_ScreenCapture") == true)
        #expect(PermissionKind.screenContent.settingsURL == nil)
    }

    @Test func machineWalkAndCelebration() {
        var m = PermissionFlowMachine()
        #expect(m.active == .microphone)
        #expect(m.card?.eyebrowText == "1 of 4 · Microphone")
        m.apply(.promptedBySystem, to: .microphone)
        #expect(m.card?.primaryActionTitle == "Granting…")
        #expect(m.card?.isPrimaryActionEnabled == false)
        m.promptEnded(.microphone)
        #expect(m.status(.microphone) == .denied)
        m.observed(.microphone, granted: true, needsRestart: false)
        #expect(m.card?.title == "Got it")
        #expect(m.card?.explanation == "Microphone is ready.")
        #expect(m.card?.showsSuccessTreatment == true)
        m.celebrationFinished()
        #expect(m.active == .accessibility)
        m.apply(.openedSystemSettings, to: .accessibility)
        #expect(m.status(.accessibility) == .waitingInSettings)
        m.observed(.accessibility, granted: false, needsRestart: true)
        #expect(m.status(.accessibility) == .restartRequired)
        for kind in PermissionKind.allCases { m.apply(.alreadyGranted, to: kind) }
        m.celebrationFinished()
        #expect(m.allGranted)
        #expect(m.card == nil)
    }

    @Test func relaunch() {
        let args = PermissionCopy.relaunchArguments(pid: 42, appPath: "/A.app")
        #expect(args[0] == "-c")
        #expect(args[1].contains("-lt 300"))
        #expect(args[2...] == ["heyhelpii-relaunch", "42", "/A.app"])
    }

    @Test func allStepCopyIsPresent() {
        for kind in PermissionKind.allCases {
            for status in PermissionStatus.allCases {
                #expect(!PermissionCopy.stepCopy(kind, status).headline.isEmpty)
                #expect(!PermissionCopy.privacyLine(kind, status).isEmpty)
            }
        }
    }

    @Test func guideTimers() {
        #expect(PermissionGuideTiming.trackingInterval == 0.15)
        #expect(PermissionGuideTiming.panelLevel == 3)
        #expect(PermissionCopy.celebrationHold == 1.2)
    }
}
