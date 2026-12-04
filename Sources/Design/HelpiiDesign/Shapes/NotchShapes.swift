import SwiftUI

/// The notch outline on a display with a hardware notch: the top two corners flare outward. The visible body is `width
/// - 2*top` wide. The frame includes a concave shoulder on each side.
public struct NotchSilhouetteShape: Shape {
    public var topCornerRadius: CGFloat
    public var bottomCornerRadius: CGFloat

    public init(topCornerRadius: CGFloat, bottomCornerRadius: CGFloat) {
        self.topCornerRadius = topCornerRadius
        self.bottomCornerRadius = bottomCornerRadius
    }

    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    public func path(in rect: CGRect) -> Path {
        let limit = min(rect.width, rect.height) / 2
        let top = max(0, min(topCornerRadius, limit))
        let bottom = max(0, min(bottomCornerRadius, limit))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + top, y: rect.minY + top),
            control: CGPoint(x: rect.minX + top, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX + top, y: rect.maxY - bottom))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + top + bottom, y: rect.maxY),
            control: CGPoint(x: rect.minX + top, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - top - bottom, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - top, y: rect.maxY - bottom),
            control: CGPoint(x: rect.maxX - top, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY + top))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - top, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// The notch outline on a display without a hardware notch. `topConcavity` interpolates between the concave flare (1)
/// and a plain convex pill (0), so docking morphs the corners.
public struct NotchPillShape: Shape {
    public var topCornerRadius: CGFloat
    public var bottomCornerRadius: CGFloat
    public var topConcavity: CGFloat

    public init(topCornerRadius: CGFloat, bottomCornerRadius: CGFloat, topConcavity: CGFloat) {
        self.topCornerRadius = topCornerRadius
        self.bottomCornerRadius = bottomCornerRadius
        self.topConcavity = topConcavity
    }

    public var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(topCornerRadius, bottomCornerRadius), topConcavity) }
        set {
            topCornerRadius = newValue.first.first
            bottomCornerRadius = newValue.first.second
            topConcavity = newValue.second
        }
    }

    public func path(in rect: CGRect) -> Path {
        let limit = min(rect.width, rect.height) / 2
        let top = max(0, min(topCornerRadius, limit))
        let bottom = max(0, min(bottomCornerRadius, limit))
        let concavity = max(0, min(topConcavity, 1))
        let bodyLeft = rect.minX + top * concavity
        let bodyRight = rect.maxX - top * concavity
        let capLeft = rect.minX + top * (1 - concavity)
        let capRight = rect.maxX - top * (1 - concavity)
        var path = Path()
        path.move(to: CGPoint(x: capLeft, y: rect.minY))
        path.addLine(to: CGPoint(x: capRight, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: bodyRight, y: rect.minY + top),
            control: CGPoint(x: bodyRight, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: bodyRight, y: rect.maxY - bottom))
        path.addQuadCurve(
            to: CGPoint(x: bodyRight - bottom, y: rect.maxY),
            control: CGPoint(x: bodyRight, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: bodyLeft + bottom, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: bodyLeft, y: rect.maxY - bottom),
            control: CGPoint(x: bodyLeft, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: bodyLeft, y: rect.minY + top))
        path.addQuadCurve(
            to: CGPoint(x: capLeft, y: rect.minY),
            control: CGPoint(x: bodyLeft, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

/// Which notch outline to draw and with what radii.
public enum NotchOutline: Hashable, Sendable {
    /// The presentation kinds that decide the bottom radius. `NotchCore` owns the full presentation model.
    public enum Kind: Hashable, Sendable, CaseIterable {
        case liveEvent
        case idle
        case onboardingPinned
        case textInput
        case textResponse

        public var bottomCornerRadius: CGFloat {
            switch self {
            case .liveEvent: 18
            case .idle: 14
            case .onboardingPinned: 16
            case .textInput, .textResponse: 22
            }
        }
    }

    case silhouette(top: CGFloat, bottom: CGFloat)
    case pill(top: CGFloat, bottom: CGFloat, topConcavity: CGFloat)

    /// Always 10.
    public static let topCornerRadius: CGFloat = 10
    /// `topCornerRadius + 8`: the content's horizontal inset.
    public static let contentHorizontalInset: CGFloat = topCornerRadius + 8
    /// A top inset above this means the display has a hardware notch.
    public static let hardwareNotchThreshold: CGFloat = 1

    public init(hardwareNotchTopInset: CGFloat, isFloatingSliver: Bool, kind: Kind) {
        let bottom = kind.bottomCornerRadius
        if hardwareNotchTopInset > Self.hardwareNotchThreshold {
            self = .silhouette(top: Self.topCornerRadius, bottom: bottom)
        } else if isFloatingSliver {
            self = .pill(top: bottom, bottom: bottom, topConcavity: 0)
        } else {
            self = .pill(top: Self.topCornerRadius, bottom: bottom, topConcavity: 1)
        }
    }

    public var shape: AnyShape {
        switch self {
        case .silhouette(let top, let bottom):
            AnyShape(NotchSilhouetteShape(topCornerRadius: top, bottomCornerRadius: bottom))
        case .pill(let top, let bottom, let concavity):
            AnyShape(NotchPillShape(topCornerRadius: top, bottomCornerRadius: bottom, topConcavity: concavity))
        }
    }
}
