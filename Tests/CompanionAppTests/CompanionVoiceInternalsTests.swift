import HelpiiModel
import CursorMotionKit
import DictationKit
import DrawingHost
import Foundation
import AppCore
import Testing
import VoiceKit

@testable import CompanionApp

/// The voice path through the Companion over fakes. These prove the wiring. Nothing here is real audio, recognition or a permission prompt.
@MainActor @Suite(.serialized) struct CompanionVoiceInternalsTests {
    private func program(_ code: String) -> String { "```js\n\(code)\n```" }

    @MainActor final class FakeSpeechAuthorization: SpeechAuthorizing {
        var status: SpeechAuthorizationStatus
        var requests = 0
        init(_ status: SpeechAuthorizationStatus) { self.status = status }
        func request() { requests += 1 }
    }

    // MARK: Speech Recognition permission

    @Test func aFreshPressAsksForSpeechRecognition() async {
        let speech = FakeSpeechAuthorization(.notDetermined)
        let rig = CompanionRig(replies: []) { $0.speechAuthorization = speech }
        defer { rig.cleanUp() }
        rig.composition.startMicrophone()
        #expect(speech.requests == 1)
    }

    @Test func aGrantedPressAsksNothing() async {
        let speech = FakeSpeechAuthorization(.authorized)
        let rig = CompanionRig(replies: []) { $0.speechAuthorization = speech }
        defer { rig.cleanUp() }
        rig.composition.startMicrophone()
        #expect(speech.requests == 0)
    }

    @Test func aRefusedPressSaysWhereToTurnItOn() async {
        let speech = FakeSpeechAuthorization(.refused)
        let surfaces = FakeSurfaces()
        let rig = CompanionRig(replies: []) { $0.speechAuthorization = speech }
        defer { rig.cleanUp() }
        rig.environment.features.surfaces = surfaces
        rig.composition.startMicrophone()
        #expect(speech.requests == 0)
        #expect(surfaces.notices.contains { $0.text.contains("Speech Recognition") })
    }

    // MARK: Speed and voice

    @Test func theStoredSpeedReachesThePlayerAtLaunch() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        #expect(rig.sink.rates == [1])
    }

    @Test func aChangedSpeedAndVoiceApplyWithoutRelaunch() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        rig.defaults.set(1.5, forKey: VoiceDefaultsKey.selectedSpeechSpeed)
        rig.defaults.set("voice.b", forKey: VoiceDefaultsKey.selectedVoice)
        #expect(await waitUntil { rig.sink.rates.last == 1.5 })
        #expect(c.mouth.currentPlaybackRate == 1.5)
        c.say("Hello there.")
        #expect(await waitUntil { rig.lines.said == ["Hello there."] })
        #expect(rig.lines.voices == ["voice.b"])
        #expect(await waitUntil { c.mouth.completedResponseCount == 1 })
        // Written at 1x, played at 1.5x: the length matches what plays.
        #expect(abs(c.mouth.lastCompletedResponseAudioSeconds - 0.02 / 1.5) < 0.001)
    }

    // MARK: The line clock on the running path

    @Test func aPressSpeaksNoFiller() async {
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('The answer.');"))])
        defer { rig.cleanUp() }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(rig.lines.said == ["The answer."])
    }

    @Test func aDeadSynthesizerIsReplacedAndLineOneRetried() async {
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('The answer.');"))])
        defer { rig.cleanUp() }
        rig.lines.silentLines = 1
        let client = rig.composition.mouth.clientGeneration
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(rig.lines.said == ["The answer.", "The answer."])
        #expect(rig.composition.mouth.clientGeneration == client + 1)
    }

    @Test func theNarrationVoiceDrainsOnTheSinksBuffers() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        rig.sink.outstandingBufferCount = 3
        #expect(rig.composition.narrationVoice.pendingCount == 0)
        #expect(rig.composition.narrationVoice.drainingCount == 3)
    }

    @Test func aStaleCutLeavesTheCurrentLinePlayingAndCutsTheNextAtItsStart() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.narrationVoice.cut()
        #expect(rig.sink.stops == 0, "The line in progress finishes")
        c.say("The next line.")
        #expect(await waitUntil { rig.sink.stops == 1 })
    }

    @Test func anOldCutDoesNotReachALaterLine() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.narrationVoice.cut()
        rig.voiceClock.advance(DroppedLineCut.deadlineSeconds + 1)
        c.say("A later line.")
        #expect(await waitUntil { c.mouth.playbackBeganCount == 1 })
        try? await Task.sleep(nanoseconds: 20_000_000)
        #expect(rig.sink.stops == 0)
    }

    // MARK: Ears

    @Test func theEarsGetTheDictationLanguageAndTheDictionary() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        rig.defaults.set(["fr"], forKey: VoiceDefaultsKey.selectedLanguageCodes)
        rig.defaults.set("Zed, Helpii", forKey: DictationDefaultsKey.customWords)
        var request = c.earsRequest()
        // With Dictation on automatic, one picked voice language is the one listened for.
        #expect(request.language == "fr")
        #expect(request.languages == ["fr"])
        #expect(request.keyterms == DictationCustomVocabulary.parse("Zed, Helpii"))
        rig.defaults.set(["fr", "ur"], forKey: VoiceDefaultsKey.selectedLanguageCodes)
        #expect(c.earsRequest().language == nil, "Several languages: no local equivalent of multi")
        #expect(c.earsRequest().languages == ["fr", "ur"])
        rig.defaults.set(false, forKey: DictationDefaultsKey.autoDetect)
        rig.defaults.set("de", forKey: DictationDefaultsKey.language)
        request = c.earsRequest()
        #expect(request.language == "de")
    }

    // MARK: Bluetooth hold

    @Test func theHoldFollowsTheVoiceState() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.startMicrophone()
        c.state.voiceState = .processing
        var status = c.press.replyStatus()
        #expect(status.replyStarted && status.audioIsPlaying, "Thinking keeps the hold")
        c.state.voiceState = .responding
        status = c.press.replyStatus()
        #expect(status.replyStarted && status.audioIsPlaying)
        c.state.voiceState = .idle
        status = c.press.replyStatus()
        #expect(!status.replyStarted, "Idle with no reply: the 20 s rule")
        c.say("A reply.")
        #expect(await waitUntil { c.mouth.audioArrivedCount == 1 })
        status = c.press.replyStatus()
        #expect(status.replyStarted && !status.audioIsPlaying, "Idle after a reply: the 5 s rule")
    }

    // MARK: Held opens

    @Test func anOpenHeldForAPointingAnswerRunsAfterItIsTold() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        let call = StreamedToolCall(id: "o", name: "open_url", input: ["url": "https://a.example"], rawInput: #"{"url":"https://a.example"}"#)
        let held = c.holdUntilDrawingTold(call)
        #expect(held.content["status"]?.stringValue == "queued")
        #expect(rig.opened.isEmpty)
        rig.environment.approvals.surfaceAppeared()
        defer { rig.environment.approvals.surfaceDisappeared() }
        let generation = c.state.turnGeneration
        let task = Task { await c.runHeldOpens(generation: generation, threadKey: "t", turnID: "turn") }
        #expect(await waitUntil { rig.environment.approvals.pending.count == 1 })
        rig.environment.approvals.resolve(rig.environment.approvals.pending[0].id, .allowOnce)
        await task.value
        #expect(rig.opened == [URL(string: "https://a.example")!])
        #expect(c.voiceExtras.heldOpens.isEmpty)
    }

    /// Through the real turn: text and the call in one response, as the voice prompt asks of a pointing answer.
    @Test func aPointingAnswerGetsAQueuedResultAndTheOpenRunsAfterTheNarration() async throws {
        let text = program("say('Look here.'); point(100,100); say('Done.');")
        let reply = FakeTransport.sse([FakeTransport.start] + [
            ["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]],
            ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": .string(text)]],
            ["type": "content_block_stop", "index": 0],
            ["type": "content_block_start", "index": 1, "content_block": ["type": "tool_use", "id": "o", "name": "open_url", "input": [:]]],
            ["type": "content_block_delta", "index": 1, "delta": ["type": "input_json_delta", "partial_json": #"{"url":"https://a.example"}"#]],
            ["type": "content_block_stop", "index": 1],
        ] + FakeTransport.stop("tool_use"))
        let rig = CompanionRig(replies: [reply, FakeTransport.text("")])
        defer { rig.cleanUp() }
        rig.environment.approvals.surfaceAppeared()
        defer { rig.environment.approvals.surfaceDisappeared() }
        rig.holdAndRelease()
        try #require(await waitUntil { rig.transport.bodies.count == 2 })
        #expect(rig.transport.bodies[1].compactString.contains("queued"))
        #expect(rig.opened.isEmpty)
        try #require(await waitUntil { rig.environment.approvals.pending.count == 1 })
        #expect(rig.lines.said == ["Look here.", "Done."], "The lines were told before the open asks")
        rig.environment.approvals.resolve(rig.environment.approvals.pending[0].id, .allowOnce)
        await rig.finishTurn()
        #expect(rig.opened == [URL(string: "https://a.example")!])
    }

    /// Through the real turn and a real cancel, after a line was heard.
    @Test func aCutTurnLeavesItsWordsInTheThreadForTheNextRequest() async throws {
        let rig = CompanionRig(replies: [FakeTransport.tool(id: "w", name: "work_tool", input: "{}"), FakeTransport.text("Next.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        let work = BlockingWork()
        rig.environment.features.work = work
        rig.holdAndRelease()
        #expect(await waitUntil { work.isRunning })
        c.pendingNotes.append(ContextNote(prefix: "[App]", body: String(VoiceCopy.userCutOffNote.dropFirst("[App] ".count))))
        let old = c.turnTask
        old?.cancel()
        work.release()
        await old?.value
        let thread = c.loadRecord(threadKey: c.currentThreadKey).thread
        #expect(thread.unresolvedToolUseIDs.isEmpty, "The next request is not a 400")
        #expect(c.pendingNotes.contains { $0.text.contains("cut this answer off") })
    }

    @Test func aHeldOpenIsDroppedWhenTheTurnMovedOn() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        let call = StreamedToolCall(id: "o", name: "open_url", input: ["url": "https://a.example"], rawInput: "{}")
        _ = c.holdUntilDrawingTold(call)
        let generation = c.state.turnGeneration
        c.state.beginTurn()
        await c.runHeldOpens(generation: generation, threadKey: "t", turnID: "turn")
        #expect(rig.opened.isEmpty)
    }

    @Test func aFailedHeldOpenComesBackAsAnAfterAnswerNote() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        let call = StreamedToolCall(id: "o", name: "open_url", input: ["url": "ftp://a.example"], rawInput: "{}")
        _ = c.holdUntilDrawingTold(call)
        await c.runHeldOpens(generation: c.state.turnGeneration, threadKey: "t", turnID: "turn")
        c.flushDrawingActionLines(typed: true)
        #expect(c.pendingNotes.contains { $0.text.hasPrefix("[App] Once your answer had been spoken, this failed: open_url needs") })
    }

    // MARK: Attachments

    private func writeImage(_ rig: CompanionRig, name: String) throws -> URL {
        try FileManager.default.createDirectory(at: rig.folder, withIntermediateDirectories: true)
        let url = rig.folder.appendingPathComponent(name)
        try tinyJPEG().write(to: url)
        return url
    }

    private func userBlocks(_ rig: CompanionRig) -> [JSONValue] {
        guard case .array(let messages)? = rig.transport.bodies.first?["messages"] else { return [] }
        return messages.flatMap { message -> [JSONValue] in
            guard message["role"]?.stringValue == "user", case .array(let blocks)? = message["content"] else { return [] }
            return blocks
        }
    }

    @Test func anAttachedImageReachesTheModelBesideTheScreen() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text("Seen.")])
        defer { rig.cleanUp() }
        let url = try writeImage(rig, name: "a.jpg")
        rig.composition.submitText("what is this", attachments: [url], threadKey: nil)
        await rig.finishTurn()
        let images = userBlocks(rig).filter { $0["type"]?.stringValue == "image" }
        #expect(images.count == 2, "The screen and the file")
    }

    @Test func aFileWithNoWordsStillSendsAUserMessage() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text("Seen.")])
        defer { rig.cleanUp() }
        let url = try writeImage(rig, name: "a.jpg")
        rig.composition.submitText("", attachments: [url], threadKey: nil)
        await rig.finishTurn()
        #expect(userBlocks(rig).contains { $0["text"]?.stringValue == VoiceTurnAssembler.attachmentsOnlyWords })
    }

    @Test func threeImagesOrAnotherKindOfFileGoToAJobAndNotTheModel() throws {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let images = try ["a.jpg", "b.jpg", "c.jpg"].map { try writeImage(rig, name: $0) }
        #expect(CompanionFeature.attachedImages(Array(images.prefix(2))).count == 2)
        #expect(CompanionFeature.attachedImages(images).isEmpty)
        #expect(CompanionFeature.attachedImages([images[0], URL(fileURLWithPath: "/tmp/report.pdf")]).isEmpty)
    }

    @Test func aSpawnedJobReceivesTheTurnsFiles() async throws {
        let work = FakeWork()
        let rig = CompanionRig(replies: [FakeTransport.tool(id: "s", name: "sessions_spawn", input: #"{"task":"read the report"}"#), FakeTransport.text("On it.")])
        defer { rig.cleanUp() }
        rig.environment.features.work = work
        let file = rig.folder.appendingPathComponent("report.pdf")
        rig.composition.submitText("read this", attachments: [file], threadKey: nil)
        await rig.finishTurn()
        let spawned = work.executedCalls.first { $0.name == "sessions_spawn" }
        guard case .array(let paths)? = spawned?.input[CompanionHighlightInput.attachmentPaths] else {
            Issue.record("no paths")
            return
        }
        #expect(paths.compactMap(\.stringValue) == [file.path])
    }

    // MARK: Cutting an answer

    @Test func aCutKeepsThePartialAnswerAndTheHeardLinesForTheNextTurn() async throws {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.pendingNotes.append(ContextNote(prefix: "[App]", body: String(VoiceCopy.userCutOffNote.dropFirst("[App] ".count))))
        c.voiceExtras.heardLines = ["One."]
        #expect(c.noteCutAnswer())
        #expect(c.pendingNotes.first?.text.contains("They heard: \"One.\"") == true)
        #expect(c.pendingNotes.first?.text.contains("cut this answer off") == true)
    }

    @Test func anUncutAnswerLeavesTheNotesAlone() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        #expect(!rig.composition.noteCutAnswer())
    }

    @Test func aCancelledTurnKeepsItsTextAndOwesNoToolResult() {
        var thread = ConversationThread()
        thread.appendUser(text: "hi")
        thread.appendAssistant([ContentBlock.text("Step one."), ["type": "tool_use", "id": "t", "name": "x", "input": [:]]])
        let kept = CompanionFeature.assistantText(in: thread.items.dropFirst(1))
        #expect(kept == "Step one.")
        thread.closeUnresolvedToolCalls(result: ToolResults.cancelled)
        #expect(thread.unresolvedToolUseIDs.isEmpty)
    }

    // MARK: Copy

    @Test func theDroppedTurnLineIsFixed() {
        #expect(VoiceTurnRejection.screenUnavailable.line == "I lost sight of your screen, so I had no answer. Give it another try in a moment.")
    }
}

/// A work tool that runs until the test lets go.
@MainActor final class BlockingWork: FakeWork {
    var isRunning = false
    private var waiter: CheckedContinuation<Void, Never>?
    override func execute(_ call: StreamedToolCall, threadKey: String?) async -> ToolRunResult? {
        isRunning = true
        await withCheckedContinuation { waiter = $0 }
        return ToolRunResult(content: ToolResults.cancelled)
    }
    func release() {
        waiter?.resume()
        waiter = nil
    }
}
