import CoreGraphics
import Foundation
import Testing
@testable import NotchCore

private func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-9) -> Bool { abs(a - b) <= tolerance }

@Suite("Animation and surface switch")
struct AnimationContractTests {
    @Test func curveTable() {
        #expect(NotchAnimation.curve(for: .idle, reduceMotion: true, isChatBeingResized: false) == nil)
        #expect(NotchAnimation.curve(for: .idle, reduceMotion: false, isChatBeingResized: true) == nil)
        #expect(NotchAnimation.curve(for: .liveEvent(.activityListening), reduceMotion: false, isChatBeingResized: false) == nil)
        #expect(NotchAnimation.curve(for: .idle, reduceMotion: false, isChatBeingResized: false) == .spring(response: 0.45, dampingFraction: 1))
        #expect(NotchAnimation.curve(for: .textInput, reduceMotion: false, isChatBeingResized: false) == .spring(response: 0.2, dampingFraction: 0.9))
        #expect(NotchAnimation.curve(for: .textResponse, reduceMotion: false, isChatBeingResized: false) == .spring(response: 0.42, dampingFraction: 0.82))
        #expect(NotchAnimation.curve(for: .liveEvent(.activitySpeaking), reduceMotion: false, isChatBeingResized: false) == .spring(response: 0.42, dampingFraction: 0.82))
    }

    @Test func springParametersFollowTheFormula() throws {
        let p = try #require(NotchAnimationCurve.spring(response: 0.5, dampingFraction: 0.5).springParameters)
        #expect(p.mass == 1)
        #expect(near(p.stiffness, pow(2 * .pi / 0.5, 2)))
        #expect(near(p.damping, 4 * .pi * 0.5 / 0.5))
    }

    @Test func surfaceMap() {
        #expect(NotchSurfaceRouter.surface(for: .idle, isOnboardingIntroSequenceActive: false) == .clear)
        #expect(NotchSurfaceRouter.surface(for: .onboardingPinned, isOnboardingIntroSequenceActive: true) == .clear)
        #expect(NotchSurfaceRouter.surface(for: .onboardingPinned, isOnboardingIntroSequenceActive: false) == .onboarding)
        #expect(NotchSurfaceRouter.surface(for: .introHatchPeek) == .activity(.docked))
        #expect(NotchSurfaceRouter.surface(for: .introSkillPing) == .clear)
        #expect(NotchSurfaceRouter.surface(for: .spotifyVoiceTip) == .sidecarLearningSuggestion)
        #expect(NotchSurfaceRouter.surface(for: .helpiiDriving) == .helpiiDrive)
        #expect(NotchSurfaceRouter.surface(for: .handoffQueued(count: 2)) == .handoff)
        #expect(NotchSurfaceRouter.surface(for: .agentPeek(listContentHeight: 0)) == .agentPeek)
    }

    @Test func transitions() {
        #expect(NotchSurfaceRouter.transition(for: .idle, reduceMotion: false) == .none)
        #expect(NotchSurfaceRouter.transition(for: .textInput, reduceMotion: true) == .opacity)
        #expect(NotchSurfaceRouter.transition(for: .textInput, reduceMotion: false) == .fadeScale(scale: 0.92, curve: .spring(response: 0.2, dampingFraction: 0.9)))
        #expect(NotchSurfaceRouter.transition(for: .textResponse, reduceMotion: false) == .fadeScale(scale: 0.92, curve: .spring(response: 0.34, dampingFraction: 0.86)))
    }
}

@Suite("Silhouette and paddings")
struct RootLayoutContractTests {
    private let rect = CGRect(x: 0, y: 0, width: 366, height: 40)

    @Test func radii() {
        #expect(NotchSilhouette.bottomCornerRadius(for: .idle) == 14)
        #expect(NotchSilhouette.bottomCornerRadius(for: .onboardingPinned) == 16)
        #expect(NotchSilhouette.bottomCornerRadius(for: .liveEvent(.activitySpeaking)) == 18)
        #expect(NotchSilhouette.bottomCornerRadius(for: .textInput) == 22)
        #expect(NotchSilhouette.bottomCornerRadius(for: .textResponse) == 22)
    }

    @Test func shapeSelection() {
        #expect(NotchSilhouette.shape(hw: 37, isFloatingSliver: false, presentation: .idle) == .silhouette(top: 10, bottom: 14))
        #expect(NotchSilhouette.shape(hw: 1, isFloatingSliver: false, presentation: .idle) == .pill(top: 10, bottom: 14, topConcavity: 1))
        #expect(NotchSilhouette.shape(hw: 0, isFloatingSliver: true, presentation: .textInput) == .pill(top: 22, bottom: 22, topConcavity: 0))
    }

    @Test func silhouetteBodyIsInsetByTheShoulder() {
        let path = NotchSilhouette.silhouettePath(in: rect, top: 10, bottom: 14)
        #expect(path[0] == .move(CGPoint(x: 0, y: 0)))
        #expect(path[1] == .quad(to: CGPoint(x: 10, y: 10), control: CGPoint(x: 10, y: 0)))
        #expect(path[2] == .line(CGPoint(x: 10, y: 26)))
        #expect(path[3] == .quad(to: CGPoint(x: 24, y: 40), control: CGPoint(x: 10, y: 40)))
        #expect(path[7] == .quad(to: CGPoint(x: 366, y: 0), control: CGPoint(x: 356, y: 0)))
        #expect(path.last == .close)
        // Visible body W − 2·10 at the widest point below the flare.
        #expect(path.cgPath.contains(CGPoint(x: 11, y: 20)))
        #expect(!path.cgPath.contains(CGPoint(x: 5, y: 30)))
        #expect(path.cgPath.boundingBox.width == 366)
    }

    @Test func radiiClampToHalfTheShortSide() {
        let path = NotchSilhouette.silhouettePath(in: CGRect(x: 0, y: 0, width: 100, height: 20), top: 50, bottom: 50)
        #expect(path[1] == .quad(to: CGPoint(x: 10, y: 10), control: CGPoint(x: 10, y: 0)))
    }

    @Test func pillInterpolatesBetweenFlareAndConvex() {
        let flared = NotchSilhouette.pillPath(in: rect, top: 10, bottom: 14, topConcavity: 1)
        #expect(flared[0] == .move(CGPoint(x: 0, y: 0)))
        #expect(flared[2] == .quad(to: CGPoint(x: 356, y: 10), control: CGPoint(x: 356, y: 0)))
        let convex = NotchSilhouette.pillPath(in: rect, top: 10, bottom: 14, topConcavity: 0)
        #expect(convex[0] == .move(CGPoint(x: 10, y: 0)))
        #expect(convex[2] == .quad(to: CGPoint(x: 366, y: 10), control: CGPoint(x: 366, y: 0)))
        let half = NotchSilhouette.pillPath(in: rect, top: 10, bottom: 14, topConcavity: 0.5)
        #expect(half[0] == .move(CGPoint(x: 5, y: 0)))
    }

    @Test func topPadding() {
        typealias L = NotchRootLayout
        #expect(L.topPadding(hw: 0, presentation: .textInput) == 34)
        #expect(L.topPadding(hw: 1, presentation: .idle) == 6)
        #expect(L.topPadding(hw: 37, presentation: .textResponse) == 43)
        #expect(L.topPadding(hw: 37, presentation: .liveEvent(.activitySpeaking)) == 6)
    }

    @Test func bottomPaddingAndAlignment() {
        typealias L = NotchRootLayout
        #expect(L.bottomPadding(hw: 37, presentation: .liveEvent(.activitySpeaking)) == 6)
        #expect(L.bottomPadding(hw: 37, presentation: .idle) == 11)
        #expect(L.bottomPadding(hw: 37, presentation: .onboardingPinned) == 12)
        #expect(L.bottomPadding(hw: 37, presentation: .textInput) == 15)
        #expect(L.contentAlignment(hw: 37, presentation: .liveEvent(.activitySpeaking)) == .center)
        #expect(L.contentAlignment(hw: 37, presentation: .idle) == .top)
    }

    @Test func chromeOffsets() {
        typealias L = NotchRootLayout
        #expect(L.availableWidth(frameWidth: 366) == 330)
        #expect(L.voicePillTopPadding(hw: 37) == 33)
        #expect(L.voicePillTopPadding(hw: 0) == 4)
        #expect(L.composerTrailingPadding == 26)
        #expect(L.composerTopPadding(hw: 0) == 5)
        #expect(L.composerTopPadding(hw: 37) == 8.5)
        #expect(L.composerTopPadding(hw: 22) == 3)
    }

    @Test func hitTestingExcludesMaximumEdges() {
        let visible = CGRect(x: 10, y: 0, width: 100, height: 30)
        #expect(NotchHitTesting.acceptsPoint(CGPoint(x: 10, y: 0), visibleSilhouetteRect: visible))
        #expect(!NotchHitTesting.acceptsPoint(CGPoint(x: 110, y: 10), visibleSilhouetteRect: visible))
        #expect(!NotchHitTesting.acceptsPoint(CGPoint(x: 5, y: 5), visibleSilhouetteRect: visible))
        #expect(NotchHitTesting.acceptsPoint(CGPoint(x: 500, y: 500), visibleSilhouetteRect: .zero))
    }

    @Test func fileDragNeedsEveryCondition() {
        let visible = CGRect(x: 0, y: 0, width: 100, height: 30)
        let inside = CGPoint(x: 5, y: 5)
        #expect(NotchHitTesting.acceptsFileDrag(sourceIsOwnNotchView: false, shouldAcceptFileDrops: true, location: inside, visibleSilhouetteRect: visible, pasteboardHasFileURLs: true))
        #expect(!NotchHitTesting.acceptsFileDrag(sourceIsOwnNotchView: true, shouldAcceptFileDrops: true, location: inside, visibleSilhouetteRect: visible, pasteboardHasFileURLs: true))
        #expect(!NotchHitTesting.acceptsFileDrag(sourceIsOwnNotchView: false, shouldAcceptFileDrops: false, location: inside, visibleSilhouetteRect: visible, pasteboardHasFileURLs: true))
        #expect(!NotchHitTesting.acceptsFileDrag(sourceIsOwnNotchView: false, shouldAcceptFileDrops: true, location: CGPoint(x: 200, y: 5), visibleSilhouetteRect: visible, pasteboardHasFileURLs: true))
        #expect(!NotchHitTesting.acceptsFileDrag(sourceIsOwnNotchView: false, shouldAcceptFileDrops: true, location: inside, visibleSilhouetteRect: visible, pasteboardHasFileURLs: false))
    }

    @Test func readAloudSwitchStateMachine() {
        var s = NotchLibraryModeSwitch()
        #expect(!s.isOn)
        #expect(s.accessibilityValue == "Off")
        s.setHovering(true, now: t0)
        #expect(s.glyphColor.white == 1 && s.glyphColor.opacity == 0.75)
        s.tick(now: t0.addingTimeInterval(0.24))
        #expect(!s.isShowingTooltip)
        s.tick(now: t0.addingTimeInterval(0.25))
        #expect(s.isShowingTooltip)
        s.click()
        #expect(s.isOn && !s.isShowingTooltip)
        #expect(s.glyphColor.white == 0 && s.glyphColor.opacity == 0.82)
        #expect(s.gelAppearance == .secondaryWhite)
        s.setHovering(false, now: t0)
        s.setHovering(true, now: t0)
        s.setHovering(false, now: t0.addingTimeInterval(0.1))
        s.tick(now: t0.addingTimeInterval(1))
        #expect(!s.isShowingTooltip)
        #expect(NotchLibraryModeSwitch.glyphSize(buttonDiameter: 20) == 10)
        #expect(NotchLibraryModeSwitch.glyphSize(buttonDiameter: 26) == 12)
        #expect(NotchLibraryModeSwitch.tooltipOffsetY(tooltipAbove: true, diameter: 20) == -28)
    }
}

@Suite("Corner glow")
struct CornerGlowContractTests {
    private func appearance(_ event: NotchLiveEvent, override: NotchRGBA? = nil) -> NotchGlowAppearance {
        .appearance(for: .liveEvent(event), agentTintOverride: override)
    }

    @Test func appearanceTable() {
        let listening = appearance(.activityListening)
        #expect(listening.primary == NotchRGBA(0.1, 0.92, 1))
        #expect(listening.style == .wave)
        #expect([listening.motionCycleSeconds, listening.motionAmplitude, listening.pulseCycleSeconds, listening.pulseCenter, listening.pulseAmplitude] == [6, 8, 3, 0.92, 0.18])
        let suggestion = appearance(.spotifyVoiceTip)
        #expect(suggestion.overallOpacity == 0.85)
        #expect(suggestion.motionAmplitude == 6)
        #expect(appearance(.dockedIdle).overallOpacity == 0)
        #expect(appearance(.dockedIdle).motionCycleSeconds == 16)
        #expect(appearance(.dictionaryWordLearned(word: "w")).style == .pulse)
        #expect(appearance(.dictionaryWordLearned(word: "w")).pulseCenter == 0)
        #expect(NotchGlowAppearance.appearance(for: .idle).overallOpacity == 0)
        #expect(NotchGlowAppearance.appearance(for: .idle).style == .orbit)
    }

    @Test func overrideChangesOpacityNotChannels() {
        let tint = NotchRGBA(0.5, 0.25, 0.75)
        let thinking = appearance(.activityThinking, override: tint)
        #expect(thinking.primary == tint)
        #expect(thinking.secondary == NotchRGBA(0.5, 0.25, 0.75, alpha: 0.85))
        #expect(thinking.tertiary == NotchRGBA(0.5, 0.25, 0.75, alpha: 0.95))
        // Listening ignores the override.
        #expect(appearance(.activityListening, override: tint).primary != tint)
    }

    @Test func restingMarkUsesTheFixedAccent() throws {
        let accent = try #require(NotchRGBA(hex: "#1ACB4B"))
        let resting = appearance(.restingMark(isCursorDocked: false))
        #expect(resting.primary == accent)
        #expect(resting.secondary == accent.withAlpha(0.85))
    }

    @Test func stopAlphasMultiplyByIntensity() {
        let alphas = NotchGlowGeometry.stopAlphas(index: 2, colorAlpha: 0.5)
        #expect(near(alphas[0], 0.45))
        #expect(near(alphas[3], 0.5 * 0.3 * 0.9))
        #expect(alphas[4] == 0)
    }

    @Test func gradientAndMaskLayout() throws {
        let size = CGSize(width: 200, height: 20)
        // R = max(20, 40) = 40.
        let leading = try #require(NotchGlowGeometry.gradientPoints(index: 0, isLeading: true, size: size, contentsAreFlipped: false))
        #expect(near(leading.start.x, 0.05))
        #expect(near(leading.start.y, 0))
        #expect(near(leading.end.x, 0.05 + 42.0 / 200))
        #expect(near(leading.end.y, 42.0 / 20))
        let trailing = try #require(NotchGlowGeometry.gradientPoints(index: 1, isLeading: false, size: size, contentsAreFlipped: true))
        #expect(near(trailing.start.x, 0.78))
        #expect(near(trailing.start.y, 0.95))
        #expect(NotchGlowGeometry.gradientPoints(index: 0, isLeading: true, size: .zero, contentsAreFlipped: false) == nil)
        let mask = try #require(NotchGlowGeometry.maskPoints(isLeading: false, size: size, contentsAreFlipped: false))
        #expect(mask.start == CGPoint(x: 1, y: 0))
        #expect(near(mask.end.x, 1 + 32.0 / 200))
    }

    @Test func motionTable() {
        let wave = NotchGlowGeometry.motionCircles(for: appearance(.activityListening), gradientIndex: 1, isLeading: false)
        #expect(wave.count == 1)
        #expect(near(wave[0].phase, 0))
        #expect(wave[0].xAmplitude == -8)
        #expect(near(wave[0].yAmplitude, -8 * 0.18))
        let orbit = NotchGlowGeometry.motionCircles(for: appearance(.activityThinking), gradientIndex: 2, isLeading: true)
        #expect(orbit.map(\.key) == ["motion.primary", "motion.secondary"])
        #expect(near(orbit[1].period, 11 / 0.27))
        #expect(near(orbit[1].phase, .pi * 1.3))
        #expect(near(orbit[1].xAmplitude, 3.5))
        let pulse = NotchGlowGeometry.motionCircles(for: appearance(.activitySpeaking), gradientIndex: 0, isLeading: true)
        #expect(near(pulse[0].xAmplitude, 4.5))
        #expect(NotchGlowGeometry.motionCircles(for: appearance(.dockedIdle), gradientIndex: 0, isLeading: true).isEmpty)
    }

    @Test func keyframesLoopWith65Samples() {
        let circle = NotchGlowGeometry.motionCircles(for: appearance(.activityThinking), gradientIndex: 0, isLeading: true)[0]
        let frames = NotchGlowGeometry.motionKeyframes(circle, contentsAreFlipped: false)
        #expect(frames.count == 65)
        #expect(frames[0].keyTime == 0 && frames[64].keyTime == 1)
        #expect(near(frames[0].dx, frames[64].dx, 1e-9))
        // Quarter period, sin 1: f = −1 when not flipped.
        #expect(near(frames[16].dy, -10))
    }

    @Test func pulseValuesClamp() throws {
        var a = appearance(.activityListening)
        let frames = try #require(NotchGlowGeometry.pulseKeyframes(a))
        #expect(frames.count == 65)
        #expect(near(frames[16].opacity, 1)) // .92 + .18 clamps at 1
        #expect(near(frames[48].opacity, 0.74))
        a.pulseAmplitude = 0
        #expect(NotchGlowGeometry.pulseKeyframes(a) == nil)
        #expect(NotchGlowGeometry.pulseRest(a) == 0.92)
    }

    @Test func timingBridge() {
        #expect(NotchGlowTiming.bridged(nil) == nil)
        #expect(NotchGlowTiming.bridged(NotchAnimation.surface) == NotchAnimation.surface)
        #expect(NotchGlowTiming.bridged(NotchAnimation.emphasized(duration: 0.34)) == NotchAnimation.emphasized(duration: 0.34))
        #expect(NotchGlowTiming.bridged(NotchAnimation.emphasized(duration: 0.5)) == NotchAnimation.expand)
        #expect(NotchGlowTiming.effective(reduceMotion: true, presentationChanged: true, animation: NotchAnimation.surface) == nil)
        #expect(NotchGlowTiming.effective(reduceMotion: false, presentationChanged: true, animation: NotchAnimation.surface) == NotchAnimation.expand)
        #expect(NotchGlowTiming.effective(reduceMotion: false, presentationChanged: false, animation: NotchAnimation.surface) == NotchAnimation.surface)
    }

    private func config(_ event: NotchLiveEvent, reduceMotion: Bool = false, edges: NotchGlowEdges = [.leading, .trailing]) -> NotchCornerGlowConfiguration {
        NotchCornerGlowConfiguration(presentation: .liveEvent(event), appearance: appearance(event), edges: edges, reduceMotion: reduceMotion)
    }

    @Test func updateLifecycle() {
        var state = NotchCornerGlowState()
        let first = state.update(config(.activityListening), animation: nil)
        #expect(first.first == .rebuildLayers)
        #expect(first.contains(.setPalette(animated: false, timing: nil)))
        #expect(first.contains(.installMotion))
        #expect(state.isShowingGlow)
        #expect(state.fadeGeneration == 1)

        let same = state.update(config(.activityListening), animation: nil)
        #expect(same == [.repairCheck])

        let change = state.update(config(.activitySpeaking), animation: nil)
        #expect(change.contains(.setPalette(animated: true, timing: NotchAnimation.expand)))
        #expect(change.contains(.installMotion))

        let out = state.update(config(.dockedIdle), animation: nil)
        #expect(out == [.fadeOut(generation: 2, timing: NotchAnimation.expand)])
        #expect(!state.isShowingGlow)
        do { let r = state.update(config(.dockedIdle), animation: nil); #expect(r.isEmpty) }
    }

    @Test func reduceMotionInstallsStaticState() {
        var state = NotchCornerGlowState()
        let effects = state.update(config(.activityListening, reduceMotion: true), animation: nil)
        #expect(effects.contains(.installStaticState))
        #expect(state.installedMotionAppearance == nil)
        #expect(!state.needsMotionRepair(firstLayerHasMotion: false))
    }

    @Test func changingEdgesRebuildsAndRefades() {
        var state = NotchCornerGlowState()
        _ = state.update(config(.activityListening), animation: nil)
        let effects = state.update(config(.activityListening, edges: [.leading]), animation: nil)
        #expect(effects.first == .rebuildLayers)
        #expect(effects.contains(.installMotion))
        #expect(effects.contains { if case .fadeIn = $0 { true } else { false } })
    }

    @Test func repairWhenLoopsWereLost() {
        var state = NotchCornerGlowState()
        _ = state.update(config(.activityListening), animation: nil)
        #expect(!state.needsMotionRepair(firstLayerHasMotion: true))
        #expect(state.needsMotionRepair(firstLayerHasMotion: false))
        state.clearInstalledMotion()
        #expect(state.needsMotionRepair(firstLayerHasMotion: true))
    }
}

@Suite("Activity indicator")
struct IndicatorContractTests {
    typealias M = NotchIndicatorMath

    @Test func intrinsicSizes() {
        #expect(NotchIndicatorKind.listeningBars.intrinsicSize == CGSize(width: 14, height: 14))
        #expect(NotchIndicatorKind.thinkingDots.intrinsicSize == CGSize(width: 18, height: 14))
        #expect(NotchIndicatorKind.agentDots.intrinsicSize == CGSize(width: 23, height: 18))
        #expect(NotchIndicatorKind.dictationDashes(isRecording: true).intrinsicSize == CGSize(width: 27.5, height: 14))
    }

    @Test func lifecycle() {
        let a = NotchRGBA(1, 0, 0), b = NotchRGBA(0, 1, 0)
        #expect(M.lifecycle(previous: nil, previousTint: nil, new: .listeningBars, newTint: a) == .rebuild)
        #expect(M.lifecycle(previous: .dictationDashes(isRecording: true), previousTint: a, new: .dictationDashes(isRecording: false), newTint: a) == .dictationModeTransition)
        #expect(M.lifecycle(previous: .listeningBars, previousTint: a, new: .listeningBars, newTint: a) == .nothing)
        #expect(M.lifecycle(previous: .listeningBars, previousTint: a, new: .listeningBars, newTint: b) == .tintUpdate)
        #expect(M.lifecycle(previous: .listeningBars, previousTint: a, new: .speakingBars, newTint: a) == .rebuild)
    }

    @Test func keyframeBuilderUses49Samples() {
        let frames = M.keyframes(period: 2) { $0 }
        #expect(frames.count == 49)
        #expect(frames[24].keyTime == 0.5 && frames[24].value == 1)
        #expect(frames[48].value == 2)
        #expect(near(M.timeOffset(now: Date(timeIntervalSinceReferenceDate: 7), period: 2), 1))
    }

    @Test func listeningSpansDocumentedRange() {
        #expect(M.clampedMicLevel(nil) == 0.15)
        #expect(M.clampedMicLevel(5) == 1)
        let quarter = (Double.pi / 2) / 3.6
        #expect(near(M.listeningHeight(t: quarter, index: 0, level: 1), 15))
        #expect(near(M.listeningHeight(t: quarter, index: 0, level: 0.15), 4.8))
        #expect(near(M.listeningOpacity(t: quarter, index: 0), 1))
        #expect(near(M.listeningOpacity(t: -quarter, index: 0), 0.7))
        #expect(near(M.listeningPeriod, 1.7453, 1e-4))
        #expect(M.barPosition(index: 3) == CGPoint(x: 13, y: 7))
        #expect(M.shouldApplyMicLevel(0.5, applied: 0.5004) == false)
        #expect(M.shouldApplyMicLevel(0.5, applied: 0.5006))
    }

    @Test func speakingSpansThreeToFourteen() {
        let quarter = (Double.pi / 2) / 4.2
        #expect(near(M.speakingHeight(t: quarter, index: 0), 14))
        #expect(near(M.speakingHeight(t: -quarter, index: 0), 3))
        #expect(near(M.speakingPeriod, 1.4960, 1e-4))
    }

    @Test func dots() {
        let s = NotchDotSpec.thinking
        #expect(s.position(index: 2) == CGPoint(x: 16, y: 7))
        let peak = (Double.pi / 2) / s.omega
        #expect(near(s.opacity(t: peak, index: 0), 1))
        #expect(near(s.haloOpacity(t: peak, index: 0), 0.55))
        #expect(near(s.scale(t: peak, index: 0), 1))
        let agent = NotchDotSpec.agent
        #expect(agent.position(index: 1) == CGPoint(x: 11.5, y: 9))
        #expect(near(agent.scale(t: (Double.pi / 2) / agent.omega, index: 0), 1.2))
    }

    @Test func dashesAtBackingScales() throws {
        #expect(M.dashY(scale: 2) == 6) // round(11.5)/2
        #expect(M.dashPosition(index: 2, scale: 1).y == 7.25)
        #expect(M.typingKeyframes(index: 0) == nil)
        let frames = try #require(M.typingKeyframes(index: 2))
        #expect(frames.values == [1, 0, 0, 1, 1])
        #expect(frames.keyTimes[2] == 0.5)
        #expect(near(frames.keyTimes[3], 0.6))
        #expect(M.typingScale(0) == 0.4)
        #expect(M.typingScale(1) == 1)
        #expect(near(M.shimmerOpacity(t: 0, index: 3), 1))
        #expect(near(M.shimmerScaleY(t: 0, index: 3), 1.3))
    }

    @Test func dockedGlow() {
        #expect(near(M.dockedGlowRadius(t: (Double.pi / 2) / 2.4), 6))
        #expect(near(M.dockedGlowRadius(t: -(Double.pi / 2) / 2.4), 3))
        #expect(near(M.dockedPeriod, 2.618, 1e-3))
    }

    @Test func micThrottleSchedulesOneTrailingApply() {
        var throttle = NotchMicLevelThrottle()
        do { let r = throttle.levelChanged(now: t0); #expect(r == .applyNow) }
        let soon = t0.addingTimeInterval(0.01)
        do { let r = throttle.levelChanged(now: soon); #expect(r == .scheduleTrailing(at: t0.addingTimeInterval(1.0 / 30))) }
        do { let r = throttle.levelChanged(now: t0.addingTimeInterval(0.04)); #expect(r == .applyNow) }
    }

    @Test func trailingTable() {
        let task = NotchRGBA(0, 1, 0)
        #expect(NotchActivityStrip.trailing(for: .listening).usesAudioModel)
        #expect(NotchActivityStrip.trailing(for: .listening).tint == NotchRGBA(0.4, 0.95, 1))
        #expect(NotchActivityStrip.trailing(for: .thinking).tint == NotchRGBA(1, 0.5, 0.9))
        #expect(NotchActivityStrip.trailing(for: .custom(label: "x"), leadingTaskColor: task).tint == task)
        #expect(NotchActivityStrip.trailing(for: .custom(label: "x")).kind == .thinkingDots)
        #expect(NotchActivityStrip.trailing(for: .speaking).kind == .speakingBars)
        #expect(NotchActivityStrip.trailing(for: .dictation(label: "D", isRecording: true)).kind == .dictationDashes(isRecording: true))
        #expect(NotchActivityStrip.trailing(for: .docked, cursorColorChoice: 3).tint == NotchRGBA(0.149, 0.761, 0.506))
        #expect(NotchActivityStrip.cursorColorChoices.count == 10)
        #expect(NotchActivityStrip.trailing(for: .docked, cursorColorChoice: 4).tint == NotchRGBA(0.557, 0.361, 0.969))
        #expect(NotchActivityStrip.trailing(for: .docked, cursorColorChoice: 9).tint == NotchRGBA(0.431, 0.431, 0.451))
    }

    @Test func stripLayoutAndLabels() {
        let live = NotchActivityStrip.layout(compactGap: nil)
        #expect(live.spacing == 8 && live.horizontalPadding == 14 && live.hasSpacer && live.fillsWidth)
        let pill = NotchActivityStrip.layout(compactGap: 12)
        #expect(pill.spacing == 12 && pill.horizontalPadding == 12 && !pill.hasSpacer && !pill.fillsWidth)
        #expect(NotchActivityStrip.hasBadge(phase: .custom(label: "x"), runningCount: 1))
        #expect(!NotchActivityStrip.hasBadge(phase: .thinking, runningCount: 3))
        #expect(NotchActivityStrip.leadingSpacing(hasBadge: false, phase: .thinking) == 6)
        #expect(NotchActivityStrip.leadingSpacing(hasBadge: false, phase: .agentMulti(count: 2)) == 10)
        #expect(NotchActivityStrip.multiAgentLabel(titles: [], cursor: 3) == "Agent working")
        #expect(NotchActivityStrip.multiAgentLabel(titles: ["a", "b"], cursor: 3) == "b")
    }

    @Test func restingMark() {
        #expect(NotchRestingMark.label(workingCount: 1) == "Working")
        #expect(NotchRestingMark.label(workingCount: 3) == "3 working")
        #expect(NotchRestingMark.accessibilityLabel(workingCount: 0) == "HeyHelpii")
        #expect(NotchRestingMark.accessibilityLabel(workingCount: 2) == "HeyHelpii, 2 working")
        #expect(NotchRestingMark.AlertPhase.needsYou.attentionSymbol == "hand.raised.fill")
        #expect(NotchRestingMark.AlertPhase.failed.attentionSymbol == "exclamationmark.triangle.fill")
        #expect(NotchRestingMark.AlertPhase.working.attentionSymbol == nil)
    }
}

@Suite("Tokens and gel")
struct TokenContractTests {
    @Test func hexParsing() throws {
        let c = try #require(NotchRGBA(hex: "  #FF0080 "))
        #expect(c == NotchRGBA(1, 0, 128.0 / 255))
        #expect(NotchRGBA(hex: "nope") == nil)
        #expect(DS.accentSubtle.alpha == 0.1)
        #expect(DS.blue.count == 11)
        #expect(DS.blue[6] == DS.accent)
    }

    @Test func gelFills() {
        let blue = HelpiiGelSurface.fillStops(.primaryBlue, isEnabled: true, isHovered: false)
        #expect(blue.map(\.location) == [0, 0.18, 0.5, 0.8, 1])
        #expect(blue[0].color == NotchRGBA(hex: "#EDF4FF"))
        #expect(HelpiiGelSurface.fillStops(.secondaryWhite, isEnabled: false, isHovered: false)[1].color == NotchRGBA(hex: "#C5CAD1"))
        #expect(HelpiiGelSurface.fillStops(.secondaryOutline, isEnabled: true, isHovered: true)[0].color.alpha == 0.16)
        #expect(HelpiiGelSurface.fillStops(.secondaryOutline, isEnabled: true, isHovered: false)[0].color.alpha == 0.08)
        #expect(HelpiiGelSurface.fillStops(.secondaryOutline, isEnabled: false, isHovered: true)[0].color.alpha == 0.04)
    }

    @Test func gelStrokesAndSheen() throws {
        let hovered = try #require(HelpiiGelSurface.strokeColors(.primaryBlue, isEnabled: true, isHovered: true))
        #expect(hovered.top.alpha == 0.38)
        #expect(hovered.bottom == NotchRGBA(hex: "#221898"))
        #expect(HelpiiGelSurface.strokeColors(.secondaryWhite, isEnabled: false, isHovered: false)?.top.alpha == 0.06)
        #expect(HelpiiGelSurface.sheenTopOpacity(isEnabled: true, isHovered: true) == 0.95)
        #expect(HelpiiGelSurface.sheenTopOpacity(isEnabled: false, isHovered: true) == 0.12)
        #expect(HelpiiGelSurface.actionPressScale(isPressed: true, isEnabled: false) == 1)
        #expect(HelpiiGelSurface.actionPressScale(isPressed: true, isEnabled: true) == 0.97)
        #expect(NotchChromePress.scale(isPressed: true) == 0.96)
        #expect(NotchChromePress.opacity(isPressed: true) == 0.85)
    }

    @Test func hoverRoles() {
        #expect(HelpiiSettingsHoverRole.icon.activeStyle.scale == 1.025)
        #expect(HelpiiSettingsHoverRole.primary.activeStyle.shadowRadius == 8)
        #expect(near(HelpiiSettingsHoverRole.selector.activeStyle.fill.alpha, 0.075))
        #expect(HelpiiSettingsHoverRole.animation(reduceMotion: true) == .easeOut(duration: 0.01))
    }
}

@Suite("Notices")
struct NoticeContractTests {
    @Test func dictionaryCopy() {
        let n = NotchNoticeContent.dictionaryLearned(word: "Zed")
        #expect(n.largeLine == "“Zed”")
        #expect(n.accessibilityLabel == "Added Zed to your dictionary")
        #expect(NotchNotices.learnableWord("  ") == nil)
        #expect(NotchNotices.learnableWord(" Zed\n") == "Zed")
    }

    @Test func microphoneDrawsDeviceSentenceSmall() {
        let trouble = MicrophoneTroubleNotice.notSendingAudio(device: "Blue")
        let content = NotchNoticeContent.microphoneTrouble(trouble)
        #expect(content.smallLine == "Blue isn't sending audio")
        #expect(content.largeLine == "No sound is reaching HeyHelpii from your mic")
        #expect(content.glyph == "mic.slash.fill")
        #expect(content.actionTitle == "Mic settings")
        let switched = NotchNoticeContent.microphoneTrouble(.stoppedSendingAudio(device: "Blue"))
        #expect(switched.glyph == "mic.fill")
        #expect(switched.largeLine == "Now using your Mac's built-in mic")
        #expect(switched.actionTitle == nil)
    }

    @Test func templatePlacement() {
        #expect(NotchNotices.templateTopPadding(top: 37) == 41)
        #expect(NotchNotices.templateTopPadding(top: -10) == 0)
        #expect(NotchNotices.closeTopPadding(top: 37, isClipboard: false) == 2)
        #expect(NotchNotices.closeTopPadding(top: 0, isClipboard: true) == 8)
        #expect(NotchNotices.closeTopPadding(top: 0, isClipboard: false) == nil)
    }

    @Test func handoffCopy() {
        #expect(NotchNotices.handoffCopy(for: .handoffQueued(count: 1))?.title == "Region queued")
        #expect(NotchNotices.handoffCopy(for: .handoffQueued(count: 3))?.title == "3 regions queued")
        #expect(NotchNotices.handoffCopy(for: .handoffSent(targetDisplayName: "Notes"))?.subtitle == "Pasted into Notes.")
        #expect(NotchNotices.handoffCopy(for: .activityThinking) == nil)
    }

    @Test(arguments: [
        (75.0, "Starting in 1:15"),
        (0.4, "Starting now"),
        (-59.0, "Starting now"),
        (-60.0, "Started 1m ago"),
        (-3599.0, "Started 59m ago"),
        (-3660.0, "Started 1h 1m ago"),
    ])
    func meetingStatus(offset: Double, expected: String) {
        #expect(NotchNotices.meetingStatus(startsAt: t0.addingTimeInterval(offset), now: t0) == expected)
    }

    @Test func meetingEnd() {
        #expect(!NotchNotices.meetingHasEnded(startsAt: t0, endsAt: nil, now: t0.addingTimeInterval(3600)))
        #expect(NotchNotices.meetingHasEnded(startsAt: t0, endsAt: nil, now: t0.addingTimeInterval(3601)))
        #expect(NotchNotices.meetingHasEnded(startsAt: t0, endsAt: t0.addingTimeInterval(10), now: t0.addingTimeInterval(11)))
    }

    @Test func marquee() {
        #expect(NotchUseCaseMarquee.period(rowWidth: 140) == 22)
        #expect(NotchUseCaseMarquee.period(rowWidth: 700) == 50)
        #expect(NotchUseCaseMarquee.copies(viewWidth: 300, rowWidth: 100, groupSpacing: 10) == 5)
        #expect(NotchUseCaseMarquee.copies(viewWidth: 300, rowWidth: 1, groupSpacing: 10) == 1)
    }

    private let done = HelpiiNotchUpdateSummary(railKey: "a", kind: .done)
    private let needs = HelpiiNotchUpdateSummary(railKey: "b", kind: .needsYou)

    @Test func updateQueueReplacesSameKeyAndQueuesOthers() {
        var u = HelpiiNotchUpdates()
        u.present(done, now: t0)
        #expect(u.current == done && u.remaining == 12 && u.hasTimer)
        u.present(needs, now: t0)
        #expect(u.waiting == [needs])
        u.present(needs, now: t0)
        #expect(u.waiting == [needs])
        let replacement = HelpiiNotchUpdateSummary(railKey: "a", kind: .failed)
        u.present(replacement, now: t0)
        #expect(u.current == replacement && u.remaining == nil && !u.hasTimer)
        u.dismissCurrent(now: t0)
        #expect(u.current == nil)
        u.advance(now: t0)
        #expect(u.current == needs && u.waiting.isEmpty)
    }

    @Test func updateTickPausesCleanlyOnHover() {
        var u = HelpiiNotchUpdates()
        u.present(done, now: t0)
        u.isShowing = true
        do { let r = u.tick(now: t0.addingTimeInterval(2)); #expect(r == .published(10)) }
        u.isHovered = true
        do { let r = u.tick(now: t0.addingTimeInterval(50)); #expect(r == .none) }
        u.isHovered = false
        do { let r = u.tick(now: t0.addingTimeInterval(51)); #expect(r == .published(9)) }
        do { let r = u.tick(now: t0.addingTimeInterval(60)); #expect(r == .autoClosed) }
        #expect(u.current == nil)
    }

    @Test func morningHeadline() {
        #expect(NotchNotices.morningSuggestionsHeadline(count: 1) == "1 thing I could do for you today")
        #expect(NotchNotices.morningSuggestionsHeadline(count: 4) == "4 things I could do for you today")
    }
}
