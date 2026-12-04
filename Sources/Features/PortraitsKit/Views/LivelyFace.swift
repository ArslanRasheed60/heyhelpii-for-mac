import AppKit
import SwiftUI

/// SwiftUI's `State` under a name the Command Line Tools cannot confuse with its `State` macro (as `ViewState` in HelpiiDesign,
/// which this package does not depend on).
typealias LivelyFaceState<Value> = SwiftUI.State<Value>

/// HeyHelpii puts it on its own characters. Small portraits have no idle life of their own, so this is what makes a 24
/// pt face move.
public struct HomeSpaceLivelyFace: View {
    typealias Motion = HomeSpaceCloudFaceMotion

    public var seed: String
    public var mood: AgentCloudFaceMood
    public var faceSize: CGFloat
    public var followsPointer: Bool

    @LivelyFaceState private var isBobbing = false
    @LivelyFaceState private var isSwayPhaseForward = false
    @LivelyFaceState private var isBreathPhaseIn = false
    @LivelyFaceState private var isSleepPulsing = false
    @LivelyFaceState private var isBlinking = false
    @LivelyFaceState private var gazeWanderOffset: CGSize?
    @LivelyFaceState private var currentExpression = CloudFaceExpression.neutral
    @LivelyFaceState private var pointerGaze: CGPoint?

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.homeSpaceAmbientMotionFrozen) private var ambientMotionFrozen

    public init(seed: String, mood: AgentCloudFaceMood = .happy, faceSize: CGFloat, followsPointer: Bool = true) {
        self.seed = seed
        self.mood = mood
        self.faceSize = faceSize
        self.followsPointer = followsPointer
    }

    private var frozen: Bool { systemReduceMotion || ambientMotionFrozen }

    private var gazeTarget: CGPoint? {
        if let gazeWanderOffset { return Motion.rigGaze(offsetFraction: gazeWanderOffset) }
        return frozen ? nil : pointerGaze
    }

    public var body: some View {
        HelpiiCharacterPortrait(
            seed: seed,
            size: faceSize,
            mood: mood,
            expressionOverride: currentExpression == .neutral ? nil : currentExpression,
            tracksPointerGaze: false,
            eyeAnimationOverride: HelpiiEyeAnimationOverride(gazeTargetNormalized: gazeTarget, isBlinking: isBlinking),
            blinksOnPointerEntry: false
        )
        .rotationEffect(.degrees(Motion.rotationDegrees(mood: mood, frozen: frozen, isSwayPhaseForward: isSwayPhaseForward)))
        .scaleEffect(Motion.scale(mood: mood, frozen: frozen, isBreathPhaseIn: isBreathPhaseIn))
        .offset(y: Motion.bobOffset(faceSize: faceSize, isBobbing: isBobbing))
        .saturation(Motion.saturation(mood: mood))
        .opacity(Motion.opacity(mood: mood) * (isSleepPulsing ? 0.92 : 1))
        .background {
            if followsPointer, !frozen {
                HomeSpacePointerGazeReader(faceSize: faceSize) { pointerGaze = $0 }
            }
        }
        .onAppear { startAmbient() }
        .onChange(of: mood) { _, _ in
            currentExpression = .neutral
            startAmbient()
        }
        .onChange(of: frozen) { _, _ in startAmbient() }
        .task(id: "\(mood)-\(frozen)") { await idleLoop() }
    }

    private func startAmbient() {
        if Motion.bobs(mood: mood, frozen: frozen) {
            withAnimation(.easeInOut(duration: Motion.bobSeconds).repeatForever(autoreverses: true)) { isBobbing = true }
            withAnimation(.easeInOut(duration: Motion.swaySeconds).repeatForever(autoreverses: true)) { isSwayPhaseForward = true }
        } else {
            withAnimation(.easeOut(duration: Motion.settleSeconds)) {
                isBobbing = false
                isSwayPhaseForward = false
            }
        }
        if Motion.breathes(mood: mood, frozen: frozen) {
            withAnimation(.easeInOut(duration: Motion.breathSeconds).repeatForever(autoreverses: true)) { isBreathPhaseIn = true }
        } else {
            isBreathPhaseIn = false
        }
        if Motion.sleepPulses(mood: mood, frozen: frozen) {
            withAnimation(.easeInOut(duration: Motion.sleepPulseSeconds).repeatForever(autoreverses: true)) { isSleepPulsing = true }
        } else {
            isSleepPulsing = false
        }
        if frozen {
            isBlinking = false
            gazeWanderOffset = nil
        }
    }

    /// Cancelled and restarted when the mood or the frozen state changes.
    private func idleLoop() async {
        guard !frozen else { return }
        let restingDirection = AgentCloudFaceTraits(seed: seed).restingGazeDirection
        while !Task.isCancelled {
            guard await pause(Double.random(in: Motion.idleWait(mood: mood))) else { return }
            switch Motion.idleAction(roll: Double.random(in: 0...1), mood: mood) {
            case .changeExpression:
                guard let next = Motion.expressions(mood: mood).filter({ $0 != currentExpression }).randomElement() else { continue }
                isBlinking = true
                guard await pause(Motion.expressionBlinkSeconds) else { return }
                currentExpression = next
                isBlinking = false
                withAnimation(.easeInOut(duration: Motion.expressionGazeSeconds)) { gazeWanderOffset = newRestingGaze(restingDirection) }
            case .shiftRestingGaze:
                withAnimation(.easeOut(duration: Motion.restingShiftSeconds)) { gazeWanderOffset = newRestingGaze(restingDirection) }
            case .glance:
                let target = Motion.glance(towardTrailing: Bool.random(), reachX: Double.random(in: Motion.glanceReachX), reachY: Double.random(in: Motion.glanceReachY))
                withAnimation(.easeInOut(duration: Motion.glanceOutSeconds)) { gazeWanderOffset = target }
                guard await pause(Double.random(in: Motion.glanceHold)) else { return }
                // Here rest is the pointer when one is being followed.
                withAnimation(.easeInOut(duration: Motion.glanceBackSeconds)) { gazeWanderOffset = nil }
                guard await pause(Motion.glanceRestSeconds) else { return }
            case .doubleBlink:
                for _ in 0..<Motion.doubleBlinkCount {
                    isBlinking = true
                    guard await pause(Motion.blinkClosedSeconds) else { return }
                    isBlinking = false
                    guard await pause(Motion.blinkOpenSeconds) else { return }
                }
            }
        }
    }

    /// A resting gaze holds only while no pointer is followed, so the eyes are free to track it again.
    private func newRestingGaze(_ direction: Double) -> CGSize? {
        guard pointerGaze == nil else { return nil }
        return Motion.restingGaze(direction: direction, jitterX: Double.random(in: Motion.restingJitterX), jitterY: Double.random(in: Motion.restingJitterY))
    }

    private func pause(_ seconds: Double) async -> Bool {
        (try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))) != nil && !Task.isCancelled
    }
}

/// Reports where the pointer is from a face, as a rig gaze, while the pointer moves in the face's window; nil when it leaves.
struct HomeSpacePointerGazeReader: NSViewRepresentable {
    var faceSize: CGFloat
    var onGaze: (CGPoint?) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.faceSize = faceSize
        view.onGaze = onGaze
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.faceSize = faceSize
        view.onGaze = onGaze
    }

    static func dismantleNSView(_ view: ReaderView, coordinator: ()) {
        view.stop()
    }

    final class ReaderView: NSView {
        var faceSize: CGFloat = 0
        var onGaze: (CGPoint?) -> Void = { _ in }
        private var monitor: Any?
        private var lastGaze: CGPoint?

        /// It only watches the pointer: clicks go to whatever is underneath (the window header's drag area, for one).
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            // Without this a window sends no mouse-moved events unless some view tracks them.
            window.acceptsMouseMovedEvents = true
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .mouseExited]) { [weak self] event in
                self?.pointerMoved(event)
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        /// The gaze for a pointer at a window point, or nil outside the window's content.
        func gaze(forWindowPoint point: CGPoint) -> CGPoint? {
            guard let window, let content = window.contentView, content.frame.contains(point) else { return nil }
            let centre = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil)
            // Window points grow upward; the rig's gaze grows downward.
            return HomeSpaceCloudFaceMotion.pointerGaze(offsetFromCentre: CGSize(width: point.x - centre.x, height: centre.y - point.y), faceSize: faceSize)
        }

        private func pointerMoved(_ event: NSEvent) {
            guard let window else { return }
            let gaze = event.window === window && event.type != .mouseExited ? gaze(forWindowPoint: event.locationInWindow) : nil
            // The eyes move in small steps: a change under a few hundredths is not worth a SwiftUI update.
            if let gaze, let lastGaze, abs(gaze.x - lastGaze.x) < 0.04, abs(gaze.y - lastGaze.y) < 0.04 { return }
            guard gaze != lastGaze else { return }
            lastGaze = gaze
            onGaze(gaze)
        }
    }
}
