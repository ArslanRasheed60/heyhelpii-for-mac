import CoreGraphics
import Foundation
import Testing

@testable import CursorMotionKit

@Suite("Detected element and pointing")
struct DetectedElementTests {
    private let element = CGPoint(x: 1000, y: 500)  // global; local (1000, 400); park (1008, 412)

    private func typed(_ harness: Harness, text: String) {
        harness.scheduler.advance(by: Double(text.count) * harness.random.uniformValue + 1e-9)
    }

    /// "Sets `cursorPositionWhenNavigationStarted = local(mouse)`, `mode = navigating`, `isReturning = false`, flies to
    /// `parkPosition(local(location))`."
    @Test func flightStarts() {
        let harness = Harness()
        let target = harness.detect(global: element)
        #expect(target == CGPoint(x: 1008, y: 412))
        #expect(harness.state.buddyNavigationMode == .navigatingToTarget)
        #expect(!harness.state.isReturningToCursor)
        #expect(harness.state.cursorPositionWhenNavigationStarted == CGPoint(x: 100, y: 200))
        let path = try! #require(harness.performance.activeFlightPath)
        #expect(path.startPosition == CGPoint(x: 135, y: 225))
        #expect(path.endPosition == CGPoint(x: 1008, y: 412))
        #expect(path.totalFrames == 66)  // 892.8 pt / 800 = 1.116 s
    }

    /// The start is "the body's current position (with spring residual)".
    @Test func startIncludesTheSpringResidual() {
        let harness = Harness()
        harness.movePointer(local: CGPoint(x: 300, y: 400))
        harness.scheduler.advance(by: 0.05)
        let residual = harness.performance.state(of: .body, at: harness.now).position
        harness.detect(global: element)
        #expect(harness.performance.activeFlightPath?.startPosition == residual)
    }

    @Test func aMissingDisplayFrameDoesNotFly() {
        let harness = Harness()
        harness.companion.detectedElementScreenLocation = element
        #expect(harness.state.buddyNavigationMode == .followingCursor)
        #expect(harness.performance.activeFlightPath == nil)
    }

    @Test func anotherDisplaysElementDoesNotFly() {
        let harness = Harness()
        var next = harness.companion
        next.detectedElementDisplayFrame = CGRect(x: 2000, y: 0, width: 1000, height: 800)
        next.detectedElementScreenLocation = CGPoint(x: 2500, y: 400)
        harness.companion = next
        #expect(harness.state.buddyNavigationMode == .followingCursor)
    }

    /// A display frame whose centre lies in this screen counts.
    @Test func aFrameCentredHereFlies() {
        let harness = Harness()
        var next = harness.companion
        next.detectedElementDisplayFrame = CGRect(x: 100, y: 100, width: 200, height: 200)
        next.detectedElementScreenLocation = element
        harness.companion = next
        #expect(harness.state.buddyNavigationMode == .navigatingToTarget)
    }

    /// "Guard ...: welcome not showing or welcome text empty."
    @Test func welcomeBlocks() {
        let harness = Harness()
        harness.machine.setWelcome(show: true, text: "hi")
        harness.detect(global: element)
        #expect(harness.state.buddyNavigationMode == .followingCursor)

        let emptyText = Harness()
        emptyText.machine.setWelcome(show: true, text: "")
        emptyText.detect(global: element)
        #expect(emptyText.state.buddyNavigationMode == .navigatingToTarget)
    }

    /// "Arrival: `mode = pointing`, `rotation = −35`, settle the stand-in; bubble text empty, opacity 1, size 0, scale 0.5."
    /// The first character lands in the same step, which sets scale 1.
    @Test func arrival() {
        let harness = Harness()
        harness.detect(global: element, bubbleText: "Save")
        harness.finishFlight()
        #expect(harness.state.buddyNavigationMode == .pointingAtTarget)
        #expect(harness.state.triangleRotationDegrees == -35)
        #expect(harness.state.cursorPosition == CGPoint(x: 1008, y: 412))
        #expect(harness.state.buddyFlightScale == 1)
        #expect(harness.state.navigationBubbleOpacity == 1)
        #expect(harness.state.navigationBubbleText == "S")
        #expect(harness.state.navigationBubbleScale == 1)
        #expect(harness.layerCommands.contains {
            if case .settleStandIn(let settle) = $0 { settle.modelRotationDegrees == -35 } else { false }
        })
    }

    /// "the arrival position is marked first": the final state write does not snap the body.
    @Test func landingDoesNotMoveTheBody() {
        let harness = Harness()
        harness.detect(global: element, bubbleText: "x")
        harness.clearOutputs()
        harness.finishFlight()
        #expect(!harness.layerCommands.contains(.removeAllMoverAnimations(.body)))
        #expect(harness.performance.bodyMotion.model == CGPoint(x: 1008, y: 412))
    }

    /// Per-character delay is a uniform draw from 0.03…0.06.
    @Test func typewriter() {
        let random = ScriptedRandom(uniformValue: 0.05)
        let harness = Harness(random: random)
        harness.detect(global: element, bubbleText: "Save")
        harness.finishFlight()
        #expect(harness.state.navigationBubbleText == "S")
        harness.scheduler.advance(by: 0.05)
        #expect(harness.state.navigationBubbleText == "Sa")
        harness.scheduler.advance(by: 0.1)
        #expect(harness.state.navigationBubbleText == "Sav" + "e")
        #expect(random.uniformRanges.allSatisfy { $0 == 0.03...0.06 })
        #expect(random.uniformRanges.count == 4)
    }

    /// "text is `detectedElementBubbleText`, or a random phrase".
    @Test func randomPhrase() {
        let random = ScriptedRandom(index: 2)
        let harness = Harness(random: random)
        harness.detect(global: element)
        harness.finishFlight()
        #expect(random.indexCounts == [6])
        typed(harness, text: "over here!")
        #expect(harness.state.navigationBubbleText == "over here!")
    }

    @Test func phrases() {
        #expect(CursorOverlayDefaults.navigationPointerPhrases == [
            "right here!", "this one!", "over here!", "click this!", "here it is!", "found it!",
        ])
    }

    /// "Otherwise: after 3.0 s, if pointing, bubble opacity 0; after 0.5 s more, if pointing, return."
    @Test func holdThenReturn() {
        let harness = Harness()
        harness.detect(global: element, bubbleText: "Hi")
        harness.finishFlight()
        typed(harness, text: "Hi")
        #expect(harness.state.buddyNavigationMode == .pointingAtTarget)
        harness.scheduler.advance(by: 2.99)
        #expect(harness.state.navigationBubbleOpacity == 1)
        harness.scheduler.advance(by: 0.02)
        #expect(harness.state.navigationBubbleOpacity == 0)
        #expect(harness.state.buddyNavigationMode == .pointingAtTarget)
        harness.scheduler.advance(by: 0.48)
        #expect(harness.state.buddyNavigationMode == .pointingAtTarget)
        harness.scheduler.advance(by: 0.02)
        #expect(harness.state.buddyNavigationMode == .navigatingToTarget)
        #expect(harness.state.isReturningToCursor)
    }

    /// "If `hold`: after 1.0 s, if pointing, bubble opacity 0; after 0.2 s more, if pointing, clear text and scale 1, then
    /// park."
    @Test func annotationHoldThenPark() {
        var companion = CompanionCursorState()
        companion.shouldHoldAnnotationVisuals = true
        companion.activeAnnotationDisplayFrame = Harness.frame
        let harness = Harness(companion: companion)
        harness.detect(global: element, bubbleText: "Hi")
        harness.finishFlight()
        typed(harness, text: "Hi")
        harness.scheduler.advance(by: 0.99)
        #expect(harness.state.navigationBubbleOpacity == 1)
        harness.scheduler.advance(by: 0.02)
        #expect(harness.state.navigationBubbleOpacity == 0)
        #expect(harness.state.navigationBubbleText == "Hi")
        #expect(harness.state.buddyNavigationMode == .pointingAtTarget)
        harness.scheduler.advance(by: 0.2)
        #expect(harness.state.navigationBubbleText == "")
        #expect(harness.state.navigationBubbleScale == 1)
        #expect(harness.state.isParkedAtAnnotationMark)
        #expect(harness.state.buddyNavigationMode == .navigatingToTarget)
    }

    @Test func holdNeedsAnAnnotationFrame() {
        var companion = CompanionCursorState()
        companion.shouldHoldAnnotationVisuals = true
        let harness = Harness(companion: companion)
        harness.detect(global: element, bubbleText: "Hi")
        harness.finishFlight()
        typed(harness, text: "Hi")
        harness.scheduler.advance(by: 1.3)
        #expect(harness.state.navigationBubbleOpacity == 1)
        #expect(!harness.state.isParkedAtAnnotationMark)
    }

    /// Holds are not cancelled; they only check that it is still pointing.
    @Test func holdsDoNothingOnceNotPointing() {
        let harness = Harness()
        harness.detect(global: element, bubbleText: "Hi")
        harness.finishFlight()
        typed(harness, text: "Hi")
        harness.machine.resetAnnotationVisuals()
        _ = harness.machine.penTakeOver()
        harness.scheduler.advance(by: 4)
        #expect(!harness.state.isReturningToCursor)
        #expect(harness.state.navigationBubbleOpacity == 1)
    }

    /// "If `showStreamedCursorBubble`: retry after 0.5 s: if still pointing, repeat while the bubble shows, otherwise
    /// return."
    @Test func streamedBubbleRetry() {
        var companion = CompanionCursorState()
        companion.showStreamedCursorBubble = true
        let harness = Harness(companion: companion)
        harness.detect(global: element, bubbleText: "Hi")
        harness.finishFlight()
        #expect(harness.state.buddyNavigationMode == .pointingAtTarget)
        #expect(harness.state.navigationBubbleText == "")
        #expect(harness.state.navigationBubbleScale == 0.5)
        harness.scheduler.advance(by: 1.5)
        #expect(harness.state.buddyNavigationMode == .pointingAtTarget)
        harness.companion.showStreamedCursorBubble = false
        harness.scheduler.advance(by: 0.49)
        #expect(harness.state.buddyNavigationMode == .pointingAtTarget)
        harness.scheduler.advance(by: 0.02)
        #expect(harness.state.isReturningToCursor)
    }

    /// `isBubbleChasingBody = mode == following ? false : showStreamedCursorBubble`, and the bubble gets its plan.
    @Test func bubbleChasesInFlightWithAStreamedBubble() {
        var companion = CompanionCursorState()
        companion.showStreamedCursorBubble = true
        let harness = Harness(companion: companion)
        harness.detect(global: element)
        #expect(harness.performance.isBubbleChasingBody)
        #expect(harness.performance.bubbleMotion.plan != nil)
    }

    /// Step 4 of the tick: `isBubbleChasingBody = showStreamedCursorBubble`, and following clears it.
    @Test func chasingFlagFollowsTheTick() {
        let harness = Harness()
        harness.detect(global: element)
        #expect(!harness.performance.isBubbleChasingBody)
        harness.companion.showStreamedCursorBubble = true
        #expect(harness.performance.isBubbleChasingBody)
        harness.companion.showStreamedCursorBubble = false
        #expect(!harness.performance.isBubbleChasingBody)
    }

    /// "Mode change side effects: `overlayNavigationModeStartedAt = now`, publish position."
    @Test func modeChangeSideEffects() {
        let harness = Harness()
        harness.scheduler.advance(by: 1)
        #expect(harness.state.overlayNavigationModeStartedAt == nil)
        harness.detect(global: element)
        #expect(harness.state.overlayNavigationModeStartedAt == harness.now)
        #expect(harness.outputs.contains { if case .renderedPositionChanged(.some) = $0 { true } else { false } })
    }

    /// `mode != following` is present even with the pointer elsewhere, and hiding stops applying.
    @Test func presentWhileNavigating() {
        let harness = Harness()
        harness.machine.systemCursorVisibilityChanged(false)
        harness.detect(global: element)
        #expect(harness.machine.visibilityInputs.isPresent)
        #expect(harness.machine.visibilityInputs.triangleOpacity == 1)
    }
}

@Suite("Return, cancel and park")
struct ReturnAndParkTests {
    private func returning(mouseLocal: CGPoint = CGPoint(x: 100, y: 200)) -> Harness {
        let harness = Harness(mouseLocal: mouseLocal)
        harness.detect(global: CGPoint(x: 1000, y: 500), bubbleText: "Hi")
        harness.finishFlight()
        harness.scheduler.advance(by: 0.06 + 3.5 + 1e-9)
        return harness
    }

    /// "Return: `cursorPositionWhenNavigationStarted = local(mouse)`, `mode = navigating`, `isReturning = true`, flight to
    /// `local(mouse) + (35, 25)` with defaults; the target is fixed at start."
    @Test func returnFlight() {
        let harness = returning()
        #expect(harness.state.buddyNavigationMode == .navigatingToTarget)
        #expect(harness.state.isReturningToCursor)
        #expect(harness.state.cursorPositionWhenNavigationStarted == CGPoint(x: 100, y: 200))
        let path = try! #require(harness.performance.activeFlightPath)
        #expect(path.endPosition == CGPoint(x: 135, y: 225))
        #expect(path.startPosition == CGPoint(x: 1008, y: 412))

        harness.movePointer(local: CGPoint(x: 150, y: 250))
        #expect(harness.performance.activeFlightPath?.endPosition == CGPoint(x: 135, y: 225))
    }

    /// "Cancel return: ... if `hypot(local − cursorPositionWhenNavigationStarted) > 100`". Exactly 100 does not cancel.
    @Test func exactlyAHundredDoesNotCancel() {
        let harness = returning()
        harness.movePointer(local: CGPoint(x: 200, y: 200))
        #expect(harness.state.isReturningToCursor)
        #expect(harness.performance.activeFlightPath != nil)
    }

    /// "The frozen pose then springs to the pointer."
    @Test func overAHundredCancels() {
        let harness = returning()
        harness.scheduler.advance(by: 0.3)
        harness.clearOutputs()
        let frozen = harness.performance.bodyMotion.position(at: harness.now)
        harness.movePointer(local: CGPoint(x: 200.5, y: 200))
        #expect(!harness.state.isReturningToCursor)
        #expect(harness.state.buddyNavigationMode == .followingCursor)
        #expect(harness.state.buddyFlightScale == 1)
        #expect(harness.state.navigationBubbleText == "")
        #expect(harness.state.navigationBubbleOpacity == 0)
        #expect(harness.outputs.contains(.returnFinished))
        #expect(harness.performance.activeFlightPath == nil)
        // The forced tick after the mode change sets a spring from the frozen spot to the live pointer.
        #expect(harness.performance.bodyMotion.model == CGPoint(x: 235.5, y: 225))
        #expect(close(harness.performance.bodyMotion.position(at: harness.now), frozen, tolerance: 1e-6))
    }

    /// "Finish return: invalidate timer, stop flight, `mode = following`, tell the pen handoff the position in global space,
    /// `isReturning = false`, `rotation = −35`, `flightScale = 1`, settle (animated), clear the bubble, notify."
    @Test func finishReturn() {
        let harness = returning()
        harness.handoff.calls.removeAll()
        harness.clearOutputs()
        harness.finishFlight()
        #expect(harness.state.buddyNavigationMode == .followingCursor)
        #expect(!harness.state.isReturningToCursor)
        #expect(harness.state.triangleRotationDegrees == -35)
        #expect(harness.state.buddyFlightScale == 1)
        #expect(harness.state.navigationBubbleText == "")
        #expect(harness.state.navigationBubbleOpacity == 0)
        #expect(harness.state.navigationBubbleScale == 1)
        #expect(harness.outputs.contains(.returnFinished))
        #expect(harness.handoff.calls == [.arrivedHome(Harness.frame, CGPoint(x: 135, y: 900 - 225))])
        #expect(harness.layerCommands.contains { if case .settleStandIn = $0 { true } else { false } })
    }

    /// "After landing, the next tick springs to the live pointer."
    @Test func afterLandingItSpringsToTheLivePointer() {
        let harness = returning()
        harness.setMouse(local: CGPoint(x: 150, y: 250))
        harness.finishFlight()
        #expect(harness.state.cursorPosition == CGPoint(x: 135, y: 225))
        #expect(harness.performance.bodyMotion.model == CGPoint(x: 185, y: 275))
        let step = try! #require(harness.performance.bodyMotion.steps.last)
        #expect(step.displacement == CGVector(dx: -50, dy: -50))
    }

    private func parked(mouseLocal: CGPoint = CGPoint(x: 100, y: 200)) -> Harness {
        let harness = Harness(mouseLocal: mouseLocal)
        harness.machine.annotationShapeChanged(
            AnnotationShapeFlight(
                id: UUID(), firstPoint: CGPoint(x: 400, y: 300), lastPoint: CGPoint(x: 500, y: 300),
                usesEaseOutReveal: false))
        harness.finishFlight()
        harness.finishFlight()
        return harness
    }

    /// "Park: invalidate timer, stop flight, `rotation = −35`, `flightScale = 1`, `mode = navigating`, `isReturning = false`,
    /// `annotationParkMouseBaseline = local(mouse)`, `isParkedAtAnnotationMark = true`."
    @Test func parkState() {
        let harness = parked()
        #expect(harness.state.isParkedAtAnnotationMark)
        #expect(harness.state.buddyNavigationMode == .navigatingToTarget)
        #expect(!harness.state.isReturningToCursor)
        #expect(harness.state.annotationParkMouseBaseline == CGPoint(x: 100, y: 200))
        #expect(harness.state.triangleRotationDegrees == -35)
        #expect(harness.state.buddyFlightScale == 1)
    }

    /// "settle (not animated because mode is navigating)".
    @Test func parkSettlesWithoutAnimation() {
        let harness = parked()
        #expect(!harness.performance.isFlightTriangleShown)
        #expect(harness.layerCommands.contains(.restoreHostedTriangle))
        #expect(!harness.layerCommands.contains { if case .settleStandIn = $0 { true } else { false } })
    }

    /// "if `hypot(local − annotationParkMouseBaseline) > 40`, unpark and start the return flight."
    @Test func unparkAtForty() {
        let harness = parked()
        harness.movePointer(local: CGPoint(x: 140, y: 200))
        #expect(harness.state.isParkedAtAnnotationMark)
        #expect(!harness.state.isReturningToCursor)

        harness.movePointer(local: CGPoint(x: 140.5, y: 200))
        #expect(!harness.state.isParkedAtAnnotationMark)
        #expect(harness.state.isReturningToCursor)
        #expect(harness.performance.activeFlightPath?.endPosition == CGPoint(x: 175.5, y: 225))
        #expect(harness.state.cursorPositionWhenNavigationStarted == CGPoint(x: 140.5, y: 200))
    }

    /// "schedule the drawn-visual fade (2.7 s when not holding)".
    @Test func drawnFadeAfterPark() {
        let harness = parked()
        harness.scheduler.advance(by: 2.69)
        #expect(!harness.outputs.contains(.drawnVisualFadeDue))
        harness.scheduler.advance(by: 0.02)
        #expect(harness.outputs.contains(.drawnVisualFadeDue))
    }

    @Test func noDrawnFadeWhileHolding() {
        var companion = CompanionCursorState()
        companion.shouldHoldAnnotationVisuals = true
        let harness = Harness(companion: companion)
        harness.machine.annotationShapeChanged(
            AnnotationShapeFlight(
                id: UUID(), firstPoint: CGPoint(x: 400, y: 300), lastPoint: CGPoint(x: 500, y: 300),
                usesEaseOutReveal: false))
        harness.finishFlight()
        harness.finishFlight()
        #expect(harness.state.isParkedAtAnnotationMark)
        harness.scheduler.advance(by: 5)
        #expect(!harness.outputs.contains(.drawnVisualFadeDue))
    }

    /// While parked or navigating the body stays still however the pointer moves within the limits.
    @Test func pointerDoesNotMoveTheBodyWhenParked() {
        let harness = parked()
        let model = harness.performance.bodyMotion.model
        harness.movePointer(local: CGPoint(x: 120, y: 210))
        #expect(harness.performance.bodyMotion.model == model)
    }
}

@Suite("Timer flight while detached")
struct TimerFlightMachineTests {
    private let element = CGPoint(x: 1000, y: 500)

    private func tick(_ harness: Harness, frames: Int) {
        for _ in 0..<frames { harness.scheduler.advance(by: 1.0 / 60 + 1e-7) }
    }

    private func detached() -> Harness {
        var companion = CompanionCursorState()
        companion.isCursorDetached = true
        return Harness(companion: companion)
    }

    /// While detached, each tick writes the view's values.
    @Test func eachTickWritesThePose() {
        let harness = detached()
        harness.detect(global: element, bubbleText: "x")
        #expect(harness.performance.activeFlightPath == nil)
        #expect(harness.performance.bodyMotion.plan == nil)

        let flight = TimerFlight(from: CGPoint(x: 135, y: 225), to: CGPoint(x: 1008, y: 412))
        tick(harness, frames: 10)
        let pose = flight.pose(atFrame: 10)
        #expect(close(harness.state.cursorPosition, pose.position))
        #expect(close(harness.state.triangleRotationDegrees, pose.rotationDegrees))
        #expect(close(harness.state.buddyFlightScale, pose.scale))
        #expect(harness.performance.bodyMotion.model == harness.state.cursorPosition)
    }

    /// "Above `totalFrames`: stop, `cursorPosition = end`, `flightScale = 1`, completion."
    @Test func timerFlightLands() {
        let harness = detached()
        harness.detect(global: element, bubbleText: "x")
        let flight = TimerFlight(from: CGPoint(x: 135, y: 225), to: CGPoint(x: 1008, y: 412))
        tick(harness, frames: flight.totalFrames)
        #expect(harness.state.buddyNavigationMode == .navigatingToTarget)
        tick(harness, frames: 1)
        #expect(harness.state.cursorPosition == CGPoint(x: 1008, y: 412))
        #expect(harness.state.buddyFlightScale == 1)
        #expect(harness.state.buddyNavigationMode == .pointingAtTarget)
        #expect(harness.state.triangleRotationDegrees == -35)
    }

    @Test func detachedUsesTheTimer() {
        let harness = detached()
        harness.detect(global: element)
        #expect(harness.performance.activeFlightPath == nil)
        tick(harness, frames: 1)
        #expect(harness.state.cursorPosition != CGPoint(x: 135, y: 225))
    }

    /// "Each new owner invalidates `navigationAnimationTimer`".
    @Test func aNewOwnerStopsTheTimer() {
        let harness = detached()
        harness.detect(global: element)
        tick(harness, frames: 5)
        harness.machine.resetAnnotationVisuals()
        let position = harness.state.cursorPosition
        tick(harness, frames: 5)
        #expect(harness.state.cursorPosition == position)
    }
}

@Suite("Annotation shape")
struct AnnotationShapeTests {
    private func shape(id: UUID = UUID(), easeOut: Bool = false) -> AnnotationShapeFlight {
        AnnotationShapeFlight(
            id: id, firstPoint: CGPoint(x: 400, y: 300), lastPoint: CGPoint(x: 700, y: 500), usesEaseOutReveal: easeOut)
    }

    /// "`isTracing = true`, unparked, timer cleared, stop flight, `mode = navigating`, bubble cleared."
    @Test func beginning() {
        let harness = Harness()
        harness.machine.annotationShapeChanged(shape())
        #expect(harness.state.isTracingAnnotationShape)
        #expect(!harness.state.isParkedAtAnnotationMark)
        #expect(harness.state.buddyNavigationMode == .navigatingToTarget)
        #expect(harness.performance.activeFlightPath?.endPosition == CGPoint(x: 408, y: 312))
        #expect(harness.state.annotationShapeOpacity == 0)
        #expect(harness.state.annotationShapeDrawProgress == 0.001)
    }

    /// "fly to the first point, then the draw leg runs a second flight to the end while revealing with `spring(0.42, 0.9)`
    /// or `easeOut(0.48)`."
    @Test func drawLeg() {
        let harness = Harness()
        harness.machine.annotationShapeChanged(shape())
        harness.finishFlight()
        #expect(harness.state.annotationShapeOpacity == 1)
        #expect(harness.state.annotationShapeDrawProgress == 1)
        #expect(harness.outputs.contains(
            .animate(
                .annotationShapeDrawProgress,
                CursorValueAnimation(
                    target: 1, duration: 0.42, curve: .spring(CursorSpring(response: 0.42, dampingFraction: 0.9))))))
        #expect(harness.performance.activeFlightPath?.endPosition == CGPoint(x: 708, y: 512))
        #expect(harness.state.isTracingAnnotationShape)

        harness.finishFlight()
        #expect(!harness.state.isTracingAnnotationShape)
        #expect(harness.state.isParkedAtAnnotationMark)
    }

    @Test func easeOutReveal() {
        let harness = Harness()
        harness.machine.annotationShapeChanged(shape(easeOut: true))
        harness.finishFlight()
        #expect(harness.outputs.contains(
            .animate(.annotationShapeDrawProgress, CursorValueAnimation(target: 1, duration: 0.48, curve: .easeOut))))
    }

    /// "With reduce motion: show the final state and park at once."
    @Test func reduceMotion() {
        let harness = Harness(reduceMotion: true)
        harness.machine.annotationShapeChanged(shape())
        #expect(harness.state.annotationShapeOpacity == 1)
        #expect(harness.state.annotationShapeDrawProgress == 1)
        #expect(!harness.state.isTracingAnnotationShape)
        #expect(harness.state.isParkedAtAnnotationMark)
        #expect(harness.performance.activeFlightPath == nil)
    }

    /// A shape cleared during the first leg stops the sequence at landing.
    @Test func clearedShapeEndsTheSequence() {
        let harness = Harness()
        harness.machine.annotationShapeChanged(shape())
        harness.machine.annotationShapeChanged(nil)
        #expect(!harness.state.isTracingAnnotationShape)
        #expect(harness.state.annotationShapeDrawProgress == 0.001)
        harness.finishFlight()
        #expect(harness.performance.activeFlightPath == nil)
        #expect(harness.state.annotationShapeOpacity == 0)
    }

    @Test func aDifferentShapeSupersedes() {
        let harness = Harness()
        harness.machine.annotationShapeChanged(shape())
        let second = AnnotationShapeFlight(
            id: UUID(), firstPoint: CGPoint(x: 900, y: 300), lastPoint: CGPoint(x: 950, y: 300),
            usesEaseOutReveal: false)
        harness.machine.annotationShapeChanged(second)
        #expect(harness.performance.activeFlightPath?.endPosition == CGPoint(x: 908, y: 312))
        harness.finishFlight()
        #expect(harness.performance.activeFlightPath?.endPosition == CGPoint(x: 958, y: 312))
    }

    @Test func welcomeBlocks() {
        let harness = Harness()
        harness.machine.setWelcome(show: true, text: "hi")
        harness.machine.annotationShapeChanged(shape())
        #expect(!harness.state.isTracingAnnotationShape)
        #expect(harness.state.buddyNavigationMode == .followingCursor)
    }
}

@Suite("Annotation highlight")
struct AnnotationHighlightTests {
    private let rect = CGRect(x: 200, y: 100, width: 300, height: 200)

    private func highlight() -> AnnotationHighlightFlight { AnnotationHighlightFlight(id: UUID(), localRect: rect) }

    /// "fly to the region's top-left `+ (8, 12)` with clamps".
    @Test func firstLeg() {
        let harness = Harness()
        harness.machine.annotationHighlightChanged(highlight())
        #expect(harness.state.isSelectingAnnotationRegion)
        #expect(harness.state.annotationHighlightOpacity == 0)
        #expect(harness.state.annotationHighlightScale == 1)
        #expect(harness.state.annotationHighlightSelectionProgress == 0.001)
        #expect(harness.performance.activeFlightPath?.endPosition == CGPoint(x: 208, y: 112))
    }

    /// "a second leg runs to the bottom-right `+ (8, 12)`, `spring(0.48, 0.68)`".
    @Test func secondLeg() {
        let harness = Harness()
        harness.machine.annotationHighlightChanged(highlight())
        harness.finishFlight()
        #expect(harness.state.annotationHighlightOpacity == 1)
        #expect(harness.state.annotationHighlightScale == 1)
        #expect(harness.state.annotationHighlightSelectionProgress == 1)
        #expect(harness.outputs.contains(
            .animate(
                .annotationHighlightSelectionProgress,
                CursorValueAnimation(
                    target: 1, duration: 0.48, curve: .spring(CursorSpring(response: 0.48, dampingFraction: 0.68))))))
        #expect(harness.performance.activeFlightPath?.endPosition == CGPoint(x: 508, y: 312))
    }

    @Test func endsParkedWithAutoDismiss() {
        let harness = Harness()
        harness.machine.annotationHighlightChanged(highlight())
        harness.finishFlight()
        harness.finishFlight()
        #expect(!harness.state.isSelectingAnnotationRegion)
        #expect(harness.state.isParkedAtAnnotationMark)
        let generation = harness.state.annotationHighlightDismissGeneration
        harness.scheduler.advance(by: 1.99)
        #expect(!harness.outputs.contains(.highlightAutoDismissDue(generation: generation)))
        harness.scheduler.advance(by: 0.02)
        #expect(harness.outputs.contains(.highlightAutoDismissDue(generation: generation)))
    }

    /// "Reduce motion: final state, park, 2.0 s auto dismiss timer."
    @Test func reduceMotion() {
        let harness = Harness(reduceMotion: true)
        harness.machine.annotationHighlightChanged(highlight())
        #expect(harness.state.annotationHighlightOpacity == 1)
        #expect(harness.state.annotationHighlightSelectionProgress == 1)
        #expect(!harness.state.isSelectingAnnotationRegion)
        #expect(harness.state.isParkedAtAnnotationMark)
        harness.scheduler.advance(by: 2)
        #expect(harness.outputs.contains(
            .highlightAutoDismissDue(generation: harness.state.annotationHighlightDismissGeneration)))
    }

    /// Clearing returns the visuals to their defaults and cancels the dismiss.
    @Test func clearing() {
        let harness = Harness(reduceMotion: true)
        harness.machine.annotationHighlightChanged(highlight())
        let generation = harness.state.annotationHighlightDismissGeneration
        harness.machine.annotationHighlightChanged(nil)
        #expect(harness.state.annotationHighlightOpacity == 0)
        #expect(harness.state.annotationHighlightScale == 0.98)
        #expect(harness.state.annotationHighlightSelectionProgress == 0.001)
        #expect(!harness.state.isSelectingAnnotationRegion)
        harness.scheduler.advance(by: 3)
        #expect(!harness.outputs.contains(.highlightAutoDismissDue(generation: generation)))
    }

    @Test func clearedDuringTheFirstLegStops() {
        let harness = Harness()
        harness.machine.annotationHighlightChanged(highlight())
        harness.machine.annotationHighlightChanged(nil)
        harness.finishFlight()
        #expect(harness.performance.activeFlightPath == nil)
        #expect(harness.state.annotationHighlightOpacity == 0)
    }
}

@Suite("Guided target")
struct GuidedTargetTests {
    private let global = CGPoint(x: 1000, y: 500)  // local (1000, 400); park (1008, 412)

    private func target(id: UUID = UUID()) -> GuidedTargetFlight { GuidedTargetFlight(id: id, globalPoint: global) }

    /// "fly to `parkPosition(target)` with minimum duration 0.48".
    @Test func minimumDuration() {
        let harness = Harness(mouseLocal: CGPoint(x: 990, y: 400))
        harness.machine.guidedTargetChanged(target())
        let path = try! #require(harness.performance.activeFlightPath)
        #expect(path.endPosition == CGPoint(x: 1008, y: 412))
        #expect(path.totalFrames == 28)
        #expect(harness.state.buddyNavigationMode == .navigatingToTarget)
        #expect(!harness.state.isReturningToCursor)
    }

    /// Reveal `spring(0.42, 0.78)` to 1 from 0.001, opacity 1. "pulse starts 0.16 s later", then it parks.
    @Test func revealThenPulseThenPark() {
        let harness = Harness()
        harness.machine.guidedTargetChanged(target())
        harness.finishFlight()
        #expect(harness.state.guidedTargetOpacity == 1)
        #expect(harness.state.guidedTargetRevealProgress == 1)
        #expect(harness.outputs.contains(
            .animate(
                .guidedTargetRevealProgress,
                CursorValueAnimation(
                    target: 1, from: 0.001, duration: 0.42,
                    curve: .spring(CursorSpring(response: 0.42, dampingFraction: 0.78))))))
        #expect(!harness.state.isGuidedTargetPulseRunning)
        harness.scheduler.advance(by: 0.15)
        #expect(!harness.state.isGuidedTargetPulseRunning)
        harness.scheduler.advance(by: 0.02)
        #expect(harness.state.isGuidedTargetPulseRunning)
        #expect(harness.state.isParkedAtAnnotationMark)
    }

    /// "Reduce motion: set the position, go straight to the reveal."
    @Test func reduceMotion() {
        let harness = Harness(reduceMotion: true)
        harness.machine.guidedTargetChanged(target())
        #expect(harness.state.cursorPosition == CGPoint(x: 1008, y: 412))
        #expect(harness.performance.activeFlightPath == nil)
        #expect(harness.state.guidedTargetOpacity == 1)
    }

    /// Cleared while flying: it parks instead of revealing.
    @Test func clearedInFlightParks() {
        let harness = Harness()
        harness.machine.guidedTargetChanged(target())
        harness.machine.guidedTargetChanged(nil)
        harness.finishFlight()
        #expect(harness.state.guidedTargetOpacity == 0)
        #expect(harness.state.isParkedAtAnnotationMark)
    }

    /// Replaced while flying: the new flight owns it, and neither reveal nor park comes from the old one.
    @Test func replacedInFlightDoesNotPark() {
        let harness = Harness()
        harness.machine.guidedTargetChanged(target())
        let path = try! #require(harness.performance.activeFlightPath)
        harness.machine.guidedTargetChanged(
            GuidedTargetFlight(id: UUID(), globalPoint: CGPoint(x: 1200, y: 500)))
        #expect(harness.performance.activeFlightPath != path)
        #expect(harness.performance.activeFlightPath?.endPosition == CGPoint(x: 1208, y: 412))
        #expect(!harness.state.isParkedAtAnnotationMark)
    }

    private func tracing() -> Harness {
        let harness = Harness()
        harness.machine.annotationShapeChanged(
            AnnotationShapeFlight(
                id: UUID(), firstPoint: CGPoint(x: 200, y: 240), lastPoint: CGPoint(x: 210, y: 240),
                usesEaseOutReveal: false))
        return harness
    }

    /// "if tracing or selecting, retry after 0.08 s up to 8 times". The eighth retry, at 0.64 s, still flies.
    @Test func eighthRetryFlies() {
        let harness = tracing()
        harness.machine.guidedTargetChanged(target())
        #expect(harness.performance.activeFlightPath?.endPosition != CGPoint(x: 1008, y: 412))
        harness.scheduler.advance(by: 0.6)
        harness.machine.annotationShapeChanged(nil)
        harness.scheduler.advance(by: 0.05)
        #expect(harness.performance.activeFlightPath?.endPosition == CGPoint(x: 1008, y: 412))
    }

    /// After the eighth retry there are no more: tracing ending later never flies to the target.
    @Test func retriesRunOut() {
        let harness = tracing()
        harness.machine.guidedTargetChanged(target())
        harness.scheduler.advance(by: 0.7)
        harness.machine.annotationShapeChanged(nil)
        harness.scheduler.advance(by: 2)
        #expect(harness.performance.activeFlightPath?.endPosition != CGPoint(x: 1008, y: 412))
        #expect(harness.state.guidedTargetOpacity == 0)
    }

    @Test func aChangedTargetStopsTheRetries() {
        let harness = tracing()
        harness.machine.guidedTargetChanged(target())
        harness.scheduler.advance(by: 0.08)
        harness.machine.guidedTargetChanged(nil)
        harness.machine.annotationShapeChanged(nil)
        harness.scheduler.advance(by: 1)
        #expect(harness.performance.activeFlightPath?.endPosition != CGPoint(x: 1008, y: 412))
    }

    @Test func constants() {
        #expect(CursorConstants.guidedRetryInterval == 0.08)
        #expect(CursorConstants.guidedRetryAttempts == 8)
        #expect(CursorConstants.guidedFlightMinimumDuration == 0.48)
    }
}

@Suite("Reset token")
struct ResetTokenTests {
    @Test func navigatingReturnsToFollowing() {
        let harness = Harness()
        harness.machine.annotationShapeChanged(
            AnnotationShapeFlight(
                id: UUID(), firstPoint: CGPoint(x: 400, y: 300), lastPoint: CGPoint(x: 500, y: 300),
                usesEaseOutReveal: false))
        harness.scheduler.advance(by: 0.2)
        harness.machine.resetAnnotationVisuals()
        #expect(harness.state.buddyNavigationMode == .followingCursor)
        #expect(!harness.state.isTracingAnnotationShape)
        #expect(!harness.state.isParkedAtAnnotationMark)
        #expect(harness.state.triangleRotationDegrees == -35)
        #expect(harness.state.buddyFlightScale == 1)
        #expect(harness.state.annotationShapeOpacity == 0)
        #expect(harness.state.annotationShapeDrawProgress == 0.001)
        #expect(harness.state.annotationHighlightScale == 0.98)
        #expect(harness.state.annotationHighlightSelectionProgress == 0.001)
        #expect(harness.state.guidedTargetRevealProgress == 0.001)
        #expect(harness.state.guidedTargetOpacity == 0)
        #expect(!harness.state.isGuidedTargetPulseRunning)
        #expect(harness.performance.activeFlightPath == nil)
    }

    @Test func pointingKeepsItsMode() {
        let harness = Harness()
        harness.detect(global: CGPoint(x: 1000, y: 500), bubbleText: "x")
        harness.finishFlight()
        harness.machine.resetAnnotationVisuals()
        #expect(harness.state.buddyNavigationMode == .pointingAtTarget)
    }

    @Test func cancelsPendingFades() {
        let harness = Harness(reduceMotion: true)
        harness.machine.annotationHighlightChanged(AnnotationHighlightFlight(id: UUID(), localRect: .zero))
        let generation = harness.state.annotationHighlightDismissGeneration
        harness.machine.resetAnnotationVisuals()
        harness.scheduler.advance(by: 5)
        #expect(!harness.outputs.contains(.drawnVisualFadeDue))
        #expect(!harness.outputs.contains(.highlightAutoDismissDue(generation: generation)))
    }
}

@Suite("Undock flight")
struct UndockMachineTests {
    private let forcedStart = CGPoint(x: 800, y: 880)  // global; local (800, 20)

    private func undocking(mouseLocal: CGPoint = CGPoint(x: 100, y: 200)) -> Harness {
        let harness = Harness(mouseLocal: mouseLocal)
        var next = harness.companion
        next.isHelpiiCursorFlying = true
        next.helpiiCursorUndockForcedStart = forcedStart
        next.helpiiCursorUndockFlightTargetScreenPosition = harness.mouseGlobal
        harness.companion = next
        return harness
    }

    private func tick(_ harness: Harness, frames: Int) {
        for _ in 0..<frames { harness.scheduler.advance(by: 1.0 / 60 + 1e-7) }
    }

    /// "`mode = navigating`, `isReturning = false`, ..., `cursorPosition = start`, `flightScale = dockedBadgeRelativeScale`."
    @Test func start() {
        let harness = undocking()
        #expect(harness.state.buddyNavigationMode == .navigatingToTarget)
        #expect(!harness.state.isReturningToCursor)
        #expect(!harness.state.isHelpiiDockFlightActive)
        #expect(harness.state.cursorPosition == CGPoint(x: 800, y: 20))
        #expect(harness.state.buddyFlightScale == 0.6875)
        #expect(harness.performance.bodyMotion.model == CGPoint(x: 800, y: 20))
    }

    /// With no forced start it begins from the current position.
    @Test func noForcedStartUsesTheCurrentPosition() {
        let harness = Harness()
        var next = harness.companion
        next.isHelpiiCursorFlying = true
        next.helpiiCursorUndockFlightTargetScreenPosition = harness.mouseGlobal
        harness.companion = next
        #expect(harness.state.cursorPosition == CGPoint(x: 135, y: 225))
    }

    /// "on this screen only".
    @Test func otherDisplaysIgnoreIt() {
        let harness = Harness(mouseLocal: CGPoint(x: 2000, y: 200))
        var next = harness.companion
        next.isHelpiiCursorFlying = true
        next.helpiiCursorUndockForcedStart = forcedStart
        next.helpiiCursorUndockFlightTargetScreenPosition = harness.mouseGlobal
        harness.companion = next
        #expect(harness.state.buddyNavigationMode == .followingCursor)
    }

    /// "Each tick: `t = frame/84`, `e = t²(3−2t)`, `control = (start.x − 70, (start.y + target.y)/2 − 130)`, quadratic Bézier
    /// on `e`, rotation from tangent, `flightScale = 0.6875 + 0.3125·e`."
    @Test func midFlight() {
        let harness = undocking()
        tick(harness, frames: 42)
        let pose = UndockFlight(start: CGPoint(x: 800, y: 20)).pose(atFrame: 42, target: CGPoint(x: 135, y: 225))
        #expect(close(harness.state.cursorPosition, pose.position))
        #expect(close(harness.state.triangleRotationDegrees, pose.rotationDegrees))
        #expect(close(harness.state.buddyFlightScale, 0.84375))
    }

    /// "Live target each tick: `local(mouse) + (35, 25)`, so it homes on a moving pointer."
    @Test func homesOnAMovingPointer() {
        let harness = undocking()
        tick(harness, frames: 40)
        harness.setMouse(local: CGPoint(x: 500, y: 600))
        tick(harness, frames: 2)
        let pose = UndockFlight(start: CGPoint(x: 800, y: 20)).pose(atFrame: 42, target: CGPoint(x: 535, y: 625))
        #expect(close(harness.state.cursorPosition, pose.position))
    }

    /// The pointer tick leaves the flight alone: `mode != following`.
    @Test func pointerTicksDoNotInterfere() {
        let harness = undocking()
        tick(harness, frames: 10)
        let model = harness.performance.bodyMotion.model
        harness.machine.pointerTick(global: harness.mouseGlobal, isMoved: true)
        #expect(harness.performance.bodyMotion.model == model)
    }

    /// "Past 84: stop, `cursorPosition = target`, `flightScale = 1`. ... `isHelpiiDockSettleActive = true`. After 0.22 s: settle
    /// false, `mode = following`, completion."
    @Test func landing() {
        let harness = undocking()
        tick(harness, frames: 84)
        #expect(!harness.state.isHelpiiDockSettleActive)
        #expect(close(harness.state.buddyFlightScale, 1))
        #expect(close(harness.state.cursorPosition, CGPoint(x: 135, y: 225)))
        let rotation = harness.state.triangleRotationDegrees
        tick(harness, frames: 1)
        #expect(harness.state.cursorPosition == CGPoint(x: 135, y: 225))
        #expect(harness.state.buddyFlightScale == 1)
        #expect(harness.state.isHelpiiDockSettleActive)
        #expect(harness.state.buddyNavigationMode == .navigatingToTarget)
        #expect(close(harness.state.triangleRotationDegrees, UndockFlight.settledRotation(from: rotation)))
        let settled = harness.state.triangleRotationDegrees
        #expect(abs((settled + 35).truncatingRemainder(dividingBy: 120)) < 1e-9)
        #expect(!harness.outputs.contains(.undockFlightFinished))

        harness.scheduler.advance(by: 0.22)
        #expect(!harness.state.isHelpiiDockSettleActive)
        #expect(harness.state.buddyNavigationMode == .followingCursor)
        #expect(harness.outputs.contains(.undockFlightFinished))
    }

    @Test func constants() {
        #expect(CursorConstants.undockFrames == 84)
        #expect(CursorConstants.undockSettleDuration == 0.22)
        #expect(CursorConstants.flightFrameInterval == 1.0 / 60)
    }
}

@Suite("Detached in the machine")
struct DetachedMachineTests {
    /// "`detachedCursorFloatOffset = 4` or 0; `isTriangleFloatPaused = voice != idle`; `setFloating(detached)`; then show look or
    /// exit look."
    @Test func entering() {
        let harness = Harness()
        harness.companion.isCursorDetached = true
        #expect(harness.state.detachedCursorFloatOffset == 4)
        #expect(harness.performance.isFloating)
        #expect(!harness.performance.isTriangleFloatPaused)
        #expect(harness.performance.isDetachedLookShown)
        let plan = harness.layerCommands.compactMap { command -> DetachedLookPlan? in
            if case .applyDetachedLook(let plan) = command { plan } else { nil }
        }.first
        #expect(plan?.enterAnimations.count == 4)
    }

    @Test func leaving() {
        let harness = Harness()
        harness.companion.isCursorDetached = true
        harness.clearOutputs()
        harness.companion.isCursorDetached = false
        #expect(harness.state.detachedCursorFloatOffset == 0)
        #expect(!harness.performance.isFloating)
        #expect(!harness.performance.isDetachedLookShown)
        #expect(harness.layerCommands.contains(.exitDetachedLook(DetachedExitPlan())))
    }

    /// "Voice change also updates the pause."
    @Test func voicePausesTheTriangleFloat() {
        let harness = Harness()
        harness.companion.isCursorDetached = true
        harness.clearOutputs()
        harness.companion.voiceState = .listening
        #expect(harness.performance.isTriangleFloatPaused)
        #expect(harness.layerCommands.contains(.stopFloat(.triangleHosting)))
        #expect(harness.layerCommands.contains(.stopFloat(.flightTriangle)))
        #expect(!harness.layerCommands.contains(.stopFloat(.contentHosting)))
    }

    @Test func hoverReachesTheLook() {
        let harness = Harness()
        harness.companion.isCursorDetached = true
        harness.clearOutputs()
        harness.companion.isDetachedCursorHovered = true
        #expect(harness.layerCommands.contains(.animateDetachedHover(DetachedHoverAnimation(isHovered: true))))
    }

    /// "Detached hover: +6 ... and `triangleRotation + 6` for flights".
    @Test func hoverAddsToTheSettleTarget() {
        let harness = Harness()
        harness.companion.isCursorDetached = true
        harness.companion.isDetachedCursorHovered = true
        harness.clearOutputs()
        harness.machine.settleRotation()
        // mode following: animated, and the target carries the hover's extra six degrees.
        let settle = harness.layerCommands.compactMap { command -> StandInSettleAnimation? in
            if case .settleStandIn(let settle) = command { settle } else { nil }
        }.first
        #expect(settle?.modelRotationDegrees == -29)
    }

    /// "on change to `following` while detached, reapply the detached look" when the stand-in is not showing.
    @Test func returningToFollowingReappliesTheLook() {
        let harness = Harness()
        harness.companion.isCursorDetached = true
        // Parked means navigating; settling without animation hides the stand-in.
        harness.machine.penHandBack(harness.mouseGlobal)
        harness.scheduler.advance(by: 0.1)
        #expect(!harness.performance.isFlightTriangleShown)
        harness.clearOutputs()
        harness.movePointer(local: CGPoint(x: 400, y: 400))
        // Timer flight back to the pointer, then the mode change.
        for _ in 0..<80 { harness.scheduler.advance(by: 1.0 / 60 + 1e-7) }
        #expect(harness.state.buddyNavigationMode == .followingCursor)
        #expect(harness.layerCommands.contains { if case .applyDetachedLook = $0 { true } else { false } })
    }
}
