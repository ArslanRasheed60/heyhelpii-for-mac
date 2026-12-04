import CoreGraphics

/// HeyHelpii's face: two Control signs (⌃) for eyes and an Option sign (⌥) for the mouth, the same strokes
/// `Resources/Brand/draw-app-icon.swift` draws on the app icon. Points are kept in the icon's 100-unit grid and mapped
/// into the mark's 48 × 31 design box, so the notch's face and the icon stay one drawing.
public enum HelpiiBrandMarkDesign {
    /// The icon grid's face spans x 24…76 and y 33…75. It is scaled by 23/42 so it is 23 units tall, top at y 4.
    public static let iconScale: CGFloat = 23.0 / 42.0

    /// One icon-grid point in design units.
    public static func fromIcon(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: 9.75 + (x - 24) * iconScale, y: 4 + (y - 33) * iconScale)
    }

    public static let leftEye = [fromIcon(24, 43), fromIcon(34, 33), fromIcon(44, 43)]
    public static let rightEye = [fromIcon(56, 43), fromIcon(66, 33), fromIcon(76, 43)]
    /// The Option sign's long stroke: top-left bar, the slope, bottom-right bar.
    public static let mouth = [fromIcon(28, 58), fromIcon(42, 58), fromIcon(57, 75), fromIcon(72, 75)]
    /// The Option sign's separate top-right bar.
    public static let mouthBar = [fromIcon(55, 58), fromIcon(72, 58)]
    /// A shut eye is a flat line at the eye's middle height (icon y 40).
    public static let shutLeftEye = [fromIcon(24, 40), fromIcon(34, 40), fromIcon(44, 40)]
    public static let shutRightEye = [fromIcon(56, 40), fromIcon(66, 40), fromIcon(76, 40)]
    /// The smile the Option sign turns into: a curve from icon (27, 59) through control (50, 86) to (73, 59).
    public static let smileStart = fromIcon(27, 59)
    public static let smileControl = fromIcon(50, 86)
    public static let smileEnd = fromIcon(73, 59)
    /// The working dots, one per part: left eye, mouth, right eye (icon y 54).
    public static let dots = [fromIcon(30, 54), fromIcon(50, 54), fromIcon(70, 54)]
    /// How high a dot hops (7 icon units).
    public static let dotHop: CGFloat = 7 * iconScale
}

/// Geometry of the layer renderer for one size. Returns nothing useful when `markWidth <= 0`.
public struct HelpiiBrandMarkLayerGeometry: Hashable, Sendable {
    public let width: CGFloat
    public let height: CGFloat
    public let originX: CGFloat
    public let originY: CGFloat
    public let scaleX: CGFloat
    public let scaleY: CGFloat
    public let lineWidth: CGFloat

    public init(markWidth: CGFloat, strokeWeight: CGFloat, bounds: CGSize) {
        width = markWidth
        height = markWidth * 31 / 48
        originX = (bounds.width - width) / 2
        originY = (bounds.height - height) / 2
        scaleX = width / 48
        scaleY = height / 31
        lineWidth = (width * 3 / 48) * strokeWeight
    }

    public static func size(markWidth: CGFloat) -> CGSize {
        CGSize(width: markWidth, height: markWidth * 31 / 48)
    }

    public func scaled(_ points: [CGPoint]) -> [CGPoint] {
        points.map { CGPoint(x: $0.x * scaleX, y: $0.y * scaleY) }
    }
}

/// The face's loops as numbers, so they can be checked without Core Animation. Every part is a path with a fixed point
/// count in every pose, because Core Animation only morphs paths with the same element count.
public enum HelpiiBrandMarkTimeline {
    public static let recolorDuration = 0.28

    /// Points per part, the same in every pose.
    public static let eyePointCount = 9
    public static let mouthPointCount = 17
    public static let barPointCount = 2

    public struct Pose: Hashable, Sendable {
        public let leftEye: [CGPoint]
        public let rightEye: [CGPoint]
        public let mouth: [CGPoint]
        public let mouthBar: [CGPoint]
        /// The Option sign's top bar fades out while the mouth is a smile or a dot.
        public let mouthBarOpacity: Double
        public let lineWidthScale: CGFloat
    }

    public struct Keyframe: Hashable, Sendable {
        public let time: Double
        public let pose: Pose
    }

    /// The face as the icon draws it.
    public static let face = Pose(
        leftEye: resample(HelpiiBrandMarkDesign.leftEye, count: eyePointCount),
        rightEye: resample(HelpiiBrandMarkDesign.rightEye, count: eyePointCount),
        mouth: resample(HelpiiBrandMarkDesign.mouth, count: mouthPointCount),
        mouthBar: HelpiiBrandMarkDesign.mouthBar,
        mouthBarOpacity: 1,
        lineWidthScale: 1
    )

    /// The right eye shut: a wink.
    public static let wink = Pose(
        leftEye: face.leftEye,
        rightEye: resample(HelpiiBrandMarkDesign.shutRightEye, count: eyePointCount),
        mouth: face.mouth,
        mouthBar: face.mouthBar,
        mouthBarOpacity: 1,
        lineWidthScale: 1
    )

    /// The Option sign bent into a smile; its top bar shrinks into the smile's right end and fades.
    public static let smile = Pose(
        leftEye: face.leftEye,
        rightEye: face.rightEye,
        mouth: curve(HelpiiBrandMarkDesign.smileStart, HelpiiBrandMarkDesign.smileControl, HelpiiBrandMarkDesign.smileEnd, count: mouthPointCount),
        mouthBar: Array(repeating: HelpiiBrandMarkDesign.smileEnd, count: barPointCount),
        mouthBarOpacity: 0,
        lineWidthScale: 1
    )

    /// Each part shrunk to a round dot (zero-length paths drawn by their round caps). `hop` lifts the left (0), middle
    /// (1) or right (2) dot.
    public static func dots(hop index: Int? = nil) -> Pose {
        let d = HelpiiBrandMarkDesign.dots
        func dot(_ i: Int, count: Int) -> [CGPoint] {
            let lift = i == index ? HelpiiBrandMarkDesign.dotHop : 0
            return Array(repeating: CGPoint(x: d[i].x, y: d[i].y - lift), count: count)
        }
        return Pose(
            leftEye: dot(0, count: eyePointCount),
            rightEye: dot(2, count: eyePointCount),
            mouth: dot(1, count: mouthPointCount),
            mouthBar: Array(repeating: d[1], count: barPointCount),
            mouthBarOpacity: 0,
            lineWidthScale: 1.9
        )
    }

    public enum Idle {
        /// Wink, wink again, then the Option sign turns into a smile and back (7.2 s).
        public static let length = 7.2
        public static func keyframes(startingAt s: Double = 0) -> [Keyframe] {
            func k(_ t: Double, _ pose: Pose) -> Keyframe { Keyframe(time: ((s + t) * 1000).rounded() / 1000, pose: pose) }
            return [
                k(0, face), k(1, face),
                k(1.15, wink), k(1.35, wink), k(1.5, face),
                k(2.5, face),
                k(2.65, wink), k(2.85, wink), k(3, face),
                k(3.8, face),
                k(4.3, smile), k(5.8, smile), k(6.3, face),
                k(7.2, face),
            ]
        }
        public static let keyframes = keyframes()
    }

    public enum Working {
        /// Bouncing dots, the dots grow into the face, the whole idle loop, then back into bouncing dots (11.8 s).
        /// The face arrives at 2.4 s, the idle loop runs to 9.6 s, and the dots are back at 10.2 s.
        public static let length = 11.8
        public static let faceAt = 2.4
        public static let dotsAgainAt = 10.2

        /// Dots hopping left, middle, right every 0.2 s, starting and ending level.
        static func hops(from start: Double, steps: Int) -> [Keyframe] {
            let order: [Int?] = [nil, 0, 1, 2]
            return (0..<steps).map { i in
                Keyframe(time: ((start + Double(i) * 0.2) * 1000).rounded() / 1000, pose: dots(hop: i == steps - 1 ? nil : order[i % order.count]))
            }
        }

        public static let keyframes: [Keyframe] =
            hops(from: 0, steps: 10)
            + Idle.keyframes(startingAt: faceAt)
            + hops(from: dotsAgainAt, steps: 9)
    }

    public enum TapBlink {
        public static let duration = 0.36
        public static let times = [0, 0.09, 0.27, 0.36]
        // Four values on four times with discrete mode.
        public static let openValues: [Double] = [0, 1, 0, 1]
        public static let shutValues: [Double] = [1, 0, 1, 0]
    }

    public static func keyTimes(_ seconds: [Double], over length: Double) -> [Double] {
        seconds.map { $0 / length }
    }

    /// `count` points along a polyline, keeping every corner as one of them, the rest spread by length.
    public static func resample(_ points: [CGPoint], count: Int) -> [CGPoint] {
        guard points.count >= 2, count >= points.count else { return points }
        let lengths = zip(points, points.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        let total = lengths.reduce(0, +)
        // Points between corners, shared by length, rounding so they add up.
        let spare = count - points.count
        var extra = lengths.map { Int((Double(spare) * $0 / total).rounded(.down)) }
        var left = spare - extra.reduce(0, +)
        for index in lengths.indices.sorted(by: { lengths[$0] > lengths[$1] }) where left > 0 {
            extra[index] += 1
            left -= 1
        }
        var out: [CGPoint] = []
        for (index, (a, b)) in zip(points, points.dropFirst()).enumerated() {
            let pieces = extra[index] + 1
            for step in 0..<pieces {
                let f = CGFloat(step) / CGFloat(pieces)
                out.append(CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f))
            }
        }
        out.append(points[points.count - 1])
        return out
    }

    /// `count` points on a quadratic curve, evenly in its parameter.
    public static func curve(_ a: CGPoint, _ c: CGPoint, _ b: CGPoint, count: Int) -> [CGPoint] {
        (0..<count).map { i in
            let t = CGFloat(i) / CGFloat(count - 1), u = 1 - t
            return CGPoint(
                x: u * u * a.x + 2 * u * t * c.x + t * t * b.x,
                y: u * u * a.y + 2 * u * t * c.y + t * t * b.y
            )
        }
    }
}

public extension HelpiiBrandMarkLayerGeometry {
    /// The stroke weight that draws the mark at `lineWidth` points when it is `markWidth` wide (the layer view strokes
    /// `markWidth·3/48·weight`), so a small mark can match the lines drawn around it.
    static func strokeWeight(markWidth: CGFloat, lineWidth: CGFloat) -> CGFloat {
        guard markWidth > 0 else { return 1 }
        return lineWidth / (markWidth * 3 / 48)
    }
}
