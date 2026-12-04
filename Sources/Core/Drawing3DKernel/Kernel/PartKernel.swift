import Foundation

/// They reach only the host's log line `3D kernel: <kind> failed: <message>`.
public enum PartKernelError: Error, Equatable, Sendable, CustomStringConvertible {
    /// `unknown 3D part "<kind>"`.
    case unknownKind(String)
    /// `part too detailed (<count> vertices)`.
    case tooDetailed(vertices: Int)
    /// JavaScriptCore's `JSON.parse` message for the recipe text.
    case invalidRecipeJSON(String)
    /// A recipe of `null`: the shape's first read of an option fails on it.
    case nullRecipe(property: String)
    /// Path data that draws before its first `M`: three's `ShapePath` has no current path to call `method` on.
    case pathDrawnBeforeMoveTo(method: String)
    /// Path data with `Z` on a path that has no segments yet.
    case pathClosedWithoutSegments
    /// An arrow whose points all coincide.
    case arrowWithoutLength

    public var description: String {
        switch self {
        case .unknownKind(let kind): return "unknown 3D part \"\(kind)\""
        case .tooDetailed(let vertices): return "part too detailed (\(vertices) vertices)"
        case .invalidRecipeJSON(let message): return message
        case .nullRecipe(let property): return "null is not an object (evaluating 'o.\(property)')"
        case .pathDrawnBeforeMoveTo(let method): return "null is not an object (evaluating 'this.currentPath.\(method)')"
        case .pathClosedWithoutSegments: return "undefined is not an object (evaluating 'this.curves[0].getPoint')"
        case .arrowWithoutLength: return "undefined is not an object (evaluating 'v.x')"
        }
    }

    /// The option each shape reads first, which a `null` recipe fails on.
    static let firstOption: [String: String] = [
        "box": "size", "cyl": "r", "cylinder": "r", "cone": "r", "tube": "r", "arrow": "points", "lathe": "profile", "sphere": "r",
        "torus": "arc", "capsule": "r", "pipe": "points", "spring": "r", "gear": "teeth", "extrude": "depth", "blob": "balls",
        "poly": "r", "surface": "grid",
    ]
}

/// A built part, the arrays the stage draws.
public struct PartMesh: Sendable, Equatable {
    public let positions: [SIMD3<Float>]
    /// May include a lathe's unnormalized last profile normals, or zero normals on degenerate faces. Shaders normalize.
    public let normals: [SIMD3<Float>]
    /// `nil` when the shape has none: a blob, unless `thick` merged it.
    public let uvs: [SIMD2<Float>]?
    public let indices: [UInt32]
    /// Up to 600 points that frame the part.
    public let samples: [SIMD3<Float>]

    public var vertexCount: Int { positions.count }
    public var triangleCount: Int { indices.count / 3 }

    /// Positions as the flat `x y z` array of the kernel's protocol.
    public var flatPositions: [Float] { positions.flatMap { [$0.x, $0.y, $0.z] } }
    public var flatNormals: [Float] { normals.flatMap { [$0.x, $0.y, $0.z] } }
    public var flatUVs: [Float]? { uvs?.flatMap { [$0.x, $0.y] } }
    public var flatSamples: [Float] { samples.flatMap { [$0.x, $0.y, $0.z] } }

    /// `colors` as a coordinate in `uv.y`: how far along the mesh height, or along a tube's length. The rule of.
    public func withColourRamp(alongTube: Bool) -> PartMesh {
        let ys = positions.map(\.y)
        let low = ys.min() ?? 0, high = ys.max() ?? 0
        let ramp = positions.indices.map { i -> SIMD2<Float> in
            let u = uvs.flatMap { i < $0.count ? $0[i] : nil } ?? .zero
            let t = alongTube ? u.x : (high <= low ? 0 : (positions[i].y - low) / (high - low))
            return SIMD2(u.x, t)
        }
        return PartMesh(positions: positions, normals: normals, uvs: ramp, indices: indices, samples: samples)
    }
}

/// `helpiiThreeBuild`: a part's recipe to its mesh.
public enum PartKernel {
    /// The most any one part may hold.
    public static let maximumVertices = 120_000
    /// Framing samples per part.
    public static let maximumFramingSamples = 600

    /// `helpiiThreeKinds`. `group` is not a shape, and the engine never sends it.
    public static var kinds: [String] { PartShapes.kinds }

    /// `recipeJSON` is the canonical JSON the placement pipeline wrote. An empty string reads as `{}`.
    /// Marks a kind as a `scene3d` part standing in for the native geometry (`NativeShapeRecipe`). A figure's kinds come from its
    /// fixed shape methods, so a program cannot send it.
    public static let nativePrefix = "native:"

    public static func build(kind requested: String, recipeJSON: String) throws -> PartMesh {
        let native = requested.hasPrefix(nativePrefix)
        let kind = native ? String(requested.dropFirst(nativePrefix.count)) : requested
        guard PartShapes.kinds.contains(kind) else { throw PartKernelError.unknownKind(requested) }
        let text = recipeJSON.isEmpty ? "{}" : recipeJSON
        let value: RecipeValue
        do {
            value = try RecipeValue(parsingJSON: text)
        } catch {
            switch JavaScriptJSON.parse(text) {
            case .failure(let failure): throw PartKernelError.invalidRecipeJSON(failure.message)
            case .success(let canonical): value = (try? RecipeValue(parsingJSON: canonical)) ?? .object([:])
            }
        }
        if value == .null { throw PartKernelError.nullRecipe(property: PartKernelError.firstOption[kind] ?? "r") }
        return try build(kind: kind, recipe: value.objectValue ?? [:], native: native)
    }

    public static func build(kind: String, recipe: [String: RecipeValue], native: Bool = false) throws -> PartMesh {
        let reader = PartRecipe(fields: recipe, native: native)
        guard var mesh = try PartShapes.make(kind: kind, recipe: reader) else {
            throw PartKernelError.unknownKind(kind)
        }

        // The wall is applied in recipe units, before stretch. Rotations for `axis` already happened in the shape.
        let thick = reader.number("thick", 0)
        if thick > 0 { mesh = Solidify.buffers(mesh, thickness: min(thick, Solidify.maximumThickness)) }

        let stretch = strictVector3(recipe["stretch"])
        let mirror = strictVector3(recipe["mirror"])
        func factor(_ axis: Int) -> Double {
            let stretched = stretch.map { $0[axis] == 0 ? 1 : $0[axis] } ?? 1
            let mirrored = mirror.map { jsSign($0[axis]) == 0 ? 1 : jsSign($0[axis]) } ?? 1
            return stretched * mirrored
        }
        let sx = factor(0), sy = factor(1), sz = factor(2)
        if sx != 1 || sy != 1 || sz != 1 { mesh.scale(sx, sy, sz) }
        if sx * sy * sz < 0 { mesh.rewind() }

        return try pack(mesh)
    }

    private static func pack(_ source: MeshBuffers) throws -> PartMesh {
        var mesh = source
        if mesh.normals == nil { mesh.computeVertexNormals() }
        let count = mesh.positions.count
        if count > maximumVertices { throw PartKernelError.tooDetailed(vertices: count) }
        return PartMesh(positions: mesh.positions,
                        normals: mesh.normals ?? [],
                        uvs: mesh.uvs,
                        indices: mesh.indices ?? Array(0..<UInt32(count)),
                        samples: framingSamples(mesh.positions))
    }

    /// All positions up to the limit. Beyond it, the lowest and highest vertex on each axis (first found wins a tie),
    /// then evenly spaced vertices, skipping any already picked, in the order picked.
    static func framingSamples(_ positions: [Vec3f], limit: Int = maximumFramingSamples) -> [Vec3f] {
        let count = positions.count
        if count <= limit { return positions }
        var seen = Set<Int>()
        var picks: [Int] = []
        func pick(_ index: Int) {
            if seen.insert(index).inserted { picks.append(index) }
        }
        for axis in 0..<3 {
            var lowest = 0, highest = 0
            for index in 1..<count {
                if positions[index][axis] < positions[lowest][axis] { lowest = index }
                if positions[index][axis] > positions[highest][axis] { highest = index }
            }
            pick(lowest)
            pick(highest)
        }
        let stride = Double(count) / Double(limit - picks.count)
        var k = 0
        while picks.count < limit && Double(k) * stride < Double(count) {
            pick(Int((Double(k) * stride).rounded(.down)))
            k += 1
        }
        return picks.map { positions[$0] }
    }
}

/// The kernel's recipe cache: least recently used first out, by bytes. A kind and recipe that failed once is not tried
/// again. Copies share a recipe, so twenty bolts
/// build once.
public struct PartMeshCache: Sendable {
    /// 48 MiB of cached mesh, after which the oldest go, always leaving at least one.
    public static let defaultByteBudget = 0x300_0000
    /// Bytes charged per vertex, index and framing sample, after the mesh layout.
    public static let bytesPerVertex = 64
    public static let bytesPerIndex = 4
    public static let bytesPerSample = 16

    private var shapes: [String: PartMesh] = [:]
    private var useOrder: [String] = []
    private var failed: [String: PartKernelError] = [:]
    public private(set) var cachedBytes = 0
    public let byteBudget: Int

    public init(byteBudget: Int = defaultByteBudget) { self.byteBudget = byteBudget }

    public static func key(kind: String, recipeJSON: String) -> String { kind + "|" + recipeJSON }

    public static func bytes(of mesh: PartMesh) -> Int {
        mesh.vertexCount * bytesPerVertex + mesh.indices.count * bytesPerIndex + mesh.samples.count * bytesPerSample
    }

    public var isEmpty: Bool { shapes.isEmpty }
    public var count: Int { shapes.count }

    public func cachedMesh(kind: String, recipeJSON: String) -> PartMesh? {
        shapes[Self.key(kind: kind, recipeJSON: recipeJSON)]
    }

    /// The part's mesh, built once. A hit moves the part to the recently used end.
    public mutating func mesh(kind: String, recipeJSON: String) throws -> PartMesh {
        let key = Self.key(kind: kind, recipeJSON: recipeJSON)
        if let cached = shapes[key] {
            if let position = useOrder.lastIndex(of: key), position != useOrder.count - 1 {
                useOrder.remove(at: position)
                useOrder.append(key)
            }
            return cached
        }
        if let failure = failed[key] { throw failure }
        do {
            let mesh = try PartKernel.build(kind: kind, recipeJSON: recipeJSON)
            shapes[key] = mesh
            useOrder.append(key)
            cachedBytes += Self.bytes(of: mesh)
            evict()
            return mesh
        } catch let error as PartKernelError {
            failed[key] = error
            throw error
        }
    }

    private mutating func evict() {
        while cachedBytes > byteBudget, useOrder.count >= 2 {
            let oldest = useOrder.removeFirst()
            if let removed = shapes.removeValue(forKey: oldest) {
                cachedBytes -= Self.bytes(of: removed)
            }
        }
    }
}
