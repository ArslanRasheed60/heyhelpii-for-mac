import CoreGraphics
import Foundation

/// The logic of `OverlayCursorPerformanceController`: owns the mover motions and stand-in state and tells the stages
/// what to animate. One per overlay.
///
/// Confined to one thread, the main thread in the app. Layers apply `CursorLayerCommand`s from `sink`; a software
/// renderer can instead read `state(of:at:)` every frame, which traces the same curve.
public final class CursorPerformanceController {
    public struct Presentation: Sendable, Equatable {
        public var cursorOpacity: Double
        public var systemCursorVisibilityOpacity: Double = 1
        public var isThinkingDotsHoldingCursorBody = false

        public init(cursorOpacity: Double = 0) {
            self.cursorOpacity = cursorOpacity
        }
    }

    public struct WantedDetachedLook: Sendable, Equatable {
        public var tint: OverlayCursorColorChoice
        public var restingRotationDegrees: Double
        public var isHovered: Bool
    }

    public var presentation: Presentation
    /// Where commands go. `CursorOverlayMachine` sets this and forwards them as `.layer` outputs.
    public var sink: ((CursorLayerCommand) -> Void)?

    public private(set) var bubbleMotion: MoverMotion
    public private(set) var bodyMotion: MoverMotion
    public private(set) var statePositionWrittenWithoutMoving: CGPoint?
    public private(set) var followAnimationSerial = 0
    public private(set) var flightGeneration = 0
    public private(set) var activeFlightPath: PointingFlightPath?
    public private(set) var activeFlightBeginTime = 0.0
    public private(set) var isFlightTriangleShown = false
    public private(set) var flightTriangleRestingRotationDegrees = CursorConstants.restingRotationDegrees
    public private(set) var flightTriangleSettleGeneration = 0
    public private(set) var isBubbleChasingBody = false
    public private(set) var isFloating = false
    public private(set) var isTriangleFloatPaused = false
    public private(set) var detachedFloatBeginTime = 0.0
    public private(set) var isDetachedLookShown = false
    public private(set) var detachedLookGeneration = 0
    public private(set) var wantedDetachedLook: WantedDetachedLook?
    public private(set) var attachedStages: Set<OverlayCursorStageRole> = []
    /// Float targets currently carrying the animation, as far as this controller has told the layers.
    public private(set) var floatedTargets: Set<FloatTarget> = []

    public var shake = ShakeDetector(configuration: .detach)

    private let scheduler: any CursorScheduling
    private var flightCompletionTimer: (any CursorScheduledTask)?
    private var standInOpacity = 1.0

    /// Both movers start at `model` with the follow spring. Passing no lifetime uses Core Animation's settling time.
    public init(
        model: CGPoint, scheduler: any CursorScheduling, cursorOpacity: Double = 0,
        stepLifetimeSeconds: Double? = nil
    ) {
        self.scheduler = scheduler
        presentation = Presentation(cursorOpacity: cursorOpacity)
        bubbleMotion = MoverMotion(model: model, stepLifetimeSeconds: stepLifetimeSeconds)
        bodyMotion = MoverMotion(model: model, stepLifetimeSeconds: stepLifetimeSeconds)
    }

    private func emit(_ command: CursorLayerCommand) { sink?(command) }

    private func isAttached(_ role: OverlayCursorStageRole) -> Bool { attachedStages.contains(role) }

    // MARK: Reading positions

    /// Position and velocity, spring residual included. The navigation stage shares the body's motion.
    public func state(of role: OverlayCursorStageRole, at time: Double) -> CursorSpringState {
        role == .bubble ? bubbleMotion.state(at: time) : bodyMotion.state(at: time)
    }

    /// The body's plan sample or its target, with no spring residual.
    public func bodyTargetPosition(at time: Double) -> CGPoint { bodyMotion.targetPosition(at: time) }

    public var isBodyPlanActive: Bool { bodyMotion.isPlanActive(at: scheduler.now) }

    // MARK: Stage lifecycle

    public func stageDidAttach(_ role: OverlayCursorStageRole) {
        attachedStages.insert(role)
        switch role {
        case .bubble:
            emit(.setMoverModelPosition(.bubble, bubbleMotion.model))
        case .navigation:
            emit(.setMoverModelPosition(.navigation, bodyMotion.model))
        case .body:
            emit(.setMoverModelPosition(.body, bodyMotion.model))
            isFlightTriangleShown = false
            floatedTargets = []
            emit(.restoreHostedTriangle)
            reapplyFloat()
            if let wanted = wantedDetachedLook {
                showDetachedLook(
                    tint: wanted.tint, rotationDegrees: wanted.restingRotationDegrees, isHovered: wanted.isHovered,
                    entering: false)
            }
        }
    }

    /// Clears the reference only for the stage in place.
    public func stageDidDetach(_ role: OverlayCursorStageRole) {
        attachedStages.remove(role)
    }

    /// The mover changed windows. Layers may have dropped animations, so float returns and a missing pulse reapplies
    /// the look.
    public func bodyMoverDidMoveToWindow(floatTargetsCarryingAnimation: Set<FloatTarget>, hasPulseAnimation: Bool) {
        floatedTargets = floatTargetsCarryingAnimation
        reapplyFloat()
        if isDetachedLookShown, wantedDetachedLook != nil, !hasPulseAnimation {
            reapplyDetachedLook(force: true)
        }
    }

    // MARK: Following

    public func follow(to position: CGPoint, at time: Double, role: OverlayCursorStageRole) {
        let motion = role == .bubble ? bubbleMotion : bodyMotion
        if motion.model == position, !motion.isPlanActive(at: time) { return }
        let retarget: MoverMotion.Retarget
        if role == .bubble {
            retarget = bubbleMotion.retarget(to: position, at: time)
        } else {
            retarget = bodyMotion.retarget(to: position, at: time)
            cancelFlight()
            syncNavigationModel()
        }
        followAnimationSerial += 1
        guard isAttached(role) else { return }
        if retarget.planInterrupted { emit(.removeAllMoverAnimations(role)) }
        emit(.setMoverModelPosition(role, position))
        let current = role == .bubble ? bubbleMotion : bodyMotion
        emit(
            .addMoverAnimation(
                role, .follow(step: retarget.step, motion: current, serial: followAnimationSerial)))
    }

    public func snap(to position: CGPoint, role: OverlayCursorStageRole) {
        if role == .bubble {
            bubbleMotion.setWithoutSpring(position)
        } else {
            bodyMotion.setWithoutSpring(position)
            cancelFlight()
        }
        if isAttached(role) {
            emit(.removeAllMoverAnimations(role))
            emit(.setMoverModelPosition(role, position))
        }
        guard role != .bubble else { return }
        syncNavigationModel()
        if isBubbleChasingBody { follow(to: position, at: scheduler.now, role: .bubble) }
    }

    private func syncNavigationModel() {
        guard isAttached(.navigation) else { return }
        emit(.setMoverModelPosition(.navigation, bodyMotion.model))
    }

    /// The next `statePositionDidChange` with this value moves nothing.
    public func markStatePositionWrittenWithoutMoving(_ position: CGPoint) {
        statePositionWrittenWithoutMoving = position
    }

    /// Every write of the view's cursor position lands here.
    public func statePositionDidChange(_ position: CGPoint) {
        if let marked = statePositionWrittenWithoutMoving {
            statePositionWrittenWithoutMoving = nil
            if marked == position { return }
        }
        snap(to: position, role: .body)
    }

    // MARK: Flight

    public func cancelFlight() {
        flightGeneration += 1
        activeFlightPath = nil
        flightCompletionTimer?.cancel()
        flightCompletionTimer = nil
    }

    public func setBubbleChasingBody(_ chasing: Bool) {
        guard chasing != isBubbleChasingBody else { return }
        isBubbleChasingBody = chasing
        if chasing { buildBubblePlan() }
    }

    public func startFlight(
        path: PointingFlightPath, tint: OverlayCursorColorChoice, startRotationDegrees: Double,
        completion: @escaping () -> Void
    ) {
        flightCompletionTimer?.cancel()
        flightGeneration += 1
        flightTriangleSettleGeneration += 1
        let generation = flightGeneration
        let begin = scheduler.now
        let poses = path.poses()
        activeFlightPath = path
        activeFlightBeginTime = begin
        install(
            MoverMotion.Plan(
                beginTime: begin, stepSeconds: CursorConstants.planSampleStep, positions: poses.map(\.position)),
            role: .body)
        if isBubbleChasingBody { buildBubblePlan() }

        if isAttached(.body) {
            emit(.setStandInTint(tint))
            let rotation = isFlightTriangleShown ? flightTriangleRestingRotationDegrees : startRotationDegrees
            showStandIn()
            let visuals = StandInFlightVisuals(
                path: path, poses: poses, beginTime: begin, startRotationDegrees: rotation)
            flightTriangleRestingRotationDegrees = visuals.restingRotationDegrees
            emit(.applyFlightVisuals(visuals))
        }

        flightCompletionTimer = scheduler.after(path.completionDelay, tolerance: 0) { [weak self] in
            guard let self, self.flightGeneration == generation else { return }
            self.activeFlightPath = nil
            self.flightCompletionTimer = nil
            completion()
        }
    }

    private func install(_ plan: MoverMotion.Plan, role: OverlayCursorStageRole) {
        if role == .bubble {
            bubbleMotion.install(plan)
        } else {
            bodyMotion.install(plan)
            syncNavigationModel()
        }
        guard let last = plan.positions.last, isAttached(role) else { return }
        emit(.removeAllMoverAnimations(role))
        emit(.setMoverModelPosition(role, last))
        emit(.addMoverAnimation(role, .plan(plan)))
    }

    /// Simulates the bubble's spring chasing the body plan, stopping early once settled past the plan's end.
    private func buildBubblePlan() {
        let now = scheduler.now
        guard let bodyPlan = bodyMotion.plan, now < bodyPlan.endTime else {
            follow(to: bodyMotion.model, at: now, role: .bubble)
            return
        }
        let step = CursorConstants.planSampleStep
        let horizon = bodyPlan.endTime + CursorConstants.bubbleChaseExtraSeconds
        var state = bubbleMotion.state(at: now)
        var positions = [state.position]
        var time = now
        while time < horizon {
            time += step
            let target = bodyMotion.position(at: time)
            state = bubbleMotion.spring.stepped(state, toward: target, by: step)
            positions.append(state.position)
            if time >= bodyPlan.endTime, (state.position - target).length < CursorConstants.bubbleChaseSettleDistance,
                state.velocity.length < CursorConstants.bubbleChaseSettleSpeed
            {
                positions[positions.count - 1] = target
                break
            }
        }
        install(MoverMotion.Plan(beginTime: now, stepSeconds: step, positions: positions), role: .bubble)
    }

    /// Freezes the stand-in where the elapsed time puts it and snaps the body there.
    public func stopFlight() {
        let now = scheduler.now
        if bodyMotion.isPlanActive(at: now) {
            let position = bodyMotion.position(at: now)
            if isAttached(.body), let path = activeFlightPath, isFlightTriangleShown {
                let elapsed = now - activeFlightBeginTime
                let pose = path.pose(atProgress: elapsed / path.duration)
                let rotation =
                    elapsed < CursorConstants.flightFrameInterval
                    ? flightTriangleRestingRotationDegrees : pose.rotationDegrees
                flightTriangleRestingRotationDegrees = rotation
                emit(
                    .freezeStandIn(
                        rotationDegrees: rotation, scale: pose.scale,
                        shadowRadius: StandInFlightVisuals.shadowRadius(scale: pose.scale)))
            }
            snap(to: position, role: .body)
        }
        cancelFlight()
    }

    // MARK: Stand-in

    private func showStandIn() {
        guard isAttached(.body) else { return }
        emit(.showStandIn)
        isFlightTriangleShown = true
    }

    /// Returns the rotation to rest. Not animated, the stand-in hides at once; animated, it hides when the settle ends.
    public func settle(toRotationDegrees target: Double, animated: Bool) {
        guard isFlightTriangleShown, isAttached(.body) else { return }
        flightTriangleSettleGeneration += 1
        let generation = flightTriangleSettleGeneration
        let current = StandInSettleAnimation.normalized(flightTriangleRestingRotationDegrees)
        guard animated else {
            hideStandIn(generation: generation)
            return
        }
        emit(.settleStandIn(StandInSettleAnimation(fromDegrees: current, toDegrees: target)))
        flightTriangleRestingRotationDegrees = target
        scheduler.after(CursorConstants.settleDuration) { [weak self] in
            self?.hideStandIn(generation: generation)
        }
    }

    private func hideStandIn(generation: Int) {
        guard generation == flightTriangleSettleGeneration, isFlightTriangleShown, isAttached(.body) else { return }
        isFlightTriangleShown = false
        emit(.restoreHostedTriangle)
        scheduler.after(CursorConstants.standInHideDelay) { [weak self] in
            guard let self, !self.isFlightTriangleShown, self.isAttached(.body) else { return }
            self.emit(.clearStandIn)
        }
    }

    public func setStandInOpacity(_ opacity: Double) {
        guard isAttached(.body) else { return }
        let target = min(max(opacity, 0), 1)
        guard target != standInOpacity else { return }
        standInOpacity = target
        let fade =
            isDetachedLookShown
            ? CursorValueAnimation(target: target, duration: CursorConstants.standInFadeDuration, curve: .easeIn)
            : nil
        emit(.setStandInOpacity(target, fade: fade))
    }

    // MARK: Detached look

    public func showDetachedLook(
        tint: OverlayCursorColorChoice, rotationDegrees: Double, isHovered: Bool, entering: Bool
    ) {
        wantedDetachedLook = WantedDetachedLook(
            tint: tint, restingRotationDegrees: rotationDegrees, isHovered: isHovered)
        guard isAttached(.body) else { return }
        detachedLookGeneration += 1
        flightTriangleSettleGeneration += 1
        emit(.setStandInTint(tint))
        emit(
            .applyDetachedLook(
                DetachedLookPlan(
                    tint: tint, rotationDegrees: rotationDegrees, isHovered: isHovered, entering: entering,
                    now: scheduler.now)))
        flightTriangleRestingRotationDegrees = rotationDegrees
        showStandIn()
        isDetachedLookShown = true
        reapplyFloat()
    }

    /// Reapplies the wanted look when forced or when the stand-in is not showing.
    public func reapplyDetachedLook(force: Bool) {
        guard let wanted = wantedDetachedLook, force || !isFlightTriangleShown else { return }
        showDetachedLook(
            tint: wanted.tint, rotationDegrees: wanted.restingRotationDegrees, isHovered: wanted.isHovered,
            entering: false)
    }

    public func setDetachedHover(_ isHovered: Bool) {
        wantedDetachedLook?.isHovered = isHovered
        guard isDetachedLookShown, isAttached(.body) else { return }
        emit(.animateDetachedHover(DetachedHoverAnimation(isHovered: isHovered)))
    }

    public func exitDetachedLook() {
        wantedDetachedLook = nil
        guard isDetachedLookShown, isAttached(.body) else { return }
        isDetachedLookShown = false
        detachedLookGeneration += 1
        let lookGeneration = detachedLookGeneration
        let settleGeneration = flightTriangleSettleGeneration
        emit(.exitDetachedLook(DetachedExitPlan()))
        scheduler.after(CursorSpring.standInEnter.settlingDuration) { [weak self] in
            guard let self, self.detachedLookGeneration == lookGeneration else { return }
            self.hideStandIn(generation: settleGeneration)
        }
    }

    // MARK: Float

    private var floatTargets: [FloatTarget] {
        isTriangleFloatPaused ? [.contentHosting] : FloatTarget.triangleLayers + [.contentHosting]
    }

    public func setFloating(_ floating: Bool) {
        guard floating != isFloating else {
            if floating { reapplyFloat() }
            return
        }
        isFloating = floating
        if floating {
            reapplyFloat()
        } else {
            stopFloat(FloatTarget.triangleLayers + [.contentHosting])
        }
    }

    public func setTriangleFloatPaused(_ paused: Bool) {
        guard paused != isTriangleFloatPaused else { return }
        isTriangleFloatPaused = paused
        guard isFloating else { return }
        if paused {
            stopFloat(FloatTarget.triangleLayers)
        } else {
            reapplyFloat()
        }
    }

    /// Common phase: the begin time resets only when no target already floats.
    private func reapplyFloat() {
        guard isFloating, isAttached(.body) else { return }
        let targets = floatTargets
        let missing = targets.filter { !floatedTargets.contains($0) }
        guard !missing.isEmpty else { return }
        if missing.count == targets.count { detachedFloatBeginTime = scheduler.now }
        for target in missing {
            floatedTargets.insert(target)
            emit(.addFloat(target, FloatAnimation(beginTime: detachedFloatBeginTime)))
        }
    }

    private func stopFloat(_ targets: [FloatTarget]) {
        for target in targets {
            floatedTargets.remove(target)
            emit(.stopFloat(target))
        }
    }

    // MARK: Teardown

    public func teardown() {
        flightTriangleSettleGeneration += 1
        let now = scheduler.now
        for role in [OverlayCursorStageRole.bubble, .body] {
            snap(to: state(of: role, at: now).position, role: role)
        }
        cancelFlight()
        guard isFlightTriangleShown, isAttached(.body) else { return }
        isFlightTriangleShown = false
        emit(.restoreHostedTriangle)
        emit(.clearStandIn)
    }
}
