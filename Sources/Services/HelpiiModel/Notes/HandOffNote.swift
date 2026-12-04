import Foundation

public enum HandOffNote {
    public static func agreed(_ note: String) -> String {
        "HeyHelpii's note on what this points to and what you settled with them in the conversation (if the two disagree, their words win): \(note)"
    }

    public static func buildsOn(title: String, jobID: String) -> String {
        "This builds on earlier work: \"\(title)\" (job_id \(jobID)). First use read_job to read what it found (its report, plus the files and rules it mentions), and build on it: don't repeat that work or ask the user for anything it already has."
    }

    /// The task as the job reads it: their words, then the agreed details and the earlier work it continues.
    public static func brief(task: String, agreed: String?, buildsOn: (title: String, jobID: String)?) -> String {
        var parts = [task]
        if let agreed = agreed?.trimmingCharacters(in: .whitespacesAndNewlines), !agreed.isEmpty { parts.append(Self.agreed(agreed)) }
        if let buildsOn { parts.append(Self.buildsOn(title: buildsOn.title, jobID: buildsOn.jobID)) }
        return parts.joined(separator: "\n\n")
    }

    /// What a new job is told about the file or page open on screen.
    public static func openContext(_ reference: OpenDocumentReference) -> String {
        switch reference {
        case .file(let path):
            return "Context: this file is open on the user's screen right now: \(path) — if the task concerns it, open and read the file itself rather than trusting the part visible in the screenshot."
        case .webPage(let url):
            return "Context: this page is open in the user's browser right now: \(url) — if the task is about its contents, fetch that page (or search the web) rather than trusting the part visible in the screenshot."
        }
    }

    /// The task with the open-context line after it.
    public static func task(_ task: String, openContext reference: OpenDocumentReference?) -> String {
        guard let reference else { return task }
        return task + "\n\n" + openContext(reference)
    }

    /// `sessions_send`: how a message reaches the work. Their own words go as they are, with HeyHelpii's message as a
    /// note when it says something else; HeyHelpii's own instruction (`from: "heyhelpii"`) goes with their words as
    /// background only; with no words of theirs this turn, it is passed on.
    public static func sendFrame(message: String, userWords: String, isTyped: Bool, fromHeyHelpii: Bool) -> String {
        let how = isTyped ? "typed" : "said"
        if !userWords.isEmpty && !fromHeyHelpii {
            var text = "HeyHelpii forwarded the user's message to you exactly as they \(how) it."
            let note = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if !lettersAndDigits(note).isEmpty && lettersAndDigits(note) != lettersAndDigits(userWords) { text += " " + agreed(note) }
            return text
        }
        if fromHeyHelpii && !userWords.isEmpty {
            return "This message is an instruction from HeyHelpii itself (sessions_send), not something the user wrote. Background only: what the user \(how) to HeyHelpii this turn (meant for HeyHelpii, not you, so keep working and don't answer it): \(userWords)"
        }
        return "HeyHelpii is forwarding the user's message to this work (sessions_send)."
    }

    /// Lowercased, letters and digits only.
    static func lettersAndDigits(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// The earlier work a message builds on, up to three.
    public static func buildsOn(_ jobs: [(title: String, jobID: String)]) -> String? {
        guard !jobs.isEmpty else { return nil }
        let named = jobs.prefix(3).map { "\"\($0.title)\" (job_id \($0.jobID))" }.joined(separator: ", ")
        return "This builds on earlier work: \(named). First use read_job to read what it found (its report, plus the files and rules it mentions), and build on it: don't repeat that work or ask the user for anything it already has."
    }

    /// The recent voice turns as a job reads them, oldest first. Nil with no turns.
    public static func recentContext(_ turns: [(user: String, reply: String)]) -> String? {
        func flat(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let body = turns.enumerated().map { index, turn in "Turn \(index + 1):\nUser: \(flat(turn.user))\nHeyHelpii: \(flat(turn.reply))" }
            .joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }
        return "\nLatest HeyHelpii companion turns, oldest first:\n\(recentTurnsFraming)\n<RECENT_COMPANION_CONTEXT>\n\(body)\n</RECENT_COMPANION_CONTEXT>"
    }

    public static let recentTurnsFraming =
        "Below is what the user and HeyHelpii have said to each other since your last update (before this message), including what HeyHelpii said or showed. This is not your own history. Use it to make sense of the current message when it points back to it (\"these two\", \"that one\", \"do it\", something HeyHelpii promised); when it's unrelated or clashes with the current message, go with the message."
}

/// `ActiveDocumentReference`: a page's URL (case 0) or a file's URL, given by its path (case 1).
public enum OpenDocumentReference: Sendable, Equatable {
    case webPage(String)
    case file(path: String)

    /// From the turn's page: a page with an address, or a document read as an existing file (its location is then a path).
    public init?(page: OpenPageContext) {
        guard let location = page.location?.trimmingCharacters(in: .whitespacesAndNewlines), !location.isEmpty else { return nil }
        switch page.kind {
        case .webPage: self = .webPage(location)
        case .document:
            guard location.hasPrefix("/") else { return nil }
            self = .file(path: location)
        }
    }
}
