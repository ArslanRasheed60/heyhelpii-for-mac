import CoreGraphics
import CursorMotionKit
import SwiftUI

/// What the permission coach shows at one moment.
public struct PermissionCoachPose: Sendable, Equatable {
    public var position: CGPoint
    public var opacity: Double
    public var bubbleOpacity: Double
    public var scale: CGFloat
    public var rotationDegrees: Double

    public init(
        position: CGPoint, opacity: Double = 0, bubbleOpacity: Double = 0, scale: CGFloat = 0.9,
        rotationDegrees: Double = -38
    ) {
        self.position = position
        self.opacity = opacity
        self.bubbleOpacity = bubbleOpacity
        self.scale = scale
        self.rotationDegrees = rotationDegrees
    }
}

/// The coach's steps as data, so timing and poses can be tested without a clock.
public enum PermissionCoachScript {
    public enum Curve: Sendable, Equatable {
        case easeOut(Double)
        case easeInOut(Double)
        case spring(response: Double, dampingFraction: Double)

        public var animation: Animation {
            switch self {
            case .easeOut(let duration): .easeOut(duration: duration)
            case .easeInOut(let duration): .easeInOut(duration: duration)
            case .spring(let response, let damping): .spring(response: response, dampingFraction: damping)
            }
        }
    }

    public struct Step: Sendable, Equatable {
        public var curve: Curve
        /// Seconds to wait after the step starts before the next.
        public var wait: Double
        public var change: Change

        public init(curve: Curve, wait: Double, change: Change) {
            self.curve = curve
            self.wait = wait
            self.change = change
        }
    }

    public struct Change: Sendable, Equatable {
        public var position: CGPoint?
        public var deltaY: CGFloat
        public var opacity: Double?
        public var scale: CGFloat?
        public var rotationDegrees: Double?

        public init(
            position: CGPoint? = nil, deltaY: CGFloat = 0, opacity: Double? = nil, scale: CGFloat? = nil,
            rotationDegrees: Double? = nil
        ) {
            self.position = position
            self.deltaY = deltaY
            self.opacity = opacity
            self.scale = scale
            self.rotationDegrees = rotationDegrees
        }

        public func applied(to pose: PermissionCoachPose) -> PermissionCoachPose {
            var next = pose
            if let position { next.position = position }
            next.position.y += deltaY
            if let opacity { next.opacity = opacity }
            if let scale { next.scale = scale }
            if let rotationDegrees { next.rotationDegrees = rotationDegrees }
            return next
        }
    }

    public static let side: CGFloat = 48
    public static let bubbleGap: CGFloat = 18
    public static let shadowOpacity = 0.28
    public static let shadowRadius: CGFloat = 10
    public static let reducedMotionDuration = 0.12
    public static let exitDuration = 0.16
    public static let exitCleanupDelay = 0.18

    /// Starts from opacity 0, scale 0.9, rotation −38.
    public static func enterPose(at position: CGPoint) -> PermissionCoachPose {
        PermissionCoachPose(position: position)
    }

    /// `spring(0.42, 0.82)`, or `easeOut(0.12)` with reduce motion.
    public static func enterStep(reduceMotion: Bool) -> Step {
        Step(
            curve: reduceMotion ? .easeOut(reducedMotionDuration) : .spring(response: 0.42, dampingFraction: 0.82), wait: 0,
            change: Change(opacity: 1, scale: 1, rotationDegrees: -28))
    }

    /// `easeOut(0.24)`, or `0.12` with reduce motion.
    public static func bubbleEnterDuration(reduceMotion: Bool) -> Double { reduceMotion ? reducedMotionDuration : 0.24 }

    /// Bubble gone, slightly smaller.
    public static let bubbleHiddenScale: CGFloat = 0.96

    /// `easeOut(0.18)` if not yet opaque, then 0.2 s.
    public static let ensureVisible = Step(curve: .easeOut(0.18), wait: 0.2, change: Change(opacity: 1))

    /// One pass of the demonstration, start and target already clamped to margin 22.
    public static func demonstration(start: CGPoint, target: CGPoint) -> [Step] {
        [
            Step(
                curve: .easeInOut(0.18), wait: 0.62,
                change: Change(
                    position: CGPoint(x: start.x, y: start.y + 4), opacity: 1, scale: 1, rotationDegrees: -26)),
            Step(curve: .easeInOut(0.2), wait: 0.26, change: Change(deltaY: -3, scale: 1.02, rotationDegrees: -20)),
            Step(curve: .easeInOut(0.12), wait: 0.13, change: Change(deltaY: -1, scale: 0.93)),
            Step(
                curve: .easeOut(0.48), wait: 0.52,
                change: Change(position: target, opacity: 1, scale: 1.02, rotationDegrees: -18)),
            Step(curve: .easeInOut(0.44), wait: 1.42, change: Change(position: start, scale: 1, rotationDegrees: -26)),
        ]
    }
}

/// One coach's run: enter, demonstration loop, exit. Every wait checks it was not cancelled.
public final class PermissionCoachController: ObservableObject {
    public struct Request: Sendable, Equatable {
        public var text: String
        public var showsBubble: Bool
        public var start: CGPoint
        public var target: CGPoint

        public init(text: String, showsBubble: Bool, start: CGPoint, target: CGPoint) {
            self.text = text
            self.showsBubble = showsBubble
            self.start = start
            self.target = target
        }
    }

    @Published public private(set) var pose: PermissionCoachPose?
    @Published public private(set) var request: Request?
    public private(set) var startedAt = 0.0
    /// How to reach each new pose. `animate` runs the update inside it.
    public var animate: (Animation, () -> Void) -> Void = { animation, body in withAnimation(animation, body) }
    /// The machine's `setPermissionCoachShowing`.
    public var onShowingChange: ((Bool) -> Void)?

    private let scheduler: any CursorScheduling
    private let reduceMotion: () -> Bool
    private let screenSize: CGSize
    private var generation = 0

    public init(screenSize: CGSize, scheduler: any CursorScheduling, reduceMotion: @escaping () -> Bool = { false }) {
        self.screenSize = screenSize
        self.scheduler = scheduler
        self.reduceMotion = reduceMotion
    }

    public func present(_ new: Request) {
        generation += 1
        let start = CursorPlacement.permissionCoachAnchor(new.start, in: screenSize)
        let target = CursorPlacement.permissionCoachAnchor(new.target, in: screenSize)
        var clamped = new
        clamped.start = start
        clamped.target = target
        request = clamped
        startedAt = scheduler.now
        pose = PermissionCoachScript.enterPose(at: start)
        onShowingChange?(true)
        let reduced = reduceMotion()
        run(PermissionCoachScript.enterStep(reduceMotion: reduced))
        if new.showsBubble {
            animate(.easeOut(duration: PermissionCoachScript.bubbleEnterDuration(reduceMotion: reduced))) {
                pose?.bubbleOpacity = 1
            }
        }
        guard !reduced else { return }
        loop(start: start, target: target, generation: generation)
    }

    private func run(_ step: PermissionCoachScript.Step) {
        guard let current = pose else { return }
        animate(step.curve.animation) { pose = step.change.applied(to: current) }
    }

    private func loop(start: CGPoint, target: CGPoint, generation: Int) {
        if (pose?.opacity ?? 1) < 0.99 {
            run(PermissionCoachScript.ensureVisible)
            scheduler.after(PermissionCoachScript.ensureVisible.wait) { [weak self] in
                guard let self, self.generation == generation else { return }
                self.runDemonstration(
                    PermissionCoachScript.demonstration(start: start, target: target)[...], start: start, target: target,
                    generation: generation)
            }
            return
        }
        runDemonstration(
            PermissionCoachScript.demonstration(start: start, target: target)[...], start: start, target: target,
            generation: generation)
    }

    private func runDemonstration(
        _ steps: ArraySlice<PermissionCoachScript.Step>, start: CGPoint, target: CGPoint, generation: Int
    ) {
        guard let step = steps.first else {
            loop(start: start, target: target, generation: generation)
            return
        }
        run(step)
        scheduler.after(step.wait) { [weak self] in
            guard let self, self.generation == generation else { return }
            self.runDemonstration(steps.dropFirst(), start: start, target: target, generation: generation)
        }
    }

    /// `easeOut(0.16)`, cleanup after 0.18.
    public func dismiss() {
        generation += 1
        let current = generation
        animate(.easeOut(duration: PermissionCoachScript.exitDuration)) {
            pose?.opacity = 0
            pose?.bubbleOpacity = 0
        }
        scheduler.after(PermissionCoachScript.exitCleanupDelay) { [weak self] in
            guard let self, self.generation == current else { return }
            self.pose = nil
            self.request = nil
            self.onShowingChange?(false)
        }
    }

    public func cancel() {
        generation += 1
        pose = nil
        request = nil
    }
}

/// Fallback icon: `hand.point.up.left.fill`, semibold, 20 under 18, in two contrasting colours.
struct PermissionCoachFallbackIcon: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let outer: Color = colorScheme == .dark ? .white : .black
        let inner: Color = colorScheme == .dark ? .black : .white
        ZStack {
            Image(systemName: "hand.point.up.left.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(outer)
            Image(systemName: "hand.point.up.left.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(inner)
        }
    }
}

struct PermissionCoachView: View {
    @ObservedObject var coach: PermissionCoachController
    var tint: OverlayCursorColorChoice

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var bubbleHeight: CGFloat = 0

    var body: some View {
        if let pose = coach.pose, pose.opacity > 0.001 {
            ZStack {
                PermissionCoachFallbackIcon()
                    .rotationEffect(.degrees(pose.rotationDegrees))
                    .shadow(
                        color: .black.opacity(PermissionCoachScript.shadowOpacity),
                        radius: PermissionCoachScript.shadowRadius
                    )
                    .scaleEffect(pose.scale)
                    .opacity(pose.opacity)
                    .position(pose.position)
                if let request = coach.request, request.showsBubble, !request.text.isEmpty {
                    CursorMessageBubbleView(
                        text: request.text, tint: tint, style: .permissionCoach, reduceMotion: reduceMotion,
                        onSizeChange: { bubbleHeight = $0.height }
                    )
                    .fixedSize()
                    .opacity(pose.bubbleOpacity)
                    .position(
                        x: pose.position.x, y: pose.position.y - PermissionCoachScript.bubbleGap - bubbleHeight / 2)
                }
            }
            .allowsHitTesting(false)
        }
    }
}
