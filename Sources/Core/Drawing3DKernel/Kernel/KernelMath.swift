import Foundation

typealias Vec2 = SIMD2<Double>
typealias Vec3 = SIMD3<Double>
typealias Vec3f = SIMD3<Float>
typealias Vec2f = SIMD2<Float>


/// `Math.round`: ties go up, also for negatives.
@inline(__always) func jsRound(_ value: Double) -> Double {
    guard value.isFinite else { return value }
    let down = value.rounded(.down)
    return value - down >= 0.5 ? down + 1 : down
}

/// The engine's `r3`: rounded to 3 decimals.
@inline(__always) func round3(_ value: Double) -> Double { jsRound(value * 1000) / 1000 }

@inline(__always) func jsMax(_ a: Double, _ b: Double) -> Double {
    if a.isNaN || b.isNaN { return .nan }
    return a > b ? a : b
}

@inline(__always) func jsMin(_ a: Double, _ b: Double) -> Double {
    if a.isNaN || b.isNaN { return .nan }
    return a < b ? a : b
}

@inline(__always) func clampJS(_ value: Double, _ low: Double, _ high: Double) -> Double {
    jsMax(low, jsMin(high, value))
}

@inline(__always) func jsSign(_ value: Double) -> Double {
    if value > 0 { return 1 }
    if value < 0 { return -1 }
    return value
}

/// A segment count: rounded and clamped. A value `NaN` cannot reach this through a recipe unless coordinates overflow;
/// it lands on the low bound rather than trapping.
@inline(__always) func roundedCount(_ value: Double, _ low: Int, _ high: Int) -> Int {
    let clamped = clampJS(jsRound(value), Double(low), Double(high))
    return clamped.isNaN ? low : Int(clamped)
}

/// `Math.hypot`, scaled and compensated so large and small components stay exact enough.
func jsHypot(_ x: Double, _ y: Double, _ z: Double = 0) -> Double {
    if x.isInfinite || y.isInfinite || z.isInfinite { return .infinity }
    if x.isNaN || y.isNaN || z.isNaN { return .nan }
    let largest = max(abs(x), abs(y), abs(z))
    if largest == 0 { return 0 }
    var sum = 0.0
    var compensation = 0.0
    for component in [x, y, z] {
        let scaled = component / largest
        let summand = scaled * scaled - compensation
        let preliminary = sum + summand
        compensation = (preliminary - sum) - summand
        sum = preliminary
    }
    return sum.squareRoot() * largest
}

@inline(__always) func vDot(_ a: Vec3, _ b: Vec3) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }

@inline(__always) func vCross(_ a: Vec3, _ b: Vec3) -> Vec3 {
    Vec3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

@inline(__always) func vLengthSquared(_ a: Vec3) -> Double { a.x * a.x + a.y * a.y + a.z * a.z }
@inline(__always) func vLength(_ a: Vec3) -> Double { vLengthSquared(a).squareRoot() }

@inline(__always) func vNormalized(_ a: Vec3) -> Vec3 {
    let length = vLength(a)
    let divisor = (length == 0 || length.isNaN) ? 1.0 : length
    let scale = 1 / divisor
    return Vec3(a.x * scale, a.y * scale, a.z * scale)
}

@inline(__always) func vDistanceSquared(_ a: Vec3, _ b: Vec3) -> Double {
    let dx = a.x - b.x, dy = a.y - b.y, dz = a.z - b.z
    return dx * dx + dy * dy + dz * dz
}

@inline(__always) func toFloat(_ v: Vec3) -> Vec3f { Vec3f(Float(v.x), Float(v.y), Float(v.z)) }
@inline(__always) func toDouble(_ v: Vec3f) -> Vec3 { Vec3(Double(v.x), Double(v.y), Double(v.z)) }

/// A rotation in the kernel's double precision, `[x, y, z, w]`.
struct KernelQuaternion: Equatable {
    var x: Double
    var y: Double
    var z: Double
    var w: Double

    func normalized() -> KernelQuaternion {
        let length = (x * x + y * y + z * z + w * w).squareRoot()
        if length == 0 { return KernelQuaternion(x: 0, y: 0, z: 0, w: 1) }
        let scale = 1 / length
        return KernelQuaternion(x: x * scale, y: y * scale, z: z * scale, w: w * scale)
    }

    /// The shortest arc between two unit vectors. Opposite vectors have no shortest arc, so they turn half way round an
    /// axis picked from `from`: `-y` from `y` is 180 degrees about z.
    static func shortestArc(from: Vec3, to: Vec3) -> KernelQuaternion {
        let r = vDot(from, to) + 1
        if r < 1e-8 {
            if abs(from.x) > abs(from.z) {
                return KernelQuaternion(x: -from.y, y: from.x, z: 0, w: 0).normalized()
            }
            return KernelQuaternion(x: 0, y: -from.z, z: from.y, w: 0).normalized()
        }
        let axis = vCross(from, to)
        return KernelQuaternion(x: axis.x, y: axis.y, z: axis.z, w: r).normalized()
    }
}

/// An affine transform with the normal matrix (inverse transpose of its 3x3) the geometry's normals go through.
struct AffineTransform {
    var c0: Vec3
    var c1: Vec3
    var c2: Vec3
    var translation: Vec3

    static func rotation(_ q: KernelQuaternion) -> AffineTransform {
        let x2 = q.x + q.x, y2 = q.y + q.y, z2 = q.z + q.z
        let xx = q.x * x2, xy = q.x * y2, xz = q.x * z2
        let yy = q.y * y2, yz = q.y * z2, zz = q.z * z2
        let wx = q.w * x2, wy = q.w * y2, wz = q.w * z2
        return AffineTransform(
            c0: Vec3(1 - (yy + zz), xy + wz, xz - wy),
            c1: Vec3(xy - wz, 1 - (xx + zz), yz + wx),
            c2: Vec3(xz + wy, yz - wx, 1 - (xx + yy)),
            translation: .zero)
    }

    static func translation(_ x: Double, _ y: Double, _ z: Double) -> AffineTransform {
        AffineTransform(c0: Vec3(1, 0, 0), c1: Vec3(0, 1, 0), c2: Vec3(0, 0, 1), translation: Vec3(x, y, z))
    }

    static func scale(_ x: Double, _ y: Double, _ z: Double) -> AffineTransform {
        AffineTransform(c0: Vec3(x, 0, 0), c1: Vec3(0, y, 0), c2: Vec3(0, 0, z), translation: .zero)
    }

    func applied(toPoint p: Vec3) -> Vec3 {
        Vec3(c0.x * p.x + c1.x * p.y + c2.x * p.z + translation.x,
             c0.y * p.x + c1.y * p.y + c2.y * p.z + translation.y,
             c0.z * p.x + c1.z * p.y + c2.z * p.z + translation.z)
    }

    /// The rows of the normal matrix; all zero when the transform is singular.
    func normalMatrixRows() -> (Vec3, Vec3, Vec3) {
        let n11 = c0.x, n21 = c0.y, n31 = c0.z
        let n12 = c1.x, n22 = c1.y, n32 = c1.z
        let n13 = c2.x, n23 = c2.y, n33 = c2.z
        let t11 = n33 * n22 - n32 * n23
        let t12 = n32 * n13 - n33 * n12
        let t13 = n23 * n12 - n22 * n13
        let determinant = n11 * t11 + n21 * t12 + n31 * t13
        if determinant == 0 { return (.zero, .zero, .zero) }
        let inverse = 1 / determinant
        return (
            Vec3(t11 * inverse, (n31 * n23 - n33 * n21) * inverse, (n32 * n21 - n31 * n22) * inverse),
            Vec3(t12 * inverse, (n33 * n11 - n31 * n13) * inverse, (n31 * n12 - n32 * n11) * inverse),
            Vec3(t13 * inverse, (n21 * n13 - n23 * n11) * inverse, (n22 * n11 - n21 * n12) * inverse)
        )
    }
}

/// `v` turned `angle` radians about the unit `axis`, as a rotation matrix applies it.
func rotated(_ v: Vec3, about axis: Vec3, by angle: Double) -> Vec3 {
    let c = cos(angle), s = sin(angle), t = 1 - c
    let tx = t * axis.x, ty = t * axis.y
    let x = (tx * axis.x + c) * v.x + (tx * axis.y - s * axis.z) * v.y + (tx * axis.z + s * axis.y) * v.z
    let y = (tx * axis.y + s * axis.z) * v.x + (ty * axis.y + c) * v.y + (ty * axis.z - s * axis.x) * v.z
    let z = (tx * axis.z - s * axis.y) * v.x + (ty * axis.z + s * axis.x) * v.y + (t * axis.z * axis.z + c) * v.z
    return Vec3(x, y, z)
}
