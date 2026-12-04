import Foundation

/// Lets the agent app set or hide the pointer while not frontmost, through the private `SetsCursorInBackground`
/// connection property. Lazily once; never turned off. The result is advisory.
public final class BackgroundCursorControl: @unchecked Sendable {
    /// The two WindowServer calls, behind a seam so tests never touch them.
    public protocol WindowServer {
        /// nil when the symbols cannot be found.
        func setsCursorInBackground() -> Int32?
    }

    public enum Outcome: Sendable, Equatable {
        case enabled
        case refused(status: Int32)
        case unavailable
    }

    public static let shared = BackgroundCursorControl(windowServer: DynamicWindowServer())

    private let windowServer: any WindowServer
    private let log: @Sendable (String) -> Void
    private let lock = NSLock()
    private var outcome: Outcome?

    public init(windowServer: any WindowServer, log: @escaping @Sendable (String) -> Void = { print($0) }) {
        self.windowServer = windowServer
        self.log = log
    }

    /// Idempotent "ensure enabled". Only the first call reaches the WindowServer.
    @discardableResult
    public func ensureEnabled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let outcome { return outcome == .enabled }
        let result: Outcome
        switch windowServer.setsCursorInBackground() {
        case nil:
            log("Cursor control in the background is not available on this system")
            result = .unavailable
        case 0?:
            result = .enabled
        case let status?:
            log("The WindowServer turned down cursor control in the background (status \(status))")
            result = .refused(status: status)
        }
        outcome = result
        return result == .enabled
    }

    private struct DynamicWindowServer: WindowServer {
        private typealias ConnectionFunction = @convention(c) () -> UInt32
        private typealias SetPropertyFunction = @convention(c) (UInt32, UInt32, CFString, CFTypeRef) -> Int32

        func setsCursorInBackground() -> Int32? {
            let handle = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
            guard let connectionSymbol = dlsym(handle, "_CGSDefaultConnection"),
                let setPropertySymbol = dlsym(handle, "CGSSetConnectionProperty")
            else { return nil }
            let connection = unsafeBitCast(connectionSymbol, to: ConnectionFunction.self)()
            let setProperty = unsafeBitCast(setPropertySymbol, to: SetPropertyFunction.self)
            return setProperty(connection, connection, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
        }
    }
}
