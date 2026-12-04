import Foundation
import Testing
@testable import JobsKit

@MainActor
@Suite("Job store to 3.4")
struct HelpiiJobStoreTests {
    @Test func createMakesFoldersAppendsAndSaves() throws {
        let fixture = StoreFixture()
        let job = fixture.store.createJob(prompt: "Plan a trip\nto Oslo")
        #expect(job.title == "Plan a trip")
        #expect(job.folderPath.hasPrefix("/support/projects/jobs/plan-a-trip-"))
        #expect(fixture.files.isDirectory(atPath: job.folderPath + "/tmp"))
        #expect(fixture.files.isDirectory(atPath: job.folderPath + "/output"))
        let data = try #require(fixture.documents.data(forKey: "helpii.jobs.v1"))
        #expect(try JobJSON.decoder().decode([HelpiiJob].self, from: data).map(\.id) == [job.id])
        fixture.work.flush()
        #expect(fixture.files.fileExists(atPath: "/support/projects/jobs/WORK.md"))
        #expect(fixture.files.fileExists(atPath: job.folderPath + "/state.md"))
    }

    @Test func folderCreationErrorDoesNotSurface() {
        let fixture = StoreFixture()
        fixture.files.failingDirectoryPaths = ["/support/projects/jobs/x-00000001/tmp"]
        let job = fixture.store.createJob(prompt: "x")
        #expect(fixture.store.jobs.map(\.id) == [job.id])
    }

    @Test func dormantJobIsSeenAndDismissed() {
        let fixture = StoreFixture()
        let job = fixture.store.createJob(prompt: "Routine", startsNow: false)
        #expect(job.isDismissed && job.outcome == .done)
        #expect(fixture.store.visibleJobs.isEmpty)
    }

    @Test func colorsUseVisibleJobsAndOtherHelpiis() {
        let fixture = StoreFixture()
        fixture.store.otherCloudColors = { ["red"] }
        let first = fixture.store.createJob(prompt: "a")
        #expect(first.cloudColorName == "blue") // index 0 of least used [blue, yellow, green]
        let second = fixture.store.createJob(prompt: "b")
        #expect(second.cloudColorName == "yellow")
    }

    @Test func retentionRunsOnCreate() {
        let fixture = StoreFixture()
        for index in 0..<80 {
            fixture.store.createJob(prompt: "dormant \(index)", startsNow: false)
            fixture.clock.advance(1)
        }
        let oldest = fixture.store.jobs[0].id
        fixture.store.createJob(prompt: "one more")
        #expect(fixture.store.jobs.count == 80)
        #expect(!fixture.store.jobs.contains { $0.id == oldest })
    }

    @Test func routineJobsAreKeptByRetention() {
        let fixture = StoreFixture()
        let keep = fixture.store.createJob(prompt: "routine", startsNow: false)
        fixture.store.setJobIDsWithRoutines([keep.id])
        for index in 0..<80 {
            fixture.clock.advance(1)
            fixture.store.createJob(prompt: "dormant \(index)", startsNow: false)
        }
        #expect(fixture.store.jobs.contains { $0.id == keep.id })
    }

    @Test func restartTurnsWorkingIntoStoppedWithoutSummary() {
        let fixture = StoreFixture()
        let job = fixture.store.createJob(prompt: "x")
        fixture.clock.advance(100)
        let clock = fixture.clock
        let reloaded = HelpiiJobStore(documents: fixture.documents, root: fixture.root, environment: environment(clock: clock))
        let restored = reloaded.book.job(id: job.id)
        #expect(restored?.outcome == .stopped)
        #expect(restored?.summary == nil)
        #expect(restored?.finishedAt == clock.now)
        #expect(JobRail.subtitle(job: restored!, phase: JobRail.phase(job: restored!, task: nil), task: nil) == "Stopped before it finished.")
    }

    @Test func aCutOffJobIsReportedOnlyAtTheFirstLaunchAfter() {
        let fixture = StoreFixture()
        let job = fixture.store.createJob(prompt: "x")
        let first = HelpiiJobStore(documents: fixture.documents, root: fixture.root, environment: environment(clock: fixture.clock))
        #expect(first.stoppedByRestartIDs == [job.id])
        let second = HelpiiJobStore(documents: fixture.documents, root: fixture.root, environment: environment(clock: fixture.clock))
        #expect(second.stoppedByRestartIDs.isEmpty)
        #expect(second.book.job(id: job.id)?.outcome == .stopped)
    }

    @Test func decodeFailureGivesEmptyListAndKeepsFileUntilNextSave() throws {
        let fixture = StoreFixture()
        try fixture.documents.set(Data("not json".utf8), forKey: "helpii.jobs.v1")
        let reloaded = HelpiiJobStore(documents: fixture.documents, root: fixture.root, environment: environment(clock: fixture.clock))
        #expect(reloaded.jobs.isEmpty)
        #expect(reloaded.didFailToDecodeSavedJobs)
        #expect(fixture.documents.data(forKey: "helpii.jobs.v1") == Data("not json".utf8))
        reloaded.createJob(prompt: "x")
        #expect(!reloaded.didFailToDecodeSavedJobs)
        #expect(fixture.documents.data(forKey: "helpii.jobs.v1") != Data("not json".utf8))
    }

    @Test func mutateSavesOnlyOnChange() {
        let fixture = StoreFixture()
        let job = fixture.store.createJob(prompt: "x")
        var saves = 0
        fixture.store.onSaved = { _ in saves += 1 }
        fixture.store.mutate(job.id) { $0.title = job.title }
        #expect(saves == 0)
        fixture.store.markSeen(job.id)
        #expect(saves == 1)
        fixture.store.markSeen(job.id)
        #expect(saves == 1)
    }

    @Test func finishTurnEndToEnd() throws {
        let fixture = StoreFixture()
        let job = fixture.store.createJob(prompt: "Write it")
        fixture.store.assignThread("t1", toJob: job.id)
        fixture.clock.advance(60)
        let step = HelpiiJobUserStep(step: "Log in", askedAt: fixture.clock.now)
        let task = JobTaskSnapshot(jobIdentifier: job.id, threadID: "t1", currentTurnID: "turn1", lifecycle: .completed, pendingUserStep: step, finalResponseMarkdown: "# Heading\nBody", finalSummary: "All done", userFacingArtifactPaths: [job.folderPath + "/output/a.pdf"], learnedHowTos: ["Topic: worked"], finalAnswer: HelpiiAnswer(line: "Line"))
        #expect(fixture.store.finishTurn(task: task, outcome: .done))
        let finished = try #require(fixture.store.book.job(id: job.id))
        #expect(finished.outcome == .done)
        #expect(finished.summary == "All done")
        #expect(finished.replyText == "# Heading\nBody")
        #expect(finished.artifactEntries == [job.folderPath + "/output/a.pdf"])
        #expect(finished.waitingStep == step)
        #expect(finished.answer?.line == "Line")
        #expect(fixture.store.learnedHowTos?.all.first?.jobID == job.id)
        fixture.work.flush()
        let report = try #require(fixture.files.readText(atPath: job.folderPath + "/report.md"))
        #expect(report.contains("· done\n\nAsked: Write it\n\n### Heading\nBody\n\nFiles:\n- output/a.pdf"))
    }

    @Test func pausedForExtraUsageIsNotAFailure() {
        let fixture = StoreFixture()
        let job = fixture.store.createJob(prompt: "x")
        let task = JobTaskSnapshot(jobIdentifier: job.id, lifecycle: .failed, requiresExtraEffortApproval: true, failureSummary: "Out")
        #expect(!fixture.store.finishTurn(task: task, outcome: .failed))
        #expect(fixture.store.book.job(id: job.id)?.outcome == .working)
    }

    @Test func noJobForTaskHasNoEffect() {
        let fixture = StoreFixture()
        #expect(!fixture.store.finishTurn(task: JobTaskSnapshot(threadID: "none", lifecycle: .completed), outcome: .done))
    }

    @Test func learnedOnlyWhenDone() {
        let fixture = StoreFixture()
        let job = fixture.store.createJob(prompt: "x")
        fixture.store.finishTurn(task: JobTaskSnapshot(jobIdentifier: job.id, lifecycle: .failed, learnedHowTos: ["x"]), outcome: .failed)
        #expect(fixture.store.learnedHowTos?.all.isEmpty == true)
    }

    @Test func newRunReopensJob() throws {
        let fixture = StoreFixture()
        let job = fixture.store.createJob(prompt: "x")
        fixture.store.finishTurn(task: JobTaskSnapshot(jobIdentifier: job.id, lifecycle: .completed), outcome: .done)
        fixture.store.dismiss(job.id)
        fixture.clock.advance(2 * 86_400)
        fixture.store.beginNewRun(jobID: job.id, thread: "t2", ask: "More")
        let reopened = try #require(fixture.store.book.job(id: job.id))
        #expect(reopened.outcome == .working && !reopened.isDismissed)
        #expect(reopened.runs?.count == 2)
        #expect(reopened.runs?.last?.ask == "More" && reopened.runs?.last?.threadID == "t2")
        #expect(reopened.threadID == "t2")
        #expect(reopened.followedUpOnLaterDay == true)
    }

    @Test func offerFindOrCreateAndStart() throws {
        let fixture = StoreFixture()
        let card = OfferedJobCard(id: UUID(), title: "Offer", agentPrompt: "Do the offer")
        let offered = fixture.store.offerJob(card: card)
        #expect(offered.isOffered && offered.isSeen && offered.outcome == .stopped && offered.runs == [])
        #expect(fixture.store.offerJob(card: card).id == offered.id)
        #expect(fixture.store.jobs.count == 1)
        #expect(JobRail.stateWords(job: offered, task: nil) == "offered, not started")
        fixture.store.startOfferedJob(id: offered.id)
        let started = try #require(fixture.store.book.job(id: offered.id))
        #expect(!started.isOffered && started.outcome == .working && started.runs?.count == 1)
    }

    @Test func relinkThroughStore() throws {
        let fixture = StoreFixture()
        let offered = fixture.store.offerJob(card: OfferedJobCard(id: UUID(), title: "Offer", agentPrompt: "P"))
        let replacement = UUID()
        fixture.store.relinkOfferedJobs(cards: [OfferedJobCard(id: replacement, title: "Offer", agentPrompt: "P")])
        #expect(fixture.store.book.job(id: offered.id)?.suggestionCardID == replacement)
    }

    @Test func resetClearsJobsAndKey() {
        let fixture = StoreFixture()
        fixture.store.createJob(prompt: "x")
        fixture.store.reset()
        #expect(fixture.store.jobs.isEmpty)
        #expect(fixture.documents.data(forKey: "helpii.jobs.v1") == nil)
    }

    @Test func saveErrorIsReported() {
        let fixture = StoreFixture()
        fixture.files.failingWritePaths = ["/support/JobState/helpii.jobs.v1.json"]
        var errors = 0
        fixture.store.onSaveError = { _ in errors += 1 }
        fixture.store.createJob(prompt: "x")
        #expect(errors == 1)
        #expect(fixture.store.jobs.count == 1)
    }
}

@Suite("Job extras")
struct JobExtrasTests {
    @Test func extrasStoreRoundTrip() throws {
        let store = JobExtrasStore(documents: JobDocumentStore(directory: "/d", files: InMemoryJobFileAccess()))
        var extras = JobLocalExtras()
        extras.agentID = UUID()
        try store.save(["a": extras])
        #expect(store.load()["a"] == extras)
    }
}
