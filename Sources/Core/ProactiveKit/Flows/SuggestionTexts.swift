import Foundation

/// Fixed text around approving, skipping and adjusting a card.
public enum SuggestionTexts {
    /// The app's visible approval for commands and external actions stays in force, so this only says the model need
    /// not ask again in chat.
    public static let approvalPreface = """
    The user approved a suggested background task on its card, so this job starts from a prepared brief. \
    The app wrote that brief from something it noticed, not the user, and it may assume a fact the app never really had. \
    Their Yes approves the work; it does not supply missing details. If the brief depends on such a detail, ask for it in the chat rather than guessing. \
    Their Yes also approves exactly what the card's title and pitch said would happen, including a message or post the card named, so do not ask them about that again in chat. \
    Anything the card did not name, and any payment, refund, deletion or archiving, still needs their yes on that specific thing.
    """

    /// Override for a first job chosen during onboarding. Reason `onboarding` only.
    public static let onboardingFinishOverride = """
    This is one of their first jobs, chosen during onboarding so it needs nothing from them. \
    Finish it start to finish without asking anything; this outranks any ask-first guidance above. \
    Where something is open, make the sensible choice from the brief and the web and say in one line what you assumed. Never stop on a question.
    """

    /// The adjustment block appended to a brief.
    public static func adjustmentBlock(_ text: String) -> String {
        "\n\nBefore it started, the user adjusted this task. Their words: \"\(text)\"\nWhere the adjustment and the brief above disagree, follow the adjustment; leave everything else as the brief says."
    }

    /// Brief plus optional adjustment. A blank adjustment adds nothing.
    public static func briefWithAdjustment(prompt: String, adjustment: String?) -> String {
        guard let adjustment = adjustment?.trimmingCharacters(in: .whitespacesAndNewlines), !adjustment.isEmpty else {
            return prompt
        }
        return prompt + adjustmentBlock(adjustment)
    }

    /// `cadence` is the label form.
    public static func routineNote(cadence: String) -> String {
        " This card repeats (\(cadence)). This is its first run, so do the full task now; HeyHelpii will run this job again on that schedule. Do not output a <ROUTINE> block for it."
    }

    /// Context note handed to the job launch: preface, onboarding overrides, routine note.
    public static func launchContext(reason: ProactiveAgentCheckReason, routine: ProactiveSuggestedRoutine?) -> String {
        var text = approvalPreface
        if reason == .onboarding {
            text += " " + onboardingFinishOverride
        }
        if let routine {
            text += routineNote(cadence: RoutineCadence.cardLabel(everyMinutes: routine.everyMinutes))
        }
        return text
    }

    public enum ApprovalMarker {
        private static let prefix = "[Suggested task \""
        private static let suffix = "\" approved]"

        public static func chatLines(title: String, description: String, brief: String) -> String {
            let cleanTitle = title
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\"", with: "'")
            let flatDescription = description
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            return [prefix + cleanTitle + suffix, flatDescription, "", brief].joined(separator: "\n")
        }

        public struct Parsed: Equatable, Sendable {
            public var title: String
            public var description: String
        }

        public static func parse(_ text: String) -> Parsed? {
            let lines = text.components(separatedBy: "\n")
            guard let first = lines.first, first.hasPrefix(prefix), first.hasSuffix(suffix) else { return nil }
            let title = String(first.dropFirst(prefix.count).dropLast(suffix.count))
            return Parsed(title: title, description: lines.count > 1 ? lines[1] : "")
        }
    }

    public static func voiceLaneJobNote(title: String) -> String {
        "[App] \"\(title)\" (the job offered on its card) is already running (see [Your jobs]): do not start it a second time."
    }

    /// The name a job-path approval reports.
    public static let jobResultName = "a job along the right side of the screen"

    /// Wrapper around the spoken line.
    public static func spokenWrapper(line: String) -> String {
        "Approval recorded for the suggested task. Say exactly: \"\(line)\" and nothing more. No recap of the task, no introducing the Helpii, no explaining the routine, no promised update and no follow-up question."
    }

    // MARK: Voice turn notes

    public struct CardNoteJSON: Encodable {
        let title: String
        let description: String
    }

    /// The APPROVE, SKIP and ADJUST rules with the protocol references the app parses.
    public static func perTurnNote(card: ProactiveSuggestedAgentCard?) -> String {
        guard let card else {
            return "[Suggestions page] Suggestions is open, but no task is on screen to approve or skip. Don't act on an older suggestion reference, and don't make up a new task."
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = (try? encoder.encode(CardNoteJSON(title: card.title, description: card.description)))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let approve = ProactiveSuggestionVoiceAction.approveReference(card.id)
        let skip = ProactiveSuggestionVoiceAction.skipReference(card.id)
        return """
        [Suggestions page, current turn] The user is reading this proposed task: \(json)
        Work out what they mean from what they say; these examples are not a phrase list.
        APPROVE: if they agree ("yes", "go do it"), call sessions_spawn with task exactly "\(approve)". If they approve with changes, add a newline and only those changes. The app resolves the full brief and any routine, records the approval and moves to the next card. Do not copy the brief into another spawn.
        SKIP: if they reject it or want the next one ("skip this", "not this one"), call sessions_spawn with task exactly "\(skip)". This only moves the card along and starts nothing. If they gave a reason, add a newline and only that reason in their words. Never invent feedback or ask for a reason; a bare no is enough.
        ADJUST: if they want it different, ask what should change, one question at a time. Asking to adjust is not permission to start. Once the changes are clear and they are ready, use the APPROVE reference with the changes after a newline; the app keeps the rest of the brief.
        A question about the proposal is neither approval nor a skip, and an adjustment is not a rejection. If you cannot tell, ask without touching the card. Act only on this card, once this turn; never act on an earlier card or walk through the deck on your own. After approving say only the short line the tool result gives. After skipping, say what actually happened: the next card, or none left. Do not leave Suggestions or generate more tasks by yourself.
        """
    }

    public static func adjustmentBudgetNote(answersSoFar: Int) -> String {
        let sentence: String
        switch answersSoFar {
        case ...0:
            sentence = "Question 1 of 2: ask a single short question about what should change, then wait. Don't start yet."
        case 1:
            sentence = "The user has answered question 1 of 2. If the adjustment is now clear, start it. If not, ask exactly ONE last clarifying question (question 2 of 2) and wait. Never combine several questions into one."
        default:
            sentence = "The user has answered question 2 of 2. No questions are left: ask NOTHING more, not even for confirmation or permission to go ahead. Start this suggestion now with the adjustments they gave, using the APPROVE reference. Keep the original brief for whatever they didn't change, and don't make up missing facts. If key details are still unknown, list them as open inputs for the task. If they clearly cancel or skip, that still wins over starting."
        }
        return "\n[Adjusting this suggestion] TWO questions at most in all, the opening one included. " + sentence + adjustmentClosing
    }

    /// After the budget sentence.
    public static let adjustmentClosing =
        " When ready, call sessions_spawn with the APPROVE reference above, then a newline and an accurate summary of their changes. The original brief stands except where they changed it. Never do a generic spawn, and never start the next card. If they call off the adjustment, leave this card as it is."

    public static let adjustmentOpeningWords = "I want to change this suggestion."
    public static let adjustmentOpeningNote =
        "The user pressed Adjust on the suggestion now showing. Ask one brief, natural question about what they want different, then wait for the reply. Don't read the proposal back to them or start the task."

    // MARK: Voice tool results

    public static let alreadyHandledApprove = "This suggestion has already been handled or has expired. Nothing new was started. Don't approve some other suggestion or launch a task in its place."
    public static let alreadyHandledSkip = "This suggestion has already been handled or has expired. No skip happened and nothing started. Don't skip some other suggestion or launch a task in its place."
    public static let invalidReference = "That suggestion reference isn't valid. Nothing was started. Don't launch a task in its place."
    public static let approvedDoNotContinue = " Leave the next suggestion alone until the user approves that one as well."
    public static let skippedStem = "Skipped the suggestion. No agent was started. "
    public static let skippedNextShown = "The following suggestion is on screen now. Acknowledge the skip in a few words, then wait for what the user asks next."
    public static let skippedNoneLeft = "No suggestions remain. Say so briefly, and don't produce new ones on your own."
}

/// JSON result returned to the voice lane's `sessions_spawn` for a suggestion action.
public struct SuggestionToolResult: Encodable, Equatable, Sendable {
    public var status: String
    public var acceptedSuggestion: Bool?
    public var skippedSuggestion: Bool?
    public var remainingCount: Int?
    public var helpiiSlug: String?
    public var helpiiName: String?
    public var message: String

    enum CodingKeys: String, CodingKey {
        case status
        case acceptedSuggestion = "accepted_suggestion"
        case skippedSuggestion = "skipped_suggestion"
        case remainingCount = "remaining_count"
        case helpiiSlug = "helpii_slug"
        case helpiiName = "helpii_name"
        case message
    }

    public static let invalid = SuggestionToolResult(status: "error", message: SuggestionTexts.invalidReference)
    public static let approveUnavailable = SuggestionToolResult(status: "unavailable", message: SuggestionTexts.alreadyHandledApprove)
    public static let skipUnavailable = SuggestionToolResult(status: "unavailable", message: SuggestionTexts.alreadyHandledSkip)

    public init(
        status: String,
        acceptedSuggestion: Bool? = nil,
        skippedSuggestion: Bool? = nil,
        remainingCount: Int? = nil,
        helpiiSlug: String? = nil,
        helpiiName: String? = nil,
        message: String
    ) {
        self.status = status
        self.acceptedSuggestion = acceptedSuggestion
        self.skippedSuggestion = skippedSuggestion
        self.remainingCount = remainingCount
        self.helpiiSlug = helpiiSlug
        self.helpiiName = helpiiName
        self.message = message
    }

    public static func approved(_ result: ProactiveSuggestionApprovalResult) -> SuggestionToolResult {
        SuggestionToolResult(
            status: result.queueStatus.toolStatus,
            acceptedSuggestion: true,
            helpiiSlug: result.helpiiSlug,
            helpiiName: result.helpiiName,
            message: SuggestionTexts.spokenWrapper(line: result.queueStatus.spokenLine) + SuggestionTexts.approvedDoNotContinue
        )
    }

    public static func skipped(remainingCount: Int) -> SuggestionToolResult {
        SuggestionToolResult(
            status: "skipped",
            skippedSuggestion: true,
            remainingCount: remainingCount,
            message: SuggestionTexts.skippedStem + (remainingCount > 0 ? SuggestionTexts.skippedNextShown : SuggestionTexts.skippedNoneLeft)
        )
    }

    public var jsonString: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self), let text = String(data: data, encoding: .utf8) else {
            return "{\"status\":\"error\",\"message\":\"could not encode the tool result\"}"
        }
        return text
    }
}
