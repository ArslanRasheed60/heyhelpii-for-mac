import Foundation

/// Rail phase and card copy.
public enum JobRail {
    /// `task` is the active task for the job, else the one for its thread.
    public static func phase(job: HelpiiJob, task: JobTaskSnapshot?) -> HelpiiJobRailPhase {
        guard let task else {
            if job.waitingStep != nil && job.outcome == .done { return .needsYou }
            switch job.outcome {
            case .working: return .working
            case .done: return .done
            case .failed: return .failed
            case .stopped: return .stopped
            }
        }
        if task.pendingComputerUseRequest != nil || task.requiresExtraEffortApproval { return .needsYou }
        if task.lifecycle.isTerminal && (task.pendingUserStep != nil || job.waitingStep != nil) { return .needsYou }
        switch task.lifecycle {
        case .queued: return .queued
        case .running: return .working
        case .completed: return .done
        case .failed: return .failed
        case .interrupted: return .stopped
        }
    }

    /// A Helpii's turn has a task and no job, so only `phase(job:task:)`'s task half applies.
    public static func phase(task: JobTaskSnapshot) -> HelpiiJobRailPhase {
        if task.pendingComputerUseRequest != nil || task.requiresExtraEffortApproval || task.pendingUserStep != nil { return .needsYou }
        switch task.lifecycle {
        case .queued: return .queued
        case .running: return .working
        case .completed: return .done
        case .failed: return .failed
        case .interrupted: return .stopped
        }
    }

    public static func subtitle(job: HelpiiJob, phase: HelpiiJobRailPhase, task: JobTaskSnapshot?) -> String {
        switch phase {
        case .queued:
            return JobCopy.gettingStarted
        case .working:
            return JobText.nonEmpty(task?.latestActivityText) ?? JobText.nonEmpty(task?.latestThinkingHeading) ?? JobCopy.workingOnIt
        case .needsYou:
            if let request = JobText.nonEmpty(task?.pendingComputerUseRequest) { return JobCopy.oneStepOnYourMac + request }
            return JobCopy.needsMoreMessages
        case .done:
            return JobText.nonEmpty(job.summary) ?? JobCopy.done
        case .failed:
            return JobText.nonEmpty(job.summary) ?? JobText.nonEmpty(task?.failureSummary) ?? JobCopy.somethingWentWrong
        case .stopped:
            return JobText.nonEmpty(job.summary) ?? JobCopy.stoppedBeforeFinished
        }
    }

    /// State words for the voice brain and find_jobs.
    public static func stateWords(job: HelpiiJob, task: JobTaskSnapshot?) -> String {
        if job.isOffered { return "offered, not started" }
        switch phase(job: job, task: task) {
        case .queued: return "starting"
        case .working: return "working now"
        case .needsYou: return "waiting on the user"
        case .done: return "done"
        case .failed: return "failed"
        case .stopped: return "stopped"
        }
    }
}

public enum JobCopy {
    public static let gettingStarted = "Getting started…"
    public static let workingOnIt = "Working on it"
    public static let oneStepOnYourMac = "One step on your Mac: "
    public static let needsMoreMessages = "More agent messages needed to continue."
    public static let done = "Done."
    public static let somethingWentWrong = "Something went wrong."
    public static let stoppedBeforeFinished = "Stopped before it finished."
    public static let stoppedByYou = "Stopped by you."
    public static let folderUnavailable = "This job's folder couldn't be opened. Try again when it's available."
    public static let stillWorking = "This job is still busy with its current task."
    public static let cannotResume = "HeyHelpii couldn't pick this task back up. Start a new agent task instead."
    public static let runNoLongerActive = "This agent run has ended."
    public static let reviewAttachedFiles = "Look over the attached files and act on them."
    public static let requiresExtraEffort = "This task needs extra effort"
    public static let updateRequired = "HeyHelpii needs an update before Agent Mode works again."
    public static let outOfTokens = "Oops, no tokens left! Top up HeyHelpii to keep going."
    public static let agentsStopped = "Agents stopped working. Contact HeyHelpii support."
    public static let keepingGoing = "Keeping the agent going..."
    public static let keepGoing = "Keep going."
    public static let reconnecting = "Reconnecting..."
    public static let untitledThread = "Untitled agent thread"
    public static let agentTask = "HeyHelpii Agent Task"
    public static let retryVisibleAsk = "Try the task you were on again and see it through."
    public static let agentThreadCancelled = "Agent thread was cancelled."
    public static let taskCancelled = "HeyHelpii's agent task was cancelled."
    public static let earlyCancel = "Agent cancelled. It won't use up your quota."
    public static let noActiveTurnToSteer = "There was no running turn to steer."
    public static let cannotTakeMessage = "This agent is busy and can't receive messages. Resend once it's done."

    /// Task status display.
    public enum TaskStatus {
        public static let running = "Running"
        public static let needsAYes = "Needs a yes"
        public static let failed = "Failed"
        public static let interrupted = "Interrupted"
        public static let paused = "Paused"
    }

    /// Returns nil when the message should be shown as is.
    public static func classifiedFailure(_ message: String) -> String? {
        let lowered = message.lowercased()
        if lowered.contains("app_update_required") || lowered.contains("please update helpii") { return updateRequired }
        if lowered.contains("agent_turn_lease_required") { return updateRequired }
        if lowered.contains("agent_extra_effort_required") || lowered.contains("this task needs extra effort") { return requiresExtraEffort }
        if lowered.contains("helpii_openai_backend_key_invalid") || lowered.contains("helpii_upstream_auth_error") || lowered.contains("openai backend key is invalid") { return agentsStopped }
        return nil
    }
}

/// A finished one still counts as working while its result report is being presented; idle, failed and stopped ones
/// count for nothing. There is no third count.
public enum HomeStatusCount {
    public struct Entry: Equatable, Sendable {
        public var phase: HelpiiJobRailPhase
        public var isPresentingReport: Bool

        public init(phase: HelpiiJobRailPhase, isPresentingReport: Bool = false) {
            self.phase = phase
            self.isPresentingReport = isPresentingReport
        }
    }

    public static func counts(helpiis: [Entry], jobs: [Entry]) -> (working: Int, needsYou: Int) {
        var working = 0
        var needsYou = 0
        for entry in helpiis + jobs {
            switch entry.phase {
            case .queued, .working: working += 1
            case .needsYou: needsYou += 1
            case .done: if entry.isPresentingReport { working += 1 }
            case .failed, .stopped: break
            }
        }
        return (working, needsYou)
    }
}
