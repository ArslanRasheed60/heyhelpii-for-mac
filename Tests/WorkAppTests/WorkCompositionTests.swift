import AppKit
import HelpiiModel
import SkillsKit
import EdgeDeckKit
import Foundation
import HomeWindowKit
import InkNotesKit
import JobsKit
import LessonsKit
import NotchChatUI
import AppCore
import ProactiveKit
import SettingsKit
import SwiftUI
import Testing
@testable import WorkApp

@MainActor
@Suite(.serialized)
struct JobsPathTests {
    @Test func buildingReadsNoKeyAndOpensNoWindow() {
        let h = WorkHarness(); defer { h.cleanUp() }
        #expect(h.secrets.reads == 0)
        #expect(h.work.home.controller.window == nil)
        #expect(h.opened.isEmpty)
    }

    /// A job's final output loses the model's citation markers before its sections are read.
    @Test func aJobsFinalOutputIsCleanedOfCitations() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.reply("Prices rose \u{E200}cite\u{E202}turn0search0\u{E201}. See [the report](turn0news2).\n<SUMMARY>Prices rose.</SUMMARY>")]
        let seam: any WorkInterface = h.work
        let id = try #require(await seam.startJob(JobStartRequest(title: "Prices", prompt: "Check prices")))
        let job = try #require(await h.finishedJob(id))
        #expect(job.replyText == "Prices rose. See the report.")
        #expect(job.summary == "Prices rose.")
    }

    @Test func aJobsCommentaryIsCleanedOfCitations() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.events = [.commentary("Found three flats \u{E200}cite\u{E202}turn0search1\u{E201}, see [the list](turn0search2).")]
        h.runner.script = [.hangUntilCancelled]
        let id = h.work.jobs.startJob(JobStartRequest(title: "Flats", prompt: "find flats")).id
        #expect(await h.wait { h.work.jobs.tasks[id]?.latestActivityText == "Found three flats, see the list." })
        h.work.jobs.stop(jobID: id)
        _ = await h.finishedJob(id)
    }

    @Test func startJobRunsThroughTheStoreAndParsesTheReply() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.reply("Here is the page.\n<SUMMARY>Page written.</SUMMARY>\n<ARTIFACTS>\noutput/a.md\n</ARTIFACTS>\n<LEARNED>\nThe user keeps invoices in Dropbox.\n</LEARNED>")]
        let seam: any WorkInterface = h.work
        let id = try #require(await seam.startJob(JobStartRequest(title: "Write page", prompt: "Write the page")))
        let job = try #require(await h.finishedJob(id))
        #expect(job.outcome == .done)
        #expect(job.summary == "Page written.")
        #expect(job.replyText == "Here is the page.")
        #expect(job.artifactEntries == ["output/a.md"])
        #expect(job.folderPath.hasPrefix(h.root.appendingPathComponent("projects").path))

        let request = try #require(h.runner.requests.first)
        #expect(request.prompt == "Write the page")
        #expect(request.jobID == id)
        #expect(request.threadKey == job.threadID)
        #expect(request.workspace.path == job.folderPath)
        #expect(request.systemAdditions.contains(JobKeepGoing.rulesBlock(JobPrompts.standingParagraph)))
        // A job shows its plan; it gets no note brief (the plan brief is in its system prompt).
        #expect(!request.systemAdditions.contains { $0.contains("THIS JOB'S NOTE") })
        #expect(request.goal == "Write the page")

        // The conversation shows the reply body, never the raw tags.
        let record = try #require(try h.environment.conversations.load(threadKey: request.threadKey))
        #expect(record.messages.map(\.role) == [.user, .assistant])
        #expect(record.messages[1].text == "Here is the page.")

        // The report is in the work folder, the how-to in the store.
        h.work.jobs.workFolder.flush()
        #expect(h.work.jobs.workFolder.readReport(folder: job.folderPath)?.contains("Here is the page.") == true)
        #expect(h.work.jobs.learned.all.map(\.text) == ["The user keeps invoices in Dropbox."])
    }

    @Test func learnedLinesReachTheNextJobsPromptOnlyWhenRelevant() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.work.jobs.learned.add(["The user keeps invoices in Dropbox."], jobID: nil, now: Date())
        let id = h.work.jobs.startJob(JobStartRequest(title: "Invoices", prompt: "Sort my invoices")).id
        _ = await h.finishedJob(id)
        #expect(h.runner.requests[0].systemAdditions.contains { $0.contains("Dropbox") })
    }

    @Test func theJobsRulesGoWithEveryTurn() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "first")).id
        _ = await h.finishedJob(id)
        h.work.jobs.followUp(jobID: id, text: "second")
        #expect(await h.wait { h.runner.requests.count == 2 && !h.work.jobs.isThreadRunning(h.runner.requests[1].threadKey) })
        let rules = JobKeepGoing.rulesBlock(JobPrompts.standingParagraph)
        #expect(h.runner.requests[0].systemAdditions.contains(rules))
        #expect(h.runner.requests[1].systemAdditions.contains(rules))
        #expect(h.runner.requests[1].goal == "first")
    }

    @Test func failureFinishesFailedAndDoesNotRecordTheLedger() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.fail("network down")]
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        let job = try #require(await h.finishedJob(id))
        #expect(job.outcome == .failed)
        #expect(job.summary == "network down")
        h.work.jobs.retry(jobID: id)
        #expect(await h.wait { h.runner.requests.count == 2 })
        #expect(h.runner.requests[1].systemAdditions.contains(JobPrompts.retryNote(failedPartway: false, task: "go")))
        #expect(JobPrompts.retryNote(failedPartway: false, task: "go").hasSuffix("The task this job was given: go"))
    }

    @Test func stopCancelsTheLoopAndEndsStoppedAndDeclinesApprovals() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.hangUntilCancelled]
        h.work.home.approvalCard.appeared()
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        #expect(await h.wait { !h.runner.requests.isEmpty })
        let thread = h.runner.requests[0].threadKey
        let approval = Task { @MainActor in
            await h.environment.approvals.request(ApprovalRequest(kind: .command, title: "ls", payload: "ls", threadKey: thread, turnID: h.runner.requests[0].turnID))
        }
        #expect(await h.wait { !h.environment.approvals.pending.isEmpty })
        h.work.jobs.stop(jobID: id)
        #expect(await approval.value == .decline)
        let job = try #require(await h.finishedJob(id))
        #expect(job.outcome == .stopped)
        #expect(job.summary == JobCopy.stoppedByYou)
        h.work.home.approvalCard.disappeared()
    }

    @Test func cancelWindowCancelsBeforeTheTurn() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        // A sleep that blocks: the ✕ arrives inside the window.
        let job = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go"), offersCancelWindow: false)
        _ = await h.finishedJob(job.id)
        #expect(h.runner.requests.count == 1)

        let held = WorkHarness.holdingWindow()
        defer { held.cleanUp() }
        let waiting = held.work.jobs.startJob(JobStartRequest(title: "Later", prompt: "go"))
        #expect(await held.wait { held.work.jobs.launchLabels[waiting.id] == PreLaunchCancelWindow.label(remaining: 5) })
        held.work.jobs.cancelLaunch(jobID: waiting.id)
        #expect(await held.wait { held.work.jobs.store.book.job(id: waiting.id)?.outcome == .stopped })
        #expect(held.runner.requests.isEmpty)
        #expect(held.work.jobs.store.book.job(id: waiting.id)?.summary == JobCopy.earlyCancel)
    }

    @Test func followUpWithin24HoursStaysInTheThread() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "first")).id
        _ = await h.finishedJob(id)
        let seam: any WorkInterface = h.work
        seam.followUp(jobID: id, text: "more")
        #expect(await h.wait { h.runner.requests.count == 2 })
        #expect(h.runner.requests[1].threadKey == h.runner.requests[0].threadKey)
        #expect(h.runner.requests[1].prompt == JobPrompts.sameThreadFollowUp("more"))
    }

    @Test func followUpAfter24HoursStartsAFreshThreadCarryingTheConversation() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "first ask")).id
        _ = await h.finishedJob(id)
        h.clock.value = h.clock.value.addingTimeInterval(JobLimits.sameThreadResumeWindow + 60)
        h.work.jobs.followUp(jobID: id, text: "more")
        #expect(await h.wait { h.runner.requests.count == 2 })
        #expect(h.runner.requests[1].threadKey != h.runner.requests[0].threadKey)
        #expect(h.runner.requests[1].prompt.contains("<earlier_conversation>"))
        #expect(h.runner.requests[1].prompt.contains("first ask"))
        #expect(h.work.jobs.store.book.job(id: id)?.runs?.count == 2)
    }

    @Test func followUpDuringATurnSteersOrQueues() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.hangUntilCancelled]
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        #expect(await h.wait { !h.runner.requests.isEmpty })
        h.work.jobs.followUp(jobID: id, text: "also this")
        #expect(h.runner.steers == ["also this"])
        h.runner.steerAccepts = false
        h.work.jobs.followUp(jobID: id, text: "queued one")
        #expect(h.work.jobs.extras.load()[id]?.queuedFollowUps == ["queued one"])
        h.work.jobs.stop(jobID: id)
        // It drains when the turn ends.
        #expect(await h.wait { h.runner.requests.count == 2 })
        #expect(h.runner.requests[1].prompt.contains("queued one"))
    }

    @Test func userStepWaitsAndIDoneContinues() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.reply("Sign in please.\n<WAIT_FOR>Sign in to the site</WAIT_FOR>")]
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        let job = try #require(await h.finishedJob(id))
        #expect(job.waitingStep?.step == "Sign in to the site")
        #expect(JobRail.phase(job: job, task: h.work.jobs.tasks[id]) == .needsYou)
        h.work.jobs.continueStep(jobID: id, via: .button)
        #expect(await h.wait { h.runner.requests.count == 2 })
        #expect(h.runner.requests[1].systemAdditions.contains { $0.contains("I'm done") })
    }

    @Test func queuedFollowUpsLeftAtQuitRunOnceAndClear() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        _ = await h.finishedJob(id)
        var extras = h.work.jobs.extras.load()
        var entry = extras[id] ?? JobLocalExtras()
        entry.queuedFollowUps = ["from the old queue"]
        extras[id] = entry
        try h.work.jobs.extras.save(extras)
        h.work.jobs.afterMigration()
        #expect(await h.wait { h.runner.requests.count == 2 })
        #expect(h.runner.requests[1].prompt.contains("from the old queue"))
        #expect(h.work.jobs.extras.load()[id]?.queuedFollowUps == nil)
    }

    @Test func helpiiMessageRunsInItsOwnConversationAndFolder() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let helpii = h.work.jobs.roster.createHelpii(name: "PDF Buddy", role: "PDFs", oneLiner: "Reads PDFs")
        h.work.jobs.sendToHelpii(slug: helpii.slug, text: "hello")
        #expect(await h.wait { !h.runner.requests.isEmpty })
        let request = h.runner.requests[0]
        #expect(request.jobID == nil)
        #expect(request.helpiiSlug == helpii.slug)
        #expect(request.systemAdditions.contains { $0.contains("PDF Buddy") })
        #expect(request.workspace.appendingPathComponent("AGENTS.md").path == HelpiiRosterRules.workspacePath(root: h.work.jobs.root.root(), slug: helpii.slug))
        #expect(await h.wait { !h.work.jobs.isThreadRunning(request.threadKey) })
        #expect(try h.environment.conversations.load(threadKey: request.threadKey)?.agentSlug == helpii.slug)
    }
}

@MainActor @Suite(.serialized) struct CancelWindowTests {
    @Test func theCountdownShowsAndTheCrossCancels() async throws {
        let h = WorkHarness.holdingWindow(); defer { h.cleanUp() }
        let id = h.work.jobs.startJob(JobStartRequest(title: "Rent", prompt: "find rent")).id
        #expect(await h.wait { h.work.jobs.tasks[id]?.latestActivityText == "Click \u{2715} to cancel \u{B7} 5" })
        #expect(h.work.jobs.isLaunching(jobID: id))
        h.work.shelf.dismissJob(id: id)
        let job = try #require(await h.finishedJob(id))
        #expect(job.outcome == .stopped && job.summary == "Agent cancelled. It won't use up your quota.")
        #expect(h.runner.requests.isEmpty)
    }
}

extension WorkHarness {
    /// A harness whose cancel window never elapses until cancelled.
    static func holdingWindow() -> WorkHarness { WorkHarness(holdWindow: true) }
}

@MainActor
@Suite(.serialized)
struct WorkToolTests {
    @Test func toolsAreOffered() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let names = Set(h.work.toolDefinitions.map(\.name))
        for name in ["find_jobs", "read_job", "sessions_spawn", "routines", "note", "note_add", "save_drawing"] {
            #expect(names.contains(name))
        }
    }

    @Test func unknownToolIsNotOurs() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        #expect(await h.work.execute(StreamedToolCall("drawing_thing", [:]), threadKey: nil) == nil)
    }

    @Test func findAndReadJobsGoThroughJobsKit() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.reply("The tax report.\n<SUMMARY>Taxes filed.</SUMMARY>")]
        let id = h.work.jobs.startJob(JobStartRequest(title: "Tax report", prompt: "File taxes")).id
        _ = await h.finishedJob(id)
        h.work.jobs.workFolder.flush()
        let found = try #require(await h.work.execute(StreamedToolCall("find_jobs", ["query": "tax"]), threadKey: nil))
        #expect(found.content.stringValue?.contains(id) == true)
        let read = try #require(await h.work.execute(StreamedToolCall("read_job", ["job_id": .string(id), "detail": "conversation"]), threadKey: nil))
        #expect(read.content.stringValue?.contains("File taxes") == true)
        let none = try #require(await h.work.execute(StreamedToolCall("read_job", ["job_id": "nope"]), threadKey: nil))
        #expect(none.content.stringValue?.contains("No job with that job_id") == true)
    }

    @Test func spawnStartsAJobAndTheGuardRefusesARepeat() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let first = try #require(await h.work.execute(StreamedToolCall("sessions_spawn", ["task": "Write a poem about rain", "label": "Poem"]), threadKey: nil))
        #expect(first.content["status"]?.stringValue == "started")
        #expect(await h.wait { !h.runner.requests.isEmpty })
        let repeated = try #require(await h.work.execute(StreamedToolCall("sessions_spawn", ["task": "Write a poem about rain"]), threadKey: nil))
        #expect(repeated.content["status"]?.stringValue == "already_started")
    }

    /// The open file's line follows the task in what the job reads; the job keeps their words alone.
    @Test func aNewJobIsToldTheOpenFileButShowsTheirWords() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let line = HandOffNote.openContext(.file(path: "/Users/me/Report.pdf"))
        let result = try #require(await h.work.execute(StreamedToolCall("sessions_spawn", ["task": "Summarise this", CompanionHighlightInput.openContext: .string(line)]), threadKey: nil))
        let id = try #require(result.content["job_id"]?.stringValue)
        #expect(await h.wait { !h.runner.requests.isEmpty })
        let request = try #require(h.runner.requests.first)
        #expect(request.prompt == "Summarise this\n\n" + line)
        #expect(h.work.jobs.store.book.job(id: id)?.prompt == "Summarise this")
    }

    /// A spawned Helpii ran, unseen: its turn has to reach the notch and the deck the way a job's does.
    @Test func aHelpiiTurnIsPublishedAndKeepsItsCard() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let helpii = h.work.jobs.roster.createHelpii(name: "Research Buddy", role: "Research", oneLiner: "Looks things up")
        let result = try #require(await h.work.execute(StreamedToolCall("sessions_spawn", ["task": "Look it up", "helpii_slug": .string(helpii.slug)]), threadKey: nil))
        #expect(result.content["status"]?.stringValue == "started")
        #expect(h.work.jobs.helpiiTasks[helpii.slug] != nil)
        #expect(await h.wait { h.work.jobs.helpiiTasks[helpii.slug]?.lifecycle.isTerminal == true })
        let task = try #require(h.work.jobs.helpiiTasks[helpii.slug])
        #expect(JobRail.phase(task: task) == .done)
        let deck = h.work.edgeShelfWork.rebuildItems()
        #expect(deck.contains { $0.subject == .helpii(slug: helpii.slug) }, "a finished Helpii stays in the deck")
        let item = try #require(deck.first { $0.subject == .helpii(slug: helpii.slug) })
        #expect((h.work.edgeShelfWork as? ShelfWork)?.cardContent(for: item).state == .done)
    }

    @Test func aMisspeltSlugFindsItsHelpiiAndAnUnknownOneRunsAsAJob() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let helpii = h.work.jobs.roster.createHelpii(name: "Research Buddy", role: "Research", oneLiner: "Looks things up")
        _ = await h.work.execute(StreamedToolCall("sessions_spawn", ["task": "One", "helpii_slug": .string(helpii.slug.uppercased())]), threadKey: nil)
        #expect(await h.wait { h.runner.requests.first?.helpiiSlug == helpii.slug })
        let ghost = try #require(await h.work.execute(StreamedToolCall("sessions_spawn", ["task": "Two", "helpii_slug": "nobody-here"]), threadKey: nil))
        #expect(ghost.content["status"]?.stringValue == "started")
        #expect(await h.wait { h.runner.requests.count == 2 || !h.work.jobs.store.visibleJobs.isEmpty })
        #expect(h.work.jobs.helpiiTasks["nobody-here"] == nil)
    }

    @Test func aNewHelpiiCanBeFoundedWithoutStartingWork() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let result = try #require(await h.work.execute(StreamedToolCall("sessions_spawn", [
            "task": "Later", "new_helpii": ["name": "PDF Buddy", "role": "PDFs", "description": "Reads", "start_idle": true],
        ]), threadKey: nil))
        #expect(result.content["status"]?.stringValue == "founded")
        #expect(h.runner.requests.isEmpty)
    }

    @Test func spawnFoundsANewHelpiiWithAPortrait() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let result = try #require(await h.work.execute(StreamedToolCall("sessions_spawn", [
            "task": "Keep an eye on PDFs", "new_helpii": ["name": "PDF Buddy", "role": "PDFs", "description": "Reads"],
        ]), threadKey: nil))
        #expect(result.content["status"]?.stringValue == "started")
        let slug = try #require(h.work.jobs.roster.stored.createdHelpiis.first?.slug)
        #expect(h.work.jobs.roster.stored.portraitAppearancesBySlug?[slug] != nil)
        #expect(h.work.portraits.portraits.portraitAppearancesBySlug[slug] != nil)
    }

    @Test func aFoundedHelpiisChatOpensWithItsFirstWords() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        _ = try #require(await h.work.execute(StreamedToolCall("sessions_spawn", [
            "task": "Keep an eye on PDFs", "new_helpii": ["name": "PDF Buddy", "role": "PDFs", "description": "Reads"],
            "first_message": "Hi! Drop a PDF on me and I'll read it.",
        ]), threadKey: nil))
        #expect(await h.wait { !h.runner.requests.isEmpty })
        let request = try #require(h.runner.requests.first)
        #expect(request.prompt.hasPrefix("[New Helpii \"PDF Buddy\" founded]\nHi! Drop a PDF on me and I'll read it.\n\n"))
        #expect(request.prompt.contains("Keep an eye on PDFs"))
        let record = try #require(try? h.environment.conversations.load(threadKey: request.threadKey))
        let first = try #require(record.messages.first { $0.role == .user })
        #expect(HeyHelpiiWindowPromptDisplay.displayText(first.text) == "Hi! Drop a PDF on me and I'll read it.")
    }

    @Test func spawnNamingAnArchivedHelpiiBringsItBack() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let helpii = h.work.jobs.roster.createHelpii(name: "PDF Buddy", role: "PDFs", oneLiner: "Reads")
        h.work.jobs.roster.archive(slug: helpii.slug)
        let memory = try #require(await h.work.execute(StreamedToolCall("helpii_memory", ["helpii_slug": .string(helpii.slug)]), threadKey: nil))
        let memoryText = memory.content.stringValue ?? "\(memory.content)"
        #expect(memoryText.contains("\"is_archived\":true") || memoryText.contains("\"is_archived\" : true"))
        #expect(h.work.jobs.roster.isArchived(slug: helpii.slug))
        let unknown = try #require(await h.work.execute(StreamedToolCall("helpii_memory", ["helpii_slug": "nobody"]), threadKey: nil))
        #expect((unknown.content.stringValue ?? "").contains("unknown_helpii"))
        let result = try #require(await h.work.execute(StreamedToolCall("sessions_spawn", [
            "task": "Read this", "new_helpii": ["name": "pdf buddy", "role": "PDFs", "description": "Reads"],
        ]), threadKey: nil))
        #expect(result.content["restored_from_archive"] == .bool(true))
        #expect(result.content["message"]?.stringValue == "\"PDF Buddy\" was in the archive and has been restored for this task. Mention that briefly.")
        #expect(h.work.jobs.roster.stored.createdHelpiis.count == 1 && !h.work.jobs.roster.isArchived(slug: helpii.slug))
        #expect(await h.wait { h.runner.requests.first?.helpiiSlug == helpii.slug })
    }

    @Test func spawnOfAnOfferedTitleStartsThatJob() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let offered = h.work.jobs.store.offerJob(card: OfferedJobCard(id: UUID(), title: "Clean inbox", agentPrompt: "Clean it"))
        let count = h.work.jobs.store.jobs.count
        _ = await h.work.execute(StreamedToolCall("sessions_spawn", ["task": "yes", "label": "Clean inbox"]), threadKey: nil)
        #expect(h.work.jobs.store.jobs.count == count)
        #expect(await h.wait { h.runner.requests.first?.jobID == offered.id })
        #expect(h.runner.requests[0].prompt == "Clean it")
    }

    @Test func sendAndInterruptReachTheJob() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.hangUntilCancelled]
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        #expect(await h.wait { !h.runner.requests.isEmpty })
        let sent = try #require(await h.work.execute(StreamedToolCall("sessions_send", ["message": "faster", "job_id": .string(id)]), threadKey: nil))
        // With no words of theirs this turn, the model's message goes, and the result says so.
        #expect(sent.content["status"]?.stringValue == "sent" && sent.content["sent_as"]?.stringValue == "your message")
        #expect(sent.content["codexThreadId"]?.stringValue == h.work.jobs.store.book.job(id: id)?.threadID)
        #expect(h.runner.steers == ["faster"])
        _ = await h.work.execute(StreamedToolCall("sessions_interrupt", ["job_id": .string(id)]), threadKey: nil)
        #expect(await h.finishedJob(id)?.outcome == .stopped)
        let status = try #require(await h.work.execute(StreamedToolCall("session_status", [:]), threadKey: nil))
        #expect(status.content["previousAgents"]?.arrayValue?.first?["job_id"]?.stringValue == id)
    }

    @Test func sessionStatusListsTheAgentsStarted() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let empty = try #require(await h.work.execute(StreamedToolCall("session_status", [:]), threadKey: nil))
        #expect(empty.content["status"] == "ok" && empty.content["note"]?.stringValue == "No agent has run in this session yet.")
        #expect(empty.content["activeCount"]?.intValue == 0 && empty.content["previousCount"]?.intValue == 0)
        let done = try #require(await h.finishedJob(h.work.jobs.startJob(JobStartRequest(title: "Rent prices", prompt: "find rent")).id))
        h.runner.script = [.hangUntilCancelled]
        let long = String(repeating: "word ", count: 30)
        let running = h.work.jobs.startJob(JobStartRequest(title: "Flights", prompt: long)).id
        #expect(await h.wait { h.work.jobs.tasks[running]?.lifecycle == .running })
        let status = try #require(await h.work.execute(StreamedToolCall("session_status", [:]), threadKey: nil))
        #expect(status.content["activeCount"]?.intValue == 1 && status.content["previousCount"]?.intValue == 1)
        let active = try #require(status.content["activeAgents"]?.arrayValue?.first)
        #expect(active["job_id"]?.stringValue == running && active["state"] == "running" && active["title"] == "Flights")
        #expect(active["prompt"]?.stringValue == String(String(repeating: "word ", count: 30).trimmingCharacters(in: .whitespaces).prefix(90)) + "...")
        let previous = try #require(status.content["previousAgents"]?.arrayValue?.first)
        #expect(previous["job_id"]?.stringValue == done.id && previous["state"] == "completed" && previous["summary"] == previous["prompt"])
        #expect(status.content["note"]?.stringValue?.hasPrefix("Here are the agents you started.") == true)
        let entry = WorkFeature.statusEntry(ids: [:], title: "T", prompt: "p", state: "completed", summary: "s", artifacts: (1...8).map { "/w/f\($0).md" } + ["https://a.example/x"])
        #expect(entry["artifactCount"]?.intValue == 9 && entry["artifacts"]?.arrayValue?.count == 6)
        #expect(WorkFeature.artifactEntry("https://a.example/x") == ["title": "a.example", "uri": "https://a.example/x", "kind": "url"])
        #expect(WorkFeature.artifactEntry("/w/report.md")["kind"] == "report")
        h.work.jobs.stop(jobID: running)
        _ = await h.finishedJob(running)
    }

    @Test func sendPassesTheirOwnWordsWithAFrame() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let earlier = try #require(await h.finishedJob(h.work.jobs.startJob(JobStartRequest(title: "Rent prices", prompt: "find rent")).id))
        let helpii = h.work.jobs.roster.createHelpii(name: "Ada", role: "Planner", oneLiner: "Plans")
        h.runner.script = [.hangUntilCancelled]
        let sent = try #require(await h.work.execute(StreamedToolCall("sessions_send", [
            "message": "Make the charts in the report blue", "helpii_slug": .string(helpii.slug), "builds_on": [.string(earlier.id)],
            .init(CompanionHighlightInput.turnWords): "make it blue", .init(CompanionHighlightInput.turnTyped): false,
        ]), threadKey: nil))
        #expect(sent.content["sent_as"]?.stringValue == "exactly what the user said")
        #expect(await h.wait { h.runner.requests.count == 2 })
        let request = h.runner.requests[1]
        #expect(request.prompt == "make it blue")
        #expect(request.systemAdditions.contains { $0.hasPrefix("HeyHelpii forwarded the user's message to you exactly as they said it. HeyHelpii's note on what this points to") && $0.contains("Make the charts in the report blue") && $0.contains("This builds on earlier work: \"Rent prices\" (job_id \(earlier.id))") })

        let own = try #require(await h.work.execute(StreamedToolCall("sessions_send", [
            "message": "Stop after three", "from": "HeyHelpii", "helpii_slug": .string(helpii.slug),
            .init(CompanionHighlightInput.turnWords): "how is it going", .init(CompanionHighlightInput.turnTyped): true,
        ]), threadKey: nil))
        #expect(own.content["sent_as"]?.stringValue == "your message")
        #expect(h.runner.steers == ["Stop after three"])
        let missing = try #require(await h.work.execute(StreamedToolCall("sessions_send", ["message": "  ", "helpii_slug": .string(helpii.slug)]), threadKey: nil))
        #expect(missing.content["message"]?.stringValue == "missing message")
        h.work.jobs.stopHelpii(slug: helpii.slug)
    }

    @Test func showResultSetsTheCardOfAJobThatJustCameBack() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.reply("Found three flights.\n<SUMMARY>Three flights.</SUMMARY>\n<ANSWER>{\"outcome\":\"Three flights\"}</ANSWER>")]
        let id = try #require(await (h.work as any WorkInterface).startJob(JobStartRequest(title: "Flights", prompt: "Find flights")))
        _ = try #require(await h.finishedJob(id))
        let card: JSONValue = ["job_id": .string(id), "outcome": "Cheapest is $212", "numbers": [["value": "$212", "label": "cheapest"]]]
        let shown = try #require(await h.work.execute(StreamedToolCall("show_result", card), threadKey: nil))
        #expect(shown.content == ["status": "shown"])
        let job = try #require(h.work.jobs.store.jobs.first { $0.id == id })
        #expect(job.answer?.line == "Cheapest is $212")
        #expect(job.answer?.numbers?.first?.value == "$212")
        #expect(h.work.showResultTally.cardsShownThisTurn == [id])
        #expect(h.work.showResultTally.cardBlocksShownThisTurn == 1)

        let noID = try #require(await h.work.execute(StreamedToolCall("show_result", ["outcome": "x"]), threadKey: nil))
        #expect(noID.content == ["status": "error", "message": "Pass the job's job_id to show_result."])
        let noLine = try #require(await h.work.execute(StreamedToolCall("show_result", ["job_id": .string(id)]), threadKey: nil))
        #expect(noLine.content == ["status": "error", "message": "This card is missing its outcome line."])
        let unknown = try #require(await h.work.execute(StreamedToolCall("show_result", ["job_id": "nope", "outcome": "x"]), threadKey: nil))
        #expect(unknown.content == ["status": "error", "message": "No job with that job_id has just returned."])
        #expect(h.work.showResultTally.cardErrorsThisTurn == 2)
    }

    @Test func theVoiceLooksAtAnImageAJobMade() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.reply("Made a chart.\n<SUMMARY>Chart made.</SUMMARY>")]
        let id = try #require(await (h.work as any WorkInterface).startJob(JobStartRequest(title: "Chart", prompt: "Make a chart")))
        let job = try #require(await h.finishedJob(id))
        let folder = URL(fileURLWithPath: job.folderPath, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let png = folder.appendingPathComponent("chart.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: png)
        let looked = try #require(await h.work.execute(StreamedToolCall("view_image", ["path": .string(png.path)]), threadKey: "voice"))
        #expect(!looked.isError)
        #expect(looked.attachments.first?["source"]?["media_type"] == "image/png")
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("elsewhere-\(UUID().uuidString).png")
        try Data([1]).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        let refused = try #require(await h.work.execute(StreamedToolCall("view_image", ["path": .string(outside.path)]), threadKey: "voice"))
        #expect(refused.isError)
        let text = folder.appendingPathComponent("notes.txt")
        try Data("x".utf8).write(to: text)
        #expect(try #require(await h.work.execute(StreamedToolCall("view_image", ["path": .string(text.path)]), threadKey: "voice")).isError)
    }

    /// The note a finished job leaves the voice carries its card facts, report and files.
    @Test func theFinishedNoteCarriesTheCardsFacts() throws {
        let answer = try #require(JobsKit.HelpiiAnswerParser.parse(#"{"outcome":"Three flights","list":["a","b"]}"#))
        let subject = WorkFinishPolicy.noteSubject(jobID: "j1", title: "Flights", helpiiSlug: nil, name: "Flights")
        #expect(subject == "Job \"Flights\" (job_id: j1)")
        #expect(WorkFinishPolicy.noteSubject(jobID: nil, title: nil, helpiiSlug: "ada", name: "Ada") == "Helpii \"Ada\" (helpii_slug: ada)")
        #expect(WorkFinishPolicy.noteSubject(jobID: nil, title: nil, helpiiSlug: nil, name: " ") == "\"A task\"")
        let note = WorkFinishPolicy.finishedNote(subject: subject, answer: answer, report: "Long report", files: ["/a.pdf", "/b.md"], summary: "s")
        #expect(note.hasPrefix("[App] Job \"Flights\" (job_id: j1) finished. The facts for their card: {"))
        #expect(note.contains("\"outcome\":\"Three flights\""))
        #expect(note.contains("\nIts full report, which they can open from the chat:\n<report>\nLong report\n</report>\nFiles it made: /a.pdf, /b.md"))
        let long = WorkFinishPolicy.finishedNote(subject: subject, answer: nil, report: String(repeating: "x", count: 6010), files: [], summary: nil)
        #expect(long.contains(String(repeating: "x", count: 6000) + "\u{2026} (cut here; helpii_memory has the rest)\n</report>"))
        #expect(WorkFinishPolicy.finishedNote(subject: subject, answer: nil, report: nil, files: [], summary: "Line one\nline two") == "[App] Job \"Flights\" (job_id: j1) finished: Line one line two")
        #expect(WorkFinishPolicy.finishedNote(subject: subject, answer: nil, report: " ", files: [], summary: nil) == "[App] Job \"Flights\" (job_id: j1) finished.")
    }

    @Test func sessionsYieldChecksOneAgent() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.hangUntilCancelled]
        let id = h.work.jobs.startJob(JobStartRequest(title: "Book flights", prompt: "go")).id
        #expect(await h.wait { !h.runner.requests.isEmpty })
        let running = try #require(await h.work.execute(StreamedToolCall("sessions_yield", ["job_id": .string(id)]), threadKey: nil))
        #expect(running.content["status"] == "ok")
        #expect(running.content["title"] == "Book flights")
        #expect(running.content["state"] == "running")
        _ = await h.work.execute(StreamedToolCall("sessions_interrupt", ["job_id": .string(id)]), threadKey: nil)
        #expect(await h.finishedJob(id)?.outcome == .stopped)
        let stopped = try #require(await h.work.execute(StreamedToolCall("sessions_yield", ["job_id": .string(id)]), threadKey: nil))
        #expect(stopped.content["state"] == "interrupted")
        let missing = try #require(await h.work.execute(StreamedToolCall("sessions_yield", ["job_id": "nope"]), threadKey: nil))
        #expect(missing.content == ["status": "not_found", "job_id": "nope"])
        let all = try #require(await h.work.execute(StreamedToolCall("sessions_yield", [:]), threadKey: nil))
        // With no target it answers as session_status does.
        #expect(all.content["previousAgents"]?.arrayValue?.contains { $0["job_id"]?.stringValue == id } == true)
        #expect(WorkFeature.yieldState(.done) == "completed")
        #expect(WorkFeature.yieldState(.queued) == "queued")
        #expect(WorkFeature.yieldState(.failed) == "failed")
    }

    @Test func noteToolsWriteTheNoteAndStoreAVersion() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.hangUntilCancelled]
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        #expect(await h.wait { !h.runner.requests.isEmpty })
        let thread = h.runner.requests[0].threadKey
        _ = await h.work.execute(StreamedToolCall("note", ["md": "# Note\n\n- [ ] first"]), threadKey: thread)
        let added = try #require(await h.work.execute(StreamedToolCall("note_add", ["after": "", "md": "- [ ] second"]), threadKey: thread))
        // The tool's result text.
        #expect(added.isError == false && added.content.stringValue == "ok. The note's pages: # Note")
        let job = try #require(h.work.jobs.store.book.job(id: id))
        let text = try String(contentsOfFile: InkNotePaths.notePath(inFolder: job.folderPath), encoding: .utf8)
        #expect(text.contains("second"))
        #expect(h.work.ink.store.versions(for: "job:\(id)").isEmpty == false)
        let outside = try #require(await h.work.execute(StreamedToolCall("note", ["md": "x"]), threadKey: nil))
        #expect(outside.isError)
        h.work.jobs.stop(jobID: id)
        _ = await h.finishedJob(id)
    }

    @Test func eventsFeedLiveStepsForTheNotch() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.events = [.plan([.init(text: "Read", status: .completed), .init(text: "Write", status: .inProgress)]), .tool(name: "read", argument: "a.md")]
        h.runner.script = [.hangUntilCancelled]
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        #expect(await h.wait { !h.runner.requests.isEmpty })
        let steps = h.work.notch.steps(for: "job:\(id)")
        #expect(steps.map(\.text).prefix(2) == ["Read", "Write"])
        #expect(steps.prefix(2).map(\.isDone) == [true, false] && steps.prefix(2).map(\.isCurrent) == [false, true])
        h.work.jobs.stop(jobID: id)
        _ = await h.finishedJob(id)
        #expect(h.work.notch.steps(for: "job:\(id)").isEmpty)
    }

    @Test func artifactReadStaysInsideTheJobFolder() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        let job = try #require(await h.finishedJob(id))
        try FileManager.default.createDirectory(atPath: job.folderPath + "/output", withIntermediateDirectories: true)
        try "inside".write(toFile: job.folderPath + "/output/a.txt", atomically: true, encoding: .utf8)
        let inside = try #require(await h.work.execute(StreamedToolCall("helpii_artifacts", ["job_id": .string(id), "file": "a.txt"]), threadKey: nil))
        #expect(inside.content["file"]?["text"]?.stringValue == "inside")
        let outside = try #require(await h.work.execute(StreamedToolCall("helpii_artifacts", ["job_id": .string(id), "file": "../../../../secret"]), threadKey: nil))
        #expect(outside.content["status"]?.stringValue == "not_found")
        #expect(outside.content["file"] == nil)
    }
}

@MainActor
@Suite(.serialized)
struct SkillAndBatchPathTests {
    @Test func searchesAndSitesAreOneCountedLine() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        var batch = HelpiiProgramBatch(id: "p2")
        batch.searches.count = 3
        batch.searches.done = 3
        batch.searches.query = "flights to lisbon"
        batch.sites = [.init(host: "kayak.com", done: true), .init(host: "skyscanner.net", done: false)]
        h.work.ink.handle(.programBatch(batch), target: .job(id: "j"), threadKey: "thread-j")
        let line = try #require(h.work.ink.steps.lines["thread-j"])
        #expect(line.batchID == "p2" && line.icons == [.site(host: "kayak.com"), .site(host: "skyscanner.net")])
        #expect(!line.text.isEmpty)
        batch.sites.append(.init(host: "google.com", done: false))
        h.work.ink.handle(.programBatch(batch), target: .job(id: "j"), threadKey: "thread-j")
        #expect(h.work.ink.steps.lines["thread-j"]?.icons.count == 3 && h.work.ink.steps.lines["thread-j"]?.batchID == "p2")
    }

    @Test func skillActivationNotesTheVoiceAndPlaysAChime() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        final class Lane: ProactiveVoiceLane {
            var notes: [String] = []
            func addAppNote(_ text: String) { notes.append(text) }
            func speakExactLine(_ line: String) {}
            var suppressesSpokenAcknowledgement: Bool { false }
            func beginAdjustmentTurn(cardID: UUID, note: String) {}
            func endAdjustmentTurn(cardID: UUID) {}
            func playMorningPaper(voiceText: String, noteJSON: String) -> Bool { false }
            func narrateMorningInvitation(instruction: String, inputJSON: String, voiceLaneNote: String) {}
        }
        let lane = Lane()
        h.work.late.voice = lane
        let skills = h.work.skillsBridge.skills
        let made = try await skills.createSkill(SkillWrite(displayName: "Tone", oneLiner: "Tone", blurb: "Tone", content: "Be kind", category: "Writing", tags: []))
        #expect(skills.activate(made))
        #expect(lane.notes.count == 1)
        #expect(h.chimes.skills == [true])
        // The active skill reaches the next job's standing context.
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        _ = await h.finishedJob(id)
        #expect(h.runner.requests[0].systemAdditions.contains { $0.contains("Tone") })
        skills.deactivate(made.id)
        #expect(h.chimes.skills == [true, false])
    }

    @Test func skillResearchJobFinishesOrFailsTheCreation() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.hangUntilCancelled]
        h.runner.events = [.searchResults([WebSearchHit(url: "https://example.com", title: "Example")])]
        let job = try #require(await h.work.startSkillResearch(topic: "Writing good commit messages"))
        #expect(await h.wait { !h.runner.requests.isEmpty })
        #expect(h.runner.requests[0].prompt.contains("commit messages"))
        let invented = try #require(await h.work.execute(StreamedToolCall("save_researched_skill_draft", [
            "name": "Commits", "description": "Commit messages", "instructions": "Use the imperative.", "research_notes": "n", "source_urls": ["https://made.up"],
        ]), threadKey: h.runner.requests[0].threadKey))
        #expect(invented.isError, "a URL no search returned is refused")
        let saved = try #require(await h.work.execute(StreamedToolCall("save_researched_skill_draft", [
            "name": "Commits", "description": "Commit messages", "instructions": "Use the imperative.", "research_notes": "n", "source_urls": ["https://example.com"],
        ]), threadKey: h.runner.requests[0].threadKey))
        #expect(saved.isError == false)
        #expect(h.work.skillsBridge.skills.powerUps.contains { $0.displayName == "Commits" })
        h.work.jobs.stop(jobID: job)
        _ = await h.finishedJob(job)
    }
}

@MainActor
@Suite(.serialized)
struct ProactiveAndRoutineTests {
    @Test func routineToolIsDeclinedWithoutACardAndCreatesWithOne() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let input: JSONValue = ["action": "create", "title": "Standup", "task": "Sum up", "every_minutes": 60]
        let refused = try #require(await h.work.execute(StreamedToolCall("routines", input), threadKey: nil))
        #expect(refused.isError)
        #expect(h.work.proactive.coordinator.routines.routines.isEmpty)

        h.work.home.approvalCard.appeared()
        let task = Task { @MainActor in await h.work.execute(StreamedToolCall("routines", input), threadKey: nil) }
        #expect(await h.wait { h.work.home.approvalCard.current != nil })
        h.work.home.approvalCard.decide(.allowOnce)
        let made = try #require(await task.value)
        #expect(made.isError == false)
        h.work.home.approvalCard.disappeared()
        #expect(h.work.proactive.coordinator.routines.routines.map(\.title) == ["Standup"])
        // Settings shows it, with ProactiveKit's own words.
        let item = try #require(h.work.settings.routineItems().first)
        #expect(item.title == "Standup")
        #expect(item.meta.contains(" · "))
    }

    @Test func theVoiceSetsDaysAndATime() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let input: JSONValue = ["action": "create", "title": "Inbox", "task": "Sum up my inbox", "days": ["mon", "tue", "wed", "thu", "fri"], "at": "09:00"]
        h.work.home.approvalCard.appeared()
        let task = Task { @MainActor in await h.work.execute(StreamedToolCall("routines", input), threadKey: nil) }
        #expect(await h.wait { h.work.home.approvalCard.current != nil })
        h.work.home.approvalCard.decide(.allowOnce)
        let made = try #require(await task.value)
        #expect(made.isError == false)
        h.work.home.approvalCard.disappeared()
        let routine = try #require(h.work.proactive.coordinator.routines.routines.first)
        #expect(routine.scheduledMinuteOfDay == 540 && routine.scheduledWeekdays == [2, 3, 4, 5, 6] && routine.intervalMinutes == 1440)
    }

    @Test func aRoutineRunSaysWhatItIsRunningWhileItStarts() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.hangUntilCancelled]
        h.runner.events = [.launchStage(.connectingTools)]
        let routines = h.work.proactive.coordinator.routines
        let routine = routines.create(title: "Standup", taskPrompt: "Sum up", intervalSeconds: 3600)
        #expect(routines.launch(id: routine.id, trigger: .manual) == .dispatched(runNumber: 1))
        let jobID = try #require(routines.routine(id: routine.id)?.jobID)
        #expect(await h.wait { !h.runner.requests.isEmpty })
        #expect(h.work.jobs.tasks[jobID]?.latestActivityText == "Running your routine: Standup")
        h.work.jobs.stop(jobID: jobID)
        #expect(await h.wait { h.work.jobs.routineStatusLines[jobID] == nil })
    }

    @Test func routineRunLaunchesAJobAndReportsItsEnd() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let routines = h.work.proactive.coordinator.routines
        let routine = routines.create(title: "Standup", taskPrompt: "Sum up", intervalSeconds: 3600)
        #expect(routines.launch(id: routine.id, trigger: .manual) == .dispatched(runNumber: 1))
        #expect(await h.wait { !h.runner.requests.isEmpty })
        #expect(h.runner.requests[0].prompt.contains("Sum up"))
        #expect(await h.wait { routines.routine(id: routine.id)?.lastRunFinishedAt != nil })
        #expect(routines.routine(id: routine.id)?.lastRunFailed == false)
        // A routine run is a job's turn, so it shows its plan and gets no note brief.
        #expect(!h.runner.requests[0].systemAdditions.contains { $0.contains("THIS JOB'S NOTE") })
    }

    @Test func finalReplyRoutineTagAsksFirst() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.work.home.approvalCard.appeared()
        h.runner.script = [.reply("Set it up.\n<ROUTINE>{\"action\":\"create\",\"title\":\"Daily\",\"task\":\"Check\",\"every_minutes\":1440}</ROUTINE>")]
        let id = h.work.jobs.startJob(JobStartRequest(title: "T", prompt: "go")).id
        #expect(await h.wait { h.work.home.approvalCard.current != nil })
        #expect(h.work.proactive.coordinator.routines.routines.isEmpty)
        h.work.home.approvalCard.decide(.allowOnce)
        #expect(await h.wait { h.work.proactive.coordinator.routines.routines.first?.title == "Daily" })
        #expect(h.work.proactive.coordinator.routines.routines.first?.jobID == id)
        h.work.home.approvalCard.disappeared()
    }

    @Test func approvedSuggestionLaunchesWithItsContextNote() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let adapters = h.work.proactive.adapters
        let outcome = adapters.launchSuggestionJob(SuggestionJobLaunchRequest(title: "Tidy", userText: "Tidy up", contextNote: "From a card", checkReason: ProactiveAgentCheckReason.allCases[0]))
        #expect(outcome.dispatched)
        #expect(await h.wait { !h.runner.requests.isEmpty })
        #expect(h.runner.requests[0].systemAdditions.last == "From a card")
    }

    @Test func offeredCardsRelinkAndAdjustedStartsCarryTheWords() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let card = OfferedJobCard(id: UUID(), title: "Plan", agentPrompt: "Plan it")
        let job = h.work.jobs.store.offerJob(card: card)
        h.work.proactive.startOffered(jobID: job.id, adjustedWords: "just next week")
        #expect(await h.wait { !h.runner.requests.isEmpty })
        #expect(h.runner.requests[0].prompt == JobPrompts.adjustedOfferPrompt(original: "Plan it", userWords: "just next week"))
    }

    @Test func snapshotOverlaysCompanionState() {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.environment.companionState.isQuiet = true
        h.environment.companionState.voiceState = .listening
        let snapshot = h.work.proactive.adapters.snapshot
        #expect(snapshot.quietContext)
        #expect(!snapshot.voiceIdle)
    }

    @Test func sweepContextListsTheRoster() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        _ = h.work.jobs.roster.createHelpii(name: "Buddy", role: "r", oneLiner: "o")
        #expect(h.work.proactive.adapters.helpiiSummaries().contains { $0.name == "Buddy" })
    }
}

@MainActor
@Suite(.serialized)
struct HomeAndSettingsTests {
    @Test func entriesAndThreadsComeFromJobsAndRoster() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.reply("Reply body.\n<SUMMARY>S.</SUMMARY>")]
        let id = h.work.jobs.startJob(JobStartRequest(title: "My job", prompt: "ask this")).id
        _ = await h.finishedJob(id)
        _ = h.work.jobs.roster.createHelpii(name: "Buddy", role: "r", oneLiner: "o")
        h.work.home.refresh()
        let view = h.work.home.viewModel
        let key = "job:\(id)"
        #expect(view.entries.contains { $0.key == key && $0.state == .new })
        #expect(view.entries.contains { $0.name == "Buddy" })
        #expect(view.entries.first?.key == HeyHelpiiWindowKey.mainRaw)
        let thread = try #require(view.thread(forKey: key))
        #expect(thread.turns.first?.prompt == "ask this")
        #expect(thread.turns.first?.replyText == "Reply body.")
        #expect(thread.turns.first?.ending == .finished)
        #expect(view.recentKeys.contains(key))
        h.work.home.moveToEarlier(key: key)
        #expect(!view.recentKeys.contains(key))
        #expect(view.sidebarEntries.earlier.contains { $0.key == key })
    }

    @Test func aHelpiisChatOffersItsFirstRequests() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let helpii = h.work.jobs.roster.createHelpii(name: "Ada", role: "Assistant", oneLiner: "o", suggestedAsks: ["Plan my week", " ", "Sort my inbox", "Draft a memo", "Fourth"])
        h.work.home.refresh()
        #expect(h.work.home.viewModel.threads["helpii:\(helpii.slug)"]?.firstAsks == ["Plan my week", "Sort my inbox", "Draft a memo"])
    }

    @Test func aHelpiisFinishedTurnLandsOnItsShelfAndCard() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let helpii = h.work.jobs.roster.createHelpii(name: "Ada", role: "r", oneLiner: "o")
        h.runner.script = [.reply("I found two venues.\nWhich day suits you?\n<SUMMARY>Which day suits you?</SUMMARY>")]
        h.work.jobs.sendToHelpii(slug: helpii.slug, text: "find a venue")
        #expect(await h.wait { h.work.jobs.workPieces.worksBySlug[helpii.slug]?.count == 1 })
        let piece = try #require(h.work.jobs.workPieces.worksBySlug[helpii.slug]?.first)
        #expect(piece.ask == "find a venue" && piece.summary == "Which day suits you?" && piece.reply.hasSuffix("Which day suits you?"))
        #expect(FileManager.default.fileExists(atPath: h.work.jobs.workPieces.path(forSlug: helpii.slug)))
        let card = h.work.shelf.cardContent(for: DeckItem(subject: .helpii(slug: helpii.slug), title: "Ada", state: .writing, isPinned: false))
        #expect(card.state == EdgeDeckKit.HelpiiStickyHeaderState.needsYou)
        #expect(card.latestLabel == "Waiting for your answer")
        #expect(card.summary == "Which day suits you?")
    }

    @Test func aTurnsFileChangesShowAndStandInForItsFiles() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.hangUntilCancelled]
        h.runner.events = [.fileDiffs([.init(path: "/w/report.md", kind: .created), .init(path: "/w/old.txt", kind: .deleted)]),
                           .fileDiffs([.init(path: "/w/report.md", kind: .changed)])]
        let id = h.work.jobs.startJob(JobStartRequest(title: "Write it", prompt: "write it")).id
        #expect(await h.wait { h.work.jobs.tasks[id]?.fileDiffItems.count == 2 })
        #expect(h.work.jobs.tasks[id]?.fileDiffItems == [.init(path: "/w/report.md", kind: .created), .init(path: "/w/old.txt", kind: .deleted)])
        h.work.home.refresh()
        #expect(h.work.home.viewModel.threads["job:\(id)"]?.fileChanges.map(\.label) == ["Created", "Deleted"])
        let job = try #require(h.work.jobs.store.jobs.first { $0.id == id })
        #expect(h.work.artifactPaths(job) == ["/w/report.md"])
        h.work.jobs.stop(jobID: id)
    }

    @Test func aStartingJobShowsItsLaunchStages() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.runner.script = [.hangUntilCancelled, .hangUntilCancelled, .hangUntilCancelled]
        h.runner.events = [.launchStage(.openingConversation)]
        let opening = h.work.jobs.startJob(JobStartRequest(title: "A", prompt: "a")).id
        #expect(await h.wait { h.work.jobs.tasks[opening]?.latestActivityText == "Opening conversation and tools…" })
        h.runner.events = [.launchStage(.connectingTools)]
        let slow = h.work.jobs.startJob(JobStartRequest(title: "B", prompt: "b")).id
        #expect(await h.wait { h.work.jobs.tasks[slow]?.latestActivityText == "Still connecting tools — no action needed" })
        h.runner.events = [.launchStage(.connectingTools), .commentary("Reading the page")]
        let moved = h.work.jobs.startJob(JobStartRequest(title: "C", prompt: "c")).id
        #expect(await h.wait { h.work.jobs.tasks[moved]?.latestActivityText == "Reading the page" })
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(h.work.jobs.tasks[moved]?.latestActivityText == "Reading the page")
        for id in [opening, slow, moved] { h.work.jobs.stop(jobID: id) }
    }

    @Test func showMeHasTheVoicePresentAFinishedJob() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        final class Companion: CompanionInterface {
            var presented: [String] = []
            func presentJobResult(_ message: String) { presented.append(message) }
            func submitText(_ text: String, attachments: [URL], threadKey: String?) {}
            func beginVoiceCapture(source: VoiceCaptureOrigin) {}
            func endVoiceCapture() {}
            func interrupt() {}
            func speak(_ line: String) {}
            var voiceSettingsServices: any VoiceSettingsServices { fatalError() }
            var microphoneSettingsServices: any MicrophoneSettingsServices { fatalError() }
            var lessonPlaybackFactory: any LessonPlaybackFactory { fatalError() }
            var lessonReplaySurface: any LessonReplaySurface { fatalError() }
            var lessonAnswerCanvas: any LessonAnswerCanvas { fatalError() }
        }
        let companion = Companion()
        h.environment.features.companion = companion
        h.runner.script = [.reply("Booked.\n<SUMMARY>Flight booked.</SUMMARY>")]
        let id = h.work.jobs.startJob(JobStartRequest(title: "Book a flight", prompt: "Book it")).id
        _ = try #require(await h.finishedJob(id))
        h.work.showMe(jobID: id)
        let message = try #require(companion.presented.first)
        #expect(message.hasPrefix("[Job result] The user hit Show me on the job \"Book a flight\". Lay out what it found"))
        #expect(message.contains("\nAsked: Book it\nIts answer in one line: Flight booked."))
        #expect(h.work.jobs.store.jobs.first { $0.id == id }?.isSeen == true)
        h.work.showMe(jobID: "missing")
        #expect(companion.presented.count == 1)
    }

    @Test func sendPlanRoutesByTarget() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        final class Companion: CompanionInterface {
            var submitted: [(String, String?)] = []
            func submitText(_ text: String, attachments: [URL], threadKey: String?) { submitted.append((text, threadKey)) }
            func beginVoiceCapture(source: VoiceCaptureOrigin) {}
            func endVoiceCapture() {}
            func interrupt() {}
            func speak(_ line: String) {}
            var voiceSettingsServices: any VoiceSettingsServices { fatalError() }
            var microphoneSettingsServices: any MicrophoneSettingsServices { fatalError() }
            var lessonPlaybackFactory: any LessonPlaybackFactory { fatalError() }
            var lessonReplaySurface: any LessonReplaySurface { fatalError() }
            var lessonAnswerCanvas: any LessonAnswerCanvas { fatalError() }
        }
        let companion = Companion()
        h.environment.features.companion = companion
        let home = h.work.home
        home.send(try #require(HeyHelpiiWindowSendPlan(rawText: "hi", files: [], target: .companion, input: .typed)), key: HeyHelpiiWindowKey.mainRaw)
        #expect(companion.submitted.first?.0 == "hi")

        let id = h.work.jobs.startJob(JobStartRequest(title: "J", prompt: "go")).id
        _ = await h.finishedJob(id)
        home.send(try #require(HeyHelpiiWindowSendPlan(rawText: "more", files: ["/tmp/a.txt"], target: .job(id: id, name: "J"), input: .typed)), key: "job:\(id)")
        #expect(await h.wait { h.runner.requests.count == 2 })
        #expect(h.runner.requests[1].attachments.map(\.path) == ["/tmp/a.txt"])

        let helpii = h.work.jobs.roster.createHelpii(name: "B", role: "r", oneLiner: "o")
        home.send(try #require(HeyHelpiiWindowSendPlan(rawText: "yo", files: [], target: .helpii(slug: helpii.slug, name: "B"), input: .typed)), key: "helpii:\(helpii.slug)")
        #expect(await h.wait { h.runner.requests.count == 3 })
        #expect(h.runner.requests[2].helpiiSlug == helpii.slug)
    }

    @Test func openSettingsNotificationReachesHome() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        NotificationCenter.default.post(name: Notification.Name("helpiiOpenSettings"), object: nil)
        #expect(await h.wait { h.presented.contains(HeyHelpiiWindowKey.settingsRaw) })
    }

    @Test func voiceBrainNotesNameJobsAndHelpiis() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        let id = h.work.jobs.startJob(JobStartRequest(title: "Named job", prompt: "go")).id
        _ = await h.finishedJob(id)
        _ = h.work.jobs.roster.createHelpii(name: "Buddy", role: "r", oneLiner: "o")
        #expect(h.work.yourJobsNote().contains(id))
        #expect(h.work.helpiisNote().contains("Buddy"))
    }

    @Test func windowActionsGoToThePlatform() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let home = h.work.home
        home.openFile(path: "/tmp/a")
        home.revealFile(path: "/tmp/b")
        var picked: [String] = []
        home.pickFiles { picked = $0 }
        #expect(h.opened.first?.path == "/tmp/a")
        #expect(h.revealed == ["/tmp/b"])
        #expect(picked == ["/tmp/picked.txt"])
    }

    @Test func seamOpensHomeAndSettingsThroughThePresenter() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let seam: any WorkInterface = h.work
        seam.openHomeWindow(key: "job:x")
        seam.openSettings(section: .voice)
        #expect(h.presented == ["job:x", HeyHelpiiWindowKey.settingsRaw])
        #expect(h.work.home.model.settingsSection == .voice)
        #expect(h.work.home.model.selectedKey == HeyHelpiiWindowKey.settingsRaw)
        #expect(h.work.home.handle(url: URL(string: "heyhelpii://settings")!))
        #expect(!h.work.home.handle(url: URL(string: "https://example.com")!))
    }

    /// The first-run setup pages are handed Settings' own models, so a key saved on either shows on both.
    @Test func theSeamHandsOutSettingsOwnKeyAndVoiceModels() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let seam: any WorkInterface = h.work
        #expect(seam.modelKeyCard === h.work.settings.modelKeyCard)
        #expect(seam.voiceKeyCard === h.work.settings.voiceKeyCard)
        #expect(seam.voiceSettingsModel === h.work.settings.models.voice)
        // No key is saved, so there was nothing to read.
        #expect(h.secrets.reads == 0)
    }

    /// The voice page's spinner and its line about a sample that could not be played are fed by the Companion's
    /// sample player. The page's model can be made before the Companion exists, so both are passed on the first time
    /// a sample is asked for.
    @Test func theVoicePageHearsAboutSamplesBeingMadeAndFailing() {
        let h = WorkHarness(); defer { h.cleanUp() }
        final class Samples: VoiceSettingsServices {
            var previews: [String] = []
            var loading: (@MainActor (Set<String>) -> Void)?
            var failure: (@MainActor (String) -> Void)?
            func previewVoice(id: String, speed: Double) { previews.append(id) }
            func setPreviewRate(_ rate: Double) {}
            func stopPreview() {}
            func prefetchPreviews(for voiceIDs: [String]) {}
            func observePreviewLoading(_ update: @escaping @MainActor (Set<String>) -> Void) { loading = update }
            func observePreviewFailure(_ update: @escaping @MainActor (String) -> Void) { failure = update }
        }
        final class Companion: CompanionInterface {
            let samples = Samples()
            func presentJobResult(_ message: String) {}
            func submitText(_ text: String, attachments: [URL], threadKey: String?) {}
            func beginVoiceCapture(source: VoiceCaptureOrigin) {}
            func endVoiceCapture() {}
            func interrupt() {}
            func speak(_ line: String) {}
            var voiceSettingsServices: any VoiceSettingsServices { samples }
            var microphoneSettingsServices: any MicrophoneSettingsServices { fatalError() }
            var lessonPlaybackFactory: any LessonPlaybackFactory { fatalError() }
            var lessonReplaySurface: any LessonReplaySurface { fatalError() }
            var lessonAnswerCanvas: any LessonAnswerCanvas { fatalError() }
        }
        // The page's model first, with no Companion yet: there is nobody to hand the observers to.
        #expect(h.environment.features.companion == nil)
        let voice = h.work.settings.models.voice
        let companion = Companion()
        h.environment.features.companion = companion
        #expect(companion.samples.loading == nil && companion.samples.failure == nil)

        voice.selectVoice("first-voice")
        #expect(companion.samples.previews == ["first-voice"])
        let loading = companion.samples.loading
        let failure = companion.samples.failure
        #expect(loading != nil && failure != nil)

        loading?(["first-voice"])
        #expect(voice.previewLoadingIDs == ["first-voice"])
        loading?([])
        #expect(voice.previewLoadingIDs.isEmpty)

        failure?("first-voice")
        #expect(voice.previewFailedID == "first-voice")
        // Asking for another sample clears the line about the last one.
        voice.selectVoice("second-voice")
        #expect(voice.previewFailedID == nil)
        #expect(companion.samples.previews == ["first-voice", "second-voice"])
    }

    @Test func rootViewLaysOutOffscreenWithoutAWindow() {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.work.home.refresh()
        let root = h.work.home.rootView(controller: h.work.home.controller)
        let host = NSHostingView(rootView: root.frame(width: 900, height: 640))
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width > 0)
        #expect(h.work.home.controller.window == nil)
    }

    @Test func approvalCardShowsTheExactPayloadAndCountsAsASurface() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        let card = h.work.home.approvalCard
        #expect(await h.environment.approvals.request(ApprovalRequest(kind: .command, title: "x", payload: "rm a")) == .decline)
        card.appeared()
        #expect(h.environment.approvals.hasSurface)
        let task = Task { @MainActor in await h.environment.approvals.request(ApprovalRequest(kind: .command, title: "x", payload: "rm a")) }
        #expect(await h.wait { card.current?.payload == "rm a" })
        card.decide(.decline)
        #expect(await task.value == .decline)
        card.disappeared()
        #expect(!h.environment.approvals.hasSurface)
    }

    @Test func settingsPagesBuildAndServicesGoToThePlatform() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let settings = h.work.settings
        let page = settings.page(selection: .constant(.account))
        let host = NSHostingView(rootView: page.frame(width: 900, height: 640))
        host.layoutSubtreeIfNeeded()
        #expect(settings.developerVisible == false)
        // Account: key state read only now, through the injected provider; usage from stores.
        #expect(settings.models.account.isProviderReady == false)
        #expect(h.secrets.reads == 0)  // No key is saved, so there is nothing to read.
        try h.environment.keys.save("sk-test")
        settings.models.account.refresh()
        #expect(settings.models.account.isProviderReady)
        settings.models.account.removeAPIKey()
        #expect(h.secrets.count == 0)
        #expect(settings.models.account.isProviderReady == false)
        settings.account.presentLocalErase()
        #expect(h.erasePresented == 1)
        settings.account.quit()
        #expect(h.terminated)
    }

    @Test func eraseTouchesOnlyTheAppsOwnFolder() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let targets = h.work.settings.eraseTargets
        for url in targets.workFolders + targets.dataPaths {
            #expect(url.path.hasPrefix(h.root.path))
        }
    }

    @Test func bugReportRunsThroughDiagnosticsAndReveals() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let general = GeneralServices(platform: h.work.platform, capture: h.environment.capture, reporter: LocalBugReporter(environment: h.diagnostics, subsystem: "t", directory: h.root))
        general.saveBugReport()
        #expect(h.revealed.count == 1)
        #expect(h.diagnostics.written.keys.contains { $0.lastPathComponent.hasPrefix("state-") })
        #expect(h.diagnostics.written.values.allSatisfy { !$0.contains("sk-") })
    }

    @Test func routineRowServicesReachTheController() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let routines = h.work.proactive.coordinator.routines
        let routine = routines.create(title: "R", taskPrompt: "T", intervalSeconds: 3600)
        let services = RoutineServices(routines: routines)
        guard let id = UUID(uuidString: routine.id) else { Issue.record("routine id is not a UUID: \(routine.id)"); return }
        services.setPaused(true, id: id)
        #expect(routines.routine(id: routine.id)?.isPaused == true)
        services.delete(id)
        #expect(routines.routines.isEmpty)
    }

    @Test func shelfBuildsItemsAndActsOnJobs() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let id = h.work.jobs.startJob(JobStartRequest(title: "J", prompt: "go")).id
        _ = await h.finishedJob(id)
        let shelf = h.work.edgeShelfWork
        let item = try #require(shelf.rebuildItems().first { $0.key == "job:\(id)" })
        #expect(item.state == .ready)
        shelf.openJobInChat(id: id)
        #expect(h.work.jobs.store.book.job(id: id)?.isSeen == true)
        #expect(h.presented.last == "job:\(id)")
        shelf.dismissJob(id: id)
        #expect(!shelf.rebuildItems().contains { $0.key == "job:\(id)" })
    }
}

@MainActor
@Suite(.serialized)
struct LessonsPortraitTests {
    @Test func lessonsStayDormantByDefault() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        #expect(h.work.lessons.flags.createsRecorder == false)
        #expect(h.work.lessons.flags.clientCapabilities.isEmpty)
        #expect(h.work.lessons.replay(lessonID: UUID().uuidString, onWhiteBoard: false) == false)
        let saved = try #require(await h.work.execute(StreamedToolCall("save_drawing", ["drawing": "x"]), threadKey: nil))
        #expect(saved.content.stringValue == SaveDrawingTool.resultJSON(.failed))
        #expect(h.work.lessons.store.root.path.hasPrefix(h.root.path))
    }

    @Test func portraitPersistsAndSurvivesAReload() throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let helpii = h.work.jobs.roster.createHelpii(name: "B", role: "r", oneLiner: "o")
        h.work.portraits.assignStarterPortrait(slug: helpii.slug)
        let reloaded = HelpiiRoster(documents: h.environment.jobDocuments, root: h.work.jobs.root)
        #expect(RosterPortraits(roster: reloaded.stored).portraitAppearancesBySlug[helpii.slug] != nil)
        #expect(RosterPortraits(roster: reloaded.stored).slug(forKey: "helpii:\(helpii.slug)") == helpii.slug)
    }

    @Test func avatarFolderIsTheApps() {
        let h = WorkHarness(); defer { h.cleanUp() }
        #expect(h.work.portraits.avatars.directory.path.hasPrefix(h.root.path))
    }

    @Test func viewerHostIsInstalledAsTheDocumentColumn() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        HomeSpaceDocumentPreviewProvider.preview = nil
        await h.work.prepare()
        #expect(HomeSpaceDocumentPreviewProvider.preview != nil)
        HomeSpaceDocumentPreviewProvider.preview = nil
    }
}

/// Only an existing file that isn't a folder or a web page is handled; with the Home window on screen and a key for the
/// work, the window takes it and the notch folds; with the window in use, its document column; otherwise the notch's
/// Document tab.
@MainActor
@Suite struct DocumentRoutingTests {
    @Test func entriesAreNormalized() {
        typealias H = HomeBridge
        #expect(H.normalizedDocumentPath("https://x.com/a", workingDirectory: "/w") == "https://x.com/a")
        #expect(H.normalizedDocumentPath("file:///tmp/a.pdf", workingDirectory: "/w") == "/tmp/a.pdf")
        #expect(H.normalizedDocumentPath("/tmp/a.pdf", workingDirectory: "/w") == "/tmp/a.pdf")
        #expect(H.normalizedDocumentPath("~/a.pdf", workingDirectory: "/w") == (NSHomeDirectory() as NSString).appendingPathComponent("a.pdf"))
        #expect(H.normalizedDocumentPath("out/a.pdf", workingDirectory: "/w") == "/w/out/a.pdf")
        func exists(_ dir: Bool) -> (String, inout Bool) -> Bool { { _, isDir in isDir = dir; return true } }
        #expect(H.opensInDocumentView("/a/b.pdf", fileExists: exists(false)))
        #expect(!H.opensInDocumentView("/a/site.xhtml", fileExists: exists(false)))
        #expect(!H.opensInDocumentView("/a/folder", fileExists: exists(true)))
        #expect(!H.opensInDocumentView("/a/gone.pdf", fileExists: { _, _ in false }))
    }

    @Test func aFileGoesToTheWindowOrTheNotchByWhatIsOnScreen() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        await h.work.prepare()
        let file = h.root.appendingPathComponent("report.md")
        try Data("# Hi".utf8).write(to: file)
        let home = h.work.home
        var inNotch: [String] = []
        var folds = 0
        home.openDocumentInNotch = { path, _ in inNotch.append(path); return true }
        home.foldNotchIfAgentPeek = { folds += 1 }

        // Window not on screen: the notch.
        home.isWindowOnScreen = { false }
        home.isWindowInUse = { false }
        #expect(home.routeDocument(path: file.path, threadID: nil))
        #expect(inNotch == [file.standardizedFileURL.path])
        #expect(home.model.documentPath == nil)

        // Window on screen and a key for the work: the window, and the notch folds.
        home.isWindowOnScreen = { true }
        #expect(home.routeDocument(path: file.path, key: "job:abc", threadID: "t"))
        #expect(folds == 1)
        #expect(h.presented.last == "job:abc")
        #expect(home.model.documentPath == file.standardizedFileURL.path)
        #expect(inNotch.count == 1)

        // Window on screen, no key, but in use: its document column, nothing folds.
        home.isWindowInUse = { true }
        #expect(home.routeDocument(path: file.path, threadID: nil))
        #expect(folds == 1)
        #expect(inNotch.count == 1)

        // A folder or a missing file isn't handled.
        #expect(!home.routeDocument(path: h.root.path, threadID: nil))
        #expect(!home.routeDocument(path: h.root.appendingPathComponent("gone.pdf").path, threadID: nil))
    }
}

@MainActor
@Suite struct AgentFileIndexTests {
    @Test func theRulesAreFixed() throws {
        #expect(AgentFileIndex.deduplicated([" /a/Report.pdf", "/b/report.PDF", "", "https://x.com/a", "https://x.com/a", "/c/notes.md"])
            == ["/a/Report.pdf", "https://x.com/a", "/c/notes.md"])
        let dates: [String: Date] = ["/new": Date(timeIntervalSince1970: 300), "/old": Date(timeIntervalSince1970: 100)]
        #expect(AgentFileIndex.newestFirst(["/undated1", "/old", "/undated2", "/new"], date: { dates[$0] }) == ["/new", "/old", "/undated1", "/undated2"])

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let deep = root.appendingPathComponent("a/b/c")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Tool.app"), withIntermediateDirectories: true)
        for (index, name) in ["one.txt", "a/two.txt", "a/b/three.txt", "a/b/c/four.txt", ".hidden"].enumerated() {
            let url = root.appendingPathComponent(name)
            try Data("x".utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(1000 + index))], ofItemAtPath: url.path)
        }
        let found = AgentFileIndex.recentFiles(in: root, limit: 12).map { ($0 as NSString).lastPathComponent }
        #expect(Set(found) == ["one.txt", "two.txt", "Tool.app"])
        #expect(AgentFileIndex.recentFiles(in: root, limit: 1).count == 1)
    }

    @Test func aRefreshListsEachHelpiisNewestThree() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let output = root.appendingPathComponent("scout/output")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var made: [String] = []
        for index in 0..<5 {
            let url = output.appendingPathComponent("file\(index).md")
            try Data("x".utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(2000 + index))], ofItemAtPath: url.path)
            made.append(url.path)
        }
        var clock = Date(timeIntervalSince1970: 0)
        let index = AgentFileIndex(
            sources: { [AgentFileIndex.Source(slug: "scout", workspaceFolder: root.appendingPathComponent("scout").path, madeEntries: ["https://x.com/plan"])] },
            workingDirectory: { root.path }, now: { clock })
        await index.performRefresh()
        let entries = try #require(index.artifactEntriesBySlug["scout"])
        #expect(entries.count == 3)
        #expect(entries.map { ($0 as NSString).lastPathComponent } == ["file4.md", "file3.md", "file2.md"])
        #expect(index.producedFiles.map(\.helpiiSlug) == ["scout", "scout", "scout"])
        #expect(index.producedFiles.first?.modifiedAt == Date(timeIntervalSince1970: 2004))

        // A second refresh within 2 s is dropped; after 2 s it runs.
        index.refresh()
        clock = clock.addingTimeInterval(1)
        index.refresh()
        index.reset()
        #expect(index.artifactEntriesBySlug.isEmpty)
        #expect(index.producedFiles.isEmpty)
        _ = made
    }
}

@Suite struct RecentCompanionTurnsTests {
    private func messages(_ at: Date) -> [ConversationMessage] {
        (0..<12).flatMap { index in
            [ConversationMessage(role: .user, text: "ask \(index) " + String(repeating: "x", count: 300), date: at.addingTimeInterval(Double(index))),
             ConversationMessage(role: .assistant, text: "reply \(index)", date: at.addingTimeInterval(Double(index))),
             ConversationMessage(role: .assistant, text: "more", date: at.addingTimeInterval(Double(index)))]
        }
    }

    @Test func turnsAreTheLastTenExchangesCut() {
        let turns = RecentCompanionTurns.turns(messages(Date()))
        #expect(turns.count == 10 && turns.first?.user.hasPrefix("ask 2 ") == true)
        #expect(turns.first?.user.count == 250 && turns.first?.reply == "reply 2 more")
    }

    @Test func aNewJobReadsThemOnlyWhenItRefersBack() {
        let now = Date()
        let turns = RecentCompanionTurns.turns(messages(now.addingTimeInterval(-60)))
        #expect(RecentCompanionTurns.forNewJob(turns, ask: "Research flights to Lisbon", consumed: [], now: now).isEmpty)
        #expect(RecentCompanionTurns.forNewJob(turns, ask: "compare these", consumed: [], now: now).count == 10)
        #expect(RecentCompanionTurns.forNewJob(turns, ask: "OK, go ahead", consumed: [], now: now).count == 10)
        #expect(RecentCompanionTurns.forNewJob(turns, ask: "do it", consumed: Set(turns.map(\.id)), now: now).isEmpty)
        #expect(RecentCompanionTurns.forNewJob(turns, ask: "do it", consumed: [], now: now.addingTimeInterval(400)).isEmpty)  // older than 180 s
    }

    @Test func aFollowUpReadsSinceTheThreadLastHeard() {
        let now = Date()
        let turns = RecentCompanionTurns.turns(messages(now.addingTimeInterval(-600)))
        #expect(RecentCompanionTurns.forFollowUp(turns, lastHeard: nil, consumed: [], now: now).count == 10)
        #expect(RecentCompanionTurns.forFollowUp(turns, lastHeard: nil, consumed: Set(turns.prefix(4).map(\.id)), now: now).count == 6)
        #expect(RecentCompanionTurns.forFollowUp(turns, lastHeard: turns[7].createdAt, consumed: [], now: now).map(\.user.first) == ["a", "a"])
        #expect(RecentCompanionTurns.forFollowUp(turns, lastHeard: nil, consumed: [], now: now.addingTimeInterval(1_900)).isEmpty)  // past 30 min
    }
}

@MainActor @Suite(.serialized) struct JobScreenshotTests {
    struct CaptureFailed: Error {}

    @Test func theRuleIsFixed() {
        #expect(JobScreenshotRule.voice(includeScreenshot: nil).captures && JobScreenshotRule.voice(includeScreenshot: true).captures)
        #expect(!JobScreenshotRule.voice(includeScreenshot: false).captures)
        #expect(!JobScreenshotRule.typed.captures && !JobScreenshotRule.routine.captures && !JobScreenshotRule.none.captures)
        #expect(JobScreenshotRule(source: .proactiveSuggestion).captures && JobScreenshotRule(source: .retry).captures)
        #expect(JobScreenshotRule.routine.isBackground && JobScreenshotRule(source: .extraEffort).isBackground && !JobScreenshotRule.typed.isBackground)
    }

    @Test func aVoiceSpawnTakesTheScreenAndTheJobIsTold() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.work.jobs.captureScreens = { [Data([0xFF, 0xD8, 1]), Data([0xFF, 0xD8, 2])] }
        _ = await h.work.execute(StreamedToolCall("sessions_spawn", ["task": "Summarize this page"]), threadKey: nil)
        #expect(await h.wait { !h.runner.requests.isEmpty })
        let request = h.runner.requests[0]
        #expect(request.attachments.map(\.lastPathComponent) == ["screen-1.jpg", "screen-2.jpg"])
        #expect(try Data(contentsOf: request.attachments[0]) == Data([0xFF, 0xD8, 1]))
        let note = try #require(request.turnNote)
        #expect(note.contains("The screenshots attached to this message show the desktop as it is now") && note.contains("Attached screenshot files:\n" + request.attachments[0].path))
        #expect(note.contains("Those files are the same screenshots saved locally"))
    }

    @Test func optingOutTypingAndRoutinesTakeNone() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        var taken = 0
        h.work.jobs.captureScreens = { taken += 1; return [Data([1])] }
        _ = await h.work.execute(StreamedToolCall("sessions_spawn", ["task": "Plan a trip", "include_screenshot": false]), threadKey: nil)
        #expect(await h.wait { h.runner.requests.count == 1 })
        #expect(h.runner.requests[0].turnNote?.contains("This turn has no desktop screenshot (it came from inside your chat") == true)
        let id = try #require(h.runner.requests[0].jobID)
        _ = await h.finishedJob(id)
        h.work.jobs.followUp(jobID: id, text: "and add hotels")
        #expect(await h.wait { h.runner.requests.count == 2 })
        var routine = JobStartRequest(title: "Daily", prompt: "check")
        routine.screenshotRule = .routine
        _ = h.work.jobs.startJob(routine, offersCancelWindow: false)
        #expect(await h.wait { h.runner.requests.count == 3 })
        #expect(h.runner.requests[2].turnNote?.contains("(it started in the background, not from anything the user is looking at)") == true)
        #expect(taken == 0)
    }

    @Test func aFailedCaptureFailsTheLaunch() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.work.jobs.captureScreens = { throw CaptureFailed() }
        _ = await h.work.execute(StreamedToolCall("sessions_spawn", ["task": "What's on my screen?"]), threadKey: nil)
        #expect(await h.wait { !h.work.jobs.store.jobs.isEmpty })
        let id = try #require(h.work.jobs.store.jobs.first?.id)
        let job = try #require(await h.finishedJob(id))
        #expect(job.outcome == .failed && h.runner.requests.isEmpty)
    }
}
