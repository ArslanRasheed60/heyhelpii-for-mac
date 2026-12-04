import CursorMotionKit
import SwiftUI

/// The stop icon that replaces the bars when a detached recording is hovered.
struct CursorStopIcon: View {
    var tint: OverlayCursorColorChoice

    var body: some View {
        RoundedRectangle(cornerRadius: WaveformBarsGeometry.stopIconCornerRadius, style: .continuous)
            .fill(tint.color)
            .frame(width: WaveformBarsGeometry.stopIconSide, height: WaveformBarsGeometry.stopIconSide)
            .shadow(
                color: tint.color.opacity(WaveformBarsGeometry.stopIconShadowOpacity),
                radius: WaveformBarsGeometry.stopIconShadowRadius)
    }
}

/// `DetachedClickAgainToStopPill`, 28 pt under the anchor.
struct DetachedClickAgainToStopPill: View {
    static let fadeInDuration = 0.2
    static let holdNanoseconds: UInt64 = 3_000_000_000
    static let fadeOutDuration = 0.4

    var isHovered: Bool
    var tint: OverlayCursorColorChoice

    @ViewState private var baseFadeOpacity = 0.0

    var body: some View {
        Text(isHovered ? CursorCopy.detachedPillHovered : CursorCopy.detachedPill)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.white)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(tint.color)
                    .shadow(color: tint.color.opacity(0.5), radius: 6))
            .opacity(isHovered ? 1 : baseFadeOpacity)
            .animation(.easeInOut(duration: 0.15), value: isHovered)
            .task {
                withAnimation(.easeOut(duration: Self.fadeInDuration)) { baseFadeOpacity = 1 }
                try? await Task.sleep(nanoseconds: Self.holdNanoseconds)
                guard !Task.isCancelled else { return }
                withAnimation(.easeIn(duration: Self.fadeOutDuration)) { baseFadeOpacity = 0 }
            }
    }
}

/// The four optional slots of the body stage, in order: dwell ring, waveform, pill, dots. Anchor (180, 110).
struct CursorBodyPiecesContent: View {
    static let pillY: CGFloat = 138

    @ObservedObject var surface: CursorOverlaySurfaceModel
    var audioLevel: any CursorAudioLevelSource
    var scheduler: any CursorScheduling
    var onCursorBodyHoldChange: (Bool) -> Void
    @ObservedObject private var look = CursorAppearanceModel.shared

    private var snapshot: CursorOverlaySnapshot { surface.snapshot }
    private var gates: CursorBodyGates { snapshot.gates }
    private var companion: CompanionCursorState { snapshot.visibility.companion }
    private var tint: OverlayCursorColorChoice { companion.cursorColor }
    private var anchor: CGPoint { OverlayCursorStageRole.body.localAnchor }

    var body: some View {
        let canvas = OverlayCursorStageRole.body.canvasSize
        ZStack {
            if gates.dwellRingShows, let dwell = snapshot.surface.notchHoverDwell {
                NotchDwellRing(dwell: dwell, tint: tint, scheduler: scheduler)
                    .opacity(gates.pieceOpacity)
                    .position(x: anchor.x, y: anchor.y)
                    .transition(.opacity)
            }
            if gates.waveformShows {
                ZStack {
                    CursorWaveform(audioLevel: audioLevel, tint: tint, scheduler: scheduler)
                        .opacity(gates.stopHover ? 0 : 1)
                    CursorStopIcon(tint: tint)
                        .opacity(gates.stopHover ? 1 : 0)
                }
                .scaleEffect(gates.waveformScale * look.appearance.scale)
                .opacity(gates.pieceOpacity)
                .position(x: anchor.x, y: anchor.y)
                .animation(CursorSpring.standInEnter.swiftUIAnimation, value: companion.voiceState)
                .animation(CursorSpring.standInEnter.swiftUIAnimation, value: companion.lastRecordingStartSource)
                .animation(.easeInOut(duration: 0.18), value: gates.stopHover)
                .transition(.opacity)
            }
            if gates.pillShows {
                DetachedClickAgainToStopPill(isHovered: companion.isDetachedCursorHovered, tint: tint)
                    .position(x: anchor.x, y: Self.pillY)
                    .transition(.opacity)
            }
            if gates.dotsShow {
                if look.appearance.thinkingStyle == .triangle {
                    CursorThinkingDots(
                        isThinking: gates.dotsThinking, mergesIntoTriangleWhenDone: gates.mergesIntoTriangleWhenDone,
                        tint: tint, scheduler: scheduler, onCursorBodyHoldChange: onCursorBodyHoldChange
                    )
                    .scaleEffect(gates.dotsScale * look.appearance.scale)
                    .opacity(gates.pieceOpacity)
                    .position(x: anchor.x, y: anchor.y)
                } else {
                    CursorShapeThinkingPiece(
                        style: look.appearance.thinkingStyle, isThinking: gates.dotsThinking, tint: tint.color, scale: look.appearance.scale,
                        onCursorBodyHoldChange: onCursorBodyHoldChange
                    )
                    .scaleEffect(gates.dotsScale)
                    .opacity(gates.pieceOpacity)
                    .position(x: anchor.x, y: anchor.y)
                }
            }
        }
        .frame(width: canvas.width, height: canvas.height)
        .allowsHitTesting(false)
    }
}
