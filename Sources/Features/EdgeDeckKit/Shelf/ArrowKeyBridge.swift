import Foundation

/// Decision part of the global arrow key handling. The event tap itself belongs to the app's
/// CompanionManager+EscapeInterrupt equivalent.
public enum EdgeDeckArrowKey {
    public static let decisionWait: TimeInterval = 0.04

    /// 124 = +1, 123 = -1. nil for other keys or when one of the four modifiers is down.
    public static func step(keyCode: Int64, hasBlockingModifier: Bool) -> Int? {
        guard !hasBlockingModifier else { return nil }
        switch keyCode {
        case 124: return 1
        case 123: return -1
        default: return nil
        }
    }

    /// From the tap's thread: post the decision to main, wait up to 0.04 s. True means swallow the event.
    /// A late or missing answer lets the key pass through.
    public static func consume(
        step: Int,
        wait: TimeInterval = decisionWait,
        postToMain: (@escaping @Sendable () -> Void) -> Void = { work in DispatchQueue.main.async(execute: work) },
        decide: @escaping @Sendable (Int) -> Bool
    ) -> Bool {
        final class Box: @unchecked Sendable {
            let lock = NSLock()
            var value = false
            let semaphore = DispatchSemaphore(value: 0)
        }
        let box = Box()
        postToMain {
            let answer = decide(step)
            box.lock.lock()
            box.value = answer
            box.lock.unlock()
            box.semaphore.signal()
        }
        guard box.semaphore.wait(timeout: .now() + wait) == .success else { return false }
        box.lock.lock()
        defer { box.lock.unlock() }
        return box.value
    }
}
