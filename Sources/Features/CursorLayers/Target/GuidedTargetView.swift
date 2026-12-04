import CursorMotionKit
import SwiftUI

private struct GuidedTargetOutline: InsettableShape {
    var cornerRadius: CGFloat
    var style: RoundedCornerStyle
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: cornerRadius, style: style).path(in: rect.insetBy(dx: inset, dy: inset))
    }

    func inset(by amount: CGFloat) -> GuidedTargetOutline {
        var copy = self
        copy.inset += amount
        return copy
    }
}

/// The guided target: dashed box, pulse and label.
struct GuidedTargetView: View {
    var target: GuidedTargetVisual
    var tint: OverlayCursorColorChoice
    var revealProgress: CGFloat
    var opacity: Double
    var isPulseRunning: Bool
    var pulseBeganAtMediaTime: Double

    private var geometry: GuidedTargetGeometry {
        GuidedTargetGeometry(elementFrame: target.elementFrame, radius: target.radius)
    }

    var body: some View {
        let geometry = geometry
        let revealed = geometry.revealedSize(progress: revealProgress)
        let container = geometry.containerSize(progress: revealProgress)
        let shape = GuidedTargetOutline(cornerRadius: geometry.cornerRadius, style: geometry.cornerStyle)
        ZStack {
            GuidedTargetPulse(
                ringSize: geometry.size, cornerRadius: geometry.cornerRadius, cornerStyle: geometry.cornerStyle,
                isControlOutline: target.elementFrame != nil, tint: tint,
                visibility: GuidedTargetGeometry.pulseVisibility(progress: revealProgress), isPulsing: isPulseRunning,
                pulseBeganAtMediaTime: pulseBeganAtMediaTime)
            shape
                .fill(tint.color.opacity(GuidedTargetGeometry.fillOpacity))
                .overlay(
                    shape.stroke(
                        tint.color.opacity(GuidedTargetGeometry.strokeOpacity),
                        style: StrokeStyle(lineWidth: GuidedTargetGeometry.lineWidth, dash: GuidedTargetGeometry.dash))
                )
                .shadow(
                    color: tint.color.opacity(GuidedTargetGeometry.shadowOpacity),
                    radius: GuidedTargetGeometry.shadowRadius
                )
                .frame(width: revealed.width, height: revealed.height)
            if let label = target.label, !label.isEmpty {
                labelView(label)
                    .offset(y: geometry.labelOffsetY(progress: revealProgress))
                    .opacity(GuidedTargetGeometry.labelOpacity(progress: revealProgress))
            }
        }
        .frame(width: container.width, height: container.height)
        .opacity(opacity)
        .position(target.center)
        .allowsHitTesting(false)
    }

    private func labelView(_ label: String) -> some View {
        Text(label)
            .font(.system(size: GuidedTargetLabelStyle.fontSize, weight: .semibold))
            .foregroundStyle(.black)
            .shadow(color: .white.opacity(0.8), radius: 1, y: 1.5)
            .fixedSize()
            .padding(.horizontal, GuidedTargetLabelStyle.horizontalPadding)
            .padding(.vertical, GuidedTargetLabelStyle.verticalPadding)
            .background {
                if let hex = GuidedTargetLabelStyle.capsuleHex(for: tint) {
                    Capsule()
                        .fill(GuidedTargetLabelStyle.color(hex: hex))
                        .shadow(color: .black.opacity(0.22), radius: 5, y: 2)
                }
            }
    }
}

/// A highlighted region for this display, in local points.
public struct AnnotationHighlightVisual: Sendable, Equatable, Identifiable {
    public var id: UUID
    public var localRect: CGRect

    public init(id: UUID, localRect: CGRect) {
        self.id = id
        self.localRect = localRect
    }
}

/// The selection reveal.
public struct AnnotationHighlightGeometry: Sendable, Equatable {
    public static let cornerRadius: CGFloat = 7
    public static let marqueeFillOpacity = 0.18
    public static let marqueeLineWidth: CGFloat = 1
    public static let marqueeDash: [CGFloat] = [5, 6]
    public static let frameFillOpacity = 0.08
    public static let frameLineWidth: CGFloat = 2.5
    public static let frameDash: [CGFloat] = [8, 5]
    public static let frameShadowOpacity = 0.55
    public static let frameShadowRadius: CGFloat = 12
    public static let leaderOpacity = 0.45
    public static let leaderLineWidth: CGFloat = 1.5
    public static let leaderDash: [CGFloat] = [4, 4]
    public static let leaderFadeFactor = 0.65
    public static let leaderInset: CGFloat = 3
    public static let handleSide: CGFloat = 6
    public static let handleShadowOpacity = 0.8
    public static let handleStrokeWidth: CGFloat = 2

    public var rect: CGRect
    public var progress: CGFloat

    public init(rect: CGRect, selectionProgress: CGFloat) {
        self.rect = rect
        progress = min(max(selectionProgress, CursorOverlayDefaults.revealProgress), 1)
    }

    public var revealedSize: CGSize {
        CGSize(
            width: max(CursorProvisional.highlightMinimumRevealedSide, rect.width * progress),
            height: max(CursorProvisional.highlightMinimumRevealedSide, rect.height * progress))
    }

    public var marqueeOpacity: Double { 1 - min(Double(progress), 1) }

    public var leaderLineOpacity: Double { max(0, 1 - Self.leaderFadeFactor * Double(progress)) }

    public var leaderEnd: CGPoint {
        let size = revealedSize
        return CGPoint(x: max(Self.leaderInset, size.width - Self.leaderInset), y: max(Self.leaderInset, size.height - Self.leaderInset))
    }
}

struct AnnotationHighlightView: View {
    var highlight: AnnotationHighlightVisual
    var tint: OverlayCursorColorChoice
    var opacity: Double
    var scale: CGFloat
    var selectionProgress: CGFloat

    var body: some View {
        let geometry = AnnotationHighlightGeometry(rect: highlight.localRect, selectionProgress: selectionProgress)
        let revealed = geometry.revealedSize
        let shape = RoundedRectangle(cornerRadius: AnnotationHighlightGeometry.cornerRadius)
        ZStack(alignment: .topLeading) {
            shape
                .fill(tint.color.opacity(AnnotationHighlightGeometry.marqueeFillOpacity))
                .overlay(
                    shape.stroke(
                        tint.color,
                        style: StrokeStyle(
                            lineWidth: AnnotationHighlightGeometry.marqueeLineWidth,
                            dash: AnnotationHighlightGeometry.marqueeDash))
                )
                .opacity(geometry.marqueeOpacity)
                .frame(width: revealed.width, height: revealed.height)
            shape
                .fill(tint.color.opacity(AnnotationHighlightGeometry.frameFillOpacity))
                .overlay(
                    shape.stroke(
                        tint.color,
                        style: StrokeStyle(
                            lineWidth: AnnotationHighlightGeometry.frameLineWidth,
                            dash: AnnotationHighlightGeometry.frameDash))
                )
                .shadow(
                    color: tint.color.opacity(AnnotationHighlightGeometry.frameShadowOpacity),
                    radius: AnnotationHighlightGeometry.frameShadowRadius
                )
                .frame(width: revealed.width, height: revealed.height)
            Path { path in
                path.move(to: .zero)
                path.addLine(to: geometry.leaderEnd)
            }
            .stroke(
                tint.color.opacity(AnnotationHighlightGeometry.leaderOpacity),
                style: StrokeStyle(
                    lineWidth: AnnotationHighlightGeometry.leaderLineWidth, dash: AnnotationHighlightGeometry.leaderDash)
            )
            .opacity(geometry.leaderLineOpacity)
            Circle()
                .fill(tint.color)
                .frame(width: AnnotationHighlightGeometry.handleSide, height: AnnotationHighlightGeometry.handleSide)
                .shadow(color: tint.color.opacity(AnnotationHighlightGeometry.handleShadowOpacity), radius: 3)
                .overlay(Circle().stroke(.white, lineWidth: AnnotationHighlightGeometry.handleStrokeWidth))
                .position(x: revealed.width, y: revealed.height)
        }
        .frame(width: highlight.localRect.width, height: highlight.localRect.height, alignment: .topLeading)
        .scaleEffect(scale)
        .opacity(opacity)
        .position(x: highlight.localRect.midX, y: highlight.localRect.midY)
        .animation(.spring(response: 0.26, dampingFraction: 0.72), value: scale)
        .animation(.spring(response: 0.34, dampingFraction: 0.62), value: selectionProgress)
        .animation(.easeInOut(duration: 0.18), value: opacity)
        .allowsHitTesting(false)
    }
}
