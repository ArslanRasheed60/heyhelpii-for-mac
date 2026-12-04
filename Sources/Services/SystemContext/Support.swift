import Foundation
import CoreGraphics
import os

/// Injected time source. Every loop in this package sleeps through it so tests stay deterministic.
public protocol SystemClock: Sendable {
    func now() -> Date
    func uptime() -> TimeInterval
    func sleep(seconds: Double) async throws
}

public struct LiveSystemClock: SystemClock {
    public init() {}
    public func now() -> Date { Date() }
    public func uptime() -> TimeInterval { ProcessInfo.processInfo.systemUptime }
    public func sleep(seconds: Double) async throws {
        try await ContinuousClock().sleep(for: .seconds(seconds))
    }
}

public typealias ContextLog = @Sendable (_ category: String, _ message: String) -> Void

public enum SystemContextLog {
    public static let subsystem = "com.devfamz.helpii"
    public static let none: ContextLog = { _, _ in }
    public static let live: ContextLog = { category, message in
        Logger(subsystem: subsystem, category: category).log("\(message, privacy: .public)")
    }
}

public protocol MainScheduling {
    @discardableResult func schedule(after seconds: Double, _ work: @escaping @MainActor () -> Void) -> ScheduledWork
}

public final class ScheduledWork {
    private let onCancel: () -> Void
    public init(onCancel: @escaping () -> Void) { self.onCancel = onCancel }
    public func cancel() { onCancel() }
}

public struct LiveMainScheduler: MainScheduling {
    public init() {}
    public func schedule(after seconds: Double, _ work: @escaping @MainActor () -> Void) -> ScheduledWork {
        let item = DispatchWorkItem { MainActor.assumeIsolated { work() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
        return ScheduledWork { item.cancel() }
    }
}

/// One row of `CGWindowListCopyWindowInfo`, keeping "absent" distinct so each rule applies its own default.
public struct WindowListEntry: Equatable, Sendable {
    public var alpha: Double?
    public var layer: Int?
    public var ownerPID: Int32?
    public var ownerName: String?
    public var name: String?
    public var bounds: CGRect?

    public init(alpha: Double? = nil, layer: Int? = nil, ownerPID: Int32? = nil,
                ownerName: String? = nil, name: String? = nil, bounds: CGRect? = nil) {
        self.alpha = alpha
        self.layer = layer
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.name = name
        self.bounds = bounds
    }

    public init(windowInfo info: [String: Any]) {
        alpha = info[kCGWindowAlpha as String] as? Double
        layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue
        ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
        ownerName = info[kCGWindowOwnerName as String] as? String
        name = info[kCGWindowName as String] as? String
        if let dictionary = info[kCGWindowBounds as String] as? NSDictionary {
            bounds = CGRect(dictionaryRepresentation: dictionary)
        }
    }

    /// Alpha rule shared by the meeting and tool predicates: absent reads 1.0.
    var isVisibleByAlpha: Bool { (alpha ?? 1.0) > 0.01 }
}
