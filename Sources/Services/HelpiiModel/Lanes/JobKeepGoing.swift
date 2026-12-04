import Foundation

/// The step and time limits end a segment, not the job: the lane saves, notes where things stand and runs the next
/// segment, with no cap on how many.
public enum JobKeepGoing {
    /// Keep going after a pause works). Said when a job is stopped between segments, before it finished; its Retry
    /// continues from the saved work.
    public static let pausedLine = "Stopped before it finished. Retry picks it up from where it stopped."

    public static func continues(after ending: TurnResult.Ending) -> Bool {
        switch ending {
        case .overStepLimit, .overWallLimit: return true
        default: return false
        }
    }

    public static func note(goal: String) -> String {
        "[App] Keep going: this job runs until it's done. Re-read its rules and the goal below, check what is already done, then carry on from there without redoing it.\n<goal>\n\(goal)\n</goal>"
    }

    /// Runs the first segment and the ones after it while a limit ended the last, until the job ends some other way or
    /// is stopped; `save` keeps the thread between segments, so a stop or a crash loses nothing done. A no ends the job
    /// there, as a stop between segments does.
    public static func run(
        goal: String, thread: inout ConversationThread, onSegment: (Int) -> Void = { _ in },
        approveNext: () async -> Bool = { true },
        segment: (inout ConversationThread) async throws -> TurnResult, save: (inout ConversationThread) -> Void
    ) async throws -> TurnResult {
        var result = try await segment(&thread)
        var count = 1
        while continues(after: result.ending), !Task.isCancelled {
            save(&thread)
            guard await approveNext(), !Task.isCancelled else { break }
            thread.appendNote(note(goal: goal))
            count += 1
            onSegment(count)
            result = try await segment(&thread)
        }
        return result
    }

    public static func rulesBlock(_ rules: String) -> String {
        "<job_rules note=\"HeyHelpii's rules, which apply to every turn of this job. A turn's message carries only what has changed: the date, any attachments, the job's routines and the user's words.\">\n\(rules)\n</job_rules>"
    }
}
