import Foundation

/// The in-flight flags of `CompanionManager` for one follow-up and their transition table.
public struct GuidedFollowUpState: Sendable, Equatable {
    public private(set) var isInFlight = false
    public private(set) var requestID: UUID?
    public private(set) var userActedWhileInFlight = false
    public private(set) var ignoreUserActivityUntil: Date?
    public private(set) var didRefreshForUserActivity = false
    public private(set) var shouldFinishQuietly = false
    public private(set) var quietExitReason: String?
    public private(set) var sourceApplicationBundleIdentifier: String?
    public private(set) var lastUserActivityAt: Date?

    public init() {}

    public enum ClickActivity: Sendable, Equatable {
        case notInFlight
        case ignoredDuringGrace(remaining: TimeInterval)
        case consumedAfterQuietExit
        case coalescedAfterRefresh
        case coalescedWhileWaiting
        case noted
    }

    public enum PassiveExit: Sendable, Equatable {
        case notInFlight
        case ignoredDuringGrace
        case finishingQuietly
    }

    /// Steps 4, 6, 7
    public mutating func begin(requestID: UUID, sourceApplication: String?, now: Date) {
        self = GuidedFollowUpState()
        isInFlight = true
        self.requestID = requestID
        sourceApplicationBundleIdentifier = sourceApplication
        ignoreUserActivityUntil = now.addingTimeInterval(GuidanceConstants.postTargetGrace)
    }

    public mutating func finish() {
        isInFlight = false
    }

    private func graceRemaining(_ now: Date) -> TimeInterval? {
        guard let until = ignoreUserActivityUntil else { return nil }
        let remaining = until.timeIntervalSince(now)
        return remaining > 0 ? remaining : nil
    }

    public mutating func noteClickActivity(now: Date) -> ClickActivity {
        guard isInFlight else { return .notInFlight }
        if let remaining = graceRemaining(now) { return .ignoredDuringGrace(remaining: remaining) }
        if shouldFinishQuietly { return .consumedAfterQuietExit }
        if didRefreshForUserActivity { return .coalescedAfterRefresh }
        if userActedWhileInFlight { return .coalescedWhileWaiting }
        userActedWhileInFlight = true
        lastUserActivityAt = now
        return .noted
    }

    public mutating func passiveExit(reason: String, now: Date) -> PassiveExit {
        guard isInFlight else { return .notInFlight }
        if graceRemaining(now) != nil { return .ignoredDuringGrace }
        shouldFinishQuietly = true
        quietExitReason = reason
        userActedWhileInFlight = false
        return .finishingQuietly
    }

    public mutating func takeRefreshIfDue() -> Bool {
        guard userActedWhileInFlight, !didRefreshForUserActivity else { return false }
        didRefreshForUserActivity = true
        userActedWhileInFlight = false
        return true
    }

    /// The drawing variant re-asks instead of leaving; the flag must fall or the next stage would quit.
    public mutating func clearQuietExit() {
        shouldFinishQuietly = false
        quietExitReason = nil
    }

    /// True when the user acted at any point of this request, including one already refreshed for.
    public var userActed: Bool { userActedWhileInFlight || didRefreshForUserActivity }
}
