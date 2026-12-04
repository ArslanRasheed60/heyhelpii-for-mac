import Foundation
import Testing

@testable import VoiceKit

@Suite("Apple speech delivery rules")
struct AppleSpeechSessionTests {
    @Test func partialsUpdateAndFinalDeliversOnce() {
        var session = AppleSpeechSession()
        #expect(session.result(text: "hel", isFinal: false) == [.update("hel")])
        #expect(session.result(text: "hello", isFinal: true) == [.update("hello"), .deliver("hello")])
        #expect(session.result(text: "hello again", isFinal: true) == [])
        #expect(session.finalFallbackFired() == [])
        #expect(session.error("late") == [])
    }

    @Test func endArmsTheFinalFallbackAt1point8() {
        var session = AppleSpeechSession()
        _ = session.result(text: "almost", isFinal: false)
        #expect(session.endAudio() == [.armFinalFallback(1.8)])
        #expect(session.endAudio() == [], "once")
        #expect(session.finalFallbackFired() == [.deliver("almost")])
    }

    @Test func endAfterDeliveryArmsNothing() {
        var session = AppleSpeechSession()
        _ = session.result(text: "done", isFinal: true)
        #expect(session.endAudio() == [])
    }

    @Test func errorAfterEndWithTextDeliversTheText() {
        var session = AppleSpeechSession()
        _ = session.result(text: "kept", isFinal: false)
        _ = session.endAudio()
        #expect(session.error("no speech") == [.deliver("kept")])
    }

    @Test func errorOtherwiseFails() {
        var before = AppleSpeechSession()
        _ = before.result(text: "text", isFinal: false)
        #expect(before.error("boom") == [.fail("boom")], "before the end, text does not save it")
        var empty = AppleSpeechSession()
        _ = empty.endAudio()
        #expect(empty.error("boom") == [.fail("boom")], "after the end with no text")
    }

    @Test func recognizerPick() {
        let unavailable = AppleRecognizerCandidate(isAvailable: false, supportsOnDevice: true)
        let server = AppleRecognizerCandidate(isAvailable: true, supportsOnDevice: false)
        let onDevice = AppleRecognizerCandidate(isAvailable: true, supportsOnDevice: true)
        #expect(AppleRecognizerCandidate.pick([unavailable, server, onDevice]) == 2, "prefers on-device")
        #expect(AppleRecognizerCandidate.pick([unavailable, server]) == 1, "otherwise the first available")
        #expect(AppleRecognizerCandidate.pick([unavailable]) == nil, "none")
        #expect(VoiceCopy.dictationUnavailable == "speech recognition isn't available on this mac.")
    }

    @Test func warmEarsMatchAllThreeAndExpire() {
        var warm = WarmEarsState()
        let request = EarsRequest(language: "en", keyterms: ["a"], usage: "voice")
        #expect(!warm.canReuse(for: request, now: 0))
        warm.rewarm(for: request, now: 0)
        #expect(warm.canReuse(for: request, now: 119))
        #expect(!warm.canReuse(for: request, now: 120))
        #expect(!warm.canReuse(for: EarsRequest(language: "fr", keyterms: ["a"], usage: "voice"), now: 1))
        #expect(!warm.canReuse(for: EarsRequest(language: "en", keyterms: [], usage: "voice"), now: 1))
        #expect(!warm.canReuse(for: EarsRequest(language: "en", keyterms: ["a"], usage: "x"), now: 1))
        warm.invalidate()
        #expect(!warm.canReuse(for: request, now: 1), "a wake drops it")
    }

    @Test func oneLanguageForTheEars() {
        #expect(EarsLanguagePick.language(selectedCodes: [], currentLanguageCode: "en") == nil)
        #expect(EarsLanguagePick.language(selectedCodes: ["fr", "de"], currentLanguageCode: "en") == "fr")
        #expect(EarsLanguagePick.language(selectedCodes: ["fr", "de"], currentLanguageCode: "de") == "de")
        #expect(EarsLanguagePick.language(selectedCodes: ["zh-Hans"], currentLanguageCode: "zh") == "zh-Hans")
    }
}

@Suite("Press end decisions")
struct PressEndPolicyTests {
    @Test func constants() {
        #expect(PressEndPolicy.tailSeconds == 0.150)
        #expect(PressEndPolicy.muteSettleSeconds == 0.030)
        #expect(PressEndPolicy.pressAudioByteCap == 5_760_000)
    }

    @Test func deadAirThresholds() {
        let at1point5 = PressEndPolicy.deadAir(heldSeconds: 1.5, deliveredBuffers: 0, isBluetooth: false, previousCount: 0)
        #expect(!at1point5.isDeadAir, "strictly longer than the threshold")
        let over = PressEndPolicy.deadAir(heldSeconds: 1.6, deliveredBuffers: 0, isBluetooth: false, previousCount: 0)
        #expect(over.isDeadAir)
        #expect(over.count == 1)
        #expect(over.action == .troubleNotice)
        let bluetooth = PressEndPolicy.deadAir(heldSeconds: 2.9, deliveredBuffers: 0, isBluetooth: true, previousCount: 0)
        #expect(!bluetooth.isDeadAir)
        let bluetoothOver = PressEndPolicy.deadAir(heldSeconds: 3.1, deliveredBuffers: 0, isBluetooth: true, previousCount: 0)
        #expect(bluetoothOver.isDeadAir)
    }

    @Test func secondDeadAirPressFailsOver() {
        let second = PressEndPolicy.deadAir(heldSeconds: 2, deliveredBuffers: 0, isBluetooth: false, previousCount: 1)
        #expect(second.count == 2)
        #expect(second.action == .failover)
        let third = PressEndPolicy.deadAir(heldSeconds: 2, deliveredBuffers: 0, isBluetooth: false, previousCount: 2)
        #expect(third.action == .failover)
    }

    @Test func anyDeliveredBufferResetsTheCount() {
        let decision = PressEndPolicy.deadAir(heldSeconds: 9, deliveredBuffers: 1, isBluetooth: false, previousCount: 5)
        #expect(decision == .init(count: 0, action: .none, isDeadAir: false))
    }

    @Test func aShortSilentPressKeepsTheCount() {
        let decision = PressEndPolicy.deadAir(heldSeconds: 0.7, deliveredBuffers: 0, isBluetooth: false, previousCount: 1)
        #expect(decision == .init(count: 1, action: .none, isDeadAir: false))
    }

    @Test func silentPress() {
        let silent = constantPCM16(frames: 24000, amplitude: 0)
        #expect(PressEndPolicy.isSilentPress(transcript: "", earsFailed: false, troubleShown: false, heldSeconds: 1.0, pressAudio: silent))
        #expect(!PressEndPolicy.isSilentPress(transcript: "x", earsFailed: false, troubleShown: false, heldSeconds: 2, pressAudio: silent))
        #expect(!PressEndPolicy.isSilentPress(transcript: "", earsFailed: true, troubleShown: false, heldSeconds: 2, pressAudio: silent))
        #expect(!PressEndPolicy.isSilentPress(transcript: "", earsFailed: false, troubleShown: true, heldSeconds: 2, pressAudio: silent))
        #expect(!PressEndPolicy.isSilentPress(transcript: "", earsFailed: false, troubleShown: false, heldSeconds: 0.9, pressAudio: silent))
        #expect(!PressEndPolicy.isSilentPress(transcript: "", earsFailed: false, troubleShown: false, heldSeconds: 2, pressAudio: Data()))
        let quietSpeech = chunk(level: 0.1)
        #expect(!PressEndPolicy.isSilentPress(transcript: "", earsFailed: false, troubleShown: false, heldSeconds: 2, pressAudio: quietSpeech))
        let justUnder = chunk(level: 0.002)
        #expect(PressEndPolicy.isSilentPress(transcript: "", earsFailed: false, troubleShown: false, heldSeconds: 2, pressAudio: justUnder))
    }

    @Test func logLines() {
        #expect(PressEndPolicy.deadAirLog(heldSeconds: 2).hasSuffix(" s hold, no audio from the mic"))
        #expect(PressEndPolicy.silenceLog(heldSeconds: 2).hasSuffix(" s hold, the mic sent nothing but silence"))
    }

    @Test func copy() {
        #expect(VoiceCopy.nothingHeard(earsFailed: false) == "I didn't hear anything. Keep the keys down while you speak, then release them.")
        #expect(
            VoiceCopy.nothingHeard(earsFailed: true)
                == "My speech connection cut out, so I missed that. Give it a moment and retry, or type it.")
    }
}

/// Everything a press session needs, on virtual time.
@MainActor
private struct PressRig {
    let clock = ManualVoiceClock(100)
    let mic = FakeMicBackend()
    let timer = ManualTimer()
    let telemetry = TelemetryRecorder()
    let sleeper: RecordingSleeper
    let scheduler: ManualVoiceScheduler
    let capture: MicrophoneCapture
    let session: BrainPressSession
    let box = EarsBox()
    let suite: UserDefaults

    final class EarsBox {
        var made: [FakeEars] = []
        var next: EarsResult = EarsResult(transcript: "")
        var requests: [EarsRequest] = []
    }

    init(fallback: (any EarsFallback)? = nil, devices: [MicrophoneDevice] = []) {
        sleeper = RecordingSleeper(clock: clock)
        scheduler = ManualVoiceScheduler(clock: clock)
        capture = MicrophoneCapture(backend: mic, clock: clock, timer: timer, telemetry: telemetry.telemetry)
        mic.devices = devices
        let box = self.box
        suite = UserDefaults(suiteName: "voicekit.tests.\(UUID().uuidString)")!
        session = BrainPressSession(
            microphone: capture,
            makeEars: { request in
                let ears = FakeEars()
                ears.result = box.next
                box.made.append(ears)
                box.requests.append(request)
                return ears
            },
            fallback: fallback,
            availableDevices: { devices },
            clock: clock,
            sleeper: sleeper,
            scheduler: scheduler,
            preferences: VoicePreferences(defaults: suite),
            telemetry: telemetry.telemetry,
            hop: inlineHop)
    }

    var ears: FakeEars { box.made.last! }
}

@Suite("One press")
@MainActor
struct BrainPressSessionTests {
    private struct StubFallback: EarsFallback {
        let text: String
        func transcribe(wav: Data, language: String?) async throws -> String {
            #expect(wav.prefix(4) == Data("RIFF".utf8))
            return text
        }
    }

    @Test func beginStartsMicAndEarsAndNotesEarsUsage() {
        let rig = PressRig()
        var running = false
        rig.session.onMicrophoneRunning = { running = true }
        #expect(rig.session.begin(EarsRequest(language: "en")))
        #expect(rig.ears.started)
        #expect(rig.capture.isRunning)
        #expect(rig.session.microphoneDidStart)
        #expect(running, "flushes the pending start cue")
        #expect(rig.session.earsPressID == 1)
        #expect(rig.suite.object(forKey: VoiceDefaultsKey.lastEarsUsedAt) != nil)
    }

    @Test func aMicThatWillNotStartIsReported() {
        let rig = PressRig()
        rig.mic.startFails = true
        #expect(!rig.session.begin(EarsRequest()))
        #expect(!rig.session.microphoneDidStart)
    }

    @Test func chunksFeedEarsAudioAndLevel() {
        let rig = PressRig()
        var levels: [Double] = []
        rig.session.onLevel = { levels.append($0) }
        rig.session.begin(EarsRequest())
        rig.mic.deliver(chunk(level: 0.5))
        rig.mic.deliver(Data(count: 4800))
        #expect(rig.session.deliveredBufferCount == 2)
        #expect(rig.session.pressAudio.count == 9600)
        #expect(rig.ears.appended.count == 2)
        expectClose(levels[0], 0.5, tolerance: 0.001)
        expectClose(levels[1], 0.5 * 0.72, tolerance: 0.001, "decays")
    }

    @Test func thePressLearnsScriptsAndFiltersOnlyOnceItHas() async {
        let rig = PressRig()
        rig.session.systemLanguages = { ["en"] }
        func press(_ text: String) async -> String? {
            rig.box.next = EarsResult(transcript: text)
            rig.session.begin(EarsRequest())
            rig.mic.deliver(chunk(level: 0.5))
            rig.clock.advance(1)
            return await rig.session.end().transcript
        }
        // Learning: nothing is filtered yet.
        #expect(await press("Привет") == "Привет")
        for _ in 0..<9 { _ = await press("hello there") }
        #expect(VoicePreferences(defaults: rig.suite).heardScripts.load().count == 10)
        // Cyrillic was heard once in ten: not trusted, so a whole Cyrillic press is held, then believed the second time.
        #expect(await press("Как дела") == nil)
        #expect(await press("Как дела") == "Как дела")
        let history = VoicePreferences(defaults: rig.suite).heardScripts.load()
        #expect(history.suffix(2) == [["cyrillic"], ["cyrillic"]])
        // Now seen in three presses: trusted.
        #expect(await press("Привет мир") == "Привет мир")
    }

    @Test func anAccountRefusalStartsTheTenMinutes() async {
        let rig = PressRig()
        let fallback = ListenerAccountFallback()
        rig.session.accountFallback = fallback
        rig.box.next = EarsResult(transcript: "", failed: true, message: "Deepgram returned an error (402). payment required")
        rig.session.begin(EarsRequest())
        rig.mic.deliver(chunk(level: 0.5))
        rig.clock.advance(1)
        _ = await rig.session.end()
        #expect(fallback.isSkipping())
        #expect(rig.telemetry.logs.contains("Deepgram rejected this account; switching to the backup listener for 10 minutes"))
    }

    @Test func pressAudioStopsGrowingAtTheCapButEarsKeepHearing() {
        let rig = PressRig()
        rig.session.begin(EarsRequest())
        let big = Data(count: PressEndPolicy.pressAudioByteCap)
        rig.mic.deliver(big)
        rig.mic.deliver(Data(count: 4800))
        #expect(rig.session.pressAudio.count == PressEndPolicy.pressAudioByteCap)
        #expect(rig.ears.appended.count == 2)
        #expect(rig.session.deliveredBufferCount == 2)
    }

    @Test func tailThenStopThenSettleThenFinish() async {
        let rig = PressRig()
        rig.box.next = EarsResult(transcript: "  hello there \n")
        rig.session.begin(EarsRequest())
        rig.mic.deliver(chunk(level: 0.5))
        rig.clock.advance(2)
        // A late tail chunk during the 150 ms still counts.
        var runningAtFirstSleep: Bool?
        var runningAtSecondSleep: Bool?
        rig.sleeper.onSleep = { seconds in
            if seconds == 0.150 {
                runningAtFirstSleep = rig.capture.isRunning
                rig.mic.deliver(Data(count: 4800))
            } else {
                runningAtSecondSleep = rig.capture.isRunning
            }
        }
        let outcome = await rig.session.end()
        #expect(rig.sleeper.sleeps == [0.150, 0.030])
        #expect(runningAtFirstSleep == true, "keeps recording the tail")
        #expect(runningAtSecondSleep == false, "stopped before the settle")
        #expect(rig.session.deliveredBufferCount == 2)
        #expect(outcome.transcript == "hello there")
        #expect(!outcome.earsFailed)
        expectClose(outcome.heldSeconds, 2)
        #expect(rig.ears.finished)
        expectClose(outcome.heardAudioSeconds, 0.2, "pressAudio length")
        #expect(rig.session.currentLevel == 0, "the level resets at press end")
        #expect(rig.session.warmEars.canReuse(for: EarsRequest(), now: rig.clock.now()), "heard words keep ears warm")
    }

    @Test func deadAirShowsANoticeThenFailsOver() async {
        let builtIn = MicrophoneDevice(id: "bi", name: "Built-in", transport: "bltn")
        let rig = PressRig(devices: [builtIn])
        var notices: [MicrophoneTroubleNotice] = []
        rig.session.onNotice = { notices.append($0) }

        rig.session.begin(EarsRequest())
        rig.clock.advance(2)
        var outcome = await rig.session.end()
        #expect(outcome.showedMicrophoneTrouble)
        #expect(outcome.transcript == nil)
        #expect(rig.session.consecutiveDeadAirPressCount == 1)
        #expect(notices == [.notSendingAudio(device: "USB Mic")])
        #expect(rig.telemetry.logs.contains { $0.hasSuffix(" s hold, no audio from the mic") })

        rig.session.begin(EarsRequest())
        rig.clock.advance(2)
        outcome = await rig.session.end()
        #expect(rig.session.consecutiveDeadAirPressCount == 2)
        #expect(notices.last == .switchedToBuiltIn(failingDevice: "USB Mic"))
        #expect(rig.mic.starts.last == "bi")
        #expect(rig.telemetry.eventNames.contains(VoiceAnalyticsEvent.micCaptureFailoverToBuiltIn))
    }

    @Test func noBuiltInMeansIrrecoverableOnce() async {
        let rig = PressRig(devices: [])
        var notices: [MicrophoneTroubleNotice] = []
        rig.session.onNotice = { notices.append($0) }
        for _ in 0..<3 {
            rig.session.begin(EarsRequest())
            rig.clock.advance(2)
            _ = await rig.session.end()
        }
        #expect(rig.session.hasReportedIrrecoverableMicrophone)
        #expect(rig.telemetry.eventNames.filter { $0 == VoiceAnalyticsEvent.micCaptureIrrecoverable }.count == 1)
        #expect(notices == [.notSendingAudio(device: "USB Mic"), .notSendingAudio(device: "USB Mic")])
    }

    @Test func aDeliveredBufferResetsDeadAir() async {
        let rig = PressRig()
        rig.session.begin(EarsRequest())
        rig.clock.advance(2)
        _ = await rig.session.end()
        #expect(rig.session.consecutiveDeadAirPressCount == 1)
        rig.session.begin(EarsRequest())
        rig.mic.deliver(Data(count: 4800))
        rig.clock.advance(2)
        _ = await rig.session.end()
        #expect(rig.session.consecutiveDeadAirPressCount == 0)
    }

    @Test func aPressOfOnlySilenceShowsTheNotice() async {
        let rig = PressRig()
        var notices: [MicrophoneTroubleNotice] = []
        rig.session.onNotice = { notices.append($0) }
        rig.session.begin(EarsRequest())
        for _ in 0..<10 { rig.mic.deliver(Data(count: 4800)) }
        rig.clock.advance(1.0)
        let outcome = await rig.session.end()
        #expect(outcome.showedMicrophoneTrouble)
        #expect(notices == [.notSendingAudio(device: "USB Mic")])
        #expect(rig.telemetry.logs.contains { $0.hasSuffix("the mic sent nothing but silence") })
        #expect(VoiceTurnRouting.route(outcome: outcome, isSuperseded: false, jobWindowKeyAge: nil)
            == .speakNothingHeard(line: VoiceCopy.nothingHeard, cue: .couldNotHear))
    }

    @Test func failedEarsWithAudioTryTheFallback() async {
        let rig = PressRig(fallback: StubFallback(text: " from the fallback "))
        rig.box.next = EarsResult(transcript: "", failed: true, message: "boom")
        rig.session.begin(EarsRequest())
        rig.mic.deliver(chunk(level: 0.5))
        rig.clock.advance(2)
        let outcome = await rig.session.end()
        #expect(outcome.transcript == "from the fallback")
        #expect(outcome.earsFailed)
        #expect(rig.telemetry.logs.contains { $0.contains("the backup listener heard the press") })
        #expect(!rig.session.warmEars.canReuse(for: EarsRequest(), now: rig.clock.now()), "failed ears do not re-warm")
    }

    @Test func failedEarsAndNoFallbackAreTheDroppedConnectionLine() async {
        let rig = PressRig()
        rig.box.next = EarsResult(transcript: "", failed: true)
        rig.session.begin(EarsRequest())
        rig.mic.deliver(chunk(level: 0.5))
        rig.clock.advance(2)
        let outcome = await rig.session.end()
        #expect(outcome.transcript == nil)
        #expect(VoiceTurnRouting.route(outcome: outcome, isSuperseded: false, jobWindowKeyAge: nil)
            == .speakNothingHeard(line: VoiceCopy.nothingHeardEarsFailed, cue: .couldNotHear))
    }

    @Test func bluetoothHoldsTheSessionAndClosesWhenPlayedOut() async {
        let rig = PressRig()
        rig.mic.device = MicrophoneDevice(id: "bt", name: "AirPods", transport: "blue")
        var status = (replyStarted: false, audioIsPlaying: false)
        rig.session.replyStatus = { status }
        rig.box.next = EarsResult(transcript: "hi")
        rig.session.begin(EarsRequest())
        rig.mic.deliver(chunk(level: 0.5))
        _ = await rig.session.end()
        #expect(rig.session.isHoldingBluetoothCapture)
        #expect(rig.capture.isRunning, "still open")
        rig.scheduler.advance(1)
        status = (true, true)
        rig.scheduler.advance(2)
        #expect(rig.session.isHoldingBluetoothCapture)
        status = (true, false)
        rig.scheduler.advance(5.5)
        #expect(!rig.session.isHoldingBluetoothCapture)
        #expect(!rig.capture.isRunning)
        #expect(rig.telemetry.logs.contains { $0.contains("the reply played out") })
    }

    @Test func aNewPressClosesTheHold() async {
        let rig = PressRig()
        rig.mic.device = MicrophoneDevice(id: "bt", name: "AirPods", transport: "blue")
        rig.session.begin(EarsRequest())
        rig.mic.deliver(chunk(level: 0.5))
        _ = await rig.session.end()
        #expect(rig.session.isHoldingBluetoothCapture)
        rig.session.begin(EarsRequest())
        #expect(!rig.session.isHoldingBluetoothCapture)
        #expect(rig.telemetry.logs.contains { $0.contains("a new press") })
        #expect(rig.capture.isRunning)
    }

    @Test func cancelDropsEverything() {
        let rig = PressRig()
        rig.session.begin(EarsRequest())
        let ears = rig.ears
        rig.mic.deliver(Data(count: 4800))
        rig.session.cancel()
        #expect(ears.cancelled)
        #expect(!rig.capture.isRunning)
        #expect(rig.session.pressAudio.isEmpty)
        #expect(rig.session.earsPressID == 2)
    }

    @Test func wakeDropsWarmState() async {
        let rig = PressRig()
        rig.box.next = EarsResult(transcript: "hi")
        rig.session.begin(EarsRequest())
        rig.mic.deliver(chunk(level: 0.5))
        _ = await rig.session.end()
        #expect(rig.session.warmEars.request != nil)
        rig.session.systemDidWake()
        #expect(rig.session.warmEars.request == nil)
    }

    @Test func warmReuseIsLogged() async {
        let rig = PressRig()
        rig.box.next = EarsResult(transcript: "hi")
        rig.session.begin(EarsRequest(language: "en"))
        rig.mic.deliver(chunk(level: 0.5))
        _ = await rig.session.end()
        rig.session.begin(EarsRequest(language: "en"))
        #expect(rig.telemetry.logs.contains("ears: on the warm socket"))
    }
}

@Suite("Press and release")
struct VoicePressMachineTests {
    private typealias Machine = VoicePressMachine

    @Test func anAcceptedPressRunsInTheContractsOrder() {
        var machine = Machine()
        var context = Machine.PressContext()
        context.isScreenshotCompatibilityActive = true
        context.isCursorDetached = true
        context.isCursorEnabled = false
        context.isOverlayVisible = false
        context.isAnyCompatibilityModeActive = false
        context.hasUserCompletedFirstVoiceTurn = false
        context.isOnboardingPromptShown = true
        machine.setVoiceState(.responding)
        let effects = machine.pressed(now: 5, context: context)
        #expect(
            effects == [
                .forceExitScreenshotCompatibility, .notifyNotchSystemOverlay, .reattachCursor, .cancelTransientHide,
                .showOverlayOnAllScreens, .dismissPanel, .setAnalyticsContext("voice"), .cancelCurrentResponse,
                .cancelPendingStatusLabel, .cancelFinishedCues, .hideStreamBubble,
                .clearSpatialGuidance(reason: "ptt_start"), .setVoiceState(.idle), .setVoiceState(.listening),
                .markFirstVoiceTurnCompleted, .hideOnboardingPrompt, .playCue(.pushToTalkStarted), .replacePendingStart,
                .begin,
            ])
        #expect(machine.voiceState == .listening)
        #expect(machine.pushToTalkPressStartTime == 5)
        #expect(machine.lastRecordingStartSource == .hotkey)
        #expect(machine.hasPlayedVoiceRecordingStartChimeForCurrentSession)
    }

    @Test func theDrawingIsKeptOnPress() {
        #expect(ScreenDrawingClearing.forReason("ptt_start") == .keep)
        #expect(ScreenDrawingClearing.forReason("typed_submit") == .keep)
        #expect(ScreenDrawingClearing.forReason("detached_cursor_click_start") == .keep)
        #expect(ScreenDrawingClearing.forReason("escape_interrupt") == .fadeOut)
        #expect(ScreenDrawingClearing.forReason("overlay_hide:stop") == .removeAtOnce)
        #expect(ScreenDrawingClearing.forReason("space_change") == .removeAtOnce)
    }

    @Test func overlayIsOnlyShownWhenAllThreeHold() {
        var machine = Machine()
        var context = Machine.PressContext()
        context.isCursorEnabled = true
        context.isOverlayVisible = false
        #expect(!machine.pressed(now: 1, context: context).contains(.showOverlayOnAllScreens))
        context.isCursorEnabled = false
        context.isAnyCompatibilityModeActive = true
        #expect(!machine.pressed(now: 1, context: context).contains(.showOverlayOnAllScreens))
    }

    @Test(arguments: [
        { (c: inout VoicePressMachine.PressContext) in c.isDictationRecordingFromKeyboard = true },
        { (c: inout VoicePressMachine.PressContext) in c.isRealtimeFollowUpVoiceCaptureActive = true },
        { (c: inout VoicePressMachine.PressContext) in c.showOnboardingVideo = true },
    ])
    func pressesIgnoredInThoseStates(setter: (inout VoicePressMachine.PressContext) -> Void) {
        var machine = VoicePressMachine()
        var context = VoicePressMachine.PressContext()
        setter(&context)
        #expect(machine.pressed(now: 1, context: context) == [.notifyNotchSystemOverlay])
        #expect(machine.pushToTalkPressStartTime == nil)
        #expect(machine.voiceState == .idle)
    }

    @Test func onboardingInviteRefusal() {
        var machine = Machine()
        var context = Machine.PressContext()
        context.onboardingInviteRefuses = true
        #expect(machine.pressed(now: 1, context: context) == [.notifyNotchSystemOverlay, .analytics("invite_bypassed_by_ptt")])
    }

    @Test func alwaysOnIgnoresBothButStillTellsTheNotch() {
        var machine = Machine()
        var context = Machine.PressContext()
        context.isAlwaysOnVoiceModeEnabled = true
        #expect(machine.transition(.pressed, now: 1, press: context, release: .init()) == [.notifyNotchSystemOverlay])
        #expect(machine.transition(.released, now: 2, press: context, release: .init()) == [])
        #expect(machine.transition(.none, now: 2, press: .init(), release: .init()) == [])
    }

    @Test func beginAccepted() {
        var machine = Machine()
        var context = Machine.BeginContext()
        context.sessionKindIsIncompatible = true
        context.takeOverIsRunning = true
        let (effects, accepted) = machine.begin(context)
        #expect(accepted)
        #expect(
            effects == [
                .clearMutedNotice, .clearLiveTranscript, .handBackTakeOver, .cancelArmedAdvance,
                .supersedeInFlightToolCalls, .stopCanvasNarration, .noteSessionOpened, .warmOutput,
                .retireIncompatibleSession, .setVoiceState(.listening), .startMicrophone, .startPageContextTask,
                .startHoldToAnnotate,
            ])
    }

    @Test func screenRecordingGateRefuses() {
        var machine = Machine()
        _ = machine.pressed(now: 0, context: .init())
        var context = Machine.BeginContext()
        context.screenRecordingGatePasses = false
        let (effects, accepted) = machine.begin(context)
        #expect(!accepted)
        #expect(effects == [.driveScreenRecordingPermissionFlow, .setVoiceState(.idle)])
        #expect(machine.voiceState == .idle)
    }

    @Test func holdToAnnotateFollowsTheSetting() {
        var machine = Machine()
        var context = Machine.BeginContext()
        context.isScreenHighlightDrawingEnabled = false
        #expect(!machine.begin(context).effects.contains(.startHoldToAnnotate))
    }

    @Test func jobFollowUpTakesThePress() {
        var machine = Machine()
        var context = Machine.BeginContext()
        context.pressTargetsJobFollowUp = true
        let (effects, accepted) = machine.begin(context)
        #expect(accepted)
        #expect(effects == [.routeToJobFollowUp, .startHoldToAnnotate])
    }

    @Test func aShortTapSendsNothing() {
        var machine = Machine()
        _ = machine.pressed(now: 10, context: .init())
        let effects = machine.released(now: 10.49, context: .init())
        #expect(
            effects == [
                .cancelPendingStart, .clearVoiceFollowUpSlug, .resetNotch, .setVoiceState(.idle), .cancelAnnotation,
                .scheduleTransientHide,
            ])
        #expect(machine.voiceState == .idle)
        #expect(!machine.hasPlayedVoiceRecordingStartChimeForCurrentSession)
        #expect(machine.pushToTalkPressStartTime == nil)
    }

    @Test func exactlyHalfASecondSends() {
        var machine = Machine()
        _ = machine.pressed(now: 10, context: .init())
        let effects = machine.released(now: 10.5, context: .init())
        #expect(
            effects == [
                .cancelPendingStart, .finishAnnotation, .playCue(.oneBrainVoiceEnded), .setVoiceState(.processing),
                .onboardingStageHandOff, .startScreenCapture(highResolution: false), .startTranscriptTask,
            ])
        #expect(machine.voiceState == .processing)
    }

    @Test func refusedOrMutePressGoesIdle() {
        var machine = Machine()
        _ = machine.pressed(now: 0, context: .init())
        var context = Machine.ReleaseContext()
        context.pressWasRefused = true
        #expect(machine.released(now: 1, context: context) == [.cancelPendingStart, .finishAnnotation, .setVoiceState(.idle)])
        #expect(machine.voiceState == .idle)

        var other = Machine()
        _ = other.pressed(now: 0, context: .init())
        var noMic = Machine.ReleaseContext()
        noMic.microphoneDidStart = false
        #expect(other.released(now: 1, context: noMic).last == .setVoiceState(.idle))
    }

    @Test func onboardingMayConsumeTheRelease() {
        var machine = Machine()
        _ = machine.pressed(now: 0, context: .init())
        var context = Machine.ReleaseContext()
        context.onboardingConsumesRelease = true
        #expect(machine.released(now: 1, context: context) == [.cancelPendingStart])
    }

    @Test func noBrainSessionFallsToTheRealtimeCommit() {
        var machine = Machine()
        _ = machine.pressed(now: 0, context: .init())
        var context = Machine.ReleaseContext()
        context.isBrainSession = false
        #expect(machine.released(now: 1, context: context) == [.cancelPendingStart, .finishAnnotation, .fallToRealtimeCommit])
    }

    @Test func releaseWithoutAPressDoesNothing() {
        var machine = Machine()
        #expect(machine.released(now: 1, context: .init()) == [])
    }

    @Test func escapeSuppressesTheFollowingRelease() {
        var machine = Machine()
        #expect(machine.escapeWhileHeld() == nil, "nothing held: the chain moves on")
        _ = machine.pressed(now: 0, context: .init())
        #expect(machine.isPushToTalkHeld)
        let effects = machine.escapeWhileHeld()
        #expect(
            effects == [
                .cancelPendingStart, .clearVoiceFollowUpSlug, .resetNotch, .setVoiceState(.idle), .cancelAnnotation,
                .scheduleTransientHide,
            ])
        #expect(machine.voiceState == .idle)
        #expect(machine.released(now: 5, context: .init()) == [], "swallowed")
        #expect(!machine.suppressPushToTalkReleaseAfterEscape, "once")
        #expect(machine.released(now: 6, context: .init()) == [])
    }

    @Test func aNewPressClearsAnEscapeSuppression() {
        var machine = Machine()
        _ = machine.pressed(now: 0, context: .init())
        _ = machine.escapeWhileHeld()
        _ = machine.pressed(now: 1, context: .init())
        #expect(!machine.suppressPushToTalkReleaseAfterEscape)
        #expect(machine.released(now: 2, context: .init()).contains(.startTranscriptTask))
    }

    @Test func cuesAreNamedForHelpiiSound() {
        #expect(VoiceCue.pushToTalkStarted.rawValue == "pushToTalkStarted")
        #expect(VoiceCue.pushToTalkStarted.volume == 0.35)
        #expect(VoiceCue.oneBrainVoiceEnded.volume == 0.35)
        #expect(VoiceCue.couldNotHear.volume == 0.30)
    }

    @Test func routing() {
        let heard = PressOutcome(transcript: "hello", earsFailed: false, heldSeconds: 1)
        #expect(VoiceTurnRouting.route(outcome: heard, isSuperseded: true, jobWindowKeyAge: nil) == .dropSuperseded)
        #expect(VoiceTurnRouting.route(outcome: heard, isSuperseded: false, jobWindowKeyAge: 179) == .sendToJobWindow(transcript: "hello"))
        #expect(VoiceTurnRouting.route(outcome: heard, isSuperseded: false, jobWindowKeyAge: 180) == .submit(transcript: "hello"))
        #expect(VoiceTurnRouting.route(outcome: heard, isSuperseded: false, jobWindowKeyAge: nil) == .submit(transcript: "hello"))
    }
}

/// Audit fixes for the press end. Over fakes: they prove the logic, not the real recognizer's errors.
@Suite("Press end")
@MainActor
struct PressEndFixTests {
    @Test func aChunkThatArrivesDuringTheSettleReachesTheEarsAndThePressAudio() async {
        let rig = PressRig()
        rig.box.next = EarsResult(transcript: "hello")
        rig.session.begin(EarsRequest())
        rig.clock.advance(1)
        var levels: [Double] = []
        rig.session.onLevel = { levels.append($0) }
        rig.sleeper.onSleep = { seconds in
            if seconds == PressEndPolicy.muteSettleSeconds { rig.session.microphoneChunk(chunk(level: 0.5)) }
        }
        let ears = rig.ears
        _ = await rig.session.end()
        #expect(ears.appended.count == 1)
        #expect(rig.session.pressAudio.count == chunk(level: 0.5).count)
        #expect(levels == [0], "The meter stays at zero after the stop")
    }

    @Test func aChunkAfterTheSettleIsDropped() async {
        let rig = PressRig()
        rig.session.begin(EarsRequest())
        rig.clock.advance(1)
        let ears = rig.ears
        _ = await rig.session.end()
        rig.session.microphoneChunk(chunk(level: 0.5))
        #expect(ears.appended.isEmpty)
    }

    @Test func aFailedEarsStartEndsAsAFailureAtOnceAndTriesTheFallback() async {
        struct Fallback: EarsFallback {
            func transcribe(wav: Data, language: String?) async throws -> String { "from the file" }
        }
        final class Throwing: SpeechEars {
            var onPartial: ((String) -> Void)?
            var finished = false
            func start() throws { throw AppleSpeechEarsError.noRecognizer }
            func append(pcm16 data: Data) {}
            func finish() async -> EarsResult {
                finished = true
                return EarsResult(transcript: "")
            }
            func cancel() {}
        }
        let ears = Throwing()
        let clock = ManualVoiceClock(100)
        let mic = FakeMicBackend()
        let telemetry = TelemetryRecorder()
        let session = BrainPressSession(
            microphone: MicrophoneCapture(backend: mic, clock: clock, timer: ManualTimer(), telemetry: telemetry.telemetry), makeEars: { _ in ears },
            fallback: Fallback(), availableDevices: { [] }, clock: clock, sleeper: RecordingSleeper(clock: clock), scheduler: ManualVoiceScheduler(clock: clock),
            preferences: VoicePreferences(defaults: UserDefaults(suiteName: "voicekit.tests.\(UUID().uuidString)")!), telemetry: telemetry.telemetry, hop: inlineHop)
        session.begin(EarsRequest())
        mic.deliver(Data(count: 4800))
        session.microphoneChunk(chunk(level: 0.5))
        clock.advance(1)
        let outcome = await session.end()
        #expect(outcome.earsFailed)
        #expect(outcome.transcript == "from the file")
        #expect(!ears.finished, "No wait for a transcriber that never ran")
    }

    @Test func noSpeechIsAnEmptyResultNotAFailure() {
        #expect(AppleSpeechSession.isNoSpeech(domain: "kAFAssistantErrorDomain", code: 1110))
        #expect(AppleSpeechSession.isNoSpeech(domain: "kAFAssistantErrorDomain", code: 203))
        #expect(!AppleSpeechSession.isNoSpeech(domain: "kAFAssistantErrorDomain", code: 1101))
        #expect(!AppleSpeechSession.isNoSpeech(domain: "other", code: 1110))
        var session = AppleSpeechSession()
        #expect(session.noSpeech() == [.deliver("")])
        #expect(session.noSpeech().isEmpty)
        var late = AppleSpeechSession()
        _ = late.result(text: "partial", isFinal: false)
        #expect(late.noSpeech() == [.deliver("partial")])
    }
}
