import AppKit
import ApplicationServices
import Foundation
import JobsKit

/// It walks the focused window for the address field.
public enum BrowserAddressWalk {
    /// Lowercased, compared after lowercasing the bundle id.
    public static let browsers: Set<String> = [
        "com.apple.safari", "com.apple.safaritechnologypreview", "com.microsoft.edgemac", "company.thebrowser.browser", "company.thebrowser.dia", "com.brave.browser", "com.brave.browser.beta",
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "com.operasoftware.opera", "com.operasoftware.operagx", "com.vivaldi.vivaldi", "app.zen-browser.zen",
        "at.studio.asidebrowser", "ai.perplexity.comet", "com.openai.atlas", "com.openai.chatgpt.atlas",
    ]

    /// The set, or the Chrome family by. Read as a prefix, which channels fit.
    public static func isBrowser(bundleID: String?) -> Bool {
        guard let id = bundleID?.lowercased(), !id.isEmpty else { return false }
        return browsers.contains(id) || id.hasPrefix("com.google.chrome")
    }

    /// Limits: 0.15 s, 1200 nodes, children read above depth 12, nothing below a web area.
    public static let deadlineSeconds = 0.15
    public static let nodeLimit = 1200
    public static let depthLimit = 12

    /// What the walk reads from one element.
    public struct Node {
        public var value: String?
        public var identifier: String?
        public var description: String?
        public var title: String?
        public var role: String?
        public var children: () -> [Node]

        public init(value: String? = nil, identifier: String? = nil, description: String? = nil, title: String? = nil, role: String? = nil, children: @escaping () -> [Node] = { [] }) {
            self.value = value
            self.identifier = identifier
            self.description = description
            self.title = title
            self.role = role
            self.children = children
        }
    }

    public static func isAddressField(_ node: Node) -> Bool {
        let identifier = (node.identifier ?? "").lowercased()
        if ["web_browser_address_and_search_field", "urlandsearch", "location_bar", "address"].contains(where: identifier.contains) { return true }
        let description = (node.description ?? "").lowercased()
        if ["address and search", "url field", "smart search field"].contains(where: description.contains) { return true }
        let title = (node.title ?? "").lowercased()
        return ["address and search", "search or enter website", "smart search field"].contains(where: title.contains)
    }

    /// Nil past the limits. `isExpired` is the clock.
    public static func addressValue(from window: Node, isExpired: () -> Bool = { false }) -> String? {
        var queue: [(node: Node, depth: Int)] = [(window, 0)]
        var index = 0
        while index < queue.count, index < nodeLimit, !isExpired() {
            let (node, depth) = queue[index]
            index += 1
            if let value = node.value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, isAddressField(node) { return value }
            if depth < depthLimit, node.role != "AXWebArea" {
                queue += node.children().map { ($0, depth + 1) }
            }
        }
        return nil
    }

    /// A usable address, or nil for typed search text. A bare host gets `https://`.
    public static func normalized(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        let full = text.range(of: "://") == nil ? "https://" + text : text
        guard let host = URLComponents(string: full)?.host, host.contains(".") else { return nil }
        return full
    }
}

/// Never prompts: without Accessibility there is no URL and steps continue through the I'm done button.
public struct AccessibilityFrontmostBrowser: FrontmostBrowserReading {
    public init() {}

    public func frontmostBrowserURL() -> String? {
        guard let app = NSWorkspace.shared.frontmostApplication, BrowserAddressWalk.isBrowser(bundleID: app.bundleIdentifier), AXIsProcessTrusted() else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.1)
        guard let window = Self.element(element, kAXFocusedWindowAttribute) ?? Self.elements(element, kAXWindowsAttribute).first else { return nil }
        let deadline = Date().addingTimeInterval(BrowserAddressWalk.deadlineSeconds)
        return BrowserAddressWalk.addressValue(from: Self.node(window), isExpired: { Date() > deadline }).flatMap(BrowserAddressWalk.normalized)
    }

    private static func node(_ element: AXUIElement) -> BrowserAddressWalk.Node {
        AXUIElementSetMessagingTimeout(element, 0.1)
        return BrowserAddressWalk.Node(
            value: string(element, kAXValueAttribute), identifier: string(element, kAXIdentifierAttribute), description: string(element, kAXDescriptionAttribute),
            title: string(element, kAXTitleAttribute), role: string(element, kAXRoleAttribute), children: { elements(element, kAXChildrenAttribute).map(node) })
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }
}
