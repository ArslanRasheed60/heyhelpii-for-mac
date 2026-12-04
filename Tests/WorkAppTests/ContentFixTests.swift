import HelpiiModel
import SkillsKit
import EdgeDeckKit
import Foundation
import InkNotesKit
import InkNotesUI
import JobsKit
import AppCore
import SwiftUI
import Testing
@testable import WorkApp

/// The audit's content list, through the composition over fakes.
@MainActor
@Suite(.serialized)
struct ContentFixTests {
    private func runningJob(_ h: WorkHarness) async -> (id: String, thread: String, folder: String) {
        h.runner.script = [.hangUntilCancelled]
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        _ = await h.wait { !h.runner.requests.isEmpty }
        return (id, h.runner.requests[0].threadKey, h.work.jobs.store.book.job(id: id)?.folderPath ?? "")
    }

    private func stop(_ h: WorkHarness, _ id: String) async {
        h.work.jobs.stop(jobID: id)
        _ = await h.finishedJob(id)
    }

    // MARK: Note page clock

    @Test func aSavedNoteHasRowsAtTheClockTheHostsUse() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let job = await runningJob(h)
        _ = await h.work.execute(StreamedToolCall("note", ["md": "# Trip\n\nHello there."]), threadKey: job.thread)
        let note = h.work.ink.store.liveNote(for: "job:\(job.id)")
        let settled = Date(timeIntervalSince1970: note.penFreeAt + 1)
        #expect(!InkSheetRow.rows(note: note, clock: InkBridge.noteClock(settled)).isEmpty)
        #expect(!WorkNoteHost.clockRuns(isWorking: false, note: note, now: settled), "a finished note rests")
        #expect(WorkNoteHost.clockRuns(isWorking: false, note: note, now: Date(timeIntervalSince1970: note.penFreeAt - 0.5)), "words still landing keep the clock running")
        await stop(h, job.id)
    }

    @Test func theModelsNoteToolNamesAreUnderstood() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let job = await runningJob(h)
        func run(_ name: String, _ input: JSONValue) async throws -> ToolRunResult {
            try #require(await h.work.execute(StreamedToolCall(name, input), threadKey: job.thread))
        }
        #expect(try await run("note", ["md": "# Trip\n\n- [ ] Book\n- [ ] Pack\n\nOld line"]).isError == false)
        #expect(try await run("note_add", ["md": "New line"]).isError == false)
        #expect(try await run("note_replace", ["find": "Old line", "md": "Better line"]).isError == false)
        #expect(try await run("note_tick", ["item": "Book"]).isError == false)
        #expect(try await run("note_remove", ["find": "New line", "why": "gone"]).isError == false)
        #expect(try await run("note_answer", ["line": "All set", "big": "3", "aside": "days"]).isError == false)
        let text = try String(contentsOfFile: InkNotePaths.notePath(inFolder: job.folder), encoding: .utf8)
        #expect(text.contains("- [x] Book"))
        #expect(text.contains("Better line") && !text.contains("New line"))
        #expect(text.contains("All set") && text.contains("note=\"days\""))
        await stop(h, job.id)
    }

    // MARK: Streaming note

    @Test func partialJSONReadsAsTheStringsSoFar() {
        #expect(PartialToolJSON.strings(##"{"md":"# Ti"##) == ["md": "# Ti"])
        #expect(PartialToolJSON.strings(#"{"after":"x","md":"a\nb\"cA"#) == ["after": "x", "md": "a\nb\"cA"])
        #expect(PartialToolJSON.strings(#"{"md":"cut\"#) == ["md": "cut"])
        #expect(PartialToolJSON.strings(#"{"done":true,"list":[1,{"a":"}"}],"item":"x"}"#) == ["item": "x"])
        #expect(PartialToolJSON.strings("").isEmpty)
    }

    /// A live note is a Helpii's (a job shows its plan instead).
    @Test func aStreamedNoteAddPreviewsOnTheSavedTextNotAsJSON() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.hangUntilCancelled]
        let helpii = h.work.jobs.roster.createHelpii(name: "Trip Planner", role: "Planner", oneLiner: "Plans")
        h.work.jobs.sendToHelpii(slug: helpii.slug, text: "plan a trip")
        #expect(await h.wait { !h.runner.requests.isEmpty })
        let job = (id: helpii.slug, thread: h.runner.requests[0].threadKey)
        _ = await h.work.execute(StreamedToolCall("note", ["md": "# Trip\n\nFirst line."]), threadKey: job.thread)
        let target = InkNoteTarget.helpii(slug: helpii.slug)
        // No preview before `after` is there; then the unfinished last line is left out.
        let before = h.work.ink.store.versions(for: target.noteID).count
        h.work.ink.handle(.noteStreamed(tool: "note_add", arguments: #"{"md":"Second line.\nThird li"#), target: target, threadKey: job.thread)
        h.work.ink.files.publishStreamed()
        #expect(h.work.ink.store.versions(for: target.noteID).count == before)
        h.work.ink.handle(.noteStreamed(tool: "note_add", arguments: #"{"after":"","md":"Second line.\nThird li"#), target: target, threadKey: job.thread)
        h.work.ink.files.publishStreamed()
        let partial = try #require(h.work.ink.store.versions(for: target.noteID).last)
        #expect(partial.wasPartial)
        #expect(partial.text.contains("First line.") && partial.text.contains("Second line.") && !partial.text.contains("Third li"))
        #expect(!partial.text.contains("{\"md\""))
        // Not started yet, or a line that hasn't arrived whole: nothing is published.
        let count = h.work.ink.store.versions(for: target.noteID).count
        h.work.ink.handle(.noteStreamed(tool: "note_replace", arguments: #"{"find":"nothing li"#), target: target, threadKey: job.thread)
        h.work.ink.handle(.noteStreamed(tool: "note_tick", arguments: #"{"item":"First"#), target: target, threadKey: job.thread)
        h.work.ink.files.publishStreamed()
        #expect(h.work.ink.store.versions(for: target.noteID).count == count)
        h.work.jobs.stopHelpii(slug: helpii.slug)
    }

    // MARK: Tapped action feedback

    @Test func aTappedActionIsAnsweredOnceTheNoteChanges() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let job = await runningJob(h)
        let noteID = "job:\(job.id)"
        _ = await h.work.execute(StreamedToolCall("note", ["md": "# Trip\n\nHello."]), threadKey: job.thread)
        try await Task.sleep(nanoseconds: 20_000_000)
        let actions = h.work.ink.actions(noteID: noteID, notePath: nil)
        let action = InkNoteAction(kind: .answer, objectKey: "k", message: "Yes", marginWords: "yes", helpiiLine: "ok", analyticsAction: "answer")
        actions.perform(action)
        #expect(h.chimes.textSends == 1, "the tap sound")
        #expect(actions.feedback().pending?.objectKey == "k")
        try await Task.sleep(nanoseconds: 20_000_000)
        _ = await h.work.execute(StreamedToolCall("note_add", ["md": "Answered."]), threadKey: job.thread)
        let after = actions.feedback()
        #expect(after.pending == nil)
        #expect(after.answered["k"] != nil)
        await stop(h, job.id)
    }

    // MARK: Skill creation

    @Test func onlyTheResearchJobIsOfferedTheDraftTool() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.hangUntilCancelled]
        let job = try #require(await h.work.startSkillResearch(topic: "Knots"))
        #expect(await h.wait { !h.runner.requests.isEmpty })
        #expect(h.work.ownLaneTools(for: h.runner.requests[0]).contains { $0.name == BackgroundTools.saveResearchedSkillDraft.name })
        #expect(!h.work.toolDefinitions.contains { $0.name == BackgroundTools.saveResearchedSkillDraft.name }, "voice can't save a draft")
        h.work.jobs.stop(jobID: job)
        _ = await h.finishedJob(job)
        var other = h.runner.requests[0]
        other.jobID = "someone-else"
        #expect(!h.work.ownLaneTools(for: other).contains { $0.name == BackgroundTools.saveResearchedSkillDraft.name })
    }

    @Test func aResearchJobThatEndsWithoutADraftFailsTheSkillAndSaysSo() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        var notices: [String] = []
        h.work.showNotice = { text, _ in notices.append(text) }
        let job = try #require(await h.work.startSkillResearch(topic: "Knots"))
        _ = await h.finishedJob(job)
        #expect(await h.wait { !notices.isEmpty })
        let skill = try #require(h.work.skillsBridge.skills.powerUps.first { $0.isMine })
        #expect(skill.isCreating == false)
        #expect(skill.isFailed)
        #expect(notices.first == "i couldn't finish the \(skill.displayName) skill. see the skills panel.")
    }

    @Test func aSavedDraftIsAnnouncedAndTheJobEndingDoesntFailIt() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        var notices: [String] = []
        h.work.showNotice = { text, _ in notices.append(text) }
        h.runner.script = [.hangUntilCancelled]
        h.runner.events = [.searchResults([WebSearchHit(url: "https://example.com/a", title: "A")])]
        let job = try #require(await h.work.startSkillResearch(topic: "Knots"))
        #expect(await h.wait { !h.runner.requests.isEmpty })
        _ = await h.work.execute(StreamedToolCall("save_researched_skill_draft", [
            "name": "Knots", "description": "Tying", "instructions": "Cross, tuck, pull.", "research_notes": "n", "source_urls": ["https://example.com/a"],
        ]), threadKey: h.runner.requests[0].threadKey)
        #expect(notices == ["your Knots skill is ready in the skills panel."])
        h.work.jobs.stop(jobID: job)
        _ = await h.finishedJob(job)
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(h.work.skillsBridge.skills.powerUps.first { $0.displayName == "Knots" }?.isFailed == false)
    }

    @Test func noBubbleWhileASkillsPanelIsOpen() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        var notices: [String] = []
        h.work.showNotice = { text, _ in notices.append(text) }
        h.work.skillsPanels.open()
        let job = try #require(await h.work.startSkillResearch(topic: "Knots"))
        _ = await h.finishedJob(job)
        #expect(await h.wait { h.work.skillsBridge.skills.powerUps.first { $0.isMine }?.isFailed == true })
        #expect(notices.isEmpty)
    }

    @Test func aCreatingSkillFromAnEarlierRunFailsAtLaunch() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        _ = try await h.work.skillsBridge.skillBackend.startCreation(rawText: "Knots", displayName: nil)
        await h.work.skillsBridge.refreshAtLaunch()
        #expect(h.work.skillsBridge.skills.powerUps.first { $0.isMine }?.isFailed == true)
    }

    // MARK: Voice skills, cards, bundled skills

    @Test func voiceHearsTheActiveSkills() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        #expect(h.work.voiceSkillCatalog == nil)
        let row = try await h.work.skillsBridge.skillBackend.create(SkillWrite(displayName: "Tone", content: "Be kind."))
        await h.work.skillsBridge.skills.refreshLibrary()
        let skill = try #require(h.work.skillsBridge.skills.powerUps.first { $0.id == row.slug })
        #expect(h.work.skillsBridge.skills.activate(skill))
        let seam: any WorkInterface = h.work
        #expect(seam.voiceSkillCatalog?.contains("<active_skills>") == true)
        #expect(seam.voiceSkillCatalog?.contains("Tone") == true)
    }

    @Test func aCardShowsItsNoteOnlyOnceThereIsOne() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let job = await runningJob(h)
        let book = try #require(h.work.jobs.store.book.job(id: job.id))
        let content = HelpiiArcCardContent(job: book, task: nil)
        #expect(h.work.shelf.noteFace(for: content) == nil)
        _ = await h.work.execute(StreamedToolCall("note", ["md": "# Trip\n\nHello."]), threadKey: job.thread)
        #expect(h.work.shelf.noteFace(for: content) != nil)
        await stop(h, job.id)
    }

    @Test func otherBundledSkillsAreNamedToAJobWithTheirFile() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("bundled-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: source) }
        for (name, text) in [("vercel-deploy", "---\nname: vercel-deploy\ndescription: Deploy things.\n---\nBody")] {
            let folder = source.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try text.write(to: folder.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        }
        let h = WorkHarness(bundledSkills: source); defer { h.cleanUp() }
        await h.work.prepare()
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        _ = await h.finishedJob(id)
        let line = try #require(h.runner.requests[0].systemAdditions.first { $0.contains("vercel-deploy") })
        #expect(line.contains("Deploy things."))
        #expect(line.contains(h.environment.paths.skillsRoot.path))
    }
}
