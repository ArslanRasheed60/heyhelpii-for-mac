import CoreGraphics
import DrawingMarks
import Foundation

/// `(matrix|translate|scale|rotate|skewX|skewY)\s*\(([^)]*)\)`, composed in order.
public enum SVGTransform {
    private static let regex = try! NSRegularExpression(pattern: #"(matrix|translate|scale|rotate|skewX|skewY)\s*\(([^)]*)\)"#)

    /// A string with no recognized function gives nil; callers use identity.
    public static func parse(_ text: String) -> CGAffineTransform? {
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return nil }
        var out = CGAffineTransform.identity
        for m in matches {
            let name = ns.substring(with: m.range(at: 1))
            let v = ns.substring(with: m.range(at: 2)).split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Double($0) }
            out = function(name, v).concatenating(out)
        }
        return out
    }

    private static func function(_ name: String, _ v: [Double]) -> CGAffineTransform {
        switch (name, v.count) {
        case ("matrix", 6...): return CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
        case ("translate", 1...): return CGAffineTransform(translationX: v[0], y: v.count > 1 ? v[1] : 0)
        case ("scale", 1...): return CGAffineTransform(scaleX: v[0], y: v.count > 1 ? v[1] : v[0])
        case ("rotate", 3...): return rotation(degrees: v[0], about: CGPoint(x: v[1], y: v[2]))
        case ("rotate", 1...): return CGAffineTransform(rotationAngle: v[0] * .pi / 180)
        case ("skewX", 1...): return CGAffineTransform(a: 1, b: 0, c: tan(v[0] * .pi / 180), d: 1, tx: 0, ty: 0)
        case ("skewY", 1...): return CGAffineTransform(a: 1, b: tan(v[0] * .pi / 180), c: 0, d: 1, tx: 0, ty: 0)
        default: return .identity
        }
    }

    public static func rotation(degrees: Double, about c: CGPoint) -> CGAffineTransform {
        CGAffineTransform(translationX: -c.x, y: -c.y).concatenating(CGAffineTransform(rotationAngle: degrees * .pi / 180)).concatenating(CGAffineTransform(translationX: c.x, y: c.y))
    }

    public static func affine(_ t: MarkTransform) -> CGAffineTransform {
        CGAffineTransform(a: t.k, b: 0, c: 0, d: t.k, tx: t.tx, ty: t.ty)
    }

    /// A text node: `translate(dx dy)` applied after its rotation.
    public static func text(_ node: TextNode) -> CGAffineTransform? {
        let rot = node.rotation.map { r in rotation(degrees: r, about: node.rotationCentre ?? .zero) }
        let nudge = node.renderedNudge.map { CGAffineTransform(translationX: $0.x, y: $0.y) }
        switch (rot, nudge) {
        case (nil, nil): return nil
        case (let r?, nil): return r
        case (nil, let n?): return n
        case (let r?, let n?): return r.concatenating(n)
        }
    }

    public static func isLinearIdentity(_ t: CGAffineTransform?) -> Bool {
        guard let t else { return true }
        return t.a == 1 && t.b == 0 && t.c == 0 && t.d == 1
    }
}
