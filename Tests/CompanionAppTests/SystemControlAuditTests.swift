import HelpiiModel
import Combine
import CoreGraphics
import Foundation
import GuidanceKit
import SettingsKit
import TakeoverKit
import Testing

@testable import CompanionApp

/// The take-over and guidance features through the real composition over fakes.
@MainActor @Suite(.serialized) struct SystemControlAuditTests {
    private func run(_ c: CompanionFeature, _ name: String, _ input: JSONValue) async -> ToolRunResult {
        await c.execute(StreamedToolCall(id: "t", name: name, input: input), threadKey: "thread", turnID: "turn")
    }

    /// A drive whose brain makes this one tool call and then stops, through the real stream and tool loop.
    private func drive(_ rig: CompanionRig) async {
        let c = rig.composition!
        _ = await run(c, "offer_screen_takeover", ["goal": "open settings", "say": "Want me to?"])
        c.driveNotch.acceptConsent?()
        #expect(await waitUntil { c.takeOver.isDriving })
        #expect(await waitUntil(10) { c.takeOver.isIdle })
    }

    /// The offered schema's own vocabulary, not a hand-picked subset: every type must be one the handler parses.
    @Test func everyActionTypeOfferedToTheModelIsOneTheHandlerParses() {
        let items = VoiceTools.desktopAction.inputSchema["properties"]?["actions"]?["items"]
        let offered = items?["properties"]?["type"]?["enum"]?.arrayValue?.compactMap(\.stringValue) ?? []
        #expect(!offered.isEmpty)
        #expect(Set(offered) == Set(ComputerActionKind.allCases.map(\.rawValue)))
        #expect(VoiceTools.desktopAction.inputSchema["required"] == ["actions"])
        #expect(TakeOverCopy.driveInstruction(goal: "g", jobName: nil).contains(VoiceTools.desktopAction.name))
    }

    @Test func aCallFollowingTheSchemaPostsEventsThroughTheActuator() async throws {
        let input = #"{"actions":[{"type":"click","x":10,"y":10},{"type":"click","x":20,"y":20,"button":"right"},{"type":"type","text":"hi"},{"type":"keypress","keys":["cmd","s"]},{"type":"scroll","scroll_y":100}]}"#
        let rig = CompanionRig(replies: [FakeTransport.tool(id: "d", name: "desktop_action", input: input), FakeTransport.text("Done.")])
        defer { rig.cleanUp() }
        await drive(rig)
        #expect((rig.transport.bodies[0]["tools"]?.compactString ?? "").contains("desktop_action"))
        #expect(!rig.poster.events.isEmpty)
        #expect(rig.composition.takeOver.actionLog == ["click at 10,10", "click at 20,20", "typed \"hi\"", "pressed cmd+s", "scroll"])
        #expect((rig.transport.bodies[1]["messages"]?.compactString ?? "").contains("tool_result"))
    }

    /// Go ahead while the turn that offered is still running. That turn ends before the drive's first request, and it
    /// saves first, so its words are not heard during the drive and the drive's turn loads a conversation that has
    /// them.
    @Test func aDriveEndsTheTurnThatAskedBeforeItsFirstRequest() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text("Done.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        _ = await run(c, "offer_screen_takeover", ["goal": "open settings", "say": "Want me to?"])
        final class Seen { var requestsWhenAskingTurnEnded: Int? }
        let seen = Seen()
        // Stands in for the turn that offered, still waiting on its next reply.
        c.turnTask = Task { [transport = rig.transport] in
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 1_000_000) }
            seen.requestsWhenAskingTurnEnded = transport.bodies.count
        }
        c.driveNotch.acceptConsent?()
        #expect(await waitUntil { c.takeOver.isDriving })
        #expect(await waitUntil(10) { c.takeOver.isIdle })
        #expect(seen.requestsWhenAskingTurnEnded == 0)
        #expect(rig.transport.bodies.count == 1)
        #expect(c.turnTask == nil)
    }

    /// A voice reply that says a line and then calls `start_screen_takeover`, with no yes before it.
    private static func askingReply(_ line: String) -> [String] {
        FakeTransport.sse([FakeTransport.start] + [
            ["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]],
            ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": .string(line)]],
            ["type": "content_block_stop", "index": 0],
            ["type": "content_block_start", "index": 1, "content_block": ["type": "tool_use", "id": "s", "name": "start_screen_takeover", "input": [:]]],
            ["type": "content_block_delta", "index": 1, "delta": ["type": "input_json_delta", "partial_json": #"{"goal":"open settings"}"#]],
            ["type": "content_block_stop", "index": 1],
        ] + FakeTransport.stop("tool_use"))
    }

    /// Settings' "Ask before driving" off: the turn that asks for the drive starts it. No card; its words are heard,
    /// not cut off; it sends nothing more; the drive's request follows it in one conversation.
    @Test func askingOffARequestedDriveStartsAtOnceAndItsWordsAreHeard() async throws {
        let line = "Sure, I'll open Settings."
        let rig = CompanionRig(replies: [Self.askingReply(line), FakeTransport.text("Done.")])
        defer { rig.cleanUp() }
        rig.defaults.set(false, forKey: SettingsKey.asksBeforeDriving)
        let c = rig.composition!
        rig.holdAndRelease()
        #expect(await waitUntil { c.takeOver.isDriving })
        #expect(c.driveNotch.consent == nil)
        #expect(await waitUntil(10) { c.takeOver.isIdle })
        #expect(c.driveNotch.consent == nil)
        #expect(rig.lines.said.contains(line))
        #expect(rig.transport.bodies.count == 2)
        let tools = rig.transport.bodies[0]["tools"]?.arrayValue ?? []
        let names = tools.compactMap { $0["name"]?.stringValue }
        #expect(names.contains("start_screen_takeover"))
        #expect(!names.contains("offer_screen_takeover"))
        let start = tools.first { $0["name"]?.stringValue == "start_screen_takeover" }
        #expect(start?["description"]?.stringValue?.contains("It starts at once, with no card") == true)
        let drive = rig.transport.bodies[1]["messages"]?.compactString ?? ""
        #expect(drive.contains("tool_result"))
        #expect(drive.contains("[Take-over] They agreed"))
        #expect(drive.contains(line))
    }

    /// A start with no yes raises the card and does not drive.
    @Test func askingOnARequestedDriveShowsTheCard() async throws {
        let rig = CompanionRig(replies: [Self.askingReply("I can do that."), FakeTransport.text("Click Go ahead and I'll drive.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        // The rig's take-over clock is fast, so the card's 45 s timeout closes it at once: watch it come up instead of reading it later.
        final class Seen { var goals: [String] = [] }
        let seen = Seen()
        let watch = c.driveNotch.$consent.sink { if let goal = $0?.goal { seen.goals.append(goal) } }
        defer { watch.cancel() }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(await waitUntil { !seen.goals.isEmpty })
        #expect(seen.goals.first == "open settings")
        #expect(!c.takeOver.isDriving)
        let names = rig.transport.bodies[0]["tools"]?.arrayValue?.compactMap { $0["name"]?.stringValue } ?? []
        #expect(names.contains("offer_screen_takeover"))
        #expect(!rig.transport.bodies.contains { ($0["messages"]?.compactString ?? "").contains("[Take-over] They agreed") })
    }

    /// The model's words for a group of actions are heard and shown on the drive notch before the actions run.
    @Test func aDrivesProseIsSpokenBeforeItsActions() async throws {
        let spoken = FakeTransport.sse([FakeTransport.start] + [
            ["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]],
            ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": "I'll click the File menu now. Hands off the mouse, please."]],
            ["type": "content_block_stop", "index": 0],
            ["type": "content_block_start", "index": 1, "content_block": ["type": "tool_use", "id": "d", "name": "desktop_action", "input": [:]]],
            ["type": "content_block_delta", "index": 1, "delta": ["type": "input_json_delta", "partial_json": #"{"actions":[{"type":"click","x":10,"y":10}]}"#]],
            ["type": "content_block_stop", "index": 1],
        ] + FakeTransport.stop("tool_use"))
        let rig = CompanionRig(replies: [spoken, FakeTransport.text("Done.")])
        defer { rig.cleanUp() }
        final class Seen { var statusAtFirstEvent: String? }
        let seen = Seen()
        rig.poster.onPost = { [weak rig] _ in
            if seen.statusAtFirstEvent == nil { seen.statusAtFirstEvent = rig?.composition.takeOver.overlayStatus }
        }
        await drive(rig)
        let line = "I'll click the File menu now. Hands off the mouse, please."
        #expect(rig.lines.said.contains(line))
        #expect(rig.composition.takeOver.actionLog == ["click at 10,10"])
        // The line reached the drive status before the first event of the click was posted.
        #expect(seen.statusAtFirstEvent == line)
        // The final reply is spoken once, by the turn's end, not twice.
        #expect(rig.lines.said.filter { $0 == "Done." }.count == 1)
        #expect(rig.transport.bodies.count == 2)
    }

    @Test func aCallInTheOldShapeIsRefusedAndActsOnNothing() async throws {
        let rig = CompanionRig(replies: [FakeTransport.tool(id: "d", name: "desktop_action", input: #"{"command":"click","x":10,"y":10,"frameID":"f"}"#), FakeTransport.text("Done.")])
        defer { rig.cleanUp() }
        await drive(rig)
        #expect((rig.transport.bodies[1]["messages"]?.compactString ?? "").contains("each with a known type"))
        #expect(rig.poster.events.isEmpty)
        #expect(rig.composition.takeOver.hasHelpiiActedThisDrive == false)
    }

    @Test func aZoomReturnsItsPictureAsAnImageNotAsText() async throws {
        let rig = CompanionRig(replies: [FakeTransport.tool(id: "d", name: "desktop_action", input: #"{"actions":[{"type":"zoom","region":[100,100,300,200]}]}"#), FakeTransport.text("Done.")])
        defer { rig.cleanUp() }
        await drive(rig)
        let sent = rig.transport.bodies[1]["messages"]?.compactString ?? ""
        #expect(sent.contains("zoomed"))
        #expect(sent.contains("data:image/jpeg") == false)
        #expect(rig.poster.events.isEmpty)  // Read-only.
    }

    // MARK: Messages to the model

    @Test func aDeclinedOfferAsksTheModelAtOnce() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text("Okay, here is how.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        _ = await run(c, "offer_screen_takeover", ["goal": "open settings"])
        c.driveNotch.declineConsent?()
        #expect(await waitUntil { rig.transport.bodies.count == 1 })
        #expect((rig.transport.bodies[0]["messages"]?.compactString ?? "").contains("declined the take-over"))
        await rig.finishTurn()
        #expect(c.pendingNotes.contains { $0.text.contains("declined") } == false)
    }

    @Test func theThenTaskStartsWithoutThePersonSpeaking() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text("Okay."), FakeTransport.text("Starting it.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        _ = await run(c, "offer_screen_takeover", ["goal": "open settings", "then": "write the report"])
        c.driveNotch.acceptConsent?()
        #expect(await waitUntil { c.takeOver.isIdle == false })
        #expect(await waitUntil(10) { rig.transport.bodies.count == 2 })
        #expect((rig.transport.bodies[1]["messages"]?.compactString ?? "").contains("write the report"))
    }

    // MARK: Silent turns

    @Test func aSilentOfferAsksOutLoudAndASilentEndSaysItsFirstSentence() async throws {
        let rig = CompanionRig(replies: [
            FakeTransport.tool(id: "a", name: "offer_screen_takeover", input: #"{"goal":"open settings"}"#), FakeTransport.text("Okay."),
        ])
        defer { rig.cleanUp() }
        let c = rig.composition!
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(await waitUntil { rig.lines.said.contains(TakeOverCopy.offerFallback) })

        // A tracked silent turn ending a drive.
        c.voiceExtras.turnReplyStreamed = false
        c.takeOver.noteBrainTurnBegan()
        _ = await run(c, TakeOverController.endToolName, ["summary": "Opened it. Then more."])
        #expect(await waitUntil { rig.lines.said.contains("Opened it.") })
    }

    @Test func noFallbackOnceTheReplyHasBegunOrOutsideATrackedTurn() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.voiceExtras.turnReplyStreamed = true
        _ = await run(c, "offer_screen_takeover", ["goal": "a"])
        c.voiceExtras.turnReplyStreamed = nil
        _ = await run(c, "offer_screen_takeover", ["goal": "b"])
        for _ in 0..<20 { await Task.yield() }
        #expect(rig.lines.said.contains(TakeOverCopy.offerFallback) == false)
    }

    // MARK: Mac step

    @Test func aSpokenAnswerByHelpiiSlugReachesTheWaitingStep() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        let host = FakeMacHost()
        c.connectMacStepHost(host)
        let jobID = UUID()
        let call = Task { await c.macSteps.handleCall(MacStepRequest(jobID: jobID, jobName: "Ada", jobSlug: "ada", step: "Open Keynote")) }
        #expect(await waitUntil { host.surfaced.count == 1 })
        #expect(MacStepCopy.voiceRelayUpdate(jobName: "Ada", jobSlug: "ada", requestText: "x").hasPrefix("Ada (helpii_slug: ada)"))
        let wrong = StreamedToolCall(id: "x", name: "sessions_answer_request", input: ["helpii_slug": "bob", "request": "computer_use", "decision": "decline"])
        #expect(c.answerMacStep(wrong) == nil)
        let right = StreamedToolCall(id: "x", name: "sessions_answer_request", input: ["helpii_slug": "ada", "request": "computer_use", "decision": "decline"])
        #expect(c.answerMacStep(right) != nil)
        _ = await call.value
        #expect(c.pendingMacStep(jobID: jobID) == nil)
    }

    // MARK: Guidance

    @Test func clearingGuidanceVisualsTakesTheDrawingOff() async {
        let rig = CompanionRig(replies: [FakeTransport.text(#"say("Here."); circle(10, 10, 50);"#)])
        defer { rig.cleanUp() }
        let c = rig.composition!
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(c.canvas.liveDrawing != nil)
        c.clearGuidanceVisuals()
        #expect(c.canvas.liveDrawing == nil)
    }

    @Test func aFollowUpEndsTheRunningResponse() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        let task = Task<Void, Never> { try? await Task.sleep(nanoseconds: 60_000_000_000) }
        c.turnTask = task
        let generation = c.state.turnGeneration
        c.state.showsCursorBubble = true
        c.followUpDidBegin()
        await task.value  // Returns at once only because it was cancelled.
        #expect(task.isCancelled)
        #expect(c.turnTask == nil)
        #expect(c.state.turnGeneration != generation)
        #expect(c.state.showsCursorBubble == false)
    }

    @Test func waitForUserStartsActivityAndATaskLabelReachesTheLog() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.recordHeardLine("Before anything.")
        #expect(c.guidance.log.entries.isEmpty)
        c.noteReplyText(#"task("Export the photo"); say("Open File."); waitForUser();"#)
        c.recordHeardLine("Open File.")
        #expect(c.guidance.log.latestTask == "Export the photo")
        #expect(c.guidance.log.hasActivity)
        c.guidance.recordUserSaid("done")
        #expect(c.guidance.log.entries.last?.line.contains("User said") == true)
    }

    @Test func anAppMessageIsNotWhatThePersonSaid() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text("Okay.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.noteReplyText("waitForUser();")
        c.recordHeardLine("Line.")
        let before = c.guidance.log.entries.count
        c.sendBrainAppMessage("[App] Something happened.")
        await rig.finishTurn()
        #expect(rig.transport.bodies.count == 1)
        #expect(c.guidance.log.entries.prefix(before + 1).contains { $0.line.contains("User said") } == false)
    }

    /// Nothing is shown at the fold, the typed text keeps going to the notch, and the reply's end drops the request.
    @Test func aFoldedTypedAnswerAsksForCaptions() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.foldTypedAnswerToCaptions()
        #expect(!c.voiceExtras.typedAnswerFoldedToCaptions)  // nothing coming: nothing to caption
        c.state.isTextResponseInProgress = true
        c.state.textResponseStreamingText = "First line. Second line."
        c.foldTypedAnswerToCaptions()
        #expect(c.voiceExtras.typedAnswerFoldedToCaptions)
        c.appendTypedAnswerText("Third line.")
        #expect(c.state.textResponseStreamingText == "First line. Second line. Third line.")
        c.endTypedReply(finished: false)
        #expect(!c.voiceExtras.typedAnswerFoldedToCaptions)
    }

    /// A drawn text-only answer takes the request at its next line and goes on as canvas captions.
    @Test func aFoldMovesADrawnTextOnlyAnswerOntoCaptions() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text("```js\nsay('First line.');\nsay('Second line.');\nsay('Third line.');\n```")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.submitText("explain", attachments: [], threadKey: nil)
        c.foldTypedAnswerToCaptions()  // folded before its first line arrived
        #expect(c.voiceExtras.typedAnswerFoldedToCaptions)
        await rig.finishTurn()
        #expect(!c.voiceExtras.typedAnswerFoldedToCaptions)  // taken by the first line
        #expect(c.state.textResponseStreamingText.isEmpty)  // every line went to the canvas caption, none to the notch
    }
}
