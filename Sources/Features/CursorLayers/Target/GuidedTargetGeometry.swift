import CoreGraphics
import CursorMotionKit
import Foundation
import SwiftUI

/// A guided target for this display, in local points.
public struct GuidedTargetVisual: Sendable, Equatable, Identifiable {
    public var id: UUID
    public var center: CGPoint
    /// The element's frame when one is known. `nil` draws a circle of `radius`.
    public var elementFrame: CGRect?
    public var radius: CGFloat
    public var label: String?

    public init(id: UUID, center: CGPoint, elementFrame: CGRect? = nil, radius: CGFloat = 0, label: String? = nil) {
        self.id = id
        self.center = center
        self.elementFrame = elementFrame
        self.radius = radius
        self.label = label
    }
}

/// The target box and its reveal.
public struct GuidedTargetGeometry: Sendable, Equatable {
    public static let frameExpansion: CGFloat = 5
    public static let maximumCornerRadius: CGFloat = 12
    public static let minimumCircleSide: CGFloat = 20
    public static let minimumRevealedSide: CGFloat = 4
    public static let containerPadding: CGFloat = 18
    public static let minimumReveal: CGFloat = 0.001
    public static let pulseVisibilityStart: CGFloat = 0.82
    public static let labelShowsAfter: CGFloat = 0.72
    public static let labelGap: CGFloat = 24
    public static let fillOpacity = 0.08
    public static let strokeOpacity = 0.95
    public static let lineWidth: CGFloat = 2.5
    public static let dash: [CGFloat] = [7, 5]
    public static let shadowOpacity = 0.65
    public static let shadowRadius: CGFloat = 12

    public var size: CGSize
    public var cornerRadius: CGFloat
    public var cornerStyle: RoundedCornerStyle

    public init(elementFrame: CGRect?, radius: CGFloat) {
        if let elementFrame {
            let box = elementFrame.insetBy(dx: -Self.frameExpansion, dy: -Self.frameExpansion)
            size = box.size
            cornerRadius = min(Self.maximumCornerRadius, box.height / 2)
            cornerStyle = .continuous
        } else {
            let side = max(Self.minimumCircleSide, 2 * radius)
            size = CGSize(width: side, height: side)
            cornerRadius = side / 2
            cornerStyle = .circular
        }
    }

    public static func clampedReveal(_ progress: CGFloat) -> CGFloat {
        min(max(progress, minimumReveal), 1)
    }

    /// `max(4, w·p)` by `max(4, h·p)`. The second 4 is read by symmetry.
    public func revealedSize(progress: CGFloat) -> CGSize {
        let p = Self.clampedReveal(progress)
        return CGSize(
            width: max(Self.minimumRevealedSide, size.width * p),
            height: max(Self.minimumRevealedSide, size.height * p))
    }

    public func containerSize(progress: CGFloat) -> CGSize {
        let revealed = revealedSize(progress: progress)
        return CGSize(width: revealed.width + Self.containerPadding, height: revealed.height + Self.containerPadding)
    }

    public static func pulseVisibility(progress: CGFloat) -> CGFloat {
        let p = clampedReveal(progress)
        return min(max((p - pulseVisibilityStart) / (1 - pulseVisibilityStart), 0), 1)
    }

    public func labelOffsetY(progress: CGFloat) -> CGFloat {
        -(revealedSize(progress: progress).height / 2 + Self.labelGap)
    }

    public static func labelOpacity(progress: CGFloat) -> Double {
        clampedReveal(progress) > labelShowsAfter ? 1 : 0
    }

    // MARK: Pulse

    public static let pulseOpacityFrom = 0.72
    public static let pulseOpacityTo = 0.28
    public static let pulseScale: CGFloat = 1.16
    public static let pulseControlOutlineGrowth: CGFloat = 16
    public static let pulseDuration = 0.9
    public static let pulseLineWidth: CGFloat = 2

    public static func pulsePadding(ringSize: CGSize) -> CGFloat {
        (max(ringSize.width, ringSize.height) * 0.16 / 2 + 8 + 4).rounded(.up)
    }

    public static func pulseFrameSize(ringSize: CGSize) -> CGSize {
        let pad = pulsePadding(ringSize: ringSize)
        return CGSize(width: ringSize.width + 2 * pad, height: ringSize.height + 2 * pad)
    }

    /// `1.16` on both axes, or `1 + 16/width` and `1 + 16/height` around a control outline.
    public static func pulseScales(ringSize: CGSize, isControlOutline: Bool) -> (x: CGFloat, y: CGFloat) {
        guard isControlOutline else { return (pulseScale, pulseScale) }
        return (1 + pulseControlOutlineGrowth / ringSize.width, 1 + pulseControlOutlineGrowth / ringSize.height)
    }
}

/// The pale capsule behind a guided label.
public enum GuidedTargetLabelStyle {
    public static let fontSize: CGFloat = 12
    public static let horizontalPadding: CGFloat = 11
    public static let verticalPadding: CGFloat = 5

    public static func capsuleHex(for tint: OverlayCursorColorChoice) -> String? {
        switch tint {
        case .red: "#FFB8B0"
        case .yellow: "#FFDF8A"
        case .green: "#C9F0CF"
        case .blue: nil
        case .pink: "#FFB8B0"
        case .orange: "#FFDF8A"
        case .teal: "#C9F0CF"
        case .purple, .indigo, .graphite: nil
        }
    }

    static func color(hex: String) -> Color {
        let value = Int(hex.dropFirst(), radix: 16) ?? 0
        return Color(
            .sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255)
    }
}
