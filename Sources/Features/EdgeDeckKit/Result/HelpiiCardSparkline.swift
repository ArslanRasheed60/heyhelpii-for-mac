import SwiftUI
import HelpiiDesign
import JobsKit

/// Its one user, `HelpiiCardView.detailContent(ink:)`, is never built in either version.
public struct HelpiiCardSparkline: View {
    public var values: [Double]
    public var ink: Color
    public var ringColor: Color
    public var circledEnd: Bool

    /// The frame `detailContent` gives it (`.frame(width: 136, height: 56)`).
    public static let size = CGSize(width: 136, height: 56)

    public init(values: [Double], ink: Color, ringColor: Color, circledEnd: Bool) {
        self.values = values
        self.ink = ink
        self.ringColor = ringColor
        self.circledEnd = circledEnd
    }

    public var body: some View {
        Canvas { context, size in
            let points = Self.points(values, in: size)
            guard let last = points.last else { return }
            context.stroke(Self.line(points), with: .color(ink), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            context.fill(Path(ellipseIn: CGRect(x: last.x - 3.2, y: last.y - 3.2, width: 6.4, height: 6.4)), with: .color(ink))
            if circledEnd {
                let ring = HelpiiHandRing.path(in: CGRect(x: last.x - 12, y: last.y - 11, width: 24, height: 22), seed: 5, overshoot: 0.18)
                context.stroke(ring, with: .color(ringColor), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
        }
        .allowsHitTesting(false)
    }

    /// Nothing under two values; inset 4, the range at least 0.0001, x over width − 16, y over height − 14 (a flat
    /// series sits at the bottom).
    public static func points(_ values: [Double], in size: CGSize) -> [CGPoint] {
        guard values.count > 1, let lo = values.min(), let hi = values.max() else { return [] }
        let range = max(hi - lo, 0.0001)
        let inset = 4.0
        return values.enumerated().map { index, value in
            let x = inset + Double(index) / Double(values.count - 1) * (size.width - inset * 2 - 8)
            let y = inset + (1 - (value - lo) / range) * (size.height - inset * 2 - 6)
            return CGPoint(x: x, y: y)
        }
    }

    /// Midpoint quad smoothing: each point is the control of a curve to the midpoint of it and the next; the last segment is a line.
    static func line(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for index in 1..<points.count {
            let previous = points[index - 1], point = points[index]
            path.addQuadCurve(to: CGPoint(x: (previous.x + point.x) / 2, y: (previous.y + point.y) / 2), control: previous)
            if index == points.count - 1 { path.addLine(to: point) }
        }
        return path
    }

    /// For the placement: both numbers when the text reads as one (digits with `,` separators, an optional sign and a currency or `%`).
    public static func number(_ text: String) -> Double? {
        let kept = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "$€£¥%+ "))
        guard !kept.isEmpty, kept.allSatisfy({ $0.isNumber || $0 == "." || $0 == "-" }) else { return nil }
        return Double(kept)
    }

    public static func series(for numbers: [HelpiiAnswer.Number]) -> [Double]? {
        guard numbers.count == 1, let number = numbers.first, let was = number.was.flatMap(Self.number), let now = Self.number(number.value)
        else { return nil }
        return [was, now]
    }
}

// `HelpiiHandRing` lives in HelpiiDesign, shared with the ink notes.

/// `HelpiiCardDots`: no fields, a grid of 2.2 pt dots every 34 pt from 17, black at 0.13. Its one user, the
/// laptop-window modifier, is never called.
public struct HelpiiCardDots: View {
    public static let step = 34.0
    public static let origin = 17.0
    public static let radius = 1.1

    public init() {}

    public var body: some View {
        Canvas { context, size in
            context.fill(Self.path(in: size), with: .color(.black.opacity(0.13)))
        }
        .allowsHitTesting(false)
    }

    static func centers(in size: CGSize) -> [CGPoint] {
        var centers: [CGPoint] = []
        var y = origin
        while y < size.height {
            var x = origin
            while x < size.width {
                centers.append(CGPoint(x: x, y: y))
                x += step
            }
            y += step
        }
        return centers
    }

    static func path(in size: CGSize) -> Path {
        var path = Path()
        for center in centers(in: size) {
            path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        return path
    }
}
