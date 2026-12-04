import AVFoundation
import Foundation
import Testing

@testable import VoiceKit

@Suite("Playback ledger")
struct PlaybackLedgerTests {
    @Test func countsAndSerials() {
        var ledger = PlaybackLedger<Int>()
        let a = ledger.schedule(frames: 100)
        _ = ledger.schedule(frames: 50)
        #expect(ledger.outstanding == 2)
        #expect(ledger.totalScheduled == 150)
        #expect(ledger.scheduledSerial == 2)
        #expect(ledger.complete(a) == [])
        #expect(ledger.outstanding == 1)
        #expect(ledger.totalPlayed == 100)
        #expect(ledger.playedSerial == 1)
    }

    @Test func tailWaitsForEverythingScheduledWhenAdded() {
        var ledger = PlaybackLedger<String>()
        let a = ledger.schedule(frames: 1)
        let b = ledger.schedule(frames: 1)
        #expect(ledger.addTail("tail") == nil)
        let c = ledger.schedule(frames: 1)
        #expect(ledger.complete(a) == [])
        #expect(ledger.complete(b) == ["tail"], "not waiting for what came later")
        #expect(ledger.complete(c) == [])
    }

    @Test func aTailWithNothingScheduledIsDueNow() {
        var ledger = PlaybackLedger<String>()
        #expect(ledger.addTail("now") == "now")
        let a = ledger.schedule(frames: 1)
        _ = ledger.complete(a)
        #expect(ledger.addTail("again") == "again")
    }

    @Test func drainCallsNowOrWaits() {
        var ledger = PlaybackLedger<String>()
        #expect(ledger.setDrain("now") == "now")
        let a = ledger.schedule(frames: 1)
        #expect(ledger.setDrain("later") == nil)
        #expect(ledger.complete(a) == ["later"])
        #expect(!ledger.hasDrain)
    }

    @Test func tailsRunBeforeTheDrain() {
        var ledger = PlaybackLedger<String>()
        let a = ledger.schedule(frames: 1)
        _ = ledger.addTail("tail")
        _ = ledger.setDrain("drain")
        #expect(ledger.complete(a) == ["tail", "drain"])
    }

    @Test func stopClearsAndIgnoresLateCompletions() {
        var ledger = PlaybackLedger<String>()
        let a = ledger.schedule(frames: 100)
        _ = ledger.addTail("tail")
        _ = ledger.setDrain("drain")
        ledger.stop()
        #expect(ledger.outstanding == 0)
        #expect(ledger.generation == 1)
        #expect(ledger.pendingTailCount == 0)
        #expect(!ledger.hasDrain)
        #expect(ledger.complete(a) == [], "generation check")
        #expect(ledger.totalPlayed == 0)
        #expect(ledger.totalScheduled == 100, "totals are monotonic")
        // After a stop, new buffers work and a tail is due once they play.
        let b = ledger.schedule(frames: 10)
        #expect(ledger.addTail("next") == nil)
        #expect(ledger.complete(b) == ["next"])
    }
}

@Suite("Playback engine logic")
@MainActor
struct VoicePlaybackEngineTests {
    private func make() -> (VoicePlaybackEngine, FakePlaybackBackend, ManualVoiceScheduler, TelemetryRecorder) {
        let backend = FakePlaybackBackend()
        let scheduler = ManualVoiceScheduler()
        let telemetry = TelemetryRecorder()
        let engine = VoicePlaybackEngine(backend: backend, scheduler: scheduler, telemetry: telemetry.telemetry, hop: inlineHop)
        return (engine, backend, scheduler, telemetry)
    }

    @Test func enqueueConvertsAndCounts() {
        let (engine, backend, _, _) = make()
        engine.enqueue(pcm16: Data(count: 4800))
        #expect(backend.scheduledFrames == [2400])
        #expect(engine.outstandingBufferCount == 1)
        #expect(engine.totalScheduledFrames == 2400)
        backend.playNext()
        #expect(engine.outstandingBufferCount == 0)
        #expect(engine.totalPlayedFrames == 2400)
    }

    /// Seen live: the notch said speaking for 109 s over audio that never played.
    @Test func aStalledLineIsReplayedOnANewEngineInOrder() {
        let (engine, backend, scheduler, telemetry) = make()
        var drained = false
        engine.enqueue(pcm16: Data(count: 4800))
        engine.enqueue(pcm16: Data(count: 2400))
        engine.setDrain { drained = true }
        let starts = backend.startCount
        scheduler.advance(2.0)
        #expect(backend.startCount == starts + 1)
        #expect(backend.scheduledFrames == [2400, 1200], "both buffers, oldest first")
        #expect(engine.outstandingBufferCount == 2, "the old completions don't count as played")
        #expect(telemetry.logs.contains { $0.contains("rebuilding the engine") })
        backend.playAll()
        #expect(drained)
        #expect(engine.totalPlayedFrames == 3600)
    }

    @Test func aPlayingLineIsLeftAlone() {
        let (engine, backend, scheduler, _) = make()
        for _ in 0..<8 { engine.enqueue(pcm16: Data(count: 4800)) }
        let starts = backend.startCount
        for _ in 0..<8 {
            scheduler.advance(0.5)
            backend.playNext()
        }
        #expect(backend.startCount == starts)
        #expect(engine.outstandingBufferCount == 0)
    }

    @Test func aLongBufferGetsItsOwnLengthBeforeItCountsAsStalled() {
        let (engine, backend, scheduler, _) = make()
        engine.enqueue(pcm16: Data(count: 480_000))  // 10 s in one buffer
        let starts = backend.startCount
        scheduler.advance(9)
        #expect(backend.startCount == starts)
    }

    @Test func anOutputThatNeverRecoversLetsTheLineEnd() {
        let (engine, backend, scheduler, telemetry) = make()
        var drained = false
        engine.enqueue(pcm16: Data(count: 4800))
        engine.setDrain { drained = true }
        scheduler.advance(10)
        #expect(drained)
        #expect(engine.outstandingBufferCount == 0)
        #expect(telemetry.logs.contains { $0.contains("dropping") })
        withExtendedLifetime(backend) {}
    }

    @Test func stoppingEndsTheWatch() {
        let (engine, backend, scheduler, _) = make()
        engine.enqueue(pcm16: Data(count: 4800))
        engine.stop()
        let starts = backend.startCount
        scheduler.advance(10)
        #expect(backend.startCount == starts)
    }

    @Test func prepareStartsOnce() {
        let (engine, backend, _, _) = make()
        engine.prepare()
        engine.prepare()
        #expect(backend.startCount == 1)
        #expect(engine.isEngineRunning)
    }

    @Test func aTailWithNothingQueuedFiresOnTheNextTask() {
        let (engine, _, scheduler, _) = make()
        var fired = false
        engine.addTail { fired = true }
        #expect(!fired)
        scheduler.runNextTasks()
        #expect(fired)
    }

    @Test func aTailBehindAudioFiresWhenItPlays() {
        let (engine, backend, scheduler, _) = make()
        engine.enqueue(pcm16: Data(count: 100))
        var fired = false
        engine.addTail { fired = true }
        scheduler.runNextTasks()
        #expect(!fired)
        backend.playNext()
        #expect(fired)
    }

    @Test func stopIgnoresLateCompletionsAndClears() {
        let (engine, backend, _, _) = make()
        engine.enqueue(pcm16: Data(count: 100))
        var drained = false
        engine.setDrain { drained = true }
        engine.stop()
        #expect(backend.stopCount == 1)
        #expect(engine.outstandingBufferCount == 0)
        #expect(engine.totalPlayedFrames == 0, "completions from the stopped node are ignored")
        #expect(!drained)
    }

    @Test func rate() {
        let (engine, backend, _, _) = make()
        engine.setPlaybackRate(3)
        #expect(engine.playbackRate == 2)
        engine.setPlaybackRate(1.005)
        engine.setPlaybackRate(0.1)
        #expect(backend.rates.map(\.rate) == [2, 1.005, 0.5])
        #expect(backend.rates.map(\.bypassed) == [false, true, false])
    }

    @Test func coldStartFailuresAreCountedAndCleared() {
        let (engine, backend, _, telemetry) = make()
        backend.startOutcomes = [.startFailed("no device"), .startFailed("no device"), .running]
        engine.prepare()
        #expect(engine.consecutiveColdStartFailureCount == 1)
        engine.prepare()
        #expect(engine.consecutiveColdStartFailureCount == 2)
        #expect(telemetry.logs.contains { $0.contains("cold_start") })
        engine.prepare()
        #expect(engine.consecutiveColdStartFailureCount == 0)
    }

    @Test func routeRecoveryWaitsThenRetriesAtTheContractsDelays() {
        let (engine, backend, scheduler, telemetry) = make()
        engine.prepare()
        #expect(backend.startCount == 1)
        backend.startOutcomes = [.startFailed("a"), .runningWithoutIOCycle, .running]
        backend.onConfigurationChange?()
        #expect(backend.startCount == 1, "no immediate attempt")
        scheduler.advance(0.49)
        #expect(backend.startCount == 1)
        scheduler.advance(0.01)
        #expect(backend.startCount == 2, "first retry at 0.5")
        scheduler.advance(0.99)
        #expect(backend.startCount == 2)
        scheduler.advance(0.01)
        #expect(backend.startCount == 3, "second at 0.5 + 1.0")
        scheduler.advance(2.0)
        #expect(backend.startCount == 4, "third at 1.5 + 2.0")
        #expect(telemetry.logs.contains("audio output engine came back on delayed retry #3 after route change"))
        #expect(telemetry.logs.contains { $0.contains("no IO cycle was ever rendered") })
    }

    @Test func routeRecoveryGivesUpAfterThree() {
        let (engine, backend, scheduler, _) = make()
        var failure: String?
        engine.onOutputEngineIrrecoverable = { failure = $0 }
        backend.startOutcomes = [.startFailed("a"), .startFailed("b"), .startFailed("c")]
        backend.onConfigurationChange?()
        scheduler.advance(0.5 + 1 + 2)
        #expect(backend.startCount == 3)
        #expect(failure == "audio output engine could not recover after the route change")
    }

    @Test func aNewRouteChangeRestartsTheLadder() {
        let (engine, backend, scheduler, _) = make()
        var failure: String?
        engine.onOutputEngineIrrecoverable = { failure = $0 }
        backend.startOutcomes = [.startFailed("a"), .startFailed("b"), .running]
        backend.onConfigurationChange?()
        scheduler.advance(0.5)
        backend.onConfigurationChange?()
        scheduler.advance(0.5)
        #expect(backend.startCount == 2)
        scheduler.advance(1)
        #expect(backend.startCount == 3)
        scheduler.advance(10)
        #expect(failure == nil)
    }
}

@Suite("Mouth: one line")
@MainActor
struct VoiceMouthTests {
    @Test func emptyTextDoesNothing() {
        let rig = MouthRig()
        rig.mouth.speakVerbatim("  \n ")
        #expect(rig.writer.requests.isEmpty)
        #expect(!rig.mouth.isResponseInFlight)
    }

    @Test func theServiceMakesTheSpeedForItsOwnVoices() {
        let rig = MouthRig()
        var rates: [Double] = []
        rig.mouth.applyPlaybackRate = { rates.append($0) }
        rig.mouth.serviceGeneratesSpeed = { $0 == "cedar" }
        rig.mouth.voiceIdentifier = "gemini:Kore"
        rig.mouth.setSpeechSpeed(1.5)
        #expect(rates.last == 1.5 && rig.mouth.localRate == 1.5)
        rig.mouth.speakVerbatim("Stretched.")
        #expect(rig.writer.requests.last?.serviceSpeed == 1)
        rig.mouth.interrupt()
        rig.mouth.voiceIdentifier = "cedar"
        #expect(rates.last == 1 && rig.mouth.localRate == 1)
        rig.mouth.speakVerbatim("Generated fast.")
        #expect(rig.writer.requests.last?.serviceSpeed == 1.5)
        #expect(rig.writer.requests.last?.speedMultiplier == 1.5)
        // A voice changed during a line takes its kind of speed once the line ends.
        rig.mouth.voiceIdentifier = "gemini:Puck"
        #expect(rates.last == 1)
        rig.writer.send(.audio(Data(count: 4800)))
        rig.writer.send(.finished)
        rig.backend.playAll()
        #expect(rig.mouth.completedResponseCount >= 1)
        #expect(rates.last == 1.5)
    }

    @Test func everyLineCarriesThePickedLanguages() {
        let rig = MouthRig()
        rig.mouth.voiceIdentifier = "gemini:Kore"
        rig.mouth.spokenLanguageCodes = ["fr", "en"]
        rig.mouth.speakVerbatim("Bonjour.")
        #expect(rig.writer.requests.first?.languages == ["fr", "en"])
    }

    @Test func handingTrimsAndStartsAResponse() {
        let rig = MouthRig()
        var started = 0
        rig.mouth.callbacks.responseDidStart = { started += 1 }
        rig.mouth.voiceIdentifier = "voice.id"
        rig.mouth.speakVerbatim("  Hello there. ")
        #expect(rig.writer.requests == [LineSynthesisRequest(text: "Hello there.", voiceIdentifier: "voice.id")])
        #expect(rig.mouth.isResponseInFlight)
        #expect(started == 1)
        #expect(rig.backend.startCount == 1, "output prepared")
    }

    @Test func firstAudioStartsPlaybackWithNoGapWhenNothingIsQueued() {
        let rig = MouthRig()
        var arrived = 0
        var began = 0
        rig.mouth.callbacks.responseAudioDidStart = { arrived += 1 }
        rig.mouth.callbacks.responseAudioPlaybackDidBegin = { began += 1 }
        rig.mouth.speakVerbatim("one")
        rig.writer.send(.audio(Data(count: 48000)))
        #expect(rig.backend.scheduledFrames == [24000], "no silence")
        #expect(arrived == 1)
        #expect(rig.mouth.audioArrivedCount == 1)
        #expect(began == 0, "the next main-actor task")
        rig.scheduler.runNextTasks()
        #expect(began == 1)
        #expect(rig.mouth.playbackBeganCount == 1)
    }

    @Test func moreAudioCountsButFiresNothingAgain() {
        let rig = MouthRig()
        var arrived = 0
        rig.mouth.callbacks.responseAudioDidStart = { arrived += 1 }
        rig.mouth.speakVerbatim("one")
        rig.writer.send(.audio(Data(count: 4800)))
        rig.writer.send(.audio(Data(count: 4800)))
        rig.scheduler.runNextTasks()
        #expect(arrived == 1)
        #expect(rig.mouth.playbackBeganCount == 1)
        #expect(rig.backend.scheduledFrames == [2400, 2400])
    }

    @Test func aQueuedLineWaitsBehindTheGapForPlaybackBegan() {
        let rig = MouthRig()
        rig.mouth.speakVerbatim("one")
        rig.writer.deliverLine(seconds: 1)
        rig.scheduler.runNextTasks()
        #expect(rig.mouth.playbackBeganCount == 1)

        rig.mouth.speakVerbatim("two")
        rig.writer.send(.audio(Data(count: 4800)))
        // The first line is still queued, so 16,800 bytes of silence go before the second.
        #expect(rig.backend.scheduledFrames == [24000, 8400, 2400])
        rig.scheduler.runNextTasks()
        #expect(rig.mouth.playbackBeganCount == 1, "not until the first line and its gap have played")
        rig.backend.playNext()
        #expect(rig.mouth.playbackBeganCount == 1)
        rig.backend.playNext()
        #expect(rig.mouth.playbackBeganCount == 2, "fires when the line and the 0.35 s gap finish")
    }

    @Test func lineLengthIsBytesOver48000OverTheRate() {
        let rig = MouthRig(speed: 1.25)
        rig.mouth.speakVerbatim("one")
        rig.writer.send(.audio(Data(count: 24000)))
        rig.writer.send(.audio(Data(count: 24000)))
        rig.writer.send(.finished)
        #expect(rig.mouth.completedResponseCount == 1)
        expectClose(rig.mouth.completedResponseAudioSecondsByNumber[1], 0.8)
        expectClose(rig.mouth.lastCompletedResponseAudioSeconds, 0.8)
        #expect(!rig.mouth.isResponseInFlight)
    }

    @Test func theGapDoesNotCountInTheLength() {
        let rig = MouthRig()
        rig.mouth.speakVerbatim("one")
        rig.writer.deliverLine(seconds: 1)
        rig.mouth.speakVerbatim("two")
        rig.writer.deliverLine(seconds: 0.5)
        expectClose(rig.mouth.completedResponseAudioSecondsByNumber[2], 0.5)
    }

    @Test func aHandDuringAResponseQueuesAndGoesAtDone() {
        let rig = MouthRig()
        rig.mouth.speakVerbatim("one")
        rig.mouth.speakVerbatim("two")
        #expect(rig.mouth.hasPendingLine)
        #expect(rig.writer.requests.count == 1)
        #expect(rig.telemetry.logs.contains("narration line queued: a response is still in flight"))
        #expect(rig.mouth.responseNumberBase == 2, "completed 0, in flight 1, pending 1")
        rig.writer.deliverLine(seconds: 0.1)
        #expect(!rig.mouth.hasPendingLine)
        #expect(rig.writer.requests.map(\.text) == ["one", "two"])
        #expect(rig.mouth.isResponseInFlight)
        #expect(rig.mouth.responseNumberBase == 2, "completed 1, in flight 1")
    }

    @Test func aStuckResponseLetsTheQueuedLineGoAfter12Seconds() {
        let rig = MouthRig()
        rig.mouth.speakVerbatim("one")
        rig.mouth.speakVerbatim("two")
        rig.scheduler.advance(11.9)
        #expect(rig.writer.requests.count == 1)
        rig.scheduler.advance(0.1)
        #expect(rig.writer.requests.map(\.text) == ["one", "two"])
        #expect(rig.writer.stopCount == 1, "a local synthesizer cannot run two responses")
        #expect(!rig.mouth.hasPendingLine)
        #expect(rig.mouth.completedResponseCount == 1, "numbering holds")
    }

    @Test func doneCancelsTheFallback() {
        let rig = MouthRig()
        rig.mouth.speakVerbatim("one")
        rig.mouth.speakVerbatim("two")
        rig.writer.deliverLine(seconds: 0.1)
        rig.scheduler.advance(30)
        #expect(rig.writer.requests.count == 2)
    }

    @Test func discardQueuedLine() {
        let rig = MouthRig()
        rig.mouth.speakVerbatim("one")
        rig.mouth.speakVerbatim("two")
        rig.mouth.discardQueuedLine()
        #expect(!rig.mouth.hasPendingLine)
        #expect(rig.telemetry.logs.contains("dropping the queued announcement.response.create"))
        rig.writer.deliverLine(seconds: 0.1)
        #expect(rig.writer.requests.count == 1)
    }

    @Test func didFinishWaitsForTheDrain() {
        let rig = MouthRig()
        var finished = 0
        rig.mouth.callbacks.responseDidFinish = { finished += 1 }
        rig.mouth.speakVerbatim("one")
        rig.writer.deliverLine(seconds: 1)
        #expect(finished == 0)
        #expect(rig.telemetry.logs.contains("1 buffer(s) still scheduled — deferring responseDidFinish until player drains"))
        rig.backend.playNext()
        #expect(finished == 1)
    }

    @Test func didFinishIsImmediateWithNothingScheduled() {
        let rig = MouthRig()
        var finished = 0
        rig.mouth.callbacks.responseDidFinish = { finished += 1 }
        rig.mouth.speakVerbatim("one")
        rig.writer.send(.finished)
        #expect(finished == 1)
    }

    @Test func aFreshResponseSkipsTheDrainedDidFinish() {
        let rig = MouthRig()
        var finished = 0
        rig.mouth.callbacks.responseDidFinish = { finished += 1 }
        rig.mouth.speakVerbatim("one")
        rig.writer.deliverLine(seconds: 1)
        rig.mouth.speakVerbatim("two")
        rig.backend.playNext()
        #expect(finished == 0)
        #expect(rig.telemetry.logs.contains("player drained but a fresh response is now in flight — skipping"))
    }

    @Test func refusedAudioCancels() {
        let rig = MouthRig()
        rig.mouth.callbacks.responseAudioWillStart = { false }
        rig.mouth.speakVerbatim("one")
        rig.writer.send(.audio(Data(count: 4800)))
        #expect(rig.backend.scheduledFrames.isEmpty)
        #expect(rig.mouth.audioArrivedCount == 0)
        #expect(!rig.mouth.isResponseInFlight)
    }

    @Test func lessonAudioIsCapturedEvenWhenSilent() {
        let rig = MouthRig()
        var lesson: [(Int, Int)] = []
        rig.mouth.callbacks.onLessonNarrationAudio = { lesson.append(($0, $1.count)) }
        rig.mouth.callbacks.shouldSuppressResponseAudioForSilentSpeaker = { true }
        rig.mouth.speakVerbatim("one", lessonLine: 3)
        rig.writer.send(.audio(Data(count: 100)))
        #expect(lesson.map(\.0) == [3])
        #expect(lesson.map(\.1) == [100])
        #expect(rig.backend.scheduledFrames.isEmpty)
    }

    @Test func aSilentSpeakerPlaysNothingFiresNothingAndStillCounts() {
        let rig = MouthRig()
        var asked = 0
        var suppressed = 0
        var arrived = 0
        rig.mouth.callbacks.shouldSuppressResponseAudioForSilentSpeaker = {
            asked += 1
            return true
        }
        rig.mouth.callbacks.responseAudioWasSuppressedForSilentSpeaker = { suppressed += 1 }
        rig.mouth.callbacks.responseAudioDidStart = { arrived += 1 }
        rig.mouth.speakVerbatim("one")
        rig.writer.send(.audio(Data(count: 48000)))
        rig.writer.send(.audio(Data(count: 48000)))
        rig.writer.send(.finished)
        rig.scheduler.runNextTasks()
        #expect(asked == 1, "once per response, at first audio")
        #expect(suppressed == 1)
        #expect(rig.backend.scheduledFrames.isEmpty)
        #expect(arrived == 0)
        #expect(rig.mouth.audioArrivedCount == 0)
        #expect(rig.mouth.playbackBeganCount == 0)
        expectClose(rig.mouth.completedResponseAudioSecondsByNumber[1], 2, "the length continues")
    }

    @Test func aFailedLineBeforeAudioInjectsSilenceAndMovesToSpeak() {
        let rig = MouthRig()
        rig.mouth.speakVerbatim("one")
        rig.writer.send(.failed("no audio"))
        #expect(rig.backend.scheduledFrames == [7200], "0.3 s so the turn can finish")
        #expect(rig.mouth.completedResponseCount == 1)
        #expect(rig.mouth.audioArrivedCount == 1)
        #expect(rig.telemetry.eventNames.contains(VoiceAnalyticsEvent.mouthLineFailed))
        #expect(rig.mouth.isUsingSpeakFallback)
        rig.mouth.speakVerbatim("two")
        #expect(rig.speaker.requests.map(\.text) == ["two"])
        #expect(rig.writer.requests.count == 1)
        rig.speaker.send(.finishedExternally(seconds: 1))
        rig.clock.advance(600)
        #expect(!rig.mouth.isUsingSpeakFallback, "ten minutes")
        rig.mouth.speakVerbatim("three")
        #expect(rig.writer.requests.last?.text == "three")
    }

    @Test func aFailedLineAfterAudioIsOnlyCutOff() {
        let rig = MouthRig()
        rig.mouth.speakVerbatim("one")
        rig.writer.send(.audio(Data(count: 4800)))
        rig.writer.send(.failed("cut"))
        #expect(rig.backend.scheduledFrames == [2400], "no silence")
        #expect(rig.telemetry.eventNames.contains(VoiceAnalyticsEvent.mouthLineCutOff))
        #expect(!rig.mouth.isUsingSpeakFallback)
        #expect(rig.mouth.completedResponseCount == 1)
    }

    @Test func speakFallbackBeginsAndMeasures() {
        let rig = MouthRig(speed: 1.5)
        rig.mouth.speakVerbatim("failing")
        rig.writer.send(.failed("x"))
        rig.backend.playAll()
        var arrived = 0
        var began = 0
        rig.mouth.callbacks.responseAudioDidStart = { arrived += 1 }
        rig.mouth.callbacks.responseAudioPlaybackDidBegin = { began += 1 }
        rig.mouth.speakVerbatim("spoken")
        #expect(rig.speaker.requests.last?.speedMultiplier == 1.5, "the system applies the rate on this path")
        rig.speaker.send(.externalPlaybackBegan)
        #expect(arrived == 1)
        #expect(began == 1)
        rig.speaker.send(.finishedExternally(seconds: 2.5))
        expectClose(rig.mouth.lastCompletedResponseAudioSeconds, 2.5, "measured at didFinish")
    }

    @Test func staleEventsFromAnEarlierLineAreIgnored() {
        let rig = MouthRig()
        rig.mouth.speakVerbatim("one")
        let first = rig.writer.sinks[0]
        rig.writer.send(.finished)
        rig.mouth.speakVerbatim("two")
        first(.audio(Data(count: 4800)))
        first(.finished)
        #expect(rig.backend.scheduledFrames.isEmpty)
        #expect(rig.mouth.isResponseInFlight)
    }

    @Test func speedIsQueuedDuringALine() {
        let rig = MouthRig()
        var applied: [Double] = []
        rig.mouth.applyPlaybackRate = { applied.append($0) }
        rig.mouth.setSpeechSpeed(1.5)
        #expect(applied == [1.5])
        rig.mouth.speakVerbatim("one")
        rig.mouth.setSpeechSpeed(0.5)
        #expect(applied == [1.5], "waits for the line")
        rig.writer.send(.audio(Data(count: 48000)))
        rig.writer.send(.finished)
        expectClose(rig.mouth.lastCompletedResponseAudioSeconds, 1 / 1.5, "the length is at the rate it played")
        #expect(applied == [1.5, 0.5])
        #expect(rig.mouth.currentPlaybackRate == 0.5)
    }

    @Test func oldEntriesAreTrimmed() {
        let rig = MouthRig()
        for _ in 0..<70 {
            rig.mouth.speakVerbatim("x")
            rig.writer.deliverLine(seconds: 0.01)
        }
        #expect(rig.mouth.completedResponseCount == 70)
        #expect(rig.mouth.completedResponseAudioSecondsByNumber[70] != nil)
        #expect(rig.mouth.completedResponseAudioSecondsByNumber[1] == nil)
        #expect(rig.mouth.completedResponseAudioSecondsByNumber.count == VoiceMouth.retainedCompletedResponses)
    }

    @Test func preparedLinePlaysWithoutSynthesis() {
        let rig = MouthRig()
        var prepared = PreparedSpeech(text: "opener")
        let fits = prepared.append(Data(count: 48000))
        #expect(fits)
        rig.mouth.speakPrepared(prepared)
        #expect(rig.writer.requests.isEmpty)
        #expect(rig.backend.scheduledFrames == [24000])
        #expect(rig.mouth.completedResponseCount == 1)
        expectClose(rig.mouth.lastCompletedResponseAudioSeconds, 1)
    }

    @Test func preparedBufferLimit() {
        var prepared = PreparedSpeech(text: "x")
        let atLimit = prepared.append(Data(count: 8_000_000))
        #expect(atLimit, "the limit itself fits")
        let over = prepared.append(Data(count: 1))
        #expect(!over)
        #expect(prepared.overflowed)
        #expect(prepared.byteCount == 8_000_000)
    }
}

@Suite("Interrupt")
@MainActor
struct VoiceInterruptTests {
    @Test func stopsEverythingAndReportsWhereItStopped() throws {
        let rig = MouthRig()
        rig.mouth.callbacks.responseCancellationScopeID = { 1 }
        rig.mouth.speakVerbatim("the quick brown fox jumps over the lazy dog")
        rig.writer.send(.audio(Data(count: 24000)))
        rig.writer.send(.audio(Data(count: 24000)))
        rig.backend.playNext()  // 12,000 frames: 500 ms of 1000 ms
        let generation = rig.mouth.transcriptPlaybackGeneration
        let truncation = try #require(rig.mouth.interrupt())
        #expect(truncation.audioEndMilliseconds == 500)
        #expect(truncation.receivedMilliseconds == 1000)
        #expect(truncation.heardText == "the quick brown fox", "half the characters, cut at a word")
        #expect(rig.mouth.transcriptPlaybackGeneration == generation + 1)
        #expect(rig.writer.stopCount == 1)
        #expect(rig.backend.stopCount == 1)
        #expect(rig.mouth.outstandingBufferCount == 0)
        #expect(!rig.mouth.isResponseInFlight)
        #expect(rig.mouth.completedResponseCount == 1, "a cancelled response still counts")
    }

    @Test func nothingToTruncateBeforePlayback() {
        let rig = MouthRig()
        rig.mouth.speakVerbatim("line")
        rig.writer.send(.audio(Data(count: 48000)))
        #expect(rig.mouth.interrupt() == nil, "played 0")
    }

    @Test func nothingToTruncateWhenAllPlayed() {
        let rig = MouthRig()
        rig.mouth.speakVerbatim("line")
        rig.writer.deliverLine(seconds: 1)
        rig.backend.playAll()
        #expect(rig.mouth.interrupt() == nil, "played is not under received")
    }

    @Test func aSinkChangedMidResponseSkipsTheTruncate() {
        let rig = MouthRig()
        rig.mouth.speakVerbatim("line")
        rig.writer.send(.audio(Data(count: 48000)))
        rig.backend.playNext()
        let other = VoicePlaybackEngine(backend: FakePlaybackBackend(), scheduler: rig.scheduler, hop: inlineHop)
        rig.mouth.setSink(other)
        #expect(rig.mouth.interrupt() == nil)
        #expect(rig.telemetry.logs.contains { $0.contains("the sink changed mid-response") })
    }

    @Test func aQueuedLineInScopeIsDiscarded() {
        let rig = MouthRig()
        rig.mouth.callbacks.responseCancellationScopeID = { 1 }
        rig.mouth.speakVerbatim("one")
        rig.mouth.speakVerbatim("two")
        rig.mouth.interrupt()
        #expect(!rig.mouth.hasPendingLine)
        #expect(rig.writer.requests.count == 1)
    }

    @Test func aLineOfACancelledScopeIsCancelledOnArrival() {
        let rig = MouthRig()
        var scope = 1
        rig.mouth.callbacks.responseCancellationScopeID = { scope }
        rig.mouth.interrupt()
        rig.mouth.speakVerbatim("late line")
        #expect(rig.writer.requests.isEmpty)
        #expect(rig.mouth.completedResponseCount == 1, "counted, so line numbers stay true")
        scope = 2
        rig.mouth.speakVerbatim("new turn")
        #expect(rig.writer.requests.map(\.text) == ["new turn"])
    }

    @Test func playbackBeganDoesNotFireAfterAnInterrupt() {
        let rig = MouthRig()
        rig.mouth.callbacks.responseCancellationScopeID = { 1 }
        rig.mouth.speakVerbatim("one")
        rig.writer.send(.audio(Data(count: 4800)))
        rig.mouth.interrupt()
        rig.scheduler.runNextTasks()
        #expect(rig.mouth.playbackBeganCount == 0)
    }

    @Test func heardTextCutsAtAWord() {
        let cut = MouthTruncation(audioEndMilliseconds: 1, receivedMilliseconds: 1000, text: "hello world")
        #expect(cut.heardText == "")
        let most = MouthTruncation(audioEndMilliseconds: 900, receivedMilliseconds: 1000, text: "hello world")
        #expect(most.heardText == "hello")
        let all = MouthTruncation(audioEndMilliseconds: 1000, receivedMilliseconds: 1000, text: "hello world")
        #expect(all.heardText == "hello world")
    }

    @Test func reopenBumpsTheClientAndDropsTheLine() {
        let rig = MouthRig()
        rig.mouth.speakVerbatim("one")
        rig.mouth.speakVerbatim("two")
        let client = rig.mouth.clientGeneration
        rig.mouth.reopen()
        #expect(rig.mouth.clientGeneration == client + 1)
        #expect(!rig.mouth.isResponseInFlight)
        #expect(!rig.mouth.hasPendingLine)
        rig.mouth.speakVerbatim("again")
        #expect(rig.mouth.isResponseInFlight)
    }
}

/// The real relay used by both engine backends, fired where the audio system fires it: off the main thread. An assertion of main isolation here would trap.
@Suite struct AudioCallbackRelayTests {
    @Test func aConfigurationChangePostedOffMainReachesTheCallback() async {
        let observer = AudioEngineChangeObserver()
        let engine = NSObject()
        let center = NotificationCenter()
        observer.observe(engine, center: center)
        let fired: Bool = await withCheckedContinuation { continuation in
            observer.relay.current = { _ in continuation.resume(returning: !Thread.isMainThread) }
            DispatchQueue.global().async { center.post(name: .AVAudioEngineConfigurationChange, object: engine) }
        }
        #expect(fired)
        observer.stop(center: center)
    }

    @Test func chunksPassThroughAndClearing() async {
        let relay = AudioCallbackRelay<Data>()
        let got: Data = await withCheckedContinuation { continuation in
            relay.current = { continuation.resume(returning: $0) }
            DispatchQueue.global().async { relay.fire(Data([1, 2])) }
        }
        #expect(got == Data([1, 2]))
        relay.current = nil
        relay.fire(Data([3]))
    }
}
