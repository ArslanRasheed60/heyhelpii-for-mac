import CoreGraphics
import Foundation

public enum DictationTypedDeliveryOutcome: Sendable, Equatable {
    case typed(targetAppName: String)
    case failed(reason: String)
    case copiedToClipboard
    /// No path in the delivery tree was seen producing the next two; kept for callers that map it.
    case refusedAccessibilityPermission
    case refusedSecureField
    case refusedAddressBar
    case refusedNoTextInput
    case refusedSendKeyDetected

    /// A refusal at the point stops the delivery; a failure there falls through to the focused field or the clipboard.
    var endsDelivery: Bool {
        switch self {
        case .typed, .refusedSecureField, .refusedAddressBar: true
        default: false
        }
    }
}

/// One screenshot and the display it shows. Pixels and points, the frame in AppKit coordinates.
public struct DictationScreenCapture: Sendable, Equatable {
    public var imageWidth: Double
    public var imageHeight: Double
    public var displayWidth: Double
    public var displayHeight: Double
    public var frame: CGRect

    public init(imageWidth: Double, imageHeight: Double, displayWidth: Double, displayHeight: Double, frame: CGRect) {
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.displayWidth = displayWidth
        self.displayHeight = displayHeight
        self.frame = frame
    }

    /// The capture's 1-based screen index, else the first screen.
    public static func select(from captures: [DictationScreenCapture], screenIndex: Int?) -> DictationScreenCapture? {
        if let screenIndex, captures.indices.contains(screenIndex - 1) { return captures[screenIndex - 1] }
        return captures.first
    }

    /// Screenshot pixels to top-left-origin screen points, or nil outside the image.
    public func screenPoint(forImagePoint point: CGPoint, firstScreenMaxY: CGFloat) -> CGPoint? {
        guard point.x >= 0, point.y >= 0, point.x <= imageWidth, point.y <= imageHeight else { return nil }
        let x = point.x * (displayWidth / imageWidth) + frame.origin.x
        let appKitY = (displayHeight - point.y * (displayHeight / imageHeight)) + frame.origin.y
        return CGPoint(x: x, y: firstScreenMaxY - appKitY)
    }
}

public enum DictationCoordinateResolution {
    case success(element: any DictationAXElement, point: CGPoint)
    case noUsableInputAtPoint(point: CGPoint)
    case unresolvable
}

/// Typed delivery for assistant actions, not used by dictation.
@MainActor
public final class DictationTypedDelivery {
    public nonisolated static let fieldInset: CGFloat = -6
    public static let activationSettle: TimeInterval = 0.05
    public static let pasteboardRestoreDelay: TimeInterval = 0.8
    public static let returnKeyCode: UInt16 = 0x24
    public static let tabKeyCode: UInt16 = 0x30

    public static let cannotResolvePID = "Could not resolve target PID."
    public static let cannotCreateEventSource = "Unable to create a CGEventSource."
    public static let cannotWriteMultiline = "Unable to put the multiline text on the pasteboard."
    public static let cannotTypeOrCopy = "Typing failed and so did copying to the clipboard."

    private let accessibility: any DictationAccessibility
    private let workspace: any DictationWorkspace
    private let keyEvents: any DictationKeyEvents
    private let primitive: DictationPastePrimitive
    private let clock: any DictationClock
    private let log: DictationLog

    public init(
        accessibility: any DictationAccessibility,
        workspace: any DictationWorkspace,
        keyEvents: any DictationKeyEvents,
        primitive: DictationPastePrimitive,
        clock: any DictationClock,
        log: @escaping DictationLog = DictationLogging.system
    ) {
        self.accessibility = accessibility
        self.workspace = workspace
        self.keyEvents = keyEvents
        self.primitive = primitive
        self.clock = clock
        self.log = log
    }

    /// `imagePoint` is in screenshot pixels. A nil capture leaves the point unresolvable.
    public func deliver(_ draft: String, imagePoint: CGPoint, capture: DictationScreenCapture?) -> DictationTypedDeliveryOutcome {
        let text = Self.normalize(draft)
        if text.unicodeScalars.contains("\r") {
            log("typed delivery refused: the draft contains a carriage return")
            return .refusedSendKeyDetected
        }
        guard accessibility.isProcessTrusted else {
            log("typed delivery: Accessibility is off; leaving the draft on the clipboard")
            return copy(text)
        }

        let focused = focusedField()
        let resolution = resolve(imagePoint: imagePoint, capture: capture)
        var triedAtPoint = false

        if let focused {
            if case .success(let element, let point) = resolution, !Self.field(focused, containsPoint: point) {
                let outcome = type(text, into: element, clickAt: point)
                if outcome.endsDelivery { return outcome }
                triedAtPoint = true
            }
            if case .noUsableInputAtPoint(let point) = resolution, focused.frame() != nil, !Self.field(focused, containsPoint: point) {
                log("the point has no usable AX input and is outside the focused field; leaving the draft on the clipboard")
                return copy(text)
            }
            let outcome = type(text, into: focused, clickAt: nil)
            if case .typed = outcome { return outcome }
        }

        if !triedAtPoint, case .success(let element, let point) = resolution {
            let outcome = type(text, into: element, clickAt: point)
            if outcome.endsDelivery { return outcome }
        }
        return copy(text)
    }

    /// ` — ` with optional spaces or tabs becomes `, `; a line then starting with `, ` loses it.
    public nonisolated static func normalize(_ text: String) -> String {
        guard text.contains("—") else { return text }
        return text
            .replacingOccurrences(of: "[ \\t]*—[ \\t]*", with: ", ", options: .regularExpression)
            .replacingOccurrences(of: "(?m)^, ", with: "", options: .regularExpression)
    }

    public nonisolated static func isAddressBar(_ element: any DictationAXElement) -> Bool {
        if let identifier = element.stringValue(DictationAXAttribute.identifier)?.lowercased(),
           ["address", "urlandsearch", "location_bar"].contains(where: identifier.contains) {
            return true
        }
        if let description = element.stringValue(DictationAXAttribute.description)?.lowercased(),
           ["address and search", "url field"].contains(where: description.contains) {
            return true
        }
        return false
    }

    /// Not this process, and editable.
    public func focusedField() -> (any DictationAXElement)? {
        let systemWide = accessibility.systemWideElement
        systemWide.setMessagingTimeout(DictationAXTimeout.standard)
        guard let focused = systemWide.elementValue(DictationAXAttribute.focusedUIElement) else { return nil }
        if focused.processIdentifier == workspace.ownProcessIdentifier { return nil }
        return Self.isEditable(focused) ? focused : nil
    }

    public func resolve(imagePoint: CGPoint, capture: DictationScreenCapture?) -> DictationCoordinateResolution {
        guard let capture, let firstScreenMaxY = workspace.firstScreenMaxY() else { return .unresolvable }
        guard let point = capture.screenPoint(forImagePoint: imagePoint, firstScreenMaxY: firstScreenMaxY) else {
            log("typed delivery: the point is outside the screenshot bounds")
            return .unresolvable
        }
        accessibility.systemWideElement.setMessagingTimeout(DictationAXTimeout.standard)
        guard let hit = accessibility.element(atPosition: point),
              let input = DictationFocusCapturer.resolveTextElement(from: hit) else {
            return .noUsableInputAtPoint(point: point)
        }
        return .success(element: input, point: point)
    }

    nonisolated static func isEditable(_ element: any DictationAXElement) -> Bool {
        if let role = element.stringValue(DictationAXAttribute.role), DictationAXRole.textInputs.contains(role) { return true }
        return DictationFocusCapturer.hasSettableValueAndFocus(element)
    }

    /// The field inset by −6, so a point just outside its edge still counts. No frame means outside.
    nonisolated static func field(_ element: any DictationAXElement, containsPoint point: CGPoint) -> Bool {
        guard let frame = element.frame() else { return false }
        return frame.insetBy(dx: fieldInset, dy: fieldInset).contains(point)
    }

    private func type(_ draft: String, into element: any DictationAXElement, clickAt click: CGPoint?) -> DictationTypedDeliveryOutcome {
        guard !DictationFocusCapturer.isSecure(element) else { return .refusedSecureField }
        guard !Self.isAddressBar(element) else { return .refusedAddressBar }

        var text = draft
        let role = element.stringValue(DictationAXAttribute.role)
        if role.map(DictationAXRole.singleLine.contains) == true, text.unicodeScalars.contains("\n") {
            text = DictationTextRules.collapseNewlines(text).trimmingCharacters(in: .whitespaces)
        }

        guard let pid = element.processIdentifier else { return .failed(reason: Self.cannotResolvePID) }
        let app = workspace.runningApplication(pid: pid)
        if app != nil { workspace.activate(pid: pid) }
        element.setBool(true, for: DictationAXAttribute.focused)
        clock.blockingSleep(Self.activationSettle)

        guard keyEvents.makeEventSource() else { return .failed(reason: Self.cannotCreateEventSource) }
        if let click {
            keyEvents.postMouseClick(at: click, toPid: pid)
            clock.blockingSleep(Self.activationSettle)
        }

        if text.unicodeScalars.contains("\n") {
            guard primitive.paste(text, toPid: pid, restoreDelay: Self.pasteboardRestoreDelay) else {
                return .failed(reason: Self.cannotWriteMultiline)
            }
        } else {
            for character in text {
                switch character {
                case "\n": postKey(Self.returnKeyCode, toPid: pid)
                case "\t": postKey(Self.tabKeyCode, toPid: pid)
                default: keyEvents.postUnicodeCharacter(character, toPid: pid)
                }
            }
        }
        return .typed(targetAppName: app?.localizedName ?? DictationFocusCapturer.fallbackAppName)
    }

    private func postKey(_ keyCode: UInt16, toPid pid: Int32) {
        keyEvents.postKey(keyCode, flags: 0, isDown: true, toPid: pid)
        keyEvents.postKey(keyCode, flags: 0, isDown: false, toPid: pid)
    }

    private func copy(_ text: String) -> DictationTypedDeliveryOutcome {
        primitive.copyWithoutMarkers(text) ? .copiedToClipboard : .failed(reason: Self.cannotTypeOrCopy)
    }
}
