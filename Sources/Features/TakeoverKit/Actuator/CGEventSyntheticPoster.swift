import CoreGraphics
import Foundation

/// Marks events this app posts so its own monitors and event taps can tell them from the user's.
public enum InputProvenance {
    public static let tag: Int64 = 0x4f48_4344
    public static let field = CGEventField.eventSourceUserData

    public static func mark(_ event: CGEvent) {
        event.setIntegerValueField(field, value: tag)
    }

    public static func isOurs(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(field) == tag
    }
}

/// Builds real `CGEvent`s from `SyntheticEvent`s. Building needs no permission and posts nothing.
public enum CGEventFactory {
    public static func make(_ event: SyntheticEvent) -> CGEvent? {
        let built: CGEvent?
        switch event {
        case .mouse(let type, let point, let button, let clickState, let flags):
            built = CGEvent(
                mouseEventSource: nil,
                mouseType: CGEventType(rawValue: UInt32(type.rawValue)) ?? .null,
                mouseCursorPosition: point,
                mouseButton: CGMouseButton(rawValue: UInt32(button.rawValue)) ?? .left)
            if let clickState { built?.setIntegerValueField(.mouseEventClickState, value: clickState) }
            if let flags { built?.flags = CGEventFlags(rawValue: flags.rawValue) }
        case .flagsChanged(let keyCode, let isDown, let flags):
            built = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: isDown)
            built?.type = .flagsChanged
            built?.flags = CGEventFlags(rawValue: flags.rawValue)
        case .key(let keyCode, let isDown, let flags, let unicode):
            built = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: isDown)
            built?.flags = CGEventFlags(rawValue: flags.rawValue)
            if let unicode, let event = built {
                unicode.withUnsafeBufferPointer { buffer in
                    if let base = buffer.baseAddress {
                        event.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: base)
                    }
                }
            }
        case .scrollLine(let wheelDelta):
            built = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: wheelDelta, wheel2: 0, wheel3: 0)
        }
        if let built { InputProvenance.mark(built) }
        return built
    }
}

/// The real poster: tags and posts at the HID tap, and reads the pointer from an empty event. Requires Accessibility at
/// runtime. Tests use a fake instead.
@MainActor
public final class CGEventSyntheticPoster: SyntheticEventPosting, PointerLocating {
    public init() {}

    public func post(_ event: SyntheticEvent) {
        CGEventFactory.make(event)?.post(tap: .cghidEventTap)
    }

    public var pointerLocation: CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }
}
