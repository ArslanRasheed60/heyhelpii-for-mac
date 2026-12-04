import Foundation
import Testing
@testable import ShortcutsKit

struct InterruptKeyPolicyTests {
    private let policy = InterruptKeyPolicy()
    private let command = UInt64(ModifierMask.command.rawValue)
    private let shift = UInt64(ModifierMask.shift.rawValue)
    private let control = UInt64(ModifierMask.control.rawValue)
    private let option = UInt64(ModifierMask.option.rawValue)
    private let function = UInt64(ModifierMask.function.rawValue)

    @Test func escapeRoutesWhateverTheModifiers() {
        #expect(policy.route(InterruptKeyEvent(keyCode: 53)) == .escape)
        #expect(policy.route(InterruptKeyEvent(keyCode: 53, flags: command | shift | option | control)) == .escape)
    }

    @Test func arrowsRouteWithDirectionOnlyWithoutTheFourModifiers() {
        #expect(policy.route(InterruptKeyEvent(keyCode: 124)) == .arrow(direction: 1))
        #expect(policy.route(InterruptKeyEvent(keyCode: 123)) == .arrow(direction: -1))
        for modifier in [command, control, option, shift] {
            #expect(policy.route(InterruptKeyEvent(keyCode: 124, flags: modifier)) == .passThrough)
        }
        // Arrow keys carry the function flag on their own.
        #expect(policy.route(InterruptKeyEvent(keyCode: 123, flags: function)) == .arrow(direction: -1))
        #expect(policy.route(InterruptKeyEvent(keyCode: 125)) == .passThrough)
        #expect(policy.route(InterruptKeyEvent(keyCode: 126)) == .passThrough)
    }

    @Test func screenshotChordRoutesOnlyForFourAndFive() {
        let chord = command | shift
        #expect(policy.route(InterruptKeyEvent(keyCode: 21, flags: chord)) == .screenshotShortcut)
        #expect(policy.route(InterruptKeyEvent(keyCode: 23, flags: chord)) == .screenshotShortcut)
        #expect(policy.route(InterruptKeyEvent(keyCode: 20, flags: chord)) == .passThrough)
        // Control is not part of the test (Cmd+Ctrl+Shift+4 copies to the clipboard).
        #expect(policy.route(InterruptKeyEvent(keyCode: 21, flags: chord | control)) == .screenshotShortcut)
    }

    @Test func screenshotChordRefusals() {
        let chord = command | shift
        #expect(policy.route(InterruptKeyEvent(keyCode: 21, flags: command)) == .passThrough)
        #expect(policy.route(InterruptKeyEvent(keyCode: 21, flags: shift)) == .passThrough)
        #expect(policy.route(InterruptKeyEvent(keyCode: 21, flags: chord | option)) == .passThrough)
        #expect(policy.route(InterruptKeyEvent(keyCode: 21, flags: chord | function)) == .passThrough)
        #expect(policy.route(InterruptKeyEvent(keyCode: 21, flags: chord, autorepeat: 1)) == .passThrough)
    }

    @Test func eventsCarryingTheSyntheticTagAlwaysPass() {
        let tag = SyntheticEventTag.appDefault
        #expect(policy.route(InterruptKeyEvent(keyCode: 53, sourceUserData: tag)) == .passThrough)
        #expect(policy.route(InterruptKeyEvent(keyCode: 124, sourceUserData: tag)) == .passThrough)
        #expect(policy.route(InterruptKeyEvent(keyCode: 21, flags: command | shift, sourceUserData: tag)) == .passThrough)
        #expect(policy.route(InterruptKeyEvent(keyCode: 53, sourceUserData: tag + 1)) == .escape)
    }

    @Test func theTagIsConfigurableAndHasItsOwnDefault() {
        #expect(SyntheticEventTag.appDefault == 0x4F484344)
        let custom = InterruptKeyPolicy(syntheticEventTag: 7)
        #expect(custom.route(InterruptKeyEvent(keyCode: 53, sourceUserData: 7)) == .passThrough)
    }

    @Test func otherKeysPass() {
        #expect(policy.route(InterruptKeyEvent(keyCode: 0)) == .passThrough)
    }

    @Test func tapDisabledEventTypesAreBothRecognized() {
        #expect(TapDisabledEventType.contains(0xFFFFFFFE))
        #expect(TapDisabledEventType.contains(0xFFFFFFFF))
        #expect(!TapDisabledEventType.contains(10))
    }
}

struct TimedMainDecisionTests {
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() {
            lock.lock()
            value = true
            lock.unlock()
        }
        var isSet: Bool {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    /// Returns each value in turn, the last one forever.
    private final class ScriptedClock: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [TimeInterval]
        init(_ values: [TimeInterval]) { self.values = values }
        func next() -> TimeInterval {
            lock.lock()
            defer { lock.unlock() }
            return values.count > 1 ? values.removeFirst() : values[0]
        }
    }

    @Test func theLimitIsFortyMilliseconds() {
        #expect(ShortcutTiming.interruptDecisionTimeout == 0.04)
    }

    @Test func aPromptDecisionIsReturned() {
        let decision = TimedMainDecision(schedule: { $0() })
        #expect(decision.decide { true })
        #expect(!decision.decide { false })
    }

    @Test func runningLateSkipsTheDecisionEntirely() {
        let clock = ScriptedClock([0, 0.041])
        let decision = TimedMainDecision(now: { clock.next() }, schedule: { $0() })
        let ran = Flag()
        let result = decision.decide {
            ran.set()
            return true
        }
        #expect(!result)
        #expect(!ran.isSet)
    }

    @Test func runningExactlyAtTheLimitStillDecides() {
        let clock = ScriptedClock([0, 0.04])
        let decision = TimedMainDecision(now: { clock.next() }, schedule: { $0() })
        #expect(decision.decide { true })
    }

    @Test func aMainThreadThatNeverRespondsLetsTheEventPass() {
        let decision = TimedMainDecision(schedule: { _ in })
        #expect(!decision.decide { true })
    }

    @Test func anAnswerArrivingAfterTheWaitIsIgnored() async {
        let gate = DispatchSemaphore(value: 0)
        let ran = Flag()
        let decision = TimedMainDecision(schedule: { work in
            DispatchQueue.global().async {
                gate.wait()
                work()
                ran.set()
            }
        })
        #expect(!decision.decide { true })
        gate.signal()
        // The late answer finishes without disturbing anything.
        while !ran.isSet { await Task.yield() }
    }
}

struct ShortcutTapLifecycleTests {
    @Test func tapsRunOnlyWithAccessibilityAndOutsideSecureCommerce() {
        #expect(ShortcutTapLifecycle.shouldRunTaps(accessibilityGranted: true, secureCommerceModeActive: false))
        #expect(!ShortcutTapLifecycle.shouldRunTaps(accessibilityGranted: false, secureCommerceModeActive: false))
        #expect(!ShortcutTapLifecycle.shouldRunTaps(accessibilityGranted: true, secureCommerceModeActive: true))
        #expect(!ShortcutTapLifecycle.shouldRunTaps(accessibilityGranted: false, secureCommerceModeActive: true))
    }
}

struct DeckArrowKeyRuleTests {
    private func outcome(
        metrics: Bool = true, open: Bool = true, peek: Bool = true, windows: Int = 3, index: Int = 1, direction: Int
    ) -> DeckArrowKeyRule.Outcome {
        DeckArrowKeyRule.outcome(
            hasTopArcMetrics: metrics, isOpen: open, isPeekShowing: peek, windowCount: windows, currentIndex: index, direction: direction
        )
    }

    @Test func eachPreconditionIsRequired() {
        #expect(outcome(metrics: false, direction: 1) == .notHandled)
        #expect(outcome(open: false, direction: 1) == .notHandled)
        #expect(outcome(peek: false, direction: 1) == .notHandled)
        #expect(outcome(windows: 1, index: 0, direction: 1) == .notHandled)
    }

    @Test func aStepTurnsTheDeck() {
        #expect(outcome(direction: 1) == .handled(turnTo: 2))
        #expect(outcome(direction: -1) == .handled(turnTo: 0))
    }

    @Test func atAnEndTheKeyIsStillConsumedWithoutATurn() {
        #expect(outcome(index: 2, direction: 1) == .handled(turnTo: nil))
        #expect(outcome(index: 0, direction: -1) == .handled(turnTo: nil))
    }
}
