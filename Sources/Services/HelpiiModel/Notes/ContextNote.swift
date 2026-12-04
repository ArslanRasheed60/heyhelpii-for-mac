import Foundation

/// A note the app adds to the model's context. Notes go after the conversation so the system prompt and the cached
/// prefix stay byte-stable.
public struct ContextNote: Sendable, Equatable {
    public var prefix: String
    public var text: String

    public init(prefix: String, body: String) {
        self.prefix = prefix
        text = body.isEmpty ? prefix : "\(prefix) \(body)"
    }
}

/// One job as the voice lane sees it.
public struct JobDigest: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case starting
        case working
        /// Waiting on a Mac step the person must approve.
        case waitingOnMacStep
        /// Waiting on a step only they can do, named in their terms.
        case waitingOnUserStep(String)
        case done
        case failed
        case stopped
        /// A suggestion waiting on the dock. A yes starts it.
        case offered
    }

    public var jobID: String
    public var title: String
    public var state: State
    public var lastActivity: Date
    /// A finished result they have not opened.
    public var isUnopened: Bool
    public var routineID: String?

    public init(jobID: String, title: String, state: State, lastActivity: Date, isUnopened: Bool = false, routineID: String? = nil) {
        self.jobID = jobID
        self.title = title
        self.state = state
        self.lastActivity = lastActivity
        self.isUnopened = isUnopened
        self.routineID = routineID
    }

    var needsAttention: Bool {
        switch state {
        case .waitingOnMacStep, .waitingOnUserStep, .offered: return true
        case .done, .failed: return isUnopened
        case .starting, .working, .stopped: return false
        }
    }

    var stateWords: String {
        switch state {
        case .starting: return "starting"
        case .working: return "working now"
        case .waitingOnMacStep: return "waiting on the user: approving a step on their Mac"
        case .waitingOnUserStep(let step): return "waiting on the user: \(step)"
        case .done: return "done"
        case .failed: return "failed"
        case .stopped: return "stopped"
        case .offered: return "offered, not started"
        }
    }

    /// Which tool answers it.
    var answeredBy: String? {
        switch state {
        case .working, .starting: return "Their words go to it with sessions_send."
        case .waitingOnMacStep: return "Their answer goes through sessions_answer_request with request computer_use."
        case .waitingOnUserStep: return "Once they say it is done, tell it with sessions_send."
        case .offered: return "A yes means sessions_spawn with this exact title as label, never a second job."
        case .done, .failed, .stopped: return nil
        }
    }
}

public struct HelpiiDigest: Sendable, Equatable {
    public var slug: String
    public var name: String
    public var role: String
    public var isWorkingNow: Bool
    public var pendingRequest: String?
    public var latestReport: String?

    public init(slug: String, name: String, role: String, isWorkingNow: Bool = false, pendingRequest: String? = nil, latestReport: String? = nil) {
        self.slug = slug
        self.name = name
        self.role = role
        self.isWorkingNow = isWorkingNow
        self.pendingRequest = pendingRequest
        self.latestReport = latestReport
    }
}

public struct RoutineDigest: Sendable, Equatable {
    public var routineID: String
    public var title: String
    public var schedule: String
    public var isPaused: Bool
    public var nextRun: String?
    public var owner: String?

    public init(routineID: String, title: String, schedule: String, isPaused: Bool = false, nextRun: String? = nil, owner: String? = nil) {
        self.routineID = routineID
        self.title = title
        self.schedule = schedule
        self.isPaused = isPaused
        self.nextRun = nextRun
        self.owner = owner
    }
}

/// Where the words came from.
public enum InputSurface: String, Sendable, Equatable {
    case edgeDock = "[Edge dock]"
    case notch = "[Notch]"
    case appWindow = "[HeyHelpii window]"
}

/// Notes about the person's work that go on each voice turn.
public enum RosterNotes {
    public static let recentOthersLimit = 6

    /// Jobs needing attention plus the six most recent others, oldest first.
    public static func jobs(_ jobs: [JobDigest]) -> ContextNote {
        let attention = jobs.filter(\.needsAttention)
        let others = jobs.filter { !$0.needsAttention }.sorted { $0.lastActivity > $1.lastActivity }.prefix(recentOthersLimit)
        let listed = (attention + others).sorted { $0.lastActivity < $1.lastActivity }

        guard !listed.isEmpty else {
            return ContextNote(prefix: "[Your jobs]", body: "(no job needs anything right now; find_jobs searches earlier work)")
        }
        var lines = [
            "Background work you know about, oldest first. Point at one with its job_id. A repeating job's schedule belongs to the routines tool."
        ]
        for job in listed {
            var line = "- \"\(job.title)\" job_id \(job.jobID): \(job.stateWords)."
            if job.isUnopened { line += " They have not opened it." }
            if let routineID = job.routineID { line += " Repeats, routine_id \(routineID)." }
            if let tool = job.answeredBy { line += " \(tool)" }
            lines.append(line)
        }
        return ContextNote(prefix: "[Your jobs]", body: lines.joined(separator: "\n"))
    }

    public static func helpiis(_ helpiis: [HelpiiDigest]) -> ContextNote {
        var lines = [
            """
            Your standing agents. Address one by helpii_slug, never by a thread id. What one knows comes from helpii_memory; never guess. \
            New work that fits one is spawned with its slug, and a steer is sent with its slug. Work that fits none runs as a one-off on the \
            screen edge. Found a new Helpii only when they ask, or when the work is lasting.
            """
        ]
        let pending = helpiis.filter { $0.pendingRequest != nil }
        for helpii in helpiis {
            var line = "- \(helpii.name), helpii_slug \(helpii.slug): \(helpii.role)."
            if helpii.isWorkingNow { line += " Working now." }
            if let request = helpii.pendingRequest { line += " Waiting on them: \(request)." }
            if let report = helpii.latestReport { line += " Latest report: \(report)" }
            lines.append(line)
        }
        if pending.count == 1 { lines.append("A bare yes answers the one waiting request.") }
        return ContextNote(prefix: "[Your Helpiis]", body: lines.joined(separator: "\n"))
    }

    /// The whole list, so "none" is meaningful. Changes go through the routines tool.
    public static func routines(_ routines: [RoutineDigest]) -> ContextNote {
        guard !routines.isEmpty else {
            return ContextNote(prefix: "[Your routines]", body: "none yet. This is the complete list.")
        }
        var lines = ["This is the complete list. Every change goes through the routines tool."]
        for routine in routines {
            var line = "- \"\(routine.title)\" routine_id \(routine.routineID): \(routine.schedule)."
            if routine.isPaused { line += " Paused." }
            if let next = routine.nextRun { line += " Next run \(next)." }
            if let owner = routine.owner { line += " Runs in \(owner)." }
            lines.append(line)
        }
        return ContextNote(prefix: "[Your routines]", body: lines.joined(separator: "\n"))
    }

    public static func agentProgress(_ lines: [String]) -> ContextNote {
        ContextNote(prefix: "[Agent progress]", body: "What your agents just said, for your awareness; do not answer it.\n" + lines.joined(separator: "\n"))
    }

    public static func aboutTheUser(answers: [String]) -> ContextNote {
        ContextNote(
            prefix: "[About the user]",
            body: "What they told you, in order. Let it color your reactions lightly and specifically. Never recite it, announce it or ask it again.\n"
                + answers.map { "- \($0)" }.joined(separator: "\n")
        )
    }

    /// One language holds whatever they speak; several follow them, with `first` for any other language.
    public static func language(_ names: [String]) -> ContextNote? {
        guard let first = names.first else { return nil }
        let picked = "They picked \(names.joined(separator: ", ")) in Settings > Voice."
        let rule =
            names.count == 1
            ? "Use \(first) for every line you speak and every word you draw, no matter which language they talk or type to you in."
            : "Write every spoken line and every word you draw in whichever of these they are using with you, and mix them the way they do. For any other language they use, reply in \(first)."
        return ContextNote(prefix: "[Language]", body: "\(picked) \(rule)")
    }

    public static func inputSurface(_ surface: InputSurface, agentName: String?) -> ContextNote {
        let who = agentName.map { "\($0)" } ?? "the agent showing there"
        return ContextNote(
            prefix: surface.rawValue,
            body:
                "This came from \(who)'s window, so their words are probably for it. Pass instructions and answers along with sessions_send, in their exact words, and say in a few words that you did. Answer progress questions from helpii_memory. If the words obviously mean something else, follow them."
        )
    }

    public static func currentTime(_ now: Date, timeZone: TimeZone = .current) -> ContextNote {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "EEEE, MMMM d, yyyy, HH:mm"
        return ContextNote(prefix: "[Current time]", body: "\(formatter.string(from: now)) in \(timeZone.identifier). This message was sent then; treat it as now.")
    }

    /// `[Current time]` goes out at most this often on a long voice conversation.
    public static let currentTimeInterval: TimeInterval = 600

    public static func routineRun(name: String, runNumber: Int) -> ContextNote {
        ContextNote(prefix: "[Routine \"\(name)\" run #\(runNumber)]", body: "")
    }

    /// The voice session's `voice_gender`: how the assistant sounds, so it can speak of itself fittingly.
    public static func voiceGender(_ gender: String) -> ContextNote {
        ContextNote(prefix: "[Your voice]", body: "You speak to them in a \(gender) voice.")
    }

    /// The voice session's `dictation_hold_shortcut`: the keys they hold to dictate into any app.
    public static func dictationShortcut(_ display: String) -> ContextNote {
        ContextNote(prefix: "[Dictation]", body: "They dictate into any app by holding \(display).")
    }
}
