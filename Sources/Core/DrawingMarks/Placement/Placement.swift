import CoreGraphics
import Foundation

/// The placement rules that run on plain boxes.
public enum Placement {
    /// Overlap with a 4-unit margin on every side.
    public static func overlaps(_ b: Box, _ list: [Box]) -> Bool {
        list.contains { o in b.x < o.x + o.w + 4 && b.x + b.w + 4 > o.x && b.y < o.y + o.h + 4 && b.y + b.h + 4 > o.y }
    }

    public static func onCanvas(_ b: Box, width: Double, height: Double) -> Bool {
        b.x >= 4 && b.y >= 4 && b.x + b.w <= width - 4 && b.y + b.h <= height - 4
    }

    public static func clamp(_ b: Box, width: Double, height: Double) -> Box {
        Box(Swift.max(4, Swift.min(b.x, width - 4 - b.w)), Swift.max(4, Swift.min(b.y, height - 4 - b.h)), b.w, b.h)
    }

    public static func pillSize(_ text: String, size: Double) -> (w: Double, h: Double) {
        (JS.round(Double(JS.length(text)) * size * 0.58 + size * 1.9), JS.round(size * 1.9))
    }

    /// A loop's corner radius around a box.
    static func ringRadius(_ bw: Double, _ bh: Double, config: CanvasConfig) -> Double {
        let short = Swift.min(bw, bh), long = Swift.max(bw, bh)
        if short <= config.pt(56) { return short / 2 }
        if long <= config.pt(120), long < short * 1.4 { return short / 2 }
        return Swift.max(config.pt(8), Swift.min(config.pt(18), short * 0.12))
    }

    /// Steps a paper piece off a 3D figure onto the nearest calm free spot beside it.
    public static func clearOfFigures(x px: Double, y py: Double, w pw: Double, h ph: Double, stageBoxes: [Box], width: Double, height: Double,
                                      busyFor: CanvasHost.Region) -> (point: CGPoint, warning: String?) {
        let gap = 10.0
        let hits = { (ax: Double, ay: Double) in
            stageBoxes.contains { b in ax < b.x + b.w + gap && ax + pw + gap > b.x && ay < b.y + b.h + gap && ay + ph + gap > b.y }
        }
        if !hits(px, py) { return (CGPoint(x: px, y: py), nil) }
        var options: [(Double, Double)] = []
        let clampedY = Swift.min(Swift.max(4, py), height - ph - 4)
        for b in stageBoxes {
            options.append((b.x + b.w + gap, py))
            options.append((b.x - pw - gap, py))
            options.append((px, b.y + b.h + gap))
            options.append((px, b.y - ph - gap))
            options.append((b.x + b.w + gap, clampedY))
            options.append((b.x - pw - gap, clampedY))
        }
        let limit = busyFor(px, py, pw, ph) + 0.006
        let free = options
            .filter { ax, ay in ax >= 4 && ay >= 4 && ax + pw <= width - 4 && ay + ph <= height - 4 && !hits(ax, ay) && busyFor(ax, ay, pw, ph) <= limit }
            .stableSorted { hypot($0.0 - px, $0.1 - py) }
        guard let best = free.first else {
            return (CGPoint(x: px, y: py), "a paper piece overlaps a 3D figure (no free spot next to it)")
        }
        return (CGPoint(x: best.0, y: best.1), "shifted a paper piece clear of a 3D figure")
    }

    /// A button written onto the drawing moves to the nearest spot clear of the ink and pills.
    public static func buttonClearOfInk(_ b: Box, ink: [Box], pills: [Box], config: CanvasConfig) -> Box {
        let blocked = { (t: Box) in overlaps(t, ink) || overlaps(t, pills) }
        if !blocked(b) { return b }
        let stepY = b.h + config.pt(6), stepX = b.w / 2 + config.pt(6)
        var tries: [Box] = []
        for k in 1...8 {
            let n = Double(k)
            tries.append(Box(b.x, b.y + n * stepY, b.w, b.h))
            tries.append(Box(b.x, b.y - n * stepY, b.w, b.h))
            tries.append(Box(b.x + n * stepX, b.y, b.w, b.h))
            tries.append(Box(b.x - n * stepX, b.y, b.w, b.h))
            tries.append(Box(b.x + n * stepX, b.y + n * stepY, b.w, b.h))
            tries.append(Box(b.x - n * stepX, b.y + n * stepY, b.w, b.h))
        }
        let free = tries
            .filter { onCanvas($0, width: config.width, height: config.height) && !blocked($0) }
            .stableSorted { hypot($0.x - b.x, $0.y - b.y) }
        return free.first ?? b
    }

    /// Where a real button can sit without touching the drawing's words. `others` are the text boxes plus the `avoid`
    /// boxes.
    public static func buttonSpot(box: Box, gap rawGap: Double?, others: [Box], width: Double, height: Double) -> Box {
        let g = Swift.max(0, rawGap ?? 0)
        let (x, y, w, h) = (box.x, box.y, box.w, box.h)
        let hits = { (bx: Double, by: Double) in
            others.contains { o in bx - g < o.x + o.w && bx + w + g > o.x && by - g < o.y + o.h && by + h + g > o.y }
        }
        let inside = { (bx: Double, by: Double) in bx >= 4 && by >= 4 && bx + w <= width - 4 && by + h <= height - 4 }
        if !hits(x, y) { return box }
        let step = Swift.max(4, h / 4)
        var candidates: [(Double, Double)] = []
        for k in 1...16 {
            candidates.append((x, y + Double(k) * step))
            candidates.append((x, y - Double(k) * step))
        }
        for k in 1...8 {
            for dy in [0, step * 2, -step * 2] {
                candidates.append((x + Double(k) * w / 4, y + dy))
                candidates.append((x - Double(k) * w / 4, y + dy))
            }
        }
        let sorted = candidates.stableSorted { abs($0.1 - y) + 2 * abs($0.0 - x) }
        if let free = sorted.first(where: { inside($0.0, $0.1) && !hits($0.0, $0.1) }) {
            return Box(free.0, free.1, w, h)
        }
        return box
    }

    /// A placed text's box as other rules see it: nudge, then transform.
    public static func liveBox(_ box: Box, nudge: CGPoint?, transform: MarkTransform?) -> Box {
        var out = Box(box.x + Double(nudge?.x ?? 0), box.y + Double(nudge?.y ?? 0), box.w, box.h)
        if let transform { out = transform.apply(out) }
        return out
    }

    /// Words dodging at paint: the minimal shift onto the canvas, and for single-line text the nearest spot clear of
    /// other words and of shapes crossing its middle. Returns the shift; `moved` says a dodge happened.
    public static func placeLabel(box b: Box, hasMultipleLines: Bool, otherTexts: [Box], shapes: [Box], width: Double, height: Double) -> (shift: CGPoint, moved: Bool) {
        let textHits = { (dx: Double, dy: Double) in
            otherTexts.contains { o in
                Swift.min(b.x + dx + b.w, o.x + o.w) - Swift.max(b.x + dx, o.x) > 3
                    && Swift.min(b.y + dy + b.h * 0.8, o.y + o.h * 0.8) - Swift.max(b.y + dy + b.h * 0.2, o.y + o.h * 0.2) > 1
            }
        }
        let shapeCover = { (dx: Double, dy: Double) -> Double in
            let x0 = b.x + dx + b.w * 0.1, y0 = b.y + dy + b.h * 0.25, x1 = b.x + dx + b.w * 0.9, y1 = b.y + dy + b.h * 0.75
            var area = 0.0
            for o in shapes {
                if o.x <= x0 + 2, o.y <= y0 + 2, o.x + o.w >= x1 - 2, o.y + o.h >= y1 - 2 { continue }
                let pad = 4.0, ox = o.x - pad, oy = o.y - pad, ow = o.w + 2 * pad, oh = o.h + 2 * pad
                let ix = Swift.min(x1, ox + ow) - Swift.max(x0, ox), iy = Swift.min(y1, oy + oh) - Swift.max(y0, oy)
                if ix > 2, iy > 2 { area += ix * iy }
            }
            return area / Swift.max(1, (x1 - x0) * (y1 - y0))
        }
        let hits = { (dx: Double, dy: Double) in textHits(dx, dy) || shapeCover(dx, dy) > 0.2 }
        let inside = { (dx: Double, dy: Double) in b.x + dx >= 4 && b.y + dy >= 4 && b.x + dx + b.w <= width - 4 && b.y + dy + b.h <= height - 4 }
        var best = (0.0, 0.0)
        if !inside(0, 0) {
            let axis = { (origin: Double, size: Double, limit: Double) -> Double in
                let fit = Swift.min(Swift.max(0, 4 - origin), limit - 4 - origin - size)
                return fit != 0 ? fit : Swift.max(4 - origin, Swift.min(0, limit - 4 - origin - size))
            }
            best = (axis(b.x, b.w, width), axis(b.y, b.h, height))
        }
        var moved = false
        if !hasMultipleLines, hits(best.0, best.1) {
            let step = Swift.max(10, b.h * 0.9)
            var candidates: [(Double, Double)] = []
            for k in 1...5 {
                let n = Double(k)
                for (ux, uy) in [(0.0, 1.0), (0, -1), (1, 0), (-1, 0), (1, 1), (-1, 1), (1, -1), (-1, -1)] {
                    candidates.append((best.0 + ux * n * (b.w * 0.35 + 6), best.1 + uy * n * step))
                }
            }
            let start = best
            let sorted = candidates.stableSorted { hypot($0.0 - start.0, ($0.1 - start.1) * 1.6) }
            if let free = sorted.first(where: { inside($0.0, $0.1) && !hits($0.0, $0.1) }) {
                best = free
                moved = true
            }
        }
        return (CGPoint(x: best.0, y: best.1), moved)
    }

    /// Whether a mark's box belongs to a window's outer box: tagged, mostly on it, its middle on it, or a row just past
    /// its bottom.
    public static func belongsToWindow(_ b: Edges, x0: Double, y0: Double, x1: Double, y1: Double, tagged: Bool) -> Bool {
        if tagged { return true }
        let ow = Swift.min(b.x1, x1) - Swift.max(b.x0, x0), oh = Swift.min(b.y1, y1) - Swift.max(b.y0, y0)
        let bw = b.x1 - b.x0, bh = b.y1 - b.y0
        if ow > 0, oh > 0, ow * oh >= 0.4 * bw * bh { return true }
        let cx = (b.x0 + b.x1) / 2, cy = (b.y0 + b.y1) / 2
        if cx >= x0, cx <= x1, cy >= y0, cy <= y1 { return true }
        return ow >= 0.6 * bw && b.y0 >= y0 && b.y0 <= y1 + 48 && bh <= 120
    }

    /// `onCardTest`: a box is on a card when its centre lies within a card expanded by 12. No cards gives nil.
    public static func onCardTest(_ cardBoxes: [Edges]) -> ((Edges) -> Bool)? {
        guard !cardBoxes.isEmpty else { return nil }
        return { b in
            let c = b.centre
            return cardBoxes.contains { n in Double(c.x) >= n.x0 - 12 && Double(c.x) <= n.x1 + 12 && Double(c.y) >= n.y0 - 12 && Double(c.y) <= n.y1 + 12 }
        }
    }
}
