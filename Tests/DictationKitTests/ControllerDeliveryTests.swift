import Foundation
import Testing
@testable import DictationKit

/// "Delivery", "Clipboard", "Warm connection".
@Suite @MainActor struct ControllerDeliveryTests {
    @Test func insertingPlaysTheChimeClearsTheLabelAndStartsTheLearner() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.stream.deliver("hello")
        #expect(rig.chimes.played.last == .delivered)
        #expect(rig.lastLabel == nil)
        #expect(rig.learner.isWatching)
        #expect(rig.reports[0].outcome == .inserted)
        #expect(rig.reports[0].failureReason == nil)
        #expect(rig.reports[0].targetAppName == "Notes")
        #expect(rig.pasteboard.writes.first?.text == "hello ")
    }

    @Test func deliveryRecordsTheCompletionTimeAndArchives() {
        let rig = Rig()
        rig.dictateAndRelease()
        let deliveredAt = rig.clock.now
        rig.stream.deliver("hello")
        #expect(rig.store.values[DictationDefaultsKey.lastCompletedAt] as? Date == deliveredAt)
        #expect(rig.archive.lines == [FakeArchive.Line(text: "hello", app: "Notes", at: deliveredAt)])
    }

    @Test func aHandsFreeSessionReportsIt() {
        let rig = Rig()
        rig.controller.handleHandsFreeToggle()
        rig.controller.handleHandsFreeToggle()
        rig.clock.advance(by: 0.15)
        rig.stream.deliver("hello")
        #expect(rig.reports[0].usedHandsFree)
    }

    @Test func aFocusLossFallsBackToTheClipboardWithTheReason() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.field.bools[DictationAXAttribute.focused] = false
        rig.accessibility.focus(nil)
        rig.stream.deliver("hello")
        #expect(rig.reports[0].outcome == .copiedToClipboard)
        #expect(rig.reports[0].failureReason == "focus_lost")
        #expect(rig.pasteboard.plainCopies == ["hello"])
        #expect(rig.clipboardNotices == [.copied])
        #expect(rig.lastLabel == nil)
        #expect(!rig.chimes.played.contains(.delivered))
        #expect(!rig.learner.isWatching)
    }

    @Test func accessibilityLostBeforeDeliveryAsksForItAndCopies() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.accessibility.isProcessTrusted = false
        rig.stream.deliver("hello")
        #expect(rig.errors == ["Turn on Accessibility for HeyHelpii so it can type your dictation."])
        #expect(rig.pasteboard.plainCopies == ["hello"])
        #expect(rig.reports[0].failureReason == "ax_permission")
    }

    @Test func aSecureFieldIsNeverPastedInto() {
        let rig = Rig()
        rig.field.strings[DictationAXAttribute.role] = DictationAXRole.textField
        rig.field.strings[DictationAXAttribute.subrole] = DictationAXRole.secureTextField
        rig.dictateAndRelease()
        rig.stream.deliver("hunter2")
        #expect(rig.pasteboard.writes.isEmpty)
        #expect(rig.keyEvents.events.isEmpty)
        #expect(rig.reports[0].outcome == .copiedToClipboard)
        #expect(rig.reports[0].failureReason == "secure_field")
    }

    @Test func noFieldAndNoBlindPasteMeansTheClipboard() {
        let rig = Rig(focusField: false)
        rig.dictateAndRelease()
        rig.stream.deliver("hello")
        #expect(rig.reports[0].outcome == .copiedToClipboard)
        #expect(rig.reports[0].failureReason == "no_focus_target")
        #expect(rig.pasteboard.plainCopies == ["hello"])
    }

    @Test func aFailedBlindPasteFallsBackToTheClipboard() {
        let rig = Rig(focusField: false)
        rig.workspace.add(300, bundle: "com.openai.chat", name: "ChatGPT", frontmost: true)
        rig.keyEvents.secureInputAnswers = [true]
        rig.dictateAndRelease()
        rig.stream.deliver("hello")
        #expect(rig.reports[0].outcome == .copiedToClipboard)
        #expect(rig.reports[0].failureReason == "no_focus_target")
    }

    @Test func aBlindPasteSucceedsAndClearsTheLabel() {
        let rig = Rig(focusField: false)
        rig.workspace.add(300, bundle: "com.openai.chat", name: "ChatGPT", frontmost: true)
        rig.dictateAndRelease()
        rig.stream.deliver("hello")
        #expect(rig.reports[0].outcome == .blindPasted)
        #expect(rig.allLogs.contains("blind-paste fallback into ChatGPT"))
        #expect(rig.chimes.played.last == .delivered)
        #expect(rig.lastLabel == nil)
        #expect(rig.pasteboard.plainCopies.isEmpty)
    }

    @Test func aLateRecaptureAdoptsAFieldInTheSameApp() {
        let rig = Rig(focusField: false)
        rig.dictateAndRelease()
        rig.accessibility.focus(rig.field)
        rig.stream.deliver("hello")
        #expect(rig.allLogs.contains("focus capture at key-down missed; the late re-capture found the field"))
        #expect(rig.reports[0].outcome == .inserted)
        #expect(rig.reports[0].usedLateRecapture)
    }

    @Test func aLateRecaptureInAnotherAppKeepsTheClipboard() {
        let rig = Rig(focusField: false)
        rig.dictateAndRelease()
        let other = FakeElement(pid: 999, role: DictationAXRole.textArea)
        other.bools[DictationAXAttribute.focused] = true
        rig.accessibility.focus(other)
        rig.stream.deliver("hello")
        #expect(rig.allLogs.contains("late re-capture landed in another app's field; staying with the clipboard"))
        #expect(rig.reports[0].outcome == .copiedToClipboard)
        #expect(rig.reports[0].failureReason == "no_focus_target")
        #expect(!rig.reports[0].usedLateRecapture)
        #expect(rig.pasteboard.writes.isEmpty)
    }

    @Test func aLateRecaptureWithNoKeyDownAppIsAdopted() {
        let rig = Rig(focusField: false)
        rig.workspace.frontmostPID = nil
        rig.dictateAndRelease()
        rig.accessibility.focus(rig.field)
        rig.stream.deliver("hello")
        #expect(rig.reports[0].usedLateRecapture)
    }

    @Test func aFieldWithCapturedContextGetsNoLateRecapture() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.accessibility.focus(nil)
        rig.stream.deliver("hello")
        #expect(!rig.reports[0].usedLateRecapture)
    }

    @Test func aTutorialBoxTakesTheTextInsteadOfInserting() {
        let rig = Rig()
        rig.tutorial.tutorialPhase = .running(.dictation)
        var box: [String] = []
        rig.tutorialAccepts = {
            box.append($0)
            return true
        }
        rig.dictateAndRelease()
        rig.stream.deliver("Hey Claude")
        #expect(box == ["Hey Claude"])
        #expect(rig.chimes.played.last == .delivered)
        #expect(rig.lastLabel == nil)
        #expect(rig.pasteboard.writes.isEmpty)
        #expect(rig.reports[0].outcome == .inserted)
        #expect(rig.archive.lines.count == 1, "Archiving happens before the tutorial check")
    }

    @Test func aTutorialTranscriptWithNoBoxIsDropped() {
        let rig = Rig()
        rig.tutorial.tutorialPhase = .running(.dictation)
        rig.dictateAndRelease()
        rig.tutorial.tutorialPhase = .running(.finale)
        rig.stream.deliver("gone")
        #expect(rig.allLogs.contains("discarding a tutorial-step transcript that arrived after navigating away"))
        #expect(rig.lastLabel == nil)
        #expect(rig.pasteboard.writes.isEmpty)
        #expect(rig.pasteboard.plainCopies.isEmpty)
        #expect(rig.reports.isEmpty)
    }

    @Test func aDeclinedTutorialCallbackOutsideTheStepInsertsNormally() {
        let rig = Rig()
        rig.tutorialAccepts = { _ in false }
        rig.dictateAndRelease()
        rig.stream.deliver("hello")
        #expect(rig.reports[0].outcome == .inserted)
    }

    @Test func thePasteRestoresTheClipboardOnTheInsertionTimer() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.stream.deliver("hello")
        #expect(rig.pasteboard.restores.isEmpty)
        rig.field.value = "hello "
        rig.clock.advance(by: 0.15)
        #expect(rig.pasteboard.restores.count == 1, "Landed, so restored at once")
    }

    @Test func transcriptTextNeverReachesTheLog() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.stream.deliver("my secret sentence")
        rig.clock.advance(by: 3)
        #expect(!rig.allLogs.contains { $0.contains("secret") })
    }

    @Test func theLearnedWordIsAddedAndAnnounced() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.stream.deliver("ask zedd about it")
        rig.field.value = "ask zedd about it "
        rig.clock.advance(by: 0.7)
        rig.field.value = "ask Zed about it "
        rig.clock.advance(by: 2.5)
        #expect(rig.learnedWords == ["Zed"])
        #expect(DictationVocabulary(store: rig.store).words.contains("Zed"))
    }

    @Test func aWordAlreadyKnownIsNotAnnouncedAgain() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.stream.deliver("ask clod about it")
        rig.field.value = "ask clod about it "
        rig.clock.advance(by: 0.7)
        rig.field.value = "ask Claude about it "
        rig.clock.advance(by: 2.5)
        #expect(rig.learnedWords.isEmpty)
    }

    @Test func aDeliveryArmsAWarmTranscriberThatExpiresAfter120Seconds() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.stream.deliver("hello")
        #expect(rig.factory.made.count == 2)
        let warm = rig.factory.last
        #expect(warm.prewarmCount == 1)
        #expect(warm.knownTerms == ["HeyHelpii", "Claude"], "Custom words only")
        rig.clock.advance(by: 119.9)
        #expect(warm.shutdownCount == 0)
        rig.clock.advance(by: 0.2)
        #expect(warm.shutdownCount == 1)
    }

    @Test func theNextSessionAdoptsAMatchingWarmTranscriber() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.stream.deliver("hello")
        let warm = rig.factory.last
        rig.field.value = "parseJSON"
        rig.press()
        #expect(warm.attachCount == 1)
        #expect(warm.startCount == 0)
        #expect(rig.factory.made.count == 2, "No new transcriber")
        rig.clock.advance(by: 200)
        #expect(warm.shutdownCount == 0, "The expiry was cancelled")

        // An adopted stream only knows the custom words, so the batch copy carries the context terms.
        rig.microphone.emit(bytes: 16_000)
        warm.fail()
        rig.release()
        rig.clock.advance(by: 0.15)
        #expect(rig.batch.requests[0].context.knownTerms == ["HeyHelpii", "Claude", "parseJSON"])
    }

    // Steps 9, 10: cleanup carries the batch client's context.
    @Test func cleanupOnAnAdoptedStreamKeepsTheFieldsContextTerms() {
        let cleaner = FakeCleaner()
        let rig = Rig(cleaner: cleaner)
        rig.dictateAndRelease()
        rig.stream.deliver("first")
        cleaner.complete(.success("First."))
        let warm = rig.factory.last
        rig.field.value = "parseJSON"
        rig.dictateAndRelease()
        warm.deliver("second", usedWarm: true)
        #expect(cleaner.requests[1].context.knownTerms == ["HeyHelpii", "Claude", "parseJSON"])
    }

    @Test func aWarmResultReportsTheWarmConnection() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.stream.deliver("first")
        let warm = rig.factory.last
        rig.dictateAndRelease()
        warm.deliver("second", usedWarm: true)
        #expect(rig.reports[1].usedWarmConnection)
    }

    @Test func aLanguageChangeRetiresTheWarmTranscriber() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.stream.deliver("hello")
        let warm = rig.factory.last
        rig.store.values[DictationDefaultsKey.autoDetect] = false
        rig.store.values[DictationDefaultsKey.language] = "fr"
        rig.press()
        #expect(warm.attachCount == 0)
        #expect(warm.shutdownCount == 1)
        #expect(rig.factory.last !== warm)
        #expect(rig.stream.startCount == 1)
        #expect(rig.stream.languageCode == "fr")
    }

    @Test func aVocabularyChangeRetiresTheWarmTranscriber() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.stream.deliver("hello")
        let warm = rig.factory.last
        DictationVocabulary(store: rig.store).add("Zed")
        rig.press()
        #expect(warm.attachCount == 0)
        #expect(warm.shutdownCount == 1)
    }

    @Test func aFailedAttachFallsBackToAFreshTranscriber() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.stream.deliver("hello")
        let warm = rig.factory.last
        warm.attachSucceeds = false
        rig.press()
        #expect(warm.shutdownCount == 1)
        #expect(rig.stream !== warm)
        #expect(rig.stream.startCount == 1)
    }

    @Test func aBatchDeliveryDoesNotArmAWarmTranscriber() {
        let rig = Rig()
        rig.press()
        rig.microphone.emit(bytes: 16_000)
        rig.stream.fail()
        rig.clock.advance(by: 1)
        rig.release()
        rig.clock.advance(by: 0.15)
        rig.batch.complete(.success("hello"))
        #expect(rig.factory.made.count == 1)
    }

    @Test func aNewLearnedWordRewarmsAnExistingWarmTranscriber() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.stream.deliver("ask zedd about it")
        let warm = rig.factory.last
        rig.field.value = "ask zedd about it "
        rig.clock.advance(by: 0.7)
        rig.field.value = "ask Zed about it "
        rig.clock.advance(by: 2.5)
        #expect(warm.shutdownCount == 1)
        #expect(rig.factory.last !== warm)
        #expect(rig.factory.last.knownTerms.contains("Zed"))
        #expect(rig.factory.last.prewarmCount == 1)
    }

    @Test func shutdownReleasesTheWarmTranscriber() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.stream.deliver("hello")
        let warm = rig.factory.last
        rig.controller.shutdown()
        #expect(warm.shutdownCount == 1)
        rig.clock.advance(by: 200)
        #expect(warm.shutdownCount == 1)
    }
}
