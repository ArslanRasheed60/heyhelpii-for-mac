import AppKit
import QuartzCore
import SwiftUI

public extension PortraitDependencies {
    static let live = PortraitDependencies(
        now: { CACurrentMediaTime() },
        random: { Double.random(in: $0) },
        sleep: { try await Task.sleep(for: .seconds($0)) }
    )
}

/// The rig in a SwiftUI view. Every visible character goes through this.
public struct HelpiiInteractivePortrait: NSViewRepresentable {
    public var expression: HelpiiPortraitExpression
    public var hairstyle: HelpiiPortraitHairstyle
    public var colorway: HelpiiPortraitColorway
    public var reaction: HelpiiPortraitReaction
    public var motionEnabled: Bool
    public var reactionID: Int
    public var framing: HelpiiPortraitFraming
    public var animatesWhileIdle: Bool
    public var tracksPointer: Bool
    public var handlesClicks: Bool
    public var gazeTarget: CGPoint?
    public var blinkOverride: Bool?
    public var blinksOnPointerEntry: Bool
    public var showsAvatarBackground: Bool
    public var appearance: HelpiiPortraitAppearance?
    public var dependencies: PortraitDependencies

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        expression: HelpiiPortraitExpression,
        hairstyle: HelpiiPortraitHairstyle = .bob,
        colorway: HelpiiPortraitColorway = .blue,
        reaction: HelpiiPortraitReaction = .wave,
        motionEnabled: Bool = true,
        reactionID: Int = 0,
        framing: HelpiiPortraitFraming = .faceOnly,
        animatesWhileIdle: Bool = true,
        tracksPointer: Bool = true,
        handlesClicks: Bool = true,
        gazeTarget: CGPoint? = nil,
        blinkOverride: Bool? = nil,
        blinksOnPointerEntry: Bool = true,
        showsAvatarBackground: Bool = true,
        appearance: HelpiiPortraitAppearance? = nil,
        dependencies: PortraitDependencies = .live
    ) {
        self.expression = expression
        self.hairstyle = hairstyle
        self.colorway = colorway
        self.reaction = reaction
        self.motionEnabled = motionEnabled
        self.reactionID = reactionID
        self.framing = framing
        self.animatesWhileIdle = animatesWhileIdle
        self.tracksPointer = tracksPointer
        self.handlesClicks = handlesClicks
        self.gazeTarget = gazeTarget
        self.blinkOverride = blinkOverride
        self.blinksOnPointerEntry = blinksOnPointerEntry
        self.showsAvatarBackground = showsAvatarBackground
        self.appearance = appearance
        self.dependencies = dependencies
    }

    private var resolvedAppearance: HelpiiPortraitAppearance {
        appearance ?? HelpiiPortraitAppearance(hairstyle: hairstyle, colorway: colorway)
    }

    public func makeNSView(context: Context) -> PortraitView {
        PortraitView(frame: .zero, appearance: resolvedAppearance, framing: framing, dependencies: dependencies)
    }

    public func updateNSView(_ view: PortraitView, context: Context) {
        view.configure(PortraitView.Configuration(
            expression: expression,
            appearance: resolvedAppearance,
            motionEnabled: motionEnabled && !reduceMotion,
            reaction: reaction,
            reactionID: reactionID,
            framing: framing,
            animatesWhileIdle: animatesWhileIdle,
            tracksPointer: tracksPointer,
            handlesClicks: handlesClicks,
            gazeTarget: gazeTarget,
            blinkOverride: blinkOverride,
            blinksOnPointerEntry: blinksOnPointerEntry,
            showsAvatarBackground: showsAvatarBackground
        ))
    }
}

/// Hosts the rig, gates all motion on visibility and turns pointer events into gaze and reactions.
public final class PortraitView: NSView {
    public struct Configuration: Equatable {
        public var expression: HelpiiPortraitExpression
        public var appearance: HelpiiPortraitAppearance
        public var motionEnabled: Bool
        public var reaction: HelpiiPortraitReaction
        public var reactionID: Int
        public var framing: HelpiiPortraitFraming
        public var animatesWhileIdle: Bool
        public var tracksPointer: Bool
        public var handlesClicks: Bool
        public var gazeTarget: CGPoint?
        public var blinkOverride: Bool?
        public var blinksOnPointerEntry: Bool
        public var showsAvatarBackground: Bool

        public init(
            expression: HelpiiPortraitExpression,
            appearance: HelpiiPortraitAppearance,
            motionEnabled: Bool,
            reaction: HelpiiPortraitReaction,
            reactionID: Int,
            framing: HelpiiPortraitFraming,
            animatesWhileIdle: Bool,
            tracksPointer: Bool,
            handlesClicks: Bool,
            gazeTarget: CGPoint?,
            blinkOverride: Bool?,
            blinksOnPointerEntry: Bool,
            showsAvatarBackground: Bool
        ) {
            self.expression = expression
            self.appearance = appearance
            self.motionEnabled = motionEnabled
            self.reaction = reaction
            self.reactionID = reactionID
            self.framing = framing
            self.animatesWhileIdle = animatesWhileIdle
            self.tracksPointer = tracksPointer
            self.handlesClicks = handlesClicks
            self.gazeTarget = gazeTarget
            self.blinkOverride = blinkOverride
            self.blinksOnPointerEntry = blinksOnPointerEntry
            self.showsAvatarBackground = showsAvatarBackground
        }
    }

    public let rig: HelpiiPortraitRig
    let avatarMask = CAShapeLayer()
    let avatarBackground = CAShapeLayer()

    private(set) var expression: HelpiiPortraitExpression = .curious
    private(set) var framing: HelpiiPortraitFraming
    private(set) var motionEnabled = false
    private var animatesWhileIdle = false
    private var tracksPointer = true
    private var handlesClicks = true
    private var gazeTarget: CGPoint?
    private var blinkOverride: Bool?
    private var blinksOnPointerEntry = true
    private var activityIsRunning = false
    private var reactionDelivery = HelpiiPortraitReactionDelivery()
    private(set) var isPointerInside = false
    private var isScrolling = false
    private var idleTask: Task<Void, Never>?
    private var windowObservers: [NSObjectProtocol] = []
    private var scrollObservers: [NSObjectProtocol] = []
    private var windowObservationID = UUID()
    private var scrollObservationID = UUID()
    private weak var observedScrollView: NSScrollView?
    private var pointerTracking: NSTrackingArea?
    private var lastConfiguration: Configuration?
    private var lastLayoutSize: CGSize?
    private let dependencies: PortraitDependencies

    public init(
        frame: NSRect,
        appearance: HelpiiPortraitAppearance,
        framing: HelpiiPortraitFraming,
        dependencies: PortraitDependencies = .live
    ) {
        rig = HelpiiPortraitRig(appearance: appearance, framing: framing)
        self.framing = framing
        self.dependencies = dependencies
        super.init(frame: frame)
        wantsLayer = true
        avatarBackground.fillColor = appearance.backgroundPaint.cgColor
        avatarBackground.isHidden = true
        layer?.addSublayer(avatarBackground)
        layer?.addSublayer(rig.root)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        idleTask?.cancel()
        let center = NotificationCenter.default
        windowObservers.forEach(center.removeObserver)
        scrollObservers.forEach(center.removeObserver)
    }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { false }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        handlesClicks && motionEnabled ? super.hitTest(point) : nil
    }

    // MARK: Configuration

    /// Applies new inputs. Identical inputs return at once.
    public func configure(_ configuration: Configuration) {
        if configuration == lastConfiguration { return }
        lastConfiguration = configuration

        let expressionChanged = expression != configuration.expression
        let trackingChanged = motionEnabled != configuration.motionEnabled || tracksPointer != configuration.tracksPointer
        let idleChanged = animatesWhileIdle != configuration.animatesWhileIdle
        let framingChanged = framing != configuration.framing
        let gazeChanged = gazeTarget != configuration.gazeTarget
        let gazeJustSet = gazeTarget == nil && configuration.gazeTarget != nil
        let blinkChanged = blinkOverride != configuration.blinkOverride

        expression = configuration.expression
        motionEnabled = configuration.motionEnabled
        framing = configuration.framing
        animatesWhileIdle = configuration.animatesWhileIdle
        tracksPointer = configuration.tracksPointer
        handlesClicks = configuration.handlesClicks
        gazeTarget = configuration.gazeTarget
        blinkOverride = configuration.blinkOverride
        blinksOnPointerEntry = configuration.blinksOnPointerEntry

        if trackingChanged { updateTrackingAreas() }

        let paletteChanged = rig.setAppearance(configuration.appearance)
        let wantsBackground = configuration.framing == .faceOnly && configuration.showsAvatarBackground
        rig.setAvatarBackgroundVisible(wantsBackground)

        PortraitAnimator.withoutActions {
            avatarBackground.isHidden = !wantsBackground
            layer?.mask = avatarBackground.isHidden ? nil : avatarMask
            if paletteChanged {
                avatarBackground.fillColor = configuration.appearance.backgroundPaint.cgColor
            }
        }
        if paletteChanged { applyContentsScale() }
        if paletteChanged || framingChanged { needsLayout = true }

        reconfigureActivity(force: paletteChanged || idleChanged)

        if expressionChanged { rig.apply(expression, animated: isActive) }

        if gazeChanged || expressionChanged {
            if let gazeTarget {
                rig.setGaze(gazeTarget, animated: isActive)
            } else if !isPointerInside {
                rig.setGaze(expression.restingGaze, animated: isActive)
            }
        }

        if isActive {
            let blinkRequested = blinkChanged && blinkOverride == true
            let followsExternalGaze = gazeJustSet && blinkOverride == nil && blinksOnPointerEntry
            if blinkRequested || followsExternalGaze { rig.blink() }
        }

        reactionDelivery.update(
            reactionID: configuration.reactionID,
            reaction: configuration.reaction,
            motionEnabled: motionEnabled,
            now: dependencies.now()
        )
        playPendingReaction()

        setAccessibilityElement(handlesClicks)
        setAccessibilityRole(handlesClicks ? .button : .image)
        setAccessibilityEnabled(motionEnabled)
        setAccessibilityLabel(configuration.appearance.accessibilityLabel)
        setAccessibilityValue(expression.accessibilityValue)
        setAccessibilityHelp(handlesClicks ? PortraitInteraction.accessibilityHelp : nil)
    }

    public var isActive: Bool {
        guard let window else { return false }
        return PortraitInteraction.isActive(
            motionEnabled: motionEnabled,
            isScrolling: isScrolling,
            windowIsVisible: window.isVisible,
            windowIsOccluded: !window.occlusionState.contains(.visible),
            isHiddenOrHasHiddenAncestor: isHiddenOrHasHiddenAncestor,
            visibleRectIsEmpty: visibleRect.isEmpty
        )
    }

    private func playPendingReaction() {
        let reaction = reactionDelivery.take(isActive: isActive, motionEnabled: motionEnabled, now: dependencies.now())
        if let reaction { rig.play(reaction) }
    }

    /// Starts or stops idle life when activity changed.
    private func reconfigureActivity(force: Bool = false) {
        let active = isActive
        guard force || active != activityIsRunning else {
            playPendingReaction()
            return
        }
        activityIsRunning = active
        idleTask?.cancel()
        idleTask = nil
        rig.stopAllAnimations()
        rig.apply(expression, animated: false)

        guard active else {
            isPointerInside = false
            rig.setGaze(expression.restingGaze, animated: false)
            playPendingReaction()
            return
        }
        rig.setGaze(gazeTarget ?? expression.restingGaze, animated: false)
        if animatesWhileIdle {
            rig.startBreathing()
            startIdleTask()
        }
        playPendingReaction()
    }

    private func startIdleTask() {
        let dependencies = dependencies
        idleTask = Task { @MainActor [weak self] in
            do {
                try await dependencies.sleep(dependencies.random(PortraitInteraction.firstIdleDelay))
                while !Task.isCancelled {
                    self?.idleTick()
                    try await dependencies.sleep(dependencies.random(PortraitInteraction.repeatIdleDelay))
                }
            } catch {
                return
            }
        }
    }

    func idleTick() {
        guard isActive else {
            reconfigureActivity()
            return
        }
        guard blinkOverride == nil else { return }
        if PortraitInteraction.idleTickBlinks(expression: expression) { rig.blink() }
        if !isPointerInside, gazeTarget == nil {
            let resting = expression.restingGaze
            let glance = CGPoint(
                x: resting.x + dependencies.random(PortraitInteraction.idleGlanceX),
                y: resting.y + dependencies.random(PortraitInteraction.idleGlanceY)
            )
            rig.setGaze(glance, animated: true)
        }
    }

    // MARK: Layout and lifecycle

    public override func layout() {
        super.layout()
        rig.layout(in: bounds.size, framing: framing)
        if bounds.size != lastLayoutSize {
            lastLayoutSize = bounds.size
            let side = min(bounds.width, bounds.height)
            let circle = CGPath(
                ellipseIn: CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side),
                transform: nil
            )
            PortraitAnimator.withoutActions {
                avatarMask.path = circle
                avatarBackground.path = circle
            }
        }
        observeEnclosingScrollView()
        reconfigureActivity()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers.removeAll()
        let generation = UUID()
        windowObservationID = generation
        if let window {
            windowObservers.append(NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.windowObservationID == generation else { return }
                    self.reconfigureActivity()
                }
            })
        }
        observeEnclosingScrollView()
        applyContentsScale()
        reconfigureActivity()
    }

    public override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        observeEnclosingScrollView()
        reconfigureActivity()
    }

    public override func viewDidHide() {
        super.viewDidHide()
        reconfigureActivity()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        reconfigureActivity()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyContentsScale()
    }

    /// Backing scale, 2 when off screen.
    private func applyContentsScale() {
        let scale = window?.backingScaleFactor ?? 2
        func apply(to layer: CALayer) {
            layer.contentsScale = scale
            layer.sublayers?.forEach(apply)
        }
        PortraitAnimator.withoutActions {
            apply(to: rig.root)
            avatarMask.contentsScale = scale
            avatarBackground.contentsScale = scale
        }
    }

    /// Pauses idle life during live scroll and rechecks visibility as content moves.
    private func observeEnclosingScrollView() {
        let scrollView = window == nil ? nil : enclosingScrollView
        guard scrollView !== observedScrollView || (scrollView == nil && !scrollObservers.isEmpty) else { return }
        let center = NotificationCenter.default
        scrollObservers.forEach(center.removeObserver)
        scrollObservers.removeAll()
        let generation = UUID()
        scrollObservationID = generation
        observedScrollView = scrollView
        isScrolling = false
        guard let scrollView else { return }

        scrollObservers.append(center.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.scrollObservationID == generation else { return }
                self.reconfigureActivity()
            }
        })
        for (name, scrolling) in [
            (NSScrollView.willStartLiveScrollNotification, true),
            (NSScrollView.didEndLiveScrollNotification, false),
        ] {
            scrollObservers.append(center.addObserver(forName: name, object: scrollView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.scrollObservationID == generation else { return }
                    self.isScrolling = scrolling
                    self.reconfigureActivity()
                }
            })
        }
    }

    // MARK: Pointer

    /// Only when motion is on and the view tracks the pointer.
    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerTracking { removeTrackingArea(pointerTracking) }
        pointerTracking = nil
        if motionEnabled, tracksPointer {
            let area = NSTrackingArea(
                rect: .zero,
                options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            pointerTracking = area
        }
        reconfigureActivity()
    }

    private func rigPoint(for event: NSEvent) -> CGPoint {
        PortraitFaceGeometry.rigPoint(
            forViewPoint: convert(event.locationInWindow, from: nil),
            viewSize: bounds.size,
            framing: framing,
            pack: rig.pack
        )
    }

    private func followPointer(_ event: NSEvent) {
        guard isActive, gazeTarget == nil, expression != .sleepy else { return }
        isPointerInside = true
        reconfigureActivity()
        rig.setGaze(PortraitFaceGeometry.gaze(forRigPoint: rigPoint(for: event)), animated: true)
    }

    public override func mouseEntered(with event: NSEvent) {
        guard isActive else { return }
        isPointerInside = true
        reconfigureActivity()
        if blinksOnPointerEntry, blinkOverride == nil { rig.blink() }
        followPointer(event)
    }

    public override func mouseMoved(with event: NSEvent) {
        followPointer(event)
    }

    public override func mouseDragged(with event: NSEvent) {
        followPointer(event)
    }

    public override func mouseExited(with event: NSEvent) {
        isPointerInside = false
        rig.setGaze(gazeTarget ?? expression.restingGaze, animated: isActive)
        reconfigureActivity()
    }

    public override func mouseDown(with event: NSEvent) {
        let reaction = PortraitInteraction.reaction(clickCount: event.clickCount, framing: framing, rigY: rigPoint(for: event).y)
        if isActive { rig.play(reaction) }
    }

    public override func accessibilityPerformPress() -> Bool {
        guard handlesClicks, isActive else { return false }
        rig.play(.wave)
        return true
    }
}
