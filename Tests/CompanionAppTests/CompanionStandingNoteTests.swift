import HelpiiModel
import Foundation
import AppCore
import Testing
import VoiceKit

@testable import CompanionApp

/// Standing voice notes in the request body, through `performTurn` over a fake transport.
@MainActor @Suite(.serialized) struct CompanionStandingNoteTests {
    private func turn(_ rig: CompanionRig, _ request: CompanionTurnRequest) async {
        await rig.composition.performTurn(request)
    }

    private func count(_ needle: String, in body: JSONValue?) -> Int {
        (body?["messages"]?.compactString ?? "").components(separatedBy: needle).count - 1
    }

    @Test func aVoiceTurnCarriesRosterLanguageAndTimeInTheRequest() async {
        let rig = CompanionRig(replies: [FakeTransport.text("One."), FakeTransport.text("Two.")])
        defer { rig.cleanUp() }
        let work = FakeWork()
        work.voiceRosterNotes = [
            ContextNote(prefix: "[Your Helpiis]", body: "PDF Pal"), ContextNote(prefix: "[Your jobs]", body: "Report job_id j1"), RosterNotes.routines([]),
        ]
        rig.environment.features.work = work
        rig.defaults.set(["ur"], forKey: VoiceDefaultsKey.selectedLanguageCodes)

        await turn(rig, .init(words: "first", threadKey: nil, isTyped: false))
        let first = rig.transport.bodies.first
        for prefix in ["[Your Helpiis] PDF Pal", "[Your jobs] Report job_id j1", "[Your routines] none yet", "[Language] They picked Urdu", "[Current time]"] {
            #expect(count(prefix, in: first) == 1, "\(prefix)")
        }

        // A changed roster goes again.
        work.voiceRosterNotes[1] = ContextNote(prefix: "[Your jobs]", body: "Report job_id j2")
        await turn(rig, .init(words: "second", threadKey: nil, isTyped: false))
        let second = rig.transport.bodies.last
        #expect(count("[Your Helpiis]", in: second) == 1)
        #expect(count("[Language]", in: second) == 1)
        #expect(count("[Current time]", in: second) == 1)
        #expect(count("job_id j2", in: second) == 1)
    }

    @Test func theTimeNoteComesBackAfterTheGate() async {
        let rig = CompanionRig(replies: [FakeTransport.text("One."), FakeTransport.text("Two.")])
        defer { rig.cleanUp() }
        await turn(rig, .init(words: "first", threadKey: nil, isTyped: false))
        rig.voiceClock.advance(CurrentTimeNoteGate.intervalSeconds)
        await turn(rig, .init(words: "second", threadKey: nil, isTyped: false))
        #expect(count("[Current time]", in: rig.transport.bodies.last) == 2)
    }

    // The tour_finale moment goes without them.
    @Test func theTourFinaleCarriesNoStandingNotes() async {
        let rig = CompanionRig(replies: [FakeTransport.text("One.")])
        defer { rig.cleanUp() }
        let work = FakeWork()
        work.voiceRosterNotes = [ContextNote(prefix: "[Your jobs]", body: "x")]
        rig.environment.features.work = work
        await turn(rig, .init(words: "finale", threadKey: nil, isTyped: false, carriesStandingNotes: false))
        #expect(count("[Your jobs]", in: rig.transport.bodies.first) == 0)
        #expect(count("[Current time]", in: rig.transport.bodies.first) == 0)
    }

    @Test func aJobTurnSendsItsNoteAfterTheUserMessageAndOutsideTheSystemPrompt() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text("Finished.")])
        defer { rig.cleanUp() }
        let record = ConversationRecord(title: "t")
        try rig.environment.conversations.save(record)
        var lane = CompanionJobLaneRequest(
            kind: .job, jobID: UUID().uuidString, jobName: "Fix it", threadKey: record.threadKey, turnID: "turn", prompt: "do it", attachmentBlocks: [], systemAdditions: [])
        lane.turnNote = "[Job] MARKER-NOTE."
        _ = try await rig.composition.runJobLane(lane, executeTool: { _ in ToolRunResult(content: .null) }, onEvent: { _ in }, drainSteers: { [] })
        let body = try #require(rig.transport.bodies.first)
        let system = body["system"]?.compactString ?? ""
        let noteInSystem = system.contains("MARKER-NOTE")
        #expect(noteInSystem == false)
        let messages = body["messages"]?.compactString ?? ""
        let note = try #require(messages.range(of: "MARKER-NOTE"))
        let user = try #require(messages.range(of: "do it"))
        #expect(user.lowerBound < note.lowerBound)
    }
}

/// The tour finale's prefetch: the first answer is fetched ahead and the adopting turn plays it with no request of its
/// own; a discarded prefetch leaves the turn to ask fresh.
@MainActor @Suite(.serialized) struct CompanionPrefetchTests {
    private func program(_ code: String) -> String { "```js\n\(code)\n```" }

    @Test func anAdoptedPrefetchIsPlayedWithoutAskingAgain() async {
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('Ready ahead.');"))])
        defer { rig.cleanUp() }
        let c = rig.composition!
        let prefetch = c.prefetchAppTurn(words: "[App] finale", notes: [ContextNote(prefix: "[Tour]", body: "TOUR-NOTE")])
        #expect(await prefetch.answer() != nil)
        #expect(rig.transport.bodies.count == 1)
        #expect((rig.transport.bodies.first?["messages"]?.compactString ?? "").contains("TOUR-NOTE"))
        c.addNote(ContextNote(prefix: "[Tour]", body: "TOUR-NOTE"))
        c.runAppTurn(words: prefetch.words, isOnboarding: true, carriesStandingNotes: false, prefetch: prefetch)
        await rig.finishTurn()
        #expect(await waitUntil { rig.lines.said.contains("Ready ahead.") })
        #expect(rig.transport.bodies.count == 1)
    }

    @Test func aDiscardedPrefetchLeavesTheTurnToAskFresh() async {
        let rig = CompanionRig(replies: [FakeTransport.text(program("say('Old.');")), FakeTransport.text(program("say('Fresh.');"))])
        defer { rig.cleanUp() }
        let c = rig.composition!
        let prefetch = c.prefetchAppTurn(words: "[App] finale", notes: [])
        _ = await prefetch.task.value
        prefetch.discard()
        #expect(await prefetch.answer() == nil)
        c.runAppTurn(words: prefetch.words, isOnboarding: true, carriesStandingNotes: false, prefetch: prefetch)
        await rig.finishTurn()
        #expect(await waitUntil { rig.lines.said.contains("Fresh.") })
        #expect(!rig.lines.said.contains("Old."))
    }
}

/// Closing the typed answer stops one still coming; a finished one, or a voice turn, is left alone.
@MainActor @Suite(.serialized) struct CompanionTypedDismissTests {
    @Test func closingATypedAnswerStillComingStopsIt() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        let running = Task<Void, Never> { try? await Task.sleep(nanoseconds: 5_000_000_000) }
        c.turnTask = running
        c.state.isTextResponseInProgress = true
        c.state.textResponseHasFinishedStreaming = false
        c.state.voiceState = .responding
        c.dismissTypedResponse()
        #expect(running.isCancelled)
        #expect(c.turnTask == nil)
        #expect(c.state.voiceState == .idle)

        let voice = Task<Void, Never> { try? await Task.sleep(nanoseconds: 5_000_000_000) }
        c.turnTask = voice
        c.state.isTextResponseInProgress = false
        c.dismissTypedResponse()
        #expect(!voice.isCancelled)
        voice.cancel()
    }
}

/// The drawing's picture stands in for the screenshot only while its window is on screen by the window server's
/// account.
@MainActor @Suite(.serialized) struct CompanionContinuationPictureTests {
    @Test func aDrawingOffScreenLetsTheNewScreenshotGo() {
        let offScreen = CompanionRig(replies: []) { $0.canvasWindowIsOnScreen = { _ in false } }
        defer { offScreen.cleanUp() }
        #expect(!offScreen.composition.continuationPictureAllowed(windowNumber: 42))
        #expect(offScreen.composition.continuationPictureAllowed(windowNumber: nil))
        let onScreen = CompanionRig(replies: []) { $0.canvasWindowIsOnScreen = { number in number == 42 } }
        defer { onScreen.cleanUp() }
        #expect(onScreen.composition.continuationPictureAllowed(windowNumber: 42))
    }
}

@MainActor @Suite(.serialized) struct CompanionBackToBackTurnTests {
    @Test func aMessageRightAfterAReplyKeepsBothExchanges() async throws {
        // The first answer is a drawing still being told when the second message goes: its turn is still running.
        let rig = CompanionRig(replies: [FakeTransport.text("```js\nsay('First answer.');\n```"), FakeTransport.text("Second answer.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        var release = false
        rig.lines.holdAudioUntil = { release }
        c.runAppTurn(words: "first question")
        #expect(await waitUntil { rig.lines.said.contains("First answer.") })
        #expect(c.turnTask != nil)
        c.submitText("second question", attachments: [], threadKey: nil)
        release = true
        await rig.finishTurn()
        #expect(await waitUntil { rig.transport.bodies.count == 2 })
        // The second request already holds the first exchange, and the saved conversation keeps both, once each.
        #expect((rig.transport.bodies.last?["messages"]?.compactString ?? "").contains("first question"))
        let id = try #require(rig.environment.conversations.selectedID())
        let record = try #require(try rig.environment.conversations.load(id))
        let asked = record.messages.filter { $0.role == .user }.map(\.text)
        #expect(asked.filter { $0.contains("first question") }.count == 1)
        #expect(asked.filter { $0.contains("second question") }.count == 1)
    }
}

/// Here the turn saves it before it runs.
@MainActor @Suite(.serialized) struct CompanionSentAtOnceTests {
    @Test func whatWasSentIsSavedBeforeTheReply() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text("```js\nsay('Working on it.');\n```")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        var release = false
        rig.lines.holdAudioUntil = { release }
        let before = c.state.conversationRevision
        c.submitText("show it now", attachments: [], threadKey: nil)
        #expect(await waitUntil { c.state.conversationRevision > before })
        let id = try #require(rig.environment.conversations.selectedID())
        let early = try #require(try rig.environment.conversations.load(id))
        #expect(early.messages.map(\.text) == ["show it now"])  // Saved while the turn still runs, before any reply.
        release = true
        await rig.finishTurn()
        let done = try #require(try rig.environment.conversations.load(id))
        #expect(done.messages.filter { $0.role == .user }.map(\.text) == ["show it now"])  // Once.
    }
}

/// Seen live: a call to a tool that doesn't exist ("say", a program statement) showed as "Used say" under the reply. It did nothing, so
/// the reply's captions leave it out.
@MainActor @Suite(.serialized) struct CompanionUnknownToolCaptionTests {
    @Test func aCallToAToolThatDoesNotExistIsNotCaptioned() async throws {
        let rig = CompanionRig(replies: [FakeTransport.tool(id: "t1", name: "say", input: #"{"text":"OK"}"#), FakeTransport.text("OK")])
        defer { rig.cleanUp() }
        rig.composition.submitText("reply OK", attachments: [], threadKey: nil)
        await rig.finishTurn()
        let id = try #require(rig.environment.conversations.selectedID())
        let record = try #require(try rig.environment.conversations.load(id))
        #expect(record.messages.last?.role == .assistant)
        #expect(record.messages.allSatisfy { $0.actionSummary == nil })
    }
}

@MainActor @Suite(.serialized) struct CompanionWebSearchCaptionTests {
    static func searchedReply() -> [String] {
        FakeTransport.sse([FakeTransport.start] + [
            ["type": "content_block_start", "index": 0, "content_block": ["type": "server_tool_use", "id": "srv_1", "name": "web_search", "input": [:]]],
            ["type": "content_block_stop", "index": 0],
            ["type": "content_block_start", "index": 1, "content_block": [
                "type": "web_search_tool_result", "tool_use_id": "srv_1",
                "content": [
                    ["type": "web_search_result", "url": "https://www.bbc.co.uk/weather", "title": "BBC Weather"],
                    ["type": "web_search_result", "url": "https://metoffice.gov.uk/forecast", "title": "Met Office"],
                    ["type": "web_search_result", "url": "https://www.bbc.co.uk/news", "title": "BBC News"],
                ],
            ]],
            ["type": "content_block_stop", "index": 1],
            ["type": "content_block_start", "index": 2, "content_block": ["type": "text", "text": ""]],
            ["type": "content_block_delta", "index": 2, "delta": ["type": "text_delta", "text": "Sunny tomorrow."]],
            ["type": "content_block_stop", "index": 2],
        ] + FakeTransport.stop("end_turn"))
    }

    @Test func aWebSearchIsCaptionedWithItsSites() async throws {
        let rig = CompanionRig(replies: [Self.searchedReply()])
        defer { rig.cleanUp() }
        rig.composition.submitText("weather tomorrow?", attachments: [], threadKey: nil)
        await rig.finishTurn()
        let id = try #require(rig.environment.conversations.selectedID())
        let record = try #require(try rig.environment.conversations.load(id))
        let reply = try #require(record.messages.last { $0.role == .assistant })
        #expect(reply.actionSummary == "called web_search; sources: bbc.co.uk, metoffice.gov.uk")
    }

    @Test func theSummaryJoinsToolsAndSources() {
        #expect(CompanionFeature.actionSummary(toolNames: []) == nil)
        #expect(CompanionFeature.actionSummary(toolNames: ["web_search", "capture_screen"]) == "called web_search, capture_screen")
        #expect(CompanionFeature.actionSummary(toolNames: ["web_search"], sources: ["a.com"]) == "called web_search; sources: a.com")
        #expect(CompanionFeature.actionSummary(toolNames: [], sources: ["a.com"]) == "sources: a.com")
        #expect(CompanionFeature.sourceSites([
            WebSearchHit(url: "https://WWW.Example.com/x", title: ""), WebSearchHit(url: "not a url", title: ""), WebSearchHit(url: "https://example.com/y", title: ""),
        ]) == ["example.com"])
    }
}
