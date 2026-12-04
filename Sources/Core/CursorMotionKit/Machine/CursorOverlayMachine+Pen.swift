import CoreGraphics
import Foundation

/// The seven operations an overlay gives the pen hand-off, and the stroke-driven fallback.
extension CursorOverlayMachine {
    /// The closures to register with `ScreenDrawingPenHandoff`, once per overlay on appear. They hold the machine weakly.
    public var penOverlay: CursorPenOverlay {
        CursorPenOverlay(
            takeOver: { [weak self] in self?.penTakeOver() },
            handBack: { [weak self] in self?.penHandBack($0) },
            depart: { [weak self] in self?.penDepart(aim: $0) },
            arrive: { [weak self] in self?.penArrive($0) },
            flyHome: { [weak self] in self?.penFlyHome() },
            returnNow: { [weak self] in self?.penReturnNow() },
            hideHere: { [weak self] in self?.penHideHere() })
    }

    /// Welcome text on screen and a detached cursor both refuse the pen.
    private var isPenBlocked: Bool { state.isWelcomeBlocking || companion.isCursorDetached }

    /// The cursor freezes; it stops being drawn 34 ms after the pen appears over it.
    public func penTakeOver() -> (center: CGPoint, tint: OverlayCursorColorChoice)? {
        var result: (center: CGPoint, tint: OverlayCursorColorChoice)?
        perform {
            guard !isPenBlocked else { return }
            invalidateNavigationTimer()
            state.isParkedAtAnnotationMark = false
            state.buddyNavigationMode = .navigatingToTarget
            state.isReturningToCursor = false
            state.triangleRotationDegrees = CursorConstants.restingRotationDegrees
            state.buddyFlightScale = 1
            resetToRest()
            state.isScreenDrawingPenBorrowed = true
            scheduler.after(CursorConstants.penCanvasDelay) { [weak self] in
                guard let self else { return }
                self.perform {
                    guard self.state.isScreenDrawingPenBorrowed else { return }
                    self.state.isScreenDrawingPenOnCanvas = true
                }
            }
            result = (display.global(fromLocal: state.cursorPosition), companion.cursorColor)
        }
        return result
    }

    /// The cursor stays parked at the last ink point until the pointer moves more than 40 pt.
    public func penHandBack(_ globalPoint: CGPoint) {
        perform {
            setCursorPosition(display.local(fromGlobal: globalPoint))
            state.isScreenDrawingPenBorrowed = false
            state.isScreenDrawingPenOnCanvas = false
            parkWithoutFade()
        }
    }

    /// Flies off this display's edge towards `aim`, global, and reports the exit and the time it takes.
    public func penDepart(aim: CGPoint) -> (exit: CGPoint, seconds: Double)? {
        var result: (exit: CGPoint, seconds: Double)?
        perform {
            guard !isPenBlocked else { return }
            resetToRest()
            let from = state.cursorPosition
            let exit = CursorPlacement.exitPoint(from: from, toward: display.local(fromGlobal: aim), in: display.size)
            let seconds = PointingFlightPath.flightDuration(
                distance: (exit - from).length, minimumDuration: CursorConstants.penFlightMinimumDuration)
            state.isParkedAtAnnotationMark = false
            state.buddyNavigationMode = .navigatingToTarget
            state.isReturningToCursor = false
            flyTo(exit, minimumDuration: CursorConstants.penFlightMinimumDuration) { [weak self] in
                self?.state.isScreenDrawingPenBorrowed = true
                self?.state.isScreenDrawingPenOnCanvas = true
            }
            result = (display.global(fromLocal: exit), seconds)
        }
        return result
    }

    /// Back on the home display after a trip: fly to the pointer.
    public func penArrive(_ globalPoint: CGPoint) {
        perform {
            state.isScreenDrawingPenBorrowed = false
            state.isScreenDrawingPenOnCanvas = false
            setCursorPosition(display.local(fromGlobal: globalPoint))
            flyToPointer()
        }
    }

    /// Flies toward the pointer and off this display's edge, then ends as a finished return.
    public func penFlyHome() {
        perform {
            reclaimGuard()
            state.isParkedAtAnnotationMark = false
            let exit = CursorPlacement.exitPoint(
                from: state.cursorPosition, toward: display.local(fromGlobal: environment.mouseLocation()),
                in: display.size)
            state.buddyNavigationMode = .navigatingToTarget
            state.isReturningToCursor = false
            flyTo(exit, minimumDuration: CursorConstants.penFlightMinimumDuration) { [weak self] in
                self?.finishReturn()
            }
        }
    }

    public func penReturnNow() {
        perform {
            reclaimGuard()
            state.isParkedAtAnnotationMark = false
            finishReturn()
        }
    }

    public func penHideHere() {
        perform {
            resetToRest()
            state.isParkedAtAnnotationMark = false
            state.buddyNavigationMode = .navigatingToTarget
            state.isReturningToCursor = false
            state.isScreenDrawingPenBorrowed = true
            state.isScreenDrawingPenOnCanvas = true
        }
    }

    /// A published stroke, for the path that runs when the pen cannot be borrowed.
    public func receivePenStroke(_ stroke: PenStrokeMessage) {
        perform {
            guard display.matches(displayFrame: stroke.displayFrame), !state.isWelcomeBlocking else { return }
            reclaimGuard()
            let points = stroke.globalPoints.map { display.local(fromGlobal: $0) }
            guard let last = points.last else { return }
            invalidateNavigationTimer()
            state.isParkedAtAnnotationMark = false
            state.buddyNavigationMode = .navigatingToTarget
            state.isReturningToCursor = false
            state.triangleRotationDegrees = CursorConstants.restingRotationDegrees
            state.buddyFlightScale = 1
            resetToRest()
            let pointer = display.local(fromGlobal: environment.mouseLocation())
            state.cursorPositionWhenNavigationStarted = pointer
            if environment.reduceMotion() {
                setCursorPosition(last)
                parkWithoutFade()
                return
            }
            guard let follower = environment.penFollower else { return }
            follower.begin(stroke: stroke, localPoints: points)
            navigationAnimationTimer = scheduler.every(1 / Double(display.followerRateHz)) { [weak self] in
                guard let self else { return }
                self.perform {
                    let step = follower.step(now: self.scheduler.now, from: self.state.cursorPosition)
                    self.setCursorPosition(step.position)
                    guard step.isDone else { return }
                    self.invalidateNavigationTimer()
                    self.parkWithoutFade()
                }
            }
        }
    }
}
