import CoreGraphics
import Foundation

/// All items of the pasteboard, by type.
public struct DictationPasteboardSnapshot: Sendable, Equatable {
    public var items: [[String: Data]]

    public init(items: [[String: Data]] = []) {
        self.items = items
    }
}

public enum DictationPasteboardMarker {
    public static let source = "org.nspasteboard.source"
    public static let transient = "org.nspasteboard.TransientType"
    public static let concealed = "org.nspasteboard.ConcealedType"
}

public protocol DictationPasteboard: AnyObject {
    var changeCount: Int { get }
    func snapshot() -> DictationPasteboardSnapshot
    /// Clears the pasteboard and writes the snapshot back, whatever it holds now.
    func restore(_ snapshot: DictationPasteboardSnapshot)
    /// Clears, then writes one item: the string, `org.nspasteboard.source`, and with markers the transient and
    /// concealed types set to empty.
    func writeText(_ text: String, source: String, withMarkers: Bool) -> Bool
    /// The dictation clipboard fallback: `clearContents`, then `setString`.
    func copyPlainText(_ text: String)
}

public protocol DictationKeyEvents: AnyObject {
    /// `CGEventSourceCreate(-1)`. False when no source could be created.
    func makeEventSource() -> Bool
    /// The V key for the current layout, through TIS and `UCKeyTranslate`, or `DictationPastePrimitive.fallbackVKey`.
    func pasteKeyCode() -> UInt16
    func postKey(_ keyCode: UInt16, flags: UInt64, isDown: Bool, toPid pid: Int32)
    /// One character as unicode key down and up.
    func postUnicodeCharacter(_ character: Character, toPid pid: Int32)
    /// Mouse down and up at a top-left-origin point.
    func postMouseClick(at point: CGPoint, toPid pid: Int32)
    /// `IsSecureEventInputEnabled` or `IsSecureEventInput` through `dlopen`.
    func isSecureEventInputActive() -> Bool
}

/// Reads a field's text. The completion runs on the main actor.
@MainActor
public protocol DictationFieldReading: AnyObject {
    func readValue(of element: any DictationAXElement, limit: Int?, completion: @escaping @MainActor (String?) -> Void)
}

public enum DictationFieldValue {
    /// `AXNumberOfCharacters` first, so an enormous value is not fetched.
    public static func read(_ element: any DictationAXElement, limit: Int?) -> String? {
        element.setMessagingTimeout(DictationAXTimeout.standard)
        if let limit, let count = element.intValue(DictationAXAttribute.numberOfCharacters), count > limit { return nil }
        guard let value = element.stringValue(DictationAXAttribute.value) else { return nil }
        if let limit, value.count > limit { return nil }
        return value
    }
}

/// Reads on the main thread. The system target's reader moves the read to a utility queue.
public final class InlineDictationFieldReader: DictationFieldReading {
    public init() {}

    public func readValue(of element: any DictationAXElement, limit: Int?, completion: @escaping @MainActor (String?) -> Void) {
        completion(DictationFieldValue.read(element, limit: limit))
    }
}
