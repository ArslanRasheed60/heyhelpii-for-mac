import Foundation

/// A flat shape pushed into depth along +z. Non-indexed, with flat computed normals, so curved extrusions are faceted
/// at their tessellation.
enum Extrusion {
    struct Options {
        var depth: Double
        var bevelEnabled: Bool
        var bevelThickness: Double
        var bevelSize: Double
        var bevelSegments: Int
        var curveSegments: Int
    }

    static func buffers(shapes: [OutlineShape], options: Options) -> MeshBuffers {
        var triangleVertices: [Vec3] = []
        var uvs: [Vec2] = []
        for shape in shapes {
            add(shape, options, &triangleVertices, &uvs)
        }
        var mesh = MeshBuffers()
        mesh.positions = triangleVertices.map(toFloat)
        mesh.uvs = uvs.map { Vec2f(Float($0.x), Float($0.y)) }
        mesh.computeVertexNormals()
        return mesh
    }

    private static func add(_ shape: OutlineShape, _ options: Options, _ out: inout [Vec3], _ uvs: inout [Vec2]) {
        let steps = 1
        let depth = options.depth
        let bevelEnabled = options.bevelEnabled
        let bevelSegments = bevelEnabled ? options.bevelSegments : 0
        let bevelThickness = bevelEnabled ? options.bevelThickness : 0
        let bevelSize = bevelEnabled ? options.bevelSize : 0

        var contour = shape.outline.points(divisions: options.curveSegments)
        var holes = shape.holes.map { $0.points(divisions: options.curveSegments) }

        // A clockwise contour is the working winding. A contour already clockwise leaves its holes alone.
        if !(signedArea(contour) < 0) {
            contour.reverse()
            for index in holes.indices where signedArea(holes[index]) < 0 { holes[index].reverse() }
        }
        removeOverlaps(&contour)
        for index in holes.indices { removeOverlaps(&holes[index]) }

        let contourMoves = bevelMoves(contour)
        let holeMoves = holes.map(bevelMoves)
        let vertices = contour + holes.joined()
        let vertexMoves = contourMoves + holeMoves.joined()
        let layerSize = vertices.count

        let faces = Triangulation.triangulate(outer: contour, holes: holes)

        var layers: [Vec3] = []
        layers.reserveCapacity(layerSize * (steps + 1 + bevelSegments * 2))

        func addBevelLayer(_ segment: Int, z: (Double) -> Double) {
            let t = Double(segment) / Double(bevelSegments)
            let height = bevelThickness * cos(t * Double.pi / 2)
            let offset = bevelSize * sin(t * Double.pi / 2)
            for index in contour.indices {
                let p = contour[index], m = contourMoves[index]
                layers.append(Vec3(p.x + m.x * offset, p.y + m.y * offset, z(height)))
            }
            for hole in holes.indices {
                for index in holes[hole].indices {
                    let p = holes[hole][index], m = holeMoves[hole][index]
                    layers.append(Vec3(p.x + m.x * offset, p.y + m.y * offset, z(height)))
                }
            }
        }

        for segment in 0..<bevelSegments {
            addBevelLayer(segment) { -$0 }
        }
        for step in 0...steps {
            let z = step == 0 ? 0 : depth / Double(steps) * Double(step)
            for index in vertices.indices {
                let p = vertices[index]
                if bevelEnabled {
                    let m = vertexMoves[index]
                    layers.append(Vec3(p.x + m.x * bevelSize, p.y + m.y * bevelSize, z))
                } else {
                    layers.append(Vec3(p.x, p.y, z))
                }
            }
        }
        for segment in stride(from: bevelSegments - 1, through: 0, by: -1) {
            addBevelLayer(segment) { depth + $0 }
        }

        func addLidTriangle(_ a: Int, _ b: Int, _ c: Int) {
            let pa = layers[a], pb = layers[b], pc = layers[c]
            out.append(pa)
            out.append(pb)
            out.append(pc)
            uvs.append(Vec2(pa.x, pa.y))
            uvs.append(Vec2(pb.x, pb.y))
            uvs.append(Vec2(pc.x, pc.y))
        }

        let topLayer = steps + bevelSegments * 2
        for face in faces { addLidTriangle(face.c, face.b, face.a) }
        for face in faces {
            let offset = layerSize * topLayer
            addLidTriangle(face.a + offset, face.b + offset, face.c + offset)
        }

        func addWalls(_ count: Int, _ start: Int) {
            var i = count - 1
            while i >= 0 {
                let j = i
                let k = i - 1 < 0 ? count - 1 : i - 1
                for layer in 0..<(steps + bevelSegments * 2) {
                    let lower = layerSize * layer
                    let upper = layerSize * (layer + 1)
                    let pa = layers[start + j + lower], pb = layers[start + k + lower]
                    let pc = layers[start + k + upper], pd = layers[start + j + upper]
                    out.append(contentsOf: [pa, pb, pd, pb, pc, pd])
                    if abs(pa.y - pb.y) < abs(pa.x - pb.x) {
                        uvs.append(contentsOf: [Vec2(pa.x, 1 - pa.z), Vec2(pb.x, 1 - pb.z), Vec2(pd.x, 1 - pd.z),
                                                Vec2(pb.x, 1 - pb.z), Vec2(pc.x, 1 - pc.z), Vec2(pd.x, 1 - pd.z)])
                    } else {
                        uvs.append(contentsOf: [Vec2(pa.y, 1 - pa.z), Vec2(pb.y, 1 - pb.z), Vec2(pd.y, 1 - pd.z),
                                                Vec2(pb.y, 1 - pb.z), Vec2(pc.y, 1 - pc.z), Vec2(pd.y, 1 - pd.z)])
                    }
                }
                i -= 1
            }
        }
        addWalls(contour.count, 0)
        var start = contour.count
        for hole in holes {
            addWalls(hole.count, start)
            start += hole.count
        }
    }

    /// Near-duplicate points go, including the closing repeat of the first point: the squared threshold scales with
    /// the largest coordinate involved. The later point of a pair is the one removed, and for the wrap-around pair that
    /// is the first point in the list.
    private static func removeOverlaps(_ points: inout [Vec2]) {
        guard var previous = points.first else { return }
        let thresholdSquared = 10000000000000001e-36
        var i = 1
        while i <= points.count {
            let index = i % points.count
            let current = points[index]
            let dx = current.x - previous.x, dy = current.y - previous.y
            let scale = max(abs(current.x), abs(current.y), abs(previous.x), abs(previous.y))
            if dx * dx + dy * dy <= thresholdSquared * scale * scale {
                points.remove(at: index)
                continue
            }
            previous = current
            i += 1
        }
    }

    private static func bevelMoves(_ ring: [Vec2]) -> [Vec2] {
        ring.indices.map { index in
            let previous = index == 0 ? ring.count - 1 : index - 1
            let next = index + 1 == ring.count ? 0 : index + 1
            return bevelMove(ring[index], previous: ring[previous], next: ring[next])
        }
    }

    /// How a vertex moves as the outline offsets by 1: the meeting point of its two offset edges, kept within √2. Along
    /// a straight run it moves perpendicular, and on a turn back along itself it moves along the edge.
    private static func bevelMove(_ point: Vec2, previous: Vec2, next: Vec2) -> Vec2 {
        let inX = point.x - previous.x, inY = point.y - previous.y
        let outX = next.x - point.x, outY = next.y - point.y
        let inLengthSquared = inX * inX + inY * inY
        let turn = inX * outY - inY * outX
        let shrink: Double
        var moveX: Double, moveY: Double
        if abs(turn) > Double.ulpOfOne {
            let inLength = inLengthSquared.squareRoot()
            let outLength = (outX * outX + outY * outY).squareRoot()
            let previousShiftX = previous.x - inY / inLength
            let previousShiftY = previous.y + inX / inLength
            let nextShiftX = next.x - outY / outLength
            let nextShiftY = next.y + outX / outLength
            let along = ((nextShiftX - previousShiftX) * outY - (nextShiftY - previousShiftY) * outX) / (inX * outY - inY * outX)
            moveX = previousShiftX + inX * along - point.x
            moveY = previousShiftY + inY * along - point.y
            let lengthSquared = moveX * moveX + moveY * moveY
            if lengthSquared <= 2 { return Vec2(moveX, moveY) }
            shrink = (lengthSquared / 2).squareRoot()
        } else {
            let sameDirection: Bool
            if inX > Double.ulpOfOne {
                sameDirection = outX > Double.ulpOfOne
            } else if inX < -Double.ulpOfOne {
                sameDirection = outX < -Double.ulpOfOne
            } else {
                sameDirection = jsSign(inY) == jsSign(outY)
            }
            if sameDirection {
                moveX = -inY
                moveY = inX
                shrink = inLengthSquared.squareRoot()
            } else {
                moveX = inX
                moveY = inY
                shrink = (inLengthSquared / 2).squareRoot()
            }
        }
        return Vec2(moveX / shrink, moveY / shrink)
    }
}
