import AppKit
import HelpiiDesign
import Combine
import NotchCore
import QuartzCore
import SwiftUI
import Testing
@testable import NotchUI

private func keyframes(_ layer: CALayer, _ key: String) -> CAKeyframeAnimation? { layer.animation(forKey: key) as? CAKeyframeAnimation }
private let referenceNow = Date(timeIntervalSinceReferenceDate: 1000)

@MainActor
private final class FakeAudio: NotchAudioLevelSource {
    var currentAudioPowerLevel: Double = 1
    let subject = PassthroughSubject<Double, Never>()
    var audioPowerLevelPublisher: AnyPublisher<Double, Never> { subject.eraseToAnyPublisher() }
}

@MainActor
@Suite struct IndicatorLayers {
    private func make(_ kind: NotchIndicatorKind, tint: NotchRGBA = NotchRGBA(1, 0, 0), audio: (any NotchAudioLevelSource)? = nil) -> NotchActivityIndicatorLayerView {
        let view = NotchActivityIndicatorLayerView(now: { referenceNow })
        view.configure(kind: kind, tint: tint, audioLevel: audio)
        return view
    }

    @Test func intrinsicSizes() {
        #expect(make(.listeningBars).intrinsicContentSize == CGSize(width: 14, height: 14))
        #expect(make(.thinkingDots).intrinsicContentSize == CGSize(width: 18, height: 14))
        #expect(make(.agentDots).intrinsicContentSize == CGSize(width: 23, height: 18))
        #expect(make(.dictationDashes(isRecording: true)).intrinsicContentSize == CGSize(width: 27.5, height: 14))
    }

    @Test func listeningBarsFollowTheContract() throws {
        let audio = FakeAudio()
        let view = make(.listeningBars, audio: audio)
        #expect(view.elementLayers.count == 4)
        let bar = view.elementLayers[2]
        #expect(bar.position == CGPoint(x: 9, y: 7))
        #expect(bar.cornerRadius == 1)
        #expect(view.appliedMicLevel == 1)
        let height = try #require(keyframes(bar, "height"))
        #expect(height.keyPath == "bounds")
        #expect(height.values?.count == 49)
        #expect(abs(height.duration - 2 * .pi / 3.6) < 1e-9)
        #expect(abs(height.timeOffset - fmod(1000, 2 * .pi / 3.6)) < 1e-9)
        #expect(height.repeatCount == .infinity)
        #expect(height.isRemovedOnCompletion == false)
        let rects = try #require(height.values as? [NSValue]).map(\.rectValue.height)
        #expect(rects.max()! <= 15)
        #expect(rects.min()! >= 3)
        // s(0, 2) = 0.5 sin(1.7) + 0.5
        #expect(abs(rects[0] - (12 * (0.5 * sin(1.7) + 0.5) + 3)) < 1e-9)
        #expect(keyframes(bar, "opacity") != nil)
    }

    @Test func micFloorIsPointOneFive() throws {
        let audio = FakeAudio()
        audio.currentAudioPowerLevel = 0
        let view = make(.listeningBars, audio: audio)
        #expect(view.appliedMicLevel == 0.15)
        let rects = try #require(keyframes(view.elementLayers[0], "height")?.values as? [NSValue]).map(\.rectValue.height)
        #expect(abs(rects.max()! - 4.8) < 0.01)
    }

    @Test func speakingBarsSpanThreeToFourteen() throws {
        let view = make(.speakingBars)
        let animation = try #require(keyframes(view.elementLayers[0], "height"))
        #expect(abs(animation.duration - 2 * .pi / 4.2) < 1e-9)
        let rects = try #require(animation.values as? [NSValue]).map(\.rectValue.height)
        #expect(rects.min()! >= 3 && rects.max()! <= 14)
        #expect(view.elementLayers[0].animation(forKey: "opacity") == nil)
    }

    @Test func dotsUseSpecTables() throws {
        let thinking = make(.thinkingDots)
        #expect(thinking.elementLayers.count == 3)
        #expect(thinking.elementLayers[1].position == CGPoint(x: 9, y: 7))
        #expect(thinking.elementLayers[0].shadowRadius == 3)
        #expect(thinking.innerElementLayers[0].cornerRadius == 2)
        let opacity = try #require(keyframes(thinking.elementLayers[0], "opacity")?.values as? [Double])
        let halo = try #require(keyframes(thinking.elementLayers[0], "halo")?.values as? [Double])
        #expect(abs(halo[5] - 0.55 * opacity[5]) < 1e-9)
        #expect(keyframes(thinking.innerElementLayers[0], "scale")?.keyPath == "transform")
        #expect(make(.agentDots).elementLayers[1].position == CGPoint(x: 11.5, y: 9))
    }

    @Test func recordingDashesType() throws {
        let view = make(.dictationDashes(isRecording: true))
        #expect(view.elementLayers.count == 4)
        #expect(view.elementLayers[0].animationKeys() == nil)
        #expect(view.innerElementLayers[1].opacity == 0.9)
        #expect(view.elementLayers[0].anchorPoint == CGPoint(x: 0, y: 0.5))
        let typing = try #require(keyframes(view.elementLayers[2], "typing.opacity"))
        #expect((typing.values as? [Double]) == [1, 0, 0, 1, 1])
        #expect(typing.duration == 1.6)
        #expect(typing.timingFunctions?.count == 4)
        #expect(typing.keyTimes?.map(\.doubleValue) == [0, 0.1, 0.5, 0.6, 1])
        #expect(keyframes(view.elementLayers[2], "typing.scale") != nil)
    }

    @Test func modeChangeSettlesWithoutRebuilding() {
        let view = make(.dictationDashes(isRecording: true))
        let layers = view.elementLayers
        view.configure(kind: .dictationDashes(isRecording: false), tint: NotchRGBA(1, 0, 0), audioLevel: nil)
        #expect(view.elementLayers == layers)
        #expect(view.innerElementLayers[0].animation(forKey: "shimmer.opacity") != nil)
        let settleKeys = (view.elementLayers[1].animationKeys() ?? []).filter { $0.hasPrefix("settle.") }
        #expect(!settleKeys.isEmpty)
        let settle = view.elementLayers[1].animation(forKey: settleKeys[0]) as? CABasicAnimation
        #expect(settle?.duration == 0.25)
        #expect(settle?.isAdditive == true)
    }

    @Test func dockedCursorGlows() throws {
        let view = make(.dockedCursor)
        let cursor = try #require(view.cursorLayer)
        #expect(cursor.shadowOpacity == 0.85)
        #expect(cursor.bounds.size == CGSize(width: 14, height: 14))
        #expect(abs(atan2(cursor.transform.m12, cursor.transform.m11) - (-0.6108652)) < 1e-6)
        let radii = try #require(keyframes(cursor, "glow")?.values as? [Double])
        #expect(radii.min()! >= 3 && radii.max()! <= 6)
    }

    @Test func tintChangeKeepsLayersAndOnlyDotsCrossfade() {
        let dots = make(.thinkingDots)
        let layers = dots.elementLayers
        dots.configure(kind: .thinkingDots, tint: NotchRGBA(0, 1, 0), audioLevel: nil)
        #expect(dots.elementLayers == layers)
        #expect((dots.elementLayers[0].animation(forKey: "tint.shadowColor") as? CABasicAnimation)?.duration == 0.34)
        #expect(dots.innerElementLayers[0].backgroundColor == NotchRGBA(0, 1, 0).cgColor)

        let bars = make(.speakingBars)
        bars.configure(kind: .speakingBars, tint: NotchRGBA(0, 1, 0), audioLevel: nil)
        #expect(bars.elementLayers[0].animation(forKey: "tint.backgroundColor") == nil)
        #expect(bars.elementLayers[0].backgroundColor == NotchRGBA(0, 1, 0).cgColor)
    }

    @Test func kindChangeRebuilds() {
        let view = make(.speakingBars)
        let old = view.elementLayers
        view.configure(kind: .thinkingDots, tint: NotchRGBA(1, 0, 0), audioLevel: nil)
        #expect(view.elementLayers != old)
        #expect(view.elementLayers.count == 3)
        #expect(old[0].superlayer == nil)
    }
}

@MainActor
@Suite struct CornerGlow {
    private func view(_ presentation: NotchPresentation, edges: NotchGlowEdges = .trailing, reduceMotion: Bool = false) -> NotchCornerGlowLayerView {
        let view = NotchCornerGlowLayerView(frame: CGRect(x: 0, y: 0, width: 366, height: 33))
        view.update(
            NotchCornerGlowConfiguration(presentation: presentation, appearance: .appearance(for: presentation), edges: edges, reduceMotion: reduceMotion),
            animation: nil
        )
        return view
    }

    @Test func rootEdgesAreTrailingOnly() { #expect(NotchLiveEventCornerGlow.rootEdges == .trailing) }

    @Test func layerHierarchy() throws {
        let glow = view(.liveEvent(.activityListening), edges: [.leading, .trailing])
        #expect(glow.cornerLayers.map(\.isLeading) == [true, false])
        let corner = glow.cornerLayers[0]
        #expect(corner.fadeLayer.compositingFilter as? String == "screenBlendMode")
        #expect(corner.pulseLayer.superlayer === corner.fadeLayer)
        #expect(corner.maskedLayer.mask === corner.maskGradientLayer)
        #expect(corner.gradientLayers.count == 3)
        #expect(corner.gradientLayers[0].locations?.map(\.doubleValue) == [0, 0.35, 0.65, 0.85, 1])
        #expect(corner.gradientLayers[0].filters?.count == 1)
        #expect(corner.maskGradientLayer.filters == nil)
        #expect(corner.maskGradientLayer.locations?.count == 8)
        #expect(corner.gradientLayers[2].colors?.count == 5)
        #expect(abs((corner.gradientLayers[2].colors![0] as! CGColor).alpha - 0.9) < 1e-6)
    }

    @Test func clearAppearanceInstallsNothing() {
        let glow = view(.idle)
        #expect(!glow.state.isShowingGlow)
        #expect(glow.cornerLayers[0].fadeLayer.opacity == 0)
    }

    @Test func orbitMotionKeysAndPulse() throws {
        let appearance = NotchGlowAppearance.appearance(for: .liveEvent(.activityThinking))
        let glow = view(.liveEvent(.activityThinking))
        glow.installMotion(appearance, force: true)
        let gradient = glow.cornerLayers[0].gradientLayers[1]
        let primary = try #require(keyframes(gradient, "motion.primary"))
        #expect(primary.values?.count == 65)
        #expect(primary.isAdditive)
        #expect(primary.duration == 11)
        let secondary = try #require(keyframes(gradient, "motion.secondary"))
        #expect(abs(secondary.duration - 11 / 0.27) < 1e-9)
        let pulse = try #require(keyframes(glow.cornerLayers[0].pulseLayer, "pulse"))
        #expect(!pulse.isAdditive)
        #expect(pulse.duration == 5.5)
        #expect(glow.cornerLayers[0].pulseLayer.opacity == 0.92)
    }

    @Test func reinstallAddsSettles() throws {
        let glow = view(.liveEvent(.activitySpeaking))
        glow.installMotion(.appearance(for: .liveEvent(.activitySpeaking)), force: true)
        glow.installMotion(.appearance(for: .liveEvent(.activityListening)), force: true)
        let keys = glow.cornerLayers[0].gradientLayers[0].animationKeys() ?? []
        #expect(keys.contains { $0.hasPrefix("motion.settle.") })
        let key = try #require(keys.first { $0.hasPrefix("motion.settle.") })
        #expect(glow.cornerLayers[0].gradientLayers[0].animation(forKey: key) is CASpringAnimation)
    }

    @Test func layoutUsesGeometry() {
        let glow = view(.liveEvent(.activityListening))
        glow.layoutCorners()
        let corner = glow.cornerLayers[0]
        let expected = NotchGlowGeometry.gradientPoints(index: 0, isLeading: false, size: glow.bounds.size, contentsAreFlipped: corner.maskGradientLayer.contentsAreFlipped())
        #expect(corner.gradientLayers[0].startPoint == expected?.start)
        #expect(corner.gradientLayers[0].frame == glow.bounds)
    }

    @Test func noHitTesting() { #expect(view(.idle).hitTest(.zero) == nil) }
}

@MainActor
@Suite struct RenderLoop {
    @Test func opacityMath() {
        #expect(RenderServerMotionTrack.sineTable.count == 49)
        #expect(RenderServerMotionTrack.opacityValue(minimum: 0, maximum: 1, s: 1) == 1)
        #expect(RenderServerMotionTrack.opacityValue(minimum: 0, maximum: 1, s: -1) == 0)
        #expect(NotchMotionConsumers.introSkillPing.timeOffset == 3.5 * 0.75)
        #expect(NotchMotionConsumers.morningFloating(duration: 3.4)[1].period == 6.8)
    }

    @Test func installAddsKeyedAnimations() throws {
        let view = RenderServerLoopHostView(frame: CGRect(x: 0, y: 0, width: 27, height: 24))
        view.tracks = NotchMotionConsumers.morningFloating(duration: 3)
        view.reinstall(force: true)
        #expect(view.installedAnimationKeys == ["renderServerLoop.0", "renderServerLoop.1"])
        let layer = try #require(view.hostingView.layer)
        let rotation = try #require(keyframes(layer, "renderServerLoop.0"))
        #expect(rotation.isAdditive)
        #expect(rotation.duration == 6)
        #expect(rotation.timeOffset == 4.5)
        let opaque = RenderServerLoopHostView(frame: CGRect(x: 0, y: 0, width: 27, height: 24))
        opaque.tracks = [NotchMotionConsumers.computerMarkAttention]
        opaque.reinstall(force: true)
        let opaqueLayer = try #require(opaque.hostingView.layer)
        let fade = try #require(keyframes(opaqueLayer, "renderServerLoop.0"))
        #expect(!fade.isAdditive)
        #expect(fade.keyPath == "opacity")
    }

    @Test func staticLoopHasNoAnimationsAndNoWindowNoInstall() throws {
        let view = RenderServerLoopHostView(frame: CGRect(x: 0, y: 0, width: 27, height: 24))
        view.tracks = [NotchMotionConsumers.computerMarkAttention]
        view.isStatic = true
        view.reinstall(force: true)
        #expect(view.installedAnimationKeys.isEmpty)
        view.isStatic = false
        view.reinstall()
        #expect(view.installedAnimationKeys.isEmpty)
    }
}

@MainActor
private final class FakeHost: NotchPanelHosting {
    var frame: CGRect
    var isKey = false
    var isVisible = false
    var level = 26
    var isRefusingKey = false { didSet { refusalLog.append(isRefusingKey) } }
    var refusalLog: [Bool] = []
    var behavior: UInt
    var silhouette = CGRect.null
    var madeKey = 0
    let store = NotchPanelViewStore()
    init(frame: CGRect, behavior: UInt) { self.frame = frame; self.behavior = behavior }
    func setEnvelope(_ frame: CGRect) { self.frame = frame }
    func setSilhouetteRect(_ rect: CGRect) { silhouette = rect }
    func setLevel(_ level: Int) { self.level = level }
    func setCollectionBehavior(rawValue: UInt) { behavior = rawValue }
    func makeKeyAndOrderFront() { madeKey += 1; isKey = true; isVisible = true }
    func orderFront() { isVisible = true }
    func orderOut() { isVisible = false }
}

@MainActor
private final class FakeRelease: NotchFocusReleasing {
    var released: [ObjectIdentifier] = []
    var refusedDuringRelease = false
    func release(from host: any NotchPanelHosting) {
        released.append(ObjectIdentifier(host))
        refusedDuringRelease = host.isRefusingKey
        (host as? FakeHost)?.isKey = false
    }
}

@MainActor
@Suite struct Panels {
    private let envelope = CGRect(x: 346, y: 82, width: 820, height: 900)

    private func manager(release: FakeRelease? = nil) -> NotchPanelManager {
        NotchPanelManager(focusRelease: release ?? FakeRelease()) { _, envelope, behavior in FakeHost(frame: envelope, behavior: behavior) }
    }

    @Test func createsOnePanelPerDisplayAndOrdersFront() throws {
        let manager = manager()
        manager.perform(.createPanel(1, envelope: envelope))
        manager.perform(.createPanel(2, envelope: envelope))
        #expect(manager.hosts.count == 2)
        let host = try #require(manager.hosts[1] as? FakeHost)
        #expect(host.isVisible)
        #expect(host.behavior == 1 | 0x8 | 0x100 | 0x40)
        manager.perform(.removePanel(1))
        #expect(manager.hosts[1] == nil)
        #expect(!host.isVisible)
    }

    @Test func routesStateFramesLevels() throws {
        let manager = manager()
        manager.perform(.createPanel(1, envelope: envelope))
        let host = try #require(manager.hosts[1] as? FakeHost)
        let state = NotchPanelViewState(visibleSize: CGSize(width: 366, height: 33), isFloatingSliver: true)
        manager.perform(.publishPanelState(1, state))
        #expect(host.store.state == state)
        manager.perform(.setVisibleSilhouetteRect(1, CGRect(x: 1, y: 2, width: 3, height: 4)))
        #expect(host.silhouette == CGRect(x: 1, y: 2, width: 3, height: 4))
        manager.perform(.setPanelLevel(1, level: 20))
        #expect(host.level == 20)
        manager.perform(.setPanelFrame(1, envelope: .zero))
        #expect(host.frame == .zero)
        manager.perform(.setCollectionBehavior(rawValue: 7))
        #expect(host.behavior == 7)
        manager.perform(.createPanel(2, envelope: envelope))
        #expect((manager.hosts[2] as? FakeHost)?.behavior == 7)
    }

    @Test func pickerYieldHidesAndBlocksFront() throws {
        let manager = manager()
        manager.perform(.createPanel(1, envelope: envelope))
        let host = try #require(manager.hosts[1] as? FakeHost)
        manager.perform(.orderOutAllPanels)
        #expect(!host.isVisible)
        manager.bringToFront()
        #expect(!host.isVisible)
        manager.perform(.createPanel(2, envelope: envelope))
        #expect((manager.hosts[2] as? FakeHost)?.isVisible == false)
        manager.perform(.orderFrontHiddenPanels)
        #expect(host.isVisible)
    }

    @Test func focusReleaseRefusesAllThenClears() throws {
        let release = FakeRelease()
        let manager = manager(release: release)
        manager.perform(.createPanel(1, envelope: envelope))
        manager.perform(.createPanel(2, envelope: envelope))
        let key = try #require(manager.hosts[1] as? FakeHost)
        let other = try #require(manager.hosts[2] as? FakeHost)
        manager.perform(.makeKeyAndOrderFront(1))
        #expect(key.madeKey == 1)
        manager.perform(.releaseKeyboardFocusOnKeyPanels)
        #expect(release.released == [ObjectIdentifier(key)])
        #expect(release.refusedDuringRelease)
        #expect(!key.isRefusingKey && !other.isRefusingKey)
        #expect(other.refusalLog == [true, false])
        manager.perform(.releaseKeyboardFocusOnKeyPanels)
        #expect(release.released.count == 1)
    }

    @Test func unhandledCommandsForward() {
        let manager = manager()
        var seen: [NotchWindowCommand] = []
        manager.onUnhandled = { seen.append($0) }
        manager.perform(.probeOverlayWindows)
        manager.perform(.clearHoverDwell)
        #expect(seen == [.probeOverlayWindows, .clearHoverDwell])
    }

    /// A real, deferred panel that is never ordered front: no window opens.
    @Test func realPanelConfiguration() {
        let store = NotchPanelViewStore()
        let behavior = NotchWindowModel.collectionBehaviorRawValue(keepsVisibleThroughMissionControl: false)
        let host = NotchPanelHost(envelope: envelope, collectionBehaviorRawValue: behavior, store: store, root: { _ in AnyView(Color.clear) }, deferCreation: true)
        let panel = host.panel
        #expect(!panel.isVisible)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.styleMask.contains(.borderless))
        #expect(!panel.isOpaque && !panel.hasShadow && panel.backgroundColor == .clear)
        #expect(panel.level.rawValue == 26)
        #expect(panel.collectionBehavior.rawValue == behavior)
        #expect(!panel.isMovable && !panel.hidesOnDeactivate && panel.isExcludedFromWindowsMenu)
        #expect(panel.appearance?.name == .darkAqua)
        #expect(!panel.canBecomeMain && panel.canBecomeKey)
        host.isRefusingKey = true
        #expect(!panel.canBecomeKey)
        let far = CGRect(x: -5000, y: -5000, width: 10, height: 10)
        #expect(panel.constrainFrameRect(far, to: nil) == far)
        #expect(host.contentView.hostingView === host.hostingView)
        #expect(host.contentView.registeredDraggedTypes.contains(.fileURL))
    }

    @Test func hitTestingFollowsSilhouette() {
        let hosting = NotchHostingView(rootView: AnyView(Color.clear))
        hosting.frame = CGRect(x: 0, y: 0, width: 820, height: 900)
        let content = NotchPanelContentView(frame: hosting.frame)
        content.addSubview(hosting)
        content.hostingView = hosting
        hosting.visibleSilhouetteRectInHostBounds = CGRect(x: 227, y: 867, width: 366, height: 33)
        #expect(hosting.hitTest(CGPoint(x: 10, y: 10)) == nil)
        #expect(content.hitTest(CGPoint(x: 10, y: 10)) == nil)
        #expect(content.hitTest(CGPoint(x: 400, y: 880)) != nil)
        // CGRectContainsPoint: maximum edges are outside.
        #expect(content.hitTest(CGPoint(x: 593, y: 880)) == nil)
        hosting.visibleSilhouetteRectInHostBounds = .zero
        #expect(content.hitTest(CGPoint(x: 10, y: 10)) != nil) // empty defers to super
    }
}

@MainActor
@Suite struct RootTree {
    private func root(_ presentation: NotchPresentation, size: CGSize, hw: CGFloat, floating: Bool = false, external: NotchExternalSurfaces = NotchExternalSurfaces()) -> NotchRootView {
        let model = NotchRootModel()
        model.presentation = presentation
        return NotchRootView(
            panel: NotchPanelViewStore(state: NotchPanelViewState(visibleSize: size, isFloatingSliver: floating)),
            root: model, activity: NotchActivityModel(), notices: NotchNoticeModel(), external: external, hardwareNotchTopInset: hw
        )
    }

    /// `ImageRenderer` skips representables, so this reads the SwiftUI silhouette alone.
    private func alpha(_ view: some View, envelope: CGSize, at point: CGPoint) throws -> CGFloat {
        let renderer = ImageRenderer(content: view.frame(width: envelope.width, height: envelope.height))
        renderer.scale = 1
        renderer.isOpaque = false
        let image = try #require(renderer.cgImage)
        let rep = NSBitmapImageRep(cgImage: image)
        return try #require(rep.colorAt(x: Int(point.x), y: Int(point.y))).alphaComponent
    }

    @Test func silhouetteSitsTopCenterInTheEnvelopeWithConcaveShoulders() throws {
        let view = root(.idle, size: CGSize(width: 206, height: 33), hw: 32)
        let envelope = CGSize(width: 820, height: 900)
        let left = (820.0 - 206) / 2
        #expect(try alpha(view, envelope: envelope, at: CGPoint(x: 410, y: 16)) == 1)
        #expect(try alpha(view, envelope: envelope, at: CGPoint(x: 410, y: 40)) == 0)
        #expect(try alpha(view, envelope: envelope, at: CGPoint(x: 100, y: 5)) == 0)
        // The 10 pt shoulder: outside the body below the flare.
        #expect(try alpha(view, envelope: envelope, at: CGPoint(x: left + 5, y: 20)) == 0)
        #expect(try alpha(view, envelope: envelope, at: CGPoint(x: left + 12, y: 16)) == 1)
    }

    @Test func floatingSliverHasGapAndTranslucentFill() throws {
        let view = root(.idle, size: CGSize(width: 60, height: 8), hw: 0, floating: true)
        let envelope = CGSize(width: 820, height: 900)
        #expect(try alpha(view, envelope: envelope, at: CGPoint(x: 410, y: 1)) == 0) // 4 pt gap
        // ImageRenderer paints its opaque placeholder for the glow representable, so the fill is checked by value.
        #expect(NotchRootView.bodyFillOpacity(isFloatingSliver: true) == 0.22)
        #expect(NotchRootView.bodyFillOpacity(isFloatingSliver: false) == 1)
        #expect(NotchRootView.topGap(isFloatingSliver: true, presentation: .idle) == 4)
        #expect(NotchRootView.topGap(isFloatingSliver: true, presentation: .textInput) == 0)
        #expect(NotchRootView.topGap(isFloatingSliver: false, presentation: .idle) == 0)
    }

    @Test func shapeChoiceDrawsTheCoreOutline() {
        let rect = CGRect(x: 0, y: 0, width: 366, height: 33)
        let choice = NotchShapeChoice.silhouette(top: 10, bottom: 18)
        #expect(NotchRootView.shape(for: choice).path(in: rect).cgPath.boundingBoxOfPath == choice.path(in: rect).cgPath.boundingBoxOfPath)
        #expect(NotchRootView.shape(for: choice).path(in: rect).contains(CGPoint(x: 183, y: 10)))
        #expect(!NotchRootView.shape(for: choice).path(in: rect).contains(CGPoint(x: 3, y: 25)))
        let pill = NotchShapeChoice.pill(top: 14, bottom: 14, topConcavity: 0)
        #expect(NotchRootView.shape(for: pill).path(in: rect).contains(CGPoint(x: 183, y: 1)))
    }

    @Test func activityPhasesShareIdentityOtherSurfacesDoNot() {
        #expect(NotchRootView.identity(of: .activity(.listening)) == NotchRootView.identity(of: .activity(.thinking)))
        #expect(NotchRootView.identity(of: .activity(.listening)) != NotchRootView.identity(of: .restingMark))
        #expect(NotchRootView.identity(of: .textInput) != NotchRootView.identity(of: .textResponse))
    }

    @Test func glowTintReadsLeadingTaskOnlyForAgentCases() {
        let model = NotchRootModel()
        model.leadingTaskTint = NotchRGBA(0, 1, 0)
        #expect(model.glowTint(for: .liveEvent(.activityThinking)) == NotchRGBA(0, 1, 0))
        #expect(model.glowTint(for: .liveEvent(.activityListening)) == nil)
        #expect(model.glowTint(for: .idle) == nil)
    }

    @Test func routesExternalSurfacesWithAvailableWidth() {
        var widths: [CGFloat] = []
        var kinds: [NotchSurfaceKind] = []
        var external = NotchExternalSurfaces()
        external.textInput = { widths.append($0.availableWidth); return AnyView(Color.red) }
        external.other = { kind, _ in kinds.append(kind); return AnyView(Color.red) }
        layout(root(.textInput, size: CGSize(width: 426, height: 94), hw: 32, external: external))
        #expect(widths.contains(390))
        layout(root(.liveEvent(.morningSuggestions), size: CGSize(width: 440, height: 124), hw: 32, external: external))
        #expect(kinds.contains(.morningSuggestions))
    }

    private func layout(_ view: some View) {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = CGRect(x: 0, y: 0, width: 820, height: 900)
        hosting.layoutSubtreeIfNeeded()
    }

    /// Smoke: every surface this package draws lays out, with no window.
    @Test(arguments: [
        NotchPresentation.idle, .onboardingPinned, .textInput, .textResponse, .agentPeek,
        .liveEvent(.activityListening), .liveEvent(.activityThinking), .liveEvent(.activitySpeaking), .liveEvent(.dockedIdle),
        .liveEvent(.activityCustomStatus(label: "Searching the web…")), .liveEvent(.dictation(label: "Dictating", isRecording: true)),
        .liveEvent(.agentMultiActivity(longestLabel: "x", count: 2)), .liveEvent(.agentTask), .liveEvent(.restingMark(isCursorDocked: false)),
        .liveEvent(.handoffSent(targetDisplayName: "Notes")), .liveEvent(.handoffQueued(count: 2)),
        .liveEvent(.dictionaryWordLearned(word: "Helpii")), .liveEvent(.dictationCopiedToClipboard(title: "Copied to your clipboard")),
        .liveEvent(.microphoneTrouble(title: "AirPods isn't sending audio", subtitle: "No sound is reaching HeyHelpii from your mic", showsSettingsAction: true)),
        .liveEvent(.meetingCountdown(title: "Standup", startsAt: Date(timeIntervalSince1970: 0), hasJoinAction: true)),
        .liveEvent(.introSkillPing),
    ])
    func everySurfaceLaysOut(presentation: NotchPresentation) {
        layout(root(presentation, size: CGSize(width: 560, height: 110), hw: 32))
    }
}

@MainActor
@Suite struct SmallPieces {
    @Test func readAloudCopy() {
        #expect(NotchLibraryModeSwitchView.tooltipCopy(isOn: true) == "Reads answers aloud. Click to turn off.")
        #expect(NotchLibraryModeSwitchView.tooltipCopy(isOn: false) == "Click to read answers aloud.")
        #expect(NotchLibraryModeSwitchView.glyphColor(isOn: true, isHovered: false) == Color(white: 0).opacity(0.82))
        #expect(NotchLibraryModeSwitchView.glyphColor(isOn: false, isHovered: true) == Color(white: 1).opacity(0.75))
        #expect(NotchLibraryModeSwitchView.glyphColor(isOn: false, isHovered: false) == Color(white: 1).opacity(0.5))
    }

    @Test func rotationAdvancesOnlyWithSeveralTasks() {
        let model = NotchActivityModel()
        model.runningTasks = [NotchLeadingTask(seed: "a", title: "A")]
        #expect(!model.advanceRotationIfDue(elapsed: 100))
        model.runningTasks.append(NotchLeadingTask(seed: "b", title: "B"))
        #expect(model.advanceRotationIfDue(elapsed: 100))
        #expect(model.rotation.cursorIndex == 1)
        #expect(!model.advanceRotationIfDue(elapsed: 104))
        #expect(abs(model.rotationSleep(elapsed: 104) - 1.002) < 1e-9)
        model.runningTasks.removeLast()
        model.runningCountChanged()
        #expect(model.rotation.cursorIndex == 0)
    }

    @Test func curvesBridge() {
        #expect(NotchAnimationCurve.easeOut(duration: 0.1).settlingDuration == 0.1)
        #expect(CoreCurves.expand.settlingDuration > 0.42)
        let spring = CoreCurves.expand.caAnimation(keyPath: "opacity") as? CASpringAnimation
        #expect(abs((spring?.stiffness ?? 0) - pow(2 * .pi / 0.42, 2)) < 1e-6)
        #expect(spring?.mass == 1)
        #expect(CoreCurves.emphasized(duration: 0.34).caAnimation(keyPath: "x")?.duration == 0.34)
        #expect(NotchRootView.anyTransition(.none) is AnyTransition)
    }

    @Test func noticePlacement() {
        #expect(NotchNoticePlacement.closeTopPadding(top: 32, isClipboard: false) == 2)
        #expect(NotchNoticePlacement.closeTopPadding(top: 0, isClipboard: true) == 8)
    }

    @Test func textMeasuringUsesSystemFonts() {
        let measuring = NotchAppKitTextMeasuring()
        #expect(measuring.compactLabelWidth("Listening") > 40)
        #expect(measuring.defaultLineHeight(of: .composer) > 13)
        #expect(measuring.metrics(of: .updateCardBody).ascender > 0)
    }

    @Test func screenDescriptionComesFromNSScreen() throws {
        guard let screen = NSScreen.screens.first else { return }
        let description = try #require(NotchScreenDescription(screen: screen))
        #expect(description.frame == screen.frame)
    }

    @Test func driverAppliesPlans() {
        final class Pointer: NotchPointerEventSource {
            var started = false
            func start(minimumInterval: TimeInterval, handler: @escaping () -> Void) { started = minimumInterval == 0.05 }
            func stop() { started = false }
        }
        let pointer = Pointer()
        var scheduler = NotchHoverTickScheduler()
        let plan = scheduler.reschedule(housekeepingInterval: 0.15, nextDeadline: referenceNow.addingTimeInterval(100), now: referenceNow)
        let driver = NotchHoverTickDriver(pointer: pointer, tick: { plan }, deadlineFired: {})
        driver.start()
        #expect(pointer.started)
        #expect(driver.housekeepingTimer?.timeInterval == 0.15)
        #expect(abs((driver.housekeepingTimer?.tolerance ?? 0) - 0.015) < 1e-9)
        #expect(driver.deadlineTimer != nil)
        driver.apply(scheduler.reschedule(housekeepingInterval: 0.15, nextDeadline: nil, now: referenceNow))
        #expect(driver.deadlineTimer == nil)
        driver.stop()
        #expect(driver.housekeepingTimer == nil)
        #expect(!pointer.started)
    }
}

struct NotchAgentLabelDefaultTests {
    @Test func agentLabelsAreOffWithNothingSaved() {
        #expect(NotchActivitySurface.showAgentLabelsDefault == false)
        #expect(NotchPreferences(lookup: { _ in false }).showAgentLabels == NotchActivitySurface.showAgentLabelsDefault)
    }

    @Test func theTourCloseRingStartsOncePerArming() {
        let armed = Date(timeIntervalSinceReferenceDate: 100)
        #expect(!NotchTutorialComposerCloseButton.startsRing(armedAt: nil, startedFor: nil))
        #expect(NotchTutorialComposerCloseButton.startsRing(armedAt: armed, startedFor: nil))
        #expect(!NotchTutorialComposerCloseButton.startsRing(armedAt: armed, startedFor: armed))
        #expect(!NotchTutorialComposerCloseButton.startsRing(armedAt: nil, startedFor: armed))
        #expect(NotchTutorialComposerCloseButton.startsRing(armedAt: armed.addingTimeInterval(5), startedFor: armed))
        #expect(NotchRootLayout.tutorialComposerCountdownSeconds == 3)
    }
}
