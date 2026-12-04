import Foundation

enum SurfacePrimitives {

    // MARK: Box

    /// Six planes in the order +x, -x, +y, -y, +z, -z. `signedDepth` picks the side a plane faces.
    static func box(width: Double, height: Double, depth: Double,
                    widthSegments: Int = 1, heightSegments: Int = 1, depthSegments: Int = 1) -> MeshBuffers {
        var positions: [Vec3f] = []
        var normals: [Vec3f] = []
        var uvs: [Vec2f] = []
        var indices: [UInt32] = []

        func plane(_ u: Int, _ v: Int, _ w: Int, _ uDirection: Double, _ vDirection: Double,
                   _ planeWidth: Double, _ planeHeight: Double, _ signedDepth: Double, _ gridX: Int, _ gridY: Int) {
            let base = UInt32(positions.count)
            let segmentWidth = planeWidth / Double(gridX)
            let segmentHeight = planeHeight / Double(gridY)
            for iy in 0...gridY {
                let y = Double(iy) * segmentHeight - planeHeight / 2
                for ix in 0...gridX {
                    let x = Double(ix) * segmentWidth - planeWidth / 2
                    var vertex = Vec3.zero
                    vertex[u] = x * uDirection
                    vertex[v] = y * vDirection
                    vertex[w] = signedDepth / 2
                    positions.append(toFloat(vertex))
                    var normal = Vec3.zero
                    normal[w] = signedDepth > 0 ? 1 : -1
                    normals.append(toFloat(normal))
                    uvs.append(Vec2f(Float(Double(ix) / Double(gridX)), Float(1 - Double(iy) / Double(gridY))))
                }
            }
            let rowLength = UInt32(gridX + 1)
            for iy in 0..<UInt32(gridY) {
                for ix in 0..<UInt32(gridX) {
                    let a = base + ix + rowLength * iy
                    let b = base + ix + rowLength * (iy + 1)
                    let c = base + (ix + 1) + rowLength * (iy + 1)
                    let d = base + (ix + 1) + rowLength * iy
                    indices.append(contentsOf: [a, b, d, b, c, d])
                }
            }
        }

        plane(2, 1, 0, -1, -1, depth, height, width, depthSegments, heightSegments)
        plane(2, 1, 0, 1, -1, depth, height, -width, depthSegments, heightSegments)
        plane(0, 2, 1, 1, 1, width, depth, height, widthSegments, depthSegments)
        plane(0, 2, 1, 1, -1, width, depth, -height, widthSegments, depthSegments)
        plane(0, 1, 2, 1, -1, width, height, depth, widthSegments, heightSegments)
        plane(0, 1, 2, -1, -1, width, height, -depth, widthSegments, heightSegments)
        return MeshBuffers(positions: positions, normals: normals, uvs: uvs, indices: indices)
    }

    /// A unit box of 2·segments+1 subdivisions a side, non-indexed, each vertex pushed out to its rounded corner.
    static func roundedBox(width: Double, height: Double, depth: Double, segments: Int, radius requested: Double) -> MeshBuffers {
        let subdivisions = segments * 2 + 1
        let radius = min(width / 2, height / 2, depth / 2, requested)
        var mesh = box(width: 1, height: 1, depth: 1, widthSegments: subdivisions, heightSegments: subdivisions,
                       depthSegments: subdivisions).withoutIndices()
        let half = Vec3(width / 2 - radius, height / 2 - radius, depth / 2 - radius)
        let halfSegment = 0.5 / Double(subdivisions)
        let verticesPerFace = mesh.positions.count / 6
        var normals = mesh.normals ?? []
        var uvs = mesh.uvs ?? []
        for index in mesh.positions.indices {
            let p = toDouble(mesh.positions[index])
            let sign = Vec3(jsSign(p.x), jsSign(p.y), jsSign(p.z))
            let n = vNormalized(Vec3(p.x - sign.x * halfSegment, p.y - sign.y * halfSegment, p.z - sign.z * halfSegment))
            mesh.positions[index] = toFloat(Vec3(half.x * sign.x + n.x * radius,
                                                 half.y * sign.y + n.y * radius,
                                                 half.z * sign.z + n.z * radius))
            normals[index] = toFloat(n)

            func coordinate(_ face: Vec3, _ uvAxis: Int, _ projectionAxis: Int, _ side: Double) -> Double {
                roundedUV(face: face, normal: n, uvAxis: uvAxis, projectionAxis: projectionAxis, radius: radius, side: side)
            }
            let u: Double, v: Double
            switch index / verticesPerFace {
            case 0:
                let face = Vec3(1, 0, 0)
                u = coordinate(face, 2, 1, depth)
                v = 1 - coordinate(face, 1, 2, height)
            case 1:
                let face = Vec3(-1, 0, 0)
                u = 1 - coordinate(face, 2, 1, depth)
                v = 1 - coordinate(face, 1, 2, height)
            case 2:
                let face = Vec3(0, 1, 0)
                u = 1 - coordinate(face, 0, 2, width)
                v = coordinate(face, 2, 0, depth)
            case 3:
                let face = Vec3(0, -1, 0)
                u = 1 - coordinate(face, 0, 2, width)
                v = 1 - coordinate(face, 2, 0, depth)
            case 4:
                let face = Vec3(0, 0, 1)
                u = 1 - coordinate(face, 0, 1, width)
                v = 1 - coordinate(face, 1, 0, height)
            default:
                let face = Vec3(0, 0, -1)
                u = coordinate(face, 0, 1, width)
                v = 1 - coordinate(face, 1, 0, height)
            }
            uvs[index] = Vec2f(Float(u), Float(v))
        }
        mesh.normals = normals
        mesh.uvs = uvs
        return mesh
    }

    private static func roundedUV(face: Vec3, normal: Vec3, uvAxis: Int, projectionAxis: Int, radius: Double, side: Double) -> Double {
        let arcLength = 2 * Double.pi * radius / 4
        let centerLength = jsMax(side - 2 * radius, 0)
        var projected = normal
        projected[projectionAxis] = 0
        projected = vNormalized(projected)
        let arcRatio = 0.5 * arcLength / (arcLength + centerLength)
        let denominator = (vLengthSquared(projected) * vLengthSquared(face)).squareRoot()
        let angle = denominator == 0 ? Double.pi / 2 : acos(clampJS(vDot(projected, face) / denominator, -1, 1))
        let angleRatio = 1 - angle / (Double.pi / 4)
        if jsSign(projected[uvAxis]) == 1 { return angleRatio * arcRatio }
        return centerLength / (arcLength + centerLength) + arcRatio + arcRatio * (1 - angleRatio)
    }

    // MARK: Cylinder

    /// Rows from y = +h/2 (top radius) to -h/2 (bottom radius), then caps when closed and the radius is above zero.
    /// A partial arc has no wall across its opening. A top radius of 0 makes the cone.
    static func cylinder(radiusTop: Double, radiusBottom: Double, height: Double, radialSegments: Int, heightSegments: Int = 1,
                         openEnded: Bool = false, thetaStart: Double = 0, thetaLength: Double = Double.pi * 2) -> MeshBuffers {
        var positions: [Vec3f] = []
        var normals: [Vec3f] = []
        var uvs: [Vec2f] = []
        var indices: [UInt32] = []
        let halfHeight = height / 2
        let slope = (radiusBottom - radiusTop) / height
        var rows: [[UInt32]] = []
        var next: UInt32 = 0

        for y in 0...heightSegments {
            let v = Double(y) / Double(heightSegments)
            let radius = v * (radiusBottom - radiusTop) + radiusTop
            var row: [UInt32] = []
            for x in 0...radialSegments {
                let u = Double(x) / Double(radialSegments)
                let theta = u * thetaLength + thetaStart
                let sine = sin(theta), cosine = cos(theta)
                positions.append(toFloat(Vec3(radius * sine, -v * height + halfHeight, radius * cosine)))
                normals.append(toFloat(vNormalized(Vec3(sine, slope, cosine))))
                uvs.append(Vec2f(Float(u), Float(1 - v)))
                row.append(next)
                next += 1
            }
            rows.append(row)
        }
        for x in 0..<radialSegments {
            for y in 0..<heightSegments {
                let a = rows[y][x], b = rows[y + 1][x], c = rows[y + 1][x + 1], d = rows[y][x + 1]
                if radiusTop > 0 || y != 0 { indices.append(contentsOf: [a, b, d]) }
                if radiusBottom > 0 || y != heightSegments - 1 { indices.append(contentsOf: [b, c, d]) }
            }
        }

        func cap(top: Bool) {
            let radius = top ? radiusTop : radiusBottom
            let sign: Double = top ? 1 : -1
            let centerStart = next
            for _ in 0..<radialSegments {
                positions.append(toFloat(Vec3(0, halfHeight * sign, 0)))
                normals.append(Vec3f(0, Float(sign), 0))
                uvs.append(Vec2f(0.5, 0.5))
                next += 1
            }
            let rimStart = next
            for x in 0...radialSegments {
                let theta = Double(x) / Double(radialSegments) * thetaLength + thetaStart
                let cosine = cos(theta), sine = sin(theta)
                positions.append(toFloat(Vec3(radius * sine, halfHeight * sign, radius * cosine)))
                normals.append(Vec3f(0, Float(sign), 0))
                uvs.append(Vec2f(Float(cosine * 0.5 + 0.5), Float(sine * 0.5 * sign + 0.5)))
                next += 1
            }
            for x in 0..<UInt32(radialSegments) {
                let center = centerStart + x
                let rim = rimStart + x
                if top {
                    indices.append(contentsOf: [rim, rim + 1, center])
                } else {
                    indices.append(contentsOf: [rim + 1, rim, center])
                }
            }
        }
        if !openEnded {
            if radiusTop > 0 { cap(top: true) }
            if radiusBottom > 0 { cap(top: false) }
        }
        return MeshBuffers(positions: positions, normals: normals, uvs: uvs, indices: indices)
    }

    // MARK: Sphere

    /// (-ρ cos φ, r cos θ, ρ sin φ). Pole rows shift their uv half a segment and skip their degenerate triangles.
    static func sphere(radius: Double, widthSegments: Int, heightSegments: Int,
                       thetaStart: Double = 0, thetaLength: Double = Double.pi) -> MeshBuffers {
        var positions: [Vec3f] = []
        var normals: [Vec3f] = []
        var uvs: [Vec2f] = []
        var indices: [UInt32] = []
        let thetaEnd = min(thetaStart + thetaLength, Double.pi)
        let rowLength = UInt32(widthSegments + 1)

        for iy in 0...heightSegments {
            let v = Double(iy) / Double(heightSegments)
            let theta = thetaStart + v * thetaLength
            let y = radius * cos(theta)
            let ring = (radius * radius - y * y).squareRoot()
            var uOffset = 0.0
            if iy == 0 && thetaStart == 0 {
                uOffset = 0.5 / Double(widthSegments)
            } else if iy == heightSegments && thetaEnd == Double.pi {
                uOffset = -0.5 / Double(widthSegments)
            }
            for ix in 0...widthSegments {
                let u = Double(ix) / Double(widthSegments)
                let phi = u * (Double.pi * 2)
                let vertex = Vec3(-ring * cos(phi), y, ring * sin(phi))
                positions.append(toFloat(vertex))
                normals.append(toFloat(vNormalized(vertex)))
                uvs.append(Vec2f(Float(u + uOffset), Float(1 - v)))
            }
        }
        for iy in 0..<heightSegments {
            for ix in 0..<UInt32(widthSegments) {
                let row = UInt32(iy) * rowLength
                let a = row + ix + 1
                let b = row + ix
                let c = row + rowLength + ix
                let d = row + rowLength + ix + 1
                if iy != 0 || thetaStart > 0 { indices.append(contentsOf: [a, b, d]) }
                if iy != heightSegments - 1 || thetaEnd < Double.pi { indices.append(contentsOf: [b, c, d]) }
            }
        }
        return MeshBuffers(positions: positions, normals: normals, uvs: uvs, indices: indices)
    }

    // MARK: Torus

    /// Lying in the xy plane, hole along z. Normal: vertex minus ring center.
    static func torus(radius: Double, tube: Double, radialSegments: Int, tubularSegments: Int, arc: Double) -> MeshBuffers {
        var positions: [Vec3f] = []
        var normals: [Vec3f] = []
        var uvs: [Vec2f] = []
        var indices: [UInt32] = []
        for j in 0...radialSegments {
            let v = Double(j) / Double(radialSegments) * (Double.pi * 2)
            for i in 0...tubularSegments {
                let u = Double(i) / Double(tubularSegments) * arc
                let vertex = Vec3((radius + tube * cos(v)) * cos(u), (radius + tube * cos(v)) * sin(u), tube * sin(v))
                positions.append(toFloat(vertex))
                let center = Vec3(radius * cos(u), radius * sin(u), 0)
                normals.append(toFloat(vNormalized(vertex - center)))
                uvs.append(Vec2f(Float(Double(i) / Double(tubularSegments)), Float(Double(j) / Double(radialSegments))))
            }
        }
        let rowLength = UInt32(tubularSegments + 1)
        for j in 1...UInt32(radialSegments) {
            for i in 1...UInt32(tubularSegments) {
                let a = rowLength * j + i - 1
                let b = rowLength * (j - 1) + i - 1
                let c = rowLength * (j - 1) + i
                let d = rowLength * j + i
                indices.append(contentsOf: [a, b, d, b, c, d])
            }
        }
        return MeshBuffers(positions: positions, normals: normals, uvs: uvs, indices: indices)
    }

    // MARK: Capsule

    /// Rows: bottom cap, straight section, top cap. `height` is the straight section only.
    static func capsule(radius: Double, height: Double, capSegments: Int, radialSegments: Int, heightSegments: Int = 1) -> MeshBuffers {
        var positions: [Vec3f] = []
        var normals: [Vec3f] = []
        var uvs: [Vec2f] = []
        var indices: [UInt32] = []
        let halfHeight = height / 2
        let capArc = Double.pi / 2 * radius
        let totalArc = 2 * capArc + height
        let rows = capSegments * 2 + heightSegments
        let rowLength = UInt32(radialSegments + 1)

        for iy in 0...rows {
            var arc = 0.0, profileY = 0.0, profileRadius = 0.0, normalY = 0.0
            if iy <= capSegments {
                let progress = Double(iy) / Double(capSegments)
                let angle = progress * Double.pi / 2
                profileY = -halfHeight - radius * cos(angle)
                profileRadius = radius * sin(angle)
                normalY = -radius * cos(angle)
                arc = progress * capArc
            } else if iy <= capSegments + heightSegments {
                let progress = Double(iy - capSegments) / Double(heightSegments)
                profileY = -halfHeight + progress * height
                profileRadius = radius
                normalY = 0
                arc = capArc + progress * height
            } else {
                let progress = Double(iy - capSegments - heightSegments) / Double(capSegments)
                let angle = progress * Double.pi / 2
                profileY = halfHeight + radius * sin(angle)
                profileRadius = radius * cos(angle)
                normalY = radius * sin(angle)
                arc = capArc + height + progress * capArc
            }
            let v = jsMax(0, jsMin(1, arc / totalArc))
            var uOffset = 0.0
            if iy == 0 {
                uOffset = 0.5 / Double(radialSegments)
            } else if iy == rows {
                uOffset = -0.5 / Double(radialSegments)
            }
            for ix in 0...radialSegments {
                let u = Double(ix) / Double(radialSegments)
                let theta = u * Double.pi * 2
                let sine = sin(theta), cosine = cos(theta)
                positions.append(toFloat(Vec3(-profileRadius * cosine, profileY, profileRadius * sine)))
                normals.append(toFloat(vNormalized(Vec3(-profileRadius * cosine, normalY, profileRadius * sine))))
                uvs.append(Vec2f(Float(u + uOffset), Float(v)))
            }
            if iy > 0 {
                let previous = UInt32(iy - 1) * rowLength
                let current = UInt32(iy) * rowLength
                for ix in 0..<UInt32(radialSegments) {
                    let i1 = previous + ix, i2 = previous + ix + 1, i3 = current + ix, i4 = current + ix + 1
                    indices.append(contentsOf: [i1, i2, i3, i2, i4, i3])
                }
            }
        }
        return MeshBuffers(positions: positions, normals: normals, uvs: uvs, indices: indices)
    }

    // MARK: Lathe

    /// A profile spun about y. Interior profile normals average the two adjacent segment normals before normalizing, so
    /// a lathe smooths its corners. The last profile vertex keeps the previous segment's unnormalized normal, and the
    /// shaders renormalize it later.
    static func lathe(points: [Vec2], segments: Int, phiStart: Double = 0, phiLength requested: Double = Double.pi * 2) -> MeshBuffers {
        let phiLength = clampJS(requested, 0, Double.pi * 2)
        let count = points.count
        var profileNormals: [Vec2] = []
        profileNormals.reserveCapacity(count)
        var previous = Vec2.zero
        for j in 0..<count {
            if j == count - 1 {
                profileNormals.append(previous)
                continue
            }
            let dx = points[j + 1].x - points[j].x
            let dy = points[j + 1].y - points[j].y
            let segment = Vec2(dy, -dx)
            if j == 0 {
                let unit = vNormalized(Vec3(segment.x, segment.y, 0))
                profileNormals.append(Vec2(unit.x, unit.y))
            } else {
                let unit = vNormalized(Vec3(segment.x + previous.x, segment.y + previous.y, 0))
                profileNormals.append(Vec2(unit.x, unit.y))
            }
            previous = segment
        }

        var positions: [Vec3f] = []
        var normals: [Vec3f] = []
        var uvs: [Vec2f] = []
        let inverseSegments = 1 / Double(segments)
        for i in 0...segments {
            let phi = phiStart + Double(i) * inverseSegments * phiLength
            let sine = sin(phi), cosine = cos(phi)
            for j in 0..<count {
                positions.append(toFloat(Vec3(points[j].x * sine, points[j].y, points[j].x * cosine)))
                uvs.append(Vec2f(Float(Double(i) / Double(segments)), Float(Double(j) / Double(count - 1))))
                let n = profileNormals[j]
                normals.append(toFloat(Vec3(n.x * sine, n.y, n.x * cosine)))
            }
        }
        var indices: [UInt32] = []
        indices.reserveCapacity(segments * (count - 1) * 6)
        for i in 0..<segments {
            for j in 0..<(count - 1) {
                let a = UInt32(j + i * count)
                let b = a + UInt32(count)
                let c = b + 1
                let d = a + 1
                indices.append(contentsOf: [a, b, d, c, d, b])
            }
        }
        return MeshBuffers(positions: positions, normals: normals, uvs: uvs, indices: indices)
    }

    // MARK: Tube

    /// Rings along a curve at equal arc fractions, including ring `segments` (a closed tube repeats ring 0 there).
    /// No end caps.
    static func tube<Base: ParametricCurve & Sendable>(along curve: ArcLengthCurve<Base>, segments: Int, radius: Double,
                                            radialSegments: Int, closed: Bool) -> MeshBuffers {
        let frames = curve.frames(segments: segments, closed: closed)
        var positions: [Vec3f] = []
        var normals: [Vec3f] = []
        var uvs: [Vec2f] = []
        let total = (segments + 1) * (radialSegments + 1)
        positions.reserveCapacity(total)
        normals.reserveCapacity(total)
        uvs.reserveCapacity(total)

        func ring(_ i: Int) {
            let center = curve.point(atFraction: Double(i) / Double(segments))
            let n = frames.normals[i], b = frames.binormals[i]
            for j in 0...radialSegments {
                let v = Double(j) / Double(radialSegments) * Double.pi * 2
                let sine = sin(v), cosine = -cos(v)
                let normal = vNormalized(Vec3(cosine * n.x + sine * b.x, cosine * n.y + sine * b.y, cosine * n.z + sine * b.z))
                normals.append(toFloat(normal))
                positions.append(toFloat(Vec3(center.x + radius * normal.x, center.y + radius * normal.y, center.z + radius * normal.z)))
            }
        }
        for i in 0..<segments { ring(i) }
        ring(closed ? 0 : segments)

        for i in 0...segments {
            for j in 0...radialSegments {
                uvs.append(Vec2f(Float(Double(i) / Double(segments)), Float(Double(j) / Double(radialSegments))))
            }
        }
        var indices: [UInt32] = []
        indices.reserveCapacity(segments * radialSegments * 6)
        let rowLength = UInt32(radialSegments + 1)
        for j in 1...UInt32(segments) {
            for i in 1...UInt32(radialSegments) {
                let a = rowLength * (j - 1) + (i - 1)
                let b = rowLength * j + (i - 1)
                let c = rowLength * j + i
                let d = rowLength * (j - 1) + i
                indices.append(contentsOf: [a, b, d, b, c, d])
            }
        }
        return MeshBuffers(positions: positions, normals: normals, uvs: uvs, indices: indices)
    }

    // MARK: Plane

    /// The unit plane a surface falls back to on bad data.
    static func unitPlane() -> MeshBuffers {
        MeshBuffers(
            positions: [Vec3f(-0.5, 0.5, 0), Vec3f(0.5, 0.5, 0), Vec3f(-0.5, -0.5, 0), Vec3f(0.5, -0.5, 0)],
            normals: [Vec3f](repeating: Vec3f(0, 0, 1), count: 4),
            uvs: [Vec2f(0, 1), Vec2f(1, 1), Vec2f(0, 0), Vec2f(1, 0)],
            indices: [0, 2, 1, 2, 3, 1])
    }
}
