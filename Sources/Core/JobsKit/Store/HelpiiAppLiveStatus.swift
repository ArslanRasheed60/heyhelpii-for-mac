import Foundation

/// A job's state in the first person. A job with no task
/// is idle.
public struct HelpiiAppLiveStatus: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case idle, working, needsYou, finished, failed }

    public var phase: Phase
    public var line: String

    public init(job: HelpiiJob, task: JobTaskSnapshot?) {
        guard let task else {
            self.init(phase: .idle, line: "")
            return
        }
        if task.pendingComputerUseRequest != nil {
            self.init(phase: .needsYou, line: "I need a yes to use your Mac")
        } else if task.requiresExtraEffortApproval {
            self.init(phase: .needsYou, line: "I need your OK to keep going")
        } else {
            switch task.lifecycle {
            case .queued, .running:
                self.init(phase: .working, line: JobText.nonEmpty(task.latestActivityText) ?? JobText.nonEmpty(task.latestThinkingHeading) ?? "Working on it")
            case .completed:
                self.init(phase: .finished, line: JobText.nonEmpty(job.summary) ?? "Done")
            case .interrupted:
                self.init(phase: .failed, line: "Stopped before I finished")
            case .failed:
                self.init(phase: .failed, line: "Something went wrong")
            }
        }
    }

    private init(phase: Phase, line: String) {
        self.phase = phase
        self.line = line
    }
}
