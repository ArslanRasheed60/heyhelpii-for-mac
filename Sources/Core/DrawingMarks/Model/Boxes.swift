import CoreGraphics
import Foundation

/// A box as `[x, y, w, h]`, the form pieces take and return.
public struct Box: Sendable, Hashable, Codable {
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double

    public init(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
        self.x = x
        self.y = y
        self.w = w
        self.h = h
    }

    public var edges: Edges { Edges(x, y, x + w, y + h) }
    public var centre: CGPoint { CGPoint(x: x + w / 2, y: y + h / 2) }

    public var asValue: MarkValue { MarkValue([x, y, w, h]) }

    /// `[x, y, w, h]`; nil unless there are at least four numbers.
    public init?(_ value: MarkValue?) {
        guard let list = value?.asArray, list.count >= 4,
              let x = list[0].numberValue, let y = list[1].numberValue, let w = list[2].numberValue, let h = list[3].numberValue else { return nil }
        self.init(x, y, w, h)
    }
}

/// A box as `[x0, y0, x1, y1]`, the form `markBox` and the editor use. Kept apart from `Box` on purpose.
public struct Edges: Sendable, Hashable, Codable {
    public var x0: Double
    public var y0: Double
    public var x1: Double
    public var y1: Double

    public init(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) {
        self.x0 = x0
        self.y0 = y0
        self.x1 = x1
        self.y1 = y1
    }

    public var width: Double { x1 - x0 }
    public var height: Double { y1 - y0 }
    public var centre: CGPoint { CGPoint(x: (x0 + x1) / 2, y: (y0 + y1) / 2) }
    public var box: Box { Box(x0, y0, x1 - x0, y1 - y0) }

    public func union(_ other: Edges) -> Edges {
        Edges(Swift.min(x0, other.x0), Swift.min(y0, other.y0), Swift.max(x1, other.x1), Swift.max(y1, other.y1))
    }

    public func applying(_ transform: MarkTransform) -> Edges {
        Edges(x0 * transform.k + transform.tx, y0 * transform.k + transform.ty, x1 * transform.k + transform.tx, y1 * transform.k + transform.ty)
    }

    /// The union of the boxes present, or nil.
    public static func union(_ boxes: [Edges?]) -> Edges? {
        var out: Edges?
        for box in boxes {
            guard let box else { continue }
            out = out?.union(box) ?? box
        }
        return out
    }

    /// The box as the state text prints it: rounded `[x,y,w,h]`, or `[?]`.
    static func formatted(_ edges: Edges?) -> String {
        guard let e = edges else { return "[?]" }
        return "[\(JS.string(JS.round(e.x0))),\(JS.string(JS.round(e.y0))),\(JS.string(JS.round(e.x1 - e.x0))),\(JS.string(JS.round(e.y1 - e.y0)))]"
    }
}

/// An edit's transform `__xf = [k, tx, ty]`: a point maps to `(x·k + tx, y·k + ty)`.
public struct MarkTransform: Sendable, Hashable, Codable {
    public var k: Double
    public var tx: Double
    public var ty: Double

    public init(k: Double = 1, tx: Double = 0, ty: Double = 0) {
        self.k = k
        self.tx = tx
        self.ty = ty
    }

    public static let identity = MarkTransform()

    public func apply(_ p: CGPoint) -> CGPoint { CGPoint(x: Double(p.x) * k + tx, y: Double(p.y) * k + ty) }

    public func apply(_ b: Box) -> Box { Box(b.x * k + tx, b.y * k + ty, b.w * k, b.h * k) }

    /// As an element carries it: scale to 4 decimals, offsets to 2. Marks keep the exact values.
    public var rendered: MarkTransform { MarkTransform(k: JS.fixed(k, 4), tx: JS.fixed(tx, 2), ty: JS.fixed(ty, 2)) }
}

/// The small vector helpers the program API exposes and the pieces use.
public enum MarkMath {
    public static func distance(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(Double(b.x - a.x), Double(b.y - a.y)) }

    public static func polar(_ cx: Double, _ cy: Double, _ r: Double, _ a: Double) -> CGPoint { CGPoint(x: cx + cos(a) * r, y: cy + sin(a) * r) }

    public static func rotate(_ p: CGPoint, about c: CGPoint, by a: Double) -> CGPoint {
        let dx = Double(p.x - c.x), dy = Double(p.y - c.y)
        return CGPoint(x: Double(c.x) + dx * cos(a) - dy * sin(a), y: Double(c.y) + dx * sin(a) + dy * cos(a))
    }

    public static func along(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
        CGPoint(x: Double(a.x) + Double(b.x - a.x) * t, y: Double(a.y) + Double(b.y - a.y) * t)
    }

    public static func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: Double(a.x + b.x) / 2, y: Double(a.y + b.y) / 2) }

    public static func angle(_ a: CGPoint, _ b: CGPoint) -> Double { atan2(Double(b.y - a.y), Double(b.x - a.x)) }

    public static func perp(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        let raw = distance(a, b)
        let d = raw == 0 ? 1 : raw
        return CGPoint(x: -Double(b.y - a.y) / d, y: Double(b.x - a.x) / d)
    }

    public static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
}
