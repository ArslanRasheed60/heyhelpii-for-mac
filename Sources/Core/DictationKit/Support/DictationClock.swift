import Dispatch
import Foundation
import os

/// A delayed action that can still be withdrawn.
public protocol DictationWorkItem: AnyObject {
    func cancel()
}

/// All time the dictation state machines see.
@MainActor
public protocol DictationClock: AnyObject {
    var now: Date { get }

    /// Blocks the calling thread.
    func blockingSleep(_ seconds: TimeInterval)

    @discardableResult
    func schedule(after seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) -> any DictationWorkItem
}

public final class MainQueueDictationClock: DictationClock {
    public init() {}

    public var now: Date { Date() }

    public func blockingSleep(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    public func schedule(after seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) -> any DictationWorkItem {
        let item = DispatchWorkItem { MainActor.assumeIsolated { work() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
        return DispatchDictationWorkItem(item)
    }
}

private final class DispatchDictationWorkItem: DictationWorkItem {
    private let item: DispatchWorkItem

    init(_ item: DispatchWorkItem) {
        self.item = item
    }

    func cancel() {
        item.cancel()
    }
}

public typealias DictationLog = (String) -> Void

public enum DictationLogging {
    private static let logger = Logger(subsystem: "com.devfamz.helpii", category: "dictation")

    /// Transcript text never reaches a log line, only lengths and fixed messages.
    public static let system: DictationLog = { message in
        logger.log("\(message, privacy: .public)")
    }
}

extension Date {
    /// Whole milliseconds since `earlier`, floored at zero.
    func milliseconds(since earlier: Date) -> Int {
        max(0, Int((timeIntervalSince(earlier) * 1000).rounded(.down)))
    }
}

extension String {
    var trimmedForDictation: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
