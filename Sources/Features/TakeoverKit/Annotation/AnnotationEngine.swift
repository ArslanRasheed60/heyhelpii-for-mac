import CoreGraphics
import Foundation

/// Every number of hold-to-annotate.
public enum AnnotationConstants {
    public static let cursorPollInterval: TimeInterval = 1.0 / 60
    public static let movementActivationThreshold: Double = 8
    public static let minimumPointSpacing: Double = 1.5
    public static let highlighterLineWidth: CGFloat = 8
    public static let strokeFadeDuration: TimeInterval = 1
    public static let dwellRadius: Double = 12
    public static let dwellMinimumDuration: TimeInterval = 0.35
    public static let baseAlpha: CGFloat = 0.55
    public static let timerDeferralFactor = 1.5
    public static let panelLevel = 1000
    /// Holds shorter than this cancel on release.
    public static let minimumHold: TimeInterval = 0.5
    /// It defaults on with no UI.
    public static let settingDefaultsKey = "screenHighlightDrawingDevelopmentPreviewEnabled"
}

public struct AnnotationDwell: Sendable, Equatable {
    public var location: CGPoint
    public var duration: TimeInterval

    public init(location: CGPoint, duration: TimeInterval) {
        self.location = location
        self.duration = duration
    }
}

/// Points are global AppKit coordinates.
public struct AnnotationStroke: Sendable, Equatable {
    public var points: [CGPoint]
    public var pointTimes: [TimeInterval]
    public var startTime: TimeInterval
    public var endTime: TimeInterval
    public var dwells: [AnnotationDwell]

    public init(points: [CGPoint], pointTimes: [TimeInterval], startTime: TimeInterval, endTime: TimeInterval, dwells: [AnnotationDwell] = []) {
        self.points = points
        self.pointTimes = pointTimes
        self.startTime = startTime
        self.endTime = endTime
        self.dwells = dwells
    }
}

public struct AnnotationEngine: Sendable, Equatable {
    public enum SampleOutcome: Sendable, Equatable {
        case ignored
        /// Below the 8 pt threshold: still armed, no panel.
        case armed
        case strokeStarted
        case strokeUpdated
    }

    public private(set) var strokes: [AnnotationStroke] = []
    public private(set) var isWatchingCursor = false
    public private(set) var holdStart: CGPoint?
    public private(set) var hasStartedStrokeThisHold = false
    public private(set) var lastSampled: CGPoint?
    public private(set) var dwellAnchor: CGPoint?
    public private(set) var dwellAnchorStart: TimeInterval?

    public init() {}

    /// Clears anything earlier; `mouseLocation` becomes the hold start.
    public mutating func start(at mouseLocation: CGPoint) {
        self = AnnotationEngine()
        isWatchingCursor = true
        holdStart = mouseLocation
    }

    public mutating func sample(_ point: CGPoint, at time: TimeInterval) -> SampleOutcome {
        guard isWatchingCursor else { return .ignored }
        guard hasStartedStrokeThisHold else {
            guard let holdStart, Self.distance(point, holdStart) >= AnnotationConstants.movementActivationThreshold else {
                return .armed
            }
            hasStartedStrokeThisHold = true
            strokes.append(AnnotationStroke(points: [holdStart, point], pointTimes: [time, time], startTime: time, endTime: time))
            lastSampled = point
            dwellAnchor = point
            dwellAnchorStart = time
            return .strokeStarted
        }
        trackDwell(point, at: time)
        if lastSampled.map({ Self.distance(point, $0) >= AnnotationConstants.minimumPointSpacing }) ?? true,
            !strokes.isEmpty
        {
            strokes[strokes.count - 1].points.append(point)
            strokes[strokes.count - 1].pointTimes.append(time)
            strokes[strokes.count - 1].endTime = time
            lastSampled = point
        }
        return .strokeUpdated
    }

    private mutating func trackDwell(_ point: CGPoint, at time: TimeInterval) {
        guard let anchor = dwellAnchor else {
            dwellAnchor = point
            dwellAnchorStart = time
            return
        }
        if Self.distance(point, anchor) > AnnotationConstants.dwellRadius {
            recordDwell(at: time)
            dwellAnchor = point
            dwellAnchorStart = time
        }
    }

    /// Stillness produces no dwell until the mouse moves away or the hold ends.
    private mutating func recordDwell(at time: TimeInterval) {
        guard let anchor = dwellAnchor, let started = dwellAnchorStart, !strokes.isEmpty,
            time - started >= AnnotationConstants.dwellMinimumDuration
        else { return }
        strokes[strokes.count - 1].dwells.append(AnnotationDwell(location: anchor, duration: time - started))
    }

    /// Release. Strokes stay for the turn to read.
    public mutating func end(at time: TimeInterval) {
        recordDwell(at: time)
        isWatchingCursor = false
        holdStart = nil
        hasStartedStrokeThisHold = false
        lastSampled = nil
        dwellAnchor = nil
        dwellAnchorStart = nil
    }

    public mutating func cancel() {
        self = AnnotationEngine()
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        hypot(a.x - b.x, a.y - b.y)
    }
}
