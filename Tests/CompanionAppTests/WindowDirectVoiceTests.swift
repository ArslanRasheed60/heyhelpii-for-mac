import HelpiiModel
import Foundation
import AppCore
import Testing
@testable import CompanionApp

/// Talk straight to the open chat.
@MainActor @Suite(.serialized) struct WindowDirectVoiceTests {
    @Test func aPressOverAnAgentsChatSendsTheWordsThereAndRunsNoTurn() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        rig.earsTranscript = "book the earlier flight"
        var sent: [(String, String)] = []
        c.shellHooks.windowDirectVoiceKey = { "job:42" }
        c.shellHooks.sendVoiceToWindowChat = { key, words in sent.append((key, words)); return true }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(sent.map(\.0) == ["job:42"])
        #expect(sent.map(\.1) == ["book the earlier flight"])
        #expect(rig.transport.bodies.isEmpty)
        #expect(c.state.voiceState == .idle)
        #expect(c.windowDirectVoice == nil)
    }

    @Test func withThePointerElsewhereTheVoiceTurnRunsAsUsual() async {
        let rig = CompanionRig(replies: [FakeTransport.text("Hello.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        var sent = 0
        c.shellHooks.windowDirectVoiceKey = { nil }
        c.shellHooks.sendVoiceToWindowChat = { _, _ in sent += 1; return true }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(sent == 0)
        #expect(rig.transport.bodies.count == 1)
    }

    @Test func whenTheChatCannotTakeItTheVoiceTurnRuns() async {
        let rig = CompanionRig(replies: [FakeTransport.text("Hello.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.shellHooks.windowDirectVoiceKey = { "helpii:gone" }
        c.shellHooks.sendVoiceToWindowChat = { _, _ in false }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(rig.transport.bodies.count == 1)
    }

    @Test func anArmedJobFollowUpWinsOverTheWindow() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        var asked = 0
        c.shellHooks.windowDirectVoiceKey = { asked += 1; return "job:42" }
        c.armJobFollowUpPress(jobID: "7")
        rig.shortcuts.subject.send(.voice(.pressed))
        #expect(c.windowDirectVoice == nil)
        #expect(asked == 0)
        rig.shortcuts.subject.send(.voice(.released))
        await rig.finishTurn()
    }
}
