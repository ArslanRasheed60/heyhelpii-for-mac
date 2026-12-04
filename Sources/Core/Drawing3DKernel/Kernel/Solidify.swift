import Foundation

/// A sheet given a wall: the surface, a copy pushed in along its welded normals and facing the other way, and a rim
/// round every open edge. A closed part gains an inner shell and no rim.
enum Solidify {
    /// The largest wall a recipe may ask for.
    static let maximumThickness = 10.0

    static func buffers(_ source: MeshBuffers, thickness: Double) -> MeshBuffers {
        var outer = source
        if outer.normals == nil { outer.computeVertexNormals() }
        let count = outer.positions.count
        let index = outer.indices ?? Array(0..<UInt32(count))
        let usable = index.count - index.count % 3

        // Welded points: a seam's or a hard edge's copies are one point, keyed at 1e-5.
        var ids = [Int](repeating: 0, count: count)
        var keyToID: [Vec3: Int] = [:]
        var weldedPositions: [Vec3] = []
        for vertex in 0..<count {
            let p = toDouble(outer.positions[vertex])
            let key = Vec3(jsRound(p.x * 1e5), jsRound(p.y * 1e5), jsRound(p.z * 1e5))
            if let existing = keyToID[key] {
                ids[vertex] = existing
            } else {
                let id = weldedPositions.count
                keyToID[key] = id
                weldedPositions.append(p)
                ids[vertex] = id
            }
        }

        var weldedNormals = [Vec3](repeating: .zero, count: weldedPositions.count)
        var cursor = 0
        while cursor < usable {
            let a = ids[Int(index[cursor])], b = ids[Int(index[cursor + 1])], c = ids[Int(index[cursor + 2])]
            let normal = vCross(weldedPositions[b] - weldedPositions[a], weldedPositions[c] - weldedPositions[a])
            weldedNormals[a] += normal
            weldedNormals[b] += normal
            weldedNormals[c] += normal
            cursor += 3
        }
        for id in weldedNormals.indices {
            let n = weldedNormals[id]
            let length = jsHypot(n.x, n.y, n.z)
            let divisor = (length == 0 || length.isNaN) ? 1 : length
            weldedNormals[id] = Vec3(n.x / divisor, n.y / divisor, n.z / divisor)
        }

        func inward(_ id: Int) -> Vec3 {
            let p = weldedPositions[id], n = weldedNormals[id]
            return Vec3(p.x - n.x * thickness, p.y - n.y * thickness, p.z - n.z * thickness)
        }

        var inner = outer
        for vertex in 0..<count { inner.positions[vertex] = toFloat(inward(ids[vertex])) }
        inner.normals = outer.normals?.map { -$0 }
        inner.rewind()

        // The rim: every welded edge only one triangle uses, in the direction of that first use, in first-use order.
        var edgeSlots: [Int: Int] = [:]
        var edges: [(a: Int, b: Int, uses: Int)] = []
        let weldedCount = weldedPositions.count
        cursor = 0
        while cursor < usable {
            for corner in 0..<3 {
                let a = ids[Int(index[cursor + corner])]
                let b = ids[Int(index[cursor + (corner + 1) % 3])]
                if a == b { continue }
                let key = a < b ? a * weldedCount + b : b * weldedCount + a
                if let slot = edgeSlots[key] {
                    edges[slot].uses += 1
                } else {
                    edgeSlots[key] = edges.count
                    edges.append((a, b, 1))
                }
            }
            cursor += 3
        }
        var rim: [Vec3] = []
        for edge in edges where edge.uses == 1 {
            let a = weldedPositions[edge.a], b = weldedPositions[edge.b]
            let insideA = inward(edge.a), insideB = inward(edge.b)
            rim.append(contentsOf: [a, insideA, insideB, a, insideB, b])
        }

        var pieces = [outer, inner]
        if !rim.isEmpty {
            var wall = MeshBuffers()
            wall.positions = rim.map(toFloat)
            wall.computeVertexNormals()
            pieces.append(wall)
        }
        return MeshBuffers.merged(pieces)
    }
}
