import Foundation
@testable import Drawing3DKernel

/// Builds a part from a dictionary, through its canonical JSON, the way a mark reaches the kernel.
func build(_ kind: String, _ recipe: [String: RecipeValue] = [:]) throws -> PartMesh {
    try PartKernel.build(kind: kind, recipeJSON: RecipeValue.object(recipe).canonicalJSON)
}

func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-5) -> Bool { abs(a - b) <= tolerance }
func near(_ a: Float, _ b: Double, _ tolerance: Double = 1e-5) -> Bool { abs(Double(a) - b) <= tolerance }

func near(_ a: SIMD3<Float>, _ b: SIMD3<Double>, _ tolerance: Double = 1e-5) -> Bool {
    near(a.x, b.x, tolerance) && near(a.y, b.y, tolerance) && near(a.z, b.z, tolerance)
}

func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ tolerance: Double = 1e-9) -> Bool {
    near(a.x, b.x, tolerance) && near(a.y, b.y, tolerance) && near(a.z, b.z, tolerance)
}

func double3(_ v: SIMD3<Float>) -> SIMD3<Double> { SIMD3<Double>(v) }

func lengthOf(_ v: SIMD3<Float>) -> Double {
    let d = double3(v)
    return (d.x * d.x + d.y * d.y + d.z * d.z).squareRoot()
}

func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }

func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

struct MeshTriangle {
    var a: SIMD3<Double>
    var b: SIMD3<Double>
    var c: SIMD3<Double>
    var normalSum: SIMD3<Double>

    var areaVector: SIMD3<Double> { cross(b - a, c - a) * 0.5 }
    var area: Double {
        let v = areaVector
        return dot(v, v).squareRoot()
    }
    var centroid: SIMD3<Double> { (a + b + c) / 3 }
}

extension PartMesh {
    var triangles: [MeshTriangle] {
        var out: [MeshTriangle] = []
        out.reserveCapacity(triangleCount)
        var cursor = 0
        while cursor + 2 < indices.count {
            let ia = Int(indices[cursor]), ib = Int(indices[cursor + 1]), ic = Int(indices[cursor + 2])
            let sum = double3(normals[ia]) + double3(normals[ib]) + double3(normals[ic])
            out.append(MeshTriangle(a: double3(positions[ia]), b: double3(positions[ib]), c: double3(positions[ic]), normalSum: sum))
            cursor += 3
        }
        return out
    }

    /// The volume a closed mesh encloses. Positive when its triangles wind counter-clockwise seen from outside.
    var signedVolume: Double {
        triangles.reduce(0) { $0 + dot($1.a, cross($1.b, $1.c)) / 6 }
    }

    var lowerBound: SIMD3<Double> {
        positions.reduce(SIMD3<Double>(repeating: .infinity)) { pointwiseMin($0, double3($1)) }
    }

    var upperBound: SIMD3<Double> {
        positions.reduce(SIMD3<Double>(repeating: -.infinity)) { pointwiseMax($0, double3($1)) }
    }

    /// How many non-degenerate triangles face against their own vertex normals.
    var trianglesFacingAgainstNormals: Int {
        triangles.filter { $0.area > 1e-9 && dot($0.areaVector, $0.normalSum) < 0 }.count
    }

    /// Edges of index triples that do not occur exactly twice, after welding positions at 1e-5.
    var openOrOverusedWeldedEdges: Int {
        var ids: [SIMD3<Int>: Int] = [:]
        func id(_ index: UInt32) -> Int {
            let p = double3(positions[Int(index)]) * 1e5
            let key = SIMD3<Int>(Int(p.x.rounded()), Int(p.y.rounded()), Int(p.z.rounded()))
            if let existing = ids[key] { return existing }
            let next = ids.count
            ids[key] = next
            return next
        }
        var uses: [SIMD2<Int>: Int] = [:]
        var cursor = 0
        while cursor + 2 < indices.count {
            let corners = [id(indices[cursor]), id(indices[cursor + 1]), id(indices[cursor + 2])]
            for k in 0..<3 {
                let u = corners[k], v = corners[(k + 1) % 3]
                if u != v { uses[SIMD2(min(u, v), max(u, v)), default: 0] += 1 }
            }
            cursor += 3
        }
        return uses.values.filter { $0 != 2 }.count
    }
}

func pointwiseMin(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> { SIMD3(min(a.x, b.x), min(a.y, b.y), min(a.z, b.z)) }
func pointwiseMax(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> { SIMD3(max(a.x, b.x), max(a.y, b.y), max(a.z, b.z)) }

/// A small deterministic generator for randomized invariants.
struct SplitMix64 {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func range(_ low: Double, _ high: Double) -> Double { low + (high - low) * unit() }
}

/// The lid area of a mesh: triangles whose normal is +z.
func topLidArea(_ mesh: PartMesh, normalZ: Double = 1) -> Double {
    mesh.triangles.filter { near($0.normalSum.z / 3, normalZ, 1e-5) && near($0.a.z, $0.b.z, 1e-6) && near($0.b.z, $0.c.z, 1e-6) }
        .reduce(0) { $0 + $1.area }
}

/// Marks of one kind pulled from a log.
extension FigureMarkLog {
    var motionOps: [MotionOp] {
        marks.compactMap { if case .motion(let mark) = $0 { return mark.op } else { return nil } }
    }

    var cameraOps: [CameraOp] {
        marks.compactMap { if case .camera(let mark) = $0 { return mark.op } else { return nil } }
    }

    var stageMarks: [StageMark] {
        marks.compactMap { if case .stage(let mark) = $0 { return mark } else { return nil } }
    }

    var labelMarks: [LabelMark] {
        marks.compactMap { if case .label(let mark) = $0 { return mark } else { return nil } }
    }
}

/// A fresh run with one figure standing at a calm spot of a 1280×800 canvas.
func figureRun() throws -> (run: FigureRun, sink: FigureMarkLog, figure: FigureID) {
    var run = FigureRun(canvasWidth: 1280, canvasHeight: 800)
    var sink = FigureMarkLog()
    let standing = try run.figure(x: 100, y: 100, width: 400, height: 300, sink: &sink)
    return (run, sink, standing!.id)
}
