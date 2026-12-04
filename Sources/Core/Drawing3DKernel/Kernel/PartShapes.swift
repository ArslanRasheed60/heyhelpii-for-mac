import Foundation

/// A recipe's fields with the kernel's own readers. Strings are never coerced to numbers here.
struct PartRecipe {
    let fields: [String: RecipeValue]
    /// A `scene3d` part standing in for the native geometry (`PartKernel.nativePrefix`).
    var native = false

    func value(_ key: String) -> RecipeValue? { fields[key] }

    func number(_ key: String, _ fallback: Double) -> Double { fields[key]?.finiteNumber ?? fallback }

    /// `pos(o[key], fallback)`: never below 1e-4.
    func positive(_ key: String, _ fallback: Double) -> Double { positiveNumber(fields[key], fallback) }

    func isTrue(_ key: String) -> Bool { fields[key] == .bool(true) }

    func points3(_ key: String, limit: Int) -> [Vec3] {
        Array((fields[key]?.arrayValue ?? []).compactMap(strictVector3).prefix(limit))
    }
}

/// `pos(v, d)`: `max(1e-4, num(v, d))`.
func positiveNumber(_ value: RecipeValue?, _ fallback: Double) -> Double {
    jsMax(1e-4, value?.finiteNumber ?? fallback)
}

/// The kernel's `vec3`: an array of at least three entries, every one of them a finite number.
func strictVector3(_ value: RecipeValue?) -> Vec3? {
    guard let items = value?.arrayValue, items.count >= 3 else { return nil }
    guard items.allSatisfy({ $0.finiteNumber != nil }) else { return nil }
    return Vec3(items[0].finiteNumber!, items[1].finiteNumber!, items[2].finiteNumber!)
}

/// The kernel's `vec2`: at least two entries, the first two passing the global `isFinite`, so strings coerce.
func coercedVector2(_ value: RecipeValue?) -> Vec2? {
    guard let items = value?.arrayValue, items.count >= 2 else { return nil }
    let x = items[0].jsNumber, y = items[1].jsNumber
    guard x.isFinite, y.isFinite else { return nil }
    return Vec2(x, y)
}

/// `/^\s*([+-]?)\s*([xyz])\s*$/i`, as a unit vector.
func namedAxis(_ text: String) -> Vec3? {
    var scalars = Array(jsTrimmed(text).unicodeScalars)
    var sign = 1.0
    if let first = scalars.first, first == "+" || first == "-" {
        sign = first == "-" ? -1 : 1
        scalars.removeFirst()
        scalars = Array(jsTrimmed(String(String.UnicodeScalarView(scalars))).unicodeScalars)
    }
    guard scalars.count == 1 else { return nil }
    switch scalars[0] {
    case "x", "X": return Vec3(sign, 0, 0)
    case "y", "Y": return Vec3(0, sign, 0)
    case "z", "Z": return Vec3(0, 0, sign)
    default: return nil
    }
}

/// A named axis, or a vector longer than 1e-6, normalized.
func axisVector(_ value: RecipeValue?) -> Vec3? {
    if case .string(let text)? = value { return namedAxis(text) }
    guard let vector = strictVector3(value), vLengthSquared(vector) > 1e-12 else { return nil }
    return vNormalized(vector)
}

/// The recipes of.
enum PartShapes {
    static let kinds = ["box", "cyl", "cone", "tube", "arrow", "lathe", "sphere", "torus", "capsule", "pipe", "spring",
                        "gear", "extrude", "blob", "poly", "surface", "cylinder"]

    private static let yAxis = Vec3(0, 1, 0)
    private static let zAxis = Vec3(0, 0, 1)

    /// `nil` for a kind that is not a shape.
    static func make(kind: String, recipe: PartRecipe) throws -> MeshBuffers? {
        switch kind {
        case "box": return box(recipe)
        case "cyl", "cylinder": return cylinder(recipe)
        case "cone": return cone(recipe)
        case "tube": return tube(recipe)
        case "arrow": return try arrow(recipe)
        case "lathe": return lathe(recipe)
        case "sphere": return sphere(recipe)
        case "torus": return torus(recipe)
        case "capsule": return capsule(recipe)
        case "pipe": return pipe(recipe)
        case "spring": return spring(recipe)
        case "gear": return gear(recipe)
        case "extrude": return try extrude(recipe)
        case "blob": return blob(recipe)
        case "poly": return poly(recipe)
        case "surface": return surface(recipe)
        default: return nil
        }
    }

    /// Turns a part built along `natural` to point along `axis`, by the shortest arc.
    private static func turned(_ mesh: MeshBuffers, to axis: RecipeValue?, natural: Vec3 = yAxis) -> MeshBuffers {
        guard let target = axisVector(axis), vDistanceSquared(target, natural) >= 1e-12 else { return mesh }
        var out = mesh
        out.rotate(.shortestArc(from: natural, to: target))
        return out
    }

    /// `o.axis || name`: a falsy axis takes the part's default.
    private static func axisOrDefault(_ recipe: PartRecipe, _ name: String) -> RecipeValue {
        if let axis = recipe.value("axis"), axis.isTruthy { return axis }
        return .string(name)
    }

    private static func arcRadians(_ recipe: PartRecipe) -> Double {
        clampJS(recipe.number("arc", 360), 1, 360) * Double.pi / 180
    }

    // MARK: Bevels

    private static let bevelSteps = 4

    /// Listed corners, except the first and last point, become 5 points of a quadratic Bézier: from b back along the
    /// incoming edge to b along the outgoing edge, with the corner as control. Result x never goes below 0.
    private static func roundedOutline(_ outline: [Vec2], rounding corners: [Int], by b: Double) -> [Vec2] {
        var points: [Vec2] = []
        for (index, corner) in outline.enumerated() {
            guard corners.contains(index), index > 0, index < outline.count - 1 else {
                points.append(corner)
                continue
            }
            let previous = outline[index - 1], next = outline[index + 1]
            let inX = previous.x - corner.x, inY = previous.y - corner.y
            let outX = next.x - corner.x, outY = next.y - corner.y
            let inLength = jsHypot(inX, inY) == 0 ? 1 : jsHypot(inX, inY)
            let outLength = jsHypot(outX, outY) == 0 ? 1 : jsHypot(outX, outY)
            let start = Vec2(corner.x + inX / inLength * b, corner.y + inY / inLength * b)
            let end = Vec2(corner.x + outX / outLength * b, corner.y + outY / outLength * b)
            for step in 0...bevelSteps {
                let t = Double(step) / Double(bevelSteps), u = 1 - t
                points.append(Vec2(u * u * start.x + 2 * u * t * corner.x + t * t * end.x,
                                   u * u * start.y + 2 * u * t * corner.y + t * t * end.y))
            }
        }
        return points.map { Vec2(jsMax(0, $0.x), $0.y) }
    }

    private static func bevelAmount(_ recipe: PartRecipe, limit: Double) -> Double {
        jsMin(jsMax(0, recipe.number("bevel", 0)), limit)
    }

    private static func latheOf(_ points: [Vec2], _ recipe: PartRecipe) -> MeshBuffers {
        SurfacePrimitives.lathe(points: points, segments: roundedCount(recipe.number("seg", 64), 8, 128),
                                phiLength: arcRadians(recipe))
    }

    // MARK: Parts

    private static func box(_ o: PartRecipe) -> MeshBuffers {
        let sizes: [RecipeValue?]
        if let list = o.value("size")?.arrayValue {
            sizes = (0..<3).map { $0 < list.count ? list[$0] : nil }
        } else {
            sizes = [o.value("w"), o.value("h"), o.value("d")]
        }
        let w = positiveNumber(sizes[0], 1), h = positiveNumber(sizes[1], 1), d = positiveNumber(sizes[2], 1)
        let radius = jsMin(o.number("r", o.number("bevel", 0)), min(w, h, d) * 0.45)
        if radius > 0.0005 {
            return SurfacePrimitives.roundedBox(width: w, height: h, depth: d, segments: 3, radius: radius)
        }
        return SurfacePrimitives.box(width: w, height: h, depth: d)
    }

    private static func cylinder(_ o: PartRecipe) -> MeshBuffers {
        let r = o.positive("r", 0.5)
        let top = jsMax(0, o.number("top", r))
        let h = o.positive("h", 1)
        let open = o.isTrue("open")
        let limit = jsMin(jsMin(r, top == 0 ? r : top) * 0.45, h * 0.45)
        let bevel = open ? 0 : bevelAmount(o, limit: limit)
        if bevel > 0.0005 {
            let outline = [Vec2(0, -h / 2), Vec2(r, -h / 2), Vec2(top, h / 2), Vec2(0, h / 2)]
            let points = roundedOutline(outline, rounding: top > 0 ? [1, 2] : [1], by: bevel)
            return turned(latheOf(points, o), to: o.value("axis"))
        }
        let mesh = SurfacePrimitives.cylinder(radiusTop: top, radiusBottom: r, height: h,
                                              radialSegments: roundedCount(o.number("seg", 48), 3, 128),
                                              openEnded: open, thetaLength: arcRadians(o))
        return turned(mesh, to: o.value("axis"))
    }

    private static func cone(_ o: PartRecipe) -> MeshBuffers {
        let r = o.positive("r", 0.5), h = o.positive("h", 1)
        let bevel = bevelAmount(o, limit: jsMin(r, h) * 0.45)
        if bevel > 0.0005 {
            let points = roundedOutline([Vec2(0, -h / 2), Vec2(r, -h / 2), Vec2(0, h / 2)], rounding: [1], by: bevel)
            return turned(latheOf(points, o), to: o.value("axis"))
        }
        let mesh = SurfacePrimitives.cylinder(radiusTop: 0, radiusBottom: r, height: h,
                                              radialSegments: roundedCount(o.number("seg", 48), 3, 128))
        return turned(mesh, to: o.value("axis"))
    }

    private static func tube(_ o: PartRecipe) -> MeshBuffers {
        let r = o.positive("r", 1)
        let inner = clampJS(o.number("inner", r * 0.8), 0, r * 0.999)
        let h = o.positive("h", 1)
        let bevel = bevelAmount(o, limit: jsMin((r - inner) * 0.45, h * 0.45))
        if bevel > 0.0005 {
            let outline = [Vec2(inner, -h / 2 + bevel * 2), Vec2(inner, -h / 2), Vec2(r, -h / 2),
                           Vec2(r, h / 2), Vec2(inner, h / 2), Vec2(inner, -h / 2 + bevel * 2)]
            let points = roundedOutline(outline, rounding: [1, 2, 3, 4], by: bevel)
            return turned(latheOf(points, o), to: o.value("axis"))
        }
        let loop = [Vec2(inner, -h / 2), Vec2(r, -h / 2), Vec2(r, h / 2), Vec2(inner, h / 2), Vec2(inner, -h / 2)]
        return turned(latheOf(loop, o), to: o.value("axis"))
    }

    /// A tube along a curve through points, ending in a cone, with a sphere at its start. The shaft has no cap at the
    /// cone's base because the cone's base cap closes it.
    private static func arrow(_ o: PartRecipe) throws -> MeshBuffers {
        var points = o.points3("points", limit: 200)
        if points.count < 2 { points = [Vec3(0, 0, 0), Vec3(1, 0, 0)] }
        let r = o.positive("r", 0.04)
        let curve = ArcLengthCurve(CatmullRomCurve(points: points, closed: false))
        let length = curve.totalLength
        let head = jsMin(o.positive("head", r * 5), length * 0.6)
        let headRadius = o.positive("headR", r * 2.6)
        let tHead = curve.parameter(atFraction: jsMax(0, (length - head) / length))
        guard tHead.isFinite else { throw PartKernelError.arrowWithoutLength }

        var shaftPoints: [Vec3] = []
        shaftPoints.reserveCapacity(49)
        for step in 0...48 { shaftPoints.append(curve.base.point(at: tHead * Double(step) / 48)) }
        let shaftCurve = ArcLengthCurve(CatmullRomCurve(points: shaftPoints, closed: false))
        let shaft = SurfacePrimitives.tube(along: shaftCurve, segments: roundedCount(length / r * 2, 16, 400), radius: r,
                                           radialSegments: 12, closed: false)

        let base = curve.base.point(at: tHead), tip = curve.base.point(at: 1)
        var direction = tip - base
        if vLengthSquared(direction) < 1e-12 { direction = Vec3(1, 0, 0) }
        var cone = SurfacePrimitives.cylinder(radiusTop: 0, radiusBottom: headRadius, height: head, radialSegments: 24)
        cone.translate(0, head / 2, 0)
        cone.rotate(.shortestArc(from: yAxis, to: vNormalized(direction)))
        cone.translate(base.x, base.y, base.z)

        var start = SurfacePrimitives.sphere(radius: r, widthSegments: 12, heightSegments: 8)
        start.translate(points[0].x, points[0].y, points[0].z)
        return MeshBuffers.merged([shaft, cone, start])
    }

    private static func lathe(_ o: PartRecipe) -> MeshBuffers {
        let profile = (o.value("profile")?.arrayValue ?? []).compactMap(coercedVector2).map { Vec2(jsMax(0, $0.x), $0.y) }
        let unitSquare = [Vec2(0, 0), Vec2(1, 0), Vec2(1, 1), Vec2(0, 1)]
        let points = profile.count >= 2 ? profile : unitSquare
        let mesh = SurfacePrimitives.lathe(points: Array(points.prefix(400)), segments: roundedCount(o.number("seg", 64), 8, 128))
        return turned(mesh, to: o.value("axis"))
    }

    private static func sphere(_ o: PartRecipe) -> MeshBuffers {
        let seg = o.number("seg", 48)
        let mesh = SurfacePrimitives.sphere(radius: o.positive("r", 0.5),
                                            widthSegments: roundedCount(seg, 8, 128),
                                            heightSegments: roundedCount(o.native ? o.number("heightSeg", seg * 2 / 3) : seg * 2 / 3, 6, 96),  // native sphere: 40
                                            thetaLength: o.isTrue("dome") ? Double.pi / 2 : Double.pi)
        return turned(mesh, to: o.value("axis"))
    }

    private static func torus(_ o: PartRecipe) -> MeshBuffers {
        let mesh = SurfacePrimitives.torus(radius: o.positive("r", 1), tube: o.positive("tube", 0.2), radialSegments: o.native ? roundedCount(o.number("radialSeg", 24), 3, 128) : 24,
                                           tubularSegments: o.native ? roundedCount(o.number("tubularSeg", 72), 3, 256) : 72,
                                           arc: arcRadians(o))
        return turned(mesh, to: axisOrDefault(o, "y"), natural: zAxis)
    }

    private static func capsule(_ o: PartRecipe) -> MeshBuffers {
        let mesh = SurfacePrimitives.capsule(radius: o.positive("r", 0.3), height: jsMax(0, o.number("h", 1)),
                                             capSegments: 8, radialSegments: 24)
        return turned(mesh, to: o.value("axis"))
    }

    private static func pipe(_ o: PartRecipe) -> MeshBuffers {
        var points = o.points3("points", limit: 200)
        if points.count < 2 { points = [Vec3(0, 0, 0), Vec3(0, 1, 0)] }
        let closed = o.isTrue("closed") && points.count >= 3
        let curve = ArcLengthCurve(CatmullRomCurve(points: points, closed: closed))
        return SurfacePrimitives.tube(along: curve, segments: min(max(points.count * 24, 24), 2400), radius: o.positive("r", 0.1),
                                      radialSegments: roundedCount(o.number("seg", 16), 4, 32), closed: closed)
    }

    private static func spring(_ o: PartRecipe) -> MeshBuffers {
        let coils = clampJS(o.number("coils", 8), 0.25, 60)
        let curve = ArcLengthCurve(HelixCurve(radius: o.positive("r", 0.5), height: o.positive("h", 2), coils: coils))
        let segments = Int(jsRound(clampJS(coils * 40, 16, 2400)))
        let mesh = SurfacePrimitives.tube(along: curve, segments: segments, radius: o.positive("wire", 0.06),
                                          radialSegments: 10, closed: false)
        return turned(mesh, to: o.value("axis"))
    }

    /// A spur gear in the xy plane: each tooth has two corners at the tip radius and two at the root.
    private static func gear(_ o: PartRecipe) -> MeshBuffers {
        let teeth = roundedCount(o.number("teeth", 16), 6, 200)
        let r = o.positive("r", 1)
        let depth = clampJS(o.number("tooth", r * 0.14), r * 0.02, r * 0.5)
        let width = o.positive("w", 0.3)
        var outline = OutlinePath()
        for i in 0..<(teeth * 4) {
            let angle = Double(i) / Double(teeth * 4) * Double.pi * 2
            let radius = i % 4 < 2 ? r : r - depth
            let point = Vec2(radius * cos(angle), radius * sin(angle))
            if i == 0 { outline.moveTo(point) } else { outline.lineTo(point) }
        }
        var shape = OutlineShape(outline: outline)
        let hole = o.number("hole", 0)
        if hole > 0 && hole < r - depth {
            var path = OutlinePath()
            path.curves.append(.arc(center: .zero, radius: hole, delta: -Double.pi * 2))
            shape.holes.append(path)
        }
        let bevel: Double
        if let value = o.value("bevel"), case .number(let requested) = value {
            bevel = jsMin(jsMin(jsMax(0, requested), width * 0.45), depth * 0.45)
        } else {
            bevel = jsMin(0.02, width * 0.2)
        }
        var mesh = Extrusion.buffers(shapes: [shape], options: .init(depth: width, bevelEnabled: true, bevelThickness: bevel,
                                                                     bevelSize: bevel, bevelSegments: 2, curveSegments: 4))
        mesh.translate(0, 0, -width / 2)
        return turned(mesh, to: axisOrDefault(o, "z"), natural: zAxis)
    }

    /// A flat shape, from SVG path data or a point list, pushed into depth along z.
    private static func extrude(_ o: PartRecipe) throws -> MeshBuffers {
        let depth = o.positive("depth", 0.3)
        let shapes = try shapesFrom(o)
        let bevel: Double
        var numericBevel = false
        switch o.value("bevel") {
        case .bool(false)?:
            bevel = 0
        case .number(let requested)?:
            bevel = jsMin(jsMax(0, requested), depth * 0.45)
            numericBevel = true
        default:
            bevel = jsMin(0.015, depth * 0.2)
        }
        var mesh = Extrusion.buffers(shapes: shapes, options: .init(depth: depth, bevelEnabled: bevel > 0, bevelThickness: bevel,
                                                                    bevelSize: bevel, bevelSegments: numericBevel ? 3 : 2,
                                                                    curveSegments: 12))
        mesh.translate(0, 0, -depth / 2)
        return turned(mesh, to: axisOrDefault(o, "z"), natural: zAxis)
    }

    private static func shapesFrom(_ o: PartRecipe) throws -> [OutlineShape] {
        if case .string(let data)? = o.value("d"), !jsTrimmed(data).isEmpty {
            var collector = OutlineCollector()
            try SVGPathData.parse(data, unit: o.number("unit", 0.01), into: &collector)
            let shapes = collector.shapes()
            if !shapes.isEmpty { return shapes }
        }
        let listed = Array((o.value("shape")?.arrayValue ?? []).compactMap(coercedVector2).prefix(2000))
        let points = listed.count >= 3 ? listed : [Vec2(0, 0), Vec2(1, 0), Vec2(1, 1)]
        var shape = OutlineShape(outline: OutlinePath(points: points))
        for hole in o.value("holes")?.arrayValue ?? [] {
            let holePoints = (hole.arrayValue ?? []).compactMap(coercedVector2)
            if holePoints.count >= 3 { shape.holes.append(OutlinePath(points: holePoints)) }
        }
        return [shape]
    }

    private static func blob(_ o: PartRecipe) -> MeshBuffers {
        let hasBalls = !(o.value("balls")?.arrayValue ?? []).isEmpty
        let hasSticks = !(o.value("sticks")?.arrayValue ?? []).isEmpty
        if hasBalls || hasSticks, let soft = SoftShape.buffers(recipe: o) { return soft }
        return SoftShape.lumpyBall(recipe: o)
    }

    private static func poly(_ o: PartRecipe) -> MeshBuffers {
        let r = o.positive("r", 0.5)
        let detail = roundedCount(o.number("detail", 0), 0, 3)
        let faces = jsRound(o.number("faces", 20))
        let mesh: MeshBuffers
        switch faces {
        case 4: mesh = Polyhedra.tetrahedron(radius: r, detail: detail)
        case 6: mesh = SurfacePrimitives.box(width: r * 1.15, height: r * 1.15, depth: r * 1.15)
        case 8: mesh = Polyhedra.octahedron(radius: r, detail: detail)
        case 12: mesh = Polyhedra.dodecahedron(radius: r, detail: detail)
        default: mesh = Polyhedra.icosahedron(radius: r, detail: detail)
        }
        return turned(mesh, to: o.value("axis"))
    }

    /// Rows of points the engine sampled. Rows with an invalid point or fewer than two points are dropped, and too
    /// little data falls back to a unit plane.
    private static func surface(_ o: PartRecipe) -> MeshBuffers {
        var rows: [[Vec3]] = []
        for row in o.value("grid")?.arrayValue ?? [] {
            let items = row.arrayValue ?? []
            let points = items.compactMap(strictVector3)
            if points.count >= 2 && points.count == items.count { rows.append(points) }
        }
        let columns = rows.map(\.count).min() ?? 0
        guard rows.count >= 2, columns >= 2 else { return SurfacePrimitives.unitPlane() }
        var mesh = MeshBuffers()
        mesh.positions.reserveCapacity(rows.count * columns)
        var uvs: [Vec2f] = []
        uvs.reserveCapacity(rows.count * columns)
        for j in rows.indices {
            for i in 0..<columns {
                mesh.positions.append(toFloat(rows[j][i]))
                uvs.append(Vec2f(Float(Double(i) / Double(columns - 1)), Float(Double(j) / Double(rows.count - 1))))
            }
        }
        var indices: [UInt32] = []
        indices.reserveCapacity((rows.count - 1) * (columns - 1) * 6)
        for j in 0..<UInt32(rows.count - 1) {
            for i in 0..<UInt32(columns - 1) {
                let a = j * UInt32(columns) + i
                let b = a + UInt32(columns)
                indices.append(contentsOf: [a, b, a + 1, b, b + 1, a + 1])
            }
        }
        mesh.uvs = uvs
        mesh.indices = indices
        mesh.computeVertexNormals()
        return mesh
    }
}
