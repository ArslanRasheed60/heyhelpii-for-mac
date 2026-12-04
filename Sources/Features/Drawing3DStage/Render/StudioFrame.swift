import CoreGraphics
import Drawing3DKernel
import Foundation
import simd

/// The 400-byte frame uniforms. Field order mirrors the shader's `FrameBlock`.
public struct FrameBlock {
    public var viewProjection = matrix_identity_float4x4
    public var lightViewProjection = matrix_identity_float4x4
    public var eye = SIMD4<Float>.zero
    public var key = SIMD4<Float>.zero
    public var keyColor = SIMD4<Float>.zero
    public var rim = SIMD4<Float>.zero
    public var rimColor = SIMD4<Float>.zero
    public var environment = SIMD4<Float>.zero
    public var shadow = SIMD4<Float>.zero
    public var ground = SIMD4<Float>.zero
    public var groundColor = SIMD4<Float>.zero
    public var occlusion = SIMD4<Float>.zero
    public var target = SIMD4<Float>.zero
    public var viewForward = SIMD4<Float>.zero
    public var rayBase = SIMD4<Float>.zero
    public var rayStepX = SIMD4<Float>.zero
    public var rayStepY = SIMD4<Float>.zero
    public var grade = SIMD4<Float>.zero
    public var cutHatch = SIMD4<Float>.zero
    public init() {}
}

/// `Object` uniforms.
struct PartBlock {
    var model: simd_float4x4
    var normal0: SIMD4<Float>
    var normal1: SIMD4<Float>
    var normal2: SIMD4<Float>
    var color: SIMD4<Float>
    var emissive: SIMD4<Float>
    var surface: SIMD4<Float>
    var coat: SIMD4<Float>
    var flags: SIMD4<Float>
    var cut: SIMD4<Float>
    var bands: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>,
                SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)

    init(item: DrawItem) {
        let m = item.material
        model = item.model
        let upper = simd_float3x3(SIMD3(item.model.columns.0.x, item.model.columns.0.y, item.model.columns.0.z),
                                  SIMD3(item.model.columns.1.x, item.model.columns.1.y, item.model.columns.1.z),
                                  SIMD3(item.model.columns.2.x, item.model.columns.2.y, item.model.columns.2.z))
        let turn = upper.determinant != 0 ? upper.inverse.transpose : upper
        normal0 = SIMD4(turn.columns.0, 0)
        normal1 = SIMD4(turn.columns.1, 0)
        normal2 = SIMD4(turn.columns.2, 0)
        color = m.color
        emissive = SIMD4(m.emissive, 0)
        surface = SIMD4(m.roughness, m.metalness, m.opacity, Float(m.bands.count))
        coat = SIMD4(m.clearcoat, m.clearcoatRoughness, m.sheen, m.isGlass ? 1 : 0)
        flags = SIMD4(m.usesVertexColors ? 1 : 0, m.isFlatShaded ? 1 : 0, m.isDoubleSided ? 1 : 0, 0)
        cut = m.cutPlane
        var b = [SIMD4<Float>](repeating: SIMD4(1, 1, 1, 1), count: 16)
        for (i, value) in m.bands.prefix(16).enumerated() { b[i] = value }
        bands = (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15])
    }
}

/// What one frame asks of the renderer.
public struct RenderFrame {
    public var sceneKey: ObjectIdentifier
    public var items: [DrawItem]
    public var view: simd_float4x4
    public var projection: simd_float4x4
    public var eye: SIMD3<Float>
    public var target: SIMD3<Float>
    public var orbitRadius: Float
    public var fieldOfViewDegrees: Float
    /// Object rectangle in drawable pixels.
    public var objectPixels: CGRect
    public var lookKind: StageLookKind
    public var look: StudioLook
    public var isStylized: Bool
    public var pens: OutlinePens
    public var capsules: [StageCapsule]

    public init(sceneKey: ObjectIdentifier, items: [DrawItem], view: simd_float4x4, projection: simd_float4x4, eye: SIMD3<Float>,
                target: SIMD3<Float>, orbitRadius: Float, fieldOfViewDegrees: Float, objectPixels: CGRect, lookKind: StageLookKind,
                look: StudioLook, isStylized: Bool, pens: OutlinePens, capsules: [StageCapsule]) {
        self.sceneKey = sceneKey
        self.items = items
        self.view = view
        self.projection = projection
        self.eye = eye
        self.target = target
        self.orbitRadius = orbitRadius
        self.fieldOfViewDegrees = fieldOfViewDegrees
        self.objectPixels = objectPixels
        self.lookKind = lookKind
        self.look = look
        self.isStylized = isStylized
        self.pens = pens
        self.capsules = capsules
    }

    /// Gathers the frame from a model after `FigureStageModel.frame`.
    public init(model: FigureStageModel, output: StageFrameOutput, drawablePx px: CGFloat, knobs: StageKnobs) {
        let scene = model.scene
        self.init(sceneKey: ObjectIdentifier(scene), items: output.items, view: scene.viewMatrix, projection: scene.projectionMatrix,
                  eye: SIMD3<Float>(scene.eye), target: SIMD3<Float>(scene.orbitTarget), orbitRadius: Float(scene.orbitRadius),
                  fieldOfViewDegrees: Float(scene.camera.fieldOfView), objectPixels: model.rects.objectPixels(px: px), lookKind: model.look,
                  look: StudioLook(knobs: knobs), isStylized: knobs.isStylized,
                  pens: OutlinePens.make(look: model.look, ink: model.inkRGBA, px: Float(px), knobs: knobs), capsules: output.capsules)
    }
}

/// The light rig, shadow camera and frame uniforms as pure math.
public enum StudioRig {
    public static let keyDirection = normalize(SIMD3<Float>(-0.55, 0.62, 0.56))
    public static let rimDirection = normalize(SIMD3<Float>(0.35, 0.45, -0.85))
    public static let overheadLight = normalize(SIMD3<Float>(-0.15, 1, 0.12))

    public static func bounds(of items: [DrawItem]) -> (center: SIMD3<Float>, radius: Float, minY: Float) {
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        for item in items {
            for p in item.mesh.mesh.samples {
                let w = StageMath.transform(item.model, p)
                low = pointwiseMin(low, w)
                high = pointwiseMax(high, w)
            }
        }
        guard low.x <= high.x else { return (.zero, 1, 0) }
        return ((low + high) / 2, max(length(high - low) / 2, 1e-4), low.y)
    }

    public static func cameraYaw(view: simd_float4x4) -> Float {
        atan2(view.columns.0.z, view.columns.2.z)
    }

    public static func lightViewProjection(center c: SIMD3<Float>, radius r: Float) -> simd_float4x4 {
        let L = overheadLight
        let up: SIMD3<Float> = abs(L.y) > 0.98 ? SIMD3(0, 0, 1) : SIMD3(0, 1, 0)
        return StageMath.orthographic(halfSize: 2.4 * r, near: 0.5 * r, far: 8 * r)
            * StageMath.lookAt(eye: c + 4 * r * L, target: c, up: up)
    }

    /// `targetSize` is the drawable.
    public static func frameBlock(_ frame: RenderFrame, targetSize: CGSize) -> FrameBlock {
        let look = frame.look
        let W = Float(targetSize.width), H = Float(targetSize.height)
        let fold = StageMath.rectFold(rect: frame.objectPixels, targetWidth: W, targetHeight: H)
        let projection = fold * frame.projection
        let yaw = cameraYaw(view: frame.view)
        let turn = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0))
        let (c, r, minY) = bounds(of: frame.items)

        var out = FrameBlock()
        out.viewProjection = projection * frame.view
        out.lightViewProjection = lightViewProjection(center: c, radius: r)
        out.eye = SIMD4(frame.eye, 1)
        out.key = SIMD4(turn.act(keyDirection), (8 * r - 0.5 * r) * overheadLight.y)
        out.keyColor = SIMD4(SIMD3<Float>(1, 0.97, 0.92) * look.keyIntensity, 0)
        let debug: Float = look.debug == .shadow ? 1 : look.debug == .ambientOcclusion ? 2 : 0
        out.rim = SIMD4(turn.act(rimDirection), debug)
        out.rimColor = SIMD4(SIMD3<Float>(0.78, 0.86, 1) * look.rimIntensity, 0)
        out.environment = SIMD4(cos(yaw), sin(yaw), look.environmentIntensity, look.exposure)
        out.shadow = SIMD4(1.0 / 1024, 0.0015, 0.004 * r, look.shadowSoftness)
        out.ground = SIMD4(minY - 0.004 * r, c.x, c.z, 1.9 * r)
        out.groundColor = SIMD4(0.2, 0.25, 0.36, look.groundShadowOpacity)
        out.occlusion = SIMD4(r * look.occlusionRadius, look.occlusionStrength, look.occlusionStrength > 0 ? 1 : 0, look.debug == .depth ? 1 : 0)
        out.target = SIMD4(frame.target, 0)
        out.grade = SIMD4(look.usesAgX ? 1 : 0, look.lookPower, look.lookSaturation, 0)

        let rectHeight = Float(frame.objectPixels.height)
        let pixelWorld = rectHeight > 0 ? 2 * frame.orbitRadius * tan(frame.fieldOfViewDegrees * .pi / 360) / rectHeight : 1
        out.cutHatch = SIMD4(pixelWorld * 9 * max(1, W / 1600), 0, 0, 0)

        let right = SIMD3(frame.view.columns.0.x, frame.view.columns.1.x, frame.view.columns.2.x)
        let up = SIMD3(frame.view.columns.0.y, frame.view.columns.1.y, frame.view.columns.2.y)
        let forward = -SIMD3(frame.view.columns.0.z, frame.view.columns.1.z, frame.view.columns.2.z)
        out.viewForward = SIMD4(forward, 0)
        let halfW = Float((Int(W) + 1) / 2), halfH = Float((Int(H) + 1) / 2)
        let sx = projection.columns.0.x, sy = projection.columns.1.y
        let ox = fold.columns.3.x, oy = fold.columns.3.y
        func ray(_ px: Float, _ py: Float) -> SIMD3<Float> {
            let ndcX = (px + 0.5) / halfW * 2 - 1, ndcY = 1 - (py + 0.5) / halfH * 2
            return forward + right * ((ndcX - ox) / sx) + up * ((ndcY - oy) / sy)
        }
        let base = ray(0, 0)
        out.rayBase = SIMD4(base, 0)
        out.rayStepX = SIMD4(ray(1, 0) - base, 0)
        out.rayStepY = SIMD4(ray(0, 1) - base, 0)
        return out
    }

    /// The illustrated block. So the key light sits up and to the left, in front, and turns with the camera.
    static func illustratedLight(view: simd_float4x4) -> SIMD3<Float> {
        let right = SIMD3(view.columns.0.x, view.columns.1.x, view.columns.2.x)
        let up = SIMD3(view.columns.0.y, view.columns.1.y, view.columns.2.y)
        let back = SIMD3(view.columns.0.z, view.columns.1.z, view.columns.2.z)
        return normalize(-0.5 * right + 0.85 * up + 0.6 * back)
    }

    public static func illustratedBlock(_ frame: RenderFrame, targetSize: CGSize) -> FrameBlock {
        var out = FrameBlock()
        let fold = StageMath.rectFold(rect: frame.objectPixels, targetWidth: Float(targetSize.width), targetHeight: Float(targetSize.height))
        out.viewProjection = fold * frame.projection * frame.view
        out.eye = SIMD4(frame.eye, 1)
        out.rim = SIMD4(illustratedLight(view: frame.view), 0)
        out.grade = SIMD4(frame.lookKind == .illustrated && frame.isStylized ? 1 : 0, 0, 0, 0)
        return out
    }
}
