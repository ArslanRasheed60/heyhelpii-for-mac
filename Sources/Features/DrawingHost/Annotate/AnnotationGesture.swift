import CoreGraphics
import Foundation

public enum StrokeShape: Sendable, Equatable { case circle, line, scribble }

/// The sentence the model gets about a stroke.
public struct AnnotationGesture: Sendable {
    public let screens: [CGRect]

    /// `screens` in global AppKit points.
    public init(screens: [CGRect]) { self.screens = screens }

    public static func shape(of points: [CGPoint]) -> StrokeShape {
        guard points.count >= 2 else { return .scribble }
        let b = bounds(points)
        let diagonal = hypot(b.width, b.height)
        guard diagonal > 1 else { return .scribble }
        let (big, small) = (max(b.width, b.height), min(b.width, b.height))
        if big > 1, small / big < 0.2 { return .line }
        let end = hypot(points[0].x - points[points.count - 1].x, points[0].y - points[points.count - 1].y)
        if abs(winding(points)) >= 1.25 * .pi || end < 0.45 * diagonal { return .circle }
        return .scribble
    }

    /// Sum of successive angle changes about the centroid, each wrapped to ±π.
    public static func winding(_ points: [CGPoint]) -> Double {
        let c = centroid(points)
        var sum = 0.0
        for i in 1..<points.count {
            var delta = atan2(Double(points[i].y - c.y), Double(points[i].x - c.x)) - atan2(Double(points[i - 1].y - c.y), Double(points[i - 1].x - c.x))
            while delta > .pi { delta -= 2 * .pi }
            while delta < -.pi { delta += 2 * .pi }
            sum += delta
        }
        return sum
    }

    static func centroid(_ points: [CGPoint]) -> CGPoint {
        let n = CGFloat(max(1, points.count))
        return CGPoint(x: points.reduce(0) { $0 + $1.x } / n, y: points.reduce(0) { $0 + $1.y } / n)
    }

    static func bounds(_ points: [CGPoint]) -> CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return .zero }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    public func region(_ p: CGPoint) -> String {
        let screen = screens.first { $0.contains(p) } ?? screens.first ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let nx = (p.x - screen.minX) / max(1, screen.width)
        let ny = (screen.maxY - p.y) / max(1, screen.height)
        let h = nx < 0.34 ? "left" : nx < 0.67 ? "center" : "right"
        let v = ny < 0.34 ? "top" : ny < 0.67 ? "middle" : "bottom"
        switch (v, h) {
        case ("middle", "center"): return "center"
        case ("middle", _): return h
        case (_, "center"): return v
        default: return "\(v)-\(h)"
        }
    }

    public func part(_ stroke: AnnotationStroke) -> String {
        let points = stroke.points
        let kind = Self.shape(of: points)
        let start = points.first.map(region) ?? "center", end = points.last.map(region) ?? "center"
        var text: String
        switch kind {
        case .circle: text = "circled the \(region(Self.centroid(points))) area"
        case .scribble: text = "scribbled over the \(region(Self.centroid(points))) area"
        case .line: text = start == end ? "drew a line across the \(start) area" : "drew a line from the \(start) toward the \(end)"
        }
        if kind != .line, start != end { text += ", moving from the \(start) toward the \(end)" }
        if let longest = stroke.dwellEvents.max(by: { $0.duration < $1.duration }) {
            text += ", pausing about \(String(format: "%.1f", (longest.duration * 10).rounded() / 10))s on the \(region(longest.location))"
        }
        return text
    }

    /// Strokes with ≥ 2 points; the several-strokes form is unreachable from one hold but kept.
    public func sentence(_ strokes: [AnnotationStroke]) -> String? {
        let usable = strokes.filter { $0.points.count >= 2 }
        guard !usable.isEmpty else { return nil }
        let tail = " Take this as precisely what they mean to point at."
        if usable.count == 1 { return "While asking, the user \(part(usable[0]))." + tail }
        let parts = usable.enumerated().map { ($0.offset == 0 ? "first " : "then ") + part($0.element) }
        return "While asking, the user drew \(usable.count) marks in order — \(parts.joined(separator: ", "))." + tail
    }
}

/// `AnnotationAccessibilityHarvester` rules without AX calls.
public enum AnnotationHarvest {
    public struct Element: Sendable, Equatable {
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

        var key: String { [roleNoun, label ?? "", value ?? "", url ?? "", linkURL ?? ""].joined(separator: "|") }
        var isEmpty: Bool { label == nil && value == nil && url == nil }
    }

    public static let maxScreenFraction: CGFloat = 0.8
    public static let textLimit = 120
    public static let parentWalk = 5

    public static func samplePoints(bounds: CGRect, dwell: CGPoint?) -> [CGPoint] {
        var points: [CGPoint] = []
        if let dwell, bounds.insetBy(dx: -8, dy: -8).contains(dwell) { points.append(dwell) }
        points.append(CGPoint(x: bounds.midX, y: bounds.midY))
        for fy in [0.25, 0.5, 0.75] as [CGFloat] {
            for fx in [0.25, 0.5, 0.75] as [CGFloat] {
                points.append(CGPoint(x: bounds.minX + bounds.width * fx, y: bounds.minY + bounds.height * fy))
            }
        }
        return points
    }

    public static func isHarvestable(bounds: CGRect, screens: [CGRect]) -> Bool {
        guard bounds.width > 1, bounds.height > 1 else { return false }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        guard let screen = screens.first(where: { $0.contains(center) }), screen.width * screen.height > 0 else { return false }
        return bounds.width * bounds.height / (screen.width * screen.height) <= maxScreenFraction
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

    public static func truncate(_ text: String) -> String {
        text.count > textLimit ? String(text.prefix(textLimit)) + "…" : text
    }

    /// Non-nil label, cleaned: dropped when it contains the window's title, case-insensitively.
    public static func cleanLabel(title: String?, description: String?, windowTitle: String?) -> String? {
        let raw = [title, description].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        guard let raw else { return nil }
        if let windowTitle, !windowTitle.isEmpty, raw.lowercased().contains(windowTitle.lowercased()) { return nil }
        return truncate(raw)
    }

    public static func cleanURL(_ url: String?) -> String? {
        guard let trimmed = url?.trimmingCharacters(in: .whitespacesAndNewlines), trimmed.contains("://") else { return nil }
        return trimmed
    }

    public static func describe(_ e: Element) -> String {
        var text = "a \(e.roleNoun)"
        if let label = e.label { text += " \"\(label)\"" }
        if let value = e.value { text += " (value: \"\(value)\")" }
        if let url = e.url { text += " → \(url)" }
        if let link = e.linkURL { text += " (linked from \(link))" }
        return text
    }

    /// Stops once more than 5 are collected, so at most 6.
    public static func collect(_ elements: [Element]) -> [Element] {
        var seen: Set<String> = []
        var out: [Element] = []
        for element in elements where !element.isEmpty && seen.insert(element.key).inserted {
            out.append(element)
            if out.count > 5 { break }
        }
        return out
    }

    public static func output(_ elements: [Element]) -> String? {
        guard !elements.isEmpty else { return nil }
        return "Accessibility text found in the marked area (when it matters, quote these strings/URLs exactly instead of reading them again from the image): "
            + elements.map(describe).joined(separator: "; ") + "."
    }
}
