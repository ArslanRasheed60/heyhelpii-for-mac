import Foundation

/// What the input hold does with one event. Pure, so the tap callback's decisions are testable without a tap.
public enum InputHoldDecision: Sendable, Equatable {
    case pass
    case swallow
    case swallowAndEscape
    case reenableTapAndPass
}

/// `CGEventType` raw values the hold reasons about.
public enum InputHoldEventType {
    public static let leftMouseDown: UInt32 = 1
    public static let leftMouseUp: UInt32 = 2
    public static let rightMouseDown: UInt32 = 3
    public static let rightMouseUp: UInt32 = 4
    public static let leftMouseDragged: UInt32 = 6
    public static let rightMouseDragged: UInt32 = 7
    public static let keyDown: UInt32 = 10
    public static let keyUp: UInt32 = 11
    public static let flagsChanged: UInt32 = 12
    public static let scrollWheel: UInt32 = 22
    public static let otherMouseDown: UInt32 = 25
    public static let otherMouseUp: UInt32 = 26
    public static let otherMouseDragged: UInt32 = 27
    public static let tapDisabledByTimeout: UInt32 = 0xFFFF_FFFE
    public static let tapDisabledByUserInput: UInt32 = 0xFFFF_FFFF

    /// The tap's mask. Mouse movement (5) is deliberately absent: the pointer stays free.
    public static let held: [UInt32] = [
        leftMouseDown, leftMouseUp, rightMouseDown, rightMouseUp, otherMouseDown, otherMouseUp, leftMouseDragged,
        rightMouseDragged, otherMouseDragged, scrollWheel, keyDown, keyUp, flagsChanged,
    ]

    public static var mask: UInt64 {
        held.reduce(UInt64(0)) { $0 | (UInt64(1) << UInt64($1)) }
    }
}

public struct InputHoldEvent: Sendable, Equatable {
    public var type: UInt32
    public var keyCode: UInt16
    public var isOurs: Bool
    /// Device-independent modifier flags of this event, masked.
    public var modifierFlags: UInt64

    public init(type: UInt32, keyCode: UInt16 = 0, isOurs: Bool = false, modifierFlags: UInt64 = 0) {
        self.type = type
        self.keyCode = keyCode
        self.isOurs = isOurs
        self.modifierFlags = modifierFlags
    }
}

public enum InputHoldPolicy {
    /// The modifier bits compared on flagsChanged. This is the five modifiers the actuator itself sets, plus caps lock.
    public static let modifierMask: UInt64 = 0x20000 | 0x40000 | 0x80000 | 0x100000 | 0x800000 | 0x10000

    public static func decide(_ event: InputHoldEvent, lastModifierFlags: UInt64, hasEscapeHandler: Bool) -> InputHoldDecision {
        switch event.type {
        case InputHoldEventType.tapDisabledByTimeout, InputHoldEventType.tapDisabledByUserInput:
            return .reenableTapAndPass
        default:
            break
        }
        if event.isOurs { return .pass }
        if event.type == InputHoldEventType.flagsChanged {
            return (event.modifierFlags & modifierMask) == lastModifierFlags ? .pass : .swallow
        }
        if event.keyCode == KeyTable.escapeKeyCode,
            event.type == InputHoldEventType.keyDown || event.type == InputHoldEventType.keyUp
        {
            return event.type == InputHoldEventType.keyDown && hasEscapeHandler ? .swallowAndEscape : .swallow
        }
        return .swallow
    }
}
