import Foundation
import Testing
@testable import DictationKit

@Suite @MainActor struct ControllerStartTests {
    @Test func noAccessibilityShowsTheErrorAndStartsNothing() {
        let rig = Rig()
        rig.permissions.isAccessibilityTrusted = false
        rig.press()
        #expect(!rig.controller.isSessionActive)
        #expect(rig.microphone.startCount == 0)
        #expect(rig.lastLabel == "Dictation needs Accessibility turned on for HeyHelpii.")
        #expect(rig.errors == ["Dictation needs Accessibility turned on for HeyHelpii."])
        #expect(rig.controller.engagement == .idle)
    }

    @Test func anUndeterminedMicrophoneOnlyRequests() {
        let rig = Rig()
        rig.permissions.microphoneAuthorization = .notDetermined
        rig.press()
        #expect(rig.permissions.microphoneRequests == 1)
        #expect(!rig.controller.isSessionActive)
        #expect(rig.errors.isEmpty)
        #expect(rig.labels.isEmpty)
    }

    @Test(arguments: [DictationAuthorization.denied, .restricted])
    func aRefusedMicrophoneShowsTheError(state: DictationAuthorization) {
        let rig = Rig()
        rig.permissions.microphoneAuthorization = state
        rig.press()
        #expect(!rig.controller.isSessionActive)
        #expect(rig.lastLabel == "Dictation needs access to your microphone.")
        #expect(rig.errors == ["Dictation needs access to your microphone."])
    }

    @Test func accessibilityIsCheckedBeforeTheMicrophone() {
        let rig = Rig()
        rig.permissions.isAccessibilityTrusted = false
        rig.permissions.microphoneAuthorization = .notDetermined
        rig.press()
        #expect(rig.permissions.microphoneRequests == 0)
    }

    @Test func theLocalRecognizerPermissionIsGatedTheSameWay() {
        let rig = Rig()
        rig.permissions.speechRecognitionAuthorization = .notDetermined
        rig.press()
        #expect(rig.permissions.speechRequests == 1)
        #expect(!rig.controller.isSessionActive)

        rig.permissions.speechRecognitionAuthorization = .denied
        rig.press()
        #expect(!rig.controller.isSessionActive)
        #expect(rig.errors == [DictationCopy.speechRecognitionNeeded])
    }

    @Test func theFailureLabelClearsAfter2Point5SecondsIfUnchanged() {
        let rig = Rig()
        rig.permissions.microphoneAuthorization = .denied
        rig.press()
        rig.clock.advance(by: 2.49)
        #expect(rig.controller.currentNotchLabel == "Dictation needs access to your microphone.")
        rig.clock.advance(by: 0.02)
        #expect(rig.controller.currentNotchLabel == nil)
        #expect(rig.labels.last?.isRecording == false)
    }

    @Test func theFailureLabelLeavesALaterLabelAlone() {
        let rig = Rig()
        rig.permissions.microphoneAuthorization = .denied
        rig.press()
        rig.permissions.microphoneAuthorization = .authorized
        rig.clock.advance(by: 1)
        rig.press()
        rig.clock.advance(by: 2)
        #expect(rig.controller.currentNotchLabel == "Dictating")
    }

    @Test func aLongFailureMessageShowsTheFallbackLabelAndReportsTheFullMessage() {
        let rig = Rig()
        rig.press()
        let long = String(repeating: "x", count: 65)
        rig.microphone.fail(FakeError(message: long))
        #expect(rig.lastLabel == "Dictation failed. Try again")
        #expect(rig.errors == [long])
    }

    @Test func a64CharacterFailureMessageIsShownAsIs() {
        let rig = Rig()
        rig.press()
        let message = String(repeating: "x", count: 64)
        rig.microphone.fail(FakeError(message: message))
        #expect(rig.lastLabel == message)
        #expect(rig.labels.last?.isRecording == false)
    }

    @Test func aPressStartsEverythingInContractOrder() {
        let rig = Rig()
        rig.field.value = "hello"
        rig.press()
        #expect(rig.controller.isSessionActive)
        #expect(rig.controller.engagement == .holding)
        #expect(rig.chimes.played == [.sessionStartCue])
        #expect(rig.labels.count == 1)
        #expect(rig.labels[0].label == "Dictating")
        #expect(rig.labels[0].isRecording)
        #expect(rig.factory.made.count == 1)
        #expect(rig.stream.startCount == 1)
        #expect(rig.microphone.startCount == 1)
        #expect(rig.allLogs.contains { $0.contains("focus target captured") })
    }

    @Test func theMicrophoneRunningCallbackReleasesTheStartCue() {
        let rig = Rig()
        rig.press()
        #expect(rig.chimes.microphoneRunningCount == 0)
        rig.microphone.reportRunning()
        #expect(rig.chimes.microphoneRunningCount == 1)
    }

    @Test func noFocusStoresTheKeyDownApp() {
        let rig = Rig(focusField: false)
        rig.workspace.add(300, bundle: "com.openai.chat", name: "ChatGPT", frontmost: true)
        rig.press()
        #expect(rig.allLogs.contains { $0.contains("focus target none") })
        rig.clock.advance(by: 1)
        rig.release()
        rig.clock.advance(by: 0.15)
        rig.stream.deliver("hello there")
        // ChatGPT is on the blind paste list, so the text went out with no restore.
        #expect(rig.reports.last?.outcome == .blindPasted)
        #expect(rig.reports.last?.targetAppName == "ChatGPT")
        #expect(rig.keyEvents.events.contains(.key(code: 9, flags: 0x100000, isDown: true, pid: 300)))
    }

    @Test func aCapturedFieldLeavesNoKeyDownApp() {
        let rig = Rig()
        rig.workspace.add(200, bundle: "com.openai.chat", name: "ChatGPT", frontmost: true)
        rig.field.strings[DictationAXAttribute.role] = DictationAXRole.textField
        rig.field.strings[DictationAXAttribute.subrole] = DictationAXRole.secureTextField
        rig.dictateAndRelease()
        rig.stream.deliver("hello")
        // The capture was secure, so there is no key-down app and blind paste cannot run.
        #expect(rig.reports.last?.outcome == .copiedToClipboard)
        #expect(rig.reports.last?.failureReason == "secure_field")
    }

    @Test func theTranscriberGetsCustomWordsThenContextTerms() {
        let rig = Rig()
        rig.field.value = "Ask about parseJSON and the API today"
        rig.press()
        #expect(rig.stream.knownTerms == ["HeyHelpii", "Claude", "parseJSON", "API"])
    }

    @Test func knownTermsStopAt50() {
        let rig = Rig()
        rig.store.values[DictationDefaultsKey.customWords] = (1...50).map { "word\($0)" }.joined(separator: "\n")
        rig.field.value = "parseJSON API"
        rig.press()
        #expect(rig.stream.knownTerms.count == 50)
        #expect(!rig.stream.knownTerms.contains("parseJSON"))
    }

    @Test func aColdStartBatchClientKnowsOnlyTheCustomWords() {
        let rig = Rig()
        rig.field.value = "parseJSON"
        rig.press()
        rig.microphone.emit(bytes: 16_000)
        rig.stream.fail()
        rig.clock.advance(by: 1)
        rig.release()
        rig.clock.advance(by: 0.15)
        #expect(rig.batch.requests.count == 1)
        #expect(rig.batch.requests[0].context.knownTerms == ["HeyHelpii", "Claude"])
    }

    @Test func tutorialWordsArePrependedWhileTheTutorialRuns() {
        let rig = Rig()
        rig.store.values[DictationDefaultsKey.customWords] = "Zed"
        rig.tutorial.tutorialPhase = .running(.dictation)
        rig.press()
        #expect(rig.stream.knownTerms.prefix(3) == ["Claude", "HeyHelpii", "Zed"])
    }

    @Test func tutorialWordsAreNotAddedAtTheFinale() {
        let rig = Rig()
        rig.store.values[DictationDefaultsKey.customWords] = "Zed"
        rig.tutorial.tutorialPhase = .running(.finale)
        rig.press()
        #expect(rig.stream.knownTerms == ["Zed"])
    }

    @Test func theTranscriberGetsTheEffectiveLanguage() {
        let rig = Rig()
        rig.press()
        #expect(rig.stream.languageCode == "multi", "Auto-detect is on by default")

        let pinned = Rig()
        pinned.store.values[DictationDefaultsKey.autoDetect] = false
        pinned.store.values[DictationDefaultsKey.language] = "fr"
        pinned.press()
        #expect(pinned.stream.languageCode == "fr")
    }

    @Test func audioGoesToBothPaths() {
        let rig = Rig()
        rig.press()
        rig.microphone.emit(bytes: 100)
        rig.microphone.emit(bytes: 200)
        #expect(rig.stream.frames.map(\.pcm16.count) == [100, 200])
        // The batch copy shows when the stream fails.
        rig.stream.fail()
        rig.microphone.emit(bytes: 16_000)
        rig.clock.advance(by: 1)
        rig.release()
        rig.clock.advance(by: 0.15)
        #expect(rig.batch.requests[0].wav.count == 44 + 100 + 200 + 16_000)
    }

    @Test func audioStopsReachingATranscriberAfterItFails() {
        let rig = Rig()
        rig.press()
        let stream = rig.stream
        stream.fail()
        rig.microphone.emit(bytes: 100)
        #expect(stream.frames.isEmpty)
    }

    @Test func aSecondPressDuringTranscribingDoesNotStartAgain() {
        let rig = Rig()
        rig.dictateAndRelease()
        #expect(rig.controller.isSessionActive)
        #expect(rig.controller.engagement == .idle)
        rig.press()
        #expect(rig.microphone.startCount == 1)
        #expect(rig.factory.made.count == 1)
        #expect(rig.controller.engagement == .idle, "The gate does nothing, and only a session that became active changes engagement")
    }

    @Test func anInsertionFromTheLastSessionStopsBeingWatchedWhenANewOneStarts() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.stream.deliver("hello")
        #expect(rig.learner.isWatching)
        rig.press()
        #expect(!rig.learner.isWatching)
    }
}

/// "Transition sink", "Hands-free toggle", tutorial gating through the controller.
@Suite @MainActor struct ControllerGateTests {
    @Test func theRevealShowsTheBubbleOnceAndSwallowsThePress() {
        let rig = Rig()
        rig.tutorial.isOnboardingRevealInProgress = true
        rig.press()
        rig.clock.advance(by: 1)
        rig.press()
        #expect(rig.tutorial.bubbles == ["one sec, the shortcut is yours as soon as i finish!"])
        #expect(!rig.controller.isSessionActive)
        #expect(rig.allLogs.filter { $0.hasPrefix("press held back by the tutorial gate") }.count == 2)
        rig.clock.advance(by: 5)
        rig.press()
        #expect(rig.tutorial.bubbles.count == 2)
    }

    @Test func aTutorialStepRefusesWithNoBubble() {
        let rig = Rig()
        rig.tutorial.tutorialPhase = .running(.voiceHello)
        rig.press()
        #expect(!rig.controller.isSessionActive)
        #expect(rig.tutorial.bubbles.isEmpty)
        #expect(rig.allLogs.contains { $0.hasPrefix("press held back by the tutorial gate") })
    }

    @Test func thePresentedInviteIsBypassedByDictating() {
        let rig = Rig()
        rig.tutorial.tutorialPhase = .invitePresented
        rig.press()
        #expect(rig.tutorial.invitesEnded == 1)
        #expect(rig.controller.isSessionActive)
    }

    @Test func aReleaseDoesNotPassTheGate() {
        let rig = Rig()
        rig.press()
        rig.clock.advance(by: 1)
        rig.tutorial.tutorialPhase = .running(.voiceHello)
        rig.tutorial.isOnboardingRevealInProgress = true
        rig.release()
        #expect(rig.controller.engagement == .idle)
        #expect(rig.lastLabel == "Transcribing")
    }

    @Test func theNoneTransitionIsIgnored() {
        let rig = Rig()
        rig.controller.handleShortcutTransition(.none)
        #expect(!rig.controller.isSessionActive)
    }

    @Test func theToggleIsIgnoredWhileTheTutorialIsActive() {
        let rig = Rig()
        rig.tutorial.tutorialPhase = .running(.dictation)
        rig.controller.handleHandsFreeToggle()
        #expect(!rig.controller.isSessionActive)
    }

    @Test(arguments: [DictationTutorialStep.finale, .helpiiInterview])
    func theToggleWorksAtStepsThatDoNotCountAsActive(step: DictationTutorialStep) {
        let rig = Rig()
        rig.tutorial.tutorialPhase = .running(step)
        rig.controller.handleHandsFreeToggle()
        #expect(rig.controller.isSessionActive)
    }

    @Test func theToggleFromIdleLocksWithTheLabelAndNoLockChime() {
        let rig = Rig()
        rig.controller.handleHandsFreeToggle()
        #expect(rig.controller.engagement == .handsFreeLocked)
        #expect(rig.lastLabel == "Dictating (hands-free)")
        #expect(rig.labels.last?.isRecording == true)
        #expect(rig.chimes.played == [.sessionStartCue])
    }

    @Test func theToggleThatDoesNotStartLeavesEngagementIdle() {
        let rig = Rig()
        rig.permissions.isAccessibilityTrusted = false
        rig.controller.handleHandsFreeToggle()
        #expect(rig.controller.engagement == .idle)
    }

    @Test func theToggleWhileHoldingLocksWithTheLockChime() {
        let rig = Rig()
        rig.press()
        rig.controller.handleHandsFreeToggle()
        #expect(rig.controller.engagement == .handsFreeLocked)
        #expect(rig.chimes.played == [.sessionStartCue, .handsFreeLocked])
        #expect(rig.lastLabel == "Dictating (hands-free)")
    }

    @Test func theToggleWhileLockedFinishes() {
        let rig = Rig()
        rig.controller.handleHandsFreeToggle()
        rig.controller.handleHandsFreeToggle()
        #expect(rig.controller.engagement == .idle)
        #expect(rig.lastLabel == "Transcribing")
    }
}
