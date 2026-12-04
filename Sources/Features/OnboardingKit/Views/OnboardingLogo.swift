import HelpiiDesign
import SwiftUI

/// One moment of the logo's face: where each stroke is, in the face's 48 × 31 design box.
struct OnboardingLogoPose: Equatable {
    var leftEye: [CGPoint]
    var rightEye: [CGPoint]
    var mouth: [CGPoint]
    var mouthBar: [CGPoint]
    var mouthBarOpacity: Double

    init(_ pose: HelpiiBrandMarkTimeline.Pose) {
        leftEye = pose.leftEye
        rightEye = pose.rightEye
        mouth = pose.mouth
        mouthBar = pose.mouthBar
        mouthBarOpacity = pose.mouthBarOpacity
    }

    /// The pose part of the way from this one to `other`: 0 is this one, 1 is the other.
    func mixed(with other: OnboardingLogoPose, amount: Double) -> OnboardingLogoPose {
        var result = self
        result.leftEye = Self.mix(leftEye, other.leftEye, amount)
        result.rightEye = Self.mix(rightEye, other.rightEye, amount)
        result.mouth = Self.mix(mouth, other.mouth, amount)
        result.mouthBar = Self.mix(mouthBar, other.mouthBar, amount)
        result.mouthBarOpacity = mouthBarOpacity + (other.mouthBarOpacity - mouthBarOpacity) * amount
        return result
    }

    private static func mix(_ a: [CGPoint], _ b: [CGPoint], _ amount: Double) -> [CGPoint] {
        guard a.count == b.count else { return amount < 0.5 ? a : b }
        let k = CGFloat(amount)
        return zip(a, b).map { from, to in CGPoint(x: from.x + (to.x - from.x) * k, y: from.y + (to.y - from.y) * k) }
    }
}

/// The face's idle loop as a function of time: it winks, winks again, then smiles and comes back. The poses and their
/// times are the ones the logo uses everywhere else in the app (`HelpiiBrandMarkTimeline.Idle`).
enum OnboardingLogoMotion {
    static var length: Double { HelpiiBrandMarkTimeline.Idle.length }
    /// The face at rest, as the app icon draws it.
    static let still = OnboardingLogoPose(HelpiiBrandMarkTimeline.face)
    /// The right eye shut.
    static let winking = OnboardingLogoPose(HelpiiBrandMarkTimeline.wink)
    /// The mouth bent into a smile, its top bar gone.
    static let smiling = OnboardingLogoPose(HelpiiBrandMarkTimeline.smile)

    /// The pose at `time` seconds. The loop repeats, so any time is fine.
    static func pose(at time: Double) -> OnboardingLogoPose {
        let frames = HelpiiBrandMarkTimeline.Idle.keyframes
        guard frames.count > 1, length > 0, time.isFinite else { return still }
        var moment = time.truncatingRemainder(dividingBy: length)
        if moment < 0 { moment += length }
        guard let next = frames.firstIndex(where: { $0.time > moment }), next > 0 else {
            return OnboardingLogoPose(frames[frames.count - 1].pose)
        }
        let from = frames[next - 1]
        let to = frames[next]
        let span = to.time - from.time
        let raw = span > 0 ? (moment - from.time) / span : 1
        // Ease in and out of every pose, so a wink closes and opens softly.
        let eased = raw * raw * (3 - 2 * raw)
        return OnboardingLogoPose(from.pose).mixed(with: OnboardingLogoPose(to.pose), amount: eased)
    }
}

/// Strokes given in the face's 48 × 31 design box, fitted to the rect.
struct OnboardingLogoStrokes: Shape {
    var strokes: [[CGPoint]]

    func path(in rect: CGRect) -> Path {
        let scaleX = rect.width / 48
        let scaleY = rect.height / 31
        var path = Path()
        for points in strokes where !points.isEmpty {
            path.addLines(points.map { CGPoint(x: rect.minX + $0.x * scaleX, y: rect.minY + $0.y * scaleY) })
        }
        return path
    }
}

/// The logo's face, alive: it winks and smiles on a loop. SwiftUI draws it, so it can be scaled, turned and faded like
/// any other view (the hello page hatches it and flies it to the notch). It stays still under Reduce Motion.
/// `width` is the width of the face's whole design box; the strokes themselves span about six tenths of it.
struct OnboardingLogoFace: View {
    var width: CGFloat
    var color: Color
    var strokeWeight: CGFloat = 1.25
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let size = HelpiiBrandMarkLayerGeometry.size(markWidth: width)
        Group {
            if reduceMotion {
                drawing(OnboardingLogoMotion.still)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    drawing(OnboardingLogoMotion.pose(at: context.date.timeIntervalSinceReferenceDate))
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }

    private func drawing(_ pose: OnboardingLogoPose) -> some View {
        let style = StrokeStyle(lineWidth: width * 3 / 48 * strokeWeight, lineCap: .round, lineJoin: .round)
        return ZStack {
            OnboardingLogoStrokes(strokes: [pose.leftEye, pose.rightEye, pose.mouth]).stroke(color, style: style)
            // The Option sign's top bar fades away while the mouth is a smile.
            OnboardingLogoStrokes(strokes: [pose.mouthBar]).stroke(color, style: style).opacity(pose.mouthBarOpacity)
        }
    }
}

/// HeyHelpii's logo as the app icon shows it, with the face alive: white on the green-to-blue tile.
struct OnboardingLogoTile: View {
    var side: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.227, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(
                colors: [TourPalette.hex(0x22C55E), TourPalette.hex(0x14B8A6), TourPalette.hex(0x3B82F6)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
            // A soft light in the top-left corner, as on the icon.
            shape.fill(RadialGradient(
                colors: [.white.opacity(0.32), .white.opacity(0)],
                center: UnitPoint(x: 0.28, y: 0.22), startRadius: 0, endRadius: side * 0.5))
            // Sized and placed as on the icon: the strokes span about half the tile and sit a little below its middle.
            OnboardingLogoFace(width: side * 0.876, color: .white, strokeWeight: 1.28)
                .offset(y: side * 0.04)
                .shadow(color: TourPalette.hex(0x0B3A5C).opacity(0.3), radius: side * 0.024, y: side * 0.01)
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .accessibilityHidden(true)
    }
}
