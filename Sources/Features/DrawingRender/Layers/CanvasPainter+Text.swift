import AppKit
import CoreText
import DrawingMarks
import DrawingPen
import QuartzCore

/// Text and the glyph reveal.
extension CanvasPainter {
    public func glyphStrokeWidth(fontSize fs: Double, syntheticBold: Double) -> Double {
        TextShaping.dilation(fontSize: fs, pixelsPerUnit: metrics.pxu) + syntheticBold
    }

    func buildText(_ text: TextNode, node: PaintNode, group: CALayer, spec: ResolvedSpec?, now t: Double) {
        let shaped = textShaper.shape(text.description)
        let transform = SVGTransform.text(text)
        let fs = shaped.size
        let pxu = metrics.pxu
        let snap = TextShaping.snapsGlyphs(linearPartIsIdentity: SVGTransform.isLinearIdentity(transform), pixelsPerUnit: pxu)
        let grid = TextShaping.glyphGridPixels(fontSize: fs, pixelsPerUnit: pxu)
        func snapped(_ v: Double) -> Double { snap ? TextShaping.snapped(v * pxu, gridPixels: grid) / pxu : v }

        let glow = TextShaping.textGlow(forFill: text.fill)
        let knockoutWidth = Swift.max(0, text.knockoutWidth ?? 0)
        let knockout = text.knockoutColour.flatMap { CSSColor.paint($0) }
        let fill = CSSColor.paint(text.fill, fallback: CSSColor(red: 0, green: 0, blue: 0))
        let stroke = glyphStrokeWidth(fontSize: fs, syntheticBold: shaped.syntheticBoldWidth)

        // Outlines in canvas coordinates, one per glyph, in reading order.
        var outlines: [(path: CGPath?, glyph: ShapedGlyph, origin: CGPoint)] = []
        var union = CGRect.null
        for line in shaped.lines {
            for glyph in line.glyphs {
                let origin = CGPoint(x: snapped(line.x + glyph.x), y: snapped(line.baseline))
                var move = CGAffineTransform(translationX: origin.x, y: origin.y)
                let placed = glyph.path.flatMap { $0.copy(using: &move) }
                if let placed { union = union.union(placed.boundingBoxOfPath) }
                outlines.append((placed, glyph, origin))
            }
        }

        let word = CALayer()
        var wordRect = union.isNull ? shaped.box : union
        let wideReach = glow.map { 3 * $0.wide.radius + $0.wide.offsetY } ?? 0
        let grow = Swift.max(wideReach, knockoutWidth) + 1
        wordRect = wordRect.insetBy(dx: -grow, dy: -grow)
        applyFrame(word, wordRect, anchor: .zero)
        if let transform { word.setAffineTransform(transform) }
        _ = register(word, node: node)
        insert(word, depth: node.depth, into: group)

        // One layer under every letter holds the halos, or a letter's halo would paint over the letter before it.
        var haloLayer: CALayer?
        if knockoutWidth > 0, knockout != nil {
            let layer = CALayer()
            applyFrame(layer, wordRect, anchor: .zero)
            word.addSublayer(layer)
            haloLayer = layer
        }

        guard let spec, spec.name == .write else {
            for item in outlines {
                addLetterLayers(to: word, halos: haloLayer, item: item, centre: nil, fill: fill, stroke: stroke, glow: glow, knockout: knockout, knockoutWidth: knockoutWidth)
            }
            if let spec, spec.name == .fadein { fade(word, to: 1, spec: spec) }
            return
        }

        let planLines = shaped.lines.map { line in
            TextWritePlan.Line(x: line.x, baseline: line.baseline, width: line.width, glyphs: line.glyphs.map { TextWritePlan.Glyph(x: $0.x, advance: $0.advance) })
        }
        let plan = TextWritePlan(lines: planLines, fontSize: fs, duration: spec.duration, begin: spec.begin)
        let start = TextWritePlan.startTransform(fontSize: fs)
        let from = CATransform3DConcat(CATransform3DMakeScale(start.scale, start.scale, 1), CATransform3DMakeTranslation(0, start.translateY, 0))
        for (index, item) in outlines.enumerated() {
            let letter = plan.letters[index]
            let layers = addLetterLayers(to: word, halos: haloLayer, item: item, centre: letter.centre, fill: fill, stroke: stroke, glow: glow, knockout: knockout, knockoutWidth: knockoutWidth)
            for layer in layers {
                let opacity = CABasicAnimation(keyPath: "opacity")
                opacity.fromValue = 0
                opacity.toValue = 1
                let move = CABasicAnimation(keyPath: "transform")
                move.fromValue = NSValue(caTransform3D: from)
                move.toValue = NSValue(caTransform3D: CATransform3DIdentity)
                let animation = CAAnimationGroup()
                animation.animations = [opacity, move]
                animation.duration = plan.letterDuration
                animation.beginTime = letter.begin
                animation.timingFunction = Self.timing(TextWritePlan.letterCurve)
                animation.fillMode = .backwards
                animation.isRemovedOnCompletion = true
                add(animation, key: "write", to: layer)
            }
        }
        for pen in plan.penLines {
            var a = CGPoint(x: pen.x0, y: pen.y), b = CGPoint(x: pen.x1, y: pen.y)
            if let transform {
                a = a.applying(transform)
                b = b.applying(transform)
            }
            collector.addStroke(node.markIndex, PenStrokeInput(points: [a, b], beginTime: pen.begin, duration: pen.duration, timing: PenStrokeSource.linearTiming))
        }
    }

    /// Bottom to top: wide glow, knockout (in `halos`, under all the letters), glyph. A bitmap glyph is one layer with
    /// no glow stack. Each is anchored at `centre`.
    @discardableResult
    private func addLetterLayers(to word: CALayer, halos: CALayer?, item: (path: CGPath?, glyph: ShapedGlyph, origin: CGPoint), centre: CGPoint?, fill: CSSColor?, stroke: Double,
                                 glow: (tight: TextShaping.TextShadow, wide: TextShaping.TextShadow)?, knockout: CSSColor?, knockoutWidth: Double) -> [CALayer] {
        if let font = item.glyph.bitmapFont {
            return bitmapLetter(font: font, item: item, centre: centre, to: word).map { [$0] } ?? []
        }
        guard let path = item.path else { return [] }
        let box = path.boundingBoxOfPath
        guard !box.isNull, !box.isEmpty else { return [] }
        let anchor = centre ?? CGPoint(x: box.midX, y: box.midY)
        var out: [CALayer] = []
        if let wide = glow?.wide {
            let layer = CALayer()
            applyFrame(layer, box.insetBy(dx: -3 * wide.radius, dy: -3 * wide.radius), anchor: anchor)
            layer.shadowPath = path
            layer.shadowColor = CSSColor.paint(wide.colour, opacity: wide.opacity)?.cgColor
            layer.shadowOpacity = 1
            layer.shadowRadius = wide.radius
            layer.shadowOffset = CGSize(width: 0, height: wide.offsetY)
            word.addSublayer(layer)
            out.append(layer)
        }
        if knockoutWidth > 0, let knockout {
            let layer = CAShapeLayer()
            applyFrame(layer, box.insetBy(dx: -(knockoutWidth + 1), dy: -(knockoutWidth + 1)), anchor: anchor)
            layer.path = path
            layer.fillColor = knockout.cgColor
            layer.strokeColor = knockout.cgColor
            layer.lineWidth = knockoutWidth
            layer.lineJoin = .round
            (halos ?? word).addSublayer(layer)
            out.append(layer)
        }
        let shape = CAShapeLayer()
        applyFrame(shape, box.insetBy(dx: -(stroke + 1), dy: -(stroke + 1)), anchor: anchor)
        shape.path = path
        shape.fillColor = fill?.cgColor
        if stroke > 0 {
            shape.strokeColor = fill?.cgColor
            shape.lineWidth = stroke
            shape.lineJoin = .round
        }
        if let tight = glow?.tight {
            shape.shadowPath = path
            shape.shadowColor = CSSColor.paint(tight.colour, opacity: tight.opacity)?.cgColor
            shape.shadowOpacity = 1
            shape.shadowRadius = tight.radius
            shape.shadowOffset = .zero
        }
        word.addSublayer(shape)
        out.append(shape)
        return out
    }

    private func bitmapLetter(font: CTFont, item: (path: CGPath?, glyph: ShapedGlyph, origin: CGPoint), centre: CGPoint?, to word: CALayer) -> CALayer? {
        let advance = Swift.max(item.glyph.advance, 1)
        let scale = advance / Swift.max(CTFontGetAdvancesForGlyphs(font, .horizontal, [item.glyph.glyph], nil, 1), 0.001)
        let ascent = CTFontGetAscent(font) * scale, descent = CTFontGetDescent(font) * scale
        let rect = CGRect(x: item.origin.x, y: item.origin.y - ascent, width: advance, height: ascent + descent)
        let pxu = metrics.pxu
        let w = Int((rect.width * pxu).rounded(.up)), h = Int((rect.height * pxu).rounded(.up))
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: pxu * scale, y: pxu * scale)
        var position = CGPoint(x: 0, y: descent / scale)
        var glyph = item.glyph.glyph
        CTFontDrawGlyphs(font, &glyph, &position, 1, ctx)
        let layer = CALayer()
        applyFrame(layer, rect, anchor: centre ?? CGPoint(x: rect.midX, y: rect.midY))
        layer.contents = ctx.makeImage()
        layer.contentsGravity = .resize
        word.addSublayer(layer)
        return layer
    }
}
