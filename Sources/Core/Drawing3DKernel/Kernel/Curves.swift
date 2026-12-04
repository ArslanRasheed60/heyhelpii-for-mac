import Foundation

/// A curve in three dimensions, parameter `t` in [0, 1].
protocol ParametricCurve {
    func point(at t: Double) -> Vec3
}

/// A curve with its arc-length table, the tangents and the rotation-minimizing frames a tube follows.
struct ArcLengthCurve<Base: ParametricCurve & Sendable>: Sendable {
    let base: Base
    let lengths: [Double]

    init(_ base: Base, divisions: Int = 200) {
        self.base = base
        var table: [Double] = []
        table.reserveCapacity(divisions + 1)
        table.append(0)
        var last = base.point(at: 0)
        var sum = 0.0
        for step in 1...divisions {
            let current = base.point(at: Double(step) / Double(divisions))
            sum += vDistanceSquared(current, last).squareRoot()
            table.append(sum)
            last = current
        }
        lengths = table
    }

    var totalLength: Double { lengths[lengths.count - 1] }

    /// Arc fraction `u` to curve parameter.
    func parameter(atFraction u: Double) -> Double {
        let count = lengths.count
        let target = u * lengths[count - 1]
        var low = 0
        var high = count - 1
        while low <= high {
            let middle = low + (high - low) / 2
            let difference = lengths[middle] - target
            if difference < 0 {
                low = middle + 1
            } else if difference > 0 {
                high = middle - 1
            } else {
                high = middle
                break
            }
        }
        guard high >= 0, high + 1 < count || lengths[high] == target else { return .nan }
        if lengths[high] == target { return Double(high) / Double(count - 1) }
        let before = lengths[high]
        let fraction = (target - before) / (lengths[high + 1] - before)
        return (Double(high) + fraction) / Double(count - 1)
    }

    func point(atFraction u: Double) -> Vec3 { base.point(at: parameter(atFraction: u)) }

    /// Central difference at t +/- 1e-4, clamped to the curve's ends.
    func tangent(at t: Double) -> Vec3 {
        let before = t - 1e-4 < 0 ? 0 : t - 1e-4
        let after = t + 1e-4 > 1 ? 1 : t + 1e-4
        return vNormalized(base.point(at: after) - base.point(at: before))
    }

    func tangent(atFraction u: Double) -> Vec3 { tangent(at: parameter(atFraction: u)) }

    struct Frames {
        var tangents: [Vec3]
        var normals: [Vec3]
        var binormals: [Vec3]
    }

    /// The first normal comes from the axis the first tangent leans on least (the last axis wins a tie). Each later
    /// normal is the previous one turned by the change in tangent. A closed curve spreads the leftover twist.
    func frames(segments: Int, closed: Bool) -> Frames {
        var tangents = [Vec3](repeating: .zero, count: segments + 1)
        for index in 0...segments {
            tangents[index] = tangent(atFraction: Double(index) / Double(segments))
        }
        var normals = [Vec3](repeating: .zero, count: segments + 1)
        var binormals = [Vec3](repeating: .zero, count: segments + 1)

        var smallest = Double.greatestFiniteMagnitude
        var lean = Vec3.zero
        let first = tangents[0]
        if abs(first.x) <= smallest {
            smallest = abs(first.x)
            lean = Vec3(1, 0, 0)
        }
        if abs(first.y) <= smallest {
            smallest = abs(first.y)
            lean = Vec3(0, 1, 0)
        }
        if abs(first.z) <= smallest { lean = Vec3(0, 0, 1) }
        let side = vNormalized(vCross(first, lean))
        normals[0] = vCross(first, side)
        binormals[0] = vCross(first, normals[0])

        for index in stride(from: 1, through: segments, by: 1) {
            var normal = normals[index - 1]
            let change = vCross(tangents[index - 1], tangents[index])
            if vLength(change) > Double.ulpOfOne {
                let axis = vNormalized(change)
                let cosine = clampJS(vDot(tangents[index - 1], tangents[index]), -1, 1)
                normal = rotated(normal, about: axis, by: acos(cosine))
            }
            normals[index] = normal
            binormals[index] = vCross(tangents[index], normal)
        }

        if closed {
            var twist = acos(clampJS(vDot(normals[0], normals[segments]), -1, 1)) / Double(segments)
            if vDot(tangents[0], vCross(normals[0], normals[segments])) > 0 { twist = -twist }
            for index in stride(from: 1, through: segments, by: 1) {
                normals[index] = rotated(normals[index], about: tangents[index], by: twist * Double(index))
                binormals[index] = vCross(tangents[index], normals[index])
            }
        }
        return Frames(tangents: tangents, normals: normals, binormals: binormals)
    }
}

/// A centripetal Catmull-Rom spline through points. An open curve's ends use reflected phantom points.
struct CatmullRomCurve: ParametricCurve, Sendable {
    let points: [Vec3]
    let closed: Bool

    func point(at t: Double) -> Vec3 {
        let count = points.count
        let scaled = Double(count - (closed ? 0 : 1)) * t
        var whole = scaled.rounded(.down)
        var weight = scaled - whole
        guard whole.isFinite, weight.isFinite else { return Vec3(repeating: .nan) }
        if closed {
            if !(whole > 0) { whole += ((abs(whole) / Double(count)).rounded(.down) + 1) * Double(count) }
        } else if weight == 0 && Int(whole) == count - 1 {
            whole = Double(count - 2)
            weight = 1
        }
        let segment = Int(whole)

        let p1 = points[segment % count]
        let p2 = points[(segment + 1) % count]
        let p0: Vec3
        if closed || segment > 0 {
            p0 = points[(segment - 1) % count]
        } else {
            p0 = (points[0] - points[1]) + points[0]
        }
        let p3: Vec3
        if closed || segment + 2 < count {
            p3 = points[(segment + 2) % count]
        } else {
            p3 = (points[count - 1] - points[count - 2]) + points[count - 1]
        }

        var dt0 = pow(vDistanceSquared(p0, p1), 0.25)
        var dt1 = pow(vDistanceSquared(p1, p2), 0.25)
        var dt2 = pow(vDistanceSquared(p2, p3), 0.25)
        if dt1 < 1e-4 { dt1 = 1 }
        if dt0 < 1e-4 { dt0 = dt1 }
        if dt2 < 1e-4 { dt2 = dt1 }

        return Vec3(
            hermite(p0.x, p1.x, p2.x, p3.x, dt0, dt1, dt2, weight),
            hermite(p0.y, p1.y, p2.y, p3.y, dt0, dt1, dt2, weight),
            hermite(p0.z, p1.z, p2.z, p3.z, dt0, dt1, dt2, weight))
    }

    private func hermite(_ x0: Double, _ x1: Double, _ x2: Double, _ x3: Double,
                         _ dt0: Double, _ dt1: Double, _ dt2: Double, _ t: Double) -> Double {
        var tangent1 = (x1 - x0) / dt0 - (x2 - x0) / (dt0 + dt1) + (x2 - x1) / dt1
        var tangent2 = (x2 - x1) / dt1 - (x3 - x1) / (dt1 + dt2) + (x3 - x2) / dt2
        tangent1 *= dt1
        tangent2 *= dt1
        let c0 = x1
        let c1 = tangent1
        let c2 = -3 * x1 + 3 * x2 - 2 * tangent1 - tangent2
        let c3 = 2 * x1 - 2 * x2 + tangent1 + tangent2
        let t2 = t * t
        let t3 = t2 * t
        return c0 + c1 * t + c2 * t2 + c3 * t3
    }
}

/// The spring's helix.
struct HelixCurve: ParametricCurve, Sendable {
    let radius: Double
    let height: Double
    let coils: Double

    func point(at t: Double) -> Vec3 {
        let angle = t * coils * Double.pi * 2
        return Vec3(radius * cos(angle), -height / 2 + height * t, radius * sin(angle))
    }
}
