import DrawingMarks
import DrawingPen
import QuartzCore

/// The mini window.
extension CanvasPainter {
    func windowLayout(_ w: WindowNode) -> WindowChromeLayout {
        // `WindowNode.header` of 0 takes `28u`, like an absent `data-header`.
        WindowChromeLayout(box: w.box, header: w.header, board: w.board, u: metrics.u)
    }

    /// The Outer layer and its tree.
    func makeWindowTree(_ w: WindowNode) -> CALayer {
        let layout = windowLayout(w)
        let frame = layout.frame
        let u = layout.u
        let r = layout.cornerRadius
        let black = { (a: Double) in CGColor(gray: 0, alpha: a) }

        let outer = CALayer()
        applyFrame(outer, frame, anchor: CGPoint(x: frame.midX, y: frame.midY))
        outer.setValue(true, forKey: LayerTag.window)
        outer.shadowPath = CGPath(roundedRect: frame, cornerWidth: r, cornerHeight: r, transform: nil)
        outer.shadowColor = CGColor(gray: 0, alpha: 1)
        outer.shadowOpacity = Float(WindowChromeLayout.shadowOpacity)
        outer.shadowRadius = layout.shadowRadius
        outer.shadowOffset = CGSize(width: 0, height: layout.shadowOffsetY)

        let inside = CALayer()
        applyFrame(inside, frame, anchor: frame.origin)
        inside.cornerRadius = r
        inside.masksToBounds = true
        inside.backgroundColor = (CSSColor.paint(w.background ?? PainterConstants.defaultWindowBackground, fallback: WindowChromeLayout.backgroundFallback) ?? WindowChromeLayout.backgroundFallback).cgColor
        inside.setValue(true, forKey: LayerTag.windowInside)
        outer.addSublayer(inside)

        if let board = makeBoard(layout) { inside.addSublayer(board) }

        let barRect = layout.titleBarRect
        let gradient = CAGradientLayer()
        applyFrame(gradient, barRect, anchor: barRect.origin)
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        gradient.colors = WindowChromeLayout.gradientColours.map { hex in
            CGColor(srgbRed: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1)
        }
        gradient.locations = [0, 0.5, 1]
        gradient.setValue(true, forKey: LayerTag.windowTitleBar)
        inside.addSublayer(gradient)

        func strip(_ rect: CGRect, _ colour: CGColor?) -> CALayer {
            let layer = CALayer()
            applyFrame(layer, rect, anchor: rect.origin)
            layer.backgroundColor = colour
            layer.setValue(true, forKey: LayerTag.windowTitleBar)
            inside.addSublayer(layer)
            return layer
        }
        let tintFallback = WindowChromeLayout.tintFallback.multiplied(by: WindowChromeLayout.defaultTintAlpha)
        let tint = CSSColor.paint(w.tint ?? PainterConstants.defaultWindowTint, opacity: w.tintAlpha ?? WindowChromeLayout.defaultTintAlpha, fallback: tintFallback) ?? tintFallback
        _ = strip(barRect, tint.cgColor)
        _ = strip(layout.baseLineRect, black(WindowChromeLayout.baseLineAlpha))
        _ = strip(layout.topHighlightRect, CGColor(gray: 1, alpha: WindowChromeLayout.highlightAlpha))

        if let title = makeTitle(w, layout: layout) { outer.addSublayer(title) }

        let border = CAShapeLayer()
        applyFrame(border, frame, anchor: frame.origin)
        border.path = CGPath(roundedRect: layout.borderRect, cornerWidth: layout.borderRadius, cornerHeight: layout.borderRadius, transform: nil)
        border.fillColor = nil
        border.strokeColor = black(1)
        border.lineWidth = u
        border.setValue(true, forKey: LayerTag.windowBorderLine)
        let fadeMask = CALayer()
        applyFrame(fadeMask, frame, anchor: frame.origin)
        let n = WindowChromeLayout.borderStrips
        for i in 0..<n {
            let s = CALayer()
            let y0 = frame.minY + frame.height * Double(i) / Double(n), y1 = frame.minY + frame.height * Double(i + 1) / Double(n)
            applyFrame(s, CGRect(x: frame.minX, y: y0, width: frame.width, height: y1 - y0), anchor: CGPoint(x: frame.minX, y: y0))
            s.backgroundColor = black(WindowChromeLayout.borderStripAlpha(i))
            fadeMask.addSublayer(s)
        }
        border.mask = fadeMask
        outer.addSublayer(border)
        return outer
    }

    private func makeBoard(_ layout: WindowChromeLayout) -> CALayer? {
        let body = layout.bodyRect
        guard layout.board != .plain, body.width > 0, body.height > 0 else { return nil }
        let shape = CAShapeLayer()
        applyFrame(shape, body, anchor: body.origin)
        let path = CGMutablePath()
        switch layout.board {
        case .dots:
            let radius = layout.dotRadius
            for c in layout.dotCentres { path.addEllipse(in: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius)) }
            shape.fillColor = CGColor(gray: 0, alpha: WindowChromeLayout.dotAlpha)
        case .grid:
            let lines = layout.gridLines
            for x in lines.verticalXs {
                path.move(to: CGPoint(x: x, y: body.minY))
                path.addLine(to: CGPoint(x: x, y: body.maxY))
            }
            for y in lines.horizontalYs {
                path.move(to: CGPoint(x: body.minX, y: y))
                path.addLine(to: CGPoint(x: body.maxX, y: y))
            }
            shape.fillColor = nil
            shape.strokeColor = CGColor(gray: 0, alpha: WindowChromeLayout.gridAlpha)
            shape.lineWidth = layout.gridLineWidth
        case .plain:
            break
        }
        shape.path = path
        return shape
    }

    private func makeTitle(_ w: WindowNode, layout: WindowChromeLayout) -> CALayer? {
        let fs = layout.titleFontSize
        func describe(_ text: String) -> TextDescription {
            TextDescription(family: WindowChromeLayout.titleFamily, size: fs, weight: WindowChromeLayout.titleWeight, anchor: .start, baseline: "auto", x: 0, y: 0, lines: [TextDescription.Line(x: 0, dy: 0, text: text)])
        }
        guard let title = layout.fittedTitle(w.title, width: { self.textShaper.shape(describe($0)).lines.first?.width ?? 0 }) else { return nil }
        let shaped = textShaper.shape(describe(title))
        guard let line = shaped.lines.first else { return nil }
        let origin = layout.titleOrigin(advance: line.width, ascent: shaped.ascent, descent: shaped.descent)
        let path = CGMutablePath()
        for glyph in line.glyphs {
            if let p = glyph.path { path.addPath(p, transform: CGAffineTransform(translationX: origin.x + glyph.x, y: origin.y)) }
        }
        let box = path.boundingBoxOfPath
        guard !box.isNull else { return nil }
        let shape = CAShapeLayer()
        applyFrame(shape, box, anchor: box.origin)
        shape.path = path
        shape.fillColor = CGColor(gray: 0, alpha: WindowChromeLayout.titleAlpha)
        shape.setValue(true, forKey: LayerTag.windowTitle)
        return shape
    }

    func buildWindow(_ w: WindowNode, node: PaintNode, group: CALayer, spec: ResolvedSpec?) {
        let outer = makeWindowTree(w)
        _ = register(outer, node: node)
        insert(outer, depth: node.depth, into: group)
        guard let spec else { return }
        if spec.name == .fadein {
            fade(outer, to: 1, spec: spec)
            animate(outer, keyPath: "transform.scale", from: PainterConstants.windowFadeStartScale, to: 1.0, spec: spec) {}
        }
        visit(node.markIndex, bounds: windowLayout(w).frame, spec: spec)
    }

    func applyWindowUpdate(_ update: WindowUpdate, now t: Double) {
        guard let id = update.nodeID, let unit = units[id], case .window(var w) = unit.node.content else { return }
        w.box = update.box
        if let board = update.board { w.board = board }
        morphWindow(unit: unit, to: w, node: unit.node, now: t)
    }

    /// New tree inserted above the old, in-flight animations copied, parts animated from the old rect.
    func morphWindow(unit: Unit, to w: WindowNode, node: PaintNode, now t: Double) {
        let old = unit.layer
        guard let parent = old.superlayer else { return }
        let new = makeWindowTree(w)
        new.setValue(old.value(forKey: LayerTag.depth), forKey: LayerTag.depth)
        parent.insertSublayer(new, above: old)
        for key in ["opacity", "transform.scale"] {
            if let running = old.animation(forKey: key) { add(running, key: key, to: new) }
        }
        new.opacity = old.opacity
        new.isHidden = old.isHidden
        if let i = isolationHiddenLayers.firstIndex(where: { $0 === old }) { isolationHiddenLayers[i] = new }
        if let i = cardDragLayers.firstIndex(where: { $0.layer === old }) { cardDragLayers[i].layer = new }
        let oldRect = Self.insideRect(of: old)
        old.removeFromSuperlayer()
        var updatedNode = node
        updatedNode.content = .window(w)
        unit.node = updatedNode
        let replacement = register(new, node: updatedNode)
        replacement.glow = unit.glow
        collector.touch(node.markIndex)
        let growth = WindowGrowth(old: oldRect, new: windowLayout(w).frame)
        guard growth.isNeeded, !reduceMotion() else { return }
        let spec = ResolvedSpec(name: .grow, duration: WindowGrowth.duration, begin: t, curve: WindowGrowth.curve)
        collector.widen(node.markIndex, begin: spec.begin, end: spec.end)
        animateGrowth(of: new, growth: growth, oldRadius: Swift.min(10 * metrics.u, Swift.min(oldRect.width / 2, oldRect.height / 2)), spec: spec)
    }

    static func insideRect(of outer: CALayer) -> CGRect {
        guard let first = outer.sublayers?.first else { return outer.bounds }
        let shown = first.presentation() ?? first
        return CGRect(origin: shown.position, size: shown.bounds.size)
    }

    private func grow(_ layer: CALayer, keyPath: String, from: Any?, to: Any?, spec: ResolvedSpec) {
        let a = CABasicAnimation(keyPath: keyPath)
        a.fromValue = from
        a.toValue = to
        a.duration = spec.duration
        a.beginTime = spec.begin
        a.timingFunction = Self.timing(spec.curve)
        a.fillMode = .backwards
        a.isRemovedOnCompletion = true
        add(a, key: "grow.\(keyPath)", to: layer)
    }

    private func animateGrowth(of outer: CALayer, growth: WindowGrowth, oldRadius: Double, spec: ResolvedSpec) {
        let u = metrics.u
        let oldShadow = CGPath(roundedRect: growth.old, cornerWidth: oldRadius, cornerHeight: oldRadius, transform: nil)
        grow(outer, keyPath: "shadowPath", from: oldShadow, to: outer.shadowPath, spec: spec)
        func walk(_ layer: CALayer) {
            if layer.value(forKey: LayerTag.windowInside) != nil {
                grow(layer, keyPath: "bounds", from: NSValue(rect: CGRect(origin: growth.old.origin, size: growth.old.size)), to: NSValue(rect: layer.bounds), spec: spec)
                grow(layer, keyPath: "position", from: NSValue(point: growth.old.origin), to: NSValue(point: layer.position), spec: spec)
            }
            if layer.value(forKey: LayerTag.windowTitleBar) != nil {
                grow(layer, keyPath: "position", from: NSValue(point: CGPoint(x: layer.position.x, y: layer.position.y + growth.deltaY)), to: NSValue(point: layer.position), spec: spec)
            }
            if layer.value(forKey: LayerTag.windowTitle) != nil {
                grow(layer, keyPath: "position", from: NSValue(point: CGPoint(x: layer.position.x + growth.deltaMidX, y: layer.position.y + growth.deltaY)), to: NSValue(point: layer.position), spec: spec)
            }
            if let shape = layer as? CAShapeLayer, layer.value(forKey: LayerTag.windowBorderLine) != nil {
                let oldInset = growth.old.insetBy(dx: u / 2, dy: u / 2)
                let radius = Swift.max(0, oldRadius - u / 2)
                grow(shape, keyPath: "path", from: CGPath(roundedRect: oldInset, cornerWidth: radius, cornerHeight: radius, transform: nil), to: shape.path, spec: spec)
            }
            layer.sublayers?.forEach(walk)
        }
        walk(outer)
    }
}
