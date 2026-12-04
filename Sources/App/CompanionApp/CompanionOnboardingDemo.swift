import HelpiiModel
import CoreGraphics
import Foundation
import AppCore
import SystemContext

/// The reply tags that point at, highlight or draw on the screen, and where their numbers land.
public enum OnboardingDemoPointing {

    public struct Reply: Equatable, Sendable {
        public var spoken: String
        public var x: Double
        public var y: Double
        public var label: String?
        public var screen: Int?
    }

    private static let tag = try! NSRegularExpression(pattern: #"\[POINT:(?:none|(\d+)\s*,\s*(\d+)(?::([^\]:\s][^\]:]*?))?(?::screen(\d+))?)\]\s*$"#)

    /// Nil when there is no tag or it says `none`.
    public static func parse(_ text: String) -> Reply? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = tag.firstMatch(in: text, range: range) else { return nil }
        func group(_ index: Int) -> String? { Range(match.range(at: index), in: text).map { String(text[$0]) } }
        guard let x = group(1).flatMap(Double.init), let y = group(2).flatMap(Double.init), let whole = Range(match.range, in: text) else { return nil }
        return Reply(
            spoken: text[..<whole.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines), x: x, y: y,
            label: group(3)?.trimmingCharacters(in: .whitespacesAndNewlines), screen: group(4).flatMap(Int.init))
    }

    /// Clamp to the image, scale to the display's points, flip into AppKit's global space.
    static func screenPoint(_ reply: Reply, capture: CompanionScreenCapture) -> CGPoint {
        let imageWidth = Double(capture.screenshotWidthInPixels), imageHeight = Double(capture.screenshotHeightInPixels)
        let width = Double(capture.displayWidthInPoints), height = Double(capture.displayHeightInPoints)
        let x = min(max(reply.x, 0), imageWidth) * (width / imageWidth)
        let y = min(max(reply.y, 0), imageHeight) * (height / imageHeight)
        return CGPoint(x: x + capture.displayFrame.minX, y: height - y + capture.displayFrame.minY)
    }

    /// The tag channel's highlight: `[HIGHLIGHT:x,y,w,h:label]` with an optional `:screenN`; the label may be empty.
    /// Any number of them, anywhere in the reply.
    private static let highlightTag = try! NSRegularExpression(
        pattern: #"\[HIGHLIGHT:\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*:\s*([^\]]*?)(?:\s*:\s*screen\s*(\d+))?\s*\]"#)

    public struct Highlight: Equatable, Sendable {
        public var x: Double, y: Double, width: Double, height: Double
        public var label: String?
        public var screen: Int?
    }

    public static func highlights(in text: String) -> [Highlight] {
        let range = NSRange(text.startIndex..., in: text)
        return highlightTag.matches(in: text, range: range).compactMap { match in
            func group(_ index: Int) -> String? { Range(match.range(at: index), in: text).map { String(text[$0]) } }
            guard let x = group(1).flatMap(Double.init), let y = group(2).flatMap(Double.init), let w = group(3).flatMap(Double.init),
                  let h = group(4).flatMap(Double.init) else { return nil }
            let label = group(5)?.trimmingCharacters(in: .whitespaces)
            return Highlight(x: x, y: y, width: w, height: h, label: label?.isEmpty == false ? label : nil, screen: group(6).flatMap(Int.init))
        }
    }

    /// The tag channel's shape: `[SHAPE:kind:x,y;x,y…:label]` with an optional `:screenN`.
    private static let shapeTag = try! NSRegularExpression(
        pattern: #"\[SHAPE:\s*(line|arrow|circle|curve|polygon)\s*:\s*((?:\s*-?\d+(?:\.\d+)?\s*,\s*-?\d+(?:\.\d+)?\s*)(?:;\s*-?\d+(?:\.\d+)?\s*,\s*-?\d+(?:\.\d+)?\s*)*)\s*:\s*([^\]]*?)(?:\s*:\s*screen\s*(\d+))?\s*\]"#)

    public struct Shape: Equatable, Sendable {
        public var kind: String
        public var points: [CGPoint]
        public var label: String?
        public var screen: Int?
    }

    /// Points split on `;`, each on `,` into exactly two numbers; a bad point is dropped; under two, no shape.
    public static func shapes(in text: String) -> [Shape] {
        let range = NSRange(text.startIndex..., in: text)
        return shapeTag.matches(in: text, range: range).compactMap { match in
            func group(_ index: Int) -> String? { Range(match.range(at: index), in: text).map { String(text[$0]) } }
            guard let kind = group(1), let list = group(2) else { return nil }
            let points = list.split(separator: ";").compactMap { pair -> CGPoint? in
                let parts = pair.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2, let x = Double(parts[0]), let y = Double(parts[1]) else { return nil }
                return CGPoint(x: x, y: y)
            }
            guard points.count >= 2 else { return nil }
            let label = group(3)?.trimmingCharacters(in: .whitespaces)
            return Shape(kind: kind.lowercased(), points: points, label: label?.isEmpty == false ? label : nil, screen: group(4).flatMap(Int.init))
        }
    }

    public static func removingShapes(_ text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        let removed = shapeTag.stringByReplacingMatches(in: text, range: range, withTemplate: "")
        return removed.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The reply without its highlight tags, spaces tidied.
    public static func removingHighlights(_ text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        let removed = highlightTag.stringByReplacingMatches(in: text, range: range, withTemplate: "")
        return removed.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func globalRect(_ highlight: Highlight, capture: CompanionScreenCapture) -> CGRect {
        func map(_ x: Double, _ y: Double) -> CGPoint {
            screenPoint(Reply(spoken: "", x: x, y: y, label: nil, screen: nil), capture: capture)
        }
        let a = map(highlight.x, highlight.y), b = map(highlight.x + highlight.width, highlight.y + highlight.height)
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: max(1, abs(a.x - b.x)), height: max(1, abs(a.y - b.y)))
    }

    private static let noneTag = try! NSRegularExpression(pattern: #"\[POINT:none\]\s*$"#)

    /// A reply ending in `[POINT:none]`, and its words without the tag.
    public static func pointsAtNothing(_ text: String) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = noneTag.firstMatch(in: text, range: range), let whole = Range(match.range, in: text) else { return nil }
        return text[..<whole.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `:screenN` when it names a capture, otherwise the cursor's screen. "no cursor screen found" ends the turn.
    static func capture(for reply: Reply, in captures: [CompanionScreenCapture]) -> CompanionScreenCapture? {
        if let screen = reply.screen, captures.indices.contains(screen - 1) { return captures[screen - 1] }
        return captures.first(where: \.isCursorScreen)
    }
}

extension CompanionFeature {
    /// Element pointing: a reply that ends in `[POINT:x,y:label]` or `[POINT:x,y:label:screenN]` sends the cursor to that place on
    /// the named capture (the cursor's screen otherwise), setting the detected element's location and frame and no arrival text.
    /// `[POINT:none]` clears the spatial guidance (`point_none`). Returns the reply without its tag, or nil when it had none.
    func pointAtElement(in text: String, captures: [CompanionScreenCapture]) -> String? {
        if let spoken = OnboardingDemoPointing.pointsAtNothing(text) {
            clearGuidance(reason: "point_none")
            return spoken
        }
        guard let reply = OnboardingDemoPointing.parse(text) else { return nil }
        if let capture = OnboardingDemoPointing.capture(for: reply, in: captures) {
            environment.features.surfaces?.setDetectedElement(
                screenLocation: OnboardingDemoPointing.screenPoint(reply, capture: capture), displayFrame: capture.displayFrame, bubbleText: nil)
        }
        return reply.spoken
    }
}

extension CompanionFeature {
    /// The voice lane reads the tag channel. Returns the reply without its highlight tags, or nil.
    func highlightRegion(in text: String, captures: [CompanionScreenCapture]) -> String? {
        let found = OnboardingDemoPointing.highlights(in: text)
        guard let first = found.first else { return nil }
        let capture: CompanionScreenCapture? = {
            if let screen = first.screen, captures.indices.contains(screen - 1) { return captures[screen - 1] }
            return captures.first(where: \.isCursorScreen) ?? captures.first
        }()
        if let capture {
            environment.features.surfaces?.setAnnotationHighlight(
                globalRect: OnboardingDemoPointing.globalRect(first, capture: capture), label: first.label, displayFrame: capture.displayFrame)
            environment.features.surfaces?.setDetectedElement(screenLocation: nil, displayFrame: nil, bubbleText: nil)
            clearGuidedTargetSurface()
        }
        return OnboardingDemoPointing.removingHighlights(text)
    }
}

extension CompanionFeature {
    /// Returns the reply without its shape tags, or nil.
    func drawShape(in text: String, captures: [CompanionScreenCapture]) -> String? {
        let found = OnboardingDemoPointing.shapes(in: text)
        guard let first = found.first else { return nil }
        let capture: CompanionScreenCapture? = {
            if let screen = first.screen, captures.indices.contains(screen - 1) { return captures[screen - 1] }
            return captures.first(where: \.isCursorScreen) ?? captures.first
        }()
        if let capture {
            let points = first.points.map {
                OnboardingDemoPointing.screenPoint(.init(spoken: "", x: $0.x, y: $0.y, label: nil, screen: nil), capture: capture)
            }
            environment.features.surfaces?.setAnnotationShape(kind: first.kind, globalPoints: points, label: first.label, displayFrame: capture.displayFrame)
            environment.features.surfaces?.setDetectedElement(screenLocation: nil, displayFrame: nil, bubbleText: nil)
            clearGuidedTargetSurface()
        }
        return OnboardingDemoPointing.removingShapes(text)
    }
}

