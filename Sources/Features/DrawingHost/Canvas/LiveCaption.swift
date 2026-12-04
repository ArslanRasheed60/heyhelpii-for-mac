import AppKit
import QuartzCore

/// What the canvas needs of the caption. Implemented by `LiveCaptionLayer`.
@MainActor public protocol CaptionPresenting: AnyObject {
    func show(text: String, panelSize: CGSize, backing: CGFloat, reveal: Double, hold: Double)
    func hide()
}

/// `ScreenDrawingLiveCaption`: a plate low on the screen whose words brighten from left to right. The reveal is an
/// estimate, not tied to audio.
@MainActor public final class LiveCaptionLayer: CaptionPresenting {
    public let layer = CALayer()
    public let plate = CALayer()
    public private(set) var currentWords: CALayer?
    public private(set) var isShowing = false
    private var hideTimer: Timer?
    private let time: () -> Double

    public init(time: @escaping () -> Double = { CACurrentMediaTime() }) {
        self.time = time
        layer.anchorPoint = CGPoint(x: 0.5, y: 0)
        layer.bounds = .zero
        plate.anchorPoint = CGPoint(x: 0.5, y: 0)
        plate.backgroundColor = CGColor(srgbRed: 15 / 255, green: 16 / 255, blue: 21 / 255, alpha: CaptionLayout.plateAlpha)
        plate.borderColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: CaptionLayout.borderAlpha)
        plate.borderWidth = 1
        plate.cornerCurve = .continuous
        plate.shadowColor = CGColor(gray: 0, alpha: 1)
        plate.shadowOpacity = CaptionLayout.shadowAlpha
        plate.shadowRadius = CaptionLayout.shadowRadius
        plate.shadowOffset = CaptionLayout.shadowOffset
        plate.opacity = 0
        layer.addSublayer(plate)
    }

    public func show(text: String, panelSize: CGSize, backing: CGFloat, reveal: Double, hold: Double) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, panelSize.width > 0 else { return }
        let maxWidth = CaptionLayout.maxWidth(panelWidth: panelSize.width)
        let revealTime = max(CaptionLayout.minimumReveal, reveal)
        let startDelay = isShowing ? CaptionLayout.restartDelay : 0
        let built = buildWords(trimmed, maxWidth: maxWidth, backing: backing, reveal: revealTime, startDelay: startDelay)
        let radius = CaptionLayout.cornerRadius(height: built.size.height)
        let target = CGRect(origin: .zero, size: built.size)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.position = CGPoint(x: panelSize.width / 2, y: CaptionLayout.bottomOffset)
        if isShowing {
            spring(plate, key: "bounds", animation: "resize", to: NSValue(rect: target))
            spring(plate, key: "cornerRadius", animation: "round", to: radius)
            let old = currentWords
            fade(old, to: 0, duration: CaptionLayout.oldWordsFadeOut, delay: 0) { old?.removeFromSuperlayer() }
            fade(built.layer, to: 1, duration: CaptionLayout.newWordsFadeIn, delay: CaptionLayout.restartDelay, from: 0)
        } else {
            plate.opacity = 1
            fade(plate, to: 1, duration: CaptionLayout.firstFadeIn, delay: 0, from: 0)
            rise(plate)
            fade(built.layer, to: 1, duration: CaptionLayout.firstFadeIn, delay: 0, from: 0)
            rise(built.layer)
        }
        plate.bounds = target
        plate.cornerRadius = radius
        built.layer.position = .zero
        built.layer.anchorPoint = CGPoint(x: 0.5, y: 0)
        layer.addSublayer(built.layer)
        CATransaction.commit()

        currentWords = built.layer
        isShowing = true
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: max(CaptionLayout.minimumHold, hold), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
    }

    public func hide() {
        hideTimer?.invalidate()
        hideTimer = nil
        guard isShowing else { return }
        isShowing = false
        let words = currentWords
        currentWords = nil
        fade(plate, to: 0, duration: CaptionLayout.hideFade, delay: 0)
        plate.opacity = 0
        fade(words, to: 0, duration: CaptionLayout.hideFade, delay: 0) { words?.removeFromSuperlayer() }
    }

    /// Two bitmap layers, base at 0.34 and bright at 1.0, the bright one masked by a rect per word.
    func buildWords(_ text: String, maxWidth: CGFloat, backing: CGFloat, reveal: Double, startDelay: Double) -> (layer: CALayer, size: CGSize) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = CaptionLayout.lineSpacing
        let attributed = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: CaptionLayout.fontSize, weight: .medium),
            .foregroundColor: NSColor.white, .paragraphStyle: paragraph,
        ])
        let storage = NSTextStorage(attributedString: attributed)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: maxWidth - CaptionLayout.paddingH * 2, height: 10000))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        let size = CaptionLayout.plateSize(used: used.size)
        let origin = CGPoint(x: CaptionLayout.paddingH - used.minX, y: CaptionLayout.paddingV - used.minY)

        let image = NSImage(size: size, flipped: true) { _ in
            layout.drawGlyphs(forGlyphRange: layout.glyphRange(for: container), at: origin)
            return true
        }
        var rect = CGRect(origin: .zero, size: size)
        let bitmap = image.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: NSAffineTransform(transform: AffineTransform(scale: backing))])

        let root = CALayer()
        root.bounds = CGRect(origin: .zero, size: size)
        let base = bitmapLayer(bitmap, size: size, backing: backing, opacity: CaptionLayout.baseWordsAlpha)
        let bright = bitmapLayer(bitmap, size: size, backing: backing, opacity: 1)
        let mask = CALayer()
        mask.frame = root.bounds
        let begin = time() + startDelay
        for word in CaptionLayout.wordStarts(text: text, reveal: reveal) {
            let glyphs = layout.glyphRange(forCharacterRange: word.range, actualCharacterRange: nil)
            let glyphBox = layout.boundingRect(forGlyphRange: glyphs, in: container)
            // Layout runs top-down and the root layer bottom-up.
            let box = CGRect(
                x: glyphBox.minX + origin.x, y: size.height - (glyphBox.maxY + origin.y), width: glyphBox.width, height: glyphBox.height
            ).insetBy(dx: CaptionLayout.maskInsetX, dy: CaptionLayout.maskInsetY)
            let cover = CALayer()
            cover.frame = box
            cover.backgroundColor = CGColor(gray: 0, alpha: 1)
            let said = CABasicAnimation(keyPath: "opacity")
            said.fromValue = 0
            said.toValue = 1
            said.duration = CaptionLayout.wordFade
            said.beginTime = begin + word.start
            said.fillMode = .backwards
            said.timingFunction = CAMediaTimingFunction(name: .easeOut)
            cover.add(said, forKey: "said")
            mask.addSublayer(cover)
        }
        bright.mask = mask
        root.addSublayer(base)
        root.addSublayer(bright)
        return (root, size)
    }

    private func bitmapLayer(_ image: CGImage?, size: CGSize, backing: CGFloat, opacity: Float) -> CALayer {
        let bitmap = CALayer()
        bitmap.frame = CGRect(origin: .zero, size: size)
        bitmap.contents = image
        bitmap.contentsScale = backing
        bitmap.opacity = opacity
        return bitmap
    }

    /// From the presentation value, EaseOut in, EaseIn out, fill backwards.
    private func fade(_ target: CALayer?, to value: Float, duration: Double, delay: Double, from: Float? = nil, completion: (() -> Void)? = nil) {
        guard let target else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from ?? target.presentation()?.opacity ?? target.opacity
        fade.toValue = value
        fade.duration = duration
        fade.beginTime = time() + delay
        fade.fillMode = .backwards
        fade.timingFunction = CAMediaTimingFunction(name: value > 0 ? .easeOut : .easeIn)
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        target.add(fade, forKey: "fade")
        CATransaction.commit()
        target.opacity = value
    }

    private func rise(_ target: CALayer) {
        let rise = CABasicAnimation(keyPath: "transform.translation.y")
        rise.fromValue = CaptionLayout.riseFrom
        rise.toValue = 0
        rise.duration = CaptionLayout.firstFadeIn
        rise.timingFunction = CAMediaTimingFunction(name: .easeOut)
        target.add(rise, forKey: "rise")
    }

    private func spring(_ target: CALayer, key: String, animation: String, to value: Any) {
        let spring = CASpringAnimation(keyPath: key)
        spring.mass = 1
        spring.stiffness = CaptionLayout.springStiffness
        spring.damping = CaptionLayout.springDamping
        spring.initialVelocity = 0
        spring.fromValue = target.presentation()?.value(forKeyPath: key) ?? target.value(forKeyPath: key)
        spring.toValue = value
        spring.duration = spring.settlingDuration
        target.add(spring, forKey: animation)
    }
}
