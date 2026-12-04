import CoreGraphics
import Foundation

/// One accessibility element, reduced to what the harvest reads. The AX adapter is `AXAnnotationElement`.
public protocol AnnotationAXElement {
    /// Same element, same identity.
    var identity: AnyHashable { get }
    var processIdentifier: Int32? { get }
    var role: String? { get }
    var title: String? { get }
    var elementDescription: String? { get }
    var url: String? { get }
    var value: String? { get }
    var windowTitle: String? { get }
    var parent: (any AnnotationAXElement)? { get }
    /// The text line under `point` (AppKit global), through the line-range attributes.
    func textLine(atAppKitPoint point: CGPoint) -> String?
}

public protocol AnnotationAXProviding {
    /// `AXIsProcessTrusted`. The harvest never runs without it.
    var isTrusted: Bool { get }
    var ownProcessIdentifier: Int32 { get }
    var screens: [CGRect] { get }
    /// The element under an AppKit global point. The AX y flip against the first screen is the provider's.
    func element(atAppKitPoint point: CGPoint) -> (any AnnotationAXElement)?
}

public struct AnnotationHarvestedElement: Sendable, Equatable {
    public var roleNoun: String
    public var label: String?
    public var value: String?
    public var url: String?
    public var linkURL: String?

    public init(roleNoun: String, label: String? = nil, value: String? = nil, url: String? = nil, linkURL: String? = nil) {
        self.roleNoun = roleNoun
        self.label = label
        self.value = value
        self.url = url
        self.linkURL = linkURL
    }

    public var formatted: String {
        var text = "a \(roleNoun)"
        if let label { text += " \"\(label)\"" }
        if let value { text += " (value: \"\(value)\")" }
        if let url { text += " → \(url)" }
        if let linkURL { text += " (linked from \(linkURL))" }
        return text
    }
}

/// The Accessibility text under the ink, sent with the turn.
public struct AnnotationAccessibilityHarvester {
    public static let maximumScreenFraction: CGFloat = 0.8
    public static let dwellInset: CGFloat = -8
    public static let gridFractions: [CGFloat] = [0.25, 0.5, 0.75]
    public static let stopAfterMoreThan = 5
    public static let linkParentWalk = 5
    public static let textLimit = 120
    public static let outputPrefix =
        "Accessibility text found in the marked area (when it matters, quote these strings/URLs exactly instead of reading them again from the image): "

    private let provider: any AnnotationAXProviding

    public init(provider: any AnnotationAXProviding) {
        self.provider = provider
    }

    public func harvest(bounds: CGRect, focus: CGPoint?) -> String? {
        guard provider.isTrusted, bounds.width > 1, bounds.height > 1 else { return nil }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        if let screen = provider.screens.first(where: { $0.contains(center) }), screen.width > 0, screen.height > 0,
            (bounds.width * bounds.height) / (screen.width * screen.height) > Self.maximumScreenFraction
        {
            return nil
        }

        var seenElements = Set<AnyHashable>()
        var seenDescriptions = Set<String>()
        var collected: [AnnotationHarvestedElement] = []
        for point in Self.samplePoints(bounds: bounds, focus: focus) {
            guard let element = provider.element(atAppKitPoint: point),
                element.processIdentifier != provider.ownProcessIdentifier,
                seenElements.insert(element.identity).inserted,
                let described = Self.describe(element, at: point)
            else { continue }
            let key = [described.roleNoun, described.label ?? "", described.value ?? "", described.url ?? "", described.linkURL ?? ""]
                .joined(separator: "|")
            guard seenDescriptions.insert(key).inserted else { continue }
            collected.append(described)
            if collected.count > Self.stopAfterMoreThan { break }
        }
        guard !collected.isEmpty else { return nil }
        return Self.outputPrefix + collected.map(\.formatted).joined(separator: "; ") + "."
    }

    /// The dwell point if near the bounds, the center, then a 3×3 grid.
    public static func samplePoints(bounds: CGRect, focus: CGPoint?) -> [CGPoint] {
        var points: [CGPoint] = []
        if let focus, bounds.insetBy(dx: dwellInset, dy: dwellInset).contains(focus) {
            points.append(focus)
        }
        points.append(CGPoint(x: bounds.midX, y: bounds.midY))
        for fy in gridFractions {
            for fx in gridFractions {
                points.append(CGPoint(x: bounds.minX + bounds.width * fx, y: bounds.minY + bounds.height * fy))
            }
        }
        return points
    }

    public static func roleNoun(_ role: String?) -> String {
        switch role {
        case "AXLink": "link"
        case "AXButton", "AXPopUpButton", "AXMenuButton": "button"
        case "AXStaticText", "AXText": "text"
        case "AXTextField", "AXTextArea", "AXSearchField", "AXComboBox": "text field"
        case "AXImage": "image"
        case "AXCheckBox": "checkbox"
        case "AXRadioButton": "radio button"
        case "AXHeading": "heading"
        case "AXCell", "AXRow": "table cell"
        case "AXMenuItem": "menu item"
        default: "element"
        }
    }

    /// Trimmed, cut to 120 characters plus an ellipsis. nil when empty.
    static func tidy(_ text: String?) -> String? {
        guard let trimmed = text?.nonEmptyTrimmed else { return nil }
        return trimmed.count > textLimit ? String(trimmed.prefix(textLimit)) + "…" : trimmed
    }

    private static func usableURL(_ text: String?) -> String? {
        guard let trimmed = text?.nonEmptyTrimmed, trimmed.contains("://") else { return nil }
        return trimmed
    }

    /// nil when label, value and URLs are all absent.
    static func describe(_ element: any AnnotationAXElement, at point: CGPoint) -> AnnotationHarvestedElement? {
        let url = usableURL(element.url)

        var linkURL: String?
        var parent = element.parent
        for _ in 0..<linkParentWalk {
            guard let current = parent else { break }
            if let found = usableURL(current.url) {
                linkURL = found
                break
            }
            parent = current.parent
        }
        if linkURL == url { linkURL = nil }

        var label = (element.title?.nonEmptyTrimmed ?? element.elementDescription?.nonEmptyTrimmed)
        if let current = label, let window = element.windowTitle?.nonEmptyTrimmed,
            current.range(of: window, options: .caseInsensitive) != nil
        {
            label = nil
        }
        label = tidy(label)

        var value = tidy(element.textLine(atAppKitPoint: point)) ?? tidy(element.value)
        if value == label { value = nil }

        guard label != nil || value != nil || url != nil || linkURL != nil else { return nil }
        return AnnotationHarvestedElement(roleNoun: roleNoun(element.role), label: label, value: value, url: url, linkURL: linkURL)
    }
}
