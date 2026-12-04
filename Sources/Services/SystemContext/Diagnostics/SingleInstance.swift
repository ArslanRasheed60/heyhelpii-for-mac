import Foundation

/// First statement of `applicationDidFinishLaunching`: when true call `NSApp.terminate(nil)` and run nothing else. The
/// second copy shows nothing and forwards nothing.
public enum SingleInstanceGuard {
    public struct Instance: Equatable, Sendable {
        public var processIdentifier: Int32
        public var isTerminated: Bool
        public init(processIdentifier: Int32, isTerminated: Bool) {
            self.processIdentifier = processIdentifier
            self.isTerminated = isTerminated
        }
    }

    public static func anotherInstanceIsRunning(bundleIdentifier: String?, ownPID: Int32,
                                                running: (String) -> [Instance]) -> Bool {
        guard let bundleIdentifier else { return false }
        return running(bundleIdentifier).contains { $0.processIdentifier != ownPID && !$0.isTerminated }
    }
}
