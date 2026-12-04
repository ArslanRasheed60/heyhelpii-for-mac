import Foundation
import Testing
@testable import JobsKit

@Suite("User steps")
struct UserStepTests {
    @Test func jsonFieldsAreCappedAndKeyed() {
        let raw = "{\"step\":\"\(String(repeating: "s", count: 200))\",\"page\":\"\(String(repeating: "p", count: 700))\",\"done_when_url_contains\":\"\(String(repeating: "d", count: 300))\"}"
        let step = UserSteps.parse(raw, now: referenceDate)
        #expect(step?.step.count == 160)
        #expect(step?.page?.count == 600)
        #expect(step?.doneWhenURLContains?.count == 200)
        #expect(step?.askedAt == referenceDate)
    }

    @Test func unparseableTextIsTheStepAlone() {
        let step = UserSteps.parse("  Sign in to the portal ", now: referenceDate)
        #expect(step == HelpiiJobUserStep(step: "Sign in to the portal", askedAt: referenceDate))
        #expect(UserSteps.parse(String(repeating: "x", count: 200), now: referenceDate)?.step.count == 160)
    }

    @Test func emptyOrStepLessPayloadIsNil() {
        #expect(UserSteps.parse(nil, now: referenceDate) == nil)
        #expect(UserSteps.parse("   ", now: referenceDate) == nil)
        #expect(UserSteps.parse(#"{"page":"https://a"}"#, now: referenceDate) == nil)
    }

    @Test func visibleAskAndNotes() {
        #expect(UserSteps.visibleAsk(step: "Log in") == "Done: Log in")
        #expect(UserSteps.modelNote(step: "Log in", continuation: .button).contains("I'm done"))
        let browser = UserSteps.modelNote(step: "Log in", continuation: .browser(url: "https://a/x"))
        #expect(browser.contains("https://a/x") && browser.contains("Log in"))
    }
}

@Suite("Step watcher")
struct StepWatcherTests {
    func waitingJob(id: String = "j", needle: String? = "Dashboard", askedAt: Date = referenceDate) -> HelpiiJob {
        var job = sampleJob(id: id)
        job.outcome = .done
        job.waitingStep = HelpiiJobUserStep(step: "Log in", doneWhenURLContains: needle, askedAt: askedAt)
        return job
    }

    @Test func contractConstants() {
        #expect(StepWatcherState.tickInterval == 2.5)
        #expect(StepWatcherState.tickTolerance == 0.5)
        #expect(StepWatcherState.maximumStepAge == 21_600)
    }

    @Test func firesOnlyAfterSeenNotDoneAndOnlyOnce() {
        var state = StepWatcherState()
        let jobs = [waitingJob()]
        #expect(state.tick(jobs: jobs, url: "https://a.com/login", now: referenceDate).isEmpty)
        #expect(state.jobIDsSeenNotDone == ["j"])
        let fires = state.tick(jobs: jobs, url: "https://A.com/DASHBOARD", now: referenceDate)
        #expect(fires == [StepWatcherFire(jobID: "j", url: "https://A.com/DASHBOARD")])
        #expect(state.jobIDsContinued == ["j"])
        #expect(state.tick(jobs: jobs, url: "https://a.com/x", now: referenceDate).isEmpty)
        #expect(state.tick(jobs: jobs, url: "https://a.com/dashboard", now: referenceDate).isEmpty)
    }

    @Test func userAlreadyOnTargetPageDoesNotContinue() {
        var state = StepWatcherState()
        let jobs = [waitingJob()]
        for _ in 0..<3 {
            #expect(state.tick(jobs: jobs, url: "https://a.com/dashboard", now: referenceDate).isEmpty)
        }
        #expect(state.jobIDsSeenNotDone.isEmpty)
    }

    @Test func noBrowserChangesNothing() {
        var state = StepWatcherState()
        #expect(state.tick(jobs: [waitingJob()], url: nil, now: referenceDate).isEmpty)
        #expect(state.jobIDsSeenNotDone.isEmpty)
    }

    @Test func watchablePredicate() {
        let state = StepWatcherState()
        #expect(state.isWatchable(waitingJob(), now: referenceDate))
        #expect(!state.isWatchable(waitingJob(needle: nil), now: referenceDate))
        #expect(!state.isWatchable(sampleJob(), now: referenceDate))
        var dismissed = waitingJob()
        dismissed.isDismissed = true
        #expect(!state.isWatchable(dismissed, now: referenceDate))
    }

    @Test func stepAgeBoundaryIsSixHours() {
        let state = StepWatcherState()
        #expect(state.isWatchable(waitingJob(askedAt: referenceDate.addingTimeInterval(-21_599)), now: referenceDate))
        #expect(!state.isWatchable(waitingJob(askedAt: referenceDate.addingTimeInterval(-21_600)), now: referenceDate))
    }

    @Test func forgetAllowsANewStepToBeWatched() {
        var state = StepWatcherState()
        let jobs = [waitingJob()]
        _ = state.tick(jobs: jobs, url: "https://x", now: referenceDate)
        _ = state.tick(jobs: jobs, url: "https://x/dashboard", now: referenceDate)
        #expect(!state.isWatchable(jobs[0], now: referenceDate))
        state.forget(jobID: "j")
        #expect(state.isWatchable(jobs[0], now: referenceDate))
    }

    struct FixedBrowser: FrontmostBrowserReading {
        let url: String?
        func frontmostBrowserURL() -> String? { url }
    }

    @MainActor
    @Test func timerRunsOnlyWhileWatchableJobsExist() {
        let watcher = JobStepWatcher(browser: FixedBrowser(url: nil), now: { referenceDate })
        watcher.refresh(jobs: [])
        #expect(!watcher.isTimerRunning)
        watcher.refresh(jobs: [waitingJob()])
        #expect(watcher.isTimerRunning)
        watcher.refresh(jobs: [])
        #expect(!watcher.isTimerRunning)
    }

    @MainActor
    @Test func tickFiresCallbackOnceAndStopsTimer() {
        final class Box: @unchecked Sendable { var url: String? = "https://a/login" }
        struct BoxBrowser: FrontmostBrowserReading {
            let box: Box
            func frontmostBrowserURL() -> String? { box.url }
        }
        let box = Box()
        let watcher = JobStepWatcher(browser: BoxBrowser(box: box), now: { referenceDate })
        var fired: [(String, String)] = []
        watcher.onStepDone = { fired.append(($0, $1)) }
        watcher.refresh(jobs: [waitingJob()])
        watcher.tick()
        box.url = "https://a/dashboard"
        watcher.tick()
        #expect(fired.count == 1 && fired[0].0 == "j" && fired[0].1 == "https://a/dashboard")
        #expect(!watcher.isTimerRunning)
    }
}
