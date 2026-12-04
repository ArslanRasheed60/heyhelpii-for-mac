import AppKit
import DrawingMarks
import DrawingPen
import QuartzCore

extension CanvasPainter {
    // MARK: Pen mask

    private func makeContainer(maskID: Int, definition def: MaskDefinition, lineWidth: Double) -> (container: CALayer, mask: CAShapeLayer) {
        let container = CALayer()
        let box = def.centreline.boundingBoxOfPath
        let rect = PaintRects.maskContainer(centrelineBox: box.isNull ? .zero : box, lineWidth: lineWidth)
        applyFrame(container, rect, anchor: .zero)
        container.setValue(true, forKey: LayerTag.maskedContainer)
        container.setValue(maskID, forKey: LayerTag.maskID)
        containersByMask[maskID, default: []].append(container)
        let mask = makeMaskShape(rect: rect, definition: def, lineWidth: lineWidth)
        if let spec = def.spec {
            container.mask = mask
            animate(mask, keyPath: "strokeEnd", from: 0.0, to: 1.0, spec: spec) { mask.strokeEnd = 1 }
            if removesFinishedPenMasks { queueMaskRemoval(container, at: spec.end + PainterConstants.maskRemovalSlack) }
        }
        return (container, mask)
    }

    private func makeMaskShape(rect: CGRect, definition def: MaskDefinition, lineWidth: Double) -> CAShapeLayer {
        let mask = CAShapeLayer()
        applyFrame(mask, rect, anchor: .zero)
        mask.path = def.centreline
        mask.fillColor = nil
        mask.strokeColor = CGColor(gray: 1, alpha: 1)
        mask.lineWidth = lineWidth
        mask.lineCap = .round
        mask.lineJoin = .round
        return mask
    }

    /// Joins the group's last container when it holds this mask and is still attached at this depth; else a new one.
    private func container(forMask id: Int, node: PaintNode, group: CALayer) -> CALayer? {
        if let last = lastMaskedContainerByGroup[node.group], last.maskID == id, last.container.superlayer === group,
           (last.container.value(forKey: LayerTag.depth) as? Double) == node.depth {
            return last.container
        }
        guard let def = maskDefinitions[id] else { return nil }
        let made = makeContainer(maskID: id, definition: def, lineWidth: def.lineWidth).container
        insert(made, depth: node.depth, into: group)
        lastMaskedContainerByGroup[node.group] = (id, made)
        return made
    }

    private func filledShape(_ path: CGPath, fill: CSSColor?) -> CAShapeLayer {
        let shape = CAShapeLayer()
        let box = path.boundingBoxOfPath
        applyFrame(shape, PaintRects.shape(pathBox: box, lineWidth: 0, stroked: false), anchor: .zero)
        shape.path = path
        shape.fillColor = fill?.cgColor
        return shape
    }

    func buildHalo(_ halo: HaloNode, node: PaintNode, group: CALayer) {
        let path = Self.cgPath(halo.path)
        let colour = CSSColor.paint(halo.band.colour, opacity: halo.band.opacity)
        let shape = CAShapeLayer()
        applyFrame(shape, PaintRects.shape(pathBox: path.boundingBoxOfPath, lineWidth: halo.band.width, stroked: true), anchor: .zero)
        shape.path = path
        shape.fillColor = colour?.cgColor
        shape.strokeColor = colour?.cgColor
        shape.lineWidth = halo.band.width
        shape.lineJoin = .round
        shape.miterLimit = 4
        let unit = register(shape, node: node)
        unit.maskID = halo.maskID
        (container(forMask: halo.maskID, node: node, group: group) ?? group).addSublayer(shape)
    }

    func buildInk(_ ink: InkNode, node: PaintNode, group: CALayer) {
        let path = Self.cgPath(ink.path)
        let colour = CSSColor.paint(ink.colour, fallback: CSSColor(red: 0, green: 0, blue: 0))
        let shape = filledShape(path, fill: colour)
        shape.opacity = Float(ink.opacity)
        let unit = register(shape, node: node)
        unit.maskID = ink.maskID
        let holder = container(forMask: ink.maskID, node: node, group: group)
        (holder ?? group).addSublayer(shape)
        if ink.grain { applyGrain(to: shape) }
        if let glow = ink.glow, let holder, let def = maskDefinitions[ink.maskID],
           let rule = GlowRule.normalized(opacity: glow.opacity, radius: glow.radius) {
            unit.glow = buildGlow(opacity: rule.opacity, radius: rule.radius, maskWidth: glow.maskWidth, outline: path, colour: colour, definition: def, maskID: ink.maskID, below: holder, group: group)
        }
    }

    private func buildGlow(opacity: Double, radius: Double, maskWidth: Double, outline: CGPath, colour: CSSColor?, definition def: MaskDefinition, maskID: Int, below holder: CALayer, group: CALayer) -> CALayer {
        let made = makeContainer(maskID: maskID, definition: def, lineWidth: maskWidth)
        let container = made.container
        container.setValue(radius, forKey: LayerTag.glowRadius)
        made.mask.shadowColor = CGColor(gray: 1, alpha: 1)
        made.mask.shadowOpacity = 1
        made.mask.shadowRadius = radius
        made.mask.shadowOffset = .zero
        let glow = CALayer()
        glow.frame = CGRect(origin: container.bounds.origin, size: container.bounds.size)
        glow.shadowPath = outline
        var solid = colour ?? CSSColor(red: 0, green: 0, blue: 0)
        solid.alpha = 1
        glow.shadowColor = solid.cgColor
        glow.shadowOpacity = Float(opacity)
        glow.shadowRadius = radius
        glow.shadowOffset = .zero
        container.addSublayer(glow)
        container.setValue(holder.value(forKey: LayerTag.depth), forKey: LayerTag.depth)
        group.insertSublayer(container, below: holder)
        holder.setValue(container, forKey: LayerTag.glowContainer)
        return container
    }

    /// Synchronous, on the caller's thread.
    private func applyGrain(to shape: CAShapeLayer) {
        let rect = PaintRects.grain(box: shape.path?.boundingBoxOfPath ?? .zero)
        guard let image = FilterRasters.grain(rect: rect, pxu: metrics.pxu) else { return }
        let mask = CALayer()
        applyFrame(mask, rect, anchor: .zero)
        mask.contents = image
        mask.contentsGravity = .resize
        shape.mask = mask
    }

    // MARK: Mask removal

    func queueMaskRemoval(_ container: CALayer, at time: Double) {
        pendingMaskRemovals.add(time: time, generation: generation, item: container)
        rescheduleMaskTimer()
    }

    private func rescheduleMaskTimer() {
        maskRemovalTimer?.cancel()
        maskRemovalTimer = nil
        guard let delay = pendingMaskRemovals.nextDelay(now: now()) else { return }
        maskRemovalTimer = scheduler.schedule(after: delay) { [weak self] in self?.fireMaskRemovals() }
    }

    func fireMaskRemovals() {
        for container in pendingMaskRemovals.takeDue(now: now(), generation: generation) {
            guard let mask = container.mask as? CAShapeLayer else { continue }
            let running = mask.animation(forKey: "strokeEnd") != nil || mask.animation(forKey: LayerTag.editStrokeEnd) != nil
            if MaskRemovalQueue<CALayer>.shouldRemove(hasStrokeEndAnimation: running, strokeEnd: Double(mask.strokeEnd)) {
                noActions { container.mask = nil }
            }
        }
        rescheduleMaskTimer()
    }

    /// Restores a finished mask so an edit can run the pen backwards.
    func ensureMask(on container: CALayer, maskID: Int) -> CAShapeLayer? {
        if let mask = container.mask as? CAShapeLayer { return mask }
        guard let def = maskDefinitions[maskID] else { return nil }
        let width = (container.value(forKey: LayerTag.glowRadius) as? Double).map { def.lineWidth + $0 } ?? def.lineWidth
        let mask = makeMaskShape(rect: container.bounds, definition: def, lineWidth: width)
        if let radius = container.value(forKey: LayerTag.glowRadius) as? Double {
            mask.shadowColor = CGColor(gray: 1, alpha: 1)
            mask.shadowOpacity = 1
            mask.shadowRadius = radius
            mask.shadowOffset = .zero
        }
        container.mask = mask
        return mask
    }

    // MARK: Fills

    func buildFill(_ fill: FillNode, node: PaintNode, group: CALayer, spec: ResolvedSpec?) {
        let path = Self.cgPath(fill.path)
        let box = path.boundingBoxOfPath
        let transform = fill.translate.map { CGAffineTransform(translationX: $0.x, y: $0.y) }
        let layer: CALayer
        if fill.washed, !box.isNull, box.width > 0, box.height > 0 {
            layer = buildWash(path: path, box: box, colour: fill.colour, opacity: fill.opacity)
        } else {
            layer = filledShape(path, fill: CSSColor.paint(fill.colour, opacity: fill.opacity, fallback: CSSColor(red: 0, green: 0, blue: 0)))
        }
        if let transform { layer.setAffineTransform(transform) }
        _ = register(layer, node: node)
        insert(layer, depth: node.depth, into: group)
        if let spec {
            if spec.name == .fadein { fade(layer, to: 1, spec: spec) }
            if !box.isNull { visit(node.markIndex, bounds: box, spec: spec) }
        }
    }

    /// The fade runs regardless; a late bitmap lands silently if the generation matches.
    private func buildWash(path: CGPath, box: CGRect, colour: String, opacity: Double) -> CALayer {
        let layer = CALayer()
        let rect = PaintRects.wash(pathBox: box)
        applyFrame(layer, rect, anchor: .zero)
        layer.contentsGravity = .resize
        layer.contentsScale = metrics.backingScale
        let paint = CSSColor.paint(colour, opacity: opacity, fallback: CSSColor(red: 0, green: 0, blue: 0)) ?? CSSColor(red: 0, green: 0, blue: 0, alpha: 0)
        let pxu = metrics.pxu
        let started = generation
        let box = LayerBox(layer: layer, path: path)
        let apply: @Sendable (CGImage?) -> Void = { [weak self] image in
            MainActor.assumeIsolated {
                guard let self, self.generation == started, let image, let target = box.layer else { return }
                self.noActions { target.contents = image }
            }
        }
        washRunner {
            let image = FilterRasters.wash(path: box.path, colour: paint, rect: rect, pxu: pxu)
            let sendable = UncheckedImage(image: image)
            if Thread.isMainThread {
                apply(sendable.image)
            } else {
                DispatchQueue.main.async { apply(sendable.image) }
            }
        }
        return layer
    }

    // MARK: Disc and highlight

    func buildDisc(_ disc: DiscNode, node: PaintNode, group: CALayer, spec: ResolvedSpec?) {
        let r = disc.radius
        let rect = CGRect(x: disc.centre.x - r, y: disc.centre.y - r, width: 2 * r, height: 2 * r)
        let shape = CAShapeLayer()
        applyFrame(shape, rect, anchor: disc.centre)
        shape.path = CGPath(ellipseIn: rect, transform: nil)
        // `DiscNode` carries no fill opacity, and host spots are `fillAlpha: 0` at r = 0.1. Painting nothing under r =
        // 1 keeps them invisible.
        shape.fillColor = r < PenStrokeSource.minimumCircleRadius ? nil : CSSColor.paint(disc.colour, fallback: CSSColor(red: 0, green: 0, blue: 0))?.cgColor
        _ = register(shape, node: node)
        insert(shape, depth: node.depth, into: group)
        guard let spec else { return }
        if spec.name == .pop {
            animate(shape, keyPath: "transform.scale", from: 0.0, to: 1.0, spec: spec) {}
        }
        if let stroke = PenStrokeSource.circleVisit(center: disc.centre, radius: r, beginTime: spec.begin, duration: spec.duration, timing: spec.penEase) {
            collector.addVisit(node.markIndex, stroke)
        }
    }

    func buildHighlight(_ h: HighlightNode, node: PaintNode, group: CALayer, spec: ResolvedSpec?) {
        let path = Self.cgPath(h.path)
        let box = path.boundingBoxOfPath
        let shape = CAShapeLayer()
        applyFrame(shape, box.isNull ? .zero : box, anchor: h.origin)
        shape.path = path
        shape.fillColor = CSSColor.paint(h.colour, opacity: h.opacity)?.cgColor
        if h.multiply { shape.compositingFilter = "multiplyBlendMode" }
        _ = register(shape, node: node)
        insert(shape, depth: node.depth, into: group)
        guard let spec else { return }
        if spec.name == .swipe {
            animate(shape, keyPath: "transform.scale.x", from: 0.0, to: 1.0, spec: spec) {}
            if !box.isNull {
                collector.addVisit(node.markIndex, PenStrokeSource.swipeVisit(bounds: box, beginTime: spec.begin, duration: spec.duration, timing: spec.penEase))
            }
        }
    }

    // MARK: Photo

    func buildPhoto(_ photo: PhotoNode, node: PaintNode, group: CALayer, spec: ResolvedSpec?, now t: Double) {
        let plan = PhotoPlan(query: photo.query)
        let rect = PaintRects.photo(photo.box)
        let layer = CALayer()
        applyFrame(layer, rect, anchor: CGPoint(x: rect.midX, y: rect.midY))
        if photo.rotation != 0 { layer.transform = CATransform3DMakeRotation(photo.rotation * .pi / 180, 0, 0, 1) }
        if photo.radius > 0 {
            layer.cornerRadius = photo.radius
            layer.masksToBounds = true
        }
        layer.backgroundColor = plan.placeholderColour?.cgColor
        layer.contentsGravity = plan.gravityIsFill ? .resizeAspectFill : .resizeAspect
        layer.opacity = Float(plan.initialOpacity)
        layer.minificationFilter = .trilinear
        _ = register(layer, node: node)
        insert(layer, depth: node.depth, into: group)
        if let spec, spec.name == .fadein {
            fade(layer, to: 1, spec: spec)
        }
        if let spec { visit(node.markIndex, bounds: rect, spec: spec) }
        let promised = spec?.begin ?? t
        photoImageProvider?(photo.query) { [weak self, weak layer] image in
            guard let self, let layer else { return }
            if Thread.isMainThread {
                MainActor.assumeIsolated { self.photoArrived(image, layer: layer, plan: plan, promised: promised) }
            } else {
                let boxed = UncheckedImage(image: image)
                let weakLayer = LayerBox(layer: layer, path: CGMutablePath())
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, let target = weakLayer.layer else { return }
                        self.photoArrived(boxed.image, layer: target, plan: plan, promised: promised)
                    }
                }
            }
        }
    }

    func photoArrived(_ image: CGImage?, layer: CALayer, plan: PhotoPlan, promised: Double) {
        let t = now()
        switch plan.arrival(hasImage: image != nil, now: t, promised: promised) {
        case .keepPlaceholder:
            return
        case .setContents:
            noActions { layer.contents = image }
        case .sublayerStill, .sublayerAnimated:
            let picture = CALayer()
            noActions {
                picture.frame = layer.bounds
                picture.contentsGravity = .resizeAspectFill
                picture.minificationFilter = .trilinear
                picture.contentsScale = layer.contentsScale
                picture.contents = image
                layer.addSublayer(picture)
            }
            guard t > promised else { return }
            let opacity = CABasicAnimation(keyPath: "opacity")
            opacity.fromValue = 0
            opacity.toValue = 1
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = PhotoPlan.lateScale
            scale.toValue = 1
            let group = CAAnimationGroup()
            group.animations = [opacity, scale]
            group.duration = PhotoPlan.lateDuration
            group.beginTime = t
            group.timingFunction = Self.timing(PhotoPlan.lateCurve)
            group.fillMode = .backwards
            add(group, key: "photoArrives", to: picture)
        }
    }
}

/// Moves a weak layer and an immutable path across the wash queue. Only the main thread touches the layer.
final class LayerBox: @unchecked Sendable {
    weak var layer: CALayer?
    let path: CGPath

    init(layer: CALayer, path: CGPath) {
        self.layer = layer
        self.path = path
    }
}

struct UncheckedImage: @unchecked Sendable {
    var image: CGImage?
}
