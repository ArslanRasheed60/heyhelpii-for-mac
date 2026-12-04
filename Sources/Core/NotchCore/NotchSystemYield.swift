import CoreGraphics
import Foundation

public struct HelpiiSystemWindowPickerYield: Equatable, Sendable {
    public enum Reason: Int, Hashable, Sendable, CaseIterable {
        case windowPicker = 0
        case missionControl = 1
    }

    public private(set) var reasons: Set<Reason> = []

    public init() {}

    public var isAny: Bool { !reasons.isEmpty }
    public var isWindowPicker: Bool { reasons.contains(.windowPicker) }

    /// True when the set changed; the host logs and posts `helpiiSystemWindowPickerYieldDidChange`.
    @discardableResult
    public mutating func set(_ reason: Reason, active: Bool) -> Bool {
        if active {
            return reasons.insert(reason).inserted
        }
        return reasons.remove(reason) != nil
    }
}

/// One step of a poll loop: wait and poll again, or stop and turn the yield off.
public enum NotchSystemWatchStep: Equatable, Sendable {
    case pollAgain(after: TimeInterval)
    case stop
}

/// Window picker watch. The monitor is started by capture key paths. What a pass sees comes from SystemContext's
/// `CaptureUIAnalyzer`.
public struct HelpiiSystemWindowPickerWatch: Equatable, Sendable {
    public static let pollInterval: TimeInterval = 0.1
    public static let neverSeenTimeout: TimeInterval = 3.0
    public static let goneGrace: TimeInterval = 0.3
    public static let maximumDuration: TimeInterval = 600

    public private(set) var startedAt: Date
    public private(set) var lastSeenAt: Date?

    public init(startedAt: Date) {
        self.startedAt = startedAt
    }

    /// A start during a running watch only extends its windows; what it has seen stays.
    public mutating func restart(at now: Date) { startedAt = now }

    /// One pass. `yieldOn` turns the `windowPicker` reason on, and only the finish turns it off; `.stop` means that finish.
    public mutating func observe(present: Bool, picker: Bool, now: Date) -> (step: NotchSystemWatchStep, yieldOn: Bool) {
        if present { lastSeenAt = now }
        let done: Bool
        if let lastSeenAt {
            done = now.timeIntervalSince(lastSeenAt) >= Self.goneGrace
        } else {
            done = now.timeIntervalSince(startedAt) >= Self.neverSeenTimeout
        }
        let expired = now.timeIntervalSince(startedAt) >= Self.maximumDuration
        return (done || expired ? .stop : .pollAgain(after: Self.pollInterval), picker)
    }
}

/// Mission Control watch. Needs Accessibility, so it belongs in the batched pass.
public struct HelpiiMissionControlWatch: Equatable, Sendable {
    public static let pollInterval: TimeInterval = 0.15
    public static let neverOpenTimeout: TimeInterval = 0.75
    public static let closedGrace: TimeInterval = 0.3
    public static let maximumDuration: TimeInterval = 300
    /// `AXIdentifier` of the Dock child that marks Mission Control.
    public static let dockChildIdentifier = "mc"
    public static let dockBundleIdentifier = "com.apple.dock"
    public static let axTimeout: TimeInterval = 0.25

    /// Raw values of the probe result: unknown (2) when AX is unavailable or a child read errors.
    public enum ProbeState: Int, Hashable, Sendable {
        case closed = 0
        case open = 1
        case unknown = 2
    }

    public let startedAt: Date
    public private(set) var hasBeenOpen = false
    public private(set) var closedSince: Date?

    public init(startedAt: Date) {
        self.startedAt = startedAt
    }

    /// State from the Dock's child identifiers, or `.unknown` when any read failed.
    public static func probeState(dockChildIdentifiers: [String?]?) -> ProbeState {
        guard let identifiers = dockChildIdentifiers else { return .unknown }
        return identifiers.contains(dockChildIdentifier) ? .open : .closed
    }

    /// One pass. `yieldOn` asks for the `missionControl` reason; `.stop` means turn it off.
    public mutating func observe(_ state: ProbeState, now: Date) -> (step: NotchSystemWatchStep, yieldOn: Bool) {
        var yieldOn = false
        switch state {
        case .open:
            hasBeenOpen = true
            closedSince = nil
            yieldOn = true
        case .closed:
            if closedSince == nil { closedSince = now }
        case .unknown:
            closedSince = nil
        }
        if !hasBeenOpen {
            if now.timeIntervalSince(startedAt) >= Self.neverOpenTimeout { return (.stop, yieldOn) }
        } else if let closedSince, now.timeIntervalSince(closedSince) >= Self.closedGrace {
            return (.stop, yieldOn)
        }
        if now.timeIntervalSince(startedAt) >= Self.maximumDuration { return (.stop, yieldOn) }
        return (.pollAgain(after: Self.pollInterval), yieldOn)
    }
}

/// `HelpiiWindowCapturePolicy.Role`, kept here because the notch role is `ambientChrome`.
public enum HelpiiWindowCaptureRole: Int, Hashable, Sendable, CaseIterable {
    case ambientChrome = 0
    case cursorChromeHiddenFromOwnCapture = 1
    case standalonePanel = 2
}
