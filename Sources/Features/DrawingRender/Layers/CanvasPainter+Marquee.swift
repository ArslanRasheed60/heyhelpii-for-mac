import DrawingMarks
import DrawingPen
import QuartzCore

/// The frame opening.
extension CanvasPainter {
    static func rounded(_ b: MarqueePlan.RoundedBox) -> CGPath {
        let rect = CGRect(x: b.x, y: b.y, width: b.w, height: b.h)
        if b.radius <= 0 { return CGPath(rect: rect, transform: nil) }
        return CGPath(roundedRect: rect, cornerWidth: b.radius, cornerHeight: b.radius, transform: nil)
    }

    private func spring(_ keyPath: String, from: Any?, to: Any?, plan: MarqueePlan, begin: Double) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: keyPath)
        a.fromValue = from
        a.toValue = to
        a.mass = plan.spring.mass
        a.stiffness = plan.spring.stiffness
        a.damping = plan.spring.damping
        a.duration = a.settlingDuration
        a.beginTime = begin
        a.fillMode = .backwards
        a.isRemovedOnCompletion = true
        return a
    }

    private func container(for box: MarqueeBox, plan: MarqueePlan) -> CALayer {
        let c = CALayer()
        let rect = CGRect(x: box.x, y: box.y, width: box.w, height: box.h).insetBy(dx: plan.hostBoundsInset, dy: plan.hostBoundsInset)
        applyFrame(c, rect, anchor: .zero)
        return c
    }

    private func shape(in c: CALayer) -> CAShapeLayer {
        let s = CAShapeLayer()
        s.frame = c.bounds
        s.bounds = c.bounds
        return s
    }

    private func fadeOut(_ layer: CALayer, begin: Double, duration: Double) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 1
        a.toValue = 0
        a.beginTime = begin
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        a.fillMode = .backwards
        a.isRemovedOnCompletion = true
        layer.opacity = 0
        add(a, key: "opacity", to: layer)
    }

    func buildMarqueeTint(_ tint: MarqueeTintNode, node: PaintNode, group: CALayer, spec: ResolvedSpec?) {
        let plan = MarqueePlan(box: tint.box, duration: spec?.duration ?? MarkTiming.marqueeDuration, pointsPerUnit: metrics.pointsPerUnit)
        let c = container(for: tint.box, plan: plan)
        let s = shape(in: c)
        let final = Self.rounded(plan.finalBox)
        s.path = final
        s.fillColor = CSSColor.paint(tint.colour, opacity: tint.opacity)?.cgColor
        c.addSublayer(s)
        _ = register(c, node: node)
        insert(c, depth: node.depth, into: group)
        if let spec {
            add(spring("path", from: Self.rounded(plan.startBox), to: final, plan: plan, begin: spec.begin), key: "path", to: s)
        }
    }

    func buildMarqueeLine(_ line: MarqueeLineNode, node: PaintNode, group: CALayer, spec: ResolvedSpec?) {
        let plan = MarqueePlan(box: line.box, duration: spec?.duration ?? MarkTiming.marqueeDuration, pointsPerUnit: metrics.pointsPerUnit)
        let c = container(for: line.box, plan: plan)
        let colour = CSSColor.paint(line.colour, fallback: CSSColor(red: 0.2, green: 0.5, blue: 1)) ?? CSSColor(red: 0.2, green: 0.5, blue: 1)
        let final = Self.rounded(plan.finalBox), start = Self.rounded(plan.startBox)

        let main = shape(in: c)
        main.path = final
        main.fillColor = nil
        main.strokeColor = colour.cgColor
        main.lineWidth = line.strokeWidth
        main.lineCap = .round
        main.lineJoin = .round
        main.lineDashPattern = [NSNumber(value: line.dashOn), NSNumber(value: line.dashOff)]
        main.shadowColor = colour.cgColor
        main.shadowOpacity = Float(plan.mainShadowOpacity)
        main.shadowRadius = plan.mainShadowRadius
        main.shadowOffset = .zero
        c.addSublayer(main)
        _ = register(c, node: node)
        insert(c, depth: node.depth, into: group)

        guard let spec else { return }
        add(spring("path", from: start, to: final, plan: plan, begin: spec.begin), key: "path", to: main)

        let ghost = shape(in: c)
        ghost.path = final
        ghost.fillColor = nil
        ghost.strokeColor = colour.multiplied(by: plan.ghostAlpha).cgColor
        ghost.lineWidth = plan.ghostWidth
        ghost.lineDashPattern = plan.ghostDash.map { NSNumber(value: $0) }
        c.insertSublayer(ghost, at: 0)
        fadeOut(ghost, begin: spec.begin + plan.ghostFade.delay, duration: plan.ghostFade.duration)

        let band = shape(in: c)
        func bandPath(_ end: CGPoint) -> CGPath { Self.polyline([plan.bandStart, end]) }
        band.path = bandPath(plan.bandEndTo)
        band.fillColor = nil
        band.strokeColor = colour.multiplied(by: plan.bandAlpha).cgColor
        band.lineWidth = plan.bandWidth
        band.lineCap = .round
        band.lineDashPattern = plan.bandDash.map { NSNumber(value: $0) }
        c.addSublayer(band)
        add(spring("path", from: bandPath(plan.bandEndFrom), to: bandPath(plan.bandEndTo), plan: plan, begin: spec.begin), key: "path", to: band)
        fadeOut(band, begin: spec.begin + plan.bandFade.delay, duration: plan.bandFade.duration)

        let startCorner = CGPoint(x: plan.startBox.x + plan.startBox.w, y: plan.startBox.y + plan.startBox.h)
        let finalCorner = CGPoint(x: plan.finalBox.x + plan.finalBox.w, y: plan.finalBox.y + plan.finalBox.h)
        let knob = CAShapeLayer()
        let knobRect = CGRect(x: -plan.knobRadius, y: -plan.knobRadius, width: 2 * plan.knobRadius, height: 2 * plan.knobRadius)
        knob.bounds = knobRect
        knob.position = finalCorner
        knob.path = CGPath(ellipseIn: knobRect, transform: nil)
        knob.fillColor = CGColor(gray: 1, alpha: 1)
        knob.strokeColor = colour.cgColor
        knob.lineWidth = plan.knobStrokeWidth
        c.addSublayer(knob)
        add(spring("position", from: NSValue(point: startCorner), to: NSValue(point: finalCorner), plan: plan, begin: spec.begin), key: "position", to: knob)
        fadeOut(knob, begin: spec.begin + plan.knobFade.delay, duration: plan.knobFade.duration)

        collector.addStroke(node.markIndex, PenStrokeSource.marquee(from: startCorner, to: finalCorner, beginTime: spec.begin, duration: spec.duration))
    }
}
