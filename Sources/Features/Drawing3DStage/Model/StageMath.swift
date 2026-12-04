import CoreGraphics
import Foundation
import simd

/// Right-handed, y up, Metal clip space. Camera math of.
enum StageMath {
    static func perspective(fieldOfViewDegrees fov: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
        let f = 1 / tan(fov * .pi / 360)
        return simd_float4x4(columns: (
            SIMD4(f / max(aspect, 1e-4), 0, 0, 0),
            SIMD4(0, f, 0, 0),
            SIMD4(0, 0, far / (near - far), -1),
            SIMD4(0, 0, near * far / (near - far), 0)))
    }

    static func orthographic(halfSize h: Float, near: Float, far: Float) -> simd_float4x4 {
        simd_float4x4(columns: (
            SIMD4(1 / h, 0, 0, 0),
            SIMD4(0, 1 / h, 0, 0),
            SIMD4(0, 0, -1 / (far - near), 0),
            SIMD4(0, 0, -near / (far - near), 1)))
    }

    static func lookAt(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
        let back = safeNormalize(eye - target, fallback: SIMD3(0, 0, 1))
        let right = safeNormalize(cross(up, back), fallback: SIMD3(1, 0, 0))
        let upward = cross(back, right)
        return simd_float4x4(columns: (
            SIMD4(right.x, upward.x, back.x, 0),
            SIMD4(right.y, upward.y, back.y, 0),
            SIMD4(right.z, upward.z, back.z, 0),
            SIMD4(-dot(right, eye), -dot(upward, eye), -dot(back, eye), 1)))
    }

    static func trs(position: SIMD3<Float>, rotation: simd_quatf, scale: Float) -> simd_float4x4 {
        let r = simd_float3x3(rotation)
        return simd_float4x4(columns: (
            SIMD4(r.columns.0 * scale, 0),
            SIMD4(r.columns.1 * scale, 0),
            SIMD4(r.columns.2 * scale, 0),
            SIMD4(position, 1)))
    }

    /// The object rectangle folded into clip space, so every pass sees one camera.
    static func rectFold(rect: CGRect?, targetWidth W: Float, targetHeight H: Float) -> simd_float4x4 {
        guard let rect, W > 0, H > 0 else { return matrix_identity_float4x4 }
        let x = Float(rect.minX), y = Float(rect.minY), w = Float(rect.width), h = Float(rect.height)
        return simd_float4x4(columns: (
            SIMD4(w / W, 0, 0, 0),
            SIMD4(0, h / H, 0, 0),
            SIMD4(0, 0, 1, 0),
            SIMD4((2 * x + w) / W - 1, 1 - (2 * y + h) / H, 0, 1)))
    }

    static func safeNormalize(_ v: SIMD3<Float>, fallback: SIMD3<Float>) -> SIMD3<Float> {
        let l = length(v)
        return l > 1e-8 ? v / l : fallback
    }

    static func transform(_ m: simd_float4x4, _ p: SIMD3<Float>) -> SIMD3<Float> {
        let v = m * SIMD4(p, 1)
        return SIMD3(v.x, v.y, v.z)
    }

    static func clamp01(_ value: Double) -> Double { min(1, max(0, value)) }
}

extension CGRect {
    /// Union with a stage's meaning: a null rectangle contributes nothing.
    func stageUnion(_ other: CGRect) -> CGRect { isNull ? other : (other.isNull ? self : union(other)) }
}

/// The eight-bit sRGB hex an ink or tone arrives as.
public enum StageColor {
    /// `#rgb` or `#rrggbb` or with alpha, as sRGB 0..1 with alpha. `nil` when it is not hex.
    public static func parse(_ text: String) -> SIMD4<Float>? {
        var digits = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard digits.hasPrefix("#") else { return nil }
        digits.removeFirst()
        let values = digits.map(\.hexDigitValue)
        guard values.allSatisfy({ $0 != nil }) else { return nil }
        let v = values.map { $0! }
        switch v.count {
        case 3: return SIMD4(Float(v[0] * 17) / 255, Float(v[1] * 17) / 255, Float(v[2] * 17) / 255, 1)
        case 4: return SIMD4(Float(v[0] * 17) / 255, Float(v[1] * 17) / 255, Float(v[2] * 17) / 255, Float(v[3] * 17) / 255)
        case 6, 8:
            func c(_ i: Int) -> Float { Float(v[i] * 16 + v[i + 1]) / 255 }
            return SIMD4(c(0), c(2), c(4), v.count == 8 ? c(6) : 1)
        default: return nil
        }
    }

    public static func linearToSRGB(_ value: Float) -> Float {
        value <= 0.0031308 ? value * 12.92 : pow(value, 0.41666) * 1.055 - 0.055
    }
}
