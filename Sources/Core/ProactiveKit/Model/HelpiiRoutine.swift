import Foundation

public enum HelpiiRoutineRunTrigger: String, Codable, Sendable {
    case scheduled
    case manual
}

public struct HelpiiRoutine: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var helpiiSlug: String
    public var jobID: String?
    public var title: String
    public var taskPrompt: String
    public var intervalSeconds: Double
    public var createdAt: Date
    public var isPaused: Bool
    public var nextRunAt: Date
    public var runCount: Int
    public var lastRunStartedAt: Date?
    public var lastRunFinishedAt: Date?
    public var lastRunSummary: String?
    public var lastRunFailed: Bool
    public var pendingRetryAt: Date?
    public var lastRunTaskIdentifier: UUID?
    public var consecutiveFailedRunCount: Int?
    public var waitingForNetworkSince: Date?
    public var scheduledMinuteOfDay: Int?
    public var scheduledWeekday: Int?
    public var scheduledWeekdays: [Int]?

    public init(
        id: String = UUID().uuidString,
        helpiiSlug: String = "",
        jobID: String? = nil,
        title: String,
        taskPrompt: String,
        intervalSeconds: Double,
        createdAt: Date,
        isPaused: Bool = false,
        nextRunAt: Date,
        runCount: Int = 0,
        lastRunStartedAt: Date? = nil,
        lastRunFinishedAt: Date? = nil,
        lastRunSummary: String? = nil,
        lastRunFailed: Bool = false,
        pendingRetryAt: Date? = nil,
        lastRunTaskIdentifier: UUID? = nil,
        consecutiveFailedRunCount: Int? = nil,
        waitingForNetworkSince: Date? = nil,
        scheduledMinuteOfDay: Int? = nil,
        scheduledWeekday: Int? = nil,
        scheduledWeekdays: [Int]? = nil
    ) {
        self.id = id
        self.helpiiSlug = helpiiSlug
        self.jobID = jobID
        self.title = title
        self.taskPrompt = taskPrompt
        self.intervalSeconds = intervalSeconds
        self.createdAt = createdAt
        self.isPaused = isPaused
        self.nextRunAt = nextRunAt
        self.runCount = runCount
        self.lastRunStartedAt = lastRunStartedAt
        self.lastRunFinishedAt = lastRunFinishedAt
        self.lastRunSummary = lastRunSummary
        self.lastRunFailed = lastRunFailed
        self.pendingRetryAt = pendingRetryAt
        self.lastRunTaskIdentifier = lastRunTaskIdentifier
        self.consecutiveFailedRunCount = consecutiveFailedRunCount
        self.waitingForNetworkSince = waitingForNetworkSince
        self.scheduledMinuteOfDay = scheduledMinuteOfDay
        self.scheduledWeekday = scheduledWeekday
        self.scheduledWeekdays = scheduledWeekdays
    }

    public var intervalMinutes: Int { Int((intervalSeconds / 60).rounded()) }

    public func isDue(now: Date) -> Bool { !isPaused && nextRunAt <= now }

    /// A run started and has not finished.
    public var hasRunInProgress: Bool { lastRunStartedAt != nil && lastRunFinishedAt == nil }

    /// Needs a minute of day and an interval of exactly 1440 or 10080 minutes.
    public var isTimeOfDaySchedule: Bool {
        guard scheduledMinuteOfDay != nil else { return false }
        let minutes = intervalMinutes
        return minutes == ProactiveConstants.dailyIntervalMinutes || minutes == ProactiveConstants.weeklyIntervalMinutes
    }

    /// Interval 1440, non-empty `scheduledWeekdays` with count below 7.
    public var selectedWeekdays: [Int]? {
        guard intervalMinutes == ProactiveConstants.dailyIntervalMinutes,
              let days = scheduledWeekdays, !days.isEmpty, days.count < 7 else { return nil }
        return days
    }

    public func calendarOccurrence(after date: Date, calendar: Calendar) -> Date? {
        guard isTimeOfDaySchedule, let minuteOfDay = scheduledMinuteOfDay else { return nil }
        var parts = DateComponents()
        parts.hour = minuteOfDay / 60
        parts.minute = minuteOfDay % 60
        parts.second = 0
        if let days = selectedWeekdays {
            return days.compactMap { day -> Date? in
                var withDay = parts
                withDay.weekday = day
                return calendar.nextDate(after: date, matching: withDay, matchingPolicy: .nextTime)
            }.min()
        }
        if intervalMinutes == ProactiveConstants.weeklyIntervalMinutes {
            parts.weekday = scheduledWeekday ?? calendar.component(.weekday, from: date)
        }
        return calendar.nextDate(after: date, matching: parts, matchingPolicy: .nextTime)
    }

    /// Calendar occurrence if available, else `now + intervalSeconds`.
    public func nextRun(after date: Date, calendar: Calendar) -> Date {
        calendarOccurrence(after: date, calendar: calendar) ?? date.addingTimeInterval(intervalSeconds)
    }

    // MARK: Transitions

    /// A run starts.
    public mutating func applyStart(now: Date, taskIdentifier: UUID?, calendar: Calendar) {
        waitingForNetworkSince = nil
        runCount += 1
        lastRunStartedAt = now
        lastRunFinishedAt = nil
        lastRunSummary = nil
        lastRunFailed = false
        lastRunTaskIdentifier = taskIdentifier
        pendingRetryAt = nil
        nextRunAt = nextRun(after: now, calendar: calendar)
    }

    /// Returns true when this failure paused the routine.
    @discardableResult
    public mutating func applyRunEnd(
        now: Date,
        summary: String?,
        failed: Bool,
        retryEligible: Bool,
        countsTowardFailures: Bool,
        calendar: Calendar
    ) -> Bool {
        lastRunFinishedAt = now
        lastRunFailed = failed
        let trimmed = (summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        lastRunSummary = trimmed.isEmpty ? nil : String(trimmed.prefix(ProactiveConstants.routineSummaryLimit))
        pendingRetryAt = nil

        guard failed else {
            consecutiveFailedRunCount = 0
            return false
        }
        if retryEligible, !isPaused {
            if countsTowardFailures {
                let count = (consecutiveFailedRunCount ?? 0) + 1
                consecutiveFailedRunCount = count
                if count > ProactiveConstants.routinePauseAfterFailures {
                    isPaused = true
                    return true
                }
            }
            applyRetry(now: now)
        } else if !retryEligible {
            nextRunAt = max(nextRunAt, nextRun(after: now, calendar: calendar))
        }
        return false
    }

    public mutating func applyRetry(now: Date) {
        let retry = now.addingTimeInterval(ProactiveConstants.routineRetryDelay)
        nextRunAt = retry
        pendingRetryAt = retry
    }

    /// Sets `waitingForNetworkSince` once.
    public mutating func applyWaitingForNetwork(now: Date) {
        if waitingForNetworkSince == nil { waitingForNetworkSince = now }
    }

    /// Runs at `resume`, moving a pending retry with it.
    public mutating func applyOverdueSettle(resume: Date) {
        nextRunAt = resume
        if pendingRetryAt != nil { pendingRetryAt = resume }
    }

    /// Pause or resume. Resuming clears the failure count and runs in 60 s.
    public mutating func applyPaused(_ paused: Bool, now: Date) {
        isPaused = paused
        pendingRetryAt = nil
        if !paused {
            consecutiveFailedRunCount = 0
            nextRunAt = now.addingTimeInterval(ProactiveConstants.routineMinimumNextAfterChange)
        }
    }

    /// After a schedule change: occurrence else `max(lastRunStartedAt + interval, now + 60)`.
    public mutating func applyScheduleChange(now: Date, calendar: Calendar) {
        let soonest = now.addingTimeInterval(ProactiveConstants.routineMinimumNextAfterChange)
        if let occurrence = calendarOccurrence(after: soonest, calendar: calendar) {
            nextRunAt = occurrence
        } else {
            let base = lastRunStartedAt ?? now
            nextRunAt = max(base.addingTimeInterval(intervalSeconds), soonest)
        }
        pendingRetryAt = nil
    }

    public static func approvedCardRoutine(
        title: String,
        taskPrompt: String,
        everyMinutes: Int,
        jobID: String?,
        taskIdentifier: UUID?,
        now: Date,
        id: String = UUID().uuidString
    ) -> HelpiiRoutine {
        let interval = Double(SuggestionPolicy.clampedRoutineMinutes(everyMinutes)) * 60
        return HelpiiRoutine(
            id: id,
            jobID: jobID,
            title: title,
            taskPrompt: taskPrompt,
            intervalSeconds: interval,
            createdAt: now,
            nextRunAt: now.addingTimeInterval(interval),
            runCount: 1,
            lastRunStartedAt: now,
            lastRunFinishedAt: nil,
            lastRunTaskIdentifier: taskIdentifier
        )
    }
}

/// A request from the job and voice routine tools, with its parse rules.
public struct CodexAgentRoutineRequest: Equatable, Sendable {
    public enum Action: String, Sendable, CaseIterable {
        case create, update, pause, resume, delete
    }

    public var action: Action
    public var title: String
    public var task: String
    public var everyMinutes: Int
    public var newTitle: String

    public init(action: Action, title: String = "", task: String = "", everyMinutes: Int = 0, newTitle: String = "") {
        self.action = action
        self.title = title
        self.task = task
        self.everyMinutes = everyMinutes
        self.newTitle = newTitle
    }

    /// Reads the JSON object between the first `{` and the last `}`. `action` defaults to `create`. Create needs a task
    /// and a positive interval. Update needs a title and something to change. The rest need a title or task.
    public static func parse(_ text: String) -> CodexAgentRoutineRequest? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let open = trimmed.firstIndex(of: "{"), let close = trimmed.lastIndex(of: "}"), open < close else { return nil }
        let body = String(trimmed[open...close])
        guard let data = body.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }

        func field(_ key: String) -> String {
            ((object[key] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let actionText = (object["action"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? Action.create.rawValue
        guard let action = Action(rawValue: actionText) else { return nil }

        let request = CodexAgentRoutineRequest(
            action: action,
            title: field("title"),
            task: field("task"),
            everyMinutes: everyMinutes(from: object["every_minutes"]),
            newTitle: field("new_title")
        )
        switch action {
        case .create:
            guard !request.task.isEmpty, request.everyMinutes >= 1 else { return nil }
        case .update:
            guard !request.title.isEmpty,
                  !request.task.isEmpty || request.everyMinutes > 0 || !request.newTitle.isEmpty else { return nil }
        case .pause, .resume, .delete:
            guard !request.title.isEmpty || !request.task.isEmpty else { return nil }
        }
        return request
    }

    /// Int, then Double, then a numeric String.
    private static func everyMinutes(from value: Any?) -> Int {
        switch value {
        case let number as NSNumber:
            let double = number.doubleValue
            return double.isFinite ? Int(double) : 0
        case let string as String:
            return Int(Double(string.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0)
        default:
            return 0
        }
    }
}

/// `HelpiiRoutineRunMarker`: the chat line every routine run starts with.
public enum HelpiiRoutineRunMarker {
    public struct Parsed: Equatable, Sendable {
        public var title: String
        public var runNumber: Int
        public var cadenceLabel: String
    }

    public static func text(title: String, runNumber: Int, cadenceLabel: String, startedAt: Date, calendar: Calendar) -> String {
        let started = RoutineCadence.dateAndTime(startedAt, calendar: calendar)
        return "[Routine \"\(title)\" run #\(runNumber), \(cadenceLabel.lowercased()), started \(started)]"
    }

    public static func parse(_ line: String) -> Parsed? {
        guard let regex = try? NSRegularExpression(pattern: #"^\[Routine "(.+?)"(?: —)? run #(\d+), ([^,\]]+)"#) else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let match = regex.firstMatch(in: line, range: range),
              let title = Range(match.range(at: 1), in: line),
              let number = Range(match.range(at: 2), in: line),
              let cadence = Range(match.range(at: 3), in: line),
              let runNumber = Int(line[number]) else { return nil }
        return Parsed(title: String(line[title]), runNumber: runNumber, cadenceLabel: String(line[cadence]))
    }
}

public enum RoutineCadence {
    /// `Every <n> min` for anything not divisible by an hour.
    public static func intervalLabel(minutes: Int) -> String {
        if minutes % 1440 == 0 {
            let days = minutes / 1440
            return days == 1 ? "Every day" : "Every \(days) days"
        }
        if minutes % 60 == 0 {
            let hours = minutes / 60
            return hours == 1 ? "Every hour" : "Every \(hours) hours"
        }
        return "Every \(minutes) min"
    }

    public static func prose(minutes: Int) -> String {
        if minutes % 1440 == 0 {
            let days = minutes / 1440
            return days == 1 ? "every day" : "every \(days) days"
        }
        if minutes % 60 == 0 {
            let hours = minutes / 60
            return hours == 1 ? "every hour" : "every \(hours) hours"
        }
        return "every \(minutes) minutes"
    }

    /// Label for a card's `every_minutes`, clamped first.
    public static func cardLabel(everyMinutes: Int) -> String {
        intervalLabel(minutes: SuggestionPolicy.clampedRoutineMinutes(everyMinutes))
    }

    /// Prose for a card's `every_minutes`, clamped first.
    public static func cardProse(everyMinutes: Int) -> String {
        prose(minutes: SuggestionPolicy.clampedRoutineMinutes(everyMinutes))
    }

    public static func label(for routine: HelpiiRoutine, calendar: Calendar) -> String {
        guard routine.isTimeOfDaySchedule, let minuteOfDay = routine.scheduledMinuteOfDay else {
            return intervalLabel(minutes: routine.intervalMinutes)
        }
        let time = timeOfDay(minuteOfDay: minuteOfDay, calendar: calendar)
        if let days = routine.selectedWeekdays {
            return "\(dayPhrase(days, calendar: calendar)) at \(time)"
        }
        if routine.intervalMinutes == ProactiveConstants.weeklyIntervalMinutes {
            let weekday = routine.scheduledWeekday ?? calendar.component(.weekday, from: routine.nextRunAt)
            let symbols = calendar.weekdaySymbols
            let name = symbols.indices.contains(weekday - 1) ? symbols[weekday - 1] : "week"
            return "Every \(name) at \(time)"
        }
        return "Every day at \(time)"
    }

    /// Every weekday, Every weekend, or the named days from the calendar's first weekday.
    public static func dayPhrase(_ days: [Int], calendar: Calendar) -> String {
        let chosen = Set(days)
        if chosen == [2, 3, 4, 5, 6] { return "Every weekday" }
        if chosen == [1, 7] { return "Every weekend" }
        let symbols = calendar.weekdaySymbols
        let ordered = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }.filter(chosen.contains)
        let names = ordered.compactMap { symbols.indices.contains($0 - 1) ? symbols[$0 - 1] : nil }
        guard let last = names.last else { return "Every " }
        if names.count < 2 { return "Every \(last)" }
        return "Every \(names.dropLast().joined(separator: ", ")) and \(last)"
    }

    /// `formatted(date: .omitted, time: .shortened)` of the minute of day on today's date.
    public static func timeOfDay(minuteOfDay: Int, calendar: Calendar) -> String {
        // Any day works for a time-only format; 1 January has no daylight saving change anywhere.
        let reference = Date(timeIntervalSinceReferenceDate: 0)
        let date = calendar.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0, of: reference) ?? reference
        return style(date: .omitted, time: .shortened, calendar: calendar).format(date)
    }

    public static func dateAndTime(_ date: Date, calendar: Calendar) -> String {
        style(date: .abbreviated, time: .shortened, calendar: calendar).format(date)
    }

    private static func style(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle, calendar: Calendar) -> Date.FormatStyle {
        var format = Date.FormatStyle(date: date, time: time)
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        if let locale = calendar.locale { format.locale = locale }
        return format
    }

    /// Removes a leading cadence ("Every morning at 9, …", "Daily: …") so the stored task reads as a task.
    public static func strippingLeadingCadence(from prompt: String) -> String {
        let units = "minutes?|mins?|hours?|hrs?|days?|weeks?|months?|mornings?|afternoons?|evenings?|nights?|weekdays?|weekends?|mondays?|tuesdays?|wednesdays?|thursdays?|fridays?|saturdays?|sundays?"
        let time = #"(\d{1,2}(:\d{2})?\s*(am|pm|a\.m\.|p\.m\.)?|noon|midnight)"#
        let patterns = [
            #"^(every|each)\s+(\d+\s+|other\s+|few\s+|couple\s+of\s+)?("# + units + #")(\s+(at|around)\s+"# + time + #"|\s+(from|between)\s+"# + time
                + #"\s+(to|and)\s+"# + time + #")?\s*[,:;.\-–—]?\s+"#,
            #"^(hourly|daily|weekly|nightly|monthly|(once|twice)\s+(a|per)\s+(day|week|month|hour))\s*[,:;.\-–—]\s+"#,
        ]
        var text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            if let match = regex.firstMatch(in: text, range: range), let found = Range(match.range, in: text) {
                text = String(text[found.upperBound...])
                break
            }
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = text.first else { return prompt.trimmingCharacters(in: .whitespacesAndNewlines) }
        return first.uppercased() + text.dropFirst()
    }
}
