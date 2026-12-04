import Carbon.HIToolbox
import CoreGraphics
import DictationKit
import Darwin
import Foundation

/// Key and mouse events posted to one process.
public final class SystemDictationKeyEvents: DictationKeyEvents {
    /// The shortcut monitor ignores events carrying it.
    public static let ownEventTag: Int64 = 0x4f484344

    private var source: CGEventSource?

    public init() {}

    public func makeEventSource() -> Bool {
        source = CGEventSource(stateID: .privateState)
        return source != nil
    }

    public func pasteKeyCode() -> UInt16 {
        let fallback = DictationPastePrimitive.fallbackVKey
        guard let inputSource = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let layoutData = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData) else { return fallback }
        let data = Unmanaged<CFData>.fromOpaque(layoutData).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes -> UInt16 in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return fallback }
            for keyCode in UInt16(0)..<128 {
                var deadKeyState: UInt32 = 0
                var length = 0
                var characters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    layout,
                    keyCode,
                    UInt16(kUCKeyActionDisplay),
                    0,
                    UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysBit),
                    &deadKeyState,
                    characters.count,
                    &length,
                    &characters
                )
                if status == noErr, length == 1, characters[0] == 0x76 || characters[0] == 0x56 {
                    return keyCode
                }
            }
            return fallback
        }
    }

    public func postKey(_ keyCode: UInt16, flags: UInt64, isDown: Bool, toPid pid: Int32) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: isDown) else { return }
        event.flags = CGEventFlags(rawValue: flags)
        post(event, toPid: pid)
    }

    public func postUnicodeCharacter(_ character: Character, toPid pid: Int32) {
        let units = Array(String(character).utf16)
        for isDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: isDown) else { continue }
            event.flags = []
            units.withUnsafeBufferPointer {
                event.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress)
            }
            post(event, toPid: pid)
        }
    }

    public func postMouseClick(at point: CGPoint, toPid pid: Int32) {
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else { continue }
            post(event, toPid: pid)
        }
    }

    public func isSecureEventInputActive() -> Bool {
        guard let check = Self.secureInputCheck else { return true }
        return check() != 0
    }

    private func post(_ event: CGEvent, toPid pid: Int32) {
        event.setIntegerValueField(.eventSourceUserData, value: Self.ownEventTag)
        event.postToPid(pid)
    }

    private static let secureInputCheck: (@convention(c) () -> UInt8)? = {
        let path = "/System/Library/Frameworks/Carbon.framework/Frameworks/HIToolbox.framework/HIToolbox"
        guard let handle = dlopen(path, RTLD_LAZY) else { return nil }
        for name in ["IsSecureEventInputEnabled", "IsSecureEventInput"] {
            if let symbol = dlsym(handle, name) {
                return unsafeBitCast(symbol, to: (@convention(c) () -> UInt8).self)
            }
        }
        return nil
    }()
}
