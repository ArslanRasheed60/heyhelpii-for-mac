import Foundation

/// The faceted solids `poly` and the lumpy `blob` start from. Non-indexed: each face is subdivided into (detail+1)²
/// triangles and pushed to the radius. Detail 0 is flat shaded, any higher detail smooth.
enum Polyhedra {
    private static let golden = (1 + 5.0.squareRoot()) / 2

    static func tetrahedron(radius: Double, detail: Int) -> MeshBuffers {
        build(vertices: [1, 1, 1, -1, -1, 1, -1, 1, -1, 1, -1, -1],
              faces: [2, 1, 0, 0, 3, 2, 1, 3, 0, 2, 3, 1], radius: radius, detail: detail)
    }

    static func octahedron(radius: Double, detail: Int) -> MeshBuffers {
        build(vertices: [1, 0, 0, -1, 0, 0, 0, 1, 0, 0, -1, 0, 0, 0, 1, 0, 0, -1],
              faces: [0, 2, 4, 0, 4, 3, 0, 3, 5, 0, 5, 2, 1, 2, 5, 1, 5, 3, 1, 3, 4, 1, 4, 2],
              radius: radius, detail: detail)
    }

    static func dodecahedron(radius: Double, detail: Int) -> MeshBuffers {
        let t = golden, r = 1 / t
        let vertices: [Double] = [
            -1, -1, -1, -1, -1, 1, -1, 1, -1, -1, 1, 1, 1, -1, -1, 1, -1, 1, 1, 1, -1, 1, 1, 1,
            0, -r, -t, 0, -r, t, 0, r, -t, 0, r, t,
            -r, -t, 0, -r, t, 0, r, -t, 0, r, t, 0,
            -t, 0, -r, t, 0, -r, -t, 0, r, t, 0, r,
        ]
        let faces = [
            3, 11, 7, 3, 7, 15, 3, 15, 13, 7, 19, 17, 7, 17, 6, 7, 6, 15, 17, 4, 8, 17, 8, 10, 17, 10, 6, 8, 0, 16, 8, 16, 2, 8, 2, 10,
            0, 12, 1, 0, 1, 18, 0, 18, 16, 6, 10, 2, 6, 2, 13, 6, 13, 15, 2, 16, 18, 2, 18, 3, 2, 3, 13, 18, 1, 9, 18, 9, 11, 18, 11, 3,
            4, 14, 12, 4, 12, 0, 4, 0, 8, 11, 9, 5, 11, 5, 19, 11, 19, 7, 19, 5, 14, 19, 14, 4, 19, 4, 17, 1, 12, 14, 1, 14, 5, 1, 5, 9,
        ]
        return build(vertices: vertices, faces: faces, radius: radius, detail: detail)
    }

    static func icosahedron(radius: Double, detail: Int) -> MeshBuffers {
        let t = golden
        let vertices: [Double] = [
            -1, t, 0, 1, t, 0, -1, -t, 0, 1, -t, 0,
            0, -1, t, 0, 1, t, 0, -1, -t, 0, 1, -t,
            t, 0, -1, t, 0, 1, -t, 0, -1, -t, 0, 1,
        ]
        let faces = [
            0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11, 1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
            3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9, 4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1,
        ]
        return build(vertices: vertices, faces: faces, radius: radius, detail: detail)
    }

    private static func lerp(_ a: Vec3, _ b: Vec3, _ alpha: Double) -> Vec3 {
        Vec3(a.x + (b.x - a.x) * alpha, a.y + (b.y - a.y) * alpha, a.z + (b.z - a.z) * alpha)
    }

    private static func build(vertices table: [Double], faces: [Int], radius: Double, detail: Int) -> MeshBuffers {
        var vertices: [Vec3] = []
        vertices.reserveCapacity(faces.count * (detail + 1) * (detail + 1))

        func corner(_ index: Int) -> Vec3 {
            Vec3(table[index * 3], table[index * 3 + 1], table[index * 3 + 2])
        }
        var faceCursor = 0
        while faceCursor + 2 < faces.count {
            let a = corner(faces[faceCursor]), b = corner(faces[faceCursor + 1]), c = corner(faces[faceCursor + 2])
            faceCursor += 3
            let columns = detail + 1
            var grid: [[Vec3]] = []
            for i in 0...columns {
                let alongA = lerp(a, c, Double(i) / Double(columns))
                let alongB = lerp(b, c, Double(i) / Double(columns))
                let rows = columns - i
                var row: [Vec3] = []
                for j in 0...rows {
                    row.append(j == 0 && i == columns ? alongA : lerp(alongA, alongB, Double(j) / Double(rows)))
                }
                grid.append(row)
            }
            for i in 0..<columns {
                for j in 0..<(2 * (columns - i) - 1) {
                    let k = j / 2
                    if j % 2 == 0 {
                        vertices.append(grid[i][k + 1])
                        vertices.append(grid[i + 1][k])
                        vertices.append(grid[i][k])
                    } else {
                        vertices.append(grid[i][k + 1])
                        vertices.append(grid[i + 1][k + 1])
                        vertices.append(grid[i + 1][k])
                    }
                }
            }
        }

        for index in vertices.indices {
            let unit = vNormalized(vertices[index])
            vertices[index] = Vec3(unit.x * radius, unit.y * radius, unit.z * radius)
        }

        let uvs = sphericalUVs(vertices)
        var mesh = MeshBuffers()
        mesh.positions = vertices.map(toFloat)
        mesh.normals = mesh.positions
        mesh.uvs = uvs.map { Vec2f(Float($0.x), Float($0.y)) }
        if detail == 0 {
            mesh.computeVertexNormals()
        } else {
            mesh.normalizeNormals()
        }
        return mesh
    }

    private static func azimuth(_ v: Vec3) -> Double { atan2(v.z, -v.x) }
    private static func inclination(_ v: Vec3) -> Double { atan2(-v.y, (v.x * v.x + v.z * v.z).squareRoot()) }

    /// Azimuth and inclination mapped to uv, with the pole and seam corrections per triangle.
    private static func sphericalUVs(_ vertices: [Vec3]) -> [Vec2] {
        var uvs = vertices.map { vertex in
            Vec2(azimuth(vertex) / 2 / Double.pi + 0.5, 1 - (inclination(vertex) / Double.pi + 0.5))
        }
        var cursor = 0
        while cursor + 2 < vertices.count {
            let a = vertices[cursor], b = vertices[cursor + 1], c = vertices[cursor + 2]
            let third = 1.0 / 3.0
            let centroid = Vec3((a.x + b.x + c.x) * third, (a.y + b.y + c.y) * third, (a.z + b.z + c.z) * third)
            let centroidAzimuth = azimuth(centroid)
            for (offset, vertex) in [a, b, c].enumerated() {
                if centroidAzimuth < 0 && uvs[cursor + offset].x == 1 { uvs[cursor + offset].x -= 1 }
                if vertex.x == 0 && vertex.z == 0 { uvs[cursor + offset].x = centroidAzimuth / 2 / Double.pi + 0.5 }
            }
            cursor += 3
        }
        cursor = 0
        while cursor + 2 < uvs.count {
            let x0 = uvs[cursor].x, x1 = uvs[cursor + 1].x, x2 = uvs[cursor + 2].x
            if max(x0, x1, x2) > 0.9 && min(x0, x1, x2) < 0.1 {
                if x0 < 0.2 { uvs[cursor].x += 1 }
                if x1 < 0.2 { uvs[cursor + 1].x += 1 }
                if x2 < 0.2 { uvs[cursor + 2].x += 1 }
            }
            cursor += 3
        }
        return uvs
    }
}
