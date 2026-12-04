import CoreGraphics
import Foundation

/// Flights to things on screen: detected elements, drawn annotations, highlights and guided targets.
extension CursorOverlayMachine {
    private var size: CGSize { display.size }

    private var pointerLocal: CGPoint { display.local(fromGlobal: environment.mouseLocation()) }

    // MARK: Detected element

    func detectedElementChanged(to location: CGPoint?) {
        guard let location, let frame = companion.detectedElementDisplayFrame, display.matches(displayFrame: frame)
        else { return }
        flyToDetectedElement(location)
    }

    private func flyToDetectedElement(_ location: CGPoint) {
        guard !state.isWelcomeBlocking else { return }
        reclaimGuard()
        let target = CursorPlacement.parkPosition(display.local(fromGlobal: location), in: size)
        state.cursorPositionWhenNavigationStarted = pointerLocal
        state.buddyNavigationMode = .navigatingToTarget
        state.isReturningToCursor = false
        flyTo(target) { [weak self] in
            guard let self, self.state.buddyNavigationMode == .navigatingToTarget else { return }
            self.arriveAtTarget()
        }
    }

    private func arriveAtTarget() {
        state.buddyNavigationMode = .pointingAtTarget
        state.triangleRotationDegrees = CursorConstants.restingRotationDegrees
        settleRotation()
        state.navigationBubbleText = ""
        state.navigationBubbleOpacity = 1
        state.navigationBubbleSize = .zero
        state.navigationBubbleScale = 0.5
        if companion.showStreamedCursorBubble {
            retryAfterStreamedBubble()
            return
        }
        let text = companion.detectedElementBubbleText ?? randomPointerPhrase()
        let hold = companion.shouldHoldAnnotationVisuals && companion.activeAnnotationDisplayFrame != nil
        typeBubble(text, characterIndex: 0) { [weak self] in
            self?.holdPointing(annotationHold: hold)
        }
    }

    private func randomPointerPhrase() -> String {
        let phrases = CursorOverlayDefaults.navigationPointerPhrases
        guard !phrases.isEmpty else { return CursorOverlayDefaults.fallbackPointerPhrase }
        return phrases[environment.random.nextIndex(below: phrases.count)]
    }

    private func retryAfterStreamedBubble() {
        scheduler.after(CursorConstants.streamedBubbleRetry) { [weak self] in
            guard let self else { return }
            self.perform {
                guard self.state.buddyNavigationMode == .pointingAtTarget else { return }
                if self.companion.showStreamedCursorBubble {
                    self.retryAfterStreamedBubble()
                } else {
                    self.flyToPointer()
                }
            }
        }
    }

    /// One character at a time, each after a uniform 0.03…0.06 s.
    private func typeBubble(_ text: String, characterIndex: Int, completion: @escaping () -> Void) {
        guard state.buddyNavigationMode == .pointingAtTarget else { return }
        guard characterIndex < text.count else {
            completion()
            return
        }
        let character = text[text.index(text.startIndex, offsetBy: characterIndex)]
        state.navigationBubbleText.append(character)
        if characterIndex == 0 { state.navigationBubbleScale = 1 }
        let delay = environment.random.nextUniform(in: CursorConstants.typewriterDelayRange)
        scheduler.after(delay) { [weak self] in
            guard let self else { return }
            self.perform { self.typeBubble(text, characterIndex: characterIndex + 1, completion: completion) }
        }
    }

    /// These delays are never cancelled; each step only checks it is still pointing.
    private func holdPointing(annotationHold: Bool) {
        let first = annotationHold ? CursorConstants.annotationHold : CursorConstants.pointingHold
        let second = annotationHold ? CursorConstants.annotationFadeBeforePark : CursorConstants.pointingFadeBeforeReturn
        scheduler.after(first) { [weak self] in
            guard let self else { return }
            self.perform {
                guard self.state.buddyNavigationMode == .pointingAtTarget else { return }
                self.state.navigationBubbleOpacity = 0
                self.scheduler.after(second) { [weak self] in
                    guard let self else { return }
                    self.perform {
                        guard self.state.buddyNavigationMode == .pointingAtTarget else { return }
                        if annotationHold {
                            self.state.navigationBubbleText = ""
                            self.state.navigationBubbleScale = 1
                            self.park()
                        } else {
                            self.flyToPointer()
                        }
                    }
                }
            }
        }
    }

    // MARK: Annotation shape

    /// The shape for this display changed.
    public func annotationShapeChanged(_ shape: AnnotationShapeFlight?) {
        perform {
            cancelDrawnVisualFade()
            currentAnnotationShape = shape
            state.annotationShapeOpacity = 0
            state.annotationShapeDrawProgress = CursorOverlayDefaults.revealProgress
            state.isTracingAnnotationShape = false
            if let shape { beginAnnotationShape(shape) }
        }
    }

    private func beginAnnotationShape(_ shape: AnnotationShapeFlight) {
        guard !state.isTracingAnnotationShape, !state.isWelcomeBlocking else { return }
        reclaimGuard()
        state.isTracingAnnotationShape = true
        state.isParkedAtAnnotationMark = false
        invalidateNavigationTimer()
        performance.stopFlight()
        state.buddyNavigationMode = .navigatingToTarget
        state.isReturningToCursor = false
        clearNavigationBubble()
        if environment.reduceMotion() {
            state.annotationShapeOpacity = 1
            state.annotationShapeDrawProgress = 1
            state.isTracingAnnotationShape = false
            park()
            return
        }
        flyTo(CursorPlacement.parkPosition(shape.firstPoint, in: size)) { [weak self] in
            self?.beginAnnotationDrawLeg(shape)
        }
    }

    /// Reveals the shape while flying to its end.
    private func beginAnnotationDrawLeg(_ shape: AnnotationShapeFlight) {
        guard state.isTracingAnnotationShape, currentAnnotationShape?.id == shape.id else { return }
        state.annotationShapeOpacity = 1
        state.annotationShapeDrawProgress = 1
        let reveal =
            shape.usesEaseOutReveal
            ? CursorValueAnimation(target: 1, duration: 0.48, curve: .easeOut)
            : CursorValueAnimation(
                target: 1, duration: 0.42, curve: .spring(CursorSpring(response: 0.42, dampingFraction: 0.9)))
        send(.animate(.annotationShapeDrawProgress, reveal))
        flyTo(CursorPlacement.parkPosition(shape.lastPoint, in: size)) { [weak self] in
            guard let self, self.state.isTracingAnnotationShape, self.currentAnnotationShape?.id == shape.id else {
                return
            }
            self.state.isTracingAnnotationShape = false
            self.park()
        }
    }

    // MARK: Annotation highlight

    /// The highlighted region for this display changed.
    public func annotationHighlightChanged(_ highlight: AnnotationHighlightFlight?) {
        perform {
            cancelDrawnVisualFade()
            cancelHighlightAutoDismiss()
            currentAnnotationHighlight = highlight
            state.annotationHighlightDismissGeneration += 1
            state.annotationHighlightOpacity = 0
            state.annotationHighlightSelectionProgress = CursorOverlayDefaults.revealProgress
            guard let highlight else {
                state.annotationHighlightScale = CursorOverlayDefaults.highlightScale
                state.isSelectingAnnotationRegion = false
                return
            }
            state.annotationHighlightScale = 1
            beginAnnotationHighlight(highlight)
        }
    }

    private func beginAnnotationHighlight(_ highlight: AnnotationHighlightFlight) {
        guard !state.isSelectingAnnotationRegion, !state.isWelcomeBlocking else { return }
        reclaimGuard()
        state.isSelectingAnnotationRegion = true
        state.isParkedAtAnnotationMark = false
        invalidateNavigationTimer()
        performance.stopFlight()
        state.buddyNavigationMode = .navigatingToTarget
        state.isReturningToCursor = false
        clearNavigationBubble()
        if environment.reduceMotion() {
            state.annotationHighlightOpacity = 1
            state.annotationHighlightScale = 1
            state.annotationHighlightSelectionProgress = 1
            state.isSelectingAnnotationRegion = false
            park()
            scheduleHighlightAutoDismiss()
            return
        }
        let rect = highlight.localRect
        let start = CursorPlacement.parkPosition(CGPoint(x: rect.minX, y: rect.minY), in: size)
        let end = CursorPlacement.parkPosition(CGPoint(x: rect.maxX, y: rect.maxY), in: size)
        flyTo(start) { [weak self] in
            self?.beginAnnotationSelectionLeg(end: end)
        }
    }

    private func beginAnnotationSelectionLeg(end: CGPoint) {
        guard state.isSelectingAnnotationRegion, currentAnnotationHighlight != nil else { return }
        state.annotationHighlightOpacity = 1
        state.annotationHighlightScale = 1
        state.annotationHighlightSelectionProgress = 1
        send(
            .animate(
                .annotationHighlightSelectionProgress,
                CursorValueAnimation(
                    target: 1, duration: 0.48, curve: .spring(CursorSpring(response: 0.48, dampingFraction: 0.68)))))
        flyTo(end) { [weak self] in
            guard let self, self.state.isSelectingAnnotationRegion, self.currentAnnotationHighlight != nil else {
                return
            }
            self.state.isSelectingAnnotationRegion = false
            self.park()
            self.scheduleHighlightAutoDismiss()
        }
    }

    // MARK: Guided target

    public func guidedTargetChanged(_ target: GuidedTargetFlight?) {
        perform {
            currentGuidedTarget = target
            if let target { flyToGuidedTarget(target, attempt: 0) }
        }
    }

    /// Retries every 0.08 s, up to eight times, while a shape or highlight is being drawn.
    private func flyToGuidedTarget(_ target: GuidedTargetFlight, attempt: Int) {
        reclaimGuard()
        if state.isTracingAnnotationShape || state.isSelectingAnnotationRegion {
            guard attempt < CursorConstants.guidedRetryAttempts else { return }
            scheduler.after(CursorConstants.guidedRetryInterval) { [weak self] in
                guard let self else { return }
                self.perform {
                    guard self.currentGuidedTarget?.id == target.id else { return }
                    self.flyToGuidedTarget(target, attempt: attempt + 1)
                }
            }
            return
        }
        guard !state.isWelcomeBlocking else { return }
        state.isParkedAtAnnotationMark = false
        invalidateNavigationTimer()
        performance.stopFlight()
        state.buddyNavigationMode = .navigatingToTarget
        state.isReturningToCursor = false
        clearNavigationBubble()
        let position = CursorPlacement.parkPosition(display.local(fromGlobal: target.globalPoint), in: size)
        if environment.reduceMotion() {
            setCursorPosition(position)
            revealGuidedTarget(target)
            return
        }
        flyTo(position, minimumDuration: CursorConstants.guidedFlightMinimumDuration) { [weak self] in
            guard let self else { return }
            if self.currentGuidedTarget?.id == target.id {
                self.revealGuidedTarget(target)
            } else {
                self.parkIfNothingGuided()
            }
        }
    }

    private func revealGuidedTarget(_ target: GuidedTargetFlight) {
        guard currentGuidedTarget?.id == target.id else {
            parkIfNothingGuided()
            return
        }
        state.guidedTargetOpacity = 1
        state.guidedTargetRevealProgress = 1
        send(
            .animate(
                .guidedTargetRevealProgress,
                CursorValueAnimation(
                    target: 1, from: Double(CursorOverlayDefaults.revealProgress), duration: 0.42,
                    curve: .spring(CursorSpring(response: 0.42, dampingFraction: 0.78)))))
        scheduler.after(CursorConstants.guidedPulseDelay) { [weak self] in
            guard let self else { return }
            self.perform {
                guard self.currentGuidedTarget?.id == target.id else {
                    self.parkIfNothingGuided()
                    return
                }
                self.state.isGuidedTargetPulseRunning = true
                self.park()
            }
        }
    }

    private func parkIfNothingGuided() {
        guard currentGuidedTarget == nil, state.buddyNavigationMode == .navigatingToTarget,
            !state.isParkedAtAnnotationMark, !state.isReturningToCursor, !state.isTracingAnnotationShape,
            !state.isSelectingAnnotationRegion
        else { return }
        park()
    }

    // MARK: Reset

    /// `annotationVisualResetToken` changed.
    public func resetAnnotationVisuals() {
        perform {
            cancelDrawnVisualFade()
            cancelHighlightAutoDismiss()
            state.isTracingAnnotationShape = false
            state.isSelectingAnnotationRegion = false
            state.isParkedAtAnnotationMark = false
            state.annotationShapeOpacity = 0
            state.annotationShapeDrawProgress = CursorOverlayDefaults.revealProgress
            state.annotationHighlightOpacity = 0
            state.annotationHighlightScale = CursorOverlayDefaults.highlightScale
            state.annotationHighlightSelectionProgress = CursorOverlayDefaults.revealProgress
            state.guidedTargetRevealProgress = CursorOverlayDefaults.revealProgress
            state.guidedTargetOpacity = 0
            state.isGuidedTargetPulseRunning = false
            guard state.buddyNavigationMode == .navigatingToTarget else { return }
            invalidateNavigationTimer()
            performance.stopFlight()
            state.buddyNavigationMode = .followingCursor
            state.isReturningToCursor = false
            state.triangleRotationDegrees = CursorConstants.restingRotationDegrees
            state.buddyFlightScale = 1
            settleRotation()
        }
    }

    // MARK: Undock

    func undockTargetChanged() {
        guard companion.helpiiCursorUndockFlightTargetScreenPosition != nil, state.isCursorOnThisScreen else { return }
        resetToRest()
        if let forced = companion.helpiiCursorUndockForcedStart {
            setCursorPosition(display.local(fromGlobal: forced))
        }
        startUndockFlight(from: state.cursorPosition)
    }

    private func startUndockFlight(from start: CGPoint) {
        invalidateNavigationTimer()
        state.buddyNavigationMode = .navigatingToTarget
        state.isReturningToCursor = false
        state.isHelpiiDockFlightActive = false
        setCursorPosition(start)
        state.buddyFlightScale = CursorConstants.dockedBadgeRelativeScale
        let flight = UndockFlight(start: start)
        var frame = 0
        navigationAnimationTimer = scheduler.every(CursorConstants.flightFrameInterval) { [weak self] in
            guard let self else { return }
            self.perform {
                frame += 1
                let target = CursorPlacement.followTarget(pointerLocal: self.pointerLocal)
                if frame > UndockFlight.totalFrames {
                    self.invalidateNavigationTimer()
                    self.setCursorPosition(target)
                    self.state.buddyFlightScale = flight.endScale
                    self.state.isHelpiiDockSettleActive = true
                    self.state.triangleRotationDegrees = UndockFlight.settledRotation(from: self.state.triangleRotationDegrees)
                    self.scheduler.after(CursorConstants.undockSettleDuration) { [weak self] in
                        self?.finishUndock()
                    }
                } else {
                    let pose = flight.pose(atFrame: frame, target: target)
                    self.setCursorPosition(pose.position)
                    self.state.triangleRotationDegrees = pose.rotationDegrees
                    self.state.buddyFlightScale = pose.scale
                }
            }
        }
    }

    private func finishUndock() {
        perform {
            state.isHelpiiDockSettleActive = false
            state.buddyNavigationMode = .followingCursor
            send(.undockFlightFinished)
        }
    }
}
