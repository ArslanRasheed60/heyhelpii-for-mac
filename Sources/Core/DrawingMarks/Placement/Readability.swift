import CoreGraphics
import Foundation

/// What a mark's ink is judged against: running lists of the cards and filled shapes drawn so far, in paint order.
public struct GroundTracker: Sendable, Hashable {
    public struct Ground: Sendable, Hashable {
        public var box: Edges
        public var luma: Double
        /// Only a card lends its colour; a small shape only its brightness.
        public var colour: String?
        public var order: Int
        /// A window's ground reads its live box from this mark, because windows grow.
        public var windowMark: Int?
    }

    public struct FilledSurface: Sendable, Hashable {
        public var box: Edges
        public var hex: String
        public var alpha: Double
        public var order: Int
    }

    public private(set) var grounds: [Ground] = []
    public private(set) var surfaces: [FilledSurface] = []
    private var drawOrder = 0

    public init() {}

    private func isHex(_ s: String) -> Bool { s.hasPrefix("#") && Tones.channels(s) != nil }

    /// `noteGround`: runs right after a mark's colour is chosen, so a shape never judges itself.
    public mutating func note(_ m: Mark, index: Int) {
        if m.kind == .window {
            if let luma = Tones.luma(m.bg), let box = MarkBoxes.markBox(m) {
                drawOrder += 1
                grounds.append(Ground(box: box, luma: luma, colour: Tones.screen[m.bg ?? ""] ?? m.bg, order: drawOrder, windowMark: index))
            }
            return
        }
        let fillable = m.kind == .poly || m.kind == .rect || m.kind == .circle || m.kind == .ellipse || m.kind == .path
        guard let fill = m.fill.truthy else { return }
        if m.role != .paper, fillable, let box = MarkBoxes.markBox(m) {
            let hex = Tones.screen[fill] ?? fill
            let alpha = m.fillAlpha ?? 1
            if isHex(hex), alpha >= 0.08 {
                drawOrder += 1
                surfaces.append(FilledSurface(box: box, hex: hex, alpha: alpha, order: drawOrder))
            }
        }
        if let a = m.fillAlpha, a < 0.8 { return }
        guard fillable else { return }
        let isCard = m.role == .paper && (m.fillAlpha == nil || m.fillAlpha! >= 0.99)
        if let luma = Tones.luma(fill), let box = MarkBoxes.markBox(m) {
            drawOrder += 1
            grounds.append(Ground(box: box, luma: luma, colour: isCard ? (Tones.screen[fill] ?? fill) : nil, order: drawOrder, windowMark: nil))
        }
    }

    /// A window's live box.
    private func liveBox(_ g: Ground, mark: (Int) -> Mark?) -> Edges {
        if let i = g.windowMark, let m = mark(i), let box = MarkBoxes.markBox(m) { return box }
        return g.box
    }

    /// The newest ground under a point.
    public func ground(atX px: Double, y py: Double, mark: (Int) -> Mark?) -> Ground? {
        for g in grounds.reversed() {
            let b = liveBox(g, mark: mark)
            if px >= b.x0, px <= b.x1, py >= b.y0, py <= b.y1 { return g }
        }
        return nil
    }

    /// The ground under a mark, counting a window it is about to grow.
    public func ground(for m: Mark, box b: Edges, mark: (Int) -> Mark?) -> Ground? {
        let c = b.centre
        if let g = ground(atX: Double(c.x), y: Double(c.y), mark: mark) { return g }
        for g in grounds.reversed() {
            guard let i = g.windowMark, let w = mark(i), !w.isErased else { continue }
            var tagged = false
            if let tag = m.onWindow, let inner = w.inner { tagged = abs(Double(tag.x) - inner.x) < 1 && abs(Double(tag.y) - inner.y) < 1 }
            let wb = liveBox(g, mark: mark)
            if Placement.belongsToWindow(b, x0: wb.x0, y0: wb.y0, x1: wb.x1, y1: wb.y1, tagged: tagged) { return g }
        }
        return nil
    }

    /// The colour under words on a card, blended with what was drawn on it since. Only cards and windows carry a hex,
    /// so loose words get none.
    public func knockoutColour(for m: Mark, mark: (Int) -> Mark?) -> String? {
        if m.kind != .text || m.under == true || m.knockout == false || m.role == .cheer { return nil }
        guard let b = MarkBoxes.markBox(m), let ground = ground(for: m, box: b, mark: mark), var colour = ground.colour else { return nil }
        let c = b.centre
        for f in surfaces where f.order > ground.order && Double(c.x) >= f.box.x0 && Double(c.x) <= f.box.x1 && Double(c.y) >= f.box.y0 && Double(c.y) <= f.box.y1 {
            colour = f.alpha >= 0.99 ? f.hex : Tones.mix(colour, f.hex, f.alpha)
        }
        return colour
    }
}

/// Keeping ink readable, as pure functions: luminance is injected, and nothing here touches pixels.
public enum Readability {
    private static let noInkCheck: Set<MarkKind> = [.image, .window, .stage3d, .part3d, .label3d, .highlight, .molecule, .edit, .motion3d, .camera3d, .tick3d]

    /// Area-weighted host luminance over four strips 8 units outside the box, not its inside. −1 when unknown.
    public static func bandLuma(_ b: Edges, lumFor: CanvasHost.Region) -> Double {
        let pad = 8.0, w = Swift.max(1, b.x1 - b.x0), h = Swift.max(1, b.y1 - b.y0)
        let strips = [(b.x0 - pad, b.y0 - pad, w + 2 * pad, pad), (b.x0 - pad, b.y1, w + 2 * pad, pad), (b.x0 - pad, b.y0, pad, h), (b.x1, b.y0, pad, h)]
        var sum = 0.0, area = 0.0
        for (x, y, sw, sh) in strips {
            let l = lumFor(x, y, sw, sh)
            if l >= 0 {
                sum += l * sw * sh
                area += sw * sh
            }
        }
        return area > 0 ? sum / area : -1
    }

    public static func neededContrast(isText: Bool, under: Double) -> Double {
        !isText ? 0.2 : under > 0.58 ? 0.3 : 0.45
    }

    /// A colour that fails contrast: a chromatic one keeps its hue by stepping `k = 0.1…0.85`, others swap to the plain dark or light ink.
    public static func adjusted(colour: String, under: Double, isText: Bool) -> String {
        guard let ink = Tones.luma(colour) else { return colour }
        let needed = neededContrast(isText: isText, under: under)
        if abs(ink - under) >= needed { return colour }
        let hex = Tones.screen[colour] ?? colour
        if Tones.isChromatic(hex) {
            var k = 0.1
            while k <= 0.85 {
                let next = under > 0.58 ? Tones.shade(hex, k) : Tones.mix(hex, "#FFFFFF", k)
                if let l = Tones.luma(next), abs(l - under) >= needed { return next }
                k += 0.05
            }
        }
        if under > 0.58 { return InkPalette.darkText }
        return isText && ink > 0.35 ? "#C9CDD4" : "#FFFFFF"
    }

    /// `readableColour(m, colour)` given the ground tracker and injected luminance.
    public static func readableColour(_ m: Mark, colour: String, grounds: GroundTracker, surfaceIsNone: Bool = true, lumFor: CanvasHost.Region, mark: (Int) -> Mark?) -> String {
        if !surfaceIsNone || noInkCheck.contains(m.kind) || m.role == .paper || m.role == .key { return colour }
        guard Tones.luma(colour) != nil, let b = MarkBoxes.markBox(m) else { return colour }
        let under: Double
        if let ground = grounds.ground(for: m, box: b, mark: mark) {
            under = ground.luma
        } else {
            let l = bandLuma(b, lumFor: lumFor)
            if !(l >= 0) { return colour }
            under = l
        }
        return adjusted(colour: colour, under: under, isText: m.kind == .text)
    }

    /// A filled shape with no outline colour of its own gets a thin edge in a deeper shade of its fill.
    public static func fillEdge(_ m: Mark) -> String? {
        guard m.fill.truthy != nil, m.tone == nil || m.tone == "", m.kind == .rect || m.kind == .ellipse || m.kind == .circle || m.kind == .poly else { return nil }
        return Tones.shade(Tones.resolve(m.fill), 0.32)
    }
}
