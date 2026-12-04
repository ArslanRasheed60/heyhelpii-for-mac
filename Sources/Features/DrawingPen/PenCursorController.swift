import CoreGraphics
import CursorMotionKit
import Foundation

/// `ScreenDrawingPenCursorController`: the pen triangle in the drawing panel. One per canvas and one per lesson player,
/// confined to the main thread.
///
/// In normal mode the pen borrows the role of the cursor through `PenHandoff` and gives it back. With a
/// `standaloneTint` it is a lesson pen: no hand-off, no rest, and it animates even under Reduce Motion.
public final class PenCursorController {
    public struct Environment {
        /// Timers and `CACurrentMediaTime`.
        public var scheduler: any CursorScheduling
        /// `NSWorkspace.accessibilityDisplayShouldReduceMotion`, read once per register.
        public var reduceMotion: () -> Bool
        /// `nil` means the cursor can never be borrowed.
        public var handoff: PenHandoff?
        /// The `ScreenDrawingPen` subject: delivered to every overlay's `receivePenStroke`.
        public var publishFollowerStroke: (PenStrokeMessage) -> Void

        public init(
            scheduler: any CursorScheduling, reduceMotion: @escaping () -> Bool = { false },
            handoff: PenHandoff? = nil, publishFollowerStroke: @escaping (PenStrokeMessage) -> Void = { _ in }
        ) {
            self.scheduler = scheduler
            self.reduceMotion = reduceMotion
            self.handoff = handoff
            self.publishFollowerStroke = publishFollowerStroke
        }
    }

    public let layers = PenLayers()
    public let standaloneTint: OverlayCursorColorChoice?
    public internal(set) var planner = PenPlanner()
    public private(set) var displayFrame = CGRect.zero
    public private(set) var isOnCanvas = false
    public private(set) var tintUsedForTriangle: OverlayCursorColorChoice?
    /// The lesson player replaces this with its clock.
    public var timeSource: () -> Double

    private let environment: Environment
    private var restItem: (any CursorScheduledTask)?

    public init(environment: Environment, standaloneTint: OverlayCursorColorChoice? = nil) {
        self.environment = environment
        self.standaloneTint = standaloneTint
        let scheduler = environment.scheduler
        timeSource = { scheduler.now }
    }

    /// A lesson pen over `(0, 0, size)`. `clock` is the lesson clock's `now`.
    public static func lesson(
        size: CGSize, tint: OverlayCursorColorChoice, scheduler: any CursorScheduling, clock: @escaping () -> Double
    ) -> PenCursorController {
        let controller = PenCursorController(environment: Environment(scheduler: scheduler), standaloneTint: tint)
        controller.timeSource = clock
        controller.setDisplayFrame(CGRect(origin: .zero, size: size))
        return controller
    }

    /// The lesson pen's tint: `overlayCursorColorHex`, with no match meaning blue.
    public static func lessonTint(defaults: any CursorDefaults) -> OverlayCursorColorChoice {
        OverlayCursorColorChoice.matching(hex: defaults.string(forKey: OverlayCursorColorChoice.userDefaultsKey))
    }

    /// Global frame of the display. A width of zero disables the pen.
    public func setDisplayFrame(_ frame: CGRect) {
        displayFrame = frame
        layers.setDisplayFrame(frame)
    }

    // MARK: Register

    /// A batch of painted strokes, in canvas units.
    public func register(pointsPerUnit: CGFloat, strokes: [PenStrokeInput]) {
        guard !strokes.isEmpty, displayFrame.width > 0 else { return }

        if standaloneTint == nil, environment.reduceMotion() {
            environment.handoff?.hideElsewhere(frame: displayFrame)
            sendToFollower(pointsPerUnit: pointsPerUnit, strokes: strokes)
            return
        }

        let now = timeSource()
        if !isOnCanvas {
            let target = strokes.first?.points.first.map {
                PenCoordinates.penPoint(ink: $0, pointsPerUnit: pointsPerUnit, in: displayFrame.size)
            }
            guard acquire(now: now, target: target) else {
                sendToFollower(pointsPerUnit: pointsPerUnit, strokes: strokes)
                return
            }
        }

        restItem?.cancel()
        for stroke in strokes {
            planner.append(PenStroke(input: stroke, pointsPerUnit: pointsPerUnit, displaySize: displayFrame.size))
        }
        planner.prune(now: now)
        planner.planFlights(now: now, layerPosition: layers.triangle.position)
        let trajectory = planner.buildTrajectory(now: now, layerPosition: layers.triangle.position)
        layers.play(trajectory)
        scheduleRest(after: trajectory, builtAt: now)
    }

    /// No minimum duration here; the follower applies its own.
    private func sendToFollower(pointsPerUnit: CGFloat, strokes: [PenStrokeInput]) {
        for stroke in strokes {
            environment.publishFollowerStroke(
                PenStrokeMessage(
                    globalPoints: stroke.points.map {
                        PenCoordinates.followerGlobal(ink: $0, pointsPerUnit: pointsPerUnit, frame: displayFrame)
                    },
                    startTime: stroke.beginTime, durationSeconds: stroke.duration, ease: stroke.timing,
                    displayFrame: displayFrame))
        }
    }

    // MARK: Acquire

    private func acquire(now: Double, target: CGPoint?) -> Bool {
        let position: CGPoint
        let tint: OverlayCursorColorChoice
        let arrivesAfter: Double
        if let standaloneTint {
            position = target ?? CGPoint(x: displayFrame.width / 2, y: displayFrame.height / 2)
            tint = standaloneTint
            arrivesAfter = 0
        } else {
            let hint = target.map { PenCoordinates.global(fromLocal: $0, frame: displayFrame) }
            guard let borrowed = environment.handoff?.borrow(frame: displayFrame, hint: hint) else { return false }
            position = PenCoordinates.local(fromGlobal: borrowed.center, frame: displayFrame)
            tint = borrowed.tint
            arrivesAfter = borrowed.arrivesAfter
        }

        if tint != tintUsedForTriangle || layers.triangle.path == nil {
            layers.applyLook(tint: tint)
            tintUsedForTriangle = tint
        }
        layers.place(at: position, hidden: arrivesAfter > 0)
        planner.begin(at: now, position: position)
        isOnCanvas = true

        if arrivesAfter > 0 {
            if let target { planner.addFlyIn(from: position, to: target, start: now + arrivesAfter) }
            environment.scheduler.after(arrivesAfter) { [weak self] in
                guard let self, self.isOnCanvas else { return }
                self.layers.unhide()
            }
        }

        if standaloneTint == nil {
            environment.handoff?.setReclaim(frame: displayFrame) { [weak self] in self?.reclaim() }
        }
        return true
    }

    // MARK: Rest and hand back

    /// Normal mode only.
    private func scheduleRest(after trajectory: PenTrajectory, builtAt now: Double) {
        guard standaloneTint == nil else { return }
        let delay = trajectory.restDelay(elapsedSinceBuild: environment.scheduler.now - now)
        restItem?.cancel()
        restItem = environment.scheduler.after(delay) { [weak self] in self?.rest() }
    }

    /// If a stroke is still running this does nothing, and nothing reschedules it until the next register.
    private func rest() {
        guard isOnCanvas else { return }
        let now = environment.scheduler.now
        if planner.strokes.contains(where: { now < $0.endTime }) { return }
        handBack(at: sample(at: now))
    }

    /// The canvas gives the cursor back: new stream, clear, fade, end of answer. In a lesson it only cancels the rest
    /// item.
    public func requestHandBack() {
        restItem?.cancel()
        restItem = nil
        guard isOnCanvas, standaloneTint == nil else { return }
        handBack(at: sample(at: timeSource()))
    }

    /// The pen stays visible 50 ms while the cursor reappears at the same point.
    private func handBack(at position: CGPoint) {
        isOnCanvas = false
        planner.clearStrokesAndFlights()
        environment.handoff?.setReclaim(frame: displayFrame, handler: nil)
        environment.handoff?.handBack(
            frame: displayFrame, global: PenCoordinates.global(fromLocal: position, frame: displayFrame))
        environment.scheduler.after(PenConstants.handBackHideDelay) { [weak self] in
            guard let self, !self.isOnCanvas else { return }
            self.layers.hide(at: position)
        }
    }

    /// The cursor takes the pen away for a flight or a follower stroke. It hides at once and does not call the overlay,
    /// because the caller is the overlay. Returns where it was, global.
    @discardableResult
    public func reclaim() -> CGPoint? {
        guard isOnCanvas else { return nil }
        let position = sample(at: timeSource())
        isOnCanvas = false
        planner.clearStrokesAndFlights()
        restItem?.cancel()
        restItem = nil
        environment.handoff?.setReclaim(frame: displayFrame, handler: nil)
        layers.hide(at: position)
        return PenCoordinates.global(fromLocal: position, frame: displayFrame)
    }

    /// Lesson player only.
    public func reset() {
        restItem?.cancel()
        restItem = nil
        isOnCanvas = false
        planner.clearAll()
        layers.hide(at: nil)
    }

    private func sample(at t: Double) -> CGPoint {
        planner.sample(at: t, layerPosition: layers.triangle.position).position
    }
}
