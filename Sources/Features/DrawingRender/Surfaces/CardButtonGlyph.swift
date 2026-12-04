import AppKit

/// Card chrome draws it over its disk; a pinned card's edge view and the Show Big viewer draw the glyph alone, with no
/// disk.
@MainActor
public enum CardButtonGlyph {
    private static var inkCache: [String: CGRect?] = [:]

    /// `r` is the button's rect in a y-down (flipped) view.
    public static func draw(_ button: WindowChromeLayout.Button, in r: CGRect, context ctx: CGContext, isFullScreen: Bool, isPinned: Bool) {
        let w = r.width
        let c = CGPoint(x: r.midX, y: r.midY)
        let colour = CardDiskArt.colours(button).glyph.multiplied(by: CardDiskArt.glyphAlpha)
        switch button {
        case .close:
            let g = CardDiskArt.closeGlyph(centre: c, side: w)
            ctx.setStrokeColor(colour.cgColor)
            ctx.setLineWidth(g.lineWidth)
            ctx.setLineCap(.round)
            for s in g.segments { ctx.strokeLineSegments(between: [s.0, s.1]) }
        case .fullScreen:
            ctx.setFillColor(colour.cgColor)
            for t in CardDiskArt.fullScreenTriangles(centre: c, side: w, isFullScreen: isFullScreen) {
                ctx.addLines(between: t)
                ctx.closePath()
                ctx.fillPath()
            }
        case .pin:
            drawPin(centre: c, side: w, colour: colour, isPinned: isPinned)
        }
    }

    /// `pin.fill` / `pin.slash.fill`, heavy, `max(5, 0.48w)`, palette colour, its ink centred on the disk's centre.
    private static func drawPin(centre: CGPoint, side w: Double, colour: CSSColor, isPinned: Bool) {
        let name = CardDiskArt.pinSymbolName(isPinned: isPinned)
        let size = CardDiskArt.pinPointSize(side: w)
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .heavy)
            .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(cgColor: colour.cgColor) ?? .black]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: WindowChromeLayout.Button.pin.helpText)?.withSymbolConfiguration(configuration)
        else { return }
        let key = "\(name) \(size)"
        let ink: CGRect?
        if let cached = inkCache[key] {
            ink = cached
        } else {
            ink = scanInk(image)
            inkCache[key] = ink
        }
        let origins = SymbolInk.drawOrigin(centre: centre, ink: ink, imageSize: image.size)
        let flipped = NSGraphicsContext.current?.isFlipped ?? true
        image.draw(in: CGRect(origin: flipped ? origins.flipped : origins.unflipped, size: image.size), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    /// Row 0 is the top.
    private static func scanInk(_ image: NSImage) -> CGRect? {
        let width = Int((image.size.width * SymbolInk.scanScale).rounded(.up))
        let height = Int((image.size.height * SymbolInk.scanScale).rounded(.up))
        guard width > 0, height > 0,
            let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let row = context.bytesPerRow
        return SymbolInk.inkBounds(width: width, height: height) { x, y in data[y * row + x * 4 + 3] }
    }
}
