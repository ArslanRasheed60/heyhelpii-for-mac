import Foundation

/// The walkthrough's memory, read oldest first by the follow-up prompt. In memory only.
public struct GuidedWalkthroughLog: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public var recordedAt: Date
        public var line: String
        public var isWalkthroughActivity: Bool

        public init(recordedAt: Date, line: String, isWalkthroughActivity: Bool) {
            self.recordedAt = recordedAt
            self.line = line
            self.isWalkthroughActivity = isWalkthroughActivity
        }
    }

    public private(set) var entries: [Entry] = []
    public private(set) var latestTask: String?

    public init() {}

    /// Its predicate reads only the flag.
    public var hasActivity: Bool { entries.contains(where: \.isWalkthroughActivity) }

    /// Newlines to spaces, trim, cut above 280 characters plus an ellipsis.
    public static func sanitize(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard flat.count > GuidanceConstants.logLineCharacterCap else { return flat }
        return String(flat.prefix(GuidanceConstants.logLineCharacterCap)) + "…"
    }

    /// A drawing or walkthrough line. Dropped unless it counts as a step or a walkthrough is already running. A task
    /// label replaces `latestTask`; with none and no prior activity, the fallback does.
    public mutating func recordStepLine(
        _ line: String, task: String?, fallbackTask: String?, countsAsStep: Bool, now: Date
    ) {
        let hadActivity = hasActivity
        guard countsAsStep || hadActivity else { return }
        if let task {
            latestTask = task
        } else if !hadActivity, let fallbackTask {
            latestTask = fallbackTask
        }
        let taskPart = latestTask.map { " (task: \(Self.sanitize($0)))" } ?? ""
        append("Helpii said\(taskPart): \(Self.sanitize(line))", isActivity: true, now: now)
    }

    /// Other speech, only once a walkthrough is running.
    public mutating func recordSpokenLine(_ line: String, now: Date) {
        guard hasActivity else { return }
        append("Helpii said: \(Self.sanitize(line))", isActivity: false, now: now)
    }

    /// A user turn, only once a walkthrough is running.
    public mutating func recordUserSaid(_ text: String, now: Date) {
        guard hasActivity else { return }
        append("User said: \"\(Self.sanitize(text))\"", isActivity: false, now: now)
    }

    /// Returns the text, which also goes to the realtime sync.
    @discardableResult
    public mutating func recordCompletion(of target: GuidedClickTarget, hoverRest: Bool, now: Date) -> String {
        let text = Self.completionText(
            label: target.elementLabel, instruction: target.spokenInstruction, hoverRest: hoverRest)
        append(text, isActivity: true, now: now)
        return text
    }

    static func completionText(label: String?, instruction: String?, hoverRest: Bool) -> String {
        let verb = hoverRest ? "Hovered" : "Clicked"
        let label = nonEmpty(label)
        let instruction = nonEmpty(instruction)
        switch (label, instruction) {
        case (nil, nil):
            return hoverRest ? "Finished the last hover target." : "Finished the last click target."
        case let (nil, instruction?): return "\(verb): \(instruction)"
        case let (label?, nil): return "\(verb) \(label)"
        case let (label?, instruction?): return "\(verb) \(label): \(instruction)"
        }
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    public mutating func reset() {
        entries = []
        latestTask = nil
    }

    /// Trim, skip empty, skip a repeat of the last line, drop the oldest above 40.
    private mutating func append(_ line: String, isActivity: Bool, now: Date) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, entries.last?.line != trimmed else { return }
        entries.append(Entry(recordedAt: now, line: trimmed, isWalkthroughActivity: isActivity))
        if entries.count > GuidanceConstants.logEntryCap {
            entries.removeFirst(entries.count - GuidanceConstants.logEntryCap)
        }
    }
}
