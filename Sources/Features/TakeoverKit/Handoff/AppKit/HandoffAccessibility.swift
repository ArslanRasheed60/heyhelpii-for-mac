import AppKit
import ApplicationServices

/// The real AX element. Requires Accessibility at runtime. Never exercised by tests.
public final class AXHandoffElement: HandoffUIElement {
    public let element: AXUIElement

    public init(element: AXUIElement) {
        self.element = element
    }

    private func attribute(_ name: String) -> (error: AXError, value: CFTypeRef?) {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return (error, value)
    }

    public var role: String? {
        attribute("AXRole").value as? String
    }

    public var canReadFocusedAttribute: Bool {
        attribute("AXFocused").error == .success
    }

    public var parentElement: (any HandoffUIElement)? {
        let (error, value) = attribute("AXParent")
        guard error == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return AXHandoffElement(element: unsafeBitCast(value, to: AXUIElement.self))
    }

    public var processIdentifier: Int32? {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : nil
    }

    public var axFrame: CGRect? {
        guard let positionValue = attribute("AXPosition").value, let sizeValue = attribute("AXSize").value,
            CFGetTypeID(positionValue) == AXValueGetTypeID(), CFGetTypeID(sizeValue) == AXValueGetTypeID()
        else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(positionValue, to: AXValue.self), .cgPoint, &position),
            AXValueGetValue(unsafeBitCast(sizeValue, to: AXValue.self), .cgSize, &size)
        else { return nil }
        return CGRect(origin: position, size: size)
    }

    public func requestFocus() {
        AXUIElementSetAttributeValue(element, "AXFocused" as CFString, kCFBooleanTrue)
    }
}

/// The real AX lookups.
@MainActor
public final class AXHandoffAccessibility: HandoffAccessibilityProviding {
    public init() {}

    private var globalHeight: CGFloat {
        (NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.main)?.frame.height ?? 0
    }

    public func element(atAppKitPoint point: CGPoint) -> (any HandoffUIElement)? {
        var element: AXUIElement?
        let error = AXUIElementCopyElementAtPosition(
            AXUIElementCreateSystemWide(), Float(point.x), Float(globalHeight - point.y), &element)
        guard error == .success, let element else { return nil }
        return AXHandoffElement(element: element)
    }

    public func application(processIdentifier: Int32) -> (name: String?, bundleIdentifier: String?) {
        let app = NSRunningApplication(processIdentifier: processIdentifier)
        return (app?.localizedName, app?.bundleIdentifier)
    }

    public func appKitFrame(fromAXFrame frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: globalHeight - frame.maxY, width: frame.width, height: frame.height)
    }
}
