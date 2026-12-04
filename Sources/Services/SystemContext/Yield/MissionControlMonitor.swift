import Foundation

/// Mission Control as the Dock reports it.
public enum MissionControlState: Int, Equatable, Sendable { case closed = 0, open = 1, unknown = 2 }

public enum DockChildIdentifierRead: Equatable, Sendable {
    case identifier(String)
    /// `kAXErrorNoValue` or `kAXErrorAttributeUnsupported`.
    case ignored
    /// Any other AX error, or success with a non-string.
    case failure
}

public enum MissionControlClassifier {
    /// A private Dock detail that may change between macOS versions.
    public static let identifier = "mc"

    /// Nil children stand for not trusted, no Dock, or `AXChildren` failing.
    public static func classify(_ children: [DockChildIdentifierRead]?) -> MissionControlState {
        guard let children else { return .unknown }
        if children.contains(.identifier(identifier)) { return .open }
        return children.contains(.failure) ? .unknown : .closed
    }
}

public protocol MissionControlProbing: Sendable {
    func dockChildren() async -> [DockChildIdentifierRead]?
}

/// Watch begins when an own window loses visibility.
@MainActor
public final class MissionControlMonitor {
    public static let tickSeconds = 0.15
    public static let neverOpenSeconds = 0.75
    public static let closedSeconds = 0.3
    public static let capSeconds = 300.0

    private let probe: MissionControlProbing
    private let yield: SystemWindowPickerYield
    private let clock: SystemClock
    public private(set) var watchTask: Task<Void, Never>?

    public init(probe: MissionControlProbing, yield: SystemWindowPickerYield, clock: SystemClock) {
        self.probe = probe
        self.yield = yield
        self.clock = clock
    }

    /// Call for `NSWindowDidChangeOcclusionState` when `occlusionState` lacks `.visible`.
    public func ownWindowLostVisibility() {
        guard watchTask == nil else { return }
        watchTask = Task { @MainActor [weak self] in await self?.run() }
    }

    private func run() async {
        let start = clock.now()
        var wasOpen = false
        var closedSince: Date?
        while true {
            let state = MissionControlClassifier.classify(await probe.dockChildren())
            let now = clock.now()
            switch state {
            case .open:
                wasOpen = true
                closedSince = nil
                yield.set(true, reason: .missionControl)
            case .closed:
                closedSince = closedSince ?? now
            case .unknown:
                closedSince = nil
            }
            let elapsed = now.timeIntervalSince(start)
            if !wasOpen && elapsed >= Self.neverOpenSeconds { break }
            if wasOpen, let closedSince, now.timeIntervalSince(closedSince) >= Self.closedSeconds { break }
            if elapsed >= Self.capSeconds { break }
            try? await clock.sleep(seconds: Self.tickSeconds)
        }
        watchTask = nil
        yield.set(false, reason: .missionControl)
    }
}
