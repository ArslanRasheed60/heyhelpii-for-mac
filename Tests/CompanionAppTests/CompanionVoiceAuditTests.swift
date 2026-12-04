import HelpiiModel
import HelpiiSound
import Foundation
import AppCore
import ShortcutsKit
import SystemContext
import Testing
import VoiceKit

@testable import CompanionApp

/// Through the Companion over fakes.
@MainActor @Suite struct CompanionVoiceAuditTests {
    @Test func readAloudOnSpeaksATypedReply() async {
        let rig = CompanionRig(replies: [FakeTransport.text("Just words.")])
        defer { rig.cleanUp() }
        rig.defaults.set(true, forKey: SharedPreferenceKey.readAloud)
        let c = rig.composition!
        c.submitText("what is this", attachments: [], threadKey: nil)
        await rig.finishTurn()
        #expect(c.state.textResponseStreamingText == "Just words.")
        #expect(await waitUntil { rig.lines.said.last == "Just words." })
    }

    @Test func readAloudOffKeepsATypedReplySilent() async {
        let rig = CompanionRig(replies: [FakeTransport.text("Just words.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.submitText("what is this", attachments: [], threadKey: nil)
        await rig.finishTurn()
        #expect(c.state.textResponseStreamingText == "Just words.")
        #expect(rig.lines.said.isEmpty)
    }

    @Test func aFinishedReplyHoldsBothFlagsForItsCard() async {
        let rig = CompanionRig(replies: [FakeTransport.text("Just words.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.submitText("what is this", attachments: [], threadKey: nil)
        await rig.finishTurn()
        #expect(c.state.isTextResponseInProgress)
        #expect(c.state.textResponseHasFinishedStreaming)
    }

    @Test func noKeyEndsTheTypedTurn() async {
        let rig = CompanionRig(replies: [], key: nil)
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.submitText("what is this", attachments: [], threadKey: nil)
        #expect(c.state.isTextResponseInProgress)
        await rig.finishTurn()
        #expect(!c.state.isTextResponseInProgress)
        #expect(!c.state.textResponseHasFinishedStreaming)
    }

    @Test func aRejectedTurnEndsTheTypedTurn() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        rig.capture.fails = true
        let c = rig.composition!
        c.submitText("what is this", attachments: [], threadKey: nil)
        await rig.finishTurn()
        #expect(!c.state.isTextResponseInProgress)
    }

    @Test func escapeOnATypedReplyStopsTheTurn() async {
        let rig = CompanionRig(replies: [FakeTransport.text("Too late.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.submitText("what is this", attachments: [], threadKey: nil)
        let task = c.turnTask
        c.perform(escape: .cancelNotchTextResponse)
        #expect(c.turnTask == nil)
        await task?.value
        #expect(!c.state.textResponseHasFinishedStreaming)
        #expect(!c.state.isTextResponseInProgress)
    }

    @Test func aRefusedScreenGateStopsATypedTurn() async {
        let rig = CompanionRig(replies: []) { system in
            system.permissionReader = FakePermissions(status: PermissionStatus(accessibility: true, screenRecording: false, microphone: true, screenContent: true))
        }
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.permissionPollTick()
        c.submitText("what is this", attachments: [], threadKey: nil)
        #expect(!c.state.isTextResponseInProgress)
        #expect(c.turnTask == nil)
        #expect(rig.chimes.played.contains(.typedTextSubmitted))
    }

    @Test func anOnboardingTurnLetsEscapeThrough() async {
        let rig = CompanionRig(replies: [FakeTransport.text("Hi.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.runAppTurn(words: "[Onboarding] tour", isOnboarding: true)
        #expect(await waitUntil { c.currentEscapeSurfaces().isOnboardingTurnInFlight })
        var arms = EscapeArmState()
        let decision = EscapePriorityChain.decide(c.currentEscapeSurfaces(), arms: &arms, now: 0)
        #expect(decision.step == 12)
        #expect(!decision.consumed)
        await rig.finishTurn()
        #expect(!c.currentEscapeSurfaces().isOnboardingTurnInFlight)
    }

    @Test func commentaryIsOneNotePerJobAndGoesWhenItEnds() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.relayAgentCommentary(key: "t", name: "Report", helpiiSlug: nil, text: "first")
        c.relayAgentCommentary(key: "t", name: "Report", helpiiSlug: nil, text: "  reading\n\n the file  ")
        c.relayAgentCommentary(key: "u", name: "Ada", helpiiSlug: "ada", text: "writing")
        let texts = c.pendingNotes.map(\.text)
        #expect(texts.filter { $0.contains("Report") }.count == 1)
        #expect(texts.contains { $0.contains("Job \"Report\" is still busy; its latest words: \"reading the file\"") })
        #expect(texts.contains { $0.contains("Helpii \"Ada\" (helpii_slug: ada)") })
        c.clearAgentCommentary(key: "t")
        #expect(!c.pendingNotes.contains { $0.text.contains("Report") })
    }

    @Test func commentaryIsCappedAt240() {
        let long = CompanionFeature.normalizedCommentary(String(repeating: "a", count: 300))
        #expect(long.count == 241)
        #expect(long.hasSuffix("…"))
    }

    @Test func aMarkGoesIntoTheJobStartedFromThatPress() async throws {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let work = FakeWork()
        rig.environment.features.work = work
        work.spawnResult = ToolRunResult(content: ToolResults.spawned(jobID: "j", who: "Job", sayLine: "On it."))
        let c = rig.composition!
        c.voiceExtras.lastSubmittedHighlight = ("While asking, the user circled the center area.", nil, Data([1, 2, 3]))
        _ = await c.execute(StreamedToolCall(id: "s", name: "sessions_spawn", input: ["task": "Fix this"]), threadKey: "t", turnID: "x")
        let sent = try #require(work.executedCalls.first)
        #expect(sent.input["task"]?.stringValue?.hasPrefix("Fix this\n\nThe user highlighted part of the attached screenshot") == true)
        #expect(sent.input["task"]?.stringValue?.contains("circled the center area") == true)
        let path = try #require(sent.input[CompanionHighlightInput.imagePath]?.stringValue)
        #expect(FileManager.default.contents(atPath: path) == Data([1, 2, 3]))
    }

    @Test func noMarkLeavesTheJobAlone() async throws {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let work = FakeWork()
        rig.environment.features.work = work
        work.spawnResult = ToolRunResult(content: ToolResults.spawned(jobID: "j", who: "Job", sayLine: "On it."))
        _ = await rig.composition.execute(StreamedToolCall(id: "s", name: "sessions_spawn", input: ["task": "Fix this"]), threadKey: "t", turnID: "x")
        #expect(work.executedCalls.first?.input["task"]?.stringValue == "Fix this")
    }

    /// With no mark, a new job is told what is open now; with one, what was open at that press; a Helpii's message is
    /// not.
    @Test func aNewJobIsToldTheOpenPage() async throws {
        let rig = CompanionRig(replies: []) { system in system.readOpenDocument = { .webPage("https://example.com/a") } }
        defer { rig.cleanUp() }
        let work = FakeWork()
        rig.environment.features.work = work
        work.spawnResult = ToolRunResult(content: ToolResults.spawned(jobID: "j", who: "Job", sayLine: "On it."))
        let c = rig.composition!
        _ = await c.execute(StreamedToolCall(id: "s", name: "sessions_spawn", input: ["task": "Sum it up"]), threadKey: "t", turnID: "x")
        let now = work.executedCalls.last?.input[CompanionHighlightInput.openContext]?.stringValue
        #expect(now == "Context: this page is open in the user's browser right now: https://example.com/a — if the task is about its contents, fetch that page (or search the web) rather than trusting the part visible in the screenshot.")
        #expect(work.executedCalls.last?.input["task"]?.stringValue == "Sum it up")

        c.voiceExtras.lastSubmittedHighlight = ("While asking, the user circled the center area.", nil, nil)
        c.voiceExtras.lastSubmittedDocument = .file(path: "/Users/me/Plan.docx")
        _ = await c.execute(StreamedToolCall(id: "s2", name: "sessions_spawn", input: ["task": "Fix this"]), threadKey: "t", turnID: "x")
        #expect(work.executedCalls.last?.input[CompanionHighlightInput.openContext]?.stringValue?.hasPrefix("Context: this file is open on the user's screen right now: /Users/me/Plan.docx — if the task concerns it") == true)

        c.voiceExtras.lastSubmittedDocument = nil
        _ = await c.execute(StreamedToolCall(id: "s3", name: "sessions_spawn", input: ["task": "Fix that"]), threadKey: "t", turnID: "x")
        #expect(work.executedCalls.last?.input[CompanionHighlightInput.openContext] == nil)

        c.voiceExtras.lastSubmittedHighlight = nil
        _ = await c.execute(StreamedToolCall(id: "s4", name: "sessions_spawn", input: ["task": "Ask Ada", "helpii_slug": "ada"]), threadKey: "t", turnID: "x")
        #expect(work.executedCalls.last?.input[CompanionHighlightInput.openContext] == nil)
    }

    @Test func settledPollingDoesNotRequireEveryTick() {
        let rig = CompanionRig(replies: []) { system in
            system.permissionReader = FakePermissions(status: PermissionStatus(accessibility: true, screenRecording: true, microphone: true, screenContent: true))
        }
        defer { rig.cleanUp() }
        rig.defaults.set(true, forKey: SharedPreferenceKey.onboardingCompleted)
        let c = rig.composition!
        c.permissionPollTick()
        #expect(!c.pollGate.requiresEveryTick)
    }

    @Test func absentRecordingsKeyMeansProtected() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let host = rig.composition.compatibilityHost!
        #expect(!host.isShowInScreenRecordingsEnabled)
        rig.defaults.set(true, forKey: SharedPreferenceKey.showInScreenRecordings)
        #expect(host.isShowInScreenRecordingsEnabled)
    }
}
