import CoreGraphics
import Foundation

/// The geometry of the thinking dots: the triangle splitting into three dots that orbit its corners. y points down and
/// the origin is the view's centre.
public enum ThinkingDotsGeometry {
    /// The triangle's height at side 16.
    public static let triangleHeight = 16 * 3.0.squareRoot() / 2
    public static let cornerRadius = 1.44
    /// `2h/3 − 2.88`, centre to the centre of a corner's rounding circle.
    public static let circumradiusToCornerCentre = 2 * triangleHeight / 3 - 2.88
    public static let dotRadius = 2.3
    public static let orbitRadius = 8.2
    public static let settleStartScale = 0.92
    public static let joinedEndRadius = 2.116
    public static let joinedEndDistance = 7.544
    public static let maxPinch = 0.96
    public static let pinchAngleFactor = 1.2
    public static let pinchMidpointTarget = 0.45
    public static let stretchFactor = 0.32

    public static let splitDuration = 0.31
    public static let settleDuration = 0.19
    /// Split plus settle.
    public static let splitTotal = 0.5
    public static let gatherMoveDuration = 0.16
    public static let gatherDuration = 0.47
    public static let fadeDuration = 0.15
    public static let holdReleaseOverlap = 0.1
    public static let stepPeriod = 0.72
    public static let stepMove = 0.44
    public static let loopPeriod = 2.16
    public static let splitOpacityKeyTime = 0.62
    public static var gatherOpacityKeyTime: Double { gatherMoveDuration / gatherDuration }
    /// Merging from this far before the loop start still animates: the dots are visible by then.
    public static let mergeAnimatesFromElapsed = -0.19

    private static let restingRadians = -35.0 * .pi / 180

    /// Slot `i` at radius `r`. Slot 0 is the apex of the triangle at its −35° resting rotation.
    public static func polar(radius: Double, slot: Int) -> CGPoint {
        let angle = Double(slot) * 2 * .pi / 3 - .pi / 2 + restingRadians
        return CGPoint(x: radius * cos(angle), y: radius * sin(angle))
    }

    /// `n = max(2, round(duration × 60))`, samples `duration × k / n` for `k = 0…n`.
    public static func samples(duration: Double) -> [Double] {
        let intervals = max(2, Int((duration * 60).rounded()))
        return (0...intervals).map { duration * Double($0) / Double(intervals) }
    }

    // MARK: Joined shape

    public struct JoinedShape: Sendable, Hashable {
        public var pinch: Double
        public var circleRadius: Double
        public var circleDistance: Double

        public init(pinch: Double, circleRadius: Double, circleDistance: Double) {
            self.pinch = pinch
            self.circleRadius = circleRadius
            self.circleDistance = circleDistance
        }

        /// Exactly the rounded triangle.
        public static let rest = JoinedShape(
            pinch: 0, circleRadius: ThinkingDotsGeometry.cornerRadius,
            circleDistance: ThinkingDotsGeometry.circumradiusToCornerCentre)
    }

    /// `t` is split progress in 0…1.
    public static func joinedShape(progress t: Double) -> JoinedShape {
        let eased = 1 - pow(1 - t, 3)
        return JoinedShape(
            pinch: maxPinch * t, circleRadius: lerp(cornerRadius, joinedEndRadius, eased),
            circleDistance: lerp(circumradiusToCornerCentre, joinedEndDistance, eased))
    }

    /// Three arcs of four cubics each and three edge cubics, so every shape interpolates with every other.
    public static func joinedPath(_ shape: JoinedShape, transform: CGAffineTransform = .identity) -> CGPath {
        let p = shape.pinch
        let r = shape.circleRadius
        let centres = (0..<3).map { polar(radius: shape.circleDistance, slot: $0) }
        let theta = Double.pi / 2 - p * pinchAngleFactor
        let edges = (0..<3).map { edge(from: centres[$0], to: centres[($0 + 1) % 3], radius: r, theta: theta, pinch: p) }

        let path = CGMutablePath()
        for index in 0..<3 {
            let arcFrom = edges[(index + 2) % 3].end
            let arcTo = edges[index].start
            if index == 0 { path.move(to: arcFrom, transform: transform) }
            addArc(to: path, centre: centres[index], radius: r, from: arcFrom, to: arcTo, transform: transform)
            let edge = edges[index]
            path.addCurve(to: edge.end, control1: edge.control1, control2: edge.control2, transform: transform)
        }
        path.closeSubpath()
        return path
    }

    struct Edge {
        var start: CGPoint
        var end: CGPoint
        var control1: CGPoint
        var control2: CGPoint
    }

    static func edge(from a: CGPoint, to b: CGPoint, radius r: Double, theta: Double, pinch p: Double) -> Edge {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let length = hypot(dx, dy)
        let u = CGPoint(x: dx / length, y: dy / length)
        var n = CGPoint(x: -u.y, y: u.x)
        if a.x * n.x + a.y * n.y < 0 { n = CGPoint(x: -n.x, y: -n.y) }
        let h0 = a.x * n.x + a.y * n.y
        let cosT = cos(theta)
        let sinT = sin(theta)

        let start = CGPoint(x: a.x + r * (cosT * u.x + sinT * n.x), y: a.y + r * (cosT * u.y + sinT * n.y))
        let end = CGPoint(x: b.x + r * (-cosT * u.x + sinT * n.x), y: b.y + r * (-cosT * u.y + sinT * n.y))
        let t1 = CGPoint(x: sinT * u.x - cosT * n.x, y: sinT * u.y - cosT * n.y)
        let t2 = CGPoint(x: -sinT * u.x - cosT * n.x, y: -sinT * u.y - cosT * n.y)
        let midpoint = lerp(r, pinchMidpointTarget - h0, p * p)
        var handle = length / 3
        if cosT > 0.0001 {
            handle = min(max((r * sinT - midpoint) / (0.75 * cosT), 0.01), 0.75 * length)
        }
        return Edge(
            start: start, end: end,
            control1: CGPoint(x: start.x + handle * t1.x, y: start.y + handle * t1.y),
            control2: CGPoint(x: end.x + handle * t2.x, y: end.y + handle * t2.y))
    }

    private static func addArc(
        to path: CGMutablePath, centre: CGPoint, radius: Double, from: CGPoint, to: CGPoint, transform: CGAffineTransform
    ) {
        let startAngle = atan2(from.y - centre.y, from.x - centre.x)
        let endAngle = atan2(to.y - centre.y, to.x - centre.x)
        var sweep = (endAngle - startAngle).truncatingRemainder(dividingBy: 2 * .pi)
        if sweep < 0 { sweep += 2 * .pi }
        let middle = startAngle + sweep / 2
        if cos(middle) * centre.x + sin(middle) * centre.y <= 0 { sweep -= 2 * .pi }

        let segments = 4
        let delta = sweep / Double(segments)
        let k = 4.0 / 3.0 * tan(delta / 4)
        var angle = startAngle
        for _ in 0..<segments {
            let next = angle + delta
            let p0 = CGPoint(x: centre.x + radius * cos(angle), y: centre.y + radius * sin(angle))
            let p1 = CGPoint(x: centre.x + radius * cos(next), y: centre.y + radius * sin(next))
            path.addCurve(
                to: p1,
                control1: CGPoint(x: p0.x - k * radius * sin(angle), y: p0.y + k * radius * cos(angle)),
                control2: CGPoint(x: p1.x + k * radius * sin(next), y: p1.y - k * radius * cos(next)),
                transform: transform)
            angle = next
        }
    }

    // MARK: Orbit

    public struct DotPose: Sendable, Hashable {
        public var center: CGPoint
        public var stretchAlong: Double
        public var stretchAcross: Double
        public var travelAngle: Double
        public var scale: Double
        /// `e > 0 ? to : from`, the slot the dot gathers into.
        public var slot: Int

        public init(
            center: CGPoint, stretchAlong: Double = 1, stretchAcross: Double = 1, travelAngle: Double = 0,
            scale: Double = 1, slot: Int
        ) {
            self.center = center
            self.stretchAlong = stretchAlong
            self.stretchAcross = stretchAcross
            self.travelAngle = travelAngle
            self.scale = scale
            self.slot = slot
        }
    }

    public static func easeInOutCubic(_ p: Double) -> Double {
        p < 0.5 ? 4 * p * p * p : 1 - pow(2 - 2 * p, 3) / 2
    }

    /// The derivative of the ease.
    public static func easeInOutCubicVelocity(_ p: Double) -> Double {
        p < 0.5 ? 12 * p * p : 3 * pow(2 - 2 * p, 2)
    }

    /// Dot `index` at loop time `τ`: a straight chord between slots, one jump every 0.72 s.
    public static func pose(loopTime: Double, index: Int) -> DotPose {
        let wrapped = max(0, loopTime).truncatingRemainder(dividingBy: loopPeriod)
        let step = Int(floor(wrapped / stepPeriod))
        let p = min(max((wrapped - Double(step) * stepPeriod) / stepMove, 0), 1)
        let fromSlot = (index + step) % 3
        let toSlot = (index + step + 1) % 3
        let a = polar(radius: orbitRadius, slot: fromSlot)
        let b = polar(radius: orbitRadius, slot: toSlot)
        let e = easeInOutCubic(p)
        let along = 1 + stretchFactor * (easeInOutCubicVelocity(p) / 3)
        return DotPose(
            center: CGPoint(x: lerp(a.x, b.x, e), y: lerp(a.y, b.y, e)), stretchAlong: along,
            stretchAcross: 1 / along.squareRoot(), travelAngle: atan2(b.y - a.y, b.x - a.x), scale: 1,
            slot: e > 0 ? toSlot : fromSlot)
    }

    /// The pose gathering starts from: the orbit's, or the dot's resting slot before the loop has begun.
    public static func gatherStartPose(elapsed: Double, index: Int) -> DotPose {
        guard elapsed < 0 else { return pose(loopTime: elapsed, index: index) }
        return DotPose(center: polar(radius: orbitRadius, slot: index), slot: index)
    }

    public static func settleScale(_ x: Double) -> Double {
        settleStartScale + (1 - settleStartScale) * (1 - exp(-7 * x) * cos(9 * x))
    }

    static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
}

private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> Double { a + (b - a) * t }

/// The keyframe tables of the dots' timeline. Layer space is applied by `ThinkingDotsLayers`.
public enum ThinkingDotsTimeline {
    public typealias Geometry = ThinkingDotsGeometry

    /// Joined shape at `t = sample / 0.31`.
    public static var splitShapes: [Geometry.JoinedShape] {
        Geometry.samples(duration: Geometry.splitDuration).map {
            Geometry.joinedShape(progress: $0 / Geometry.splitDuration)
        }
    }

    /// Reversed: joined shape at `1 − sample / 0.31`.
    public static var mergeShapes: [Geometry.JoinedShape] {
        Geometry.samples(duration: Geometry.splitDuration).map {
            Geometry.joinedShape(progress: 1 - $0 / Geometry.splitDuration)
        }
    }

    public static var settleScales: [Double] {
        Geometry.samples(duration: Geometry.settleDuration).map { Geometry.settleScale($0 / Geometry.settleDuration) }
    }

    public static func settlePositions(index: Int) -> [CGPoint] {
        settleScales.map { Geometry.polar(radius: $0 * Geometry.orbitRadius, slot: index) }
    }

    /// One orbit period at 60 Hz. The last value is overwritten with the first so the loop closes.
    public static func orbitPoses(index: Int) -> [Geometry.DotPose] {
        var poses = Geometry.samples(duration: Geometry.loopPeriod).map { Geometry.pose(loopTime: $0, index: index) }
        poses[poses.count - 1] = poses[0]
        return poses
    }
}
