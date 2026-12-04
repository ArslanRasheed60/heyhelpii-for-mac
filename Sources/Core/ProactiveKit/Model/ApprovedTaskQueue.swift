import Foundation

/// Approval always runs a job in this build, so only labels are live.
public enum ProactiveTaskQueueStatus: Equatable, Sendable {
    case waitingForEarlierTask(isPaused: Bool)
    case ready
    case starting
    case paused
    case waitingForHelpii

    public var statusText: String {
        switch self {
        case .ready: return "Ready to start"
        case .starting: return "Starting"
        case .paused: return "Ready to resume"
        case .waitingForHelpii: return "Up next"
        case .waitingForEarlierTask: return "Queued"
        }
    }

    /// `helpiiName` is the Helpii that owns the running task.
    public func detailText(helpiiName: String) -> String {
        switch self {
        case .ready: return "Approved — starting shortly"
        case .starting: return "Approved — getting started"
        case .paused: return "Approved — saved for later"
        case .waitingForHelpii: return "Starts after \(helpiiName)’s current task"
        case let .waitingForEarlierTask(isPaused):
            return isPaused ? "Pick up the earlier approved task first" : "Queued behind the earlier approved task"
        }
    }

    public var spokenLine: String {
        switch self {
        case .starting, .ready: return "On it."
        case .paused: return "Saved for later."
        case .waitingForEarlierTask, .waitingForHelpii: return "Queued up."
        }
    }

    public var toolStatus: String {
        switch self {
        case .starting, .ready: return "starting"
        case .paused: return "paused"
        case .waitingForEarlierTask, .waitingForHelpii: return "queued"
        }
    }
}

public struct ProactiveSuggestionApprovalResult: Equatable, Sendable {
    public var helpiiSlug: String
    public var helpiiName: String
    public var queueStatus: ProactiveTaskQueueStatus
    /// The launch accepted the job. A refused launch still consumed the card, as in.
    public var launchDispatched: Bool

    public init(helpiiSlug: String, helpiiName: String, queueStatus: ProactiveTaskQueueStatus, launchDispatched: Bool) {
        self.helpiiSlug = helpiiSlug
        self.helpiiName = helpiiName
        self.queueStatus = queueStatus
        self.launchDispatched = launchDispatched
    }
}
