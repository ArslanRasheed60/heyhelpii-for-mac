import CursorMotionKit
import SwiftUI

/// The rounded triangle as a SwiftUI shape, the same path the stand-in and the pen draw.
public struct CursorTriangleShape: Shape {
    public var appearance: CursorAppearance

    public init(appearance: CursorAppearance = CursorAppearanceStore.current) { self.appearance = appearance }

    public func path(in rect: CGRect) -> Path { Path(CursorTriangleGeometry.path(in: rect, appearance: appearance)) }
}

public struct CursorTriangleFill: View {
    public var tint: OverlayCursorColorChoice

    @ObservedObject private var look = CursorAppearanceModel.shared

    public init(tint: OverlayCursorColorChoice) { self.tint = tint }

    public var body: some View {
        CursorTriangleShape(appearance: look.appearance)
            .fill(tint.color)
            .frame(width: CursorTriangleStyle.frameSide, height: CursorTriangleStyle.frameSide)
    }
}

struct CursorTriangleStageContent: View {
    @ObservedObject var surface: CursorOverlaySurfaceModel

    @ViewState private var celebrationBias = 0.0
    @ViewState private var celebrationSettle: Task<Void, Never>?
    @ViewState private var lastDrawnRotation: Double?

    private var snapshot: CursorOverlaySnapshot { surface.snapshot }
    private var gates: CursorBodyGates { snapshot.gates }
    private var companion: CompanionCursorState { snapshot.visibility.companion }
    private var tint: OverlayCursorColorChoice { companion.cursorColor }
    private var rotation: Double { snapshot.overlay.triangleRotationDegrees }
    private var anchor: CGPoint { OverlayCursorStageRole.body.localAnchor }
    private var canvas: CGSize { OverlayCursorStageRole.body.canvasSize }

    private var style: CursorTriangleStyle {
        CursorTriangleStyle(
            rotationDegrees: rotation, flightScale: snapshot.overlay.buddyFlightScale,
            isDetached: companion.isCursorDetached, isHovered: companion.isDetachedCursorHovered)
    }

    private var rotationAnimation: Animation? {
        let isJump = CursorRotation.isIdentityJump(from: lastDrawnRotation, to: rotation)
        switch CursorTriangleStyle.rotationAnimation(
            isIdentityJump: isJump, isHelpiiDockSettleActive: snapshot.overlay.isHelpiiDockSettleActive,
            mode: snapshot.visibility.mode)
        {
        case .none: return nil
        case .easeInOut(let duration): return .easeInOut(duration: duration)
        }
    }

    var body: some View {
        ZStack {
            CursorTriangleFill(tint: tint)
                .rotationEffect(.degrees(style.rotationDegrees))
                .shadow(color: tint.color, radius: style.glowRadius)
                .shadow(color: tint.color.opacity(style.bloomOpacity), radius: style.bloomRadius)
                .scaleEffect(style.scale)
                .modifier(
                    PowerUpWiggleModifier(
                        pulseID: snapshot.surface.powerUpCelebrationPulseID,
                        tracks: PowerUpWiggle.tracks(snapshot.surface.powerUpCelebrationLastDirection),
                        bias: celebrationBias)
                )
                .onChange(of: snapshot.surface.powerUpCelebrationPulseID) { _, _ in
                    celebrate(snapshot.surface.powerUpCelebrationLastDirection)
                }
                .opacity(gates.triangleOpacity)
                // The goodbye fade, `easeOut(0.6)`, only while saying goodbye so its reset to 1 does not animate.
                .animation(
                    companion.isHelpiiCursorSayingGoodbye ? .easeOut(duration: CursorConstants.goodbyeFadeDuration) : nil,
                    value: companion.helpiiCursorGoodbyeOpacity)
                .position(x: anchor.x, y: anchor.y)
                .animation(gates.dotsThinking ? nil : .easeIn(duration: 0.25), value: companion.voiceState)
                .animation(rotationAnimation, value: rotation)
                .onChange(of: rotation, initial: true) { _, new in lastDrawnRotation = new }
                .animation(CursorSpring.standInEnter.swiftUIAnimation, value: companion.isCursorDetached)
                .animation(CursorSpring.standInHover.swiftUIAnimation, value: companion.isDetachedCursorHovered)
                .opacity(gates.dwellRingShows ? 0 : 1)
        }
        .frame(width: canvas.width, height: canvas.height)
        .allowsHitTesting(false)
    }

    private func celebrate(_ direction: PowerUpWiggle.Direction) {
        withAnimation(.spring(response: PowerUpWiggle.biasSpringResponse, dampingFraction: PowerUpWiggle.biasSpringDamping)) {
            celebrationBias = PowerUpWiggle.nextBias(celebrationBias, direction: direction)
        }
        celebrationSettle?.cancel()
        celebrationSettle = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(PowerUpWiggle.biasSettleDelay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: PowerUpWiggle.biasSettleDuration)) { celebrationBias = 0 }
        }
    }
}

/// The keyframe animator on `PowerUpWiggle.Values`, triggered by the pulse ID.
struct PowerUpWiggleModifier: ViewModifier {
    var pulseID: Int
    var tracks: PowerUpWiggle.Tracks
    var bias: Double

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: PowerUpWiggle.Values(), trigger: pulseID) { view, values in
            view
                .scaleEffect((1 + bias) * values.scale)
                .rotationEffect(.degrees(values.angle))
                .offset(x: values.xOffset, y: values.yOffset)
        } keyframes: { _ in
            KeyframeTrack(\.scale) {
                CubicKeyframe(tracks.scale[0].value, duration: tracks.scale[0].duration)
                CubicKeyframe(tracks.scale[1].value, duration: tracks.scale[1].duration)
                CubicKeyframe(tracks.scale[2].value, duration: tracks.scale[2].duration)
                CubicKeyframe(tracks.scale[3].value, duration: tracks.scale[3].duration)
            }
            KeyframeTrack(\.angle) {
                CubicKeyframe(tracks.angle[0].value, duration: tracks.angle[0].duration)
                CubicKeyframe(tracks.angle[1].value, duration: tracks.angle[1].duration)
                CubicKeyframe(tracks.angle[2].value, duration: tracks.angle[2].duration)
                CubicKeyframe(tracks.angle[3].value, duration: tracks.angle[3].duration)
                CubicKeyframe(tracks.angle[4].value, duration: tracks.angle[4].duration)
            }
            KeyframeTrack(\.yOffset) {
                CubicKeyframe(tracks.yOffset[0].value, duration: tracks.yOffset[0].duration)
                CubicKeyframe(tracks.yOffset[1].value, duration: tracks.yOffset[1].duration)
                CubicKeyframe(tracks.yOffset[2].value, duration: tracks.yOffset[2].duration)
                CubicKeyframe(tracks.yOffset[3].value, duration: tracks.yOffset[3].duration)
            }
            KeyframeTrack(\.xOffset) {
                CubicKeyframe(tracks.xOffset[0].value, duration: tracks.xOffset[0].duration)
                CubicKeyframe(tracks.xOffset[1].value, duration: tracks.xOffset[1].duration)
                CubicKeyframe(tracks.xOffset[2].value, duration: tracks.xOffset[2].duration)
                CubicKeyframe(tracks.xOffset[3].value, duration: tracks.xOffset[3].duration)
            }
        }
    }
}
