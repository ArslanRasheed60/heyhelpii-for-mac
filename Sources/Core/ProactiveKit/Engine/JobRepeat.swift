import Foundation

/// Setting a schedule does not run the job now.
public struct JobRepeatRequest: Equatable, Sendable {
    public enum Action: String, Sendable, CaseIterable { case set, pause, resume, stop }

    public var action: Action
    public var everyMinutes: Int?
    public var minuteOfDay: Int?
    /// Calendar weekdays, 1 Sunday to 7 Saturday. Empty means every day; nil means not given.
    public var weekdays: [Int]?
    public var name: String?
    public var task: String?
    public var ranNow: Bool

    public static let weekdayNames = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    public static let defaultMinuteOfDay = 9 * 60

    public static func parse(_ input: [String: Any]) -> Result<JobRepeatRequest, JobRepeatError> {
        let actionText = (input["action"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "set"
        guard let action = Action(rawValue: actionText.isEmpty ? "set" : actionText) else { return .failure(.badAction) }
        var request = JobRepeatRequest(action: action, ranNow: input["ran_now"] as? Bool ?? false)
        request.name = (input["name"] as? String).flatMap(nonEmpty)
        request.task = (input["task"] as? String).flatMap(nonEmpty)
        guard action == .set else { return .success(request) }
        if let raw = input["every_minutes"] {
            guard let minutes = (raw as? NSNumber)?.doubleValue ?? (raw as? String).flatMap(Double.init), minutes.isFinite, minutes > 0 else {
                return .failure(.badMinutes)
            }
            request.everyMinutes = Int(minutes.rounded())
        }
        if let raw = input["at"] {
            guard let text = raw as? String, let minute = minuteOfDay(text) else { return .failure(.badTime) }
            request.minuteOfDay = minute
        }
        if let raw = input["days"] {
            guard let names = raw as? [Any] else { return .failure(.badDays) }
            var days: [Int] = []
            for name in names {
                guard let text = (name as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                    let index = weekdayNames.firstIndex(of: text) ?? weekdayNames.firstIndex(where: { $0.hasPrefix(text) && text.count >= 3 })
                else { return .failure(.badDays) }
                if !days.contains(index + 1) { days.append(index + 1) }
            }
            request.weekdays = days.sorted()
        }
        return .success(request)
    }

    static func nonEmpty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// "09:00", 24-hour.
    static func minuteOfDay(_ text: String) -> Int? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]), (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    /// Interval, time of day and days for the routine, from what was given and what the routine already has.
    func schedule(keeping existing: HelpiiRoutine?) -> (intervalMinutes: Int, minuteOfDay: Int?, weekday: Int?, weekdays: [Int]?)? {
        if let weekdays {
            let minute = minuteOfDay ?? existing?.scheduledMinuteOfDay ?? Self.defaultMinuteOfDay
            if weekdays.count == 1 { return (ProactiveConstants.weeklyIntervalMinutes, minute, weekdays[0], nil) }
            if weekdays.isEmpty || weekdays.count == 7 { return (ProactiveConstants.dailyIntervalMinutes, minute, nil, nil) }
            return (ProactiveConstants.dailyIntervalMinutes, minute, nil, weekdays)
        }
        if let everyMinutes {
            let minutes = SuggestionPolicy.clampedRoutineMinutes(everyMinutes)
            let timed = minutes == ProactiveConstants.dailyIntervalMinutes || minutes == ProactiveConstants.weeklyIntervalMinutes
            return (minutes, timed ? minuteOfDay : nil, nil, nil)
        }
        if let existing, let minuteOfDay {
            return (existing.intervalMinutes, minuteOfDay, existing.scheduledWeekday, existing.scheduledWeekdays)
        }
        return nil
    }
}

public enum JobRepeatError: Error, Equatable, Sendable {
    case badAction, badMinutes, badTime, badDays, noCadence, noTask, notAJob

    public var message: String {
        switch self {
        case .badAction: "action has to be one of: set, pause, resume, stop."
        case .badMinutes: "every_minutes takes a number of minutes greater than zero."
        case .badTime: "at takes a time of day such as \"09:00\"."
        case .badDays: "days takes names of weekdays such as \"monday\"."
        case .noCadence: "Give a cadence: every_minutes, or days (at sets the time of day)."
        case .noTask: "Put what each run should do in task."
        case .notAJob: "Scheduling isn't available for this conversation. Let the user know they can hold control + option and ask HeyHelpii to set up the repeat."
        }
    }
}

/// What the tool did.
public struct JobRepeatOutcome: Equatable, Sendable {
    public var status: String
    public var message: String
    public var nextRun: Date?
    public var routineID: String?
}

public extension HelpiiRoutinesController {
    /// The one routine that repeats this job.
    func jobRepeat(jobID: String) -> HelpiiRoutine? { routines.first { $0.jobID == jobID } }

    func applyJobRepeat(_ request: JobRepeatRequest, jobID: String?, nextRunText: (Date) -> String) -> Result<JobRepeatOutcome, JobRepeatError> {
        guard let jobID else { return .failure(.notAJob) }
        let existing = jobRepeat(jobID: jobID)
        func label(_ routine: HelpiiRoutine) -> String { RoutineCadence.label(for: routine, calendar: Calendar.current) }
        switch request.action {
        case .set:
            guard let schedule = request.schedule(keeping: existing) else { return .failure(.noCadence) }
            let routine: HelpiiRoutine
            if let existing {
                updateSchedule(
                    id: existing.id, intervalSeconds: Double(schedule.intervalMinutes) * 60, scheduledMinuteOfDay: schedule.minuteOfDay,
                    scheduledWeekday: schedule.weekday, scheduledWeekdays: schedule.weekdays)
                if let task = request.task { updateTask(id: existing.id, taskPrompt: task) }
                if let name = request.name { rename(id: existing.id, title: name) }
                if existing.isPaused { setPaused(id: existing.id, false) }
                guard let updated = self.routine(id: existing.id) else { return .failure(.noCadence) }
                routine = updated
            } else {
                guard let task = request.task else { return .failure(.noTask) }
                routine = create(
                    title: request.name ?? String(task.prefix(60)), taskPrompt: task, intervalSeconds: Double(schedule.intervalMinutes) * 60, jobID: jobID,
                    scheduledMinuteOfDay: schedule.minuteOfDay, scheduledWeekday: schedule.weekday, scheduledWeekdays: schedule.weekdays)
            }
            let message = "This job now repeats \(label(routine).lowercasedFirst); next run \(nextRunText(routine.nextRunAt)). Let them know briefly."
            return .success(JobRepeatOutcome(status: "set", message: message, nextRun: routine.nextRunAt, routineID: routine.id))
        case .pause, .resume, .stop:
            guard let existing else {
                return .success(JobRepeatOutcome(status: "none", message: "There was nothing to \(request.action.rawValue): this job has no repeat."))
            }
            switch request.action {
            case .pause:
                setPaused(id: existing.id, true)
                return .success(JobRepeatOutcome(status: "paused", message: "The repeat on this job (\(label(existing))) stays paused until they resume it.", routineID: existing.id))
            case .resume:
                setPaused(id: existing.id, false)
                let resumed = routine(id: existing.id) ?? existing
                let message = "This job now repeats \(label(resumed).lowercasedFirst); next run \(nextRunText(resumed.nextRunAt)). Let them know briefly."
                return .success(JobRepeatOutcome(status: "set", message: message, nextRun: resumed.nextRunAt, routineID: existing.id))
            default:
                delete(id: existing.id)
                return .success(JobRepeatOutcome(status: "stopped", message: "This job no longer repeats (\(label(existing))). Let them know briefly."))
            }
        }
    }
}

extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

/// The voice's `routines` tool sets the same schedules a job can set on itself: an interval, a time of day, weekdays.
/// The schedule rule is `JobRepeatRequest.schedule(keeping:)`, and a time in another time zone is moved to this Mac's,
/// shifting the days when it crosses midnight.
public enum RoutineVoiceSchedule {
    /// The schedule from `every_minutes`, `at` and `days`, or the reason it can't be read; nil when none of them was given.
    public static func parse(_ input: [String: Any], timeZone: TimeZone?, local: TimeZone = .current, now: Date = Date()) -> Result<
        (intervalMinutes: Int?, minuteOfDay: Int?, weekdays: [Int]?), JobRepeatError
    > {
        var fields: [String: Any] = ["action": "set"]
        for key in ["every_minutes", "at", "days"] { if let value = input[key] { fields[key] = value } }
        guard fields.count > 1 else { return .success((nil, nil, nil)) }
        switch JobRepeatRequest.parse(fields) {
        case .failure(let error): return .failure(error)
        case .success(var request):
            if let zone = timeZone, let minute = request.minuteOfDay {
                let (moved, dayShift) = shift(minuteOfDay: minute, from: zone, to: local, at: now)
                request.minuteOfDay = moved
                if dayShift != 0, let days = request.weekdays {
                    request.weekdays = days.map { (($0 - 1 + dayShift) % 7 + 7) % 7 + 1 }.sorted()
                }
            }
            return .success((request.everyMinutes, request.minuteOfDay, request.weekdays))
        }
    }

    /// A clock time in one zone as this Mac's clock time, with -1, 0 or 1 day.
    public static func shift(minuteOfDay: Int, from zone: TimeZone, to local: TimeZone, at date: Date) -> (minuteOfDay: Int, dayShift: Int) {
        let difference = (local.secondsFromGMT(for: date) - zone.secondsFromGMT(for: date)) / 60
        let total = minuteOfDay + difference
        let day = total < 0 ? -1 : (total >= 1440 ? 1 : 0)
        return (((total % 1440) + 1440) % 1440, day)
    }

    /// The routine's interval, time and days from the parsed fields and what it already has.
    public static func schedule(
        intervalMinutes: Int?, minuteOfDay: Int?, weekdays: [Int]?, keeping existing: HelpiiRoutine?
    ) -> (intervalMinutes: Int, minuteOfDay: Int?, weekday: Int?, weekdays: [Int]?)? {
        var request = JobRepeatRequest(action: .set, ranNow: false)
        request.everyMinutes = intervalMinutes
        request.minuteOfDay = minuteOfDay
        request.weekdays = weekdays
        // `at` alone is a daily routine at that time.
        if intervalMinutes == nil, weekdays == nil, minuteOfDay != nil, existing == nil { request.weekdays = [] }
        return request.schedule(keeping: existing)
    }
}
