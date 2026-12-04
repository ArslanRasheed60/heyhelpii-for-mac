import Foundation
import Testing
@testable import ProactiveKit

/// Nothing runs now.
@MainActor @Suite struct JobRepeatTests {
    let clock = TestClock(at(2026, 3, 7, 9))
    let store = InMemoryProactiveStore()

    func make() -> HelpiiRoutinesController {
        let controller = HelpiiRoutinesController(
            store: store, clock: clock, calendar: utc, appState: FakeAppState(), jobs: FakeJobs(), network: FakeNetwork(), display: FakeDisplay(),
            keepAwake: FakeKeepAwake(), events: RecordingEvents())
        controller.load()
        return controller
    }

    func request(_ input: [String: Any]) -> JobRepeatRequest {
        guard case .success(let parsed) = JobRepeatRequest.parse(input) else { fatalError("bad request \(input)") }
        return parsed
    }

    @Test func fieldsAreCheckedWithClearErrorLines() {
        func error(_ input: [String: Any]) -> String? {
            if case .failure(let error) = JobRepeatRequest.parse(input) { return error.message }
            return nil
        }
        #expect(error(["action": "explode"]) == "action has to be one of: set, pause, resume, stop.")
        #expect(error(["every_minutes": -5]) == "every_minutes takes a number of minutes greater than zero.")
        #expect(error(["at": "9am"]) == "at takes a time of day such as \"09:00\".")
        #expect(error(["days": ["funday"]]) == "days takes names of weekdays such as \"monday\".")
        #expect(request(["days": ["Monday", "friday"], "at": "08:30", "task": "x"]).weekdays == [2, 6])
        #expect(request([:]).action == .set)
    }

    @Test func aJobSetsItsOneScheduleWithoutRunningNow() {
        let controller = make()
        let outcome = try? controller.applyJobRepeat(request(["every_minutes": 1440, "at": "09:00", "task": "Check my inbox"]), jobID: "j1") { _ in "tomorrow" }.get()
        #expect(outcome?.status == "set")
        #expect(outcome?.message.hasPrefix("This job now repeats every day at ") == true)  // the time follows the Mac's locale
        #expect(outcome?.message.hasSuffix("; next run tomorrow. Let them know briefly.") == true)
        #expect(controller.routines.count == 1)
        #expect(controller.jobRepeat(jobID: "j1")?.scheduledMinuteOfDay == 9 * 60)
        #expect(controller.jobRepeat(jobID: "j1")?.runCount == 0)
        // A second set changes that one schedule; it never makes another.
        _ = controller.applyJobRepeat(request(["days": ["monday"], "at": "10:00"]), jobID: "j1") { _ in "Monday" }
        #expect(controller.routines.count == 1)
        #expect(controller.jobRepeat(jobID: "j1")?.scheduledWeekday == 2)
        #expect(controller.jobRepeat(jobID: "j1")?.taskPrompt == "Check my inbox")
    }

    @Test func pauseResumeAndStopAffectOnlyThisJob() {
        let controller = make()
        func apply(_ input: [String: Any], _ job: String? = "j1") -> Result<JobRepeatOutcome, JobRepeatError> {
            controller.applyJobRepeat(request(input), jobID: job) { _ in "soon" }
        }
        #expect((try? apply(["action": "pause"]).get())?.message == "There was nothing to pause: this job has no repeat.")
        _ = apply(["every_minutes": 120, "task": "x"])
        #expect((try? apply(["action": "pause"]).get())?.message == "The repeat on this job (Every 2 hours) stays paused until they resume it.")
        #expect(controller.jobRepeat(jobID: "j1")?.isPaused == true)
        #expect((try? apply(["action": "resume"]).get())?.status == "set")
        #expect(controller.jobRepeat(jobID: "j1")?.isPaused == false)
        #expect((try? apply(["action": "stop"]).get())?.status == "stopped")
        #expect(controller.routines.isEmpty)
        if case .failure(let error) = apply(["every_minutes": 60], nil) { #expect(error == .notAJob) } else { Issue.record("a Helpii can't schedule here") }
        if case .failure(let error) = apply(["every_minutes": 60]) { #expect(error == .noTask) } else { Issue.record("a new repeat needs a task") }
        if case .failure(let error) = apply(["task": "x"]) { #expect(error == .noCadence) } else { Issue.record("a new repeat needs a cadence") }
    }
}

@MainActor @Suite struct RoutineVoiceScheduleTests {
    let clock = TestClock(at(2026, 3, 7, 9))
    let store = InMemoryProactiveStore()

    func make() -> HelpiiRoutinesController {
        let controller = HelpiiRoutinesController(
            store: store, clock: clock, calendar: utc, appState: FakeAppState(), jobs: FakeJobs(), network: FakeNetwork(), display: FakeDisplay(),
            keepAwake: FakeKeepAwake(), events: RecordingEvents())
        controller.load()
        return controller
    }

    func fields(_ input: [String: Any], zone: TimeZone? = nil) -> (intervalMinutes: Int?, minuteOfDay: Int?, weekdays: [Int]?) {
        guard case .success(let parsed) = RoutineVoiceSchedule.parse(input, timeZone: zone, local: utc.timeZone) else { fatalError("bad \(input)") }
        return parsed
    }

    @Test func weekdaysAtNineBecomeAWeekdaySchedule() {
        let controller = make()
        let parsed = fields(["days": ["mon", "tue", "wed", "thu", "fri"], "at": "09:00"])
        let request = CodexAgentRoutineRequest(action: .create, title: "Inbox", task: "Sum up my inbox", everyMinutes: 1440, newTitle: "")
        let routine = try! #require(controller.apply(request, schedule: parsed))
        #expect(routine.scheduledMinuteOfDay == 540 && routine.scheduledWeekdays == [2, 3, 4, 5, 6] && routine.intervalMinutes == 1440)
        // One day is weekly; a time alone is daily.
        let weekly = try! #require(controller.apply(
            CodexAgentRoutineRequest(action: .create, title: "Review", task: "Review the week", everyMinutes: 1440, newTitle: ""),
            schedule: fields(["days": ["fri"], "at": "16:30"])))
        #expect(weekly.scheduledWeekday == 6 && weekly.scheduledMinuteOfDay == 990 && weekly.intervalMinutes == 10080)
        let daily = try! #require(controller.apply(
            CodexAgentRoutineRequest(action: .create, title: "Water", task: "Remind me to drink water", everyMinutes: 1440, newTitle: ""),
            schedule: fields(["at": "08:15"])))
        #expect(daily.scheduledMinuteOfDay == 495 && daily.intervalMinutes == 1440)
        // Changing only the time keeps the days.
        let moved = try! #require(controller.apply(
            CodexAgentRoutineRequest(action: .update, title: "Inbox", task: "", everyMinutes: 1440, newTitle: ""), schedule: fields(["at": "10:00"])))
        #expect(moved.scheduledMinuteOfDay == 600 && moved.scheduledWeekdays == [2, 3, 4, 5, 6])
    }

    @Test func aTimeInAnotherZoneMovesToThisMacs() {
        let karachi = TimeZone(identifier: "Asia/Karachi")!  // UTC+5
        // 03:00 in Karachi on Monday is 22:00 on Sunday here.
        let parsed = fields(["days": ["mon"], "at": "03:00"], zone: karachi)
        #expect(parsed.minuteOfDay == 22 * 60 && parsed.weekdays == [1])
        #expect(RoutineVoiceSchedule.shift(minuteOfDay: 600, from: utc.timeZone, to: karachi, at: Date()) == (900, 0))
        if case .failure(let error) = RoutineVoiceSchedule.parse(["at": "9am"], timeZone: nil) { #expect(error == .badTime) } else { Issue.record("9am was read") }
    }
}
