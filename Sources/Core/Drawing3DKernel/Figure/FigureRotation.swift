import Foundation

/// The engine's rotation helpers for placing parts: three.js's Euler 'XYZ' both ways, quaternions `[x, y, z, w]`.
enum FigureRotation {
    /// A rot in degrees applied to a vector: Rz, then Ry, then Rx, so the matrix is Rx·Ry·Rz.
    static func turn3(_ degrees: Vec3, _ v: Vec3) -> Vec3 {
        let ax = degrees.x * Double.pi / 180, ay = degrees.y * Double.pi / 180, az = degrees.z * Double.pi / 180
        var x = v.x, y = v.y, z = v.z
        (x, y) = (x * cos(az) - y * sin(az), x * sin(az) + y * cos(az))
        (x, z) = (x * cos(ay) + z * sin(ay), -x * sin(ay) + z * cos(ay))
        (y, z) = (y * cos(ax) - z * sin(ax), y * sin(ax) + z * cos(ax))
        return Vec3(x, y, z)
    }

    static func quaternion(euler degrees: Vec3) -> KernelQuaternion {
        let hx = degrees.x * Double.pi / 360, hy = degrees.y * Double.pi / 360, hz = degrees.z * Double.pi / 360
        let c1 = cos(hx), c2 = cos(hy), c3 = cos(hz)
        let s1 = sin(hx), s2 = sin(hy), s3 = sin(hz)
        return KernelQuaternion(x: s1 * c2 * c3 + c1 * s2 * s3,
                                y: c1 * s2 * c3 - s1 * c2 * s3,
                                z: c1 * c2 * s3 + s1 * s2 * c3,
                                w: c1 * c2 * c3 - s1 * s2 * s3)
    }

    static func quaternion(axis: Vec3, degrees: Double) -> KernelQuaternion {
        let hypotenuse = jsHypot(axis.x, axis.y, axis.z)
        let length = hypotenuse == 0 ? 1 : hypotenuse
        let half = degrees * Double.pi / 360
        let s = sin(half)
        return KernelQuaternion(x: axis.x / length * s, y: axis.y / length * s, z: axis.z / length * s, w: cos(half))
    }

    static func multiply(_ a: KernelQuaternion, _ b: KernelQuaternion) -> KernelQuaternion {
        KernelQuaternion(x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
                         y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
                         z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
                         w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z)
    }

    /// Back to degrees, each rounded to 3 decimals.
    static func euler(_ q: KernelQuaternion) -> Vec3 {
        let (x, y, z, w) = (q.x, q.y, q.z, q.w)
        let m11 = 1 - 2 * (y * y + z * z), m12 = 2 * (x * y - w * z), m13 = 2 * (x * z + w * y)
        let m22 = 1 - 2 * (x * x + z * z), m23 = 2 * (y * z - w * x), m32 = 2 * (y * z + w * x), m33 = 1 - 2 * (x * x + y * y)
        let ry = asin(clampJS(m13, -1, 1))
        let rx: Double, rz: Double
        if abs(m13) < 0.9999999 {
            rx = atan2(-m23, m33)
            rz = atan2(-m12, m11)
        } else {
            rx = atan2(m32, m22)
            rz = 0
        }
        return Vec3(round3(rx * 180 / Double.pi), round3(ry * 180 / Double.pi), round3(rz * 180 / Double.pi))
    }

    static func rotate(_ q: KernelQuaternion, _ p: Vec3) -> Vec3 {
        let (x, y, z, w) = (q.x, q.y, q.z, q.w)
        let ix = w * p.x + y * p.z - z * p.y
        let iy = w * p.y + z * p.x - x * p.z
        let iz = w * p.z + x * p.y - y * p.x
        let iw = -x * p.x - y * p.y - z * p.z
        return Vec3(ix * w + iw * -x + iy * -z - iz * -y,
                    iy * w + iw * -y + iz * -x - ix * -z,
                    iz * w + iw * -z + ix * -y - iy * -x)
    }
}
