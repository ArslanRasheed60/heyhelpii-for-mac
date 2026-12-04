import CoreGraphics
import Foundation

/// The field dictation will type into, captured at key down.
public struct DictationFocusContext {
    public var element: any DictationAXElement
    public var processIdentifier: Int32
    public var appName: String
    public var siteHost: String?
    public var role: String?
    public var elementFrame: CGRect?
    public var beforeText: String
    public var selectedText: String
    public var afterText: String
    public var isSecure: Bool

    public init(
        element: any DictationAXElement,
        processIdentifier: Int32,
        appName: String,
        siteHost: String? = nil,
        role: String? = nil,
        elementFrame: CGRect? = nil,
        beforeText: String = "",
        selectedText: String = "",
        afterText: String = "",
        isSecure: Bool = false
    ) {
        self.element = element
        self.processIdentifier = processIdentifier
        self.appName = appName
        self.siteHost = siteHost
        self.role = role
        self.elementFrame = elementFrame
        self.beforeText = beforeText
        self.selectedText = selectedText
        self.afterText = afterText
        self.isSecure = isSecure
    }

    public var isSingleLine: Bool {
        role.map(DictationAXRole.singleLine.contains) ?? false
    }

    public var surroundingText: String {
        [beforeText, selectedText, afterText].joined(separator: " ")
    }
}

public struct DictationSurroundingText: Sendable, Equatable {
    public static let contextLimit = 2000

    public var before: String
    public var selected: String
    public var after: String

    public init(before: String = "", selected: String = "", after: String = "") {
        self.before = before
        self.selected = selected
        self.after = after
    }

    /// The range is in UTF-16 offsets; the limits are in characters.
    public static func from(value: String?, selectedText: String?, selectedRange: NSRange?) -> DictationSurroundingText {
        let value = value ?? ""
        var selected = selectedText ?? ""
        guard let selectedRange else {
            return DictationSurroundingText(before: String(value.suffix(contextLimit)), selected: selected, after: "")
        }
        let text = value as NSString
        let location = min(max(0, selectedRange.location), text.length)
        let length = min(max(0, selectedRange.length), text.length - location)
        if selected.isEmpty, length > 0 {
            selected = text.substring(with: NSRange(location: location, length: length))
        }
        return DictationSurroundingText(
            before: String(text.substring(to: location).suffix(contextLimit)),
            selected: selected,
            after: String(text.substring(from: location + length).prefix(contextLimit))
        )
    }
}

/// The app in front when a press found no field.
public struct DictationKeyDownApp: Sendable, Equatable {
    public var processIdentifier: Int32
    public var name: String
    public var allowsBlindPaste: Bool

    public init(processIdentifier: Int32, name: String, allowsBlindPaste: Bool) {
        self.processIdentifier = processIdentifier
        self.name = name
        self.allowsBlindPaste = allowsBlindPaste
    }
}

/// Focus capture and the frontmost work app.
@MainActor
public final class DictationFocusCapturer {
    public static let retryDelay: TimeInterval = 0.1
    public nonisolated static let ancestorWalkLimit = 6
    public static let fallbackAppName = "App"
    /// Stands in for the bundle identifier when the bundle has none.
    public static let fallbackOwnBundleIdentifier = "com.devfamz.helpii"

    private let accessibility: any DictationAccessibility
    private let workspace: any DictationWorkspace
    private let clock: any DictationClock
    private let siteHostResolver: (any DictationSiteHostResolving)?

    public init(
        accessibility: any DictationAccessibility,
        workspace: any DictationWorkspace,
        clock: any DictationClock,
        siteHostResolver: (any DictationSiteHostResolving)? = nil
    ) {
        self.accessibility = accessibility
        self.workspace = workspace
        self.clock = clock
        self.siteHostResolver = siteHostResolver
    }

    public func capture() -> DictationFocusContext? {
        guard accessibility.isProcessTrusted else { return nil }
        setAttributeOnFrontmostApp(DictationAXAttribute.manualAccessibility, whenBrowserOnly: false)

        var focused = resolvedFocusedElement()
        if focused == nil {
            clock.blockingSleep(Self.retryDelay)
            focused = resolvedFocusedElement()
        }
        guard let element = focused else {
            // Prepares a later capture; this press has no target.
            setAttributeOnFrontmostApp(DictationAXAttribute.enhancedUserInterface, whenBrowserOnly: true)
            return nil
        }
        guard let pid = element.processIdentifier else { return nil }

        let app = workspace.runningApplication(pid: pid)
        let isSecure = Self.isSecure(element)
        let surrounding = isSecure ? DictationSurroundingText() : DictationSurroundingText.from(
            value: element.stringValue(DictationAXAttribute.value),
            selectedText: element.stringValue(DictationAXAttribute.selectedText),
            selectedRange: element.rangeValue(DictationAXAttribute.selectedTextRange)
        )
        return DictationFocusContext(
            element: element,
            processIdentifier: pid,
            appName: app?.localizedName ?? Self.fallbackAppName,
            siteHost: app.flatMap { siteHostResolver?.siteHost(for: $0) },
            role: element.stringValue(DictationAXAttribute.role),
            elementFrame: element.frame(),
            beforeText: surrounding.before,
            selectedText: surrounding.selected,
            afterText: surrounding.after,
            isSecure: isSecure
        )
    }

    public func resolvedFocusedElement() -> (any DictationAXElement)? {
        let systemWide = accessibility.systemWideElement
        systemWide.setMessagingTimeout(DictationAXTimeout.standard)
        guard let focused = systemWide.elementValue(DictationAXAttribute.focusedUIElement) else { return nil }
        return Self.resolveTextElement(from: focused)
    }

    /// Up to 6 steps from the focused element toward the root.
    public nonisolated static func resolveTextElement(from element: any DictationAXElement) -> (any DictationAXElement)? {
        var current = element
        for _ in 0..<ancestorWalkLimit {
            if let role = current.stringValue(DictationAXAttribute.role), DictationAXRole.textInputs.contains(role) {
                return current
            }
            if hasSettableValueAndFocus(current) { return current }
            guard let parent = current.elementValue(DictationAXAttribute.parent) else { return nil }
            current = parent
        }
        return nil
    }

    public nonisolated static func hasSettableValueAndFocus(_ element: any DictationAXElement) -> Bool {
        element.isAttributeSettable(DictationAXAttribute.value)
            && element.attributeNames().contains(DictationAXAttribute.focused)
    }

    /// `AXRole` or `AXSubrole` is `AXSecureTextField`.
    public nonisolated static func isSecure(_ element: any DictationAXElement) -> Bool {
        element.stringValue(DictationAXAttribute.role) == DictationAXRole.secureTextField
            || element.stringValue(DictationAXAttribute.subrole) == DictationAXRole.secureTextField
    }

    public func frontmostWorkApp() -> DictationRunningApp? {
        if let frontmost = workspace.frontmostApplication(), isWorkApp(frontmost) { return frontmost }
        for pid in workspace.onScreenLayerZeroWindowOwnerPIDs() {
            if let app = workspace.runningApplication(pid: pid), isWorkApp(app) { return app }
        }
        return nil
    }

    public func keyDownApp() -> DictationKeyDownApp? {
        frontmostWorkApp().map {
            DictationKeyDownApp(
                processIdentifier: $0.processIdentifier,
                name: $0.localizedName ?? Self.fallbackAppName,
                allowsBlindPaste: DictationAppLists.allowsBlindPaste(bundleIdentifier: $0.bundleIdentifier)
            )
        }
    }

    /// The client context with no capture: the frontmost app's name or `App`, and its site host.
    public func contextWithoutCapture() -> (appName: String, siteHost: String?) {
        let frontmost = workspace.frontmostApplication()
        return (frontmost?.localizedName ?? Self.fallbackAppName, frontmost.flatMap { siteHostResolver?.siteHost(for: $0) })
    }

    private func isWorkApp(_ app: DictationRunningApp) -> Bool {
        guard app.hasRegularActivationPolicy else { return false }
        guard let bundle = app.bundleIdentifier else { return true }
        return !DictationAppLists.frontmostExclusions.contains(bundle)
            && bundle != (workspace.ownBundleIdentifier ?? Self.fallbackOwnBundleIdentifier)
    }

    private func setAttributeOnFrontmostApp(_ attribute: String, whenBrowserOnly: Bool) {
        guard let frontmost = workspace.frontmostApplication() else { return }
        if whenBrowserOnly, !DictationAppLists.isBrowser(bundleIdentifier: frontmost.bundleIdentifier) { return }
        let application = accessibility.applicationElement(pid: frontmost.processIdentifier)
        application.setMessagingTimeout(DictationAXTimeout.standard)
        application.setBool(true, for: attribute)
    }
}

/// Page host from the text of a browser's address field.
public enum DictationSiteHost {
    public static func host(fromAddressText text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let host = URLComponents(string: candidate)?.host?.lowercased() else { return nil }
        let cleaned = host.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return cleaned.isEmpty ? nil : cleaned
    }
}
