import HelpiiModel
import Foundation
import JobsKit
import AppCore
import Testing
@testable import WorkApp

/// What Work hands the voice and job lanes, through the composition over fakes.
@MainActor
@Suite(.serialized)
struct StandingNoteWorkTests {
    @Test func aJobTurnCarriesThePerTurnNote() async throws {
        let h = WorkHarness()
        defer { h.cleanUp() }
        h.work.jobs.userMemory = { "- likes tables" }
        let seam: any WorkInterface = h.work
        let id = try #require(await seam.startJob(JobStartRequest(title: "Write page", prompt: "Write the page")))
        _ = try #require(await h.finishedJob(id))
        let request = try #require(h.runner.requests.first)
        let note = try #require(request.turnNote)
        for phrase in [
            "[Job]", "Today is ", "User transcript: Write the page", request.workspace.path, "<user_memory>", "- likes tables", "complete: none", "This turn has no desktop screenshot (it came from inside your chat",
            "may rest on a fact the app never had", "Scheduling belongs to the app", "Put every new file in this workspace", "use mac_step",
        ] {
            #expect(note.contains(phrase), "\(phrase)")
        }
        #expect(!request.systemAdditions.contains { $0.contains("Today is ") })
    }

    @Test func aHelpiiTurnHasNoMacStepAndAFollowUpIsTheirOwnWords() async throws {
        let h = WorkHarness()
        defer { h.cleanUp() }
        _ = h.work.jobs.roster.createHelpii(name: "Buddy", role: "Reads PDFs", oneLiner: "PDFs")
        let slug = try #require(h.work.jobs.roster.identities.first { $0.name == "Buddy" }?.slug)
        h.work.jobs.sendToHelpii(slug: slug, text: "Hello")
        #expect(await h.wait { !h.runner.requests.isEmpty })
        let note = try #require(h.runner.requests[0].turnNote)
        #expect(note.contains("this Helpii lives in"))
        #expect(note.contains("No Mac step is available"))
        #expect(note.contains("their words win"))
    }

    @Test func theVoiceRosterListsHelpiisJobsAndRoutinesInOrder() throws {
        let h = WorkHarness()
        defer { h.cleanUp() }
        _ = h.work.jobs.roster.createHelpii(name: "Buddy", role: "Reads PDFs", oneLiner: "PDFs")
        _ = h.work.jobs.store.createJob(prompt: "Ask", title: "Report", startsNow: true)
        let notes = h.work.voiceRosterNotes
        #expect(notes.map(\.prefix) == ["[Your Helpiis]", "[Your jobs]", "[Your routines]"])
        #expect(notes[0].text.contains("Buddy"))
        #expect(!notes[0].text.dropFirst().contains("[Your Helpiis]"))
        #expect(notes[1].text.contains("Report"))
        #expect(notes[2].text.contains("none yet"))
    }
}
