import Foundation
import Testing
@testable import JobsKit

@Suite("Job creation")
struct JobCreationTests {
    @Test func idIsTenLowercaseHexFromUUIDWithoutDashes() {
        #expect(JobCreation.makeID(UUID(uuidString: "ABCDEF01-2345-6789-ABCD-EF0123456789")!) == "abcdef0123")
    }

    @Test func fallbackTitleUsesFirstLineTrimmed() {
        #expect(JobCreation.fallbackTitle(prompt: "  Find flights \nand hotels") == "Find flights")
    }

    @Test func fallbackTitleBoundaryAt48() {
        let exactly48 = String(repeating: "a", count: 48)
        #expect(JobCreation.fallbackTitle(prompt: exactly48) == exactly48)
        let over = String(repeating: "a", count: 49)
        #expect(JobCreation.fallbackTitle(prompt: over) == String(repeating: "a", count: 46) + "…")
    }

    @Test func fallbackTitleTrimsTheCutBeforeEllipsis() {
        let prompt = String(repeating: "a", count: 45) + " " + String(repeating: "b", count: 10)
        #expect(JobCreation.fallbackTitle(prompt: prompt) == String(repeating: "a", count: 45) + "…")
    }

    @Test func emptyPromptTitleIsJob() {
        #expect(JobCreation.fallbackTitle(prompt: "  \n ") == "Job")
        #expect(JobCreation.title(explicit: "   ", prompt: "") == "Job")
        #expect(JobCreation.title(explicit: " Named ", prompt: "other") == "Named")
    }

    @Test func slugFoldsDiacriticsAndCaseAndJoinsWords() {
        #expect(JobCreation.slug("Café Déjà-Vu: Plan #2") == "cafe-deja-vu-plan-2")
    }

    @Test func slugDropsNonASCII() {
        #expect(JobCreation.slug("日本語") == "")
        #expect(JobCreation.slug("日本 report") == "report")
    }

    @Test func slugStopsOnceLengthExceedsForty() {
        // 39 + "-" + "bbb" passes 40, so that word is kept and joining stops.
        let long = String(repeating: "a", count: 39)
        #expect(JobCreation.slug("\(long) bbb ccc") == "\(long)-bbb")
        // Exactly 40 does not stop joining.
        let forty = String(repeating: "a", count: 40)
        #expect(JobCreation.slug("\(forty) bb cc") == "\(forty)-bb")
    }

    @Test func folderLayout() {
        #expect(JobCreation.folderPath(root: "/r", title: "Hello World", id: "abc") == "/r/jobs/hello-world-abc")
        #expect(JobCreation.folderPath(root: "/r", title: "日本語", id: "abc") == "/r/jobs/abc")
    }

    @Test func startsNowForm() {
        let job = JobCreation.makeJob(prompt: "Plan a trip", title: nil, root: "/r", startsNow: true, colorsInUse: [], environment: testEnvironment())
        #expect(job.id == "abcdef0123")
        #expect(job.title == "Plan a trip")
        #expect(job.outcome == .working)
        #expect(job.finishedAt == nil)
        #expect(!job.isSeen && !job.isDismissed)
        #expect(job.runs == [HelpiiJob.Run(startedAt: referenceDate, ask: "Plan a trip")])
        #expect(job.folderPath == "/r/jobs/plan-a-trip-abcdef0123")
    }

    @Test func dormantRoutineForm() {
        let job = JobCreation.makeJob(prompt: "Check", title: "Check", root: "/r", startsNow: false, colorsInUse: [], environment: testEnvironment())
        #expect(job.outcome == .done)
        #expect(job.finishedAt == referenceDate)
        #expect(job.isSeen && job.isDismissed)
        #expect(job.runs == [])
    }

    @Test func promptAndRunAskCappedAt2000() {
        let job = JobCreation.makeJob(prompt: String(repeating: "x", count: 2500), title: nil, root: "/r", startsNow: true, colorsInUse: [], environment: testEnvironment())
        #expect(job.prompt.count == 2000)
        #expect(job.runs?.first?.ask.count == 2000)
    }

    @Test func colorPicksAmongLeastUsed() {
        let inUse = ["red", "red", "blue", "yellow", "green", "green"]
        // blue and yellow have one use each; index 1 picks the second least used.
        #expect(JobCreation.leastUsedColor(inUse: inUse) { _ in 1 } == .yellow)
        #expect(JobCreation.leastUsedColor(inUse: inUse) { $0 == 2 ? 0 : -1 } == .blue)
        #expect(JobCreation.leastUsedColor(inUse: []) { _ in 0 } == .red)
    }
}

@Suite("Job JSON and 3.2")
struct JobCodingTests {
    @Test func keysEqualFieldNamesAndDatesAreISO8601() throws {
        var job = sampleJob()
        job.summary = "S"
        job.waitingStep = HelpiiJobUserStep(step: "Do", page: "https://a", doneWhenURLContains: "b", askedAt: referenceDate)
        let data = try JobJSON.encoder().encode([job])
        let array = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
        let object = array[0]
        for key in ["id", "title", "prompt", "folderPath", "createdAt", "outcome", "summary", "artifactEntries", "isSeen", "isDismissed", "runs", "waitingStep"] {
            #expect(object[key] != nil, "missing \(key)")
        }
        #expect(object["outcome"] as? String == "working")
        #expect((object["createdAt"] as? String)?.contains("T") == true)
        let step = object["waitingStep"] as! [String: Any]
        #expect(step["doneWhenURLContains"] as? String == "b")
        #expect(step["askedAt"] is String)
    }

    @Test func roundTrip() throws {
        var job = sampleJob()
        job.suggestionCardID = UUID()
        job.answer = HelpiiAnswer(line: "L", quiet: true)
        let data = try JobJSON.encoder().encode(job)
        #expect(try JobJSON.decoder().decode(HelpiiJob.self, from: data) == job)
    }

    @Test func decodesJobWithoutOptionalFields() throws {
        let json = #"{"id":"a","title":"t","prompt":"p","folderPath":"/f","createdAt":"2026-10-31T10:00:00Z","outcome":"done","artifactEntries":[],"isSeen":true,"isDismissed":false}"#
        let job = try JobJSON.decoder().decode(HelpiiJob.self, from: Data(json.utf8))
        #expect(job.runs == nil)
        #expect(job.answer == nil)
        #expect(job.outcome == .done)
    }

    @Test func nicknameOverridesDisplayWhenNonEmptyAfterTrim() {
        var job = sampleJob(title: "Title")
        #expect(job.displayName == "Title")
        job.nickname = "  "
        #expect(job.displayName == "Title")
        job.nickname = " Nick "
        #expect(job.displayName == "Nick")
    }

    @Test func kindSymbolsInContractOrder() {
        #expect(HelpiiJobKind.allCases.map(\.symbolName) == ["doc.richtext.fill", "doc.text.fill", "tablecells.fill", "rectangle.on.rectangle.angled.fill", "photo.fill", "play.rectangle.fill", "globe", "chevron.left.forwardslash.chevron.right", "paperplane.fill", "magnifyingglass"])
    }
}

@Suite("Job kind")
struct JobKindTests {
    @Test(arguments: [
        ("https://a.com/x.pdf", HelpiiJobKind.page), ("http://a", .page), ("/a/b.PDF", .pdf), ("/a.docx", .document), ("/a.key", .slides),
        ("/a.numbers", .sheet), ("/a.webp", .image), ("/a.mkv", .video), ("/a.htm", .page), ("/a.rs", .code), ("/a.app", .code), ("/a.unknown", .document), ("/noext", .document),
    ])
    func artifactKinds(path: String, kind: HelpiiJobKind) {
        #expect(HelpiiJobKind.classify(artifact: path, prompt: "", title: "") == kind)
    }

    @Test(arguments: [
        ("make a pdf of the spreadsheet", HelpiiJobKind.pdf),
        ("build a table", .sheet),
        ("a slide deck", .slides),
        ("a landing page", .page),
        ("edit my reel", .video),
        ("design a logo", .image),
        ("fix this bug", .code),
        ("send a note", .message),
        ("text mom", .message),
        ("write an essay", .document),
        ("what is the weather", .research),
    ])
    func textOrder(text: String, kind: HelpiiJobKind) {
        #expect(HelpiiJobKind.classify(artifact: nil, prompt: text, title: "") == kind)
    }

    @Test func textRuleKeepsItsTrailingSpace() {
        // `text ` needs its space: a word ending in "text" at the very end of the joined string is no message.
        #expect(HelpiiJobKind.classify(artifact: nil, prompt: "x", title: "context") == .research)
        #expect(HelpiiJobKind.classify(artifact: nil, prompt: "text them", title: "x") == .message)
    }
}

@Suite("State transitions")
struct JobTransitionTests {
    let calendar = utcCalendar()

    @Test func reopenClearsFlagsAndMarksLaterDay() {
        var job = sampleJob()
        job.threadID = "t"
        job.outcome = .done
        job.finishedAt = referenceDate
        job.waitingStep = HelpiiJobUserStep(step: "s", askedAt: referenceDate)
        job.isSeen = true
        job.isDismissed = true
        job.isArchived = true
        job.reopen(now: referenceDate.addingTimeInterval(2 * 86_400), calendar: calendar)
        #expect(job.followedUpOnLaterDay == true)
        #expect(job.outcome == .working)
        #expect(job.finishedAt == nil && job.waitingStep == nil && job.isArchived == nil)
        #expect(!job.isSeen && !job.isDismissed)
    }

    @Test func reopenSameDayOrWithoutThreadDoesNotMarkLaterDay() {
        var sameDay = sampleJob()
        sameDay.threadID = "t"
        sameDay.reopen(now: referenceDate.addingTimeInterval(1), calendar: calendar)
        #expect(sameDay.followedUpOnLaterDay == nil)
        var noThread = sampleJob()
        noThread.reopen(now: referenceDate.addingTimeInterval(5 * 86_400), calendar: calendar)
        #expect(noThread.followedUpOnLaterDay == nil)
    }

    @Test func threadAssignmentFillsLatestRunWhenNil() {
        var job = sampleJob()
        job.assignThread("t1")
        #expect(job.threadID == "t1" && job.runs?.last?.threadID == "t1")
        job.assignThread("t2")
        #expect(job.threadID == "t2" && job.runs?.last?.threadID == "t1")
    }

    @Test func legacyRunsSynthesizedWithWorkingAsStopped() {
        var job = sampleJob(prompt: "Ask")
        job.runs = nil
        job.outcome = .working
        job.migrateLegacyRuns()
        #expect(job.runs?.count == 1)
        #expect(job.runs?[0].startedAt == job.createdAt)
        #expect(job.runs?[0].ask == "Ask")
        #expect(job.runs?[0].outcome == .stopped)
    }

    @Test func newRunMigratesThenAppendsAndClearsStep() {
        var job = sampleJob()
        job.runs = nil
        job.outcome = .done
        job.waitingStep = HelpiiJobUserStep(step: "s", askedAt: referenceDate)
        let later = referenceDate.addingTimeInterval(10)
        job.appendRun(thread: "t", ask: String(repeating: "y", count: 2100), now: later)
        #expect(job.runs?.count == 2)
        #expect(job.runs?[1] == HelpiiJob.Run(threadID: "t", startedAt: later, ask: String(repeating: "y", count: 2000), outcome: .working))
        #expect(job.waitingStep == nil)
    }

    @Test func turnEndAppliesCapsAndReplacementRules() {
        var job = sampleJob()
        job.artifactEntries = ["/old"]
        job.summary = "old summary"
        job.isSeen = true
        let later = referenceDate.addingTimeInterval(60)
        let longSummary = String(repeating: "s", count: 500)
        job.applyTurnEnd(JobTurnEnd(outcome: .done, summary: longSummary, reply: String(repeating: "r", count: 1500), artifacts: ["/new"]), now: later)
        #expect(job.outcome == .done && job.finishedAt == later && !job.isSeen)
        #expect(job.summary == longSummary)
        #expect(job.replyText?.count == 1200)
        #expect(job.artifactEntries == ["/new"] && job.latestReplyArtifactEntries == ["/new"])
        #expect(job.runs?.last?.finishedAt == later && job.runs?.last?.outcome == .done)
        #expect(job.runs?.last?.summary?.count == 400)
    }

    @Test func turnEndKeepsEarlierValuesWhenNewOnesAreEmpty() {
        var job = sampleJob()
        job.artifactEntries = ["/keep"]
        job.summary = "keep"
        job.replyText = "keep reply"
        job.applyTurnEnd(JobTurnEnd(outcome: .stopped, summary: "  ", reply: nil, artifacts: []), now: referenceDate)
        #expect(job.summary == "keep" && job.replyText == "keep reply")
        #expect(job.artifactEntries == ["/keep"])
        #expect(job.latestReplyArtifactEntries == [])
    }

    @Test func waitingStepOnlyAfterDone() {
        let step = HelpiiJobUserStep(step: "s", askedAt: referenceDate)
        var done = sampleJob()
        done.applyTurnEnd(JobTurnEnd(outcome: .done, waitingStep: step), now: referenceDate)
        #expect(done.waitingStep == step)
        var failed = sampleJob()
        failed.waitingStep = step
        failed.applyTurnEnd(JobTurnEnd(outcome: .failed, waitingStep: step), now: referenceDate)
        #expect(failed.waitingStep == nil)
    }

    @Test func turnEndInitPicksSummaryByOutcomeAndExplicitWins() {
        let task = JobTaskSnapshot(lifecycle: .completed, pendingUserStep: HelpiiJobUserStep(step: "s", askedAt: referenceDate), finalResponseMarkdown: " reply ", finalSummary: "fine", failureSummary: "bad")
        #expect(JobTurnEnd(outcome: .done, task: task).summary == "fine")
        #expect(JobTurnEnd(outcome: .done, task: task).reply == "reply")
        #expect(JobTurnEnd(outcome: .failed, task: task).summary == "bad")
        #expect(JobTurnEnd(outcome: .failed, task: task).waitingStep == nil)
        #expect(JobTurnEnd(outcome: .done, task: task, explicitSummary: "mine").summary == "mine")
    }

    @Test func offeredFormAndStart() {
        var job = sampleJob()
        let card = UUID()
        job.markOffered(cardID: card, now: referenceDate)
        #expect(job.isOffered)
        #expect(job.outcome == .stopped && job.finishedAt == referenceDate && job.isSeen)
        #expect(job.runs == [])
        job.startOffered(now: referenceDate, calendar: calendar)
        #expect(!job.isOffered && job.suggestionCardID == nil)
        #expect(job.runs?.count == 1 && job.runs?[0].ask == job.prompt)
        #expect(job.outcome == .working && !job.isSeen)
    }

    @Test func restartRule() {
        var working = sampleJob()
        working.applyRestartRule(now: referenceDate)
        #expect(working.outcome == .stopped && working.finishedAt == referenceDate && working.summary == nil)
        var withFinish = sampleJob()
        let earlier = referenceDate.addingTimeInterval(-5)
        withFinish.finishedAt = earlier
        withFinish.applyRestartRule(now: referenceDate)
        #expect(withFinish.finishedAt == earlier)
        var done = sampleJob()
        done.outcome = .done
        done.applyRestartRule(now: referenceDate)
        #expect(done.outcome == .done && done.finishedAt == nil)
    }
}

@Suite("Retention and lists")
struct JobBookTests {
    func jobs(count: Int, dismissed: Bool) -> [HelpiiJob] {
        (0..<count).map { index in
            var job = sampleJob(id: "job\(index)", createdAt: referenceDate.addingTimeInterval(Double(index)))
            job.isDismissed = dismissed
            return job
        }
    }

    @Test func noPruningAtEighty() {
        var book = JobBook(jobs: jobs(count: 80, dismissed: true))
        #expect(book.applyRetention().isEmpty)
        #expect(book.jobs.count == 80)
    }

    @Test func prunesOldestDismissedAbove80() {
        var book = JobBook(jobs: jobs(count: 83, dismissed: true).shuffled())
        let removed = book.applyRetention()
        #expect(Set(removed.map(\.id)) == ["job0", "job1", "job2"])
        #expect(book.jobs.count == 80)
    }

    @Test func undismissedAndRoutineJobsSurviveSoStoreCanExceed80() {
        var all = jobs(count: 85, dismissed: false)
        all[0].isDismissed = true
        all[1].isDismissed = true
        var book = JobBook(jobs: all, jobIDsWithRoutines: ["job0"])
        let removed = book.applyRetention()
        #expect(removed.map(\.id) == ["job1"])
        #expect(book.jobs.count == 84)
    }

    @Test func visibleListFiltersDismissedAndSortsAscending() {
        var a = sampleJob(id: "a", createdAt: referenceDate.addingTimeInterval(5))
        let b = sampleJob(id: "b", createdAt: referenceDate)
        let c = sampleJob(id: "c", createdAt: referenceDate.addingTimeInterval(1))
        a.isDismissed = false
        var hidden = sampleJob(id: "d")
        hidden.isDismissed = true
        #expect(JobBook(jobs: [a, b, c, hidden]).visibleJobs.map(\.id) == ["b", "c", "a"])
    }

    @Test func updateOnlyReportsRealChange() {
        var book = JobBook(jobs: [sampleJob()])
        #expect(!book.update(id: "aaaaaaaaaa") { $0.title = "Sample" })
        #expect(book.update(id: "aaaaaaaaaa") { $0.title = "New" })
        #expect(!book.update(id: "missing") { $0.title = "X" })
    }

    @Test func jobLookupByIdentifierThenThread() {
        var job = sampleJob()
        job.threadID = "t"
        let book = JobBook(jobs: [job])
        #expect(book.job(for: JobTaskSnapshot(jobIdentifier: job.id, lifecycle: .running))?.id == job.id)
        #expect(book.job(for: JobTaskSnapshot(threadID: "t", lifecycle: .running))?.id == job.id)
        #expect(book.job(for: JobTaskSnapshot(threadID: "x", lifecycle: .running)) == nil)
    }

    @Test func relinkMovesOfferedJobToTheOneMatchingUnusedCard() {
        let gone = UUID(), replacement = UUID(), other = UUID()
        var job = sampleJob(prompt: "Same prompt")
        job.markOffered(cardID: gone, now: referenceDate)
        let book = JobBook(jobs: [job])
        let cards = [OfferedJobCard(id: replacement, title: "T", agentPrompt: "Same prompt"), OfferedJobCard(id: other, title: "T", agentPrompt: "Different")]
        #expect(book.relinkedOfferedJobs(cards: cards) == [job.id: replacement])
    }

    @Test func relinkComparesFirst2000AndSkipsAmbiguousOrLiveCards() {
        let gone = UUID()
        let long = String(repeating: "p", count: 2100)
        var job = sampleJob(prompt: String(long.prefix(2000)))
        job.markOffered(cardID: gone, now: referenceDate)
        let book = JobBook(jobs: [job])
        #expect(book.relinkedOfferedJobs(cards: [OfferedJobCard(id: UUID(), title: "", agentPrompt: long)]).count == 1)
        let two = [OfferedJobCard(id: UUID(), title: "", agentPrompt: long), OfferedJobCard(id: UUID(), title: "", agentPrompt: long)]
        #expect(book.relinkedOfferedJobs(cards: two).isEmpty)
        #expect(book.relinkedOfferedJobs(cards: [OfferedJobCard(id: gone, title: "", agentPrompt: "x")]).isEmpty)
    }
}

@Suite("Rail phase and card copy and 6")
struct JobRailTests {
    @Test(arguments: [(HelpiiJob.Outcome.working, HelpiiJobRailPhase.working), (.done, .done), (.failed, .failed), (.stopped, .stopped)])
    func noTaskUsesOutcome(outcome: HelpiiJob.Outcome, phase: HelpiiJobRailPhase) {
        var job = sampleJob()
        job.outcome = outcome
        #expect(JobRail.phase(job: job, task: nil) == phase)
    }

    @Test func noTaskWaitingStepOnlyCountsWhenDone() {
        var job = sampleJob()
        job.waitingStep = HelpiiJobUserStep(step: "s", askedAt: referenceDate)
        job.outcome = .done
        #expect(JobRail.phase(job: job, task: nil) == .needsYou)
        job.outcome = .failed
        #expect(JobRail.phase(job: job, task: nil) == .failed)
    }

    @Test func taskPausesNeedYou() {
        let job = sampleJob()
        #expect(JobRail.phase(job: job, task: JobTaskSnapshot(lifecycle: .running, pendingComputerUseRequest: "x")) == .needsYou)
        #expect(JobRail.phase(job: job, task: JobTaskSnapshot(lifecycle: .running, requiresExtraEffortApproval: true)) == .needsYou)
    }

    @Test func terminalWithUnresolvedStepNeedsYou() {
        let step = HelpiiJobUserStep(step: "s", askedAt: referenceDate)
        #expect(JobRail.phase(job: sampleJob(), task: JobTaskSnapshot(lifecycle: .completed, pendingUserStep: step)) == .needsYou)
        #expect(JobRail.phase(job: sampleJob(), task: JobTaskSnapshot(lifecycle: .running, pendingUserStep: step)) == .working)
    }

    @Test(arguments: [(JobTaskLifecycle.queued, HelpiiJobRailPhase.queued), (.running, .working), (.completed, .done), (.failed, .failed), (.interrupted, .stopped)])
    func lifecycleMapping(lifecycle: JobTaskLifecycle, phase: HelpiiJobRailPhase) {
        #expect(JobRail.phase(job: sampleJob(), task: JobTaskSnapshot(lifecycle: lifecycle)) == phase)
    }

    @Test func subtitles() {
        var job = sampleJob()
        #expect(JobRail.subtitle(job: job, phase: .queued, task: nil) == "Getting started…")
        #expect(JobRail.subtitle(job: job, phase: .working, task: nil) == "Working on it")
        #expect(JobRail.subtitle(job: job, phase: .working, task: JobTaskSnapshot(lifecycle: .running, latestThinkingHeading: "Thinking hard")) == "Thinking hard")
        #expect(JobRail.subtitle(job: job, phase: .working, task: JobTaskSnapshot(lifecycle: .running, latestActivityText: "Using: x", latestThinkingHeading: "T")) == "Using: x")
        #expect(JobRail.subtitle(job: job, phase: .needsYou, task: JobTaskSnapshot(lifecycle: .running, pendingComputerUseRequest: "Click Send")) == "One step on your Mac: Click Send")
        #expect(JobRail.subtitle(job: job, phase: .needsYou, task: nil) == "More agent messages needed to continue.")
        #expect(JobRail.subtitle(job: job, phase: .done, task: nil) == "Done.")
        #expect(JobRail.subtitle(job: job, phase: .failed, task: nil) == "Something went wrong.")
        #expect(JobRail.subtitle(job: job, phase: .failed, task: JobTaskSnapshot(lifecycle: .failed, failureSummary: "Boom")) == "Boom")
        #expect(JobRail.subtitle(job: job, phase: .stopped, task: nil) == "Stopped before it finished.")
        job.summary = " Result "
        #expect(JobRail.subtitle(job: job, phase: .done, task: nil) == "Result")
        #expect(JobRail.subtitle(job: job, phase: .stopped, task: nil) == "Result")
    }

    @Test func stateWordsForTools() {
        var offered = sampleJob()
        offered.markOffered(cardID: UUID(), now: referenceDate)
        #expect(JobRail.stateWords(job: offered, task: nil) == "offered, not started")
        #expect(JobRail.stateWords(job: sampleJob(), task: JobTaskSnapshot(lifecycle: .queued)) == "starting")
        #expect(JobRail.stateWords(job: sampleJob(), task: nil) == "working now")
        var done = sampleJob()
        done.outcome = .done
        #expect(JobRail.stateWords(job: done, task: nil) == "done")
        done.waitingStep = HelpiiJobUserStep(step: "s", askedAt: referenceDate)
        #expect(JobRail.stateWords(job: done, task: nil) == "waiting on the user")
    }

    @Test func failureClassification() {
        #expect(JobCopy.classifiedFailure("HTTP 400 app_update_required") == JobCopy.updateRequired)
        #expect(JobCopy.classifiedFailure("This Task Needs Extra Effort") == JobCopy.requiresExtraEffort)
        #expect(JobCopy.classifiedFailure("helpii_upstream_auth_error") == JobCopy.agentsStopped)
        #expect(JobCopy.classifiedFailure("disk full") == nil)
    }
}

@Suite("Follow-up routing")
struct JobRoutingTests {
    func finished(outcome: HelpiiJob.Outcome, age: TimeInterval) -> HelpiiJob {
        var job = sampleJob()
        job.threadID = "old"
        job.outcome = outcome
        job.finishedAt = referenceDate.addingTimeInterval(-age)
        return job
    }

    @Test func liveTaskRoutesToItsThread() {
        let task = JobTaskSnapshot(threadID: "live", lifecycle: .running)
        let route = JobRouting.route(.init(job: finished(outcome: .done, age: 10), task: task, now: referenceDate))
        #expect(route.targetThreadID == "live" && route.newRunFollowsThreadID == nil)
    }

    @Test func pausedOrActiveTerminalTaskAlsoRoutesToThread() {
        let paused = JobTaskSnapshot(threadID: "p", lifecycle: .failed, requiresExtraEffortApproval: true)
        #expect(JobRouting.route(.init(job: sampleJob(), task: paused, now: referenceDate)).targetThreadID == "p")
        let computer = JobTaskSnapshot(threadID: "c", lifecycle: .completed, pendingComputerUseRequest: "x")
        #expect(JobRouting.route(.init(job: sampleJob(), task: computer, now: referenceDate)).targetThreadID == "c")
        let active = JobTaskSnapshot(threadID: "a", lifecycle: .completed)
        #expect(JobRouting.route(.init(job: sampleJob(), task: active, threadIsActive: true, now: referenceDate)).targetThreadID == "a")
    }

    @Test func doneOrStoppedWithin24HoursResumesSameThread() {
        for outcome in [HelpiiJob.Outcome.done, .stopped] {
            let route = JobRouting.route(.init(job: finished(outcome: outcome, age: 86_399), task: nil, now: referenceDate))
            #expect(route == HelpiiJobMessageRoute(targetThreadID: "old", newRunFollowsThreadID: nil, resumesFinishedRun: true))
        }
    }

    @Test func exactly24HoursStartsFreshFollowingOldThread() {
        let route = JobRouting.route(.init(job: finished(outcome: .done, age: 86_400), task: nil, now: referenceDate))
        #expect(route == HelpiiJobMessageRoute(targetThreadID: nil, newRunFollowsThreadID: "old", resumesFinishedRun: false))
    }

    @Test func failedNeverQualifiesForSameThreadResume() {
        let route = JobRouting.route(.init(job: finished(outcome: .failed, age: 10), task: nil, now: referenceDate))
        #expect(route.targetThreadID == nil && route.newRunFollowsThreadID == "old")
    }

    @Test func backendMismatchOrActiveThreadStartsFresh() {
        let job = finished(outcome: .done, age: 10)
        #expect(JobRouting.route(.init(job: job, task: nil, backendStillMatches: false, now: referenceDate)).newRunFollowsThreadID == "old")
        #expect(JobRouting.route(.init(job: job, task: nil, threadIsActive: true, now: referenceDate)).newRunFollowsThreadID == "old")
    }

    @Test func missingFinishDateCountsAsDistantPast() {
        var job = finished(outcome: .done, age: 0)
        job.finishedAt = nil
        #expect(JobRouting.route(.init(job: job, task: nil, now: referenceDate)).newRunFollowsThreadID == "old")
    }

    @Test func noThreadIsBrandNew() {
        #expect(JobRouting.route(.init(job: sampleJob(), task: nil, now: referenceDate)) == HelpiiJobMessageRoute(targetThreadID: nil))
    }

    @Test func skipFlagIgnoresRunningTask() {
        let task = JobTaskSnapshot(threadID: "live", lifecycle: .running)
        let route = JobRouting.route(.init(job: finished(outcome: .done, age: 10), task: task, skipsRunningTaskCheck: true, now: referenceDate))
        #expect(route.targetThreadID == "old" && route.resumesFinishedRun)
    }
}

@Suite("Job prompts")
struct JobPromptTests {
    @Test func transcriptShapeAndPlaceholders() {
        let lines = JobPrompts.transcript(turns: [
            JobTranscriptTurn(userMessages: ["Hi"], assistantMessages: ["Hello"]),
            JobTranscriptTurn(userMessages: [" "], assistantMessages: ["Only reply"]),
            JobTranscriptTurn(userMessages: ["Only ask"], assistantMessages: []),
            JobTranscriptTurn(userMessages: [], assistantMessages: []),
        ])
        #expect(lines == ["They asked: Hi\nYou replied:\nHello", "They asked: (nothing new)\nYou replied:\nOnly reply", "They asked: Only ask\nYou replied:\n(no reply)"])
    }

    @Test func runsTranscriptCapsEntriesAndHasPlaceholder() {
        var job = sampleJob()
        job.runs = []
        #expect(JobPrompts.runsTranscript(job: job) == "(nothing recorded)")
        job.runs = [HelpiiJob.Run(startedAt: referenceDate, ask: String(repeating: "a", count: 500), outcome: .done, summary: "ok")]
        let text = JobPrompts.runsTranscript(job: job)
        #expect(text.count == 401 && text.hasSuffix("…"))
    }

    @Test func freshPromptOrderMatchesContract() {
        var job = sampleJob()
        job.outcome = .stopped
        job.runs?[0].outcome = .stopped
        let text = JobPrompts.freshThreadPrompt(job: job, turns: [JobTranscriptTurn(userMessages: ["A"], assistantMessages: ["B"])], hasPreviousNote: true, userText: "NEW MESSAGE")
        let order = ["<earlier_conversation>", "They asked: A", "</earlier_conversation>", ".helpii/previous-note.md", "Only open an earlier file if this message calls for it.", "halted the last run", "Keep what's already done; change what the user is asking for now.", "Reply in whatever language this newest message uses.", "NEW MESSAGE"]
        var position = text.startIndex
        for piece in order {
            let found = text.range(of: piece, range: position..<text.endIndex)
            #expect(found != nil, "out of order: \(piece)")
            if let found { position = found.upperBound }
        }
    }

    @Test func freshPromptWithoutNoteOrTurnsFallsBackToRunsAndLastReply() {
        var job = sampleJob()
        job.outcome = .failed
        job.runs?[0].outcome = .failed
        job.replyText = "Earlier full reply"
        let text = JobPrompts.freshThreadPrompt(job: job, turns: [], hasPreviousNote: false, userText: "x")
        #expect(!text.contains("previous-note"))
        #expect(text.contains("Your last reply, in full:\nEarlier full reply"))
        #expect(text.contains("It ended: failed"))
        #expect(text.contains("failed partway"))
    }

    @Test func sameThreadPrefixCarriesLanguageRule() {
        let text = JobPrompts.sameThreadFollowUp("Bonjour")
        #expect(text.contains("Reply in whatever language this newest message uses."))
        #expect(text.hasSuffix("Bonjour"))
    }

    @Test func standingParagraphNamesFoldersAndTools() {
        for piece in ["output/", "tmp/", "find_jobs", "read_job", "../WORK.md"] {
            #expect(JobPrompts.standingParagraph.contains(piece))
        }
    }

    @Test func showMeHasContractLabels() {
        var job = sampleJob()
        job.summary = "One line"
        job.replyText = "Reply"
        job.artifactEntries = ["/a", "/b"]
        let text = JobPrompts.showMeMessage(job: job, note: "Page")
        for piece in ["[Job result]", "Asked: Do the thing", "Its answer in one line: One line", "Its reply:\nReply", "Its note (the page the user sees):\nPage", "Files it made (open one with open_artifact if they ask): /a, /b"] {
            #expect(text.contains(piece))
        }
        #expect(text.hasPrefix("[Job result] The user hit Show me on the job \"\(job.title)\". Lay out what it found: lead with the answer in your first line, then draw it at the size it warrants"))
        #expect(text.contains("never add facts. Keep it to a few beats, and finish by asking what they'd like to do with it.\nAsked: Do the thing\nIts answer in one line: One line\nIts reply:\nReply\n"))
        job.replyText = String(repeating: "r", count: 1300)
        job.artifactEntries = (1...8).map { "/f\($0)" }
        let capped = JobPrompts.showMeMessage(job: job, note: String(repeating: "n", count: 4100))
        #expect(capped.contains("Its reply:\n" + String(repeating: "r", count: 1200) + "\n"))
        #expect(capped.contains("\n" + String(repeating: "n", count: 4000) + "\nFiles it made"))
        #expect(capped.hasSuffix("/f1, /f2, /f3, /f4, /f5, /f6"))
    }
}
