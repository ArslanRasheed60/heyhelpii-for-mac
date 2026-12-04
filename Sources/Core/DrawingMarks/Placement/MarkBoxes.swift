import CoreGraphics
import Foundation

/// The boxes estimated from a mark's data. Three rules exist and must not be merged.
public enum MarkBoxes {
    static let lineHeight = 1.3

    /// The size `textSize(m)` assumes: caps counts as 20 here though it paints at 14.
    static func textSize(_ m: Mark) -> Double {
        m.size.truthy ?? (m.style == TextStyle.title ? 24 : m.style == TextStyle.body ? 17 : 20)
    }

    private static func splitLines(_ text: String?) -> [String] {
        (text ?? "undefined").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    /// `[x0, y0, x1, y1]` from a mark's data, with any edit transform applied; nil for marks with no box.
    public static func markBox(_ m: Mark) -> Edges? {
        guard var box = untransformedBox(m) else { return nil }
        if let xf = m.xf { box = box.applying(xf) }
        return box
    }

    private static func pointsBox(_ pts: [CGPoint]?, pad: Double) -> Edges? {
        let finite = (pts ?? []).filter { $0.x.isFinite && $0.y.isFinite }
        guard let first = finite.first else { return nil }
        var x0 = Double(first.x), x1 = x0, y0 = Double(first.y), y1 = y0
        for p in finite {
            x0 = Swift.min(x0, Double(p.x))
            x1 = Swift.max(x1, Double(p.x))
            y0 = Swift.min(y0, Double(p.y))
            y1 = Swift.max(y1, Double(p.y))
        }
        return Edges(x0 - pad, y0 - pad, x1 + pad, y1 + pad)
    }

    private static func untransformedBox(_ m: Mark) -> Edges? {
        let pad = (m.size.truthy ?? 3) / 2
        switch m.kind {
        case .line, .arrow, .poly:
            return pointsBox(m.pts, pad: pad)
        case .circle, .ellipse:
            guard let at = m.at else { return nil }
            var rx = (m.r.truthy ?? m.rx) ?? 0, ry = (m.r.truthy ?? m.ry) ?? 0
            if m.rot.truthy != nil {
                rx = Swift.max(rx, ry)
                ry = rx
            }
            return Edges(Double(at.x) - rx - pad, Double(at.y) - ry - pad, Double(at.x) + rx + pad, Double(at.y) + ry + pad)
        case .dot:
            guard let at = m.at else { return nil }
            let r = m.r.truthy ?? 3
            return Edges(Double(at.x) - r, Double(at.y) - r, Double(at.x) + r, Double(at.y) + r)
        case .rect, .highlight, .molecule, .stage3d, .image, .window:
            guard let at = m.at else { return nil }
            let w = m.w ?? 0, h = m.h ?? 0, x = Double(at.x), y = Double(at.y)
            return Edges(Swift.min(x, x + w), Swift.min(y, y + h), Swift.max(x, x + w), Swift.max(y, y + h))
        case .text:
            guard let at = m.at else { return nil }
            let size = textSize(m)
            let lines = splitLines(m.text)
            let longest = Double(lines.map(JS.length).max() ?? 0)
            let lw = longest * size * (m.style == TextStyle.title ? 0.56 : 0.47)
            let limited = m.fit != nil || m.wrap.truthy != nil
            let w = m.fit.map { Swift.min($0.width, lw) } ?? m.wrap.truthy.map { Swift.min($0, lw) } ?? lw
            let n = limited ? Swift.max(lines.count, Int(ceil(lw / (w == 0 ? 1 : w)))) : lines.count
            let x = Double(at.x) - (m.anchor == .middle ? w / 2 : m.anchor == .end ? w : 0)
            let y = Double(at.y) - size * 0.8 - (n > 1 && limited ? Double(n - 1) * size * lineHeight / 2 : 0)
            return Edges(x, y, x + w, y + size * 1.05 + Double(n - 1) * size * lineHeight)
        case .path:
            guard let d = m.d, !JS.hasLowercaseCommands(d) else { return nil }
            let numbers = JS.numbers(in: d)
            var pts: [CGPoint] = []
            var i = 0
            while i + 1 < numbers.count {
                pts.append(CGPoint(x: numbers[i] + Double(m.shift?.x ?? 0), y: numbers[i + 1] + Double(m.shift?.y ?? 0)))
                i += 2
            }
            return pointsBox(pts, pad: pad)
        default:
            return nil
        }
    }

    /// Rough `[x, y, w, h]` boxes of the ink so far, so a later piece can step off them.
    public static func inkBoxes(_ marks: [Mark]) -> [Box] {
        var out: [Box] = []
        for m in marks {
            if m.kind == .window || m.kind == .edit || (m.kind.is3D && m.kind != .stage3d) { continue }
            if m.role == .paper || m.role == .button || m.role == .handoff || m.role == .open { continue }
            if m.kind == .dot, m.fillAlpha == 0, (m.r.truthy ?? 0) <= 0.5 { continue }
            let pad = (m.size.truthy ?? 3) / 2
            var box: Box?
            if let pts = m.pts, !pts.isEmpty {
                let finite = pts.filter { $0.x.isFinite && $0.y.isFinite }
                if let first = finite.first {
                    var x0 = Double(first.x), x1 = x0, y0 = Double(first.y), y1 = y0
                    for p in finite {
                        x0 = Swift.min(x0, Double(p.x))
                        x1 = Swift.max(x1, Double(p.x))
                        y0 = Swift.min(y0, Double(p.y))
                        y1 = Swift.max(y1, Double(p.y))
                    }
                    box = Box(x0 - pad, y0 - pad, x1 - x0 + 2 * pad, y1 - y0 + 2 * pad)
                }
            } else if let at = m.at {
                let x = Double(at.x), y = Double(at.y)
                if m.kind == .circle || m.kind == .dot {
                    let r = (m.r.truthy ?? 3) + pad
                    box = Box(x - r, y - r, 2 * r, 2 * r)
                } else if m.kind == .ellipse {
                    let rx = (m.rx.truthy ?? 0) + pad, ry = (m.ry.truthy ?? 0) + pad
                    box = Box(x - rx, y - ry, 2 * rx, 2 * ry)
                } else if m.kind == .text {
                    let size = m.size.truthy ?? 20
                    let lines = splitLines(m.text ?? "")
                    let tw = Double(lines.map(JS.length).max() ?? 0) * size * 0.5
                    let ww = m.fit.map { Swift.min($0.width == 0 ? tw : $0.width, tw) } ?? tw
                    let left = x - (m.anchor == .middle ? ww / 2 : m.anchor == .end ? ww : 0)
                    box = Box(left, y - size * 0.8, ww, size * 1.05 * Double(lines.count))
                } else if let w = m.w, let h = m.h, w.isFinite, h.isFinite {
                    box = Box(Swift.min(x, x + w), Swift.min(y, y + h), abs(w), abs(h))
                }
            }
            if let box, box.x.isFinite, box.y.isFinite, box.w.isFinite, box.h.isFinite, box.w > 0, box.h > 0 { out.append(box) }
        }
        return out
    }
}
