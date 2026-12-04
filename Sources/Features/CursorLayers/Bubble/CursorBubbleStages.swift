import CursorMotionKit
import SwiftUI

private struct MeasuredSizeKey: PreferenceKey {
    static let defaultValue = CGSize.zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

extension View {
    func reportingSize(_ action: @escaping (CGSize) -> Void) -> some View {
        background(GeometryReader { Color.clear.preference(key: MeasuredSizeKey.self, value: $0.size) })
            .onPreferenceChange(MeasuredSizeKey.self, perform: action)
    }
}

/// The single-line text pill of the welcome and navigation bubbles.
struct CursorShortBubbleText: View {
    var text: String
    var tint: OverlayCursorColorChoice
    var shadowOpacity: Double = 0.5
    var shadowRadius: CGFloat = 6

    var body: some View {
        Text(text)
            .font(.system(size: BubbleTextLayout.fontSize, weight: .medium))
            .foregroundStyle(.white)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(tint.color)
                    .shadow(color: tint.color.opacity(shadowOpacity), radius: shadowRadius))
    }
}

/// Everything beside the cursor that follows the bubble mover. Stage anchor (420, 300).
struct CursorBubbleStageContent: View {
    static let onboardingVideoSize = CGSize(width: 330, height: 186)

    @ObservedObject var surface: CursorOverlaySurfaceModel
    var slots: CursorOverlaySlots
    var onBubbleSize: (CGSize) -> Void
    var onStreamedBubbleSize: (CGSize) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var welcomeSize = CGSize.zero

    private var snapshot: CursorOverlaySnapshot { surface.snapshot }
    private var overlay: CursorOverlayState { snapshot.overlay }
    private var companion: CompanionCursorState { snapshot.visibility.companion }
    private var content: CursorSurfaceContent { snapshot.surface }
    private var tint: OverlayCursorColorChoice { companion.cursorColor }
    private var anchor: CGPoint { OverlayCursorStageRole.bubble.localAnchor }
    private var placementSpring: Animation? {
        reduceMotion ? nil : .interactiveSpring(response: 0.28, dampingFraction: 0.98, blendDuration: 0.06)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            welcome
            onboardingVideo
            skipHint
            if companion.showOnboardingPrompt, !content.onboardingPromptText.isEmpty {
                placedBubble(
                    text: content.onboardingPromptText, placement: overlay.panelPlacements.onboardingPrompt,
                    onSize: onBubbleSize
                )
                .opacity(content.onboardingPromptOpacity)
                .animation(.easeOut(duration: 0.4), value: content.onboardingPromptOpacity)
            }
            if companion.showStreamedCursorBubble, !content.streamedCursorBubbleText.isEmpty {
                placedBubble(
                    text: content.streamedCursorBubbleText, placement: overlay.panelPlacements.streamedCursorBubble,
                    onSize: onStreamedBubbleSize
                )
                .opacity(companion.streamedCursorBubbleOpacity)
                // Fades in with `easeIn(0.4)`.
                .animation(companion.streamedCursorBubbleOpacity > 0 ? .easeIn(duration: 0.4) : .easeOut(duration: 0.3), value: companion.streamedCursorBubbleOpacity)
            }
        }
        .frame(
            width: OverlayCursorStageRole.bubble.canvasSize.width,
            height: OverlayCursorStageRole.bubble.canvasSize.height, alignment: .topLeading
        )
        .allowsHitTesting(false)
    }

    @ViewBuilder private var welcome: some View {
        if overlay.showWelcome, !overlay.welcomeText.isEmpty {
            CursorShortBubbleText(text: overlay.welcomeText, tint: tint)
                .reportingSize { welcomeSize = $0 }
                .opacity(content.welcomeBubbleOpacity)
                .position(x: anchor.x + 10 + welcomeSize.width / 2, y: anchor.y + 18)
                .animation(.easeOut(duration: 0.5), value: content.welcomeBubbleOpacity)
        }
    }

    private func placedBubble(
        text: String, placement: CursorAdjacentPanelPlacement, onSize: @escaping (CGSize) -> Void
    ) -> some View {
        let frame = CursorBubbleStyle.stageFrame
        let offset = CursorBubbleStyle.stageCenterOffset
        return CursorMessageBubbleView(
            text: text, tint: tint, style: .streamed, reduceMotion: reduceMotion, onSizeChange: onSize
        )
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .position(
            x: anchor.x + placement.originOffsetFromAnchor.x + offset.dx,
            y: anchor.y + placement.originOffsetFromAnchor.y + offset.dy
        )
        .animation(placementSpring, value: placement)
    }

    /// The player itself comes from the host through a slot.
    @ViewBuilder private var onboardingVideo: some View {
        if let video = slots.onboardingVideo, content.isOnboardingVideoShown {
            let size = Self.onboardingVideoSize
            let origin = overlay.panelPlacements.onboardingVideo.originOffsetFromAnchor
            video
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .shadow(color: .black.opacity(0.4 * content.onboardingVideoOpacity), radius: 12, y: 6)
                .opacity(content.onboardingVideoOpacity)
                .position(x: anchor.x + origin.x + size.width / 2, y: anchor.y + origin.y + size.height / 2)
                .animation(placementSpring, value: overlay.panelPlacements.onboardingVideo)
                .animation(.easeInOut(duration: 2.0), value: content.onboardingVideoOpacity)
        }
    }

    @ViewBuilder private var skipHint: some View {
        if content.showSkipOnboardingHint, !content.skipOnboardingHintText.isEmpty,
            content.onboardingVideoRemainingSeconds <= 60, content.onboardingVideoRemainingSeconds > 0
        {
            let size = Self.onboardingVideoSize
            let origin = overlay.panelPlacements.onboardingVideo.originOffsetFromAnchor
            HStack(spacing: 8) {
                Text(content.skipOnboardingHintText)
                    .font(.system(size: CursorProvisional.skipHintFontSize, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .fixedSize()
            .shadow(color: .black.opacity(0.6), radius: 4, y: 1)
            .opacity(
                min(max(content.onboardingVideoRemainingSeconds / 5, 0), 1) * content.skipOnboardingHintOpacity
            )
            .position(x: anchor.x + origin.x + size.width / 2, y: anchor.y + origin.y + size.height + 14)
            .animation(.easeInOut(duration: 0.6), value: content.skipOnboardingHintOpacity)
        }
    }
}

/// The bubble beside a pointed-at target. Stage anchor (40, 40).
struct CursorNavigationStageContent: View {
    @ObservedObject var surface: CursorOverlaySurfaceModel
    var onSize: (CGSize) -> Void

    private var overlay: CursorOverlayState { surface.snapshot.overlay }
    private var tint: OverlayCursorColorChoice { surface.snapshot.visibility.companion.cursorColor }
    private var anchor: CGPoint { OverlayCursorStageRole.navigation.localAnchor }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if overlay.buddyNavigationMode == .pointingAtTarget, !overlay.navigationBubbleText.isEmpty {
                let scale = overlay.navigationBubbleScale
                CursorShortBubbleText(
                    text: overlay.navigationBubbleText, tint: tint,
                    shadowOpacity: CursorNavigationBubbleStyle.shadowOpacity(scale: scale),
                    shadowRadius: CursorNavigationBubbleStyle.shadowRadius(scale: scale)
                )
                .reportingSize(onSize)
                .scaleEffect(scale)
                .opacity(overlay.navigationBubbleOpacity)
                .position(x: anchor.x + 10 + overlay.navigationBubbleSize.width / 2, y: anchor.y + 18)
                .animation(.spring(response: 0.4, dampingFraction: 0.6), value: scale)
                .animation(.easeOut(duration: 0.5), value: overlay.navigationBubbleOpacity)
            }
        }
        .frame(
            width: OverlayCursorStageRole.navigation.canvasSize.width,
            height: OverlayCursorStageRole.navigation.canvasSize.height, alignment: .topLeading
        )
        .allowsHitTesting(false)
    }
}

public enum CursorNavigationBubbleStyle {
    public static func shadowOpacity(scale: CGFloat) -> Double { 0.5 + Double(1 - scale) }
    public static func shadowRadius(scale: CGFloat) -> CGFloat { 6 + (1 - scale) * 16 }
}
