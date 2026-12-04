import Foundation

/// Balls and sticks melted together with a smooth union and meshed with surface nets.
enum SoftShape {
    /// How many balls and how many sticks a blob reads.
    static let maximumPrimitivesPerList = 64

    private struct Primitive {
        var isStick: Bool
        var a: Vec3
        var d: Vec3
        var inverseLengthSquared: Double
        var r1: Double
        var r2: Double
        var reach: Double

        @inline(__always)
        func distance(_ x: Double, _ y: Double, _ z: Double) -> Double {
            let px = x - a.x, py = y - a.y, pz = z - a.z
            if !isStick { return (px * px + py * py + pz * pz).squareRoot() - r1 }
            var h = (px * d.x + py * d.y + pz * d.z) * inverseLengthSquared
            h = h < 0 ? 0 : h > 1 ? 1 : h
            let qx = px - d.x * h, qy = py - d.y * h, qz = pz - d.z * h
            return (qx * qx + qy * qy + qz * qz).squareRoot() - (r1 + (r2 - r1) * h)
        }
    }

    static func buffers(recipe: PartRecipe) -> MeshBuffers? {
        let primitives = readPrimitives(recipe)
        guard !primitives.isEmpty else { return nil }

        var meanRadius = 0.0
        var low = Vec3(repeating: .infinity)
        var high = Vec3(repeating: -.infinity)
        for primitive in primitives {
            meanRadius += (primitive.r1 + primitive.r2) / 2
            for axis in 0..<3 {
                low[axis] = min(low[axis], primitive.a[axis] - primitive.reach, primitive.a[axis] + primitive.d[axis] - primitive.reach)
                high[axis] = max(high[axis], primitive.a[axis] + primitive.reach, primitive.a[axis] + primitive.d[axis] + primitive.reach)
            }
        }
        meanRadius /= Double(primitives.count)
        let blend = clampJS(recipe.number("blend", meanRadius * 0.5), 0, meanRadius * 4)
        let margin = blend * 0.3 + meanRadius * 0.15
        for axis in 0..<3 {
            low[axis] -= margin
            high[axis] += margin
        }

        var rate = 1.0
        for primitive in primitives where primitive.isStick && primitive.inverseLengthSquared > 0 {
            let taper = primitive.r2 - primitive.r1
            rate = max(rate, (1 + taper * taper * primitive.inverseLengthSquared).squareRoot())
        }
        rate *= 1.05

        let span = max(high.x - low.x, high.y - low.y, high.z - low.z)
        let step = span / 48
        let counts = (0..<3).map { axis -> Int in
            let cells = ((high[axis] - low[axis]) / step).rounded(.up)
            return max(2, (cells.isFinite ? Int(cells) : 0) + 1)
        }
        let net = SurfaceNet(primitives: primitives, blend: blend, rate: rate, low: low, step: step, nx: counts[0], ny: counts[1], nz: counts[2])
        return net.mesh()
    }

    /// `[x, y, z, r]` or `{at, r}` balls, and `[x1, y1, z1, x2, y2, z2, r, r2]`, `[[a], [b], r, r2]` or `{from, to, r, r2}`
    /// sticks. A stick's second radius falls back to its first when missing or not above zero.
    private static func readPrimitives(_ recipe: PartRecipe) -> [Primitive] {
        var list: [Primitive] = []
        for ball in (recipe.value("balls")?.arrayValue ?? []).prefix(maximumPrimitivesPerList) {
            var entries: [RecipeValue]?
            if let values = ball.arrayValue {
                entries = values
            } else if let fields = ball.objectValue {
                let at = fields["at"]?.arrayValue ?? [0, 0, 0]
                entries = at + [fields["r"] ?? .null]
            }
            guard let entries, entries.count >= 4,
                  let x = entries[0].finiteNumber, let y = entries[1].finiteNumber, let z = entries[2].finiteNumber,
                  let r = entries[3].finiteNumber, r > 0 else { continue }
            list.append(Primitive(isStick: false, a: Vec3(x, y, z), d: .zero, inverseLengthSquared: 0, r1: r, r2: r, reach: r))
        }
        for stick in (recipe.value("sticks")?.arrayValue ?? []).prefix(maximumPrimitivesPerList) {
            var entries: [RecipeValue]?
            if let values = stick.arrayValue {
                if values.count >= 7, case .number = values[0] {
                    entries = values
                } else if values.count >= 2, let a = values[0].arrayValue, let b = values[1].arrayValue {
                    entries = a + b + [values.count > 2 ? values[2] : .null, values.count > 3 ? values[3] : .null]
                }
            } else if let fields = stick.objectValue, let a = fields["from"]?.arrayValue, let b = fields["to"]?.arrayValue {
                entries = a + b + [fields["r"] ?? .null, fields["r2"] ?? .null]
            }
            guard let entries, entries.count >= 7 else { continue }
            let leading = entries.prefix(7).compactMap(\.finiteNumber)
            guard leading.count == 7, leading[6] > 0 else { continue }
            var r2 = leading[6]
            if entries.count > 7, let second = entries[7].finiteNumber, second > 0 { r2 = second }
            let a = Vec3(leading[0], leading[1], leading[2])
            let d = Vec3(leading[3] - leading[0], leading[4] - leading[1], leading[5] - leading[2])
            let lengthSquared = vLengthSquared(d)
            list.append(Primitive(isStick: true, a: a, d: d, inverseLengthSquared: lengthSquared > 1e-12 ? 1 / lengthSquared : 0,
                                  r1: leading[6], r2: r2, reach: max(leading[6], r2)))
        }
        return list
    }

    /// A point in every grid cell the surface crosses and a quad round every grid edge it crosses, wound to face out
    /// (the field is negative inside). The field is sampled only near the surface, by halving blocks from 8 cells wide
    /// to 1 and skipping any block that cannot hold it, each block seeing only the primitives near it.
    private final class SurfaceNet {
        let primitives: [Primitive]
        let k: Double
        let quarterK: Double
        let inverseK: Double
        let rate: Double
        let low: Vec3
        let step: Double
        let nx: Int, ny: Int, nz: Int
        let cx: Int, cy: Int, cz: Int

        // The six nested lists of primitives near the current block. `activeLevel` -1 means all of them.
        var lists: [[Int]]
        var listCounts = [Int](repeating: 0, count: 6)
        var nearCentre: [Double]
        var activeLevel = -1

        var values: [Float]
        var sampled: [Bool]
        var cellPoint: [Int32]
        var corner = [Double](repeating: 0, count: 8)
        var positions: [Vec3f] = []
        var normals: [Vec3f] = []
        var crossed: [SIMD3<Int>] = []

        // The cube's 12 edges as pairs of corner numbers (corner c is at x = c & 1, y = (c >> 1) & 1, z = c >> 2).
        static let edgeA = [0, 2, 4, 6, 0, 1, 4, 5, 0, 1, 2, 3]
        static let edgeB = [1, 3, 5, 7, 2, 3, 6, 7, 4, 5, 6, 7]

        init(primitives: [Primitive], blend: Double, rate: Double, low: Vec3, step: Double, nx: Int, ny: Int, nz: Int) {
            self.primitives = primitives
            k = blend
            quarterK = blend * 0.25
            inverseK = blend > 0 ? 1 / blend : 0
            self.rate = rate
            self.low = low
            self.step = step
            self.nx = nx
            self.ny = ny
            self.nz = nz
            cx = nx - 1
            cy = ny - 1
            cz = nz - 1
            lists = Array(repeating: [Int](repeating: 0, count: primitives.count), count: 6)
            nearCentre = [Double](repeating: 0, count: primitives.count)
            values = [Float](repeating: 0, count: nx * ny * nz)
            sampled = [Bool](repeating: false, count: nx * ny * nz)
            cellPoint = [Int32](repeating: -1, count: cx * cy * cz)
        }

        /// The smooth union of the active primitives' distances, in list order. Negative is inside.
        func field(_ x: Double, _ y: Double, _ z: Double) -> Double {
            var best = 1e9
            let count = activeLevel < 0 ? primitives.count : listCounts[activeLevel]
            for slot in 0..<count {
                let primitiveIndex = activeLevel < 0 ? slot : lists[activeLevel][slot]
                let d = primitives[primitiveIndex].distance(x, y, z)
                if d < best + k {
                    if k > 0 && best < 1e8 {
                        var m = k - (best > d ? best - d : d - best)
                        m = m > 0 ? m * inverseK : 0
                        best = (best < d ? best : d) - m * m * quarterK
                    } else if d < best {
                        best = d
                    }
                }
            }
            return best
        }

        /// Keeps, of what the parent block kept, the primitives whose distance at this block's middle is below
        /// best + 2·rate·reach + blend.
        func focus(depth: Int, _ x: Double, _ y: Double, _ z: Double, reach: Double) {
            let fromCount = depth == 0 ? primitives.count : listCounts[depth - 1]
            var best = 1e9
            for slot in 0..<fromCount {
                let primitiveIndex = depth == 0 ? slot : lists[depth - 1][slot]
                let d = primitives[primitiveIndex].distance(x, y, z)
                nearCentre[slot] = d
                if d < best { best = d }
            }
            let cutoff = best + 2 * rate * reach + k
            var kept = 0
            for slot in 0..<fromCount where nearCentre[slot] < cutoff {
                lists[depth][kept] = depth == 0 ? slot : lists[depth - 1][slot]
                kept += 1
            }
            listCounts[depth] = kept
            activeLevel = depth
        }

        func sample(_ x: Int, _ y: Int, _ z: Int) -> Double {
            let index = x + nx * (y + ny * z)
            if !sampled[index] {
                values[index] = Float(field(low.x + Double(x) * step, low.y + Double(y) * step, low.z + Double(z) * step))
                sampled[index] = true
            }
            return Double(values[index])
        }

        func crossCell(_ x: Int, _ y: Int, _ z: Int) {
            var sx = 0.0, sy = 0.0, sz = 0.0
            var crossings = 0.0
            for edge in 0..<12 {
                let a = Self.edgeA[edge], b = Self.edgeB[edge]
                let va = corner[a], vb = corner[b]
                if (va < 0) == (vb < 0) { continue }
                let t = va / (va - vb)
                sx += Double(a & 1) + Double((b & 1) - (a & 1)) * t
                sy += Double((a >> 1) & 1) + Double(((b >> 1) & 1) - ((a >> 1) & 1)) * t
                sz += Double(a >> 2) + Double((b >> 2) - (a >> 2)) * t
                crossings += 1
            }
            let px = low.x + (Double(x) + sx / crossings) * step
            let py = low.y + (Double(y) + sy / crossings) * step
            let pz = low.z + (Double(z) + sz / crossings) * step
            // The gradient from four samples at a tetrahedron's corners round the point.
            let e = step * 0.5
            let a = field(px + e, py - e, pz - e)
            let b = field(px - e, py - e, pz + e)
            let c = field(px - e, py + e, pz - e)
            let d = field(px + e, py + e, pz + e)
            let gx = a - b - c + d, gy = -a - b + c + d, gz = -a + b - c + d
            let length = (gx * gx + gy * gy + gz * gz).squareRoot()
            let divisor = (length == 0 || length.isNaN) ? 1 : length
            cellPoint[x + cx * (y + cy * z)] = Int32(positions.count)
            positions.append(Vec3f(Float(px), Float(py), Float(pz)))
            normals.append(Vec3f(Float(gx / divisor), Float(gy / divisor), Float(gz / divisor)))
            crossed.append(SIMD3(x, y, z))
        }

        func visit(_ x0: Int, _ y0: Int, _ z0: Int, size: Int, depth: Int) {
            let x1 = min(x0 + size, cx), y1 = min(y0 + size, cy), z1 = min(z0 + size, cz)
            if x0 >= x1 || y0 >= y1 || z0 >= z1 { return }
            let dx = Double(x1 - x0), dy = Double(y1 - y0), dz = Double(z1 - z0)
            let halfDiagonal = 0.5 * step * (dx * dx + dy * dy + dz * dz).squareRoot()
            if size > 1 {
                focus(depth: depth,
                      low.x + Double(x0 + x1) * 0.5 * step,
                      low.y + Double(y0 + y1) * 0.5 * step,
                      low.z + Double(z0 + z1) * 0.5 * step,
                      reach: halfDiagonal + step)
            }
            var inside = 0
            var nearest = 1e9
            for c in 0..<8 {
                let value = sample((c & 1) != 0 ? x1 : x0, ((c >> 1) & 1) != 0 ? y1 : y0, (c >> 2) != 0 ? z1 : z0)
                corner[c] = value
                if value < 0 { inside += 1 }
                let magnitude = value < 0 ? -value : value
                if magnitude < nearest { nearest = magnitude }
            }
            if size == 1 {
                if inside != 0 && inside != 8 { crossCell(x0, y0, z0) }
                return
            }
            if (inside == 0 || inside == 8) && nearest > halfDiagonal * rate { return }
            let half = size >> 1
            for c in 0..<8 {
                visit(x0 + (c & 1) * half, y0 + ((c >> 1) & 1) * half, z0 + (c >> 2) * half, size: half, depth: depth + 1)
            }
        }

        func cell(_ x: Int, _ y: Int, _ z: Int) -> Int32 {
            if x < 0 || y < 0 || z < 0 || x >= cx || y >= cy || z >= cz { return -1 }
            return cellPoint[x + cx * (y + cy * z)]
        }

        func mesh() -> MeshBuffers {
            let root = 8
            for z in stride(from: 0, to: cz, by: root) {
                for y in stride(from: 0, to: cy, by: root) {
                    for x in stride(from: 0, to: cx, by: root) {
                        visit(x, y, z, size: root, depth: 0)
                    }
                }
            }
            var indices: [UInt32] = []
            indices.reserveCapacity(crossed.count * 6)
            func quad(_ a: Int32, _ b: Int32, _ c: Int32, _ d: Int32, inside: Bool) {
                if a < 0 || b < 0 || c < 0 || d < 0 { return }
                let ua = UInt32(a), ub = UInt32(b), uc = UInt32(c), ud = UInt32(d)
                if inside {
                    indices.append(contentsOf: [ua, ub, uc, ua, uc, ud])
                } else {
                    indices.append(contentsOf: [ua, uc, ub, ua, ud, uc])
                }
            }
            for point in crossed {
                let x = point.x, y = point.y, z = point.z
                let base = x + nx * (y + ny * z)
                let here = values[base] < 0
                if (values[base + 1] < 0) != here {
                    quad(cell(x, y - 1, z - 1), cell(x, y, z - 1), cell(x, y, z), cell(x, y - 1, z), inside: here)
                }
                if (values[base + nx] < 0) != here {
                    quad(cell(x - 1, y, z - 1), cell(x - 1, y, z), cell(x, y, z), cell(x, y, z - 1), inside: here)
                }
                if (values[base + nx * ny] < 0) != here {
                    quad(cell(x - 1, y - 1, z), cell(x, y - 1, z), cell(x, y, z), cell(x - 1, y, z), inside: here)
                }
            }
            return MeshBuffers(positions: positions, normals: normals, uvs: nil, indices: indices)
        }
    }

    /// The lumpy ball: an icosahedron's welded vertices pushed about by a product of sines.
    static func lumpyBall(recipe: PartRecipe) -> MeshBuffers {
        let detail = roundedCount(recipe.number("detail", 5), 2, 8)
        var sphere = Polyhedra.icosahedron(radius: 1, detail: detail)
        sphere.normals = nil
        sphere.uvs = nil
        var mesh = sphere.mergingVertices()
        let seed = recipe.number("seed", 1)
        let lumps = clampJS(recipe.number("lumps", 0.12), 0, 0.22)
        let size: Vec3
        if let list = recipe.value("size")?.arrayValue {
            func axis(_ index: Int) -> Double { positiveNumber(index < list.count ? list[index] : nil, 1) }
            size = Vec3(axis(0), axis(1), axis(2))
        } else {
            let r = recipe.number("r", 1)
            let squash = recipe.number("squash", 1)
            size = Vec3(positiveNumber(.number(r), 1), positiveNumber(.number(r * squash), 1), positiveNumber(.number(r), 1))
        }
        for index in mesh.positions.indices {
            let v = toDouble(mesh.positions[index])
            let n = sin(v.x * 3.1 + seed) * sin(v.y * 2.7 + seed * 1.7) * sin(v.z * 3.3 + seed * 0.6)
            let k = 1 + lumps * n
            mesh.positions[index] = toFloat(Vec3(v.x * size.x * k, v.y * size.y * k, v.z * size.z * k))
        }
        mesh.computeVertexNormals()
        return mesh
    }
}
