@testable import HelpiiDesign
import AppKit
import HelpiiModel
import SkillsKit
import EdgeDeckKit
import Foundation
import HomeWindowKit
import InkNotesKit
import JobsKit
import LessonsKit
import AppCore
import PortraitsKit
import ProactiveKit
import SettingsKit
import SwiftUI
import Testing
@testable import WorkApp

/// Answers from a script over the real `TurnRunner`.
final class WorkScriptedTransport: ModelTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [[String]]
    private(set) var bodies: [JSONValue] = []

    init(_ replies: [[String]]) { self.replies = replies }

    func response(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        (Data("{}".utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    func stream(for request: URLRequest) async throws -> ModelEventStream {
        let lines = lock.withLock { () -> [String] in
            if let body = request.httpBody, let json = try? JSONValue.parse(body) { bodies.append(json) }
            return replies.isEmpty ? [] : replies.removeFirst()
        }
        let stream = AsyncThrowingStream<String, Error> { continuation in
            for line in lines { continuation.yield(line) }
            continuation.finish()
        }
        return ModelEventStream(statusCode: 200, headers: [:], lines: stream)
    }
}

enum WorkSSE {
    static func lines(_ payloads: [JSONValue]) -> [String] {
        let start: JSONValue = ["type": "message_start", "message": ["id": "msg_1", "model": "claude-test", "usage": ["input_tokens": 10, "output_tokens": 1]]]
        return ([start] + payloads).flatMap { ["data: \($0.compactString)", ""] }
    }

    static func tool(id: String, name: String, input: String) -> [String] {
        lines([
            ["type": "content_block_start", "index": 0, "content_block": ["type": "tool_use", "id": .string(id), "name": .string(name), "input": [:]]],
            ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": .string(input)]],
            ["type": "content_block_stop", "index": 0],
            ["type": "message_delta", "delta": ["stop_reason": "tool_use"], "usage": ["output_tokens": 5]],
            ["type": "message_stop"],
        ])
    }

    static func text(_ text: String) -> [String] {
        lines([
            ["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]],
            ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": .string(text)]],
            ["type": "content_block_stop", "index": 0],
            ["type": "message_delta", "delta": ["stop_reason": "end_turn"], "usage": ["output_tokens": 5]],
            ["type": "message_stop"],
        ])
    }
}

@Suite(.serialized) @MainActor
struct WorkAskUserTests {
    private func runningJob(_ h: WorkHarness) async throws -> (String, String) {
        h.runner.script = [.hangUntilCancelled]
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        #expect(await h.wait { !h.runner.requests.isEmpty })
        return (id, try #require(h.work.jobs.store.book.job(id: id)?.threadID))
    }

    @Test func theNextMessageToTheJobIsTheAnswer() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let (id, thread) = try await runningJob(h)
        var shown: [String] = []
        h.work.showNotice = { text, _ in shown.append(text) }
        let call = StreamedToolCall("ask_user", ["question": "Which file?", "choices": ["A", "B"]])
        let work = h.work
        let waiting = Task { await work.execute(call, threadKey: thread) }
        #expect(await h.wait { !h.work.jobs.questions.pending.isEmpty })
        let question = try #require(h.work.jobs.questions.question(jobID: id))
        #expect(question.question == "Which file?" && question.choices == ["A", "B"])
        #expect(shown == ["Which file?"])
        #expect(h.chimes.jobs.contains(.needsYou))
        #expect(h.work.jobs.tasks[id]?.latestActivityText == "Which file?")
        let asked = try #require(try h.environment.conversations.load(threadKey: thread)?.messages.last)
        #expect(asked.role == .assistant && asked.text == "Which file?\nOptions: A \u{B7} B")
        h.work.jobs.followUp(jobID: id, text: "The second one")
        let result = try #require(await waiting.value)
        #expect(result.isError == false && result.content.stringValue == "The second one")
        #expect(h.work.jobs.questions.pending.isEmpty)
        let answered = try #require(try h.environment.conversations.load(threadKey: thread)?.messages.last)
        #expect(answered.role == .user && answered.text == "The second one")
        #expect(JobTools.askUser.inputSchema["required"] == ["question"])
        h.work.jobs.stop(jobID: id)
        _ = await h.finishedJob(id)
    }

    @Test func stoppingOrTheWaitRunningOutGivesTheNoAnswerResult() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let (id, thread) = try await runningJob(h)
        let work = h.work
        #expect(WorkQuestionCenter.waitSeconds == 1_800)
        h.work.jobs.questions.waitSeconds = 0.02
        let late = try #require(await h.work.execute(StreamedToolCall("ask_user", ["question": "Late?"]), threadKey: thread))
        #expect(late.content.stringValue == "No answer came from the user. Go with the most sensible assumption, state which one you picked, and keep going.")
        #expect(h.work.jobs.questions.pending.isEmpty)
        h.work.jobs.questions.waitSeconds = 60
        let second = Task { await work.execute(StreamedToolCall("ask_user", ["question": "Two?"]), threadKey: thread) }
        #expect(await h.wait { !h.work.jobs.questions.pending.isEmpty })
        h.work.jobs.stop(jobID: id)
        #expect(try #require(await second.value).content.stringValue == WorkQuestionCenter.noAnswer)
        _ = await h.finishedJob(id)
    }

    @Test func aBlankQuestionIsAnError() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        let result = await h.work.execute(StreamedToolCall("ask_user", ["question": "  "]), threadKey: "t")
        #expect(result?.isError == true)
    }
}

@Suite(.serialized) @MainActor
struct WorkSuggestionsPageTests {
    private func card(_ title: String) -> ProactiveSuggestedAgentCard {
        ProactiveSuggestedAgentCard(title: title, description: "d", agentPrompt: "do \(title)", checkReason: .conversation, createdAt: Date())
    }

    private func seeded(_ h: WorkHarness, count: Int = 3) -> [UUID] {
        let cards = (0..<count).map { card("Card \($0)") }
        for item in cards { _ = h.work.proactive.coordinator.suggestions.addOffer(item) }
        h.work.suggestionsPage.rebuild()
        return h.work.proactive.coordinator.suggestions.cards.map(\.id)
    }

    @Test func showMeFoldsTheNotchAndNoLinkOpensThePage() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        var folded = 0
        h.work.late.collapseNotchPeek = { folded += 1 }
        h.work.proactive.adapters.foldNotchAway()
        #expect(folded == 1)
        #expect(h.work.suggestionsPage.isVisible == false)
        #expect(h.work.home.handle(url: URL(string: "heyhelpii://suggestions")!) == false)
        #expect(h.work.suggestionsPage.isVisible == false)
    }

    /// It opens the page and brings up the window.
    @Test func theRoutinesSuggestionsEntryOpensThePage() {
        let h = WorkHarness(); defer { h.cleanUp() }
        _ = seeded(h, count: 1)
        #expect(h.work.suggestionsPage.isVisible == false)
        h.work.settings.routines.openSuggestions()
        #expect(h.work.suggestionsPage.isVisible)
        #expect(h.work.suggestionsPage.page.statusLine.hasPrefix("1 idea"))
    }

    @Test func thePageCopyComesFromTheCardsAndMovesAndStopsAtTheEnds() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let ids = seeded(h)
        let page = h.work.suggestionsPage
        page.open()
        #expect(page.page.statusLine.hasPrefix("3 ideas"))
        #expect(page.selectedID == ids[0])
        page.move(by: -1)
        #expect(page.selectedID == ids[0])
        page.move(by: 1)
        #expect(page.selectedID == ids[1])
        #expect(h.work.proactive.coordinator.suggestions.cards.first { $0.id == ids[1] }?.viewedAt != nil)
        page.move(by: 5)
        #expect(page.selectedID == ids[1])
    }

    @Test func yesStartsAJobAndTheNextCardIsSelected() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let ids = seeded(h, count: 2)
        let page = h.work.suggestionsPage
        page.open()
        page.yes(ids[0])
        #expect(await h.wait { !h.runner.requests.isEmpty })
        #expect(h.runner.requests[0].prompt.contains("do Card 0"))
        #expect(page.selectedID == ids[1])
        #expect(page.page.cards.map(\.id) == [ids[1]])
    }

    @Test func noAsksWhyThenTheReasonGoesToHistoryAndTheCardLeaves() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let ids = seeded(h, count: 1)
        let page = h.work.suggestionsPage
        page.open()
        page.no(ids[0])
        #expect(page.page.cards.first?.isAwaitingDenyReason == true)
        page.denyDraft = "Not useful"
        page.submitDeny(ids[0])
        #expect(page.page.cards.isEmpty)
        #expect(h.work.proactive.coordinator.suggestions.historyEntries().isEmpty == false)
        #expect(page.page.statusLine.hasPrefix("No new suggestions"))
    }

    @Test func adjustOpensAVoiceTurnCountsAnswersAndNotesGoToTheVoice() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        let voice = RecordingVoice()
        h.work.late.voice = voice
        let ids = seeded(h, count: 1)
        let page = h.work.suggestionsPage
        page.open()
        #expect(voice.notes.last?.contains("Card 0") == true)
        page.adjust(ids[0])
        #expect(voice.adjustments == [ids[0]])
        #expect(page.page.adjustingCardID == ids[0])
        h.environment.companionState.voiceState = .listening
        h.environment.companionState.voiceState = .idle
        #expect(await h.wait { h.work.proactive.coordinator.suggestions.adjustment?.answerCount == 1 })
        page.cancelAdjust()
        #expect(page.page.adjustingCardID == nil)
        withExtendedLifetime(voice) {}
    }

    @Test func pagingLocksAnAxisAndStepsOncePerSwipe() {
        var gesture = WorkSuggestionPagingGesture()
        #expect(gesture.feed(deltaX: 2, deltaY: 1, timestamp: 0) == 0)
        #expect(gesture.axis == nil)
        #expect(gesture.feed(deltaX: -3, deltaY: 0, timestamp: 0.01) == 0)
        #expect(gesture.feed(deltaX: -6, deltaY: 0, timestamp: 0.01) == 0)
        #expect(gesture.axis == .horizontal)
        #expect(gesture.feed(deltaX: -40, deltaY: 0, timestamp: 0.02) == 1)
        #expect(gesture.feed(deltaX: -40, deltaY: 0, timestamp: 0.03) == 0)
        #expect(gesture.feed(deltaX: 45, deltaY: 0, timestamp: 0.5) == -1, "a 0.3 s gap ends the scroll")
        var vertical = WorkSuggestionPagingGesture()
        #expect(vertical.feed(deltaX: 0, deltaY: 50, timestamp: 0) == 0)
        #expect(vertical.feed(deltaX: 60, deltaY: 0, timestamp: 0.01) == 0)
    }
}

@Suite(.serialized) @MainActor
struct WorkLiveTurnTests {
    @Test func replyTextStreamsIntoTheLiveRowAndLeavesAtTheEnd() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.events = [.textDelta("Hello "), .textDelta("there")]
        h.runner.script = [.hangUntilCancelled]
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        let key = "job:\(id)"
        #expect(await h.wait { h.work.jobs.liveReplies.values.first == "Hello there" })
        h.work.home.refresh()
        let live = try #require(h.work.home.viewModel.threads[key])
        #expect(live.liveTurn?.replyText == "Hello there")
        #expect(live.liveTurn?.prompt == "go")
        #expect(live.liveTurnID != nil)
        #expect(live.turns.isEmpty, "the running turn moved to the live row, so it isn't drawn twice")
        h.work.jobs.stop(jobID: id)
        _ = await h.finishedJob(id)
        h.work.home.refresh()
        let done = try #require(h.work.home.viewModel.threads[key])
        #expect(done.liveTurn == nil)
        #expect(done.turns.count == 1)
        #expect(h.work.jobs.liveReplies.isEmpty)
    }

    @Test func aToolBoundaryKeepsSegmentsApart() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.events = [.textDelta("First."), .tool(name: "read", argument: nil), .textDelta("Second.")]
        h.runner.script = [.hangUntilCancelled]
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        #expect(await h.wait { h.work.jobs.liveReplies.values.first?.hasSuffix("Second.") == true })
        #expect(h.work.jobs.liveReplies.values.first == "First.\n\nSecond.")
        h.work.jobs.stop(jobID: id)
        _ = await h.finishedJob(id)
    }

    @Test func helpiiAndMainThreadsStreamToo() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let helpii = h.work.jobs.roster.createHelpii(name: "Pat", role: "r", oneLiner: "o")
        h.runner.events = [.textDelta("Hi")]
        h.runner.script = [.hangUntilCancelled]
        h.work.jobs.sendToHelpii(slug: helpii.slug, text: "yo")
        #expect(await h.wait { h.work.jobs.liveReplies.values.first == "Hi" })
        h.work.home.refresh()
        #expect(h.work.home.viewModel.threads["helpii:\(helpii.slug)"]?.liveTurn?.replyText == "Hi")
        h.work.jobs.stopHelpii(slug: helpii.slug)
        #expect(await h.wait { h.work.jobs.liveReplies.isEmpty })

        let split = HomeBridge.splittingLive([HeyHelpiiWindowTurn(id: UUID().uuidString, date: Date(), prompt: "p", ending: .running)], liveText: "partial", isRunning: true, launchedAt: Date())
        #expect(split.stored.isEmpty)
        #expect(split.turn?.replyText == "partial")
        let finished = HomeBridge.splittingLive([HeyHelpiiWindowTurn(id: UUID().uuidString, date: Date(), prompt: "p", ending: .finished)], liveText: "partial", isRunning: true, launchedAt: Date())
        #expect(finished.turn == nil)
    }
}

@Suite(.serialized) @MainActor
struct WorkFinishTests {
    private func facts(_ outcome: HelpiiJob.Outcome = .done, artifacts: [String] = [], summary: String? = "All done.", quiet: Bool = false, voice: Bool = true, text: Bool = true, needsUser: Bool = false, tutorial: Bool = false, compat: Bool = false) -> WorkFinishFacts {
        WorkFinishFacts(outcome: outcome, taskNeedsUser: needsUser, summary: summary, artifacts: artifacts, compatibilityMode: compat, quiet: quiet, tutorial: tutorial, voiceAnnouncements: voice, textAnnouncements: text, isRoutineRun: false)
    }

    @Test func thePlanFollowsItsOrder() {
        #expect(WorkFinishPolicy.plan(facts()).chime == .finished)
        #expect(WorkFinishPolicy.plan(facts()).speaks)
        #expect(WorkFinishPolicy.plan(facts(.stopped)).chime == .stopped)
        #expect(WorkFinishPolicy.plan(facts(.stopped)).speaks == false)
        #expect(WorkFinishPolicy.plan(facts(.failed)).chime == .failed)
        var job = facts(artifacts: ["/a.md"])
        job.isJob = true
        #expect(WorkFinishPolicy.plan(job).open == .none, "a job's result waits on its card")
        let opening = WorkFinishPolicy.plan(facts(artifacts: ["/a.md", "/b.md"]))
        #expect(opening.open == .open("/a.md"))
        #expect(opening.chime == .artifactOpened)
        #expect(WorkFinishPolicy.plan(facts(artifacts: ["/a.md"], tutorial: true)).open == .holdForTutorial("/a.md"))
        #expect(WorkFinishPolicy.plan(facts(quiet: true)).speaks == false)
        #expect(WorkFinishPolicy.plan(facts(quiet: true)).bubble == false)
        #expect(WorkFinishPolicy.plan(facts(voice: false)).bubble, "voice off leaves the text bubble")
        #expect(WorkFinishPolicy.plan(facts(voice: false, text: false)).bubble == false)
        #expect(WorkFinishPolicy.plan(facts(needsUser: true)).speaks == false)
        #expect(WorkFinishPolicy.plan(facts(needsUser: true)).chime == .needsYou)
        #expect(WorkFinishPolicy.plan(facts(compat: true)).speaks == false)
        #expect(WorkFinishPolicy.plan(facts(summary: "  ")).speaks == false)
    }

    /// The auto-open runs only with no job identifier.
    @Test func aFinishedJobKeepsItsArtifactOnTheCardAndSpeaks() async throws {
        FileManager.default.createFile(atPath: "/tmp/job-report.md", contents: Data())
        defer { try? FileManager.default.removeItem(atPath: "/tmp/job-report.md") }
        let h = WorkHarness(); defer { h.cleanUp() }
        let voice = RecordingVoice()
        h.work.late.voice = voice
        h.work.finisher.sleep = { _ in await Task.yield() }
        h.runner.fallback = .reply("Made it.\n<SUMMARY>Your report is ready.</SUMMARY>\n<ARTIFACTS>\n/tmp/job-report.md\n</ARTIFACTS>")
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        _ = await h.finishedJob(id)
        #expect(await h.wait { !voice.narrated.isEmpty })
        #expect(h.chimes.jobs == [.launched, .finished])
        #expect(h.work.home.model.documentPath == nil)
        #expect(!voice.narrated[0].instruction.contains("already open"))
        withExtendedLifetime(voice) {}
    }

    @Test func aFinishedHelpiiOpensItsFirstArtifactOnceAndSpeaks() async throws {
        FileManager.default.createFile(atPath: "/tmp/report.md", contents: Data())
        defer { try? FileManager.default.removeItem(atPath: "/tmp/report.md") }
        let h = WorkHarness(); defer { h.cleanUp() }
        let voice = RecordingVoice()
        h.work.late.voice = voice
        h.work.finisher.sleep = { _ in await Task.yield() }
        h.runner.fallback = .reply("Made it.\n<SUMMARY>Your report is ready.</SUMMARY>\n<ARTIFACTS>\n/tmp/report.md\n/tmp/other.md\n</ARTIFACTS>")
        let helpii = h.work.jobs.roster.createHelpii(name: "Report Buddy", role: "Reports", oneLiner: "Writes")
        h.work.jobs.sendToHelpii(slug: helpii.slug, text: "go")
        #expect(await h.wait { !voice.narrated.isEmpty })
        #expect(h.chimes.jobs == [.launched, .artifactOpened])
        #expect(h.work.home.model.documentPath == "/tmp/report.md")
        #expect(h.presented.last == "helpii:\(helpii.slug)")
        #expect(voice.narrated[0].input == "Completed task result: Your report is ready.")
        #expect(voice.narrated[0].instruction.contains("already open"))
        withExtendedLifetime(voice) {}
    }

    @Test func settingsTurnSpeechOffAndABubbleTakesOver() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let voice = RecordingVoice()
        h.work.late.voice = voice
        h.defaults.set(false, forKey: SettingsKey.agentVoiceAnnouncements)
        var bubbles: [(String, TimeInterval)] = []
        h.work.showNotice = { bubbles.append(($0, $1)) }
        h.runner.fallback = .reply("Ok.\n<SUMMARY>Fixed.</SUMMARY>")
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        _ = await h.finishedJob(id)
        #expect(await h.wait { !bubbles.isEmpty })
        #expect(bubbles[0].0 == "Fixed.")
        #expect(bubbles[0].1 == 6)
        #expect(voice.narrated.isEmpty)
        withExtendedLifetime(voice) {}
    }

    @Test func quietStopsTheVoiceAndStoppedAndFailedLeaveSilentNotes() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let voice = RecordingVoice()
        h.work.late.voice = voice
        h.environment.companionState.isQuiet = true
        h.runner.script = [.reply("Ok.\n<SUMMARY>Fixed.</SUMMARY>"), .fail("boom")]
        let id = h.work.jobs.startJob(JobStartRequest(title: "Work", prompt: "go")).id
        _ = await h.finishedJob(id)
        #expect(voice.narrated.isEmpty)
        #expect(h.work.finisher.lastPlan?.speaks == false)
        let failing = h.work.jobs.startJob(JobStartRequest(title: "Boom", prompt: "try")).id
        _ = await h.finishedJob(failing)
        #expect(await h.wait { voice.notes.contains { $0.hasPrefix("[Agent progress]") } })
        #expect(voice.notes.first { $0.hasPrefix("[Agent progress]") }?.contains("FAILED") == true)
        withExtendedLifetime(voice) {}
    }

    @Test func aHeldArtifactOpensWhenTheTutorialEnds() async throws {
        FileManager.default.createFile(atPath: "/tmp/held.md", contents: Data())
        defer { try? FileManager.default.removeItem(atPath: "/tmp/held.md") }
        let h = WorkHarness(appFactsTutorial: true); defer { h.cleanUp() }
        h.runner.fallback = .reply("Ok.\n<ARTIFACTS>\n/tmp/held.md\n</ARTIFACTS>")
        let helpii = h.work.jobs.roster.createHelpii(name: "Held Buddy", role: "Holds", oneLiner: "Waits")
        h.work.jobs.sendToHelpii(slug: helpii.slug, text: "go")
        #expect(await h.wait { h.work.finisher.lastPlan != nil })
        #expect(h.work.home.model.documentPath == nil)
        h.work.finisher.releaseHeldArtifacts()
        #expect(h.work.home.model.documentPath == "/tmp/held.md")
    }

    @Test func theConversationPickerWritesWhatTheVoiceLaneReads() throws {
        #expect(DeveloperConversationKeys.model(thread: "T") == DeveloperThreadModel.modelKey(thread: "T"))
        #expect(DeveloperConversationKeys.effort(thread: "T") == DeveloperThreadModel.effortKey(thread: "T"))
        let h = WorkHarness(); defer { h.cleanUp() }
        let record = ConversationRecord(title: "c")
        try h.environment.conversations.save(record)
        try h.environment.conversations.setSelectedID(record.id)
        let developer = h.work.settings.models.developer
        #expect(developer.tools.conversationThread?() == record.threadKey)
        #expect(developer.tools.efforts == Effort.allCases.map(\.rawValue))
    }

    @Test func factoryResetForgetsThisAppsPermissions() {
        #expect(FactoryReset.arguments(bundleIdentifier: "com.devfamz.helpii") == ["reset", "All", "com.devfamz.helpii"])
        #expect(FactoryReset.relaunchArguments(bundlePath: "/Apps/HeyHelpii.app", waitingFor: 4321)
            == ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open -n \"$0\"", "/Apps/HeyHelpii.app", "4321"])
        #expect(FactoryReset.exitDelay == 0.25)
    }

    /// A folder with any other name is never touched.
    @Test func factoryResetRemovesTheWholeSupportFolderAndOnlyThat() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("reset-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let support = root.appendingPathComponent(AppPaths.supportFolderName, isDirectory: true)
        try FileManager.default.createDirectory(at: support.appendingPathComponent("helper"), withIntermediateDirectories: true)
        try "profile".write(to: support.appendingPathComponent("helper/about-the-user.md"), atomically: true, encoding: .utf8)
        try "{}".write(to: support.appendingPathComponent("state.json"), atomically: true, encoding: .utf8)
        let suite = "reset-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(true, forKey: "helpii.onboarding.completed.v2")
        #expect(FactoryReset.eraseSupportAndDefaults(support: support, defaults: defaults, bundle: suite))
        #expect(!FileManager.default.fileExists(atPath: support.path))
        #expect(defaults.object(forKey: "helpii.onboarding.completed.v2") == nil)
        #expect((defaults.persistentDomain(forName: suite) ?? [:]).isEmpty)
        let other = root.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        #expect(!FactoryReset.eraseSupportAndDefaults(support: other, defaults: defaults, bundle: nil))
        #expect(FileManager.default.fileExists(atPath: other.path))
    }

    @Test func theJobPromptTeachesAllNineTagsAndEachIsParsed() throws {
        // Format B (jobs) reports through ANSWER, format A (Helpiis) through SUMMARY. Together they teach all nine, with a real example of a parse.
        let job = LaneBuilder.configuration(for: .job).system
        let helpii = LaneBuilder.configuration(for: .helpii).system
        for tag in ["ANSWER", "ARTIFACTS", "LEARNED", "WAIT_FOR", "COMPUTER_USE_REQUEST"] { #expect(job.contains("<\(tag)>"), "\(tag)") }
        for tag in ["SUMMARY", "DONE_TITLE", "NEXT_ACTIONS", "ARTIFACTS", "LEARNED", "WAIT_FOR", "COMPUTER_USE_REQUEST"] { #expect(helpii.contains("<\(tag)>"), "\(tag)") }
        #expect(job.contains("repeat_this_job") && helpii.contains("repeat_this_job"))
        let taught = FinalReplyParser.tags.filter { job.contains("<\($0)>") || helpii.contains("<\($0)>") }
        #expect(taught.count == 8)
        #expect(FinalReplyParser.tags.count == 9)
        let reply = FinalReplyParser.parse("Body\n<SUMMARY>S</SUMMARY><DONE_TITLE>D</DONE_TITLE><ANSWER>{\"outcome\":\"Up 3\"}</ANSWER>", now: Date())
        #expect(reply.body == "Body")
        #expect(reply.summary == "S")
    }

    @Test func costFooterShowsOnlyWithTheDeveloperSection() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.usage = JobTurnUsage(model: "claude-sonnet-4", usage: AnthropicUsage(inputTokens: 1000, cacheCreationInputTokens: 0, cacheReadInputTokens: 500, outputTokens: 200))
        h.runner.fallback = .reply("Answer text.\n<SUMMARY>S</SUMMARY>")
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        _ = await h.finishedJob(id)
        #expect(await h.wait { h.work.jobs.costFooters[id] != nil })
        let footer = try #require(h.work.jobs.costFooters[id])
        #expect(footer.contains("this turn on"))
        h.work.home.refresh()
        #expect(h.work.home.turnCost(forReply: "Answer text.") == nil)
        h.defaults.set(true, forKey: SettingsKey.localDeveloperSection)
        h.work.home.refresh()
        #expect(h.work.home.turnCost(forReply: "Answer text.") == footer)
    }
}

@Suite(.serialized) @MainActor
struct WorkCardTests {
    private func item(_ id: String) -> DeckItem { DeckItem(subject: .job(id: id, isOffered: false), title: "T", state: .writing, isPinned: false) }

    @Test func aFinishedAnswerGetsItsCardFace() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.fallback = .reply(#"Done.<ANSWER>{"outcome":"Revenue up 3%","quiet":true}</ANSWER>"#)
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        _ = await h.finishedJob(id)
        let card = h.work.shelf.cardContent(for: item(id))
        #expect(card.answer?.line == "Revenue up 3%")
        #expect(card.face == .answer)
        #expect(card.jobID == id)
        #expect(card.whenLine.hasPrefix("Checked "), "a quiet answer says when it was checked: \(card.whenLine)")
    }

    @Test func aRunningCardShowsPlanAndLineAndAWaitingOneSaysWhatFor() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.events = [.plan([.init(text: "Read", status: .completed), .init(text: "Write", status: .inProgress)]), .tool(name: "read", argument: "a.md")]
        h.runner.script = [.hangUntilCancelled]
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        #expect(await h.wait { !h.runner.requests.isEmpty })
        var card = h.work.shelf.cardContent(for: item(id))
        #expect(card.plan?.steps.map(\.text) == ["Read", "Write"])
        #expect(card.plan?.steps.map(\.isDone) == [true, false] && card.plan?.doneCount == 1)
        let line = try #require(h.work.jobs.store.book.job(id: id)?.threadID.flatMap { h.work.ink.steps.lines[$0]?.text })
        #expect(line.contains("a.md"))
        #expect(card.currentStepLine == line)
        // The step's kind goes with the line when the card shows it, for its glyph.
        let kind = try #require(h.work.jobs.store.book.job(id: id)?.threadID.flatMap { h.work.ink.steps.lines[$0]?.kind.rawValue })
        #expect(card.liveLine != line || card.liveLineKind == kind)
        // A line with sites carries them to the card.
        let threadKey = try #require(h.work.jobs.store.book.job(id: id)?.threadID)
        h.work.ink.steps.record(InkWorkStep(kind: .read, object: "kayak.com", at: 0), threadID: threadKey, icons: [.site(host: "kayak.com")])
        h.work.ink.steps.tick(threadID: threadKey)
        if let shown = h.work.ink.steps.lines[threadKey], shown.text == "reading kayak.com" {
            let withIcons = h.work.shelf.cardContent(for: item(id))
            #expect(withIcons.liveLine != shown.text || withIcons.liveLineIcons == [.site(host: "kayak.com")])
        }
        #expect(card.taskIsRunning)
        let thread = try #require(h.work.jobs.store.book.job(id: id)?.threadID)
        let work = h.work
        let asking = Task { await work.execute(StreamedToolCall("ask_user", ["question": "Which?"]), threadKey: thread) }
        #expect(await h.wait { !h.work.jobs.questions.pending.isEmpty })
        card = h.work.shelf.cardContent(for: item(id))
        #expect(card.request == .userStep(step: "Which?"))
        h.work.jobs.questions.dismiss(h.work.jobs.questions.pending[0].id)
        _ = await asking.value
        h.work.jobs.stop(jobID: id)
        _ = await h.finishedJob(id)
    }

    @Test func retryAndDoneButtonsReachTheJob() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.fail("no")]
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        _ = await h.finishedJob(id)
        h.work.shelf.performRequest(jobID: id, title: "Retry")
        #expect(await h.wait { h.runner.requests.count == 2 })
    }
}

@Suite(.serialized) @MainActor
struct WorkSkillPanelTests {
    private func library(_ h: WorkHarness, count: Int) async throws -> [PowerUp] {
        for index in 0..<count {
            _ = try await h.work.skillsBridge.skills.createSkill(SkillWrite(displayName: "Skill \(index)", oneLiner: "one \(index)", blurb: "b", content: "Body \(index)", category: index == 0 ? "Writing" : "Design", tags: ["tag\(index)"]))
        }
        await h.work.skillsBridge.skills.refreshLibrary()
        return h.work.skillsBridge.skills.powerUps
    }

    @Test func thePanelHasItsSizeAndOpensThroughThePresenter() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.work.skillsPanels.open()
        #expect(h.panels.presented.last == .skills)
        #expect(WorkPanelSpec.skills.size == CGSize(width: 880, height: 700))
        #expect(WorkPanelSpec.skills.level == 0)
        #expect(h.work.skillsPanels.isOpen)
        h.work.skillsPanels.close()
        #expect(!h.work.skillsPanels.isOpen)
        #expect(h.work.home.handle(url: URL(string: "heyhelpii://skills")!))
        #expect(h.work.skillsPanels.isOpen)
    }

    @Test func aSkillExportedToAFileImportsBack() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let skill = try #require(try await library(h, count: 1).first)
        let model = h.work.skillsPanels.model
        try FileManager.default.createDirectory(at: h.root, withIntermediateDirectories: true)
        let file = h.root.appendingPathComponent("export.md")
        model.export(skill, to: file)
        #expect(model.error == nil)
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.hasPrefix("---\nname: Skill 0\n"))
        try await h.work.skillsBridge.skills.delete(skill)
        #expect(h.work.skillsBridge.skills.powerUps.isEmpty)
        model.importSkill(from: file)
        let back = try #require(h.work.skillsBridge.skills.powerUps.first)
        #expect(back.origin == .imported)
        #expect(back.displayName == "Skill 0")
        #expect(back.content == "Body 0")
        #expect(back.category == "Writing")
        #expect(back.tags == ["tag0"])
        #expect(model.selectedID == back.id)
        // An imported skill can be deleted from the panel; a catalog skill that isn't theirs can't.
        #expect(WorkSkillsModel.canDelete(back))
        #expect(!WorkSkillsModel.canDelete(PowerUp(id: "c", displayName: "C", isMine: false, origin: .library)))
        // A file that is not Markdown says so.
        let wrong = h.root.appendingPathComponent("notes.txt")
        try "x".write(to: wrong, atomically: true, encoding: .utf8)
        model.importSkill(from: wrong)
        #expect(model.error == SkillCopy.importNotMarkdown)
    }

    @Test func filtersSearchAndEmptyLines() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let all = try await library(h, count: 3)
        #expect(all.count == 3)
        let model = h.work.skillsPanels.model
        #expect(model.visibleSkills.count == 3)
        #expect(model.filterChips.prefix(3).map(\.title) == ["All", "My Skills", "Team"])
        model.filter = .category("Writing")
        #expect(model.visibleSkills.map(\.displayName) == ["Skill 0"])
        model.filter = .team
        #expect(model.visibleSkills.isEmpty)
        #expect(model.emptyLine == "No skills available yet.")
        model.filter = .all
        model.search = "TAG2"
        #expect(model.visibleSkills.map(\.displayName) == ["Skill 2"])
        model.search = "zzz"
        #expect(model.emptyLine == "No skills match \"zzz\"")
    }

    @Test func aFourthSkillAsksWhichToSwapAndChimesAndCatalogFollow() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let voice = RecordingVoice()
        h.work.late.voice = voice
        let all = try await library(h, count: 4)
        let model = h.work.skillsPanels.model
        for skill in all.prefix(3) { model.activate(skill) }
        #expect(model.manager.activePowerUpIDs.count == 3)
        #expect(model.swapCandidate == nil)
        model.activate(all[3])
        #expect(model.swapCandidate?.id == all[3].id)
        #expect(model.manager.isActive(all[3].id) == false)
        model.swap(out: all[0].id)
        #expect(model.manager.isActive(all[3].id))
        #expect(model.manager.isActive(all[0].id) == false)
        #expect(model.swapCandidate == nil)
        #expect(h.chimes.skills.isEmpty == false)
        #expect(h.work.jobs.standingSkills()?.isEmpty == false)
        withExtendedLifetime(voice) {}
    }

    @Test func createRunsAResearchJobAndFormRules() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.hangUntilCancelled]
        let panels = h.work.skillsPanels
        var opened = WorkCreateSkillModel(start: { [weak work = h.work] in await work?.startSkillResearch(topic: $0) }, update: { _, _ in throw CancellationError() })
        #expect(opened.step == .form)
        opened.next()
        #expect(opened.step == .form, "blank stays")
        opened.text = "editing YouTube videos"
        opened.next()
        #expect(opened.step == .confirm)
        // The small size is the edit form, not the confirm step.
        #expect(WorkCreateSkillModel.panelSize(step: .confirm) == CGSize(width: 500, height: 475))
        #expect(WorkCreateSkillModel.panelSize(step: .progress) == CGSize(width: 500, height: 475))
        #expect(WorkCreateSkillModel.panelSize(step: .edit) == CGSize(width: 460, height: 300))
        await opened.beginCreating()
        #expect(opened.step == .progress)
        #expect(await h.wait { !h.runner.requests.isEmpty })
        #expect(h.runner.requests[0].prompt.contains("editing YouTube videos"))
        #expect(h.work.skillResearchSlugs.count == 1)
        opened = WorkCreateSkillModel(start: { _ in nil }, update: { _, _ in throw CancellationError() })
        opened.text = "x"
        await opened.beginCreating()
        #expect(opened.step == .form)
        #expect(opened.error == SkillCopy.couldNotStartCreation)
        panels.openCreate()
        #expect(h.panels.presented.last == .createSkill)
        for id in h.work.jobs.tasks.keys { h.work.jobs.stop(jobID: id) }
        #expect(await h.wait { h.work.jobs.running.isEmpty })
    }

    @Test func orbitMovesAtItsRateAndKeepsItsPlaceAcrossAPause() {
        var orbit = WorkOrbitMath()
        #expect(abs(orbit.angle(at: 10) - 5.5) < 0.0001)
        orbit.pause(at: 10)
        #expect(abs(orbit.angle(at: 100) - 5.5) < 0.0001)
        orbit.resume(at: 20)
        #expect(abs(orbit.angle(at: 20) - 5.5) < 0.0001)
        #expect(abs(orbit.angle(at: 22) - 6.6) < 0.0001)
        let first = WorkOrbitMath.position(index: 0, count: 2, angle: 0)
        let second = WorkOrbitMath.position(index: 1, count: 2, angle: 0)
        #expect(abs(first.x - 44) < 0.0001)
        #expect(abs(second.x + 44) < 0.0001)
    }

    @Test func panelsLayOutOffscreen() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        _ = try await library(h, count: 2)
        let host = NSHostingView(rootView: WorkSkillsPanelView(model: h.work.skillsPanels.model, onCreate: {}, onEdit: { _ in }, onClose: {}))
        host.frame = NSRect(x: 0, y: 0, width: 880, height: 700)
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width == 880)
        let create = NSHostingView(rootView: WorkCreateSkillView(model: WorkCreateSkillModel(start: { _ in nil }, update: { _, _ in throw CancellationError() })))
        #expect(create.fittingSize.width == 500)
    }
}

@Suite(.serialized) @MainActor
struct WorkSeedingTests {
    private func bundle() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bundle-\(UUID().uuidString)", isDirectory: true)
        let skill = root.appendingPathComponent("sample-skill/references", isDirectory: true)
        try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
        try "Use the sample.".write(to: root.appendingPathComponent("sample-skill/SKILL.md"), atomically: true, encoding: .utf8)
        try "Tabs.".write(to: skill.appendingPathComponent("tabs.md"), atomically: true, encoding: .utf8)
        return root
    }

    @Test func seedingCopiesOnceAndAgainWhenTheBundleChanges() throws {
        let source = try bundle()
        defer { try? FileManager.default.removeItem(at: source) }
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("seeded-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: target) }
        let seeding = WorkSkillSeeding(bundled: source, skillsRoot: target)
        #expect(seeding.seed() == ["sample-skill"])
        #expect(seeding.seed().isEmpty)
        #expect(seeding.guidance(named: "sample-skill") == "Use the sample.")
        #expect(FileManager.default.fileExists(atPath: target.appendingPathComponent("bundled/sample-skill/references/tabs.md").path))
        try "New words.".write(to: source.appendingPathComponent("sample-skill/SKILL.md"), atomically: true, encoding: .utf8)
        #expect(seeding.seed() == ["sample-skill"])
        #expect(seeding.guidance(named: "sample-skill") == "New words.")
    }
}

@Suite(.serialized) @MainActor
struct WorkHUDAndSettingsTests {
    @Test func removingTheKeyResetsTheTipsAndLateModelsArrive() {
        let h = WorkHarness(); defer { h.cleanUp() }
        final class Catalogs: WorkSettingsCatalogs {
            var voiceLanguages: [SettingsLanguage] = []
            var voiceSections: [VoiceTileSection] = []
            var dictationLanguages: [SettingsLanguage] = []
            var models: [DeveloperModelChoice] = []
        }
        let catalogs = Catalogs()
        h.work.late.catalogs = catalogs
        #expect(h.work.settings.models.developer.models.isEmpty)
        catalogs.models = [DeveloperModelChoice(id: "claude-x", label: "X")]
        h.work.settings.refreshLateCatalogs()
        #expect(h.work.settings.models.developer.models.map(\.id) == ["claude-x"])
        withExtendedLifetime(catalogs) {}
    }

    @Test func hiddenSwitchesReadTheirKeysAndNoVendorLinksOrUpdates() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let hidden = HiddenPreferences(store: h.work.settings.store)
        #expect(hidden.isStreamModeEnabled == false)
        h.defaults.set(true, forKey: "HelpiiStreamMode")
        h.defaults.set(true, forKey: "isShakeToDetachEnabled")
        #expect(hidden.isStreamModeEnabled)
        #expect(hidden.isShakeToDetachEnabled)
        #expect(h.work.home.viewModel.account.planLabel.isEmpty, "no Free chip")
    }
}

@Suite(.serialized) @MainActor
struct WorkPortraitTests {
    @Test func theCursorColourMapsToItsClassicAndADressedHelpiiKeepsItsLook() throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        #expect(h.work.portraits.cursorChoice == .blue)
        h.defaults.set(OverlayCursorColorChoice.red.hex, forKey: SettingsKey.cursorColorHex)
        #expect(h.work.portraits.cursorChoice == .red)
        #expect(h.work.portraits.mainAppearance() == OverlayCursorColorChoice.red.classicAppearance)
        let helpii = h.work.jobs.roster.createHelpii(name: "Pat", role: "r", oneLiner: "o")
        let editor = WorkPortraitEditorModel(slug: helpii.slug, portraits: h.work.portraits)
        editor.appearance.hairstyle = HelpiiPortraitHairstyle.allCases.last!
        editor.save()
        let stored = h.work.portraits.portraits
        #expect(stored.portraitAppearancesBySlug[helpii.slug]?.hairstyle == HelpiiPortraitHairstyle.allCases.last!)
        #expect(stored.userCustomizedPortraitSlugs.contains(helpii.slug))
        // A starter assignment leaves a customized one alone.
        h.work.portraits.assignStarterPortrait(slug: helpii.slug)
        #expect(h.work.portraits.portraits.portraitAppearancesBySlug[helpii.slug]?.hairstyle == HelpiiPortraitHairstyle.allCases.last!)
    }

    /// The editor changes the accent too, and it is saved with the rest of the look.
    @Test func theEditorSavesTheAccentColour() throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let helpii = h.work.jobs.roster.createHelpii(name: "Sam", role: "r", oneLiner: "o")
        let editor = WorkPortraitEditorModel(slug: helpii.slug, portraits: h.work.portraits)
        let other = try #require(HelpiiPortraitColorway.allCases.first { $0 != editor.appearance.accentColor })
        let outfit = editor.appearance.outfitColor
        editor.appearance.accentColor = other
        editor.save()
        let stored = try #require(h.work.portraits.portraits.portraitAppearancesBySlug[helpii.slug])
        #expect(stored.accentColor == other && stored.outfitColor == outfit)
        #expect(HelpiiPortraitSkinTone.warmTan.displayName == "Warm tan")
    }

    @Test func theEditorOpensAsAPanelByDeepLink() {
        let h = WorkHarness(); defer { h.cleanUp() }
        #expect(h.work.home.handle(url: URL(string: "heyhelpii://portrait/pat")!))
        #expect(h.panels.presented.last == .portraitEditor)
    }

    @Test func changeLookOpensTheEditor() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let actions: HeyHelpiiWindowActions = h.work.home
        actions.changeLook(slug: "pat")
        #expect(h.panels.presented.last == .portraitEditor)
    }

    @Test func ambientFollowsReduceMotion() {
        #expect(WorkHomeAmbient(reduceMotion: true).motionFrozen)
        #expect(WorkHomeAmbient(reduceMotion: true).coreAnimationAmbientLife == false)
        #expect(WorkHomeAmbient(reduceMotion: false).motionFrozen == false)
    }
}

@Suite(.serialized) @MainActor
struct WorkLessonRowTests {
    @Test func aDormantBuildMakesNoRecorderAndOnMakesOne() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        #expect(h.work.lessons.beginRecording(question: "q", screenJPEG: Data(), canvasWidth: 1, canvasHeight: 1, displayFrame: .zero) == nil)
        #expect(h.work.lessons.recorder == nil)
        for key in [LessonFeatureFlags.keepsDrawingsInChatKey, LessonFeatureFlags.savesLessonsKey] { h.defaults.set(true, forKey: key) }
        #expect(h.work.lessons.beginRecording(question: "q", screenJPEG: Data(), canvasWidth: 1, canvasHeight: 1, displayFrame: .zero) != nil)
        #expect(h.work.lessons.recorder != nil)
        await h.work.lessons.finishAnswer(spokenLines: [])
        #expect(h.work.lessons.recorder == nil)
    }

    @Test func missingLessonsHaveNoPosterOrLength() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let id = UUID().uuidString
        #expect(h.work.notch.poster(forLessonID: id) == nil)
        #expect(h.work.notch.durationText(forLessonID: id) == nil)
        #expect(h.work.notch.durationText(forLessonID: "nope") == nil)
    }

    @Test func aStoredLessonGivesItsLengthAndItsPoster() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let lesson = HelpiiLesson(id: UUID(), title: "T", createdAt: Date(), question: "q", model: "m", canvasWidth: 10, canvasHeight: 10, displayWidth: 10, displayHeight: 10, lines: [], duration: 65, hasNarration: false)
        let folder = h.environment.paths.lessons.appendingPathComponent(lesson.id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(lesson).write(to: folder.appendingPathComponent(LessonFolderLayout.lesson))
        h.work.lessons.store.reload()
        await h.work.lessons.store.waitUntilLoaded()
        let stored = try #require(h.work.lessons.store.stored(id: lesson.id))
        #expect(h.work.notch.durationText(forLessonID: lesson.id.uuidString) == LessonTimeFormat.duration(65))
        #expect(h.work.notch.poster(forLessonID: lesson.id.uuidString) == nil, "no poster file")
        let image = NSImage(size: NSSize(width: 2, height: 2))
        image.lockFocus()
        NSColor.blue.setFill()
        NSRect(x: 0, y: 0, width: 2, height: 2).fill()
        image.unlockFocus()
        let data = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]))
        try data.write(to: stored.posterURL)
        var loaded = false
        _ = h.work.lessons.poster(lessonID: lesson.id.uuidString) { loaded = true }
        #expect(await h.wait { loaded })
        #expect(h.work.notch.poster(forLessonID: lesson.id.uuidString) != nil)
    }
}

@Suite(.serialized) @MainActor
struct WorkNoteAndViewerTests {
    @Test func aJobsNoteOpensAsPaperAndEverythingElseInTheViewer() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        let job = try #require(await h.finishedJob(id))
        let note = InkNotePaths.notePath(inFolder: job.folderPath)
        #expect(h.work.ink.noteID(forPath: note, jobs: h.work.jobs) == "job:\(id)")
        #expect(h.work.ink.noteID(forPath: job.folderPath + "/other.md", jobs: h.work.jobs) == nil)
        #expect(h.work.ink.noteID(forPath: "/tmp/note.md", jobs: h.work.jobs) == nil)
        try "# A heading\nA line".write(toFile: note, atomically: true, encoding: .utf8)
        #expect(h.work.ink.store.versions(for: "job:\(id)").isEmpty)
        let host = h.work.ink.noteHost(path: note, jobs: h.work.jobs)
        #expect(host != nil)
        #expect(h.work.ink.store.versions(for: "job:\(id)").isEmpty == false, "a note from before a relaunch loads")
        h.work.home.refresh()
        let files = h.work.home.viewModel.threads["job:\(id)"]?.turns.last?.files ?? []
        #expect(files.contains(note), "the note is a card in the thread")
    }

    @Test func aHelpiisNoteResolvesToo() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let helpii = h.work.jobs.roster.createHelpii(name: "Pat", role: "r", oneLiner: "o")
        let agents = HelpiiRosterRules.workspacePath(root: h.work.jobs.root.root(), slug: helpii.slug)
        let note = InkNotePaths.notePath(inFolder: (agents as NSString).deletingLastPathComponent)
        #expect(h.work.ink.noteID(forPath: note, jobs: h.work.jobs) == "helpii:\(helpii.slug)")
    }

    @Test func thePreviewProviderRoutesAndUsesTheImageLoader() {
        var asked: [String] = []
        DocumentPreviewInstaller.install(remoteImages: nil, noteHost: { path in
            asked.append(path)
            return path.hasSuffix("note.md") ? AnyView(Text("paper")) : nil
        })
        _ = HomeSpaceDocumentPreviewProvider.preview?("/j/note.md", true)
        _ = HomeSpaceDocumentPreviewProvider.preview?("/j/a.png", true)
        #expect(asked == ["/j/note.md", "/j/a.png"])
    }
}

@MainActor
@Suite(.serialized)
struct BinaryReadPassTests {
    @Test func theFormStallsAfterEightyLooksFifteenSecondsApart() async {
        var waits: [TimeInterval] = []
        var looks = 0
        let model = WorkCreateSkillModel(
            start: { _ in "job" }, update: { _, _ in throw CancellationError() }, finished: { _ in looks += 1; return nil },
            sleep: { waits.append($0) })
        await model.poll(handle: "job")
        #expect(looks == 80)
        #expect(waits == Array(repeating: 15, count: 80))
        #expect(model.error == SkillCopy.creationStalled)
    }

    @Test func aFinishedSkillStopsThePollAndOpensTheLibraryOnIt() async {
        var looks = 0
        var created: String?
        let model = WorkCreateSkillModel(
            start: { _ in "job" }, update: { _, _ in throw CancellationError() }, finished: { _ in looks += 1; return looks == 3 ? "slug" : nil },
            sleep: { _ in })
        model.onCreated = { created = $0 }
        await model.poll(handle: "job")
        #expect(looks == 3)
        #expect(created == "slug")
        #expect(model.error == nil)
    }

    @Test func aRealResearchJobIsFoundOnceItsDraftIsSaved() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.hangUntilCancelled]
        h.runner.events = [.searchResults([WebSearchHit(url: "https://example.com/a", title: "A")])]
        let job = try #require(await h.work.startSkillResearch(topic: "Knots"))
        #expect(await h.wait { !h.runner.requests.isEmpty })
        #expect(await h.work.finishedSkill(jobID: job) == nil, "still creating")
        _ = await h.work.execute(StreamedToolCall("save_researched_skill_draft", [
            "name": "Knots", "description": "Tying", "instructions": "Cross, tuck, pull.", "research_notes": "n", "source_urls": ["https://example.com/a"],
        ]), threadKey: h.runner.requests[0].threadKey)
        let found = await h.work.finishedSkill(jobID: job)
        #expect(found != nil)
        h.work.jobs.stop(jobID: job)
        _ = await h.finishedJob(job)
    }

    @Test func doInBackgroundOpensTheLibraryAndTheSkillDeepLinkSelects() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        var closed = false
        var backgrounded = false
        let model = WorkCreateSkillModel(start: { _ in "job" }, update: { _, _ in throw CancellationError() })
        model.close = { closed = true }
        model.onBackgrounded = { backgrounded = true }
        model.doInBackground()
        #expect(closed && backgrounded)

        #expect(h.work.home.handle(url: URL(string: "heyhelpii://skill/knots")!))
        #expect(h.work.skillsPanels.isOpen)
        #expect(await h.wait { h.work.skillsPanels.model.selectedID == "knots" })
    }

    @Test func aLogoIsLimitedThenStoredAndRemoved() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let skills = h.work.skillsBridge.skills
        let row = try await h.work.skillsBridge.skillBackend.create(SkillWrite(displayName: "Logoed", content: "Body"))
        await skills.refreshLibrary()
        let skill = try #require(skills.powerUps.first { $0.id == row.slug })
        let model = WorkCreateSkillModel(start: { _ in nil }, update: { try await skills.updateSkill(slug: $0, $1) }, editing: skill)
        #expect(model.step == .edit)

        model.setLogo(data: Data(count: WorkCreateSkillModel.logoLimit + 1), fileExtension: "png")
        #expect(model.error == "Logo must be under 2MB.")
        #expect(model.logoData == nil)
        model.setLogo(data: Data([1, 2, 3]), fileExtension: "gif")
        #expect(model.logoData == nil)
        model.setLogo(data: Data([1, 2, 3]), fileExtension: "webp")
        #expect(model.logoContentType == "image/webp")
        model.name = "Logoed 2"
        await model.saveEdit()
        let saved = try #require(skills.powerUps.first { $0.id == row.slug })
        #expect(saved.displayName == "Logoed 2")
        #expect(saved.content == "Body", "the edit form leaves the content")
        let file = try #require(saved.logoURL)
        #expect(FileManager.default.contents(atPath: file.path) == Data([1, 2, 3]))

        let again = WorkCreateSkillModel(start: { _ in nil }, update: { try await skills.updateSkill(slug: $0, $1) }, editing: saved)
        again.removeLogo()
        #expect(again.currentLogoURL == nil)
        await again.saveEdit()
        #expect(skills.powerUps.first { $0.id == row.slug }?.logoURL == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func theAuthorPageListsThatAuthorsSkills() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let skills = h.work.skillsBridge.skills
        let row = try await h.work.skillsBridge.skillBackend.create(SkillWrite(displayName: "Mine", content: "Body"))
        await skills.refreshLibrary()
        let model = h.work.skillsPanels.model
        let skill = try #require(skills.powerUps.first { $0.id == row.slug })
        let key = WorkSkillsModel.authorKey(skill)
        #expect(model.skills(byAuthor: key).contains { $0.id == row.slug })
        #expect(model.authorName(key) == skill.creator)
        #expect(WorkSkillsModel.authorCounts(skills: 1, people: 1) == ("1 skill", "1 person used their skills"))
        #expect(WorkSkillsModel.authorCounts(skills: 2, people: 0) == ("2 skills", "0 people used their skills"))
        model.selectedAuthor = key
        await model.prepareToOpen(preselected: nil)
        #expect(model.selectedAuthor == nil, "opening clears the author")
    }

    @Test func avatarHashAndGradientsAreStable() {
        // h = 'A' = 65, then 65 × 31 + 'b'(98) = 2113. 65 mod 6 = 5, 2113 mod 6 = 1.
        #expect(WorkSkillAvatar.gradient(for: "A").0 == "#8B5CF6")
        #expect(WorkSkillAvatar.gradient(for: "A").1 == "#EC4899")
        #expect(WorkSkillAvatar.gradient(for: "Ab").0 == "#EC4899")
        #expect(WorkSkillAvatar.gradient(for: "").0 == "#6366F1")
        #expect(WorkSkillAvatar.gradients.count == 6)
    }

    @Test func cardPaperTonesFollowTheStock() {
        let sky = ShelfWork.paper(stock: .sky)
        #expect(sky.fillHex == "#D7E5FF")
        #expect(sky.inkHex == "#1B3A8C")
        #expect(sky.softHex == "#EBF1FD")
        #expect(ShelfWork.paper(stock: .cream) == ArcCardPaper.cream)
    }

    @Test func userStepHasOnlyImDone() async throws {
        #expect(HelpiiCardFooterRequest.userStep(step: "s").buttons.map(\.title) == ["I'm done"])
    }

    @Test func aQuestionCardOpensHomeInsteadOfContinuingAStep() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.hangUntilCancelled]
        let job = h.work.jobs.startJob(JobStartRequest(title: "Ask", prompt: "Ask me"), offersCancelWindow: false)
        #expect(await h.wait { !h.runner.requests.isEmpty })
        var opened: String?
        h.work.shelf.openHomeAction = { opened = $0 }
        let waiting = Task { @MainActor in
            await h.work.execute(StreamedToolCall("ask_user", ["question": "Which?"]), threadKey: h.runner.requests[0].threadKey)
        }
        #expect(await h.wait { h.work.jobs.questions.question(jobID: job.id) != nil })
        h.work.shelf.performRequest(jobID: job.id, title: "I'm done")
        #expect(opened == "job:\(job.id)")
        #expect(h.work.jobs.questions.question(jobID: job.id) != nil, "still waiting")
        h.work.jobs.stop(jobID: job.id)
        waiting.cancel()
        _ = await h.finishedJob(job.id)
    }

    @Test func homeChimesOnlyForJobAndHelpiiSends() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let plan = try #require(HeyHelpiiWindowSendPlan(rawText: "Hi", files: [], target: .companion, input: .typed))
        h.work.home.send(plan, key: "main")
        #expect(h.chimes.textSends == 0, "the main thread's chime is submitText's")
        let job = h.work.jobs.startJob(JobStartRequest(title: "J", prompt: "P"), offersCancelWindow: false)
        _ = await h.finishedJob(job.id)
        h.work.home.send(try #require(HeyHelpiiWindowSendPlan(rawText: "More", files: [], target: .job(id: job.id, name: "J"), input: .typed)), key: "job:\(job.id)")
        #expect(h.chimes.textSends == 1)
    }

    @Test func autoOpenPrefersTheNotchUnlessTheWindowIsInUse() {
        let h = WorkHarness(); defer { h.cleanUp() }
        var notch: [String] = []
        h.work.home.openDocumentInNotch = { path, _ in notch.append(path); return true }
        h.work.home.isWindowInUse = { false }
        h.work.home.autoOpenDocument(path: "/a", threadID: nil, key: "job:x")
        #expect(notch == ["/a"])
        h.work.home.isWindowInUse = { true }
        h.work.home.autoOpenDocument(path: "/b", threadID: nil, key: "job:x")
        #expect(notch == ["/a"])
    }

    @Test func sidecarSuggestionsStayQuiet() {
        let h = WorkHarness(); defer { h.cleanUp() }
        #expect(h.work.proactive.coordinator.appTips.presentsLearningPrompts == false)
        #expect(h.work.proactive.adapters.availableLearningSkillIDs.isEmpty)
    }
}

/// open_artifact and reveal_artifact: job folders only for free, a launchable file or any outside path asks first.
@MainActor @Suite struct ArtifactGateTests {
    private func call(_ name: String, _ path: String) -> StreamedToolCall { StreamedToolCall(name, ["path": .string(path)]) }

    private func jobFolder(_ h: WorkHarness) async throws -> String {
        h.runner.script = [.reply("Done.")]
        let seam: any WorkInterface = h.work
        let id = try #require(await seam.startJob(JobStartRequest(title: "Write page", prompt: "Write the page")))
        let job = try #require(await h.finishedJob(id))
        return job.folderPath
    }

    @Test func aDocumentInAJobFolderOpensWithNoCard() async throws {
        let h = WorkHarness()
        defer { h.cleanUp() }
        let folder = try await jobFolder(h)
        let path = folder + "/report.md"
        FileManager.default.createFile(atPath: path, contents: Data("hi".utf8))
        _ = await h.work.execute(call("open_artifact", path), threadKey: nil)
        #expect(h.opened.map(\.path).map { $0.hasSuffix(path) } == [true])  // Resolved: `/var` is a link to `/private/var`.
        _ = await h.work.execute(call("reveal_artifact", path), threadKey: nil)
        #expect(h.revealed.map { $0.hasSuffix(path) } == [true])
    }

    @Test func anOutsidePathDoesNotOpenWithoutAYes() async throws {
        let h = WorkHarness()
        defer { h.cleanUp() }
        let result = try #require(await h.work.execute(call("open_artifact", "/Applications/Calculator.app"), threadKey: nil))
        #expect(result.isError)
        #expect(h.opened.isEmpty)
        let revealed = try #require(await h.work.execute(call("reveal_artifact", "/etc/hosts"), threadKey: nil))
        #expect(revealed.isError)
        #expect(h.revealed.isEmpty)
    }

    @Test func aScriptAJobWroteAsksEvenInsideItsFolder() async throws {
        let h = WorkHarness()
        defer { h.cleanUp() }
        let folder = try await jobFolder(h)
        let path = folder + "/run.command"
        FileManager.default.createFile(atPath: path, contents: Data("#!/bin/sh".utf8))
        h.environment.approvals.surfaceAppeared()
        defer { h.environment.approvals.surfaceDisappeared() }
        let task = Task { await h.work.execute(call("open_artifact", path), threadKey: nil) }
        for _ in 0..<500 where h.environment.approvals.pending.isEmpty { try await Task.sleep(nanoseconds: 2_000_000) }
        #expect(h.environment.approvals.pending.first?.payload.hasSuffix(path) == true)
        #expect(h.opened.isEmpty)
        h.environment.approvals.resolve(h.environment.approvals.pending[0].id, .allowOnce)
        _ = await task.value
        #expect(h.opened.map(\.path).map { $0.hasSuffix(path) } == [true])
    }

    @Test func thePlainDocumentRuleRefusesWhatLaunches() {
        for name in ["a.command", "a.app", "a.sh", "a.py", "a.scpt", "a.webloc", "a.pkg", "a.terminal", "noextension"] {
            #expect(!ArtifactOpening.isPlainDocument(URL(fileURLWithPath: "/x/" + name)), "\(name)")
        }
        for name in ["a.pdf", "a.png", "a.md", "a.txt", "a.docx", "a.xlsx", "a.csv", "a.mp4", "a.html"] {
            #expect(ArtifactOpening.isPlainDocument(URL(fileURLWithPath: "/x/" + name)), "\(name)")
        }
    }
}

/// The walk over fake elements.
@Suite struct BrowserAddressWalkTests {
    @Test func theAddressFieldIsFoundAndWebContentIsNotEntered() {
        let inPage = BrowserAddressWalk.Node(value: "https://inside.example.com", description: "address and search")
        let web = BrowserAddressWalk.Node(role: "AXWebArea", children: { [inPage] })
        let field = BrowserAddressWalk.Node(value: "example.com/pay", identifier: "WEB_BROWSER_ADDRESS_AND_SEARCH_FIELD")
        let toolbar = BrowserAddressWalk.Node(children: { [BrowserAddressWalk.Node(value: "other", title: "Back"), field] })
        let window = BrowserAddressWalk.Node(children: { [web, toolbar] })
        #expect(BrowserAddressWalk.addressValue(from: window) == "example.com/pay")
        #expect(BrowserAddressWalk.addressValue(from: BrowserAddressWalk.Node(children: { [web] })) == nil)
        #expect(BrowserAddressWalk.addressValue(from: window, isExpired: { true }) == nil)
    }

    @Test func typedSearchTextIsNoAddress() {
        #expect(BrowserAddressWalk.normalized(" example.com/pay ") == "https://example.com/pay")
        #expect(BrowserAddressWalk.normalized("https://a.example.com") == "https://a.example.com")
        #expect(BrowserAddressWalk.normalized("two words") == nil)
        #expect(BrowserAddressWalk.normalized("nodot") == nil)
    }

    @Test func browsersAreKnownByBundle() {
        #expect(BrowserAddressWalk.isBrowser(bundleID: "com.apple.Safari"))
        #expect(BrowserAddressWalk.isBrowser(bundleID: "com.google.Chrome.canary"))
        #expect(!BrowserAddressWalk.isBrowser(bundleID: "com.apple.finder"))
        #expect(!BrowserAddressWalk.isBrowser(bundleID: nil))
    }
}

@MainActor private func glyphHostedSubviews(_ view: some View) -> [NSView] {
    let host = NSHostingView(rootView: view)
    host.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
    host.layoutSubtreeIfNeeded()
    var found: [NSView] = [], stack: [NSView] = [host]
    while let next = stack.popLast() {
        found.append(next)
        stack.append(contentsOf: next.subviews)
    }
    return found
}

@MainActor @Suite(.serialized) struct SkillGlyphMotionTests {
    /// The base offset keeps the angle across a pause.
    @Test func pausedCopyUsesTheContractPathAndResumeKeepsItsAngle() {
        var orbit = WorkOrbitMath()
        orbit.pause(at: 10)
        orbit.resume(at: 20)
        #expect(abs(orbit.baseOffset + 5.5) < 0.0001)
        let path = CoreAnimationOrbitPath.skill(index: 1, count: 2, baseOffset: orbit.baseOffset)
        #expect(path.orbitRadius == 44 && path.bobAmplitude == 2.5 && path.bobAngularSpeed == 1.6)
        let point = path.position(at: 20)
        let angle = 0.55 * 20 + orbit.baseOffset + .pi
        #expect(abs(point.x - 44 * cos(angle)) < 0.0001)
        #expect(abs(point.y - (44 * sin(angle) + 2.5 * sin(1.6 * 20 + 2.1))) < 0.0001)
    }

    @Test func glyphAndShimmerHostTheRenderServerLoops() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let manager = h.work.skillsBridge.skills
        _ = try await manager.createSkill(SkillWrite(displayName: "Orbiter", content: "Body"))
        await manager.refreshLibrary()
        let skill = try #require(manager.powerUps.first)
        _ = manager.activate(skill)
        let model = WorkSkillsModel(manager: manager)
        let orbiters = glyphHostedSubviews(WorkSkillGlyph(model: model)).compactMap { $0 as? CoreAnimationOrbitHostView }
        #expect(orbiters.count == manager.activeSkills.count && !orbiters.isEmpty)
        #expect(glyphHostedSubviews(WorkSkillListShimmerRow()).contains { $0 is CoreAnimationPingPongHostView })
        #expect(!model.showsShimmerRows)  // Only during the opening refresh with nothing to list.
    }
}

/// The artifacts tool, open and reveal, through `WorkFeature.execute` over fakes.
@MainActor @Suite(.serialized) struct ToolFindingsTests {
    private func run(_ h: WorkHarness, _ name: String, _ input: [String: JSONValue], thread: String? = nil) async throws -> ToolRunResult {
        try #require(await h.work.execute(StreamedToolCall(name, JSONValue.object(input)), threadKey: thread))
    }

    private func finishedFolder(_ h: WorkHarness) async throws -> (id: String, folder: String) {
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        let job = try #require(await h.finishedJob(id))
        return (id, job.folderPath)
    }

    @Test func aRewordedSpawnInsideTheWindowIsRefusedWhateverTheSlugAndNamesTheWork() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let first = try await run(h, "sessions_spawn", ["task": "Write the quarterly sales report for Acme", "label": "Report"])
        #expect(first.content["status"]?.stringValue == "started")
        let again = try await run(h, "sessions_spawn", ["task": "write QUARTERLY sales report for Acme please", "helpii_slug": "someone"])
        #expect(again.content["status"]?.stringValue == "already_started")
        #expect(again.content["message"]?.stringValue?.contains("moment ago (") == true)
        let other = try await run(h, "sessions_spawn", ["task": "Book a table for dinner tomorrow evening"])
        #expect(other.content["status"]?.stringValue == "started")
    }

    @Test func aFailedStartDoesNotBlockTheRetry() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        var calls = 0
        let refused = await h.work.guardedSpawn(task: "Write the report now") {
            calls += 1
            return ToolRunResult(content: ToolResults.status("error", message: "no"), isError: true)
        }
        #expect(refused.isError)
        _ = await h.work.guardedSpawn(task: "Write the report now") {
            calls += 1
            return ToolRunResult(content: ToolResults.spawned(jobID: "j", who: "Report", sayLine: "On it."))
        }
        let third = await h.work.guardedSpawn(task: "Write the report now") {
            calls += 1
            return ToolRunResult(content: .object([:]))
        }
        #expect(calls == 2)
        #expect(third.content["status"]?.stringValue == "already_started")
    }

    @Test func artifactsListNewestFirstWithAtMostEightAndAPreview() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let (id, folder) = try await finishedFolder(h)
        let output = folder + "/output"
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        for index in 0..<10 {
            let path = "\(output)/file\(index).txt"
            try "text \(index)".write(toFile: path, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000 + Double(index) * 100)], ofItemAtPath: path)
        }
        let result = try await run(h, "helpii_artifacts", ["job_id": .string(id)])
        #expect(result.content["status"]?.stringValue == "ok")
        let files = try #require(result.content["files"]?.arrayValue)
        #expect(files.count == 8)
        #expect(files.first?["name"]?.stringValue == "file9.txt")
        #expect(files.first?["kind"]?.stringValue == "txt")
        #expect(files.first?["opening_text"]?.stringValue == "text 9")
        #expect(files.first?["modified"]?.stringValue != nil)
        #expect(result.content["note"]?.stringValue == HelpiiArtifactsTool.listNote)
        #expect(result.content["job_title"]?.stringValue != nil)
    }

    @Test func artifactReadMatchesByWordsAndCapsTheText() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let (id, folder) = try await finishedFolder(h)
        let output = folder + "/output"
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        try String(repeating: "a", count: 13000).write(toFile: output + "/Q3 Sales Report.md", atomically: true, encoding: .utf8)
        try "<html><script>x()</script><p>Hi &amp; bye</p></html>".write(toFile: output + "/page.html", atomically: true, encoding: .utf8)
        try Data([0, 1, 2]).write(to: URL(fileURLWithPath: output + "/blob.bin"))
        let big = try await run(h, "helpii_artifacts", ["job_id": .string(id), "file": "sales q3"])
        #expect(big.content["file"]?["text"]?.stringValue?.count == 12001)
        #expect(big.content["file"]?["truncated"]?.boolValue == true)
        let page = try await run(h, "helpii_artifacts", ["job_id": .string(id), "file": "PAGE.HTML"])
        #expect(page.content["file"]?["text"]?.stringValue == "Hi & bye")
        let blob = try await run(h, "helpii_artifacts", ["job_id": .string(id), "file": "blob.bin"])
        #expect(blob.content["text_note"]?.stringValue == HelpiiArtifactsTool.noTextNote)
        let none = try await run(h, "helpii_artifacts", ["job_id": .string(id), "file": "zzz"])
        #expect(none.content["status"]?.stringValue == "not_found")
        #expect(none.content["files"]?.arrayValue?.count == 3)
    }

    @Test func aListedFileOutsideTheFolderIsNotRead() {
        let artifact = HelpiiArtifactsTool.Artifact(path: "/etc/hosts", isLink: false)
        let result = HelpiiArtifactsTool.result(base: [:], displayName: "X", artifacts: [artifact], file: "hosts", folder: "/tmp/none", mayRead: { _ in false })
        #expect(result["text_note"]?.stringValue == HelpiiArtifactsTool.outsideNote)
        #expect(result["file"]?["text"] == nil)
    }

    @Test func aHelpiiCallWorksAndAnUnknownSlugListsTheKnownOnes() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let helpii = h.work.jobs.roster.createHelpii(name: "Rae", role: "", oneLiner: "")
        let empty = try await run(h, "helpii_artifacts", ["helpii_slug": .string(helpii.slug)])
        #expect(empty.content["status"]?.stringValue == "ok")
        #expect(empty.content["helpii_name"]?.stringValue == "Rae")
        #expect(empty.content["message"]?.stringValue == "Rae hasn't made any files yet. Its answers live in its replies (helpii_memory).")
        let unknown = try await run(h, "helpii_artifacts", ["helpii_slug": "nobody"])
        #expect(unknown.content["status"]?.stringValue == "unknown_helpii")
        #expect(unknown.content["known_slugs"]?.arrayValue?.contains(.string(helpii.slug)) == true)
    }

    @Test func revealRefusesAURLAndOpenAsksBeforeOpeningOne() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let reveal = try await run(h, "reveal_artifact", ["path": "https://example.com/a"])
        #expect(reveal.content["status"]?.stringValue == "blocked")
        #expect(reveal.content["summary"]?.stringValue == "a is a web address, not a local file that can be revealed.")
        h.environment.approvals.surfaceAppeared()
        defer { h.environment.approvals.surfaceDisappeared() }
        let task = Task { await h.work.execute(StreamedToolCall("open_artifact", ["path": "https://example.com/a"]), threadKey: nil) }
        for _ in 0..<500 where h.environment.approvals.pending.isEmpty { try await Task.sleep(nanoseconds: 2_000_000) }
        #expect(h.opened.isEmpty)
        h.environment.approvals.resolve(h.environment.approvals.pending[0].id, .allowOnce)
        let opened = await task.value
        #expect(h.opened.map(\.absoluteString) == ["https://example.com/a"])
        #expect(opened?.content["status"]?.stringValue == "completed")
        #expect(opened?.content["result"]?["openedPath"] == .null)
    }

    @Test func aMissingFileOpensItsNearestFolderAndSaysSo() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let (_, folder) = try await finishedFolder(h)
        let result = try await run(h, "open_artifact", ["path": .string(folder + "/gone/report.md")])
        #expect(h.opened.map { $0.path.hasSuffix(folder) } == [true])
        #expect(result.content["summary"]?.stringValue == "Couldn't find report.md, so I opened the closest folder that exists.")
        #expect(result.content["result"]?["fileExists"]?.boolValue == false)
    }

    @Test func aFailedOpenIsReported() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let (_, folder) = try await finishedFolder(h)
        h.work.platform.openURLReporting = { _ in false }
        FileManager.default.createFile(atPath: folder + "/a.pdf", contents: Data("x".utf8))
        let result = try await run(h, "open_artifact", ["path": .string(folder + "/a.pdf")])
        #expect(result.isError)
        #expect(result.content["status"]?.stringValue == "failed")
        #expect(result.content["summary"]?.stringValue == "Could not open a.pdf.")
    }

    @Test func aRelativePathBelongsToTheNamedJobAndAnIdAloneOpensItsFirstResult() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let (_, firstFolder) = try await finishedFolder(h)
        let (second, folder) = try await finishedFolder(h)
        #expect(firstFolder != folder)
        FileManager.default.createFile(atPath: folder + "/r.pdf", contents: Data("x".utf8))
        FileManager.default.createFile(atPath: firstFolder + "/r.pdf", contents: Data("y".utf8))
        h.work.jobs.store.mutate(second) { $0.artifactEntries = [folder + "/r.pdf"] }
        _ = try await run(h, "open_artifact", ["path": "r.pdf", "job_id": .string(second)])
        #expect(h.opened.last?.path.hasSuffix(folder + "/r.pdf") == true)
        _ = try await run(h, "open_artifact", ["job_id": .string(second)])
        #expect(h.opened.count == 2)
        #expect(h.opened.last?.path.hasSuffix(folder + "/r.pdf") == true)
    }

    @Test func nothingToOpenIsBlocked() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let result = try await run(h, "open_artifact", [:])
        #expect(result.content["status"]?.stringValue == "blocked")
    }

    @Test func nearestFolderEndsAtHome() {
        #expect(ArtifactAction.nearestFolder(of: "/a/b/c") { $0 == "/a" } == "/a")
        #expect(ArtifactAction.nearestFolder(of: "/a/b/c") { _ in false } == NSHomeDirectory())
    }

    @Test func cardTextFollowsThePaperStock() {
        #expect(ShelfWork.paper(stock: .sky).textInkHex == "#0E1A1F")
        #expect(ShelfWork.paper(stock: .blush).textInkHex == "#2C1418")
        #expect(ShelfWork.paper(stock: .cream).textInkHex == "#2B2620")
    }
}
