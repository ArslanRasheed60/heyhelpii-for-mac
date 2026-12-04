import CoreGraphics
import CursorMotionKit
import Foundation

/// A stroke in local pen points.
public struct PenStroke: Sendable, Hashable {
    public var points: [CGPoint]
    /// Cumulative, with `lengths[0] = 0`.
    public var lengths: [CGFloat]
    public var beginTime: Double
    /// At least 0.05.
    public var duration: Double
    public var timing: PenUnitBezier

    public init(points: [CGPoint], beginTime: Double, duration: Double, timing: PenStrokeEase) {
        self.points = points
        lengths = PenPolyline.cumulativeLengths(points)
        self.beginTime = beginTime
        self.duration = max(PenConstants.minimumStrokeDuration, duration)
        self.timing = PenUnitBezier(timing)
    }

    public init(input: PenStrokeInput, pointsPerUnit: CGFloat, displaySize: CGSize) {
        self.init(
            points: input.points.map {
                PenCoordinates.penPoint(ink: $0, pointsPerUnit: pointsPerUnit, in: displaySize)
            },
            beginTime: input.beginTime, duration: input.duration, timing: input.timing)
    }

    public var endTime: Double { beginTime + duration }

    public func tip(at t: Double) -> CGPoint? {
        PenPolyline.tip(
            points: points, lengths: lengths, beginTime: beginTime, duration: duration, timing: timing, at: t)
    }
}

/// An arc filling a time window.
public struct PenFlight: Sendable, Hashable {
    public var path: PointingFlightPath
    public var startTime: Double
    public var endTime: Double

    public init(path: PointingFlightPath, startTime: Double, endTime: Double) {
        self.path = path
        self.startTime = startTime
        self.endTime = endTime
    }

    /// `nil` outside `startTime ..< endTime`.
    public func progress(at t: Double) -> Double? {
        guard t >= startTime, t < endTime else { return nil }
        return (t - startTime) / max(PenConstants.minimumFlightSpan, endTime - startTime)
    }

    /// `min(1.2, max(distance / 800, 0.45))`, the cross-screen fly-in.
    public static func flyInDuration(distance: CGFloat) -> Double {
        min(
            PenConstants.flyInMaximumDuration,
            max(Double(distance / PenConstants.flyInSpeed), PenConstants.flyInMinimumDuration))
    }
}

/// The pen's pose relative to its resting −35°, which is baked into the path.
public struct PenTurn: Sendable, Hashable {
    public var angleDegrees: Double
    public var scale: CGFloat

    public init(angleDegrees: Double, scale: CGFloat) {
        self.angleDegrees = angleDegrees
        self.scale = scale
    }

    public static let rest = PenTurn(angleDegrees: 0, scale: 1)
}

/// A motion simulated ahead of time at 120 Hz.
public struct PenTrajectory: Sendable, Hashable {
    public var startTime: Double
    public var positions: [CGPoint]
    public var velocities: [CGVector]
    public var turns: [PenTurn]
    public var isSettled: Bool

    public var duration: Double { Double(positions.count - 1) / PenConstants.trajectoryRate }

    public var keyTimes: [Double] {
        let last = Double(max(1, positions.count - 1))
        return positions.indices.map { Double($0) / last }
    }

    public var hasTurn: Bool { turns.contains { $0 != .rest } }

    /// How long after a build the rest item should fire.
    public func restDelay(elapsedSinceBuild elapsed: Double) -> Double {
        max(0, duration - elapsed) + (isSettled ? PenConstants.restAfterSettled : PenConstants.restAfterHorizon)
    }
}

/// The pen's plan: strokes, the flights between them and the sampled motion.
///
/// Time is always an input. `layerPosition` stands for the layer's model position, which only matters before the first
/// trajectory exists.
public struct PenPlanner: Sendable, Hashable {
    public private(set) var strokes: [PenStroke] = []
    public private(set) var flights: [PenFlight] = []
    public private(set) var trajectoryStart = 0.0
    public private(set) var trajectoryPositions: [CGPoint] = []
    public private(set) var trajectoryVelocities: [CGVector] = []

    public init() {}

    // MARK: State changes

    public mutating func begin(at now: Double, position: CGPoint) {
        trajectoryStart = now
        trajectoryPositions = [position]
        trajectoryVelocities = [.zero]
        strokes = []
        flights = []
    }

    /// Strokes and flights go on hand back and reclaim; the trajectory stays.
    public mutating func clearStrokesAndFlights() {
        strokes = []
        flights = []
    }

    public mutating func clearAll() { self = PenPlanner() }

    public mutating func append(_ stroke: PenStroke) { strokes.append(stroke) }

    public mutating func append(_ flight: PenFlight) { flights.append(flight) }

    public mutating func addFlyIn(from position: CGPoint, to target: CGPoint, start: Double) {
        flights.append(
            PenFlight(
                path: PointingFlightPath(from: position, to: target),
                startTime: start,
                endTime: start + PenFlight.flyInDuration(distance: (target - position).length)))
    }

    public mutating func prune(now: Double) {
        strokes.sort { $0.beginTime < $1.beginTime }
        strokes.removeAll { $0.endTime < now - PenConstants.retentionSeconds }
        flights.removeAll { $0.endTime < now - PenConstants.retentionSeconds }
    }

    // MARK: Flights

    /// Appends a flight for each future stroke with a long enough gap and hop. A flight's time window is the gap and
    /// nothing else, so it lands exactly as the ink begins.
    public mutating func planFlights(now: Double, layerPosition: CGPoint = .zero) {
        for (index, stroke) in strokes.enumerated() {
            guard stroke.beginTime > now, let landing = stroke.points.first else { continue }
            let isPlanned = flights.contains {
                abs($0.endTime - stroke.beginTime) < PenConstants.flightMatchTolerance
                    && $0.path.endPosition == landing
            }
            if isPlanned { continue }

            let earlier = strokes[..<index].filter { $0.beginTime < stroke.beginTime }
            let previousEnd = earlier.map(\.endTime).max() ?? now
            let departure = max(now, previousEnd)
            if stroke.beginTime - departure < PenConstants.minimumFlightGap { continue }
            if let lastFlightEnd = flights.map(\.endTime).max(),
                lastFlightEnd - PenConstants.flightMatchTolerance > stroke.beginTime
            {
                continue
            }

            let current = sample(at: now, layerPosition: layerPosition).position
            var from = current
            if previousEnd > now {
                from = earlier.max { $0.endTime < $1.endTime }?.points.last ?? current
            }
            if (landing - from).length < PenConstants.minimumFlightHop { continue }
            flights.append(
                PenFlight(
                    path: PointingFlightPath(from: from, to: landing), startTime: departure,
                    endTime: stroke.beginTime))
        }
    }

    // MARK: Reading the plan

    public func target(at t: Double) -> CGPoint {
        for flight in flights.reversed() {
            if let progress = flight.progress(at: t) { return flight.path.pose(atProgress: progress).position }
        }
        guard let firstStroke = strokes.first else { return trajectoryPositions.last ?? .zero }
        guard let current = strokes.last(where: { $0.beginTime <= t }) else {
            return firstStroke.points.first ?? .zero
        }
        return current.tip(at: t) ?? .zero
    }

    public func turn(at t: Double) -> PenTurn {
        for flight in flights.reversed() {
            guard let progress = flight.progress(at: t) else { continue }
            let pose = flight.path.pose(atProgress: progress)
            var angle = (pose.rotationDegrees - CursorConstants.restingRotationDegrees)
                .truncatingRemainder(dividingBy: 360)
            if angle > 180 { angle -= 360 }
            if angle < -180 { angle += 360 }
            let envelope = min(1, min(progress, 1 - progress) / PenConstants.turnEaseFraction)
            return PenTurn(angleDegrees: angle * PointingFlightPath.smoothstep(envelope), scale: pose.scale)
        }
        return .rest
    }

    /// Position and velocity on the stored trajectory.
    public func sample(at t: Double, layerPosition: CGPoint = .zero) -> (position: CGPoint, velocity: CGVector) {
        guard let first = trajectoryPositions.first, let firstVelocity = trajectoryVelocities.first else {
            return (layerPosition, .zero)
        }
        let s = (t - trajectoryStart) * PenConstants.trajectoryRate
        if s <= 0 { return (first, firstVelocity) }
        let i = Int(s)
        let count = trajectoryPositions.count
        guard i < count - 1 else { return (trajectoryPositions[count - 1], trajectoryVelocities[count - 1]) }
        let f = CGFloat(s - Double(i))
        let p0 = trajectoryPositions[i]
        let p1 = trajectoryPositions[i + 1]
        let v0 = trajectoryVelocities[i]
        let v1 = trajectoryVelocities[i + 1]
        return (
            CGPoint(x: p0.x + (p1.x - p0.x) * f, y: p0.y + (p1.y - p0.y) * f),
            CGVector(dx: v0.dx + (v1.dx - v0.dx) * f, dy: v0.dy + (v1.dy - v0.dy) * f)
        )
    }

    // MARK: Simulation

    /// Simulates from the current position and velocity, stores the result and returns it for the layers: exact arc
    /// positions during flights, a critically damped chase otherwise.
    @discardableResult
    public mutating func buildTrajectory(now: Double, layerPosition: CGPoint = .zero) -> PenTrajectory {
        var (position, velocity) = sample(at: now, layerPosition: layerPosition)
        let lastEnd = strokes.map(\.endTime).max() ?? now
        let horizon = max(lastEnd, now) + PenConstants.trajectoryHorizonSeconds
        let dt = PenConstants.trajectoryStep

        var positions = [position]
        var velocities = [velocity]
        var turns = [turn(at: now)]
        var isSettled = false
        var t = now
        while t < horizon {
            t += dt
            let target = target(at: t)
            if flights.contains(where: { $0.progress(at: t) != nil }) {
                velocity = (target - position) / CGFloat(dt)
                position = target
                positions.append(position)
                velocities.append(velocity)
                turns.append(turn(at: t))
                continue
            }
            let step = PenChase.step(position: position, velocity: velocity, target: target, dt: dt)
            velocity = step.velocity
            position = target + step.offset
            if t >= lastEnd, step.offset.length < PenConstants.settleDistance, velocity.length < PenConstants.settleSpeed
            {
                positions.append(target)
                velocities.append(.zero)
                turns.append(.rest)
                isSettled = true
                break
            }
            positions.append(position)
            velocities.append(velocity)
            turns.append(.rest)
        }

        trajectoryStart = now
        trajectoryPositions = positions
        trajectoryVelocities = velocities
        return PenTrajectory(
            startTime: now, positions: positions, velocities: velocities, turns: turns, isSettled: isSettled)
    }
}
