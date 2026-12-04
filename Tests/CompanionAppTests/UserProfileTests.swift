import HelpiiModel
import Foundation
import AppCore
import Testing

@testable import CompanionApp

@Suite struct UserProfileTests {
    @Test func theInputCarriesTheProfileAndOnlySpokenLines() {
        let messages = [
            ConversationMessage(role: .user, text: "I'm a nurse in Leeds"),
            ConversationMessage(role: .tool, text: "{\"ok\":true}"),
            ConversationMessage(role: .assistant, text: "Nice to meet you."),
        ]
        let input = UserProfileSynthesis.input(profile: "# What HeyHelpii knows about this user\n- old", messages: messages[...])
        #expect(input.contains("- old"))
        #expect(input.contains("[User]: I'm a nurse in Leeds"))
        #expect(input.contains("[HeyHelpii]: Nice to meet you."))
        #expect(!input.contains("\"ok\""))
    }

    @Test func onlyAWholeProfileReplacesTheFile() {
        #expect(UserProfileSynthesis.accepted("NO_CHANGE") == nil)
        #expect(UserProfileSynthesis.accepted("Sure, here you go") == nil)
        #expect(UserProfileSynthesis.accepted("# What HeyHelpii knows about this user\n## Who they are\n- a nurse") != nil)
    }

    @Test func theFileLivesInHelperAndRoundTrips() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("profile-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = UserProfileFile(support: folder)
        #expect(file.file.path.hasSuffix("helper/about-the-user.md"))
        #expect(file.load() == nil)
        #expect(file.save("# What HeyHelpii knows about this user\n"))
        #expect(file.load() == "# What HeyHelpii knows about this user")
    }

    @Test func theProfileKeepsHowTheyWantAnswers() {
        #expect(UserProfileSynthesis.headings.contains("## Writing style\n## How they want things done"))
        #expect(UserProfileSynthesis.system.contains("put it under \"How they want things done\" in their words"))
        #expect(VoicePrompt.system().contains("When what you know about them says how they want answers"))
    }
}

@MainActor @Suite struct VoiceSessionTests {
    private func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("sessions-\(UUID().uuidString)") }

    @Test func theWritersThreePartsAreRead() {
        let reply = "<profile>\n# What HeyHelpii knows about this user\n## Who they are\n- a nurse\n</profile>\n<note>\n## What happened\n- planned Lisbon\n</note>\n<open_items>\n- remind them Friday\n</open_items>"
        #expect(VoiceSessionNotes.parse(reply) == .init(profile: "# What HeyHelpii knows about this user\n## Who they are\n- a nurse", note: "## What happened\n- planned Lisbon", openItems: "- remind them Friday"))
        #expect(VoiceSessionNotes.parse("<profile>NO_CHANGE</profile><note></note><open_items></open_items>") == .init(profile: nil, note: nil, openItems: ""))
        #expect(VoiceSessionNotes.parse("just text") == nil)
        #expect(VoiceSessionNotes.idleSeconds == 7_200 && VoiceSessionNotes.idleCheckSeconds == 7_260)
    }

    @Test func theLastExchangesAndOlderNotesAreCarried() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let at = Date(timeIntervalSince1970: 1_700_000_000)  // Tue 22:13 UTC
        let messages = (0..<8).flatMap { index in
            [ConversationMessage(role: .user, text: "ask \(index)", date: at), ConversationMessage(role: .assistant, text: "answer \(index)", date: at)]
        }
        let exchanges = VoiceSessionNotes.recentExchanges(messages[...], calendar: calendar)
        #expect(exchanges.count == 6 && exchanges.first == "[Tue 22:13]\nUser: ask 2\nYou: answer 2")
        #expect(VoiceSessionNotes.carried("## What happened\n- went\n## Facts to keep\n- vegan\n## On screen\n- a map") == "- vegan")
    }

    @Test func theNextSessionReadsWhatTheLastOnesLeft() {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let store = VoiceSessionStore(support: root)
        #expect(VoiceSessionNotes.standingNote(store: store) == nil)
        store.saveNote("## What happened\n- old trip\n## Facts to keep\n- vegan", endedAt: Date(timeIntervalSince1970: 1_000))
        store.saveNote("## What happened\n- planned Lisbon", endedAt: Date(timeIntervalSince1970: 2_000))
        store.saveOpenItems("- remind them Friday")
        store.saveRecentExchanges(["[Tue 22:13]\nUser: hi\nYou: hello"])
        let note = try! #require(VoiceSessionNotes.standingNote(store: store))
        #expect(note.prefix == "[Since your last session]")
        let body = note.text
        #expect(body.contains("<open_items from=") && body.contains("- remind them Friday"))
        #expect(body.contains("<recent_exchanges note=\"The last 1 exchanges of your last session, word for word.\">"))
        #expect(body.contains("note=\"Your note from the last session.\">\n## What happened\n- planned Lisbon"))
        #expect(body.contains("<earlier_sessions") && body.contains("- vegan") && !body.contains("old trip"))
        // Only the newest notes are kept.
        for index in 0..<12 { store.saveNote("## Facts to keep\n- \(index)", endedAt: Date(timeIntervalSince1970: Double(3_000 + index))) }
        #expect(store.notes(limit: .max).count == VoiceSessionNotes.keptNotes)
    }

    @Test func twoQuietHoursEndTheSessionAndItIsWritten() async throws {
        let reply = "<profile>\n# What HeyHelpii knows about this user\n## Who they are\n- a nurse\n</profile>\n<note>\n## What happened\n- planned Lisbon\n</note>\n<open_items>\n- remind them Friday\n</open_items>"
        let rig = CompanionRig(replies: [FakeTransport.text(reply)])
        defer { rig.cleanUp() }
        var record = ConversationRecord(title: "t")
        record.messages = [ConversationMessage(role: .user, text: "plan Lisbon"), ConversationMessage(role: .assistant, text: "Planned.")]
        record.thread.appendUser(text: "plan Lisbon")
        record.updatedAt = Date().addingTimeInterval(-7_300)
        try rig.environment.conversations.save(record)
        var loaded = try #require(try rig.environment.conversations.load(record.id))
        rig.composition.endSessionIfIdle(&loaded)
        #expect(loaded.thread.items.isEmpty)
        await rig.composition.voiceExtras.sessionEnd?.value
        let store = VoiceSessionStore(support: rig.environment.paths.support)
        #expect(store.notes().first?.text == "## What happened\n- planned Lisbon")
        #expect(store.openItems()?.text == "- remind them Friday")
        #expect(store.recentExchanges().first?.hasSuffix("User: plan Lisbon\nYou: Planned.") == true)
        #expect(UserProfileFile(support: rig.environment.paths.support).load()?.contains("- a nurse") == true)
        // A recent turn keeps the session going.
        var recent = record
        recent.updatedAt = Date()
        rig.composition.endSessionIfIdle(&recent)
        #expect(!recent.thread.items.isEmpty)
    }
}

