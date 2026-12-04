import Drawing3DKernel
import Foundation
import simd

/// A built mesh with an identity, so a GPU buffer can be kept per shape rather than per placement.
public final class StageMesh {
    public let mesh: PartMesh
    public let center: SIMD3<Float>
    public init(_ mesh: PartMesh) {
        self.mesh = mesh
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        for p in mesh.samples { low = pointwiseMin(low, p); high = pointwiseMax(high, p) }
        center = mesh.samples.isEmpty ? .zero : (low + high) / 2
    }
}

/// Where the scene gets meshes. `nil` means the shape failed, and the part is left out.
public protocol StageMeshProviding: AnyObject {
    func mesh(kind: String, recipeJSON: String) -> StageMesh?
}

/// The kernel behind a lock. `prebuild` is `__shape3d`: it builds ahead on a background queue. Failures are remembered
/// by key, as is success.
public final class KernelMeshStore: StageMeshProviding, @unchecked Sendable {
    private let queue = DispatchQueue(label: "heyhelpii.stage.kernel", qos: .userInitiated)
    private var cache = PartMeshCache()
    private var meshes: [String: StageMesh] = [:]
    private var keys: [String: (String, String)] = [:]
    private var failed: Set<String> = []

    public private(set) var lastFailure: String?

    public init() {}

    public func prebuild(kind: String, recipeJSON: String) {
        queue.async { [self] in _ = build(kind: kind, recipeJSON: recipeJSON) }
    }

    public func mesh(kind: String, recipeJSON: String) -> StageMesh? {
        queue.sync { build(kind: kind, recipeJSON: recipeJSON) }
    }

    private func build(kind: String, recipeJSON: String) -> StageMesh? {
        let key = PartMeshCache.key(kind: kind, recipeJSON: recipeJSON)
        if let found = meshes[key] { return found }
        if failed.contains(key) { return nil }
        do {
            let made = StageMesh(try cache.mesh(kind: kind, recipeJSON: recipeJSON))
            // The kernel cache owns the byte budget. This table only keeps identities for what it still holds.
            meshes = meshes.filter { cache.cachedMesh(kind: keys[$0.key]!.0, recipeJSON: keys[$0.key]!.1) != nil }
            keys[key] = (kind, recipeJSON)
            meshes[key] = made
            return made
        } catch {
            failed.insert(key)
            lastFailure = "3D kernel: \(kind) failed: \(error)"
            return nil
        }
    }
}

/// `data-part` of a `part3d` element.
public struct PartSpec: Sendable, Equatable {
    public var id: String?
    public var kind: String
    public var params: [String: RecipeValue]
    public var at: SIMD3<Float>
    public var rotate: SIMD3<Float>
    public var scale: Float
    public var material: [String: RecipeValue]
    public var parent: String?
    public var three: Bool
    public var recipe: String?
    public var name: String?

    public init(id: String?, kind: String = "", params: [String: RecipeValue] = [:], at: SIMD3<Float> = .zero,
                rotate: SIMD3<Float> = .zero, scale: Float = 1, material: [String: RecipeValue] = [:], parent: String? = nil,
                three: Bool = false, recipe: String? = nil, name: String? = nil) {
        self.id = id
        self.kind = kind
        self.params = params
        self.at = at
        self.rotate = rotate
        self.scale = scale
        self.material = material
        self.parent = parent
        self.three = three
        self.recipe = recipe
        self.name = name
    }

    public init(value: RecipeValue) {
        let o = value.objectValue ?? [:]
        func vector(_ key: String) -> SIMD3<Float>? { o[key]?.vector3.map { SIMD3<Float>($0) } }
        self.init(id: o["id"]?.stringValue, kind: o["kind"]?.stringValue ?? "", params: o["params"]?.objectValue ?? [:],
                  at: vector("at") ?? .zero, rotate: vector("rotate") ?? .zero,
                  scale: o["scale"]?.finiteNumber.map(Float.init) ?? 1, material: o["material"]?.objectValue ?? [:],
                  parent: o["parent"]?.stringValue, three: o["three"]?.boolValue ?? false,
                  recipe: o["recipe"]?.stringValue, name: o["name"]?.stringValue)
    }
}

public final class FigureNode {
    public let id: String
    public let kind: String
    public let mesh: StageMesh?
    public var material: StudioMaterial
    public weak var parent: FigureNode?
    public var children: [FigureNode] = []
    public var basePosition: SIMD3<Float>
    public var baseRotation: simd_quatf
    public var state: PartNodeState
    public var highlight: Float = 0
    public var name: String?
    public var growStart: Double
    public var growDuration: Double
    public var creationOrder: Int
    /// Non-zero id for the id passes.
    public var identifier: UInt32 { UInt32(creationOrder + 1) }

    /// One node's cached framing reach.
    var framingKey: FramingCacheKey?
    var framingBox: (min: SIMD3<Float>, max: SIMD3<Float>)?
    var framingReaches: [Float] = []

    init(id: String, kind: String, mesh: StageMesh?, material: StudioMaterial, position: SIMD3<Float>, rotation: simd_quatf,
         scale: Float, name: String?, growStart: Double, growDuration: Double, creationOrder: Int) {
        self.id = id
        self.kind = kind
        self.mesh = mesh
        self.material = material
        basePosition = position
        baseRotation = rotation
        state = PartNodeState(position: position, rotation: rotation, fullScale: scale)
        self.name = name
        self.growStart = growStart
        self.growDuration = growDuration
        self.creationOrder = creationOrder
    }

    var localMatrix: simd_float4x4 { StageMath.trs(position: state.position, rotation: state.rotation, scale: state.scale) }
    /// Grow and pulse never disturb framing.
    var framingLocalMatrix: simd_float4x4 { StageMath.trs(position: state.position, rotation: state.rotation, scale: state.settledScale) }

    func framingWorldMatrix() -> simd_float4x4 {
        var matrix = framingLocalMatrix
        var ancestor = parent
        while let a = ancestor { matrix = a.framingLocalMatrix * matrix; ancestor = a.parent }
        return matrix
    }
}

struct FramingCacheKey: Equatable {
    var matrix: simd_float4x4
    var viewKey: String
}

/// Materials for parts without `three`.
public enum IllustratedMaterial {
    public static func resolve(_ m: [String: RecipeValue], parseColor: StudioMaterial.ColorParser = MaterialColor.parseHexLinear) -> StudioMaterial {
        var out = StudioMaterial.initial
        if let c = m["color"]?.stringValue.flatMap(parseColor) { out.color = SIMD4(c, 1) }
        if let r = m["roughness"]?.finiteNumber { out.roughness = Float(min(1, max(0, r))) }
        if let v = m["metalness"]?.finiteNumber { out.metalness = Float(min(1, max(0, v))) }
        let glow = m["glow"]?.isTruthy ?? false
        let emissive = m["emissive"]?.stringValue.flatMap(parseColor)
        if glow || emissive != nil {
            let source = emissive ?? SIMD3<Float>(1, 1, 1)   // `#ffffff` default with glow
            out.emissive = source * Float(m["emissiveIntensity"]?.finiteNumber ?? 0.8)
        }
        if let o = m["opacity"]?.finiteNumber, o < 1 { out.opacity = Float(max(0, o)) }
        if m["double"]?.isTruthy == true { out.isDoubleSided = true }
        if m["flat"]?.isTruthy == true { out.isFlatShaded = true }
        let bands = (m["bands"]?.arrayValue ?? []).compactMap { $0.stringValue.flatMap(parseColor) }
        if !bands.isEmpty { out.bands = bands.prefix(StudioMaterial.maximumBands).map { SIMD4($0, 1) } }
        // `colors`: a ramp over the mesh. It shares the band table, read with `usesVertexColors`.
        let colors = (m["colors"]?.arrayValue ?? []).compactMap { $0.stringValue.flatMap(parseColor) }
        if !colors.isEmpty {
            out.bands = colors.prefix(StudioMaterial.maximumBands).map { SIMD4($0, 1) }
            out.usesVertexColors = true
        }
        return out
    }
}

/// `scene3d` parts have no recipe: the native geometry builds them. The kernel stands in with the native counts: sphere
/// 64×40, torus 32×128, cylinder 40 (20 with `from`, `to`).
public enum NativeShapeRecipe {
    static func cylinderEnds(_ params: [String: RecipeValue]) -> (SIMD3<Float>, SIMD3<Float>)? {
        guard let from = params["from"]?.vector3, let to = params["to"]?.vector3 else { return nil }
        return (SIMD3<Float>(from), SIMD3<Float>(to))
    }

    /// Where a `from`, `to` cylinder sits, before the part's own pose.
    static func cylinderMidpoint(kind: String, params: [String: RecipeValue]) -> SIMD3<Float>? {
        guard kind == "cylinder", let (from, to) = cylinderEnds(params) else { return nil }
        return (from + to) / 2
    }

    public static func make(kind: String, params: [String: RecipeValue]) -> (kind: String, recipe: RecipeValue)? {
        var o = params
        func seg(_ count: Double) { if o["seg"] == nil { o["seg"] = .number(count) } }
        switch kind {
        case "sphere":
            seg(64)
            if o["heightSeg"] == nil { o["heightSeg"] = 40 }
            if o["r"] == nil { o["r"] = 1 }
            return ("sphere", .object(o))
        case "box": return ("box", .object(o))
        case "cylinder":
            if o["r"] == nil { o["r"] = 0.5 }
            // `from`, `to`: as long as the gap, 20 around, standing along it. The node's place comes from
            // `cylinderMidpoint`.
            if let (from, to) = cylinderEnds(params) {
                o["h"] = .number(Double(simd_distance(from, to)))
                let way = to - from
                o["axis"] = .array([.number(Double(way.x)), .number(Double(way.y)), .number(Double(way.z))])
                o["seg"] = 20
                o["from"] = nil
                o["to"] = nil
            }
            seg(40)
            return ("cylinder", .object(o))
        case "cone": seg(40); return ("cone", .object(o))
        case "torus":
            if o["r"] == nil { o["r"] = 1 }
            if o["tube"] == nil { o["tube"] = 0.25 }
            if o["radialSeg"] == nil { o["radialSeg"] = 32 }
            if o["tubularSeg"] == nil { o["tubularSeg"] = 128 }
            if o["axis"] == nil { o["axis"] = "z" }
            return ("torus", .object(o))
        case "capsule": seg(24); return ("capsule", .object(o))
        case "lathe": seg(72); return ("lathe", .object(o))
        case "tube":
            seg(14)
            if o["r"] == nil { o["r"] = 0.08 }
            return ("pipe", .object(o))
        case "extrude":
            if o["depth"] == nil { o["depth"] = 0.3 }
            if o["unit"] == nil { o["unit"] = 0.01 }
            return ("extrude", .object(o))
        case "surface": return ("surface", .object(o))
        case "ring":
            let inner = o["inner"]?.finiteNumber ?? 1, outer = o["outer"]?.finiteNumber ?? 1.5
            return ("lathe", .object(["profile": .array([.array([.number(inner), 0]), .array([.number(outer), 0])]), "seg": 72]))
        default: return nil
        }
    }
}
