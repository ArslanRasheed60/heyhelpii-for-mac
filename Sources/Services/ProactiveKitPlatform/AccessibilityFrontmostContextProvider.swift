import AppKit
import ApplicationServices
import ProactiveKit

/// Frontmost app, and for known browsers the page host through Accessibility. Nothing leaves the Mac, and nothing here
/// asks for permission: without trust the page simply stays unknown.
@MainActor
public final class AccessibilityFrontmostContextProvider: FrontmostAppContextProviding {
    /// Messaging timeout on each element.
    static let messagingTimeout: Float = 0.1
    /// The address field search stops after 0.15 s, 2500 elements, or depth 14.
    static let searchDeadline: TimeInterval = 0.15
    static let maximumVisitedElements = 2500
    static let maximumDepth = 14

    public init() {}

    public func currentContext(readBrowserPage: Bool) -> FrontmostAppContext {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return FrontmostAppContext(bundleIdentifier: nil)
        }
        var context = FrontmostAppContext(bundleIdentifier: app.bundleIdentifier, localizedName: app.localizedName)
        guard readBrowserPage,
              let bundle = app.bundleIdentifier?.lowercased(),
              FrontmostBrowserMatcher.browserBundleIdentifiers.contains(bundle) || bundle == SpotifyTipSource.bundleIdentifier,
              AXIsProcessTrusted() else { return context }
        context.browserPage = browserPage(pid: app.processIdentifier)
        return context
    }

    private func browserPage(pid: pid_t) -> BrowserPageContext? {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)
        guard let window = copyElement(application, attribute: "AXFocusedWindow")
            ?? copyElements(application, attribute: "AXWindows").first else { return nil }
        AXUIElementSetMessagingTimeout(window, Self.messagingTimeout)
        let title = copyString(window, attribute: "AXTitle")
        let found = findAddress(from: window)
        return BrowserPageContext(host: found?.host, path: found?.path, title: title)
    }

    /// Breadth first over `AXChildren` and `AXContents`, as. Returns on the first address field holding a URL.
    private func findAddress(from root: AXUIElement) -> (host: String, path: String)? {
        let deadline = Date().addingTimeInterval(Self.searchDeadline)
        var queue: [(element: AXUIElement, depth: Int)] = [(root, 0)]
        var index = 0
        while index < queue.count, index < Self.maximumVisitedElements, Date() <= deadline {
            let (element, depth) = queue[index]
            index += 1
            AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
            if let value = copyString(element, attribute: "AXValue"), !value.isEmpty,
               FrontmostBrowserMatcher.isAddressField(
                   identifier: copyString(element, attribute: "AXIdentifier"),
                   description: copyString(element, attribute: "AXDescription"),
                   title: copyString(element, attribute: "AXTitle")
               ),
               let parsed = FrontmostBrowserMatcher.hostAndPath(fromAddressBarValue: value) {
                return parsed
            }
            if depth < Self.maximumDepth {
                for child in copyElements(element, attribute: "AXChildren") + copyElements(element, attribute: "AXContents") {
                    queue.append((child, depth + 1))
                }
            }
        }
        return nil
    }

    private func copyValue(_ element: AXUIElement, attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private func copyString(_ element: AXUIElement, attribute: String) -> String? {
        copyValue(element, attribute: attribute) as? String
    }

    private func copyElement(_ element: AXUIElement, attribute: String) -> AXUIElement? {
        guard let value = copyValue(element, attribute: attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private func copyElements(_ element: AXUIElement, attribute: String) -> [AXUIElement] {
        copyValue(element, attribute: attribute) as? [AXUIElement] ?? []
    }
}
