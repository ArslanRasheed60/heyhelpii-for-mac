import HelpiiModel
import Foundation
import AppCore
import Testing
@testable import CompanionApp

/// Settings › Developer › "Start a fresh session".
@MainActor @Suite(.serialized) struct FreshSessionTests {
    private func userTexts(_ body: JSONValue) -> String {
        let data = (try? JSONEncoder().encode(body["messages"] ?? .null)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    @Test func theNextTurnStartsFromTurnOneAndTheChatStays() async throws {
        let written = "<profile>NO_CHANGE</profile>\n<note>\n## What happened\n- asked about France\n</note>\n<open_items></open_items>"
        let rig = CompanionRig(replies: [FakeTransport.text("The capital is Paris."), FakeTransport.text(written), FakeTransport.text("Fresh answer.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.submitText("what is the capital of France", attachments: [], threadKey: nil)
        await rig.finishTurn()
        let before = try #require(rig.environment.conversations.all().first)
        #expect(before.thread != ConversationThread())
        #expect(before.messages.count == 2)

        c.addAppNote("a note waiting for the next turn")
        c.startFreshSession()

        let after = try #require(try rig.environment.conversations.load(before.id))
        #expect(after.thread == ConversationThread())
        #expect(after.messages == before.messages)
        #expect(rig.environment.conversations.selectedID() == before.id)
        #expect(c.pendingNotes.isEmpty)

        await c.voiceExtras.sessionEnd?.value
        c.submitText("and now something else", attachments: [], threadKey: nil)
        await rig.finishTurn()
        let second = userTexts(try #require(rig.transport.bodies.last))
        #expect(second.contains("and now something else"))
        // The old turns are not the model's history any more; the new session's first turn reads them only as the last
        // session's exchanges and note.
        #expect(second.contains("<recent_exchanges") && second.contains("<last_session"))
        let history = second.components(separatedBy: "[Since your last session]").first ?? second
        #expect(!history.contains("Paris"))
        #expect(!second.contains("a note waiting for the next turn"))
        let saved = try #require(try rig.environment.conversations.load(before.id))
        #expect(saved.messages.count == 4)
    }

    @Test func aTurnStillRunningDoesNotBringTheOldSessionBack() throws {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        var record = ConversationRecord(title: "Helpii", messages: [ConversationMessage(role: .user, text: "old")])
        record.thread.appendUser(text: "old turn")
        try rig.environment.conversations.save(record)
        try rig.environment.conversations.setSelectedID(record.id)

        c.startFreshSession()
        // A turn that had loaded the old thread saves it back after the reset.
        try rig.environment.conversations.save(record)

        let loaded = c.loadRecord(threadKey: nil)
        #expect(loaded.thread == ConversationThread())
        #expect(loaded.messages.map(\.text) == ["old"])
        // Only the first load afterwards is emptied.
        try rig.environment.conversations.save(record)
        #expect(c.loadRecord(threadKey: nil).thread == record.thread)
    }

    @Test func anAgentsConversationIsNotTheVoiceSession() throws {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        var agent = ConversationRecord(title: "Pal", agentSlug: "pal")
        agent.thread.appendUser(text: "agent turn")
        try rig.environment.conversations.save(agent)
        try rig.environment.conversations.setSelectedID(agent.id)
        rig.composition.startFreshSession()
        #expect(try rig.environment.conversations.load(agent.id)?.thread == agent.thread)
        #expect(rig.composition.loadRecord(threadKey: agent.threadKey).thread == agent.thread)
    }

    @Test func withNoConversationYetItStillClearsWhatWaits() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        rig.composition.addAppNote("waiting")
        rig.composition.startFreshSession()
        #expect(rig.composition.pendingNotes.isEmpty)
        #expect(rig.environment.conversations.all().isEmpty)
    }
}
