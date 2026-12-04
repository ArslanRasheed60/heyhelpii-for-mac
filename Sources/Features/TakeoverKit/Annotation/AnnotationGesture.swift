import CoreGraphics
import Foundation

public enum AnnotationStrokeShape: Int, Sendable, Equatable {
    case circle
    case line
    case scribble
}

/// The words for a stroke.
public enum AnnotationGesture {
    /// nil when no stroke has at least 2 points.
    public static func sentence(strokes: [AnnotationStroke], screens: [CGRect]) -> String? {
        let parts = strokes.filter { $0.points.count >= 2 }.map { part(for: $0, screens: screens) }
        let closing = "Take this as precisely what they mean to point at."
        switch parts.count {
        case 0:
            return nil
        case 1:
            return "While asking, the user \(parts[0]). \(closing)"
        default:
            // Unreachable from a real hold, which makes one stroke at most.
            let listed = parts.enumerated().map { ($0 == 0 ? "first " : "then ") + $1 }.joined(separator: ", ")
            return "While asking, the user drew \(parts.count) marks in order — \(listed). \(closing)"
        }
    }

    public static func part(for stroke: AnnotationStroke, screens: [CGRect]) -> String {
        let shape = shape(of: stroke.points)
        let startRegion = stroke.points.first.map { regionName($0, screens: screens) } ?? "center"
        let endRegion = stroke.points.last.map { regionName($0, screens: screens) } ?? "center"
        let centerRegion = regionName(centroid(of: stroke.points), screens: screens)

        var text: String
        switch shape {
        case .circle:
            text = "circled the \(centerRegion) area"
        case .scribble:
            text = "scribbled over the \(centerRegion) area"
        case .line:
            text = startRegion == endRegion
                ? "drew a line across the \(startRegion) area"
                : "drew a line from the \(startRegion) toward the \(endRegion)"
        }
        if shape != .line, startRegion != endRegion {
            text += ", moving from the \(startRegion) toward the \(endRegion)"
        }
        if let longest = stroke.dwells.max(by: { $0.duration < $1.duration }) {
            let seconds = (longest.duration * 10).rounded() / 10
            text += ", pausing about \(String(format: "%.1f", seconds))s on the \(regionName(longest.location, screens: screens))"
        }
        return text
    }

    public static func shape(of points: [CGPoint]) -> AnnotationStrokeShape {
        guard points.count >= 2 else { return .scribble }
        let bounds = boundingBox(of: points)
        let diagonal = hypot(bounds.width, bounds.height)
        guard diagonal > 1 else { return .scribble }
        let longer = max(bounds.width, bounds.height)
        let shorter = min(bounds.width, bounds.height)
        if longer > 1, shorter / longer < 0.2 { return .line }
        if abs(winding(of: points)) >= 1.25 * .pi { return .circle }
        if AnnotationEngine.distance(points[0], points[points.count - 1]) < 0.45 * diagonal { return .circle }
        return .scribble
    }

    /// Sum of angle steps about the centroid, each wrapped to ±π.
    public static func winding(of points: [CGPoint]) -> Double {
        let center = centroid(of: points)
        var total = 0.0
        for index in points.indices.dropFirst() {
            let previous = atan2(points[index - 1].y - center.y, points[index - 1].x - center.x)
            let current = atan2(points[index].y - center.y, points[index].x - center.x)
            var step = current - previous
            while step > .pi { step -= 2 * .pi }
            while step < -.pi { step += 2 * .pi }
            total += step
        }
        return total
    }

    /// Mean of the points.
    public static func centroid(of points: [CGPoint]) -> CGPoint {
        guard !points.isEmpty else { return .zero }
        let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / CGFloat(points.count), y: sum.y / CGFloat(points.count))
    }

    public static func boundingBox(of points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .null }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in points {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Normalized on the first screen containing the point, else the first screen, else the unit square; `ny` runs down
    /// from the top.
    public static func regionName(_ point: CGPoint, screens: [CGRect]) -> String {
        let screen = screens.first { $0.contains(point) } ?? screens.first ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let nx = (point.x - screen.minX) / max(1, screen.width)
        let ny = (screen.maxY - point.y) / max(1, screen.height)
        let horizontal = nx < 0.34 ? "left" : (nx < 0.67 ? "center" : "right")
        let vertical = ny < 0.34 ? "top" : (ny < 0.67 ? "middle" : "bottom")
        switch (vertical, horizontal) {
        case ("middle", "center"): return "center"
        case ("middle", _): return horizontal
        case (_, "center"): return vertical
        default: return "\(vertical)-\(horizontal)"
        }
    }

    /// No ink, or no card frame: the note gets neither card sentence.
    public static func inkCenter(strokes: [AnnotationStroke]) -> CGPoint? {
        let points = strokes.flatMap(\.points)
        guard !points.isEmpty else { return nil }
        let bounds = boundingBox(of: points)
        return CGPoint(x: bounds.midX, y: bounds.midY)
    }
}

public enum AnnotationTurnText {
    public static func stableNote(gesture: String) -> String {
        "\nWhile asking, they marked an area of the screen: \(gesture)"
    }

    /// The `highlight` JSON on a brain turn.
    public static func highlight(gesture: String, elements: String?) -> TakeoverJSONObject {
        ["gesture": .string(gesture), "text": .string(elements ?? "")]
    }

    /// One capture's label. Only the cursor's screen carries the app, gesture and elements.
    public static func captureLabel(
        _ label: String, pixelSize: CGSize, isCursorScreen: Bool, activeAppName: String?, activeAppBundle: String?,
        gesture: String?, elements: String?
    ) -> String {
        var text = "\(label) (image dimensions: \(Int(pixelSize.width))x\(Int(pixelSize.height)) pixels)"
        guard isCursorScreen else { return text }
        if let activeAppName, let activeAppBundle {
            text += " — active app: \(activeAppName) (\(activeAppBundle))"
        }
        if let gesture { text += " — \(gesture)" }
        if let elements { text += " — \(elements)" }
        return text
    }

    /// Added to a job's brief, after a blank line, when the last-submitted gesture exists.
    public static func jobBrief(_ brief: String, gesture: String?, elements: String?) -> String {
        guard let gesture else { return brief }
        let parts = ["The user highlighted part of the attached screenshot before handing this off — focus on what they marked.", gesture, elements]
        return brief + "\n\n" + parts.compactMap { $0 }.joined(separator: " ")
    }

    public static func gestureLog(_ gesture: String?) -> String {
        "[Annotation] PTT gesture summary: \(gesture ?? "<none — user drew nothing>")"
    }
}
