import AppKit

/// Borderless non-activating panel of the flight.
final class HeyHelpiiFlightPanel: NSPanel {
    static func make(frame: CGRect) -> HeyHelpiiFlightPanel {
        let panel = HeyHelpiiFlightPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.level = NSWindow.Level(rawValue: HeyHelpiiOpeningFlightTimeline.panelLevel)
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        return panel
    }
}

/// The timeline is `HeyHelpiiOpeningFlightTimeline`.
@MainActor
final class HeyHelpiiOpeningFlight {
    /// Global flag read by the widening rule.
    private(set) static var inProgress = false

    private let geometry: HeyHelpiiOpeningFlightGeometry
    private let cornerRadius: CGFloat
    private let hostingView: NSView
    private var panel: HeyHelpiiFlightPanel?

    init(source: CGRect, target: CGRect, screen: NSScreen, hostingView: NSView) {
        let left = screen.auxiliaryTopLeftArea?.width
        let right = screen.auxiliaryTopRightArea?.width
        let notch = HeyHelpiiOpeningFlightGeometry.notchSize(
            screenWidth: screen.frame.width,
            auxiliaryLeftWidth: left,
            auxiliaryRightWidth: right,
            safeAreaTop: screen.safeAreaInsets.top
        )
        geometry = HeyHelpiiOpeningFlightGeometry(source: source, target: target, notchSize: notch)
        cornerRadius = HeyHelpiiOpeningFlightGeometry.targetCornerRadius(osMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
        self.hostingView = hostingView
    }

    /// Paths in panel space: start `(A, 0, 22)`, fold `(C, 0, C.h/2)`, target `(B, r, r)`.
    static func shapePaths(geometry: HeyHelpiiOpeningFlightGeometry, radius: CGFloat) -> (start: CGPath, fold: CGPath, target: CGPath) {
        let a = geometry.inPanel(geometry.source)
        let c = geometry.inPanel(geometry.pill)
        let b = geometry.inPanel(geometry.target)
        return (
            HeyHelpiiFlightPath.make(rect: a, topRadius: 0, bottomRadius: 22),
            HeyHelpiiFlightPath.make(rect: c, topRadius: 0, bottomRadius: c.height / 2),
            HeyHelpiiFlightPath.make(rect: b, topRadius: radius, bottomRadius: radius)
        )
    }

    /// Mask paths in host space: from `(C - B.origin, 0, h/2)` to `(host bounds, r, r)`.
    static func maskPaths(geometry: HeyHelpiiOpeningFlightGeometry, radius: CGFloat) -> (from: CGPath, to: CGPath) {
        let pill = geometry.pill.offsetBy(dx: -geometry.target.minX, dy: -geometry.target.minY)
        let host = CGRect(origin: .zero, size: geometry.target.size)
        return (
            HeyHelpiiFlightPath.make(rect: pill, topRadius: 0, bottomRadius: pill.height / 2),
            HeyHelpiiFlightPath.make(rect: host, topRadius: radius, bottomRadius: radius)
        )
    }

    static func springA() -> CASpringAnimation {
        let spring = CASpringAnimation()
        spring.mass = 1
        spring.stiffness = HeyHelpiiOpeningFlightTimeline.springAStiffness
        spring.damping = HeyHelpiiOpeningFlightTimeline.springADamping
        spring.initialVelocity = 0
        spring.duration = min(spring.settlingDuration, HeyHelpiiOpeningFlightTimeline.springAMaxDuration)
        return spring
    }

    static func springB() -> CASpringAnimation {
        let spring = CASpringAnimation()
        spring.mass = 1
        spring.stiffness = HeyHelpiiOpeningFlightTimeline.springBStiffness
        spring.damping = HeyHelpiiOpeningFlightTimeline.springBDamping
        spring.initialVelocity = 0
        spring.duration = min(spring.settlingDuration, HeyHelpiiOpeningFlightTimeline.springBMaxDuration)
        return spring
    }

    /// One animation object per table step, with its begin time relative to `t0`.
    static func animation(for step: HeyHelpiiOpeningFlightTimeline.Step, from: Any?, to: Any?, t0: CFTimeInterval) -> CAAnimation {
        let animation: CABasicAnimation
        switch step.curve {
        case .springA: animation = springA()
        case .springB: animation = springB()
        default: animation = CABasicAnimation()
        }
        animation.keyPath = step.keyPath
        animation.fromValue = from
        animation.toValue = to
        animation.beginTime = t0 + step.begin
        if let duration = step.duration { animation.duration = duration }
        switch step.curve {
        case .easeOut: animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        case .easeInEaseOut: animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        case .bezier(let a, let b, let c, let d): animation.timingFunction = CAMediaTimingFunction(controlPoints: a, b, c, d)
        default: break
        }
        switch (step.target, step.key) {
        case (.shape, "fold"), (.shape, "bloom"):
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
        case (.shape, "cover"):
            break
        default:
            animation.fillMode = .backwards
        }
        return animation
    }

    func run(handoff: @escaping @MainActor () -> Void) {
        let panel = HeyHelpiiFlightPanel.make(frame: geometry.panelFrame)
        self.panel = panel
        let content = NSView(frame: CGRect(origin: .zero, size: geometry.panelFrame.size))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = content

        let host = NSView(frame: geometry.inPanel(geometry.target))
        host.wantsLayer = true
        hostingView.frame = host.bounds
        hostingView.autoresizingMask = [.width, .height]
        host.addSubview(hostingView)

        guard let hostLayer = host.layer, let rootLayer = content.layer else {
            handoff()
            return
        }
        Self.inProgress = true

        let paths = Self.shapePaths(geometry: geometry, radius: cornerRadius)
        let maskPaths = Self.maskPaths(geometry: geometry, radius: cornerRadius)
        let shape = CAShapeLayer()
        shape.frame = rootLayer.bounds
        shape.path = paths.target
        let warm = HomeSpaceWindowColors.flightBackground()
        shape.fillColor = warm
        shape.shadowColor = NSColor.black.cgColor
        shape.shadowRadius = HeyHelpiiOpeningFlightTimeline.shadowRadius
        shape.shadowOffset = HeyHelpiiOpeningFlightTimeline.shadowOffset
        shape.shadowPath = paths.target
        shape.shadowOpacity = HeyHelpiiOpeningFlightTimeline.shadowOpacity
        rootLayer.addSublayer(shape)
        content.addSubview(host)

        let mask = CAShapeLayer()
        mask.frame = hostLayer.bounds
        mask.fillColor = NSColor.black.cgColor
        mask.path = maskPaths.to
        hostLayer.mask = mask
        hostLayer.opacity = 1

        let t0 = CACurrentMediaTime()
        let black = NSColor.black.cgColor
        let scale = HeyHelpiiOpeningFlightTimeline.settleStartScale
        let offset = HeyHelpiiOpeningFlightTimeline.settleTranslation(bounds: hostLayer.bounds, position: .zero, scale: scale)
        var settle = CATransform3DMakeTranslation(offset.x, offset.y, 0)
        settle = CATransform3DScale(settle, scale, scale, 1)

        panel.orderFrontRegardless()

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { self?.finish(host: host, handoff: handoff) }
        }
        for step in HeyHelpiiOpeningFlightTimeline.steps {
            let values: (Any?, Any?, CALayer)
            switch (step.target, step.key) {
            case (.shape, "cover"): values = (0, 1, shape)
            case (.shape, "fold"): values = (paths.start, paths.fold, shape)
            case (.shape, "bloom"): values = (paths.fold, paths.target, shape)
            case (.shape, "shadowBloom"): values = (paths.fold, paths.target, shape)
            case (.shape, "shadowIn"): values = (0, HeyHelpiiOpeningFlightTimeline.shadowOpacity, shape)
            case (.shape, "warm"): values = (black, warm, shape)
            case (.mask, _): values = (maskPaths.from, maskPaths.to, mask)
            case (.host, "fadeIn"): values = (0, 1, hostLayer)
            case (.host, "settle"): values = (NSValue(caTransform3D: settle), NSValue(caTransform3D: CATransform3DIdentity), hostLayer)
            default: continue
            }
            values.2.add(Self.animation(for: step, from: values.0, to: values.1, t0: t0), forKey: step.key)
        }
        CATransaction.commit()
    }

    private func finish(host: NSView, handoff: @MainActor () -> Void) {
        Self.inProgress = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds), let layer = panel?.contentView?.layer {
            host.cacheDisplay(in: host.bounds, to: rep)
            let frozen = CALayer()
            frozen.frame = host.frame
            frozen.contents = rep.cgImage
            frozen.contentsGravity = .resize
            frozen.contentsScale = panel?.backingScaleFactor ?? 2
            frozen.zPosition = 10
            layer.addSublayer(frozen)
        }
        CATransaction.commit()
        hostingView.removeFromSuperview()
        handoff()
        let panel = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + HeyHelpiiOpeningFlightTimeline.handoffFadeDelay) {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = HeyHelpiiOpeningFlightTimeline.handoffFadeDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel?.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated {
                    panel?.orderOut(nil)
                    panel?.contentView = nil
                }
            })
        }
    }
}
