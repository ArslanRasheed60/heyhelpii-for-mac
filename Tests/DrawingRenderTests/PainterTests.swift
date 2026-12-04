import AppKit
@testable import DrawingMarks
import CursorMotionKit
import DrawingPen
import QuartzCore
import Testing
@testable import DrawingRender

@MainActor
final class ManualScheduler: RenderScheduler {
    final class Handle: RenderTimer {
        var cancelled = false
        func cancel() { cancelled = true }
    }

    var items: [(delay: Double, work: @MainActor () -> Void, handle: Handle)] = []

    func schedule(after delay: Double, _ work: @escaping @MainActor () -> Void) -> RenderTimer {
        let handle = Handle()
        items.append((delay, work, handle))
        return handle
    }

    func runAll() {
        let now = items
        items.removeAll()
        for item in now where !item.handle.cancelled { item.work() }
    }
}

/// Fixed metrics: 10 units per character at any size, one glyph square per character.
struct FixedShaper: CanvasTextShaping {
    func shape(_ d: TextDescription) -> ShapedText {
        var baseline = d.y
        var lines: [ShapedLine] = []
        for line in d.lines {
            baseline += line.dy
            let glyphs: [ShapedGlyph] = line.text.enumerated().map { i, c in
                let path = c == " " ? nil : CGPath(rect: CGRect(x: 0, y: -8, width: 8, height: 8), transform: nil)
                return ShapedGlyph(x: Double(i) * 10, advance: 10, path: path, bitmapFont: nil, glyph: 0)
            }
            let width = Double(glyphs.count) * 10
            lines.append(ShapedLine(x: (line.x ?? d.x) + TextShaping.anchorOffset(d.anchor, advance: width), baseline: baseline, width: width, glyphs: glyphs))
        }
        return ShapedText(size: d.size, ascent: 8, descent: 2, xHeight: 4, lines: lines, syntheticBoldWidth: 0, box: CGRect(x: d.x, y: d.y - 8, width: 10, height: 10))
    }
}

@MainActor
final class Rig {
    let scheduler = ManualScheduler()
    var time = 100.0
    var reduce = false
    var added: [(layer: CALayer, key: String, animation: CAAnimation)] = []
    var strokes: [[PenStrokeInput]] = []
    var timings: [[MarkPaintTiming]] = []
    let painter: CanvasPainter

    init(shaper: any CanvasTextShaping = FixedShaper(), width: Double = 1000, points: Double = 1000) {
        var clock: (() -> Double)!
        var motion: (() -> Bool)!
        painter = CanvasPainter(textShaper: shaper, scheduler: scheduler, now: { clock() }, reduceMotion: { motion() }, washRunner: { $0() })
        clock = { [unowned self] in self.time }
        motion = { [unowned self] in self.reduce }
        painter.configure(canvasWidth: width, canvasHeight: 800, pointsWidth: points, backing: 2)
        painter.onAnimationAdded = { [unowned self] in self.added.append(($0, $1, $2)) }
        painter.onPenStrokes = { [unowned self] in self.strokes.append($0) }
        painter.onMarkTimings = { [unowned self] in self.timings.append($0) }
    }

    func animation(_ key: String, on layer: CALayer) -> CAAnimation? {
        added.last { $0.layer === layer && $0.key == key }?.animation
    }

    func basic(_ key: String, on layer: CALayer) -> CABasicAnimation? { animation(key, on: layer) as? CABasicAnimation }

    func group(_ g: PaintGroup) -> CALayer { painter.groupLayers[g]! }
}

private func spec(_ name: AnimationName, duration: Double = 0.5, delay: Double = 0, curve: CubicBezier = .easeOut) -> AnimationSpec {
    AnimationSpec(name: name, duration: duration, delay: delay, curve: curve, unscaledDuration: duration)
}

private func node(_ id: Int, mark: Int = 0, group: PaintGroup = .main, depth: Double = 0, _ content: PaintContent, animation: AnimationSpec? = nil) -> PaintNode {
    PaintNode(id: id, markIndex: mark, depth: depth, group: group, role: nil, content: content, animation: animation, bounds: nil)
}

private func mask(_ id: Int, duration: Double = 0.5, delay: Double = 0) -> PenMask {
    PenMask(id: id, centreline: [CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 10)], strokeWidth: 8, animation: spec(.pen, duration: duration, delay: delay, curve: .screenPen), penDuration: duration, length: 100)
}

private let square = PaintPath.polygon([CGPoint(x: 10, y: 6), CGPoint(x: 110, y: 6), CGPoint(x: 110, y: 14), CGPoint(x: 10, y: 14)], closed: true)

private func ink(_ id: Int, maskID: Int = 1, mark: Int = 0, glow: InkGlow? = nil, grain: Bool = false, depth: Double = 0) -> PaintNode {
    node(id, mark: mark, depth: depth, .ink(InkNode(path: square, colour: "#FF0000", opacity: 0.8, maskID: maskID, glow: glow, grain: grain)))
}

private func painted(_ index: Int, _ nodes: [PaintNode], masks: [PenMask] = []) -> PaintedMark {
    PaintedMark(index: index, nodes: nodes, masks: masks, duration: 0.5, start: 0)
}

private func painted(_ nodes: [PaintNode], masks: [PenMask] = []) -> PaintedMark { painted(0, nodes, masks: masks) }

@MainActor
@Suite struct LifecycleTests {
    @Test func treeAndConfigure() {
        let rig = Rig(width: 1000, points: 500)
        let p = rig.painter
        #expect(p.stageLayer.isGeometryFlipped)
        #expect(p.canvasLayer.sublayers?.map { $0 } .count == 4)
        #expect(p.canvasLayer.sublayers?[0] === rig.group(.under))
        #expect(p.canvasLayer.sublayers?[3] === rig.group(.words))
        #expect(p.stageLayer.bounds == CGRect(x: 0, y: 0, width: 500, height: 400))
        #expect(p.canvasLayer.affineTransform().a == 0.5)
        #expect(rig.group(.main).bounds == CGRect(x: 0, y: 0, width: 1000, height: 800))
    }

    @Test func resetEmptiesAndBumpsGeneration() {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([ink(1)], masks: [mask(1)])]))
        #expect(rig.painter.unitCount == 1)
        rig.painter.reset()
        #expect(rig.painter.generation == 1)
        #expect(rig.painter.unitCount == 0)
        #expect(rig.group(.main).sublayers == nil || rig.group(.main).sublayers?.isEmpty == true)
    }

    @Test func fadeOutForwardsNotRemoved() throws {
        let rig = Rig()
        rig.painter.fadeOut(to: 0, duration: 0.3)
        let a = try #require(rig.basic("fadeOut", on: rig.painter.stageLayer))
        #expect(a.fillMode == .forwards && !a.isRemovedOnCompletion && a.duration == 0.3)
    }
}

@MainActor
@Suite struct InkTests {
    @Test func containerFrameAndMaskAnimation() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([ink(1)], masks: [mask(1, duration: 0.5, delay: 0.2)])]))
        let unit = try #require(rig.painter.layer(forUnit: 1))
        let container = try #require(unit.superlayer)
        #expect(container.value(forKey: "helpiiMaskedContainer") as? Bool == true)
        #expect(container.value(forKey: "helpiiMaskID") as? Int == 1)
        // centreline box (10,10,100,0) grown 8/2+2 = 6
        #expect(container.bounds == CGRect(x: 4, y: 4, width: 112, height: 12))
        let m = try #require(container.mask as? CAShapeLayer)
        #expect(m.lineWidth == 8 && m.lineCap == .round && m.lineJoin == .round && m.fillColor == nil)
        let a = try #require(rig.basic("strokeEnd", on: m))
        #expect(a.fromValue as? Double == 0 && a.toValue as? Double == 1)
        #expect(a.beginTime == 100.2 && a.duration == 0.5 && a.fillMode == .backwards && a.isRemovedOnCompletion)
        #expect(m.strokeEnd == 1)
        #expect(unit.opacity == 0.8)
    }

    @Test func haloAndInkShareOneContainer() throws {
        let rig = Rig()
        let halo = node(1, .halo(HaloNode(path: square, band: HaloBand(colour: "#080E1E", opacity: 0.16, width: 7), maskID: 1)))
        rig.painter.apply(PaintBatch(marks: [painted([halo, ink(2)], masks: [mask(1)])]))
        let a = try #require(rig.painter.layer(forUnit: 1) as? CAShapeLayer)
        let b = try #require(rig.painter.layer(forUnit: 2))
        #expect(a.superlayer === b.superlayer)
        #expect(a.superlayer?.sublayers?.first === a)
        #expect(a.lineWidth == 7 && a.lineJoin == .round)
        #expect(rig.group(.main).sublayers?.count == 1)
    }

    @Test func differentMaskGetsNewContainer() {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([ink(1, maskID: 1), ink(2, maskID: 2)], masks: [mask(1), mask(2)])]))
        #expect(rig.group(.main).sublayers?.count == 2)
    }

    @Test func maskRemovedAfterEndIfDone() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([ink(1)], masks: [mask(1, duration: 0.5)])]))
        let container = try #require(rig.painter.layer(forUnit: 1)?.superlayer)
        #expect(abs((rig.scheduler.items.last?.delay ?? 0) - 0.55) < 1e-9) // end + 0.05
        rig.time = 100.56
        container.mask?.removeAllAnimations()
        rig.scheduler.runAll()
        #expect(container.mask == nil)
    }

    @Test func staleGenerationNeverTouched() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([ink(1)], masks: [mask(1)])]))
        rig.painter.reset()
        rig.time = 200
        #expect(rig.scheduler.items.allSatisfy { $0.handle.cancelled })
    }

    @Test func keepsMasksWhenRemovalDisabled() throws {
        let rig = Rig()
        rig.painter.removesFinishedPenMasks = false
        rig.painter.apply(PaintBatch(marks: [painted([ink(1)], masks: [mask(1)])]))
        #expect(rig.scheduler.items.isEmpty)
    }

    @Test func glowContainerBelowInk() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([ink(1, glow: InkGlow(opacity: 0.5, radius: 4, maskWidth: 12))], masks: [mask(1)])]))
        let holder = try #require(rig.painter.layer(forUnit: 1)?.superlayer)
        let subs = try #require(rig.group(.main).sublayers)
        #expect(subs.count == 2 && subs[1] === holder)
        let glow = subs[0]
        #expect(glow.value(forKey: "helpiiGlowRadius") as? Double == 4)
        #expect(holder.value(forKey: "helpiiGlowContainer") as? CALayer === glow)
        let m = try #require(glow.mask as? CAShapeLayer)
        #expect(m.lineWidth == 12 && m.shadowRadius == 4 && m.shadowOpacity == 1)
        let inner = try #require(glow.sublayers?.first)
        #expect(inner.shadowOpacity == 0.5 && inner.shadowRadius == 4 && inner.shadowPath != nil)
    }

    @Test func grainMaskOnInkNotContainer() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([ink(1, grain: true)], masks: [mask(1)])]))
        let shape = try #require(rig.painter.layer(forUnit: 1))
        let m = try #require(shape.mask)
        #expect(m.contents != nil && m.contentsGravity == .resize)
        #expect(m.bounds == CGRect(x: 8, y: 4, width: 104, height: 12))
    }

    @Test func resetUnitReplaces() {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([ink(1)], masks: [mask(1)])]))
        rig.painter.apply(PaintBatch(marks: [painted([ink(1, maskID: 2)], masks: [mask(2)])]))
        #expect(rig.painter.unitCount == 1)
        #expect(rig.group(.main).sublayers?.count == 1)
    }

    @Test func removingLastChildRemovesContainer() {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([ink(1)], masks: [mask(1)])]))
        rig.painter.remove(1)
        #expect((rig.group(.main).sublayers ?? []).isEmpty)
    }

    @Test func depthOrdersRepaints() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([ink(1, maskID: 1, depth: 1), ink(2, maskID: 2, depth: 3)], masks: [mask(1), mask(2)])]))
        rig.painter.apply(PaintBatch(marks: [painted(5, [ink(3, maskID: 3, depth: 2)], masks: [mask(3)])]))
        let middle = try #require(rig.painter.layer(forUnit: 3)?.superlayer)
        #expect(rig.group(.main).sublayers?[1] === middle)
    }
}

@MainActor
@Suite struct EffectTests {
    @Test func washedFillGrows10PercentAndFades() throws {
        let rig = Rig()
        let fill = node(1, .fill(FillNode(path: square, colour: "#00FF00", opacity: 0.5, washed: true, translate: CGPoint(x: 0.8, y: 1))), animation: spec(.fadein, duration: 0.35, delay: 0.18))
        rig.painter.apply(PaintBatch(marks: [painted([fill])]))
        let layer = try #require(rig.painter.layer(forUnit: 1))
        #expect(!(layer is CAShapeLayer))
        #expect(layer.bounds == CGRect(x: 0, y: 5.2, width: 120, height: 9.6))
        #expect(layer.contentsGravity == .resize && layer.contentsScale == 2)
        #expect(layer.affineTransform().tx == 0.8)
        let f = try #require(rig.basic("opacity", on: layer))
        #expect(f.beginTime == 100.18 && f.duration == 0.35)
    }

    @Test func lateWashOfOldGenerationDropped() {
        var pending: [@Sendable () -> Void] = []
        let scheduler = ManualScheduler()
        let p = CanvasPainter(textShaper: FixedShaper(), scheduler: scheduler, now: { 1 }, reduceMotion: { false }, washRunner: { pending.append($0) })
        p.configure(canvasWidth: 1000, canvasHeight: 800, pointsWidth: 1000, backing: 1)
        let fill = node(1, .fill(FillNode(path: square, colour: "#00FF00", opacity: 1, washed: true, translate: nil)))
        p.apply(PaintBatch(marks: [painted([fill])]))
        let layer = p.layer(forUnit: 1)
        p.reset()
        pending.forEach { $0() }
        #expect(layer?.contents == nil)
    }

    @Test func wash_contentsSetWhenCurrent() throws {
        let rig = Rig()
        let fill = node(1, .fill(FillNode(path: square, colour: "#00FF00", opacity: 1, washed: true, translate: nil)))
        rig.painter.apply(PaintBatch(marks: [painted([fill])]))
        #expect(try #require(rig.painter.layer(forUnit: 1)).contents != nil)
    }

    @Test func discPopsAboutCentreAndSpotsAreSilent() throws {
        let rig = Rig()
        let dot = node(1, mark: 0, .disc(DiscNode(centre: CGPoint(x: 50, y: 60), radius: 5, colour: "#FF0000")), animation: spec(.pop, duration: 0.25))
        let spot = node(2, mark: 1, .disc(DiscNode(centre: CGPoint(x: 5, y: 6), radius: 0.1, colour: "#FFFFFF")), animation: spec(.pop, duration: 0.25))
        rig.painter.apply(PaintBatch(marks: [painted(0, [dot]), painted(1, [spot])]))
        let layer = try #require(rig.painter.layer(forUnit: 1))
        #expect(layer.position == CGPoint(x: 50, y: 60))
        let a = try #require(rig.basic("transform.scale", on: layer))
        #expect(a.fromValue as? Double == 0)
        #expect(rig.strokes.count == 1 && rig.strokes[0].count == 1)
        #expect(rig.strokes[0][0].points == [CGPoint(x: 50, y: 60)])
        #expect((rig.painter.layer(forUnit: 2) as? CAShapeLayer)?.fillColor == nil)
    }

    @Test func highlightMultiplySwipeAboutOrigin() throws {
        let rig = Rig()
        let h = node(1, group: .hl, .highlight(HighlightNode(path: .data("M10 20 L110 20 L110 40 L10 40 Z"), colour: "#FFEE00", opacity: 0.72, multiply: true, origin: CGPoint(x: 10, y: 20))), animation: spec(.swipe, duration: 0.35))
        rig.painter.apply(PaintBatch(marks: [painted([h])]))
        let layer = try #require(rig.painter.layer(forUnit: 1))
        #expect(layer.compositingFilter as? String == "multiplyBlendMode")
        #expect(layer.anchorPoint == .zero && layer.position == CGPoint(x: 10, y: 20))
        #expect(rig.basic("transform.scale.x", on: layer) != nil)
        #expect(rig.strokes[0][0].points == [CGPoint(x: 10, y: 30), CGPoint(x: 110, y: 30)])
    }

    @Test func noMultiplyOnSky() throws {
        let rig = Rig()
        let h = node(1, group: .hl, .highlight(HighlightNode(path: .data("M0 0 L10 0 L10 10 Z"), colour: "#FFEE00", opacity: 0.72, multiply: false, origin: .zero)))
        rig.painter.apply(PaintBatch(marks: [painted([h])]))
        #expect(try #require(rig.painter.layer(forUnit: 1)).compositingFilter == nil)
    }
}

@MainActor
@Suite struct MarqueeTests {
    private let box = MarqueeBox(x: 100, y: 100, w: 200, h: 100, radius: 8)

    @Test func lineHasFourLayersSpringAndStroke() throws {
        let rig = Rig(width: 1000, points: 500)
        let line = node(1, .marqueeLine(MarqueeLineNode(box: box, colour: "#FF0000", strokeWidth: 7, dashOn: 16, dashOff: 10)), animation: spec(.marquee, duration: 0.55))
        rig.painter.apply(PaintBatch(marks: [painted([line])]))
        let c = try #require(rig.painter.layer(forUnit: 1))
        #expect(c.bounds == CGRect(x: 60, y: 60, width: 280, height: 180)) // grown 20u = 40
        let subs = try #require(c.sublayers as? [CAShapeLayer])
        #expect(subs.count == 4)
        let (ghost, main, band, knob) = (subs[0], subs[1], subs[2], subs[3])
        #expect(main.shadowOpacity == 0.55 && main.shadowRadius == 24)
        #expect(main.lineDashPattern == [16, 10])
        #expect(ghost.lineWidth == 2 && ghost.lineDashPattern == [10, 12])
        #expect(band.lineWidth == 3 && band.lineDashPattern == [8, 8])
        #expect(knob.lineWidth == 4 && knob.bounds.width == 14)
        let spring = try #require(rig.animation("path", on: main) as? CASpringAnimation)
        #expect(abs(spring.stiffness - 172.4) < 0.1 && abs(spring.damping - 17.86) < 0.1 && spring.mass == 1)
        #expect(spring.duration == spring.settlingDuration)
        let ghostFade = try #require(rig.basic("opacity", on: ghost))
        #expect(abs(ghostFade.duration - 0.66) < 1e-9 && ghostFade.beginTime == 100)
        let bandFade = try #require(rig.basic("opacity", on: band))
        #expect(abs(bandFade.beginTime - 100.22) < 1e-9 && abs(bandFade.duration - 0.44) < 1e-9)
        let knobFade = try #require(rig.basic("opacity", on: knob))
        #expect(abs(knobFade.beginTime - 100.8) < 1e-9 && knobFade.duration == 0.3)
        let stroke = try #require(rig.strokes.first?.first)
        #expect(stroke.points == [CGPoint(x: 104, y: 102), CGPoint(x: 300, y: 200)])
        #expect(stroke.timing.y1 == 0.85)
    }

    @Test func tintOnlySpringsItsPath() throws {
        let rig = Rig()
        let tint = node(1, .marqueeTint(MarqueeTintNode(box: box, colour: "#FF0000", opacity: 0.07)), animation: spec(.marquee, duration: 0.55))
        rig.painter.apply(PaintBatch(marks: [painted([tint])]))
        let c = try #require(rig.painter.layer(forUnit: 1))
        let s = try #require(c.sublayers?.first as? CAShapeLayer)
        #expect(c.sublayers?.count == 1)
        #expect(rig.animation("path", on: s) is CASpringAnimation)
        #expect(rig.strokes.isEmpty)
    }

    @Test func noHelpersWithoutSpec() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([node(1, .marqueeLine(MarqueeLineNode(box: box, colour: "#FF0000", strokeWidth: 3, dashOn: 8, dashOff: 5)))])]))
        #expect(try #require(rig.painter.layer(forUnit: 1)).sublayers?.count == 1)
    }
}

@MainActor
@Suite struct TextTests {
    private func text(_ s: String, size: Double = 20, fill: String = "#FF0000", knockout: String? = nil, width: Double? = nil, rotation: Double? = nil) -> TextNode {
        let d = TextDescription(family: "sans-serif", size: size, weight: 400, anchor: .start, baseline: "auto", x: 100, y: 200, lines: [TextDescription.Line(x: 100, dy: 0, text: s)])
        return TextNode(description: d, fill: fill, weight: nil, rotation: rotation, rotationCentre: rotation != nil ? CGPoint(x: 100, y: 200) : nil, knockoutColour: knockout, knockoutWidth: width, nudge: nil, box: Box(100, 190, 10, 10))
    }

    @Test func writeStaggersAlong() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([node(1, group: .words, .text(text("ab")), animation: spec(.write, duration: 1))])]))
        let word = try #require(rig.painter.layer(forUnit: 1))
        let letters = try #require(word.sublayers)
        #expect(letters.count == 2)
        // D=1: letter 0.16, span 0.84, total 20; along 5 and 15.
        let a0 = try #require(rig.animation("write", on: letters[0]) as? CAAnimationGroup)
        let a1 = try #require(rig.animation("write", on: letters[1]) as? CAAnimationGroup)
        #expect(abs(a0.beginTime - (100 + 0.84 * 5 / 20)) < 1e-9)
        #expect(abs(a1.beginTime - (100 + 0.84 * 15 / 20)) < 1e-9)
        #expect(a0.duration == 0.16 && a0.fillMode == .backwards)
        // Anchored at (x + advance/2, baseline − 0.32·fs).
        #expect(letters[0].position == CGPoint(x: 105, y: 193.6))
        let move = try #require(a0.animations?.last as? CABasicAnimation)
        let from = try #require(move.fromValue as? NSValue).caTransform3DValue
        #expect(abs(from.m11 - 0.86) < 1e-9 && abs(from.m42 - 1.2) < 1e-9)
    }

    @Test func penStrokePerLineLinear() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([node(1, group: .words, .text(text("ab")), animation: spec(.write, duration: 1))])]))
        let s = try #require(rig.strokes.first?.first)
        #expect(s.points == [CGPoint(x: 100, y: 194), CGPoint(x: 120, y: 194)])
        #expect(s.timing.x1 == 0 && s.timing.y2 == 1)
        #expect(abs(s.beginTime - 100.08) < 1e-9)
        #expect(abs(s.duration - 0.84) < 1e-9)
    }

    @Test func glowStackForExactFill() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([node(1, group: .words, .text(text("a", fill: "#FFFFFF", knockout: "#000000", width: 9)), animation: spec(.write, duration: 1))])]))
        let word = try #require(rig.painter.layer(forUnit: 1))
        let parts = try #require(word.sublayers)
        #expect(parts.count == 3) // halos, wide, glyph
        #expect((parts[0].sublayers?.first as? CAShapeLayer)?.lineWidth == 9)
        #expect(parts[1].shadowRadius == 1.5 && parts[1].shadowOffset.height == 1)
        let glyph = try #require(parts[2] as? CAShapeLayer)
        #expect(glyph.shadowRadius == 0.6 && glyph.shadowPath != nil)
        #expect(glyph.lineJoin == .round && glyph.lineWidth > 0)
    }

    /// A card's words: a letter's halo painted over the letter before it cut that letter's right side off.
    @Test func everyHaloSitsUnderEveryLetter() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([node(1, group: .words, .text(text("abc", fill: "#15171C", knockout: "#F0F2F6", width: 9)), animation: spec(.write, duration: 1))])]))
        let word = try #require(rig.painter.layer(forUnit: 1))
        let parts = try #require(word.sublayers)
        let halos = try #require(parts.first?.sublayers)
        #expect(halos.count == 3)
        #expect(halos.allSatisfy { $0.animation(forKey: "write") != nil })
        #expect(parts.first?.bounds == word.bounds)
        // Nothing above the halo layer is filled with the knockout colour.
        #expect(parts.dropFirst().allSatisfy { ($0 as? CAShapeLayer)?.lineWidth != 9 })
    }

    @Test func noGlowOnOtherFills() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([node(1, group: .words, .text(text("a")), animation: spec(.write, duration: 1))])]))
        #expect(try #require(rig.painter.layer(forUnit: 1)).sublayers?.count == 1)
    }

    @Test func snappingStopsUnderRotation() throws {
        let rig = Rig() // pxu 2, fs 20 → 40 ≥ 33.5, grid 1 px = 0.5 unit
        let d = TextDescription(family: "x", size: 20, weight: 400, anchor: .start, baseline: "auto", x: 100.3, y: 200.3, lines: [TextDescription.Line(x: 100.3, dy: 0, text: "a")])
        var t = text("a")
        t.description = d
        rig.painter.apply(PaintBatch(marks: [painted([node(1, group: .words, .text(t))])]))
        let snapped = try #require((rig.painter.layer(forUnit: 1)?.sublayers?.first as? CAShapeLayer)?.path?.boundingBoxOfPath)
        #expect(snapped.minX == 100)
        var r = t
        r.rotation = 10
        r.rotationCentre = .zero
        rig.painter.apply(PaintBatch(marks: [painted([node(2, group: .words, .text(r))])]))
        let free = try #require((rig.painter.layer(forUnit: 2)?.sublayers?.first as? CAShapeLayer)?.path?.boundingBoxOfPath)
        #expect(abs(free.minX - 100.3) < 1e-6)
    }

    @Test func fadeinWholeWord() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([node(1, group: .words, .text(text("ab")), animation: spec(.fadein, duration: 0.3))])]))
        let word = try #require(rig.painter.layer(forUnit: 1))
        #expect(rig.basic("opacity", on: word) != nil)
        #expect(rig.strokes.isEmpty)
    }

    @Test func coreTextShaperAnchorsAndMeasures() {
        let shaper = CoreTextShaper()
        let d = TextDescription(family: "sans-serif", size: 24, weight: 400, anchor: .end, baseline: "text-before-edge", x: 100, y: 50, lines: [TextDescription.Line(x: 100, dy: 0, text: "Hi")])
        let s = shaper.shape(d)
        #expect(s.lines[0].width > 0)
        #expect(abs(s.lines[0].x + s.lines[0].width - 100) < 1e-6)
        #expect(abs(s.lines[0].baseline - (50 + s.ascent)) < 1e-6)
        #expect(s.lines[0].glyphs.count == 2 && s.lines[0].glyphs[0].path != nil)
        #expect(shaper.width(of: "Hi", family: "sans-serif", size: 24, weight: 400) == s.lines[0].width)
    }

    @Test func syntheticBoldOnlyForFacesWithoutWeight() {
        let shaper = CoreTextShaper()
        let line = [TextDescription.Line(x: 0, dy: 0, text: "a")]
        // No bold cut of the hand face here: it takes the stroke. Georgia has a real bold.
        let heavy = shaper.shape(TextDescription(family: "'Patrick Hand', cursive", size: 18, weight: 700, anchor: .start, baseline: "auto", x: 0, y: 0, lines: line))
        #expect(abs(heavy.syntheticBoldWidth - TextShaping.syntheticBoldWidth(fontSize: 18)) < 1e-9)
        let system = shaper.shape(TextDescription(family: "system-ui", size: 18, weight: 700, anchor: .start, baseline: "auto", x: 0, y: 0, lines: line))
        #expect(system.syntheticBoldWidth == 0)
    }

    @Test func missingBundledFontFallsBack() {
        let s = CoreTextShaper().shape(TextDescription(family: "'Patrick Hand', cursive", size: 20, weight: 400, anchor: .start, baseline: "auto", x: 0, y: 0, lines: [TextDescription.Line(x: 0, dy: 0, text: "x")]))
        #expect(s.lines[0].width > 0)
    }

    @Test func barlowCutsAreTheBundledOnes() {
        #expect(CoreTextShaper.barlowCut(weight: 400).hasSuffix("Regular"))
        #expect(CoreTextShaper.barlowCut(weight: 500).hasSuffix("Medium"))
        #expect(CoreTextShaper.barlowCut(weight: 700).hasSuffix("SemiBold"))
    }
}

@MainActor
@Suite struct PhotoTests {
    private func image() -> CGImage {
        CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
    }

    private func photo(_ q: String, id: Int = 1) -> PaintNode {
        node(id, .photo(PhotoNode(box: Box(10, 10, 100, 80), query: q, radius: 6, rotation: 90)), animation: spec(.fadein, duration: 0.5, delay: 1))
    }

    @Test func baseLayer() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([photo("bike")])]))
        let l = try #require(rig.painter.layer(forUnit: 1))
        #expect(l.position == CGPoint(x: 60, y: 50))
        #expect(l.cornerRadius == 6 && l.masksToBounds && l.contentsGravity == .resizeAspectFill && l.minificationFilter == .trilinear)
        #expect(abs(l.transform.m12 - 1) < 1e-9)
        #expect(l.backgroundColor != nil)
    }

    @Test func faviconQuirkEndsAtOne() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([photo("favicon:a.com")])]))
        let l = try #require(rig.painter.layer(forUnit: 1))
        #expect(l.opacity == 1 && l.backgroundColor == nil && l.contentsGravity == .resizeAspect)
    }

    @Test func arrivals() throws {
        let rig = Rig()
        var done: ((CGImage?) -> Void)?
        rig.painter.photoImageProvider = { _, c in done = c }
        rig.painter.apply(PaintBatch(marks: [painted([photo("bike")])]))
        let l = try #require(rig.painter.layer(forUnit: 1))
        done?(nil)
        #expect(l.sublayers == nil)
        rig.time = 100.5 // before the promised 101
        done?(image())
        let still = try #require(l.sublayers?.first)
        #expect(rig.animation("photoArrives", on: still) == nil)
        rig.time = 105
        done?(image())
        let late = try #require(l.sublayers?.last)
        let g = try #require(rig.animation("photoArrives", on: late) as? CAAnimationGroup)
        #expect(g.duration == 0.45 && g.beginTime == 105)
    }
}

@MainActor
@Suite struct WindowTests {
    private func window(_ w: Double = 400, _ h: Double = 300, board: String = "dots", title: String? = "My Card") -> WindowNode {
        WindowNode(box: Box(100, 100, w, h), header: 28, title: title, board: board, background: nil, tint: nil, tintAlpha: nil)
    }

    private func tags(_ layer: CALayer, _ key: String) -> [CALayer] {
        var out: [CALayer] = layer.value(forKey: key) != nil ? [layer] : []
        for s in layer.sublayers ?? [] { out += tags(s, key) }
        return out
    }

    @Test func treeShape() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([node(1, .window(window()), animation: spec(.fadein, duration: 0.45))])]))
        let outer = try #require(rig.painter.layer(forUnit: 1))
        #expect(outer.value(forKey: "helpiiWindow") as? Bool == true)
        #expect(outer.shadowOpacity == 0.08 && outer.shadowRadius == 6 && outer.shadowOffset == CGSize(width: 0, height: 3))
        let inside = try #require(tags(outer, "helpiiWindowInside").first)
        #expect(outer.sublayers?.first === inside)
        #expect(inside.cornerRadius == 10 && inside.masksToBounds)
        #expect(tags(outer, "helpiiWindowTitleBar").count == 4)
        #expect(tags(outer, "helpiiWindowTitle").count == 1)
        let border = try #require(tags(outer, "helpiiWindowBorderLine").first as? CAShapeLayer)
        #expect(border.lineWidth == 1 && border.mask?.sublayers?.count == 24)
        #expect(outer.sublayers?.last === border)
        let gradient = try #require(tags(outer, "helpiiWindowTitleBar").first as? CAGradientLayer)
        #expect(gradient.colors?.count == 3 && gradient.startPoint == CGPoint(x: 0, y: 0.5))
        #expect(rig.basic("opacity", on: outer) != nil)
        #expect(rig.basic("transform.scale", on: outer)?.fromValue as? Double == 0.96)
        #expect(rig.strokes[0][0].points == [CGPoint(x: 300, y: 250)])
    }

    @Test func plainHasNoBoardLayer() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([node(1, .window(window(board: "plain")))])]))
        let hoisted0 = try #require(rig.painter.layer(forUnit: 1))
        let inside = try #require(tags(hoisted0, "helpiiWindowInside").first)
        #expect(inside.sublayers?.count == 4)
    }

    @Test func morphKeepsUnitAndAnimates() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted(3, [node(1, mark: 3, .window(window()))])]))
        let old = try #require(rig.painter.layer(forUnit: 1))
        rig.painter.apply(PaintBatch(windowUpdates: [WindowUpdate(markIndex: 3, nodeID: 1, box: Box(100, 80, 500, 400), board: "plain")]))
        let new = try #require(rig.painter.layer(forUnit: 1))
        #expect(new !== old && old.superlayer == nil && new.superlayer === rig.group(.main))
        #expect(rig.group(.main).sublayers?.count == 1)
        let inside = try #require(tags(new, "helpiiWindowInside").first)
        let bounds = try #require(rig.basic("grow.bounds", on: inside))
        #expect(bounds.duration == 0.5 && bounds.fromValue as? NSValue == NSValue(rect: CGRect(x: 100, y: 100, width: 400, height: 300)))
        let bar = try #require(tags(new, "helpiiWindowTitleBar").first)
        let move = try #require(rig.basic("grow.position", on: bar))
        #expect((move.fromValue as? NSValue)?.pointValue == CGPoint(x: bar.position.x, y: bar.position.y + 20))
        #expect(rig.animation("grow.shadowPath", on: new) != nil)
        #expect(rig.animation("grow.path", on: try #require(tags(new, "helpiiWindowBorderLine").first)) != nil)
        let title = try #require(tags(new, "helpiiWindowTitle").first)
        let titleMove = try #require(rig.basic("grow.position", on: title))
        #expect((titleMove.fromValue as? NSValue)?.pointValue.x == title.position.x - 50)
    }

    @Test func reSettingWindowMorphs() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([node(1, .window(window()))])]))
        rig.painter.apply(PaintBatch(marks: [painted([node(1, .window(window(500)))])]))
        #expect(rig.group(.main).sublayers?.count == 1)
        #expect(rig.added.contains { $0.key == "grow.bounds" })
    }

    @Test func reduceMotionSkipsMorphAnimation() {
        let rig = Rig()
        rig.reduce = true
        rig.painter.apply(PaintBatch(marks: [painted(3, [node(1, mark: 3, .window(window()))])]))
        rig.painter.apply(PaintBatch(windowUpdates: [WindowUpdate(markIndex: 3, nodeID: 1, box: Box(100, 80, 500, 400), board: nil)]))
        #expect(!rig.added.contains { $0.key.hasPrefix("grow.") })
    }

    @Test func reduceMotionDoesNotTouchPenOrFade() throws {
        let rig = Rig()
        rig.reduce = true
        rig.painter.apply(PaintBatch(marks: [painted([ink(1)], masks: [mask(1)])]))
        #expect(rig.added.contains { $0.key == "strokeEnd" })
    }

    @Test func equalRectsNoGrowth() {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted(3, [node(1, mark: 3, .window(window()))])]))
        rig.painter.apply(PaintBatch(windowUpdates: [WindowUpdate(markIndex: 3, nodeID: 1, box: Box(100, 100, 400, 300), board: "grid")]))
        #expect(!rig.added.contains { $0.key.hasPrefix("grow.") })
    }

    @Test func renderedHeaderBandCoversHeadUnits() throws {
        let rig = Rig(shaper: CoreTextShaper(), width: 200, points: 200)
        rig.painter.configure(canvasWidth: 200, canvasHeight: 200, pointsWidth: 200, backing: 1)
        rig.painter.apply(PaintBatch(marks: [painted([node(1, .window(WindowNode(box: Box(0, 0, 200, 200), header: 40, title: nil, board: "plain", background: "#00FF00", tint: "#FF0000", tintAlpha: 1)))])]))
        let ctx = try #require(CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 800, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        rig.painter.stageLayer.render(in: ctx)
        let data = try #require(ctx.makeImage()?.dataProvider?.data) as Data
        // `render(in:)` ignored the root's flip here: canvas y = 0 lands on the last data row. So this pins the band's extent in canvas space, not on-screen orientation.
        func pixel(_ x: Int, _ canvasY: Int) -> (UInt8, UInt8) { (data[(199 - canvasY) * 800 + x * 4], data[(199 - canvasY) * 800 + x * 4 + 1]) }
        let bar = pixel(100, 20), body = pixel(100, 100)
        #expect(bar.0 > 200 && bar.1 < 80) // tint red over the bar
        #expect(body.1 > 200 && body.0 < 80) // background green below it
    }
}

@MainActor
@Suite struct EditTests {
    @Test func unpaintRunsPenBackThenRemoves() throws {
        let rig = Rig()
        let fillNode = node(2, mark: 1, .fill(FillNode(path: square, colour: "#00FF00", opacity: 1, washed: false, translate: nil)))
        rig.painter.apply(PaintBatch(marks: [painted(0, [ink(1)], masks: [mask(1)]), painted(1, [fillNode])]))
        let container = try #require(rig.painter.layer(forUnit: 1)?.superlayer)
        rig.time = 101
        container.mask?.removeAllAnimations()
        rig.scheduler.runAll()
        #expect(container.mask == nil)

        rig.painter.apply(PaintBatch(motions: [.unpaint(masks: [1], fades: [2], nodes: [1, 2], at: 0.1, duration: 0.4, curve: .editMotion)]))
        let restored = try #require(container.mask as? CAShapeLayer) // the mask comes back for the edit
        let a = try #require(rig.basic("helpiiEditStrokeEnd", on: restored))
        #expect(a.fromValue as? Double == 1 && a.toValue as? Double == 0)
        #expect(a.beginTime == 101.1 && a.duration == 0.4 && a.fillMode == .forwards && !a.isRemovedOnCompletion)
        let hoisted0 = try #require(rig.painter.layer(forUnit: 2))
        let fade = try #require(rig.basic("helpiiEditOpacity", on: hoisted0))
        #expect(fade.toValue as? Double == 0)
        rig.scheduler.runAll()
        #expect(rig.painter.unitCount == 0)
        #expect((rig.group(.main).sublayers ?? []).isEmpty)
    }

    @Test func glideWrapsAndSetsModel() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([ink(1)], masks: [mask(1)])]))
        let container = try #require(rig.painter.layer(forUnit: 1)?.superlayer)
        let to = MarkTransform(k: 2, tx: 5, ty: 6)
        rig.painter.apply(PaintBatch(motions: [.glide(items: [GlideItem(node: 1, from: .identity, to: to)], at: 0, duration: 0.5, curve: .editMotion)]))
        let wrapper = try #require(container.superlayer)
        #expect(wrapper.value(forKey: "helpiiWrapper") as? Bool == true)
        #expect(wrapper.superlayer === rig.group(.main))
        #expect(wrapper.affineTransform().a == 2 && wrapper.affineTransform().tx == 5)
        let first = try #require(rig.basic("helpiiEditTransform-100.0", on: wrapper))
        #expect(first.fillMode == .both)
        rig.time = 101
        rig.painter.apply(PaintBatch(motions: [.glide(items: [GlideItem(node: 1, from: to, to: .identity)], at: 0, duration: 0.5, curve: .editMotion)]))
        #expect(container.superlayer === wrapper)
        #expect(try #require(rig.basic("helpiiEditTransform-101.0", on: wrapper)).fillMode == .forwards)
    }

    @Test func nodeTransformWraps() throws {
        let rig = Rig()
        var n = ink(1)
        n.transform = MarkTransform(k: 1, tx: 7, ty: 0)
        rig.painter.apply(PaintBatch(marks: [painted([n], masks: [mask(1)])]))
        let wrapper = try #require(rig.painter.wrapper(forUnit: 1))
        #expect(wrapper.affineTransform().tx == 7)
    }

    @Test func propAndStop() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([ink(1, glow: InkGlow(opacity: 0.5, radius: 4, maskWidth: 12))], masks: [mask(1)])]))
        let layer = try #require(rig.painter.layer(forUnit: 1))
        rig.painter.setOpacity(0.3, unit: 1)
        #expect(layer.opacity == 0.3)
        #expect(rig.group(.main).sublayers?.first?.opacity == 0.3) // glow too
        rig.painter.setDash(0.25, mask: 1)
        #expect((layer.superlayer?.mask as? CAShapeLayer)?.strokeEnd == 0.75)
        rig.painter.setTransform(SVGTransform.parse("nope"), unit: 1)
        #expect(layer.affineTransform().isIdentity)
        rig.painter.stop(unit: 1)
        rig.painter.stop(mask: 1)
    }

    @Test func curveFallsBackToEaseInOut() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([ink(1)], masks: [mask(1)])]))
        rig.painter.motionOpacity(unit: 1, from: 1, to: 0, begin: 100, duration: 0, curve: nil)
        let hoisted0 = try #require(rig.painter.layer(forUnit: 1))
        let a = try #require(rig.basic("helpiiEditOpacity", on: hoisted0))
        #expect(a.duration == 0.001)
        #expect(a.timingFunction == CAMediaTimingFunction(name: .easeInEaseOut))
    }
}

@MainActor
@Suite struct CardLayerTests {
    @Test func dragMovesTopLayersOnceAndRestores() throws {
        let rig = Rig()
        let halo = node(1, .halo(HaloNode(path: square, band: HaloBand(colour: "#080E1E", opacity: 0.16, width: 7), maskID: 1)))
        rig.painter.apply(PaintBatch(marks: [painted([halo, ink(2)], masks: [mask(1)])]))
        let container = try #require(rig.painter.layer(forUnit: 2)?.superlayer)
        let start = container.position
        rig.painter.beginCardDrag(units: [1, 2])
        rig.painter.updateCardDrag(dx: 5, dy: 6)
        #expect(container.position == CGPoint(x: start.x + 5, y: start.y + 6))
        rig.painter.endCardDrag()
        #expect(container.position == start)
    }

    @Test func isolationHidesOthersAndUndoes() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted(0, [ink(1, maskID: 1)], masks: [mask(1)]), painted(1, [ink(2, maskID: 2, mark: 1)], masks: [mask(2)])]))
        let a = try #require(rig.painter.layer(forUnit: 1)?.superlayer), b = try #require(rig.painter.layer(forUnit: 2)?.superlayer)
        rig.painter.isolate(keeping: [1])
        #expect(!a.isHidden && b.isHidden)
        rig.painter.endIsolation()
        #expect(!b.isHidden)
    }

    @Test func backdropAlphaIndexAndFades() throws {
        let rig = Rig()
        rig.painter.fadeInBackdrop()
        let b = try #require(rig.painter.stageLayer.sublayers?.first)
        #expect(b.backgroundColor?.alpha == 0.42)
        #expect(rig.basic("fadeIn", on: b)?.duration == 0.3)
        rig.painter.fadeOutBackdrop()
        #expect(rig.basic("fadeOut", on: b)?.duration == 0.25)
    }

    @Test func backdropUnderReduceMotion() throws {
        let rig = Rig()
        rig.reduce = true
        rig.painter.fadeInBackdrop()
        let b = try #require(rig.painter.stageLayer.sublayers?.first)
        #expect(rig.basic("fadeIn", on: b) == nil)
        rig.painter.fadeOutBackdrop()
        #expect(b.superlayer == nil)
    }
}

private struct Sched: PaintScheduling {
    var start: Double
    var scale: Double
    var realEnd: Double
}

@MainActor
@Suite struct CallbackTests {
    @Test func strokesSortedByBeginTimingsMerged() throws {
        let rig = Rig()
        let late = painted(0, [ink(1, maskID: 1)], masks: [mask(1, duration: 0.5, delay: 1)])
        let early = painted(1, [ink(2, maskID: 2, mark: 1)], masks: [mask(2, duration: 0.5, delay: 0)])
        rig.painter.apply(PaintBatch(marks: [late, early]))
        #expect(rig.strokes.count == 1)
        #expect(rig.strokes[0].map(\.beginTime) == [100, 101])
        #expect(rig.timings[0].map(\.mark) == [0, 1])
        #expect(rig.timings[0][0].beginTime == 101 && rig.timings[0][0].endTime == 101.5)
        #expect(rig.timings[0][0].penStrokes.count == 1)
    }

    @Test func scheduleWidensEnd() throws {
        let rig = Rig()
        let schedules: [Int: any PaintScheduling] = [0: Sched(start: 50, scale: 1, realEnd: 53)]
        rig.painter.apply(PaintBatch(marks: [painted(0, [ink(1)], masks: [mask(1, duration: 0.5)])], schedules: schedules))
        #expect(rig.timings[0][0].endTime == 103)
    }

    @Test func emptyBatchFiresNothing() {
        let rig = Rig()
        rig.painter.apply(PaintBatch())
        #expect(rig.strokes.isEmpty && rig.timings.isEmpty)
    }

    @Test func declaredAtSetsBegin() throws {
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [painted([ink(1)], masks: [mask(1, delay: 0.5)])], declaredAt: 99.8))
        #expect(rig.strokes[0][0].beginTime == 100.3)
    }

    @Test func boardMarkPaintsEndToEnd() throws {
        var board = DrawingBoard(config: CanvasConfig(width: 1000, height: 800, unitPoints: 1), host: CanvasHost(), pen: .screen)
        let line = Mark(kind: .line, options: ["pts": [[10, 10], [200, 40]], "colour": "#FF0000"])
        let arrived = board.arrive(line)
        let result = board.draw(arrived.index, now: 0, pace: 1)
        let mark = try #require(result.painted)
        let rig = Rig()
        rig.painter.apply(PaintBatch(marks: [mark], declaredAt: 100))
        #expect(rig.painter.unitCount == mark.nodes.count)
        let stroke = try #require(rig.strokes.first?.first)
        #expect(abs(stroke.beginTime - (100 + mark.masks[0].animation.delay)) < 1e-9)
        #expect(stroke.points == mark.masks[0].centreline)
    }
}

@MainActor
private final class DragFake: CardDragPainting {
    var began: [Int] = []
    var updates: [(Double, Double)] = []
    var ended = 0
    func beginCardDrag(units: [Int]) { began = units }
    func updateCardDrag(dx: Double, dy: Double) { updates.append((dx, dy)) }
    func endCardDrag() { ended += 1 }
    func performWithoutActions(_ body: () -> Void) { body() }
}

@MainActor
private final class Rider: RidingPanel {
    var rideOrigin = CGPoint(x: 10, y: 10)
    func setRideOrigin(_ origin: CGPoint) { rideOrigin = origin }
    var passThroughRect: CGRect { .zero }
}

@MainActor
@Suite struct InteractionTests {
    private let map = CanvasScreenMapping(displayFrame: CGRect(x: 0, y: 0, width: 1000, height: 1000), canvasSize: CGSize(width: 1000, height: 1000))
    private let card = DraggableCard(box: Box(100, 100, 400, 300), marks: [1, 2], units: [10], window: .init(box: Box(100, 100, 400, 300), titleBarHeight: 28, scale: 1, isFullScreen: false, title: "t", holds3DFigure: false))

    private final class Log {
        var moves: [(Double, Double, [Int])] = []
        var buttons: [WindowChromeLayout.Button] = []
        var cursors: [CardCursor] = []
        var downloads: [(Bool) -> Void] = []
    }

    private func make(_ log: Log, painter: DragFake, rider: Rider, scheduler: ManualScheduler) -> CardHandleInteraction {
        let services = CardHandleServices(
            onWindowButton: { b, _, _ in log.buttons.append(b) },
            onDownload: { _, done in log.downloads.append(done) },
            onMove: { log.moves.append(($0, $1, $2)) },
            setCursor: { log.cursors.append($0) })
        let i = CardHandleInteraction(card: card, mapping: map, services: services, painter: painter, riders: { [rider] }, scheduler: scheduler)
        i.currentPanelOrigin = { CGPoint(x: 100, y: 600) }
        return i
    }

    @Test func dragLifecycle() {
        let log = Log(), painter = DragFake(), rider = Rider(), scheduler = ManualScheduler()
        let i = make(log, painter: painter, rider: rider, scheduler: scheduler)
        var panelOrigin: CGPoint?
        i.panelOriginChanged = { panelOrigin = $0 }
        i.mouseDown(CGPoint(x: 300, y: 886), clickCount: 1)
        #expect(painter.began == [10])
        #expect(log.cursors.last == .closedHand)
        #expect(i.areButtonsRevealed)
        i.mouseDragged(CGPoint(x: 310, y: 876))
        #expect(painter.updates.last?.0 == 10 && painter.updates.last?.1 == 10)
        #expect(panelOrigin == CGPoint(x: 110, y: 590))
        #expect(rider.rideOrigin == CGPoint(x: 20, y: 0))
        i.mouseUp(CGPoint(x: 310, y: 876))
        #expect(painter.ended == 1)
        #expect(log.moves.count == 1 && log.moves[0].0 == 10 && log.moves[0].2 == [1, 2])
        #expect(log.cursors.last != .closedHand)
    }

    @Test func tinyMoveRestoresWithoutMoving() {
        let log = Log(), painter = DragFake()
        let i = make(log, painter: painter, rider: Rider(), scheduler: ManualScheduler())
        i.mouseDown(CGPoint(x: 300, y: 886), clickCount: 1)
        i.mouseDragged(CGPoint(x: 300.2, y: 886))
        i.mouseUp(CGPoint(x: 300.2, y: 886))
        #expect(painter.ended == 1 && log.moves.isEmpty)
    }

    @Test func buttonFiresOnlyIfReleasedOver() {
        let log = Log()
        let i = make(log, painter: DragFake(), rider: Rider(), scheduler: ManualScheduler())
        i.mouseDown(CGPoint(x: 116, y: 886), clickCount: 1)
        i.mouseUp(CGPoint(x: 116, y: 886))
        #expect(log.buttons == [.close])
        i.mouseDown(CGPoint(x: 116, y: 886), clickCount: 1)
        i.mouseDragged(CGPoint(x: 300, y: 500))
        i.mouseUp(CGPoint(x: 300, y: 500))
        #expect(log.buttons == [.close])
    }

    @Test func doubleClickTogglesFullScreen() {
        let log = Log()
        let i = make(log, painter: DragFake(), rider: Rider(), scheduler: ManualScheduler())
        i.mouseDown(CGPoint(x: 300, y: 886), clickCount: 2)
        i.mouseUp(CGPoint(x: 300, y: 886))
        #expect(log.buttons == [.fullScreen])
    }

    @Test func downloadDoneForAMoment() {
        let log = Log(), scheduler = ManualScheduler()
        let i = make(log, painter: DragFake(), rider: Rider(), scheduler: scheduler)
        i.mouseDown(CGPoint(x: 482, y: 886), clickCount: 1)
        i.mouseUp(CGPoint(x: 482, y: 886))
        #expect(i.isSavingDownload && log.downloads.count == 1)
        log.downloads[0](true)
        #expect(i.showsDownloadDone && !i.isSavingDownload)
        #expect(scheduler.items.last?.delay == 1.6)
        scheduler.runAll()
        #expect(!i.showsDownloadDone)
    }

    @Test func hoverSetsGlyphsAndCursor() {
        let log = Log()
        let i = make(log, painter: DragFake(), rider: Rider(), scheduler: ManualScheduler())
        i.pointerMoved(CGPoint(x: 116, y: 886))
        #expect(i.showsGlyphs && i.areButtonsRevealed && log.cursors.last == .pointingHand)
        i.pointerMoved(nil)
        #expect(!i.showsGlyphs && !i.areButtonsRevealed)
    }

    @Test func eligibleFilters() {
        let bad = DraggableCard(box: Box(0, 0, 1, 1), marks: [1], units: [], window: nil)
        #expect(CardDragHandles.eligible([card, bad]) == [card])
    }
}

@MainActor
private final class ButtonFake: ActionButtonServices {
    var performed: [ActionButton.Action] = []
    var chime: [Double] = []
    var asks = 0
    var logs: [String] = []
    func perform(_ action: ActionButton.Action) { performed.append(action) }
    func playAskChime(volume: Double) { chime.append(volume) }
    func askPressed() { asks += 1 }
    func log(_ message: String) { logs.append(message) }
}

@MainActor
@Suite struct ButtonBehaviourTests {
    @Test func askFiresOnceChimesAndRetires() {
        let services = ButtonFake(), scheduler = ManualScheduler()
        let m = ActionButtonViewModel(button: ActionButton(title: "Why", action: .ask("why")), services: services, scheduler: scheduler)
        var retired = 0
        m.retire = { retired += 1 }
        m.press()
        m.press()
        #expect(services.performed.count == 1 && services.chime == [0.5] && services.asks == 1)
        #expect(m.state.shownTitle == "Asked")
        #expect(scheduler.items.count == 1 && scheduler.items[0].delay == 0.12)
        scheduler.runAll()
        #expect(retired == 1)
    }

    @Test func copyShowsCopiedThenBack() {
        let services = ButtonFake(), scheduler = ManualScheduler()
        let m = ActionButtonViewModel(button: ActionButton(title: "C", action: .copy("x")), services: services, scheduler: scheduler)
        m.press()
        #expect(m.state.shownTitle == "Copied")
        #expect(scheduler.items[0].delay == 1.6)
        scheduler.runAll()
        #expect(m.state.shownTitle == "C")
    }

    @Test func handOffRunsOnce() {
        let services = ButtonFake()
        let m = ActionButtonViewModel(button: ActionButton(title: "Go", action: .handOff(Data())), services: services, scheduler: ManualScheduler())
        m.press()
        m.press()
        #expect(services.performed.count == 1 && m.state.shownTitle == "On it" && m.state.isDisabled)
    }

    @Test func panelIsConfiguredWithoutOrderingIn() {
        let services = ButtonFake()
        let map = CanvasScreenMapping(displayFrame: CGRect(x: 0, y: 0, width: 1000, height: 1000), canvasSize: CGSize(width: 1000, height: 1000))
        let panel = ActionButtonPanel(button: ActionButton(title: "Go", action: .copy("x")), mark: 3, box: CGRect(x: 400, y: 400, width: 100, height: 34), mapping: map, pointsPerUnit: 1, canvasWindow: nil, services: services, scheduler: ManualScheduler())
        #expect(panel.panel.level.rawValue == 999)
        #expect(panel.panel.collectionBehavior == [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle])
        #expect(!panel.panel.isOpaque && !panel.panel.hasShadow && !panel.panel.hidesOnDeactivate)
        #expect(!panel.panel.isVisible)
        #expect(panel.panel.frame.width > 12 && panel.panel.frame.height >= 46)
        #expect(services.logs.first?.hasPrefix("button \"Go\" at") == true)
        panel.tearDown()
    }

    @Test func linkPanelUsesBoxSize() {
        let map = CanvasScreenMapping(displayFrame: CGRect(x: 0, y: 0, width: 1000, height: 1000), canvasSize: CGSize(width: 1000, height: 1000))
        let panel = ActionButtonPanel(button: ActionButton(title: "L", action: .link(URL(string: "https://a.com")!)), mark: nil, box: CGRect(x: 10, y: 10, width: 100, height: 20), mapping: map, pointsPerUnit: 1, canvasWindow: nil, services: nil, scheduler: ManualScheduler())
        #expect(panel.panel.frame.size == CGSize(width: 104, height: 24))
        #expect(panel.isLink)
        panel.tearDown()
    }
}
