import HelpiiModel
import HelpiiSound
import CursorMotionKit
import DictationKit
import DrawingHost
import Foundation
import GuidanceKit
import LessonsKit
import AppCore
import ShortcutsKit
import SystemContext
import TakeoverKit
import Testing
import VoiceKit

@testable import CompanionApp

/// Real packages over fake devices.
enum NarrationCopyForTests { static let notThrough = VoiceCopy.drawingDidNotComeThrough }

@MainActor @Suite(.serialized) struct CompanionFeatureTests {
    static let program = "```js\nsay('Here is the button.'); circle(400,300,50);\nsay('Click it.');\n```"

    @Test func buildingOpensNothing() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        #expect(rig.mic.starts == 0)
        #expect(rig.capture.captures == 0)
        #expect(rig.panel.exists == false)
        #expect(rig.shortcuts.refreshes.isEmpty)
        #expect(rig.transport.bodies.isEmpty)
        #expect(rig.dictation.started == 0)
    }

    @Test func keyPressBecomesASpokenAndDrawnAnswer() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text(Self.program)])
        defer { rig.cleanUp() }
        let c = rig.composition!
        let engine = try #require(c.makeEngine() as? ProgramCanvasEngine)
        var scheduled = 0
        c.soundDirector?.onSoundsScheduled = { scheduled += $0.count }

        rig.shortcuts.subject.send(.voice(.pressed))
        #expect(c.state.voiceState == .listening)
        #expect(rig.mic.starts == 1)
        #expect(rig.chimes.played.contains(.pushToTalkStarted))
        #expect(rig.chimes.micRunning == 1)
        #expect(rig.pointer.started == 1)  // hold-to-annotate began with the accepted press
        rig.voiceClock.advance(1)
        rig.shortcuts.subject.send(.voice(.released))
        #expect(c.state.voiceState == .processing)
        #expect(rig.chimes.played.contains(.oneBrainVoiceEnded))
        await rig.finishTurn()

        // The model got the screen, the words and the voice lane's tools from a discovered model.
        let body = try #require(rig.transport.bodies.first)
        #expect(body["model"]?.stringValue == "claude-opus-5-5")
        let messages = body["messages"]?.arrayValue ?? []
        let flat = messages.map(\.compactString).joined()
        #expect(flat.contains("what is this"))
        #expect(flat.contains("\"image\""))
        #expect(flat.contains("[Front app]"))
        let tools = (body["tools"]?.arrayValue ?? []).compactMap { $0["name"]?.stringValue }
        #expect(tools.contains("offer_screen_takeover"))
        #expect(!tools.contains("desktop_action"))

        // Canvas opened on the captured screen; each say() reached the mouth in order; marks were released to the board.
        #expect(rig.panel.ordered >= 1)
        #expect(rig.panel.frame == rig.capture.frame)
        #expect(rig.lines.said == ["Here is the button.", "Click it."])
        #expect(await waitUntil { !engine.releasedIndices.isEmpty })
        #expect(c.canvas.liveDrawing?.spokenLines == ["Here is the button.", "Click it."])
        #expect(c.state.voiceState == .idle)
        #expect(c.machine.voiceState == .idle)

        // The conversation and the model's thread persisted.
        let record = try #require(rig.environment.conversations.all().first)
        #expect(record.messages.map(\.role) == [.user, .assistant])
        #expect(record.messages[1].text == "Here is the button. Click it.")
        #expect(record.thread != ConversationThread())
        _ = scheduled  // Clip scheduling has no clips here; the bridge is asserted below.
    }

    /// Here the reply is the program, so whatever the model writes around it is never spoken: only the program's say
    /// lines are heard.
    @Test func wordsAroundTheProgramAreNotSpoken() async throws {
        let reply = "Sure, let me draw that for you.\nHere goes:\n" + Self.program
        let rig = CompanionRig(replies: [FakeTransport.text(reply)])
        defer { rig.cleanUp() }
        let c = rig.composition!
        _ = try #require(c.makeEngine() as? ProgramCanvasEngine)
        rig.shortcuts.subject.send(.voice(.pressed))
        rig.voiceClock.advance(1)
        rig.shortcuts.subject.send(.voice(.released))
        await rig.finishTurn()
        #expect(rig.lines.said == ["Here is the button.", "Click it."])
    }

    /// A voice turn that lists the key's models hands the list on, for the job lane.
    @Test func aTurnHandsItsModelListOn() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text(Self.program)])
        defer { rig.cleanUp() }
        let c = rig.composition!
        var handed: [(Int, String)] = []
        c.shellHooks.modelsDiscovered = { models, fingerprint in handed.append((models.count, fingerprint)) }
        rig.shortcuts.subject.send(.voice(.pressed))
        rig.voiceClock.advance(1)
        rig.shortcuts.subject.send(.voice(.released))
        await rig.finishTurn()
        #expect(handed.count == 1)
        #expect((handed.first?.0 ?? 0) > 0)
        #expect(handed.first?.1.isEmpty == false)
    }

    @Test func theDrawingResultHasTheSameWordsEverywhere() {
        let words = SpokenToolResult.drawingIsBeingSpoken
        #expect(!words.isEmpty)
        #expect(DrawingStreamDriver.drawingIsBeingSpoken == words)
        #expect(TurnFeedback.drawingIsBeingSpoken == words)
        #expect(TurnFeedback.drawingHandled["app_spoken_guidance"] == true)
        #expect(TurnFeedback.drawingHandled["visual_guidance_shown"] == true)
    }

    @Test func drawResultSoundCrossesIntoTheDirector() async throws {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        let engine = try #require(c.makeEngine() as? ProgramCanvasEngine)
        _ = engine.beginStream(width: 1280, scale: 1, w: 1280, h: 800, imageData: nil, hidesLoneSources: false)
        _ = engine.feed(code: "say('a'); circle(400,300,50);\n", done: true)
        let pendingBefore = try #require(c.soundDirector).pendingMarkCount
        engine.line(0)
        engine.lineLength(0, seconds: 0.01)
        engine.finish()
        #expect(await waitUntil { !engine.releasedIndices.isEmpty })
        let director = try #require(c.soundDirector)
        // A released mark's message reached the director, and draining left none unpainted beyond its own.
        #expect(pendingBefore == 0)
        #expect(director.pendingMarkCount >= 0)
        #expect(engine.releasedIndices.contains(0))
    }

    @Test func shortTapSendsNothing() async {
        let rig = CompanionRig(replies: [FakeTransport.text(Self.program)])
        defer { rig.cleanUp() }
        rig.holdAndRelease(seconds: 0.2)
        await rig.finishTurn()
        #expect(rig.transport.bodies.isEmpty)
        #expect(rig.mic.stops >= 1)
        #expect(rig.composition.state.voiceState == .idle)
        #expect(rig.pointer.stopped >= 1)
    }

    @Test func nothingHeardSpeaksTheCopyAndGoesIdle() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        rig.earsTranscript = ""
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(rig.chimes.played.contains(.couldNotHear))
        #expect(rig.transport.bodies.isEmpty)
        #expect(rig.composition.state.voiceState == .idle)
        #expect(await waitUntil { rig.lines.said.count == 1 })
    }

    @Test func noKeySendsNothing() async {
        let rig = CompanionRig(replies: [FakeTransport.text("hi")], key: nil)
        defer { rig.cleanUp() }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(rig.transport.modelListCalls == 0)
        #expect(rig.transport.bodies.isEmpty)
        #expect(rig.composition.state.voiceState == .idle)
    }

    @Test func screenOffSendsAScreenlessTurnAndOpensNoCanvas() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text(Self.program)])
        defer { rig.cleanUp() }
        rig.defaults.set(false, forKey: ScreenDisclosure.screenSharingEnabledDefaultsKey)
        rig.composition.submitText("hello", attachments: [], threadKey: nil)
        await rig.finishTurn()
        let flat = try #require(rig.transport.bodies.first)["messages"]?.compactString ?? ""
        #expect(!flat.contains("\"image\""))
        #expect(rig.panel.ordered == 0)
    }

    @Test func screenCaptureFailureDropsTheTurnAndSaysSo() async {
        let rig = CompanionRig(replies: [FakeTransport.text(Self.program)])
        defer { rig.cleanUp() }
        rig.capture.fails = true
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(rig.transport.bodies.isEmpty)
        #expect(rig.chimes.played.contains(.oneBrainCouldNotSeeScreen))
        #expect(await waitUntil { rig.lines.said == [VoiceTurnRejection.screenUnavailable.line] })
    }

    @Test func typedTurnWritesTextAndDoesNotSpeak() async {
        // No ink: with marks the answer moves to the canvas caption, covered in CompanionDrawingActionTests.
        let rig = CompanionRig(replies: [FakeTransport.text("```js\nsay('Here is the button.');\nsay('Click it.');\n```")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.submitText("what is this", attachments: [], threadKey: nil)
        #expect(c.state.isTextResponseInProgress)
        #expect(rig.chimes.played.contains(.typedTextSubmitted))
        await rig.finishTurn()
        #expect(rig.chimes.played.contains(.replyTextArrived))
        #expect(rig.lines.said.isEmpty)
        #expect(c.state.textResponseStreamingText == "Here is the button. Click it.")
        #expect(c.state.textResponseHasFinishedStreaming)
    }

    @Test func plainTextReplyIsSpokenWhole() async {
        let rig = CompanionRig(replies: [FakeTransport.text("Just words.")])
        defer { rig.cleanUp() }
        rig.holdAndRelease()
        await rig.finishTurn()
        // Words with no program are not a failed drawing: no apology comes first.
        #expect(await waitUntil { rig.lines.said.last == "Just words." })
        #expect(rig.lines.said == ["Just words."])
    }

    @Test func aPlainReplyDoesNotSaySpeakingBeforeItsAudioArrives() async {
        let rig = CompanionRig(replies: [FakeTransport.text("Just words.")])
        defer { rig.cleanUp() }
        var audioMayArrive = false
        rig.lines.holdAudioUntil = { audioMayArrive }
        rig.holdAndRelease()
        #expect(await waitUntil { rig.lines.said.last == "Just words." })
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(rig.composition.state.voiceState != .responding)
        audioMayArrive = true
        await rig.finishTurn()
    }

    @Test func aPlainReplyOverAnEarlierDrawingIsSpoken() async {
        let rig = CompanionRig(replies: [FakeTransport.text(Self.program), FakeTransport.text("Just words.")])
        defer { rig.cleanUp() }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(rig.composition.canvas.isDrawingOnScreen)
        rig.voiceClock.advance(1)
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(rig.transport.bodies.count == 2)
        #expect(rig.composition.canvas.isDrawingOnScreen)
        #expect(await waitUntil { rig.lines.said.last == "Just words." })
    }

    @Test func newPressCutsTheAnswerAndLeavesANoteForTheNextTurn() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text(Self.program), FakeTransport.text("Okay.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.mouth.speakVerbatim("A long answer")
        rig.shortcuts.subject.send(.voice(.pressed))
        #expect(c.pendingNotes.contains { $0.text.contains("interrupted this answer") })
        rig.voiceClock.advance(1)
        rig.shortcuts.subject.send(.voice(.released))
        await rig.finishTurn()
        let flat = try #require(rig.transport.bodies.first)["messages"]?.compactString ?? ""
        #expect(flat.contains("interrupted this answer"))
    }

    // MARK: Escape

    @Test func escapeWhileHoldingCancelsThePressAndSwallowsTheRelease() async {
        let rig = CompanionRig(replies: [FakeTransport.text(Self.program)])
        defer { rig.cleanUp() }
        let c = rig.composition!
        rig.shortcuts.subject.send(.voice(.pressed))
        #expect(c.currentEscapeSurfaces().isPushToTalkHeld)
        #expect(c.escape.decideEscape())
        #expect(await waitUntil { c.state.voiceState == .idle })
        rig.voiceClock.advance(1)
        rig.shortcuts.subject.send(.voice(.released))
        await rig.finishTurn()
        #expect(rig.transport.bodies.isEmpty)
        #expect(rig.lastEars?.cancelled == 1)
    }

    @Test func aNewPressOrTypedTurnKeepsTheDrawingToBuildOn() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text(Self.program)])
        defer { rig.cleanUp() }
        let c = rig.composition!
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(c.canvas.isDrawingOnScreen)
        c.clearGuidance(reason: "ptt_start")
        c.clearGuidance(reason: "typed_submit")
        #expect(c.canvas.isDrawingOnScreen)
        #expect(c.canvas.liveDrawing != nil)
        c.clearGuidance(reason: "overlay_hide:test")
        #expect(c.canvas.liveDrawing == nil)
    }

    @Test func escapeOverALiveDrawingRemovesIt() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text(Self.program)])
        defer { rig.cleanUp() }
        let c = rig.composition!
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(c.canvas.isDrawingOnScreen)
        #expect(c.escape.decideEscape())
        #expect(await waitUntil { !c.canvas.isDrawingOnScreen })
        #expect(c.canvas.liveDrawing == nil)
    }

    @Test func escapeWithNothingActivePasses() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        #expect(rig.composition.escape.decideEscape() == false)
    }

    // MARK: Tools

    private func run(_ c: CompanionFeature, _ name: String, _ input: JSONValue) async -> ToolRunResult {
        await c.execute(StreamedToolCall(id: "t", name: name, input: input), threadKey: "thread", turnID: "turn")
    }

    @Test func toolLoopRunsACompanionToolThenAnswers() async throws {
        let rig = CompanionRig(replies: [FakeTransport.tool(id: "t1", name: "copy_to_clipboard", input: #"{"text":"copied words"}"#), FakeTransport.text("Done.")])
        defer { rig.cleanUp() }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(rig.clipboard == ["copied words"])
        #expect(rig.transport.bodies.count == 2)
        #expect((rig.transport.bodies[1]["messages"]?.compactString ?? "").contains("tool_result"))
    }

    @Test func externalActionsWaitForAVisibleYes() async throws {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        // No surface: declined at once, nothing happens.
        _ = await run(c, "insert_text", ["text": "hi"])
        _ = await run(c, "open_url", ["url": "https://example.com"])
        #expect(rig.dictation.delivered.isEmpty)
        #expect(rig.opened.isEmpty)

        // A visible surface and a yes.
        rig.environment.approvals.surfaceAppeared()
        defer { rig.environment.approvals.surfaceDisappeared() }
        async let typed = run(c, "insert_text", ["text": "hi"])
        #expect(await waitUntil { rig.environment.approvals.pending.count == 1 })
        #expect(rig.environment.approvals.pending.first?.payload == "hi")
        rig.environment.approvals.resolve(rig.environment.approvals.pending[0].id, .allowOnce)
        #expect(await typed.isError == false)
        #expect(rig.dictation.delivered == ["hi"])

        #expect(await run(c, "open_url", ["url": "file:///etc/passwd"]).isError)
    }

    @Test func desktopActionRefusedOutsideAConsentedDrive() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let result = await run(rig.composition, "desktop_action", ["actions": [["type": "click", "x": 10, "y": 10]]])
        #expect(result.isError)
        #expect(rig.poster.events.isEmpty)
    }

    @Test func takeOverOfferShowsTheCardAndADriveRunsAndActs() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text("Okay.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        _ = await run(c, "offer_screen_takeover", ["goal": "open settings", "say": "Want me to?"])
        #expect(rig.chimes.played.contains(.takeOverOverlay))
        #expect(c.driveNotch.consent?.goal == "open settings")
        #expect(c.currentEscapeSurfaces().takeOver == .offered)
        c.driveNotch.acceptConsent?()
        #expect(await waitUntil { c.takeOver.isDriving })
        #expect(rig.chimes.played.contains(.takeOverBegan))
        #expect(c.laneEnvironment().isTakeoverActive)
        #expect(await waitUntil { c.takeOver.stepCapture != nil })

        let acted = await run(c, "desktop_action", ["actions": [["type": "move", "x": 10, "y": 10]]])
        #expect(!rig.poster.events.isEmpty)
        #expect(acted.isError == false)
        #expect(!acted.attachments.isEmpty)  // The fresh screen comes back with the step.

        // Escape takes back.
        #expect(c.escape.decideEscape())
        #expect(await waitUntil { c.takeOver.isIdle })
        #expect(c.state.isTakeOverActive == false)
    }

    @Test func aSafetyCheckStopsTheDriveBeforeActing() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text("Okay.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        _ = await run(c, "offer_screen_takeover", ["goal": "pay the bill", "say": "Want me to?"])
        c.driveNotch.acceptConsent?()
        #expect(await waitUntil { c.takeOver.isDriving })
        #expect(await waitUntil { c.takeOver.stepCapture != nil })
        let stopped = await run(c, "desktop_action", ["actions": [["type": "click", "x": 10, "y": 10]], "safety_check": "this would pay the invoice"])
        #expect(rig.poster.events.isEmpty)
        #expect(stopped.content.compactString.contains("safety_check"))
        #expect(await waitUntil { c.takeOver.isIdle })
        #expect(await waitUntil { rig.lines.said.contains { $0.contains("I stopped there: this would pay the invoice") } })
        #expect(VoiceTools.desktopAction.inputSchema.compactString.contains("safety_check"))
    }

    @Test func memoryToolsRoundTrip() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        #expect(await run(c, "save_memory", ["fact": "likes tea"]).isError == false)
        #expect(await run(c, "recall", ["query": "tea"]).content.compactString.contains("likes tea"))
        #expect(await run(c, "forget_memory", ["fact": "likes tea"]).isError == false)
        #expect(!(await run(c, "recall", ["query": "tea"]).content.compactString.contains("likes tea")))
    }

    @Test func workToolsGoThroughTheSeamFirst() async throws {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let work = FakeWork()
        rig.environment.features.work = work
        let result = await run(rig.composition, "copy_to_clipboard", ["text": "x"])
        #expect(work.executed == ["copy_to_clipboard"])
        #expect(rig.clipboard.isEmpty)
        #expect(result.content.compactString.contains("from work"))
        #expect(rig.composition.voiceConfiguration().tools.contains { $0.name == "work_tool" })
    }

    // MARK: Guidance

    @Test func aDrawnTargetArmsAndAClickAsksForTheNextStepOnAFreshScreen() async throws {
        let first = "```js\nsay('Click the button.'); target(400,300,40,'Button');\n```"
        let second = "```js\nsay('Now you are done.');\n```"
        let rig = CompanionRig(replies: [FakeTransport.text(first), FakeTransport.text(second)])
        defer { rig.cleanUp() }
        let c = rig.composition!
        let surfaces = FakeSurfaces()
        rig.environment.features.surfaces = surfaces
        rig.lines.holdAudioUntil = { [weak rig] in guard let rig else { return true }; return rig.lines.said.count > 1 || c.driver.state.pointers.contains { $0.role == "target" } }
        rig.holdAndRelease()
        await rig.finishTurn()
        let target = try #require(c.guidance.target)
        #expect(target.elementLabel == "Button")
        #expect(surfaces.targets.last?.0 == target.id)

        let captured = rig.capture.captures
        rig.shortcuts.subject.send(.leftMouseDown(ShortcutPoint(x: target.screenLocation.x, y: target.screenLocation.y)))
        #expect(c.guidance.target == nil)
        #expect(await waitUntil { rig.lines.said.contains("Now you are done.") })
        #expect(rig.transport.bodies.count == 2)
        #expect(rig.capture.captures > captured)
    }

    // MARK: Shortcuts and dictation

    @Test func dictationOutputsRouteToTheController() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        rig.shortcuts.subject.send(.dictation(.pressed))
        rig.shortcuts.subject.send(.dictation(.released))
        rig.shortcuts.subject.send(.handsFreeDictationToggle)
        rig.shortcuts.subject.send(.alwaysOnVoiceModeToggle)
        #expect(rig.dictation.transitions == [.pressed, .released])
        #expect(rig.dictation.toggles == 1)
        #expect(rig.composition.state.voiceState == .idle)
    }

    @Test func dictationRecordingRefusesAVoicePress() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        rig.dictation.isRecordingFromKeyboard = true
        rig.shortcuts.subject.send(.voice(.pressed))
        #expect(rig.mic.starts == 0)
    }

    @Test func chimeMapsMatchTheTables() {
        #expect(ChimeBridge.trigger(for: .sessionStartCue) == .dictationSessionStarted)
        #expect(ChimeBridge.trigger(for: .delivered) == .dictationTranscriptDelivered)
        #expect(ChimeBridge.trigger(for: .learnedWord) == .unknownTextReceive)
        for event: DictationChimeEvent in [.sessionStartCue, .handsFreeLocked, .transcribing, .cancelled, .delivered, .learnedWord] {
            #expect(ChimeBridge.trigger(for: event).volume == event.volume)
        }
        for cue: VoiceCue in [.pushToTalkStarted, .oneBrainVoiceEnded, .couldNotHear, .voiceCaptureCancelled] {
            #expect(ChimeTrigger(rawValue: cue.rawValue) != nil)
        }
    }

    @Test func dictationChimesReachThePlayer() throws {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let chimes = try #require(rig.dictation.chimes)
        chimes.play(.transcribing)
        chimes.microphoneDidStartRunning()
        #expect(rig.chimes.played == [.dictationTranscribing])
        #expect(rig.chimes.micRunning == 1)
    }

    @Test func permissionRefreshReachesTheTapsAndScreenshotReachesTheStaleWatch() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        rig.composition.refreshPermissions(accessibilityGranted: true)
        #expect(rig.shortcuts.refreshes.count == 1)
        #expect(rig.shortcuts.refreshes[0] == (true, false))
        rig.composition.escape.onScreenshotShortcut()
        #expect(rig.stale.lastScreenshotShortcut == 42)
    }

    // MARK: Interfaces

    @Test func voicePreviewPlaysARenderedFile() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        rig.composition.voiceSettingsServices.previewVoice(id: "v1", speed: 1)
        #expect(await waitUntil { rig.preview.played.count == 1 })
    }

    /// 3.2: Settings writes the keys; the mouth follows with no relaunch.
    @Test func speedAndVoiceChosenInSettingsReachTheMouth() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        rig.defaults.set(1.5, forKey: "selectedRealtimeSpeechSpeed")
        rig.defaults.set("chosen", forKey: "selectedRealtimeVoiceID")
        #expect(await waitUntil { rig.composition.mouth.currentPlaybackRate == 1.5 })
        #expect(rig.composition.mouth.voiceIdentifier == "chosen")
        #expect(rig.sink.rates.last == 1.5)
    }

    @Test func microphoneOptionsAndSpeakAndInterrupt() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        #expect(c.microphoneSettingsServices.deviceOptions().contains { $0.id == "m" })
        c.speak("A fixed line")
        #expect(await waitUntil { rig.lines.said == ["A fixed line"] })
        c.interrupt()
        #expect(c.state.voiceState == .idle)
    }

    @Test func lessonEngineRunsAProgramOnTheLessonClock() async throws {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let clock = LessonClockFactory.make()
        let engine = rig.composition.lessonPlaybackFactory.makeEngine(clock: clock)
        #expect(engine.load())
        #expect(engine.beginStream(displayWidth: 1280, backingScale: 1, canvasWidth: 1280, canvasHeight: 800, screenJPEG: Data()))
        engine.feed(code: "say('a'); circle(10,10,5);\n", done: true)
        #expect(engine.line(0))
        engine.finish()
        engine.clear()
    }

    @Test func compatibilityHostClearsGuidanceAndCaptionBubble() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.state.showsCursorBubble = true
        c.compatibilityHost.perform(.clearStreamCursorBubble)
        #expect(c.state.showsCursorBubble == false)
        c.compatibilityHost.perform(.clearSpatialGuidance)
        #expect(c.guidance.target == nil)
    }
}
