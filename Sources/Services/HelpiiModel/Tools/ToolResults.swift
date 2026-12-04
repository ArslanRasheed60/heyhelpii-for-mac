import Foundation

/// What tools report back to the model: a status word, an optional message and extra fields.
public enum ToolResults {
    public static func status(_ status: String, message: String? = nil, extra: [String: JSONValue] = [:]) -> JSONValue {
        var fields = extra
        fields["status"] = .string(status)
        if let message { fields["message"] = .string(message) }
        return .object(fields)
    }

    // MARK: Runner.

    /// The turn moved on before this call began.
    public static let cancelled = status("cancelled", message: "They moved on before this started, so it did not run.")
    public static let superseded = status("superseded", message: "They have moved on from this. Do not mention it.")
    public static let neverRan = status("error", message: "This call was never started.")
    public static let toolLimitReached = status(
        "tool_limit_reached",
        message: "That is enough tool calls for this turn. Stop calling tools and answer out loud with what you have."
    )

    /// With eager streaming the input can arrive broken. The raw text goes back so the model can fix it. Tool use guide.
    public static func invalidJSON(raw: String) -> JSONValue {
        ["INVALID_JSON": .string(raw)]
    }

    public static func invalidInput(_ problems: [String]) -> JSONValue {
        status("error", message: "The arguments were not valid, so nothing ran: " + problems.joined(separator: "; "))
    }

    // MARK: Actions with honest results.

    public enum InsertOutcome: String, Sendable, CaseIterable {
        case inserted
        case unconfirmed
        case refusedSecureField = "refused_secure_field"
        case refusedAddressBar = "refused_address_bar"
        case noFocusedField = "no_focused_field"
        case clipboardFallback = "clipboard_fallback"
    }

    public static func insertText(_ outcome: InsertOutcome) -> JSONValue {
        switch outcome {
        case .inserted:
            return status("inserted", message: "The text went in.")
        case .unconfirmed:
            return status("unconfirmed", message: "The paste could not be confirmed. Do not claim it worked; ask them to check.")
        case .refusedSecureField:
            return status("refused_secure_field", message: "That is a password field. Nothing was typed.")
        case .refusedAddressBar:
            return status("refused_address_bar", message: "That is an address bar. Nothing was typed.")
        case .noFocusedField:
            return status("no_focused_field", message: "No text field has focus. Show them where to click, or offer the clipboard.")
        case .clipboardFallback:
            return status("clipboard_fallback", message: "The text is on the clipboard instead. Tell them to paste it; do not read it out.")
        }
    }

    public static let copied = status("completed", message: "It is on the clipboard. Tell them to paste it; do not read it out.")

    // MARK: Orchestration.

    public enum SteerDelivery: String, Sendable {
        /// Joined the next request of the running tool loop.
        case joinedRunningTurn = "joined_running_turn"
        /// The response in flight cannot change, so the words wait for the turn to end.
        case queuedAfterTurn = "queued_after_turn"
        case startedNewTurn = "started_new_turn"
    }

    public static func sent(asWords words: String, delivery: SteerDelivery) -> JSONValue {
        status("sent", message: nil, extra: ["sent_as": .string(words), "delivery": .string(delivery.rawValue)])
    }

    /// What `sessions_send` sent, and the work's thread.
    public static let sentAsTheirWords = "exactly what the user said"
    public static let sentAsYourMessage = "your message"

    public static func sent(sentAs: String, threadID: String?) -> JSONValue {
        status("sent", message: nil, extra: ["sent_as": .string(sentAs)].merging(threadID.map { ["codexThreadId": .string($0)] } ?? [:]) { first, _ in first })
    }

    public static func spawned(jobID: String, who: String, sayLine: String) -> JSONValue {
        status(
            "started",
            message: "Say only this, in your own short words: \(sayLine)",
            extra: ["job_id": .string(jobID), "taken_by": .string(who)]
        )
    }

    /// The spawn result for a Helpii brought back from the archive: `restored_from_archive` and this message.
    public static func restoredFromArchive(_ result: JSONValue, name: String) -> JSONValue {
        guard case .object(var fields) = result else { return result }
        fields["restored_from_archive"] = .bool(true)
        fields["message"] = .string(restoredMessage(name: name))
        return .object(fields)
    }

    public static func restoredMessage(name: String) -> String {
        "\"\(name)\" was in the archive and has been restored for this task. Mention that briefly."
    }

    /// `SpawnRepeatGuard` refused a repeat.
    public static func spawnRepeated(jobID: String?, startedName: String? = nil) -> JSONValue {
        var extra: [String: JSONValue] = [:]
        if let jobID { extra["job_id"] = .string(jobID) }
        let who = startedName.map { " (\($0))" } ?? ""
        return status("already_started", message: "This exact work started just a moment ago\(who). Nothing new was started. Don't start it a second time; let the user know it's in progress.", extra: extra)
    }

    public static let spawnMissingTask = status("error", message: "missing task")
    public static let suggestionAlreadyHandled = status("error", message: "That suggestion was already handled or has expired. Nothing started. Do not approve a different one or start a replacement.")
    public static let suggestionInvalid = status("error", message: "That suggestion reference is not valid. Nothing started. Do not start a replacement.")
    public static func suggestionAccepted(sayLine: String) -> JSONValue {
        status("accepted_suggestion", message: "Say only this: \(sayLine). Do not start the next suggestion unless they approve it too.")
    }

    public static let spawnBlockedDuringOnboarding = status(
        "blocked",
        message: "Work cannot start during onboarding. Say in one line that it comes after, and go back to the question."
    )

    public static let noWaitingRequest = status("error", message: "Nothing is waiting on that request.")
    public static let severalWaitingRequests = status("error", message: "Several are waiting. Ask which one they mean.")

    public static let showResultNeedsJob = status("error", message: "Pass the job's job_id to show_result.")
    public static let showResultNeedsOutcome = status("error", message: "This card is missing its outcome line.")
    public static let showResultUnknownJob = status("error", message: "No job with that job_id just came back.")
    public static let shown = status("shown")

    public static func sessionStatus(activeAgents: [String], previousAgents: [String]) -> JSONValue {
        [
            "activeCount": .number(Double(activeAgents.count)),
            "previousCount": .number(Double(previousAgents.count)),
            "activeAgents": .array(activeAgents.map(JSONValue.string)),
            "previousAgents": .array(previousAgents.map(JSONValue.string)),
        ]
    }

    public struct FoundJob: Sendable, Equatable {
        public var jobID: String
        public var title: String
        public var lastActive: String
        public var state: String
        public var asked: String
        public var result: String?
        public var folder: String?

        public init(jobID: String, title: String, lastActive: String, state: String, asked: String, result: String? = nil, folder: String? = nil) {
            self.jobID = jobID
            self.title = title
            self.lastActive = lastActive
            self.state = state
            self.asked = asked
            self.result = result
            self.folder = folder
        }

        var json: JSONValue {
            var fields: [String: JSONValue] = [
                "job_id": .string(jobID), "title": .string(title), "last_active": .string(lastActive), "state": .string(state), "asked": .string(asked),
            ]
            if let result { fields["result"] = .string(result) }
            if let folder { fields["folder"] = .string(folder) }
            return .object(fields)
        }
    }

    public static func foundJobs(_ jobs: [FoundJob]) -> JSONValue {
        status("found", extra: ["jobs": .array(jobs.map(\.json))])
    }

    public static func drawingSaved(title: String) -> JSONValue {
        status("saved", message: "It is in their Drawings in Home.", extra: ["title": .string(title)])
    }
    public static func drawingAlreadySaved(title: String) -> JSONValue {
        status("already_saved", message: "That drawing is already in their Drawings.", extra: ["title": .string(title)])
    }
    public static let drawingNotFound = status("not_found", message: "No recent drawing to save. Only drawings made in this session can be saved.")
    public static let drawingSaveFailed = status("failed", message: "The drawing could not be saved.")

    public static let noEarlierWork = status("none", message: "Nothing has been done on this Mac yet.")
    public static func nothingMatches(_ query: String) -> JSONValue {
        status("none", message: "Nothing matches \"\(query)\". Try other words: a name, a site, a topic.")
    }
    public static let readJobNeedsID = status("error", message: "Say which job, with its job_id from find_jobs.")
    public static let readJobUnknownID = status("error", message: "No job has that job_id. find_jobs lists them.")

    // MARK: Screen take-over.

    public static let takeoverOffered = status("offered", message: "A card is asking them. Stop here and do no steps until they agree.")
    public static let takeoverOfferedWithoutYes = status(
        "offered",
        message: "No yes yet, so a card is asking them now. Stop here and do no steps until they agree."
    )
    public static let takeoverStarted = status("started")
    public static let takeoverEnded = status("ended")
    public static let takeoverAlreadyDriving = status("error", message: "You are driving already.")
    public static let takeoverOfferFirst = status("error", message: "Call offer_screen_takeover first and start only after their yes.")

    // MARK: mac_step.

    public enum MacStepOutcome: String, Sendable, CaseIterable {
        case done, partial
        case couldNotSee = "could_not_see"
        case safetyCheck = "safety_check"
        case userTookOver = "user_took_over"
        case declined
        case noAnswer = "no_answer"
        case unavailable, busy
        case waiting
        case inProgress = "in_progress"
    }

    public static func macStep(_ outcome: MacStepOutcome, summary: String? = nil, actions: [String] = [], path: String? = nil) -> JSONValue {
        let check = " Check what it left and do not redo what worked."
        var details = ""
        if let summary, !summary.isEmpty { details += " Its summary: \(summary)." }
        if !actions.isEmpty { details += " On screen it did: \(actions.joined(separator: ", "))." }
        var extra: [String: JSONValue] = [:]
        if let path { extra["path"] = .string(path) }

        let message: String
        switch outcome {
        case .done:
            message = (actions.isEmpty ? "It ended without acting on the screen, so the step may not be done." : "It finished.") + details + check
        case .partial:
            message = "It got partway." + details + check + " Finish what you can and list the exact clicks left."
        case .couldNotSee:
            message = "It could not see the screen, so nothing was done. Finish without it and list the exact clicks left."
        case .safetyCheck:
            message = "It stopped at a safety check." + details + " Finish what you can and list the exact clicks left."
        case .userTookOver:
            message = "They took the screen back." + details + check + " Finish without it and list the exact clicks left."
        case .declined:
            message = "They said not now. Finish without it and list the exact clicks left."
        case .noAnswer:
            message = "They did not answer. Finish without it and list the exact clicks left."
        case .unavailable:
            message = "No screen is available for this. Give them a numbered list of clicks instead."
        case .busy:
            message = "The screen was already being driven, so nothing was done for this step. Finish what you can and say what is left."
        case .waiting:
            message = "It is still on their card. End your turn now with a <COMPUTER_USE_REQUEST> block; the app continues when it is done."
        case .inProgress:
            message = "It is being done now. End your turn with one line and no block."
        }
        return status(outcome.rawValue, message: message, extra: extra)
    }

    public static let macStepDuplicate = status("error", message: "A Mac step is already waiting on their answer. Let it finish before you ask for another.")
}
