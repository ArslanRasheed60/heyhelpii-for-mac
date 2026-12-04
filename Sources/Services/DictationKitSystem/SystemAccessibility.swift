import ApplicationServices
import DictationKit
import Foundation

/// `AXUIElement` behind the element protocol.
public final class SystemDictationAXElement: DictationAXElement, @unchecked Sendable {
    public let raw: AXUIElement

    public init(_ raw: AXUIElement) {
        self.raw = raw
    }

    public var processIdentifier: Int32? {
        var pid: pid_t = 0
        return AXUIElementGetPid(raw, &pid) == .success ? pid : nil
    }

    public func setMessagingTimeout(_ seconds: Float) {
        AXUIElementSetMessagingTimeout(raw, seconds)
    }

    private func copy(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(raw, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    public func stringValue(_ attribute: String) -> String? {
        copy(attribute) as? String
    }

    public func boolValue(_ attribute: String) -> Bool? {
        copy(attribute) as? Bool
    }

    public func intValue(_ attribute: String) -> Int? {
        copy(attribute) as? Int
    }

    public func rangeValue(_ attribute: String) -> NSRange? {
        guard let value = copy(attribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    public func elementValue(_ attribute: String) -> (any DictationAXElement)? {
        guard let value = copy(attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return SystemDictationAXElement(value as! AXUIElement)
    }

    public func frame() -> CGRect? {
        guard let positionValue = copy(kAXPositionAttribute), CFGetTypeID(positionValue) == AXValueGetTypeID(),
              let sizeValue = copy(kAXSizeAttribute), CFGetTypeID(sizeValue) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    public func attributeNames() -> [String] {
        var names: CFArray?
        guard AXUIElementCopyAttributeNames(raw, &names) == .success else { return [] }
        return names as? [String] ?? []
    }

    public func isAttributeSettable(_ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(raw, attribute as CFString, &settable) == .success else { return false }
        return settable.boolValue
    }

    @discardableResult
    public func setBool(_ value: Bool, for attribute: String) -> Bool {
        AXUIElementSetAttributeValue(raw, attribute as CFString, (value ? kCFBooleanTrue : kCFBooleanFalse) as CFTypeRef) == .success
    }

    public func isSameElement(as other: any DictationAXElement) -> Bool {
        guard let other = other as? SystemDictationAXElement else { return false }
        return CFEqual(raw, other.raw)
    }
}

public final class SystemDictationAccessibility: DictationAccessibility {
    public init() {}

    public var isProcessTrusted: Bool {
        AXIsProcessTrusted()
    }

    public var systemWideElement: any DictationAXElement {
        SystemDictationAXElement(AXUIElementCreateSystemWide())
    }

    public func applicationElement(pid: Int32) -> any DictationAXElement {
        SystemDictationAXElement(AXUIElementCreateApplication(pid))
    }

    public func element(atPosition point: CGPoint) -> (any DictationAXElement)? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, DictationAXTimeout.standard)
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &element) == .success, let element else { return nil }
        return SystemDictationAXElement(element)
    }
}

/// Reads a field's text at utility priority and answers on the main actor.
public final class UtilityQueueDictationFieldReader: DictationFieldReading {
    private struct Read: @unchecked Sendable {
        let element: any DictationAXElement
        let completion: @MainActor (String?) -> Void
    }

    public init() {}

    public func readValue(of element: any DictationAXElement, limit: Int?, completion: @escaping @MainActor (String?) -> Void) {
        let read = Read(element: element, completion: completion)
        DispatchQueue.global(qos: .utility).async {
            let value = DictationFieldValue.read(read.element, limit: limit)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { read.completion(value) }
            }
        }
    }
}

/// The page host in a browser's address field. A window walk with a 0.15 s budget and 0.1 s AX timeouts.
public final class SystemDictationSiteHostResolver: DictationSiteHostResolving {
    public static let messagingTimeout: Float = 0.1
    public static let walkBudget: TimeInterval = 0.15

    public init() {}

    public func siteHost(for app: DictationRunningApp) -> String? {
        guard DictationAppLists.isBrowser(bundleIdentifier: app.bundleIdentifier), AXIsProcessTrusted() else { return nil }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)
        guard let window = focusedWindow(of: application) else { return nil }
        AXUIElementSetMessagingTimeout(window, Self.messagingTimeout)

        let deadline = Date().addingTimeInterval(Self.walkBudget)
        var queue = [window]
        while !queue.isEmpty, Date() <= deadline {
            let element = queue.removeFirst()
            if isAddressField(element), let value = copyString(kAXValueAttribute, of: element),
               let host = DictationSiteHost.host(fromAddressText: value) {
                return host
            }
            if copyString(kAXRoleAttribute, of: element) != "AXWebArea" {
                queue.append(contentsOf: children(of: element))
            }
        }
        return nil
    }

    private func focusedWindow(of application: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(application, kAXFocusedWindowAttribute as CFString, &value) == .success,
           let value, CFGetTypeID(value) == AXUIElementGetTypeID() {
            return (value as! AXUIElement)
        }
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &windows) == .success else { return nil }
        return (windows as? [AXUIElement])?.first
    }

    private func children(of element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }

    private func copyString(_ attribute: String, of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private func isAddressField(_ element: AXUIElement) -> Bool {
        if let identifier = copyString("AXIdentifier", of: element)?.lowercased(),
           ["web_browser_address_and_search_field", "urlandsearch", "location_bar", "address"].contains(where: identifier.contains) {
            return true
        }
        if let description = copyString("AXDescription", of: element)?.lowercased(),
           ["address and search", "url field"].contains(where: description.contains) {
            return true
        }
        return false
    }
}
