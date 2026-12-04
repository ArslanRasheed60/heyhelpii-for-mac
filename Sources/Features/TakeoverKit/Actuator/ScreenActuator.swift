import CoreGraphics
import Foundation

public enum ActuatorTiming {
    public static let moveStepsPerSecond: Double = 60
    public static let moveMinimumSteps = 8
    public static let clickHold: TimeInterval = 0.04
    public static let clickRepeatGap: TimeInterval = 0.07
    public static let modifierSpacing: TimeInterval = 0.012
    public static let dragPressHold: TimeInterval = 0.08
    public static let dragStepPause: TimeInterval = 0.014
    public static let dragReleaseHold: TimeInterval = 0.06
    public static let dragPointsPerStep: Double = 12
    public static let dragSegmentMinimumSteps = 6
    public static let scrollTickPause: TimeInterval = 0.025
    public static let scrollMaximumTicks = 40
    public static let typedKeyHold: TimeInterval = 0.008
    public static let typedCharacterPause: TimeInterval = 0.014
    public static let keypressHold: TimeInterval = 0.03
    public static let keyHoldMinimum: TimeInterval = 0.1
    public static let keyHoldMaximum: TimeInterval = 10
}

/// Cubic ease in-out, `4t³` below 0.5 and `1 − (−2t + 2)³ / 2` from there.
public func cubicEaseInOut(_ t: Double) -> Double {
    if t < 0.5 { return 4 * t * t * t }
    let inverse = -2 * t + 2
    return 1 - inverse * inverse * inverse / 2
}

/// It computes and paces events; `SyntheticEventPosting` decides what happens to them. `sleep` failures from
/// cancellation do not stop a press from being released: a paired down and up always complete.
@MainActor
public final class ScreenActuator {
    private let poster: any SyntheticEventPosting
    private let pointer: any PointerLocating
    private let clock: any TakeoverClock

    public private(set) var isMouseHeld = false

    /// Checked between steps of moves, scrolls and typing so a take-back ends them at once. That is unwanted once the
    /// user has the machine back (recorded deviation).
    public var shouldHalt: @MainActor () -> Bool = { false }

    public init(poster: any SyntheticEventPosting, pointer: any PointerLocating, clock: any TakeoverClock) {
        self.poster = poster
        self.pointer = pointer
        self.clock = clock
    }

    public var pointerLocation: CGPoint { pointer.pointerLocation }

    private func pause(_ seconds: TimeInterval) async {
        try? await clock.sleep(seconds: seconds)
    }

    // MARK: Move

    public nonisolated static func moveSteps(duration: TimeInterval) -> Int {
        max(ActuatorTiming.moveMinimumSteps, Int(duration * ActuatorTiming.moveStepsPerSecond))
    }

    /// Eased move from the current pointer. A held button makes it a left drag.
    public func move(to target: CGPoint, duration: TimeInterval = TakeOverConstants.defaultMoveDuration) async {
        let start = pointer.pointerLocation
        let steps = Self.moveSteps(duration: duration)
        let type: SyntheticMouseEventType = isMouseHeld ? .leftDragged : .moved
        let stepPause = duration / Double(steps)
        for step in 1...steps {
            if shouldHalt() { return }
            let eased = cubicEaseInOut(Double(step) / Double(steps))
            let point = CGPoint(
                x: start.x + (target.x - start.x) * eased,
                y: start.y + (target.y - start.y) * eased)
            poster.post(.mouse(type: type, at: point, button: .left, clickState: nil, flags: nil))
            await pause(stepPause)
        }
    }

    // MARK: Modifiers

    private func withModifiers(_ flags: SyntheticModifierFlags, _ body: (SyntheticModifierFlags) async -> Void) async {
        let active = KeyTable.modifierPressOrder.filter { flags.contains($0.flag) }
        var current: SyntheticModifierFlags = []
        for modifier in active {
            current.insert(modifier.flag)
            poster.post(.flagsChanged(keyCode: modifier.keyCode, isDown: true, flags: current))
            await pause(ActuatorTiming.modifierSpacing)
        }
        await body(current)
        for modifier in active.reversed() {
            current.remove(modifier.flag)
            poster.post(.flagsChanged(keyCode: modifier.keyCode, isDown: false, flags: current))
            await pause(ActuatorTiming.modifierSpacing)
        }
    }

    // MARK: Click

    /// N clicks in place. `clickState` counts up so the system sees a double or triple click.
    public func click(at point: CGPoint, button: SyntheticMouseButton = .left, count: Int = 1, flags: SyntheticModifierFlags = []) async {
        let clicks = max(1, count)
        await withModifiers(flags) { held in
            for index in 1...clicks {
                poster.post(.mouse(type: button.downType, at: point, button: button, clickState: Int64(index), flags: held))
                await pause(ActuatorTiming.clickHold)
                poster.post(.mouse(type: button.upType, at: point, button: button, clickState: Int64(index), flags: held))
                if index < clicks {
                    await pause(ActuatorTiming.clickRepeatGap)
                }
            }
        }
    }

    // MARK: Held button

    /// Changes the held left button at the current pointer. Setting the state it is already in posts nothing. A glide
    /// with the left button held, as the scripted drives drag a slider: the eased move, which drags while held.
    public func glideHeld(to target: CGPoint, duration: TimeInterval) async {
        await move(to: target, duration: duration)
    }

    public func setMouseHeld(_ held: Bool) {
        guard held != isMouseHeld else { return }
        isMouseHeld = held
        poster.post(.mouse(type: held ? .leftDown : .leftUp, at: pointer.pointerLocation, button: .left, clickState: nil, flags: nil))
    }

    public func releaseHeldMouse() {
        if isMouseHeld { setMouseHeld(false) }
    }

    // MARK: Keys

    /// A `+` joined combo: the last part is the key, the rest modifiers. False, with nothing posted, when any part is
    /// unknown.
    public func press(combo: String) async -> Bool {
        var parts = combo.lowercased().split(separator: "+").map(String.init)
        // A combo ending in "+" ("cmd++", or "+" alone) presses the plus key, typed as shift and "=".
        if combo.hasSuffix("+") { parts.append("+") }
        guard var key = parts.popLast() else { return false }
        var flags: SyntheticModifierFlags = []
        if key.count == 1, let base = KeyTable.shiftedSymbols[Character(key)] {
            key = String(base)
            flags.insert(.shift)
        }
        guard let code = KeyTable.keyCodes[key] else { return false }
        for part in parts {
            guard let modifier = KeyTable.modifier(named: part) else { return false }
            flags.insert(modifier)
        }
        await withModifiers(flags) { held in
            poster.post(.key(keyCode: code, isDown: true, flags: held, unicode: nil))
            await pause(ActuatorTiming.keypressHold)
            poster.post(.key(keyCode: code, isDown: false, flags: held, unicode: nil))
        }
        return true
    }

    /// Press, hold for a clamped time, release in reverse.
    public func hold(keys: [String], seconds: Double) async -> Bool {
        var flags: SyntheticModifierFlags = []
        var code: UInt16?
        for raw in keys {
            let key = raw.lowercased()
            if let modifier = KeyTable.modifier(named: key) {
                flags.insert(modifier)
            } else if code == nil, let found = KeyTable.keyCodes[key] {
                code = found
            } else {
                return false
            }
        }
        guard code != nil || !flags.isEmpty else { return false }
        let duration = min(ActuatorTiming.keyHoldMaximum, max(ActuatorTiming.keyHoldMinimum, seconds))
        await withModifiers(flags) { held in
            if let code { poster.post(.key(keyCode: code, isDown: true, flags: held, unicode: nil)) }
            await pause(duration)
            if let code { poster.post(.key(keyCode: code, isDown: false, flags: held, unicode: nil)) }
        }
        return true
    }

    // MARK: Drag

    public nonisolated static func dragSegmentSteps(from start: CGPoint, to end: CGPoint) -> Int {
        let distance = hypot(end.x - start.x, end.y - start.y)
        return max(ActuatorTiming.dragSegmentMinimumSteps, Int(distance / ActuatorTiming.dragPointsPerStep))
    }

    /// Down at the first point, through the path, up at the last. The up always posts.
    public func drag(path: [CGPoint]) async {
        guard let first = path.first, let last = path.last else { return }
        poster.post(.mouse(type: .leftDown, at: first, button: .left, clickState: nil, flags: nil))
        await pause(ActuatorTiming.dragPressHold)
        var previous = first
        for next in path.dropFirst() {
            let steps = Self.dragSegmentSteps(from: previous, to: next)
            for step in 1...steps {
                let t = Double(step) / Double(steps)
                let point = CGPoint(x: previous.x + (next.x - previous.x) * t, y: previous.y + (next.y - previous.y) * t)
                poster.post(.mouse(type: .leftDragged, at: point, button: .left, clickState: nil, flags: nil))
                await pause(ActuatorTiming.dragStepPause)
            }
            previous = next
        }
        await pause(ActuatorTiming.dragReleaseHold)
        poster.post(.mouse(type: .leftUp, at: last, button: .left, clickState: nil, flags: nil))
    }

    // MARK: Scroll

    /// Positive ticks scroll down (wheel −1). One line-unit event per tick.
    public func scroll(ticks: Int) async {
        let wheel: Int32 = ticks > 0 ? -1 : 1
        for _ in 0..<min(abs(ticks), ActuatorTiming.scrollMaximumTicks) {
            if shouldHalt() { return }
            poster.post(.scrollLine(wheelDelta: wheel))
            await pause(ActuatorTiming.scrollTickPause)
        }
    }

    // MARK: Type

    public func type(_ text: String) async {
        for character in text {
            if shouldHalt() { return }
            let key = KeyTable.key(for: character)
            let code = key?.keyCode ?? 0
            let flags: SyntheticModifierFlags = key?.needsShift == true ? .shift : []
            let unicode = Array(String(character).utf16)
            await withModifiers(flags) { held in
                poster.post(.key(keyCode: code, isDown: true, flags: held, unicode: unicode))
                await pause(ActuatorTiming.typedKeyHold)
                poster.post(.key(keyCode: code, isDown: false, flags: held, unicode: unicode))
            }
            await pause(ActuatorTiming.typedCharacterPause)
        }
    }
}
