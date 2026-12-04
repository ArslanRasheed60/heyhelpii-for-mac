import Foundation

/// Geometry while it is being built: float attributes, indexed or a plain triangle soup.
struct MeshBuffers {
    var positions: [Vec3f] = []
    var normals: [Vec3f]? = nil
    var uvs: [Vec2f]? = nil
    var indices: [UInt32]? = nil

    var vertexCount: Int { positions.count }

    // MARK: Transforms

    mutating func apply(_ transform: AffineTransform) {
        for index in positions.indices {
            positions[index] = toFloat(transform.applied(toPoint: toDouble(positions[index])))
        }
        guard var current = normals else { return }
        normals = nil
        let (row0, row1, row2) = transform.normalMatrixRows()
        for index in current.indices {
            let n = toDouble(current[index])
            let turned = Vec3(row0.x * n.x + row0.y * n.y + row0.z * n.z,
                              row1.x * n.x + row1.y * n.y + row1.z * n.z,
                              row2.x * n.x + row2.y * n.y + row2.z * n.z)
            current[index] = toFloat(vNormalized(turned))
        }
        normals = current
    }

    mutating func rotate(_ quaternion: KernelQuaternion) { apply(.rotation(quaternion)) }
    mutating func translate(_ x: Double, _ y: Double, _ z: Double) { apply(.translation(x, y, z)) }
    mutating func scale(_ x: Double, _ y: Double, _ z: Double) { apply(.scale(x, y, z)) }

    // MARK: Normals

    /// Area-weighted vertex normals when indexed, flat face normals when not. A degenerate triangle contributes zero,
    /// and a vertex with no area keeps a zero normal.
    mutating func computeVertexNormals() {
        var accumulated = [Vec3f](repeating: .zero, count: positions.count)
        if let indices {
            var cursor = 0
            while cursor + 2 < indices.count {
                let a = Int(indices[cursor]), b = Int(indices[cursor + 1]), c = Int(indices[cursor + 2])
                let face = faceNormal(toDouble(positions[a]), toDouble(positions[b]), toDouble(positions[c]))
                let na = toDouble(accumulated[a]) + face
                let nb = toDouble(accumulated[b]) + face
                let nc = toDouble(accumulated[c]) + face
                accumulated[a] = toFloat(na)
                accumulated[b] = toFloat(nb)
                accumulated[c] = toFloat(nc)
                cursor += 3
            }
        } else {
            var cursor = 0
            while cursor + 2 < positions.count {
                let face = toFloat(faceNormal(toDouble(positions[cursor]), toDouble(positions[cursor + 1]),
                                              toDouble(positions[cursor + 2])))
                accumulated[cursor] = face
                accumulated[cursor + 1] = face
                accumulated[cursor + 2] = face
                cursor += 3
            }
        }
        normals = accumulated
        normalizeNormals()
    }

    mutating func normalizeNormals() {
        guard var current = normals else { return }
        normals = nil
        for index in current.indices { current[index] = toFloat(vNormalized(toDouble(current[index]))) }
        normals = current
    }

    private func faceNormal(_ a: Vec3, _ b: Vec3, _ c: Vec3) -> Vec3 {
        vCross(c - b, a - b)
    }

    // MARK: Winding

    /// Turned inside out by a mirror or a negative scale, a part's triangles are wound back so they still face out.
    mutating func rewind() {
        if var current = indices {
            indices = nil
            var cursor = 0
            while cursor + 2 < current.count {
                current.swapAt(cursor + 1, cursor + 2)
                cursor += 3
            }
            indices = current
            return
        }
        swapTriangleCorners(&positions)
        if var current = normals {
            normals = nil
            swapTriangleCorners(&current)
            normals = current
        }
        if var current = uvs {
            uvs = nil
            swapTriangleCorners(&current)
            uvs = current
        }
    }

    private func swapTriangleCorners<Element>(_ items: inout [Element]) {
        var cursor = 0
        while cursor + 2 < items.count {
            items.swapAt(cursor + 1, cursor + 2)
            cursor += 3
        }
    }

    // MARK: Topology

    func withoutIndices() -> MeshBuffers {
        guard let indices else { return self }
        var out = MeshBuffers()
        out.positions = indices.map { positions[Int($0)] }
        if let normals { out.normals = indices.map { normals[Int($0)] } }
        if let uvs { out.uvs = indices.map { uvs[Int($0)] } }
        return out
    }

    /// Several pieces as one indexed mesh. A missing uv becomes zero and missing normals are computed.
    static func merged(_ pieces: [MeshBuffers]) -> MeshBuffers {
        var out = MeshBuffers()
        var normals: [Vec3f] = []
        var uvs: [Vec2f] = []
        var indices: [UInt32] = []
        for var piece in pieces {
            if piece.normals == nil { piece.computeVertexNormals() }
            let base = UInt32(out.positions.count)
            out.positions.append(contentsOf: piece.positions)
            normals.append(contentsOf: piece.normals ?? [])
            uvs.append(contentsOf: piece.uvs ?? [Vec2f](repeating: .zero, count: piece.positions.count))
            if let pieceIndices = piece.indices {
                indices.append(contentsOf: pieceIndices.map { $0 + base })
            } else {
                indices.append(contentsOf: (0..<UInt32(piece.positions.count)).map { $0 + base })
            }
        }
        out.normals = normals
        out.uvs = uvs
        out.indices = indices
        return out
    }

    /// Positions that hash alike at the tolerance become one vertex, first seen first.
    func mergingVertices(tolerance: Double = 1e-4) -> MeshBuffers {
        let safeTolerance = max(tolerance, Double.ulpOfOne)
        let multiplier = pow(10, log10(1 / safeTolerance))
        let additive = safeTolerance * 0.5 * multiplier
        var hashToIndex: [SIMD3<Double>: UInt32] = [:]
        var merged: [Vec3f] = []
        var newIndices: [UInt32] = []
        let sourceCount = indices?.count ?? positions.count
        newIndices.reserveCapacity(sourceCount)
        for cursor in 0..<sourceCount {
            let vertex = indices.map { Int($0[cursor]) } ?? cursor
            let p = toDouble(positions[vertex])
            let key = Vec3((p.x * multiplier + additive).rounded(.towardZero),
                           (p.y * multiplier + additive).rounded(.towardZero),
                           (p.z * multiplier + additive).rounded(.towardZero))
            if let existing = hashToIndex[key] {
                newIndices.append(existing)
            } else {
                let next = UInt32(merged.count)
                hashToIndex[key] = next
                merged.append(positions[vertex])
                newIndices.append(next)
            }
        }
        var out = MeshBuffers()
        out.positions = merged
        out.indices = newIndices
        return out
    }
}
