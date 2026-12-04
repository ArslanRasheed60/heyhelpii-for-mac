import CoreGraphics
import CursorMotionKit
import Foundation

/// `ScreenDrawingNativePenStroke`: what the painter hands over, in canvas units.
public struct PenStrokeInput: Sendable {
    public var points: [CGPoint]
    public var beginTime: Double
    public var duration: Double
    public var timing: PenStrokeEase
    /// Set by the 3D part and label strokes: the stage's pen points for the element. Other strokes pass `nil`.
    public var lateResolver: (@Sendable @MainActor () -> [CGPoint])?

    public init(
        points: [CGPoint], beginTime: Double, duration: Double, timing: PenStrokeEase,
        lateResolver: (@Sendable @MainActor () -> [CGPoint])? = nil
    ) {
        self.points = points
        self.beginTime = beginTime
        self.duration = duration
        self.timing = timing
        self.lateResolver = lateResolver
    }

    /// The stroke with its late resolver applied. An empty result leaves the points alone.
    @MainActor
    public func resolved() -> PenStrokeInput {
        guard let resolved = lateResolver?(), !resolved.isEmpty else { return self }
        var stroke = self
        stroke.points = resolved
        return stroke
    }
}

/// What one painted thing contributes to the pen.
///
/// The painter that will call these lives in a renderer package; only the numbers and the skip rules are here.
public enum PenStrokeSource {
    public static let marqueeTiming = PenStrokeEase(x1: 0.2, y1: 0.85, x2: 0.3, y2: 1)
    public static let linearTiming = PenStrokeEase(x1: 0, y1: 0, x2: 1, y2: 1)
    /// Host spots use `r = 0.1`; a circle under this radius gives the pen nothing.
    public static let minimumCircleRadius: CGFloat = 1

    /// Start corner to final corner.
    public static func marquee(from start: CGPoint, to end: CGPoint, beginTime: Double, duration: Double)
        -> PenStrokeInput
    {
        PenStrokeInput(points: [start, end], beginTime: beginTime, duration: duration, timing: marqueeTiming)
    }

    /// One linear stroke for a line of text whose `along` span is `spanStart…spanEnd` of `total`, written by an
    /// animation `(writeBegin, writeDuration)` with letter fade `letterFade`. `nil` for an empty span.
    public static func textLine(
        from start: CGPoint, to end: CGPoint, spanStart: CGFloat, spanEnd: CGFloat, total: CGFloat,
        writeBegin: Double, writeDuration: Double, letterFade: Double
    ) -> PenStrokeInput? {
        guard spanEnd > spanStart else { return nil }
        func time(_ along: CGFloat) -> Double { writeBegin + writeDuration * Double(min(1, max(0, along / total))) }
        let begin = time(spanStart)
        let finish = time(spanEnd) + letterFade / 2
        return PenStrokeInput(
            points: [start, end], beginTime: begin, duration: max(PenConstants.minimumStrokeDuration, finish - begin),
            timing: linearTiming)
    }

    /// A `swipe` highlight visits `(minX, midY)` to `(maxX, midY)` of its box.
    public static func swipeVisit(bounds: CGRect, beginTime: Double, duration: Double, timing: PenStrokeEase)
        -> PenStrokeInput
    {
        PenStrokeInput(
            points: [CGPoint(x: bounds.minX, y: bounds.midY), CGPoint(x: bounds.maxX, y: bounds.midY)],
            beginTime: beginTime, duration: duration, timing: timing)
    }

    /// A circle visits its centre, unless its radius is under 1.
    public static func circleVisit(
        center: CGPoint, radius: CGFloat, beginTime: Double, duration: Double, timing: PenStrokeEase
    ) -> PenStrokeInput? {
        guard radius >= minimumCircleRadius else { return nil }
        return PenStrokeInput(points: [center], beginTime: beginTime, duration: duration, timing: timing)
    }

    /// Other animated paths, images, photos, `scene3d` and windows visit the centre of their box.
    public static func centreVisit(bounds: CGRect, beginTime: Double, duration: Double, timing: PenStrokeEase)
        -> PenStrokeInput
    {
        PenStrokeInput(
            points: [CGPoint(x: bounds.midX, y: bounds.midY)], beginTime: beginTime, duration: duration, timing: timing)
    }
}

/// One touched mark's contribution to a batch.
public struct PenMarkContribution: Sendable {
    public var penStrokes: [PenStrokeInput]
    public var fallbackVisits: [PenStrokeInput]

    public init(penStrokes: [PenStrokeInput] = [], fallbackVisits: [PenStrokeInput] = []) {
        self.penStrokes = penStrokes
        self.fallbackVisits = fallbackVisits
    }
}

public enum PenStrokeBatch {
    /// For each touched mark in first-touched order: its pen strokes, or else its first fallback visit. Late resolvers
    /// run, then the list is sorted by begin time. Call `register` once only if this is non-empty.
    @MainActor
    public static func strokes(fromTouchedMarks marks: [PenMarkContribution]) -> [PenStrokeInput] {
        marks.flatMap { mark in mark.penStrokes.isEmpty ? Array(mark.fallbackVisits.prefix(1)) : mark.penStrokes }
            .map { $0.resolved() }
            .sorted { $0.beginTime < $1.beginTime }
    }
}
