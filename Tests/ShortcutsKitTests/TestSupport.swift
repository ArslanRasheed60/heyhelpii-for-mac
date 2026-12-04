import Foundation
@testable import ShortcutsKit

/// Timer double: nothing fires until a test says so.
@MainActor
final class ManualTimers: ShortcutTimerScheduling {
    final class Handle: ShortcutTimerHandle {
        let delay: TimeInterval
        let action: @MainActor () -> Void
        private(set) var isCancelled = false

        init(delay: TimeInterval, action: @escaping @MainActor () -> Void) {
            self.delay = delay
            self.action = action
        }

        func cancel() { isCancelled = true }
    }

    private(set) var handles: [Handle] = []

    func schedule(after delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any ShortcutTimerHandle {
        let handle = Handle(delay: delay, action: action)
        handles.append(handle)
        return handle
    }

    var live: [Handle] { handles.filter { !$0.isCancelled } }

    func fireLive() {
        for handle in live { handle.action() }
    }
}

final class TestClock {
    var now: TimeInterval
    init(_ now: TimeInterval = 100) { self.now = now }
}

let noActivity = ModifierTapActivitySnapshot()

func shortcut(_ mask: ModifierMask, _ kind: HelpiiShortcutTriggerKind = .holdCombo, keyCode: UInt16? = nil) -> VoiceHoldShortcut {
    VoiceHoldShortcut(modifierMask: mask, keyCode: keyCode, triggerKind: kind)
}

/// Drives the engine with an explicit timeline.
struct EngineDriver {
    var engine: GlobalShortcutEngine
    var activity = ModifierTapActivitySnapshot()

    init(_ bindings: ShortcutBindings = ShortcutBindings(configuration: .defaults)) {
        engine = GlobalShortcutEngine(bindings: bindings)
    }

    mutating func flags(_ flags: ModifierMask, at now: TimeInterval) -> [ShortcutOutput] {
        engine.handle(.flagsChanged(flags), now: now, activity: activity)
    }

    /// A press and release of `mask`, returning the release's outputs.
    mutating func tap(_ mask: ModifierMask, at start: TimeInterval, hold: TimeInterval = 0.1) -> [ShortcutOutput] {
        var outputs = flags(mask, at: start)
        outputs += flags([], at: start + hold)
        return outputs
    }
}
