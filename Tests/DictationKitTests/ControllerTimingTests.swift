import Foundation
import Testing
@testable import DictationKit

/// Press timing as the user would feel it, with a real controller and virtual time.
@Suite @MainActor struct ControllerTimingTests {
    @Test func aLongHoldStopsTheMicrophoneOnly0Point15SecondsAfterRelease() {
        let rig = Rig()
        rig.press()
        rig.clock.advance(by: 1)
        rig.release()
        #expect(rig.chimes.played == [.sessionStartCue, .transcribing])
        #expect(rig.lastLabel == "Transcribing")
        #expect(rig.labels.last?.isRecording == false)
        rig.clock.advance(by: 0.14)
        #expect(rig.microphone.isRunning)
        #expect(rig.stream.finishCount == 0)
        rig.clock.advance(by: 0.02)
        #expect(!rig.microphone.isRunning)
        #expect(rig.stream.finishCount == 1)
    }

    @Test func aQuickTapKeepsRecordingFor0Point4SecondsThenFinishes() {
        let rig = Rig()
        rig.press()
        rig.clock.advance(by: 0.1)
        rig.release()
        #expect(rig.chimes.played == [.sessionStartCue], "Not finished yet")
        rig.clock.advance(by: 0.39)
        #expect(rig.microphone.isRunning)
        #expect(rig.lastLabel == "Dictating")
        rig.clock.advance(by: 0.02)
        #expect(rig.chimes.played == [.sessionStartCue, .transcribing])
        #expect(rig.controller.engagement == .idle)
        rig.clock.advance(by: 0.15)
        #expect(!rig.microphone.isRunning)
    }

    @Test func aSecondPressInsideTheWindowLocksHandsFree() {
        let rig = Rig()
        rig.press()
        rig.clock.advance(by: 0.1)
        rig.release()
        rig.clock.advance(by: 0.2)
        rig.press()
        #expect(rig.controller.engagement == .handsFreeLocked)
        #expect(rig.lastLabel == "Dictating (hands-free)")
        #expect(rig.labels.last?.isRecording == true)
        #expect(rig.chimes.played == [.sessionStartCue, .handsFreeLocked])
        // The cancelled quick-tap finish never fires, and neither does a release.
        rig.release()
        rig.clock.advance(by: 5)
        #expect(rig.microphone.isRunning)
        #expect(rig.controller.isSessionActive)
    }

    @Test func aThirdPressStopsAndItsReleaseIsIgnored() {
        let rig = Rig()
        rig.press()
        rig.clock.advance(by: 0.1)
        rig.release()
        rig.clock.advance(by: 0.2)
        rig.press()
        rig.release()
        rig.clock.advance(by: 3)
        rig.press()
        #expect(rig.controller.engagement == .idle)
        #expect(rig.lastLabel == "Transcribing")
        rig.release()
        rig.clock.advance(by: 0.15)
        #expect(rig.stream.finishCount == 1)
    }

    @Test func aKeyBounceDoesNotEndTheHold() {
        let rig = Rig()
        rig.press()
        rig.clock.advance(by: 0.05)
        rig.release()
        rig.clock.advance(by: 0.03)
        rig.press()
        #expect(rig.allLogs.contains("ignored a key bounce; the hold continues"))
        #expect(rig.controller.engagement == .holding)
        rig.clock.advance(by: 1)
        #expect(rig.lastLabel == "Dictating", "The deferred release was cancelled")
        rig.release()
        #expect(rig.lastLabel == "Transcribing")
    }

    @Test func aReleaseUnderTheBounceThresholdIsRunAgain0Point08SecondsLater() {
        let rig = Rig()
        rig.press()
        rig.clock.advance(by: 0.05)
        rig.release()
        #expect(rig.clock.pendingDelays.contains { abs($0 - 0.08) < 1e-9 })
        rig.clock.advance(by: 0.09)
        // 0.14 s held: past the bounce, under the window, so the quick-tap wait starts now.
        #expect(rig.clock.pendingDelays.contains { abs($0 - 0.39) < 1e-6 })
        rig.clock.advance(by: 0.41)
        #expect(rig.lastLabel == "Transcribing")
    }

    @Test func aDedicatedShortcutEndsAQuickHoldAtOnce() {
        let rig = Rig()
        rig.controller.isDedicatedHandsFreeShortcutConfigured = true
        rig.press()
        rig.clock.advance(by: 0.1)
        rig.release()
        #expect(rig.lastLabel == "Transcribing")
        #expect(rig.controller.engagement == .idle)
    }

    @Test func theOnboardingTutorialEndsAQuickHoldAtOnce() {
        let rig = Rig()
        rig.tutorial.tutorialPhase = .running(.dictation)
        rig.press()
        rig.clock.advance(by: 0.1)
        rig.release()
        #expect(rig.lastLabel == "Transcribing")
    }

    @Test func escapeCancelsAnActiveSession() {
        let rig = Rig()
        rig.press()
        let stream = rig.stream
        #expect(rig.controller.cancel() == true)
        #expect(rig.chimes.played == [.sessionStartCue, .cancelled])
        #expect(!rig.controller.isSessionActive)
        #expect(!rig.microphone.isRunning)
        #expect(stream.shutdownCount == 1)
        #expect(rig.lastLabel == nil)
        #expect(rig.controller.engagement == .idle)
    }

    @Test func escapeDoesNothingWithNoSession() {
        let rig = Rig()
        #expect(rig.controller.cancel() == false)
        #expect(rig.chimes.played.isEmpty)
    }

    @Test func escapeDropsAResultThatArrivesLate() {
        let rig = Rig()
        rig.dictateAndRelease()
        let stream = rig.stream
        rig.controller.cancel()
        stream.deliver("too late")
        #expect(rig.reports.isEmpty)
        #expect(rig.archive.lines.isEmpty)
        #expect(rig.pasteboard.writes.isEmpty)
    }

    @Test func escapeCancelsTheTailAndPendingTimers() {
        let rig = Rig()
        rig.press()
        rig.clock.advance(by: 0.1)
        rig.release()
        rig.controller.cancel()
        rig.clock.advance(by: 1)
        #expect(rig.chimes.played == [.sessionStartCue, .cancelled], "No quick-tap finish runs")
        #expect(rig.stream.finishCount == 0)
    }

    @Test func escapeCancelsARunningBatch() {
        let rig = Rig()
        rig.press()
        rig.microphone.emit(bytes: 16_000)
        rig.stream.fail()
        rig.clock.advance(by: 1)
        rig.release()
        rig.clock.advance(by: 0.15)
        rig.controller.cancel()
        #expect(rig.batch.works[0].isCancelled)
    }

    @Test func afterEscapeANewPressStartsCleanly() {
        let rig = Rig()
        rig.controller.handleHandsFreeToggle()
        rig.controller.cancel()
        rig.press()
        #expect(rig.controller.isSessionActive)
        #expect(rig.controller.engagement == .holding)
        #expect(rig.microphone.startCount == 2)
    }

    @Test func shutdownEndsASessionWithNoChime() {
        let rig = Rig()
        rig.press()
        rig.controller.shutdown()
        #expect(!rig.controller.isSessionActive)
        #expect(rig.chimes.played == [.sessionStartCue])
    }
}

/// "Streamed result", "Stream error", "Batch", "Failure".
@Suite @MainActor struct ControllerPipelineTests {
    @Test func aStreamedResultIsDelivered() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.clock.advance(by: 0.2)
        rig.stream.deliver("  hello world  ")
        let report = rig.reports[0]
        #expect(report.text == "hello world")
        #expect(report.wordCount == 2)
        #expect(report.characterCount == 11)
        #expect(report.outcome == .inserted)
        #expect(report.provider == "fake_stream")
        #expect(!report.usedBatchFallback)
        // Measured from the release, past the 0.15 s tail.
        #expect((349...350).contains(report.transcriptWaitMilliseconds ?? 0))
    }

    @Test func anEmptyStreamedResultEndsWithNoDelivery() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.stream.deliver("   ")
        #expect(rig.lastLabel == nil)
        #expect(!rig.controller.isSessionActive)
        #expect(rig.reports.isEmpty)
        #expect(rig.archive.lines.isEmpty)
        #expect(rig.pasteboard.writes.isEmpty)
        #expect(rig.store.values[DictationDefaultsKey.lastCompletedAt] == nil)
    }

    @Test func aStreamErrorKeepsRecordingAndFallsBackToBatch() {
        let rig = Rig()
        rig.press()
        rig.stream.partialTranscript = "hello"
        rig.microphone.emit(bytes: 16_000)
        rig.stream.fail()
        #expect(rig.allLogs.contains("streaming failed; falling back to batch"))
        #expect(rig.microphone.isRunning)
        #expect(rig.batch.requests.isEmpty, "Waits for the release")
        rig.clock.advance(by: 1)
        rig.release()
        rig.clock.advance(by: 0.15)
        #expect(rig.batch.requests.count == 1)
        rig.batch.complete(.success("hello world"))
        #expect(rig.reports[0].text == "hello world")
        #expect(rig.reports[0].provider == "batch")
        #expect(rig.reports[0].usedBatchFallback)
    }

    @Test func aStreamErrorAfterTheTailRunsTheBatchRightAway() {
        let rig = Rig()
        rig.press()
        rig.microphone.emit(bytes: 16_000)
        rig.clock.advance(by: 1)
        rig.release()
        rig.clock.advance(by: 0.15)
        #expect(rig.stream.finishCount == 1)
        #expect(rig.batch.requests.isEmpty)
        rig.stream.fail()
        #expect(rig.batch.requests.count == 1)
    }

    @Test func aStreamErrorBeforeTheTailDoesNotRunTheBatchEarly() {
        let rig = Rig()
        rig.press()
        rig.microphone.emit(bytes: 16_000)
        rig.clock.advance(by: 1)
        rig.release()
        rig.clock.advance(by: 0.1)
        rig.stream.fail()
        #expect(rig.batch.requests.isEmpty)
        rig.clock.advance(by: 0.06)
        #expect(rig.batch.requests.count == 1)
    }

    @Test func aShortFallbackIsEmptyAndRunsNoRecognizer() {
        let rig = Rig()
        rig.press()
        rig.microphone.emit(bytes: 7_998)
        rig.stream.fail()
        rig.clock.advance(by: 1)
        rig.release()
        rig.clock.advance(by: 0.15)
        #expect(rig.batch.requests.isEmpty)
        #expect(rig.lastLabel == nil)
        #expect(!rig.controller.isSessionActive)
    }

    @Test func aFallbackOfExactly0Point25SecondsRuns() {
        let rig = Rig()
        rig.press()
        rig.microphone.emit(bytes: 8_000)
        rig.stream.fail()
        rig.clock.advance(by: 1)
        rig.release()
        rig.clock.advance(by: 0.15)
        #expect(rig.batch.requests.count == 1)
        #expect(rig.batch.requests[0].audioSeconds == 0.25)
    }

    @Test func aBatchFailureSalvagesTheStreamsPartial() {
        let rig = Rig()
        rig.press()
        rig.stream.partialTranscript = "  saved words  "
        rig.microphone.emit(bytes: 16_000)
        rig.stream.fail()
        rig.clock.advance(by: 1)
        rig.release()
        rig.clock.advance(by: 0.15)
        rig.batch.complete(.failure(FakeError(message: "no recognizer")))
        #expect(rig.archive.lines.map(\.text) == ["saved words"])
        #expect(rig.archive.lines[0].app == "Notes")
        #expect(rig.pasteboard.plainCopies == ["saved words"])
        #expect(rig.clipboardNotices == [.copied])
        #expect(rig.errors == ["no recognizer"])
        #expect(rig.lastLabel == nil)
        #expect(!rig.controller.isSessionActive)
    }

    @Test func aFailureWithNoPartialShowsTheLabel() {
        let rig = Rig()
        rig.press()
        rig.microphone.emit(bytes: 16_000)
        rig.stream.fail()
        rig.clock.advance(by: 1)
        rig.release()
        rig.clock.advance(by: 0.15)
        rig.batch.complete(.failure(FakeError(message: "no recognizer")))
        #expect(rig.lastLabel == "no recognizer")
        #expect(rig.archive.lines.isEmpty)
        #expect(rig.pasteboard.plainCopies.isEmpty)
    }

    @Test func aMicrophoneFailureSalvagesTheLivePartial() {
        let rig = Rig()
        rig.press()
        rig.stream.partialTranscript = "half a sentence"
        rig.microphone.fail()
        #expect(!rig.controller.isSessionActive)
        #expect(rig.pasteboard.plainCopies == ["half a sentence"])
        #expect(rig.errors == ["mic failed"])
        #expect(rig.archive.lines.map(\.text) == ["half a sentence"])
    }

    @Test func aMicrophoneFailureAfterTheSessionEndedIsIgnored() {
        let rig = Rig()
        rig.dictateAndRelease()
        rig.stream.deliver("done")
        let count = rig.errors.count
        rig.microphone.fail()
        #expect(rig.errors.count == count)
    }

    @Test func aFailureEndsWithNoWarmTranscriber() {
        let rig = Rig()
        rig.press()
        rig.microphone.fail()
        #expect(rig.factory.made.count == 1)
    }

    @Test func theBatchRequestOmitsMultiAndCarriesAPinnedLanguage() {
        let auto = Rig()
        auto.press()
        auto.microphone.emit(bytes: 16_000)
        auto.stream.fail()
        auto.clock.advance(by: 1)
        auto.release()
        auto.clock.advance(by: 0.15)
        #expect(auto.batch.requests[0].languageCode == nil)

        let pinned = Rig()
        pinned.store.values[DictationDefaultsKey.autoDetect] = false
        pinned.store.values[DictationDefaultsKey.language] = "de"
        pinned.press()
        pinned.microphone.emit(bytes: 16_000)
        pinned.stream.fail()
        pinned.clock.advance(by: 1)
        pinned.release()
        pinned.clock.advance(by: 0.15)
        #expect(pinned.batch.requests[0].languageCode == "de")
    }

    @Test func theClientContextDescribesTheCapture() {
        let rig = Rig()
        rig.field.value = "before after"
        rig.field.strings[DictationAXAttribute.role] = DictationAXRole.textField
        rig.field.ranges[DictationAXAttribute.selectedTextRange] = NSRange(location: 6, length: 1)
        rig.press()
        rig.microphone.emit(bytes: 16_000)
        rig.stream.fail()
        rig.clock.advance(by: 1)
        rig.release()
        rig.clock.advance(by: 0.15)
        let context = rig.batch.requests[0].context
        #expect(context.appName == "Notes")
        #expect(context.beforeText == "before")
        #expect(context.selectedText == " ")
        #expect(context.afterText == "after")
        #expect(context.singleLine)
    }

    @Test func withNoCaptureTheClientContextIsTheFrontmostAppAndEmptyText() {
        let rig = Rig(focusField: false)
        rig.press()
        rig.microphone.emit(bytes: 16_000)
        rig.stream.fail()
        rig.clock.advance(by: 1)
        rig.release()
        rig.clock.advance(by: 0.15)
        let context = rig.batch.requests[0].context
        #expect(context.appName == "Notes")
        #expect(context.beforeText.isEmpty)
        #expect(!context.singleLine)
    }

    @Test func cleanupRunsOnTheTrimmedTextAndCancelsTheBatchFirst() {
        let cleaner = FakeCleaner()
        let rig = Rig(cleaner: cleaner)
        rig.dictateAndRelease()
        rig.clock.advance(by: 0.05)
        rig.stream.deliver("  um hello  ", seconds: 3)
        let request = cleaner.requests[0]
        #expect(request.transcript == "um hello")
        #expect(request.audioSeconds == 3)
        #expect(request.isFastCleanup)
        #expect((199...200).contains(request.sttMilliseconds))
        #expect(request.sttProvider == "fake_stream")
        #expect(rig.reports.isEmpty, "Delivery waits for cleanup")
        rig.clock.advance(by: 0.25)
        cleaner.complete(.success("Hello."))
        #expect(rig.reports[0].text == "Hello.")
        #expect((249...250).contains(rig.reports[0].cleanupMilliseconds ?? 0))
    }

    @Test func aCleanupFailureDeliversTheRawTranscript() {
        let cleaner = FakeCleaner()
        let rig = Rig(cleaner: cleaner)
        rig.dictateAndRelease()
        rig.stream.deliver("raw words")
        cleaner.complete(.failure(FakeError()))
        #expect(rig.allLogs.contains("cleanup failed; inserting the raw streamed transcript"))
        #expect(rig.reports[0].text == "raw words")
    }

    @Test func anEmptyResultSkipsCleanup() {
        let cleaner = FakeCleaner()
        let rig = Rig(cleaner: cleaner)
        rig.dictateAndRelease()
        rig.stream.deliver(" ")
        #expect(cleaner.requests.isEmpty)
    }

    @Test func cleanupFinishingAfterEscapeDeliversNothing() {
        let cleaner = FakeCleaner()
        let rig = Rig(cleaner: cleaner)
        rig.dictateAndRelease()
        rig.stream.deliver("words")
        rig.controller.cancel()
        cleaner.complete(.success("Words."))
        #expect(rig.reports.isEmpty)
    }
}
