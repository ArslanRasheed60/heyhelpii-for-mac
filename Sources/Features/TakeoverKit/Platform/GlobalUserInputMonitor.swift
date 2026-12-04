import AppKit

/// The take-back's eyes: a global monitor with no local monitor, no tap and no blocking. The user's input still reaches
/// their apps. Events this app posted are skipped by their provenance tag. Requires Accessibility to see other apps'
/// events. Never started by tests.
@MainActor
public final class GlobalUserInputMonitor: UserInputMonitoring {
    public static let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .keyDown, .scrollWheel]

    private var token: Any?

    public init() {}

    public func start(handler: @escaping @MainActor (UserInputKind, CGPoint) -> Void) {
        stop()
        token = NSEvent.addGlobalMonitorForEvents(matching: Self.mask) { event in
            if let cgEvent = event.cgEvent, InputProvenance.isOurs(cgEvent) { return }
            let kind = Self.kind(of: event)
            let location = NSEvent.mouseLocation
            MainActor.assumeIsolated { handler(kind, location) }
        }
    }

    public func stop() {
        if let token { NSEvent.removeMonitor(token) }
        token = nil
    }

    static func kind(of event: NSEvent) -> UserInputKind {
        switch event.type {
        case .mouseMoved: return .mouseMoved
        case .leftMouseDragged: return .leftMouseDragged
        case .leftMouseDown: return .leftMouseDown
        case .rightMouseDown: return .rightMouseDown
        case .keyDown: return .keyDown
        case .scrollWheel: return .scrollWheel(isPassive: !event.momentumPhase.isEmpty || event.phase == .mayBegin)
        default: return .other
        }
    }
}
