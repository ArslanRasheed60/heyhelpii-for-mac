import EdgeDeckKit
import Foundation
import JobsKit
import AppCore
import Testing
@testable import WorkApp

@MainActor
@Suite(.serialized)
struct ExtraUsageTests {
    private func request(job: String) -> JobTurnRequest {
        JobTurnRequest(jobID: job, helpiiSlug: nil, threadKey: "thread-\(job)", turnID: "t", title: "Trip", prompt: "p", systemAdditions: [], workspace: URL(fileURLWithPath: "/tmp"), attachments: [])
    }

    private func running(_ h: WorkHarness, job: String) {
        h.work.jobs.tasks[job] = JobTaskSnapshot(jobIdentifier: job, threadID: "thread-\(job)", lifecycle: .running)
    }

    @Test func onByDefaultAJobKeepsGoingWithoutAsking() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        running(h, job: "j")
        #expect(await h.work.jobs.approveNextSegment(request(job: "j")))
        #expect(h.work.jobs.tasks["j"]?.requiresExtraEffortApproval == false)
    }

    @Test func offAJobWaitsAndApproveOnceLetsItGoOn() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.defaults.set(false, forKey: SharedPreferenceKey.autoApproveExtraUsage)
        running(h, job: "j")
        var asked: [String] = []
        h.work.jobs.onExtraUsageAsked = { asked.append($0.title) }
        let wait = Task { await h.work.jobs.approveNextSegment(request(job: "j")) }
        while h.work.jobs.tasks["j"]?.requiresExtraEffortApproval != true { await Task.yield() }
        #expect(asked == ["Trip"])
        #expect(JobRail.phase(job: HelpiiJob(id: "j", title: "Trip", prompt: "p", threadID: "thread-j", folderPath: "/f", createdAt: Date(timeIntervalSinceReferenceDate: 0)), task: h.work.jobs.tasks["j"]) == .needsYou)
        h.work.shelf.answerExtraUsage(railKey: "job:j", title: "Approve once")
        #expect(await wait.value)
        #expect(h.work.jobs.tasks["j"]?.requiresExtraEffortApproval == false)
        #expect(h.defaults.bool(forKey: SharedPreferenceKey.autoApproveExtraUsage) == false)
    }

    @Test func alwaysApproveTurnsTheSettingOn() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.defaults.set(false, forKey: SharedPreferenceKey.autoApproveExtraUsage)
        running(h, job: "j")
        let wait = Task { await h.work.jobs.approveNextSegment(request(job: "j")) }
        while h.work.jobs.tasks["j"]?.requiresExtraEffortApproval != true { await Task.yield() }
        h.work.shelf.answerExtraUsage(railKey: "job:j", title: "Always approve")
        #expect(await wait.value)
        #expect(h.defaults.bool(forKey: SharedPreferenceKey.autoApproveExtraUsage))
    }

    @Test func aStopOrANoEndsTheTurn() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.defaults.set(false, forKey: SharedPreferenceKey.autoApproveExtraUsage)
        running(h, job: "a")
        running(h, job: "b")
        let stopped = Task { await h.work.jobs.approveNextSegment(request(job: "a")) }
        let declined = Task { await h.work.jobs.approveNextSegment(request(job: "b")) }
        while h.work.jobs.extraUsageWaitingCount < 2 { await Task.yield() }
        // Two wait: the voice needs a job id to pick one.
        #expect(h.work.jobs.extraUsageThread(jobID: nil, helpiiSlug: nil) == nil)
        #expect(h.work.jobs.extraUsageThread(jobID: "b", helpiiSlug: nil) == "thread-b")
        stopped.cancel()
        #expect(await stopped.value == false)
        #expect(h.work.jobs.answerExtraUsage(threadKey: "thread-b", approve: false))
        #expect(await declined.value == false)
        #expect(h.work.jobs.extraUsageWaitingCount == 0)
    }

    @Test func thePausedJobsCardAsksWithThePair() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let job = HelpiiJob(id: "j", title: "Trip", prompt: "p", threadID: "thread-j", folderPath: "/f", createdAt: Date(timeIntervalSinceReferenceDate: 0))
        var task = JobTaskSnapshot(jobIdentifier: "j", threadID: "thread-j", lifecycle: .running)
        task.requiresExtraEffortApproval = true
        let content = HelpiiArcCardContent(job: job, task: task)
        #expect(content.request == .extraUsage)
        #expect(content.request?.buttons.map(\.title) == ["Always approve", "Approve once"])
    }
}
