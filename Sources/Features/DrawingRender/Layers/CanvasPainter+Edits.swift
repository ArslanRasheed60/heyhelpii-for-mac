import DrawingMarks
import QuartzCore

/// Edit ops: `wrap`, `prop`, `stop`, `motion`, as native records.
extension CanvasPainter {
    /// The layer to move for a unit: its masked container if it sits in one.
    private func movable(_ unit: Unit) -> CALayer {
        if let parent = unit.layer.superlayer, parent.value(forKey: LayerTag.maskedContainer) != nil { return parent }
        return unit.layer
    }

    /// `wrap`: reuses a wrapper parent; else a new one at the same index, canvas bounds, anchor 0, position 0.
    @discardableResult
    public func wrapper(forUnit id: Int) -> CALayer? {
        guard let unit = units[id] else { return nil }
        let base = movable(unit)
        guard let parent = base.superlayer else { return nil }
        if parent.value(forKey: LayerTag.wrapper) != nil { return parent }
        let wrapper = CALayer()
        wrapper.setValue(true, forKey: LayerTag.wrapper)
        wrapper.anchorPoint = .zero
        wrapper.position = .zero
        wrapper.bounds = CGRect(origin: .zero, size: metrics.canvasSize)
        wrapper.setValue(base.value(forKey: LayerTag.depth), forKey: LayerTag.depth)
        let index = parent.sublayers?.firstIndex { $0 === base } ?? 0
        parent.insertSublayer(wrapper, at: UInt32(index))
        base.removeFromSuperlayer()
        wrapper.addSublayer(base)
        return wrapper
    }

    /// `prop opacity`: the layer and its glow.
    public func setOpacity(_ value: Double, unit id: Int) {
        guard let unit = units[id] else { return }
        noActions {
            unit.layer.opacity = Float(value)
            unit.glow?.opacity = Float(value)
        }
    }

    /// `prop transform`: both layers. A nil affine (a bad string) is identity.
    public func setTransform(_ value: CGAffineTransform?, unit id: Int) {
        guard let unit = units[id] else { return }
        noActions {
            unit.layer.setAffineTransform(value ?? .identity)
            unit.glow?.setAffineTransform(value ?? .identity)
        }
    }

    /// `prop dash`: each container of the mask, restoring the mask, `strokeEnd = 1 − value`.
    public func setDash(_ value: Double, mask id: Int) {
        noActions {
            for container in containersByMask[id] ?? [] {
                ensureMask(on: container, maskID: id)?.strokeEnd = CGFloat(1 - value)
            }
        }
    }

    /// `stop n`: animations on the layer, its mask and sublayers.
    public func stop(unit id: Int) {
        guard let layer = units[id]?.layer else { return }
        func strip(_ l: CALayer) {
            l.removeAllAnimations()
            l.mask?.removeAllAnimations()
            l.sublayers?.forEach(strip)
        }
        strip(layer)
    }

    public func stop(mask id: Int) {
        for container in containersByMask[id] ?? [] { container.mask?.removeAllAnimations() }
    }

    private func held(_ keyPath: String, from: Any?, to: Any?, begin: Double, duration: Double, curve: CubicBezier?, fill: CAMediaTimingFillMode) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: keyPath)
        a.fromValue = from
        a.toValue = to
        a.beginTime = begin
        a.duration = Swift.max(PainterConstants.minimumHostDuration, duration)
        a.timingFunction = curve.map(Self.timing) ?? CAMediaTimingFunction(name: .easeInEaseOut)
        a.fillMode = fill
        a.isRemovedOnCompletion = false
        return a
    }

    func run(_ motion: PaintMotion, now t: Double) {
        switch motion {
        case .unpaint(let masks, let fades, let nodes, let at, let duration, let curve):
            let begin = Swift.max(t + at, t)
            for id in masks { motionDash(mask: id, from: 0, to: 1, begin: begin, duration: duration, curve: curve) }
            for id in fades { motionOpacity(unit: id, from: Double(units[id]?.layer.opacity ?? 1), to: 0, begin: begin, duration: duration, curve: curve) }
            let started = generation
            scheduler.schedule(after: at + duration) { [weak self] in
                guard let self, self.generation == started else { return }
                self.noActions { nodes.forEach(self.remove) }
            }
        case .glide(let items, let at, let duration, let curve):
            let begin = Swift.max(t + at, t)
            for item in items {
                motionTransform(unit: item.node, from: SVGTransform.affine(item.from), to: SVGTransform.affine(item.to), begin: begin, duration: duration, curve: curve)
            }
        }
    }

    /// `motion opacity`, forwards, also on the glow.
    public func motionOpacity(unit id: Int, from: Double, to: Double, begin: Double, duration: Double, curve: CubicBezier?) {
        guard let unit = units[id] else { return }
        for layer in [unit.layer, unit.glow].compactMap({ $0 }) {
            add(held("opacity", from: from, to: to, begin: begin, duration: duration, curve: curve, fill: .forwards), key: LayerTag.editOpacity, to: layer)
        }
    }

    /// `motion dash`: `strokeEnd` from `1−from` to `1−to` on each container's mask, forwards.
    public func motionDash(mask id: Int, from: Double, to: Double, begin: Double, duration: Double, curve: CubicBezier?) {
        for container in containersByMask[id] ?? [] {
            guard let mask = ensureMask(on: container, maskID: id) else { continue }
            add(held("strokeEnd", from: 1 - from, to: 1 - to, begin: begin, duration: duration, curve: curve, fill: .forwards), key: LayerTag.editStrokeEnd, to: mask)
        }
    }

    /// `motion transform`: model set to `to`; first motion fills both, later forwards; key `helpiiEditTransform-<begin>`.
    public func motionTransform(unit id: Int, from: CGAffineTransform, to: CGAffineTransform, begin: Double, duration: Double, curve: CubicBezier?) {
        guard let target = wrapper(forUnit: id) else { return }
        let glow = units[id]?.glow
        for layer in [target, glow].compactMap({ $0 }) {
            let first = layer.value(forKey: LayerTag.hasTransformMotion) == nil
            layer.setValue(true, forKey: LayerTag.hasTransformMotion)
            layer.setAffineTransform(to)
            let a = held("transform", from: NSValue(caTransform3D: CATransform3DMakeAffineTransform(from)), to: NSValue(caTransform3D: CATransform3DMakeAffineTransform(to)), begin: begin, duration: duration, curve: curve, fill: first ? .both : .forwards)
            add(a, key: "helpiiEditTransform-\(begin)", to: layer)
        }
    }
}
