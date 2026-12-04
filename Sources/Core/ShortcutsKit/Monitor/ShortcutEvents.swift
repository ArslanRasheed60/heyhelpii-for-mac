import Foundation

/// Event types the monitor receives. Raw values are `CGEventType` and `NSEvent.EventType`.
public enum ShortcutEventKind: UInt32, Hashable, Sendable {
    case leftMouseDown = 1, rightMouseDown = 3, keyDown = 10, keyUp = 11, flagsChanged = 12, otherMouseDown = 25

    public var isMouseDown: Bool { self == .leftMouseDown || self == .rightMouseDown || self == .otherMouseDown }
    public var isKey: Bool { self == .keyDown || self == .keyUp }
}

/// Event masks of the two session taps.
public enum ShortcutTapMasks {
    /// Listen-only shortcut tap: types 12, 1, 3, 25. Global keyDown and keyUp are not in it.
    public static let listenOnlyKinds: [ShortcutEventKind] = [.flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
    public static var listenOnlyMask: UInt64 {
        listenOnlyKinds.reduce(0) { $0 | (UInt64(1) << UInt64($1.rawValue)) }
    }
    /// Consuming interrupt tap: keyDown only.
    public static let interruptTapMask = UInt64(1) << UInt64(ShortcutEventKind.keyDown.rawValue)
}

/// A screen position in AppKit coordinates.
public struct ShortcutPoint: Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    /// Quartz to AppKit with the first screen's height.
    public static func appKit(fromQuartzX x: Double, y: Double, firstScreenHeight: Double) -> ShortcutPoint {
        ShortcutPoint(x: x, y: firstScreenHeight - y)
    }
}

/// One event for the engine, already filtered for the synthetic tag.
public struct ShortcutInputEvent: Hashable, Sendable {
    public var kind: ShortcutEventKind
    public var keyCode: UInt16
    /// Raw modifier flags as delivered.
    public var flags: ModifierMask
    /// Set for mouse events when a location exists.
    public var location: ShortcutPoint?

    public init(kind: ShortcutEventKind, keyCode: UInt16 = 0, flags: ModifierMask = [], location: ShortcutPoint? = nil) {
        self.kind = kind
        self.keyCode = keyCode
        self.flags = flags
        self.location = location
    }

    public static func flagsChanged(_ flags: ModifierMask) -> ShortcutInputEvent {
        ShortcutInputEvent(kind: .flagsChanged, flags: flags)
    }

    public static func keyDown(_ keyCode: UInt16, flags: ModifierMask = []) -> ShortcutInputEvent {
        ShortcutInputEvent(kind: .keyDown, keyCode: keyCode, flags: flags)
    }

    public static func keyUp(_ keyCode: UInt16, flags: ModifierMask = []) -> ShortcutInputEvent {
        ShortcutInputEvent(kind: .keyUp, keyCode: keyCode, flags: flags)
    }
}

/// Any typing or scrolling during a tap disqualifies it, including typing the tap itself never sees.
public struct ModifierTapActivitySnapshot: Hashable, Sendable {
    public var keyDownCount: UInt32
    public var scrollWheelCount: UInt32

    public init(keyDownCount: UInt32 = 0, scrollWheelCount: UInt32 = 0) {
        self.keyDownCount = keyDownCount
        self.scrollWheelCount = scrollWheelCount
    }
}

public enum ShortcutTransition: Int, Hashable, Sendable {
    case none = 0, pressed = 1, released = 2
}

public enum ShortcutOutput: Hashable, Sendable {
    /// +0x58 `shortcutTransitionPublisher`
    case voice(ShortcutTransition)
    /// +0x60 `dictationShortcutTransitionPublisher`
    case dictation(ShortcutTransition)
    /// +0x68 `handsFreeDictationTogglePublisher`
    case handsFreeDictationToggle
    /// +0x70 `optionClickPublisher`
    case optionClick(ShortcutPoint)
    /// +0x78 `mouseDownPublisher`
    case mouseDown(ShortcutPoint)
    /// +0x80 `leftMouseDownPublisher`
    case leftMouseDown(ShortcutPoint)
    /// +0x88 `shiftOptionTapPublisher`
    case shiftOptionTap
    /// +0x90 `textTriggerPressedPublisher`
    case textTriggerPressed
    /// +0x98 `alwaysOnVoiceModeTogglePublisher`.
    case alwaysOnVoiceModeToggle
}

public extension VoiceHoldShortcut {
    /// Adding any extra modifier while holding releases a modifier-only shortcut, and pressing the chord with an extra
    /// modifier never fires it.
    func transition(for event: ShortcutInputEvent, isPressed: Bool) -> ShortcutTransition {
        if let keyCode {
            let flags = event.flags.intersection(.deviceIndependent)
            if event.kind == .keyDown, event.keyCode == keyCode, flags.isSuperset(of: modifierMask), !isPressed { return .pressed }
            if event.kind == .keyUp, event.keyCode == keyCode, isPressed { return .released }
            return .none
        }
        guard event.kind == .flagsChanged else { return .none }
        let managed = event.flags.managedOnly
        let exact = managed == modifierMask.managedOnly && !managed.isEmpty
        if exact, !isPressed { return .pressed }
        if !exact, isPressed { return .released }
        return .none
    }
}
