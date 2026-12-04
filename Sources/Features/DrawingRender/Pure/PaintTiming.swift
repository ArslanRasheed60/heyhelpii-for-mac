import CoreGraphics
import DrawingMarks
import CursorMotionKit
import DrawingPen
import Foundation

/// A spec made absolute against the painter's clock.
public struct ResolvedSpec: Sendable, Hashable {
    public var name: AnimationName
    public var duration: Double
    public var begin: Double
    public var curve: CubicBezier

    public init(name: AnimationName, duration: Double, begin: Double, curve: CubicBezier) {
        self.name = name
        self.duration = duration
        self.begin = begin
        self.curve = curve
    }

    /// `duration = max(0.001, dur)`; `begin = max(now, declaredAt + delay)`. A late spec plays in full from now.
    public init(_ spec: AnimationSpec, declaredAt: Double, now: Double) {
        self.init(name: spec.name, duration: spec.hostDuration, begin: spec.hostBegin(declaredAt: declaredAt, now: now), curve: spec.curve)
    }

    public var end: Double { begin + duration }
    public var penEase: PenStrokeEase { PenStrokeEase(x1: curve.x1, y1: curve.y1, x2: curve.x2, y2: curve.y2) }
}

/// The part of `DrawingPacing.PaintedSchedule` the painter reads. Its property names match, so the host conforms it
/// with an empty extension; this package does not depend on `DrawingPacing`.
public protocol PaintScheduling: Sendable {
    var start: Double { get }
    var scale: Double { get }
    /// When the last animation really ends.
    var realEnd: Double { get }
}

public struct MarkPaintTiming: Sendable {
    public var mark: Int
    public var beginTime: Double
    public var endTime: Double
    public var penStrokes: [PenStrokeInput]

    public init(mark: Int, beginTime: Double, endTime: Double, penStrokes: [PenStrokeInput]) {
        self.mark = mark
        self.beginTime = beginTime
        self.endTime = endTime
        self.penStrokes = penStrokes
    }
}

/// What one mark collected during a batch: `UnitResult`, merged by `min(begin)`, `max(end)`.
struct MarkResultCollector {
    var order: [Int] = []
    var contributions: [Int: PenMarkContribution] = [:]
    var windows: [Int: (begin: Double, end: Double)] = [:]

    mutating func touch(_ mark: Int) {
        if contributions[mark] == nil {
            contributions[mark] = PenMarkContribution()
            order.append(mark)
        }
    }

    mutating func widen(_ mark: Int, begin: Double, end: Double) {
        touch(mark)
        if let w = windows[mark] {
            windows[mark] = (Swift.min(w.begin, begin), Swift.max(w.end, end))
        } else {
            windows[mark] = (begin, end)
        }
    }

    mutating func addStroke(_ mark: Int, _ stroke: PenStrokeInput) {
        touch(mark)
        contributions[mark]?.penStrokes.append(stroke)
        widen(mark, begin: stroke.beginTime, end: stroke.beginTime + stroke.duration)
    }

    mutating func addVisit(_ mark: Int, _ stroke: PenStrokeInput) {
        touch(mark)
        contributions[mark]?.fallbackVisits.append(stroke)
        widen(mark, begin: stroke.beginTime, end: stroke.beginTime + stroke.duration)
    }

    func timings() -> [MarkPaintTiming] {
        order.compactMap { mark in
            guard let w = windows[mark] else { return nil }
            return MarkPaintTiming(mark: mark, beginTime: w.begin, endTime: w.end, penStrokes: contributions[mark]?.penStrokes ?? [])
        }
    }

    var marksInOrder: [PenMarkContribution] { order.compactMap { contributions[$0] } }
}

/// Finished pen masks waiting to come off. Single earliest deadline, floored 0.01 s ahead.
public struct MaskRemovalQueue<Item> {
    public struct Entry {
        public var time: Double
        public var generation: Int
        public var item: Item
    }

    public private(set) var entries: [Entry] = []

    public init() {}

    public mutating func add(time: Double, generation: Int, item: Item) {
        entries.append(Entry(time: time, generation: generation, item: item))
    }

    public mutating func removeAll() { entries.removeAll() }

    /// Seconds until the timer must fire, or nil with nothing pending.
    public func nextDelay(now: Double) -> Double? {
        entries.map(\.time).min().map { Swift.max(PainterConstants.maskRemovalTimerFloor, $0 - now) }
    }

    /// Due entries of the current generation. Stale generations are dropped.
    public mutating func takeDue(now: Double, generation: Int) -> [Item] {
        var due: [Item] = []
        entries.removeAll { entry in
            if entry.generation != generation { return true }
            if entry.time <= now {
                due.append(entry.item)
                return true
            }
            return false
        }
        return due
    }

    /// A mask stays while it has a `strokeEnd` animation, or `strokeEnd < 0.999`.
    public static func shouldRemove(hasStrokeEndAnimation: Bool, strokeEnd: Double) -> Bool {
        !hasStrokeEndAnimation && strokeEnd >= PainterConstants.maskRemovalMinimumStrokeEnd
    }
}

/// `data-glow` already validated by the board; repeat the host's clamps.
public enum GlowRule {
    public static func normalized(opacity: Double, radius: Double) -> (opacity: Double, radius: Double)? {
        guard opacity > 0, radius > 0 else { return nil }
        return (Swift.min(1, opacity), radius)
    }
}

/// How a query decides a photo layer's first paint.
public struct PhotoPlan: Sendable, Hashable {
    public enum Arrival: Sendable, Hashable {
        /// A nil image: the grey placeholder stays.
        case keepPlaceholder
        /// A favicon: `contents` on the layer, no animation.
        case setContents
        /// A photo in time: a sublayer inside the layer's own `fadein`.
        case sublayerStill
        /// A late photo: a sublayer with the `photoArrives` group.
        case sublayerAnimated
    }

    public static let placeholder = CSSColor(red: 0.88, green: 0.89, blue: 0.91)
    public static let faviconOpacity = 0.7
    public static let lateScale = PainterConstants.photoArrivalStartScale
    public static let lateDuration = PainterConstants.photoArrivalDuration
    public static let lateCurve = CubicBezier(0.22, 1, 0.36, 1)

    public var isFavicon: Bool

    public init(query: String) {
        isFavicon = query.lowercased().hasPrefix("favicon:")
    }

    public var placeholderColour: CSSColor? { isFavicon ? nil : PhotoPlan.placeholder }
    public var gravityIsFill: Bool { !isFavicon }
    public var initialOpacity: Double { isFavicon ? PhotoPlan.faviconOpacity : 1 }

    public func arrival(hasImage: Bool, now: Double, promised: Double) -> Arrival {
        if !hasImage { return .keepPlaceholder }
        if isFavicon { return .setContents }
        return now <= promised ? .sublayerStill : .sublayerAnimated
    }
}
