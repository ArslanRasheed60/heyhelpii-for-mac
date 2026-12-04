import AppKit
import CoreText
import Foundation
import Metal
import QuartzCore

/// Core Text widths. The face name is injected; the app supplies the same font asset the 2D text path uses.
public final class CoreTextLabelMeasure: LabelMeasuring {
    public let fontName: String
    public init(fontName: String = "Patrick Hand") { self.fontName = fontName }

    public func width(of text: String, size: CGFloat) -> CGFloat {
        let font = CTFontCreateWithName(fontName as CFString, size, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }
}

/// Paints label text. That path belongs to `DrawingRender`; a host wires it here. `LabelWordsLayer` is the stand-in.
public protocol LabelWordsPainting: AnyObject {
    func paint(_ words: [LabelWords], outerOrigin: CGPoint, now: Double)
}

/// Text layers fading with the write animation's progress.
public final class LabelWordsLayer: LabelWordsPainting {
    public let layer = CALayer()
    private let fontName: String
    private var layers: [String: CATextLayer] = [:]

    public init(fontName: String = "Patrick Hand") {
        self.fontName = fontName
        layer.anchorPoint = .zero
    }

    public func paint(_ words: [LabelWords], outerOrigin: CGPoint, now: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var live = Set<String>()
        for w in words {
            live.insert(w.id)
            let text = layers[w.id] ?? {
                let made = CATextLayer()
                made.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
                layer.addSublayer(made)
                layers[w.id] = made
                return made
            }()
            text.font = CTFontCreateWithName(fontName as CFString, w.size, nil)
            text.fontSize = w.size
            text.string = w.lines.joined(separator: "\n")
            text.foregroundColor = CGColor(srgbRed: CGFloat(w.fill.x), green: CGFloat(w.fill.y), blue: CGFloat(w.fill.z), alpha: CGFloat(w.fill.w))
            let height = CGFloat(w.lines.count) * w.size * LabelLayout.lineHeightFactor
            let width: CGFloat = 480
            let x: CGFloat
            switch w.anchor {
            case .start: x = w.x; text.alignmentMode = .left
            case .middle: x = w.x - width / 2; text.alignmentMode = .center
            case .end: x = w.x - width; text.alignmentMode = .right
            }
            text.frame = CGRect(x: x - outerOrigin.x, y: w.baseline - w.size * 0.895 - outerOrigin.y, width: width, height: height)
            text.opacity = Float(StageMath.clamp01(w.duration > 0 ? (now - w.start) / w.duration : 1))
        }
        for (id, stale) in layers where !live.contains(id) {
            stale.removeFromSuperlayer()
            layers[id] = nil
        }
        CATransaction.commit()
    }
}

final class StageProfile {
    private var frames = 0
    private var totals: [String: Double] = [:]
    private var order: [String] = []

    func time<T>(_ phase: String, _ body: () throws -> T) rethrows -> T {
        let start = CACurrentMediaTime()
        defer {
            if totals[phase] == nil { order.append(phase) }
            totals[phase, default: 0] += CACurrentMediaTime() - start
        }
        return try body()
    }

    func endFrame() { frames += 1 }

    func report() -> String {
        guard frames > 0 else { return "no 3D frames" }
        let parts = order.map { String(format: "%@ %.3f ms", $0, totals[$0]! * 1000 / Double(frames)) }
        let total = totals.values.reduce(0, +) * 1000 / Double(frames)
        return "3D frame (\(frames) frames): \(parts.joined(separator: "; ")); total \(String(format: "%.3f", total)) ms"
    }
}

/// Layers, display link and drawing for one stage.
public final class FigureStageHost: NSObject {
    public let model: FigureStageModel
    public let layer = CALayer()
    public let metalLayer = CAMetalLayer()
    public let renderer: StageRenderer
    public let pixelsPerUnit: CGFloat
    public var wordsPainter: LabelWordsPainting?
    public var log: (String) -> Void = { _ in }

    private var displayLink: CADisplayLink?
    private let profile: StageProfile?
    private var dumpedFrames = 0
    private var lastFrame: RenderFrame?
    private let knobs: StageKnobs

    public init(model: FigureStageModel, renderer: StageRenderer, pixelsPerUnit: CGFloat, knobs: StageKnobs = StageKnobs()) {
        self.model = model
        self.renderer = renderer
        self.pixelsPerUnit = pixelsPerUnit
        self.knobs = knobs
        profile = knobs.profilesFrames ? StageProfile() : nil
        super.init()
        let outer = model.rects.outerRect
        layer.anchorPoint = .zero
        layer.bounds = CGRect(origin: .zero, size: outer.size)
        layer.position = outer.origin
        layer.contentsGravity = .resize
        metalLayer.device = renderer.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metalLayer.isOpaque = false
        metalLayer.framebufferOnly = true
        metalLayer.anchorPoint = .zero
        metalLayer.frame = layer.bounds
        metalLayer.drawableSize = model.rects.drawableSize(pixelsPerUnit: pixelsPerUnit)
        layer.addSublayer(metalLayer)
        if let painter = wordsPainter as? LabelWordsLayer { layer.addSublayer(painter.layer) }
    }

    public func installWordsLayer(_ painter: LabelWordsLayer) {
        wordsPainter = painter
        layer.addSublayer(painter.layer)
    }

    public var px: CGFloat { model.rects.outerRect.width > 0 ? metalLayer.drawableSize.width / model.rects.outerRect.width : pixelsPerUnit }

    public func fadeIn(duration: Double, delay: Double) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = duration
        fade.beginTime = CACurrentMediaTime() + delay
        fade.fillMode = .backwards
        fade.timingFunction = CAMediaTimingFunction(controlPoints: 0, 0, 0.58, 1)
        layer.add(fade, forKey: "fadein")
    }

    // MARK: Link

    /// Every mutating call starts or unpauses the link.
    public func startLink() {
        if let displayLink {
            displayLink.isPaused = false
            return
        }
        guard let screen = NSScreen.main else { return }
        let link = screen.displayLink(target: LinkTarget(host: self), selector: #selector(LinkTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    public func invalidate() {
        displayLink?.invalidate()
        displayLink = nil
        renderer.forget(sceneKey: ObjectIdentifier(model.scene))
        if let profile { log(profile.report()) }
    }

    fileprivate func tick(_ link: CADisplayLink) {
        let t = model.now()
        let decision = model.acceptFrame(timestamp: link.timestamp, now: t)
        let rate = Float(decision.preferredRate)
        if link.preferredFrameRateRange.preferred != rate {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, rate), maximum: rate, preferred: rate)
        }
        guard decision.shouldDraw else { return }
        drawFrame(now: t)
        profile?.endFrame()
        if model.shouldPause(at: t) { link.isPaused = true }
    }

    private func drawFrame(now t: Double) {
        guard let drawable = (profile?.time("wait for drawable") { metalLayer.nextDrawable() }) ?? metalLayer.nextDrawable(),
              let commands = renderer.queue.makeCommandBuffer() else { return }
        let scale = px
        let output = model.frame(now: t, px: scale)
        let frame = RenderFrame(model: model, output: output, drawablePx: scale, knobs: knobs)
        lastFrame = frame
        do {
            if let profile {
                try profile.time("object + outline") { try renderer.encode(frame, into: drawable.texture, commandBuffer: commands) }
            } else {
                try renderer.encode(frame, into: drawable.texture, commandBuffer: commands)
            }
        } catch {
            log("3D frame failed: \(error)")
        }
        wordsPainter?.paint(output.words, outerOrigin: model.rects.outerRect.origin, now: t)
        commands.present(drawable)
        commands.commit()
        if let directory = knobs.dumpStageDirectory, dumpedFrames == 0, !output.items.isEmpty {
            dumpedFrames += 1
            dump(frame: frame, to: directory)
        }
    }

    // MARK: Pick

    /// First part among the point and dots.
    public func pick(point: CGPoint, dots: [CGPoint]) -> String? {
        pickEach(points: [point] + dots).lazy.compactMap { $0 }.first
    }

    /// One part or nil per point.
    public func pickEach(points: [CGPoint]) -> [String?] {
        let frame = lastFrame ?? {
            let output = model.frame(now: model.now(), px: px)
            return RenderFrame(model: model, output: output, drawablePx: px, knobs: knobs)
        }()
        let origin = model.rects.outerRect.origin, scale = px
        let pixels = points.map { CGPoint(x: ($0.x - origin.x) * scale, y: ($0.y - origin.y) * scale) }
        let size = metalLayer.drawableSize
        guard let ids = try? renderer.pickEach(frame: frame, targetWidth: Int(size.width), targetHeight: Int(size.height), pixels: pixels) else {
            return points.map { _ in nil }
        }
        return ids.map { id in id.flatMap { id in model.scene.nodes.values.first { $0.identifier == id }?.id } }
    }

    // MARK: CANVAS_DUMP_STAGE

    private func dump(frame: RenderFrame, to directory: String) {
        let size = metalLayer.drawableSize
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width), height: Int(size.height), mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        guard let texture = renderer.device.makeTexture(descriptor: d), let commands = renderer.queue.makeCommandBuffer() else { return }
        try? renderer.encode(frame, into: texture, commandBuffer: commands)
        commands.commit()
        commands.waitUntilCompleted()
        let url = URL(fileURLWithPath: directory).appendingPathComponent("stage-\(model.identifier).png")
        if let data = StagePixels.png(texture) { try? data.write(to: url) }
    }
}

private final class LinkTarget: NSObject {
    weak var host: FigureStageHost?
    init(host: FigureStageHost) { self.host = host }

    @objc func tick(_ link: CADisplayLink) {
        guard let host else {
            link.invalidate()
            return
        }
        host.tick(link)
    }
}

/// Reading a shared BGRA8 texture back, for dumps and tests.
public enum StagePixels {
    public static func read(_ texture: MTLTexture) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }

    public static func png(_ texture: MTLTexture) -> Data? {
        var bytes = read(texture)
        guard let provider = CGDataProvider(data: Data(bytes: &bytes, count: bytes.count) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: texture.width, height: texture.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: texture.width * 4,
                                  space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
