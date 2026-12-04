import CoreGraphics
import Foundation
import Metal
import simd

public enum StageRendererError: Error, CustomStringConvertible {
    case shaders(String)
    case resources(String)

    public var description: String {
        switch self {
        case .shaders(let message): return "3D studio shaders did not compile: \(message)"
        case .resources(let message): return "3D renderer could not allocate \(message)"
        }
    }
}

private struct MeshVertexLayout {
    var px: Float, py: Float, pz: Float
    var nx: Float, ny: Float, nz: Float
    var u: Float, v: Float
}

private struct InkBlock { var color: SIMD4<Float>; var halfWidth, seamHalfWidth, seamStrength, seamShade: Float }

private struct CapsuleBlock {
    var a: SIMD2<Float>, b: SIMD2<Float>
    var radius: Float, haloWidth: Float
    var color: SIMD4<Float>, halo: SIMD4<Float>
}

/// One device's pipelines and frame-size textures. Not thread safe; main thread.
public final class StageRenderer {
    public let device: MTLDevice
    public let queue: MTLCommandQueue
    public let studioError: Error?

    // Shared
    private let partVertex: MTLFunction
    private let library: MTLLibrary
    private let illustratedOpaque: MTLRenderPipelineState
    private let idPipeline: MTLRenderPipelineState
    private let inkPipeline: MTLRenderPipelineState
    private let inkAndSeamPipeline: MTLRenderPipelineState
    private let capsulePipeline: MTLRenderPipelineState
    private let depthWriting: MTLDepthStencilState
    private let depthReading: MTLDepthStencilState
    private var meshBuffers: [ObjectIdentifier: (StageMesh, MTLBuffer, MTLBuffer)] = [:]
    private var neighbourTables: [Int: MTLBuffer] = [:]
    private var targets = TargetSet()

    private let studio: StudioPipelines?
    private var environmentBaked: Float?
    private var environment: MTLTexture?
    private var irradiance: MTLTexture?
    private var shadowCaches: [ObjectIdentifier: ShadowCache] = [:]
    private var noOcclusion: MTLTexture?

    public var hasStudio: Bool { studio != nil }

    private struct ShadowCache { var texture: MTLTexture; var inputs: [Float] }

    private struct TargetSet {
        var size: (Int, Int) = (0, 0)
        var multisample: MTLTexture?
        var depth: MTLTexture?
        var solidIDs: MTLTexture?
        var clearIDs: MTLTexture?
        var idDepth: MTLTexture?
        var distance: MTLTexture?
        var distanceDepth: MTLTexture?
        var rawOcclusion: MTLTexture?
        var occlusion: MTLTexture?
    }

    private struct StudioPipelines {
        var opaque: MTLRenderPipelineState
        var solid: MTLRenderPipelineState
        var glass: MTLRenderPipelineState
        var ground: MTLRenderPipelineState
        var shadow: MTLRenderPipelineState
        var shadowCut: MTLRenderPipelineState
        var distance: MTLRenderPipelineState
        var occlusion: MTLRenderPipelineState
        var occlusionBlur: MTLRenderPipelineState
        var bakeRadiance: MTLComputePipelineState
        var bakeIrradiance: MTLComputePipelineState
        var shadowDepth: MTLDepthStencilState
        var cubeSampler: MTLSamplerState
        var shadowSampler: MTLSamplerState
    }

    public init(device: MTLDevice) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else { throw StageRendererError.resources("a command queue") }
        self.queue = queue
        do {
            library = try device.makeLibrary(source: StageShaderSource.all, options: nil)
        } catch {
            throw StageRendererError.shaders(String(describing: error))
        }
        guard let partVertex = library.makeFunction(name: "part_vertex") else { throw StageRendererError.shaders("part_vertex") }
        self.partVertex = partVertex

        let lib = library
        func colorPipeline(_ vertex: String, _ fragment: String, samples: Int, depth: Bool, constants: MTLFunctionConstantValues? = nil,
                           configure: (MTLRenderPipelineColorAttachmentDescriptor) -> Void) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = vertex == "part_vertex" ? partVertex : lib.makeFunction(name: vertex)
            d.fragmentFunction = try constants.map { try lib.makeFunction(name: fragment, constantValues: $0) } ?? lib.makeFunction(name: fragment)
            d.rasterSampleCount = samples
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            if depth { d.depthAttachmentPixelFormat = .depth32Float }
            configure(d.colorAttachments[0])
            return try device.makeRenderPipelineState(descriptor: d)
        }
        // Color src α, 1−src α; alpha 1, 1−src α.
        let straightOver: (MTLRenderPipelineColorAttachmentDescriptor) -> Void = { a in
            a.isBlendingEnabled = true
            a.sourceRGBBlendFactor = .sourceAlpha
            a.destinationRGBBlendFactor = .oneMinusSourceAlpha
            a.sourceAlphaBlendFactor = .one
            a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        let premultipliedOver: (MTLRenderPipelineColorAttachmentDescriptor) -> Void = { a in
            a.isBlendingEnabled = true
            a.sourceRGBBlendFactor = .one
            a.destinationRGBBlendFactor = .oneMinusSourceAlpha
            a.sourceAlphaBlendFactor = .one
            a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        let dualSource: (MTLRenderPipelineColorAttachmentDescriptor) -> Void = { a in
            a.isBlendingEnabled = true
            a.sourceRGBBlendFactor = .one
            a.destinationRGBBlendFactor = .source1Color
            a.sourceAlphaBlendFactor = .one
            a.destinationAlphaBlendFactor = .source1Alpha
        }
        do {
            illustratedOpaque = try colorPipeline("part_vertex", "illustrated_fragment", samples: 4, depth: true, configure: straightOver)
            inkPipeline = try colorPipeline("fullscreen_vertex", "ink_fragment", samples: 1, depth: false, configure: premultipliedOver)
            inkAndSeamPipeline = try colorPipeline("fullscreen_vertex", "ink_and_seam_fragment", samples: 1, depth: false, configure: dualSource)
            capsulePipeline = try colorPipeline("capsule_vertex", "capsule_fragment", samples: 1, depth: false, configure: premultipliedOver)

            let idDescriptor = MTLRenderPipelineDescriptor()
            idDescriptor.vertexFunction = partVertex
            idDescriptor.fragmentFunction = lib.makeFunction(name: "id_fragment")
            idDescriptor.colorAttachments[0].pixelFormat = .r32Uint
            idDescriptor.depthAttachmentPixelFormat = .depth32Float
            idPipeline = try device.makeRenderPipelineState(descriptor: idDescriptor)
        } catch {
            throw StageRendererError.shaders(String(describing: error))
        }

        let writing = MTLDepthStencilDescriptor()
        writing.depthCompareFunction = .less
        writing.isDepthWriteEnabled = true
        let reading = MTLDepthStencilDescriptor()
        reading.depthCompareFunction = .less
        reading.isDepthWriteEnabled = false
        guard let w = device.makeDepthStencilState(descriptor: writing), let r = device.makeDepthStencilState(descriptor: reading) else {
            throw StageRendererError.resources("depth states")
        }
        depthWriting = w
        depthReading = r

        // A studio failure leaves the illustrated path usable.
        do {
            func constant(_ on: Bool) -> MTLFunctionConstantValues {
                let values = MTLFunctionConstantValues()
                var flag = on
                values.setConstantValue(&flag, type: .bool, index: 0)
                return values
            }
            let opaque = try colorPipeline("part_vertex", "studio_fragment", samples: 4, depth: true, constants: constant(true), configure: straightOver)
            let solid = try colorPipeline("part_vertex", "studio_fragment", samples: 4, depth: true, constants: constant(false), configure: straightOver)
            let glass = try colorPipeline("part_vertex", "studio_fragment", samples: 4, depth: true, constants: constant(true), configure: straightOver)
            let ground = try colorPipeline("ground_vertex", "ground_fragment", samples: 4, depth: true, configure: straightOver)

            func depthOnly(_ fragment: String?) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = lib.makeFunction(name: "shadow_vertex")
                d.fragmentFunction = fragment.flatMap { lib.makeFunction(name: $0) }
                d.depthAttachmentPixelFormat = .depth32Float
                return try device.makeRenderPipelineState(descriptor: d)
            }
            func single(_ format: MTLPixelFormat, _ vertex: MTLFunction?, _ fragment: String, depth: Bool) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = vertex
                d.fragmentFunction = lib.makeFunction(name: fragment)
                d.colorAttachments[0].pixelFormat = format
                if depth { d.depthAttachmentPixelFormat = .depth32Float }
                return try device.makeRenderPipelineState(descriptor: d)
            }
            let fullscreen = lib.makeFunction(name: "fullscreen_vertex")
            guard let radianceFn = lib.makeFunction(name: "bake_radiance"), let irradianceFn = lib.makeFunction(name: "bake_irradiance"),
                  let shadowDepth = device.makeDepthStencilState(descriptor: writing) else {
                throw StageRendererError.shaders("bake functions")
            }
            let cube = MTLSamplerDescriptor()
            cube.minFilter = .linear
            cube.magFilter = .linear
            cube.mipFilter = .linear
            let compare = MTLSamplerDescriptor()
            compare.minFilter = .linear
            compare.magFilter = .linear
            compare.compareFunction = .lessEqual
            guard let cubeSampler = device.makeSamplerState(descriptor: cube), let shadowSampler = device.makeSamplerState(descriptor: compare) else {
                throw StageRendererError.resources("samplers")
            }
            studio = StudioPipelines(
                opaque: opaque, solid: solid, glass: glass, ground: ground,
                shadow: try depthOnly(nil), shadowCut: try depthOnly("shadow_cut_fragment"),
                distance: try single(.r32Float, partVertex, "distance_fragment", depth: true),
                occlusion: try single(.r16Float, fullscreen, "occlusion_fragment", depth: false),
                occlusionBlur: try single(.r16Float, fullscreen, "occlusion_blur_fragment", depth: false),
                bakeRadiance: try device.makeComputePipelineState(function: radianceFn),
                bakeIrradiance: try device.makeComputePipelineState(function: irradianceFn),
                shadowDepth: shadowDepth, cubeSampler: cubeSampler, shadowSampler: shadowSampler)
            studioError = nil
        } catch {
            studio = nil
            studioError = error
        }
    }

    public func forget(sceneKey: ObjectIdentifier) { shadowCaches[sceneKey] = nil }

    // MARK: Encode a frame

    /// Draws the frame into `target` (BGRA8). Studio falls back to the illustrated pipeline when its shaders failed,
    /// keeping the frame's own outline pens.
    public func encode(_ frame: RenderFrame, into target: MTLTexture, commandBuffer: MTLCommandBuffer) throws {
        try ensureTargets(width: target.width, height: target.height)
        let size = CGSize(width: target.width, height: target.height)
        let (opaque, transparent) = FigureScene.split(frame.items)
        var block: FrameBlock
        if frame.lookKind == .studio, let studio {
            block = StudioRig.frameBlock(frame, targetSize: size)
            try encodeStudio(frame, block: &block, opaque: opaque, transparent: transparent, studio: studio, target: target, commandBuffer: commandBuffer)
        } else {
            block = StudioRig.illustratedBlock(frame, targetSize: size)
            encodeIllustrated(block: block, opaque: opaque, transparent: transparent, target: target, commandBuffer: commandBuffer)
        }
        if frame.pens.width > 0, !frame.items.isEmpty {
            encodeOutline(pens: frame.pens, block: block, opaque: opaque, transparent: transparent, target: target, commandBuffer: commandBuffer)
        }
        encodeCapsules(frame.capsules, target: target, commandBuffer: commandBuffer)
    }

    private func mainPass(target: MTLTexture) -> MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = targets.multisample
        pass.colorAttachments[0].resolveTexture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = targets.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        return pass
    }

    private func encodeIllustrated(block: FrameBlock, opaque: [DrawItem], transparent: [DrawItem], target: MTLTexture, commandBuffer: MTLCommandBuffer) {
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: mainPass(target: target)) else { return }
        encoder.label = "illustrated"
        encoder.setFrontFacing(.counterClockwise)
        var frame = block
        encoder.setVertexBytes(&frame, length: MemoryLayout<FrameBlock>.stride, index: 1)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameBlock>.stride, index: 1)
        encoder.setRenderPipelineState(illustratedOpaque)
        encoder.setDepthStencilState(depthWriting)
        for item in opaque { draw(item, encoder, cull: Self.cull(for: item)) }
        encoder.setDepthStencilState(depthReading)
        drawTransparent(transparent, encoder)
        encoder.endEncoding()
    }

    private func drawTransparent(_ items: [DrawItem], _ encoder: MTLRenderCommandEncoder) {
        for item in items {
            if item.material.isDoubleSided {
                draw(item, encoder, cull: .front)
                draw(item, encoder, cull: .back)
            } else {
                draw(item, encoder, cull: Self.cull(for: item))
            }
        }
    }

    /// Back faces go unless the material is double-sided or cut.
    static func cull(for item: DrawItem) -> MTLCullMode {
        let m = item.material
        return m.isDoubleSided || length_squared(SIMD3(m.cutPlane.x, m.cutPlane.y, m.cutPlane.z)) > 0.25 ? .none : .back
    }

    private func draw(_ item: DrawItem, _ encoder: MTLRenderCommandEncoder, cull: MTLCullMode) {
        guard let (vertices, indices) = buffers(for: item.mesh) else { return }
        var part = PartBlock(item: item)
        encoder.setCullMode(cull)
        encoder.setVertexBuffer(vertices, offset: 0, index: 0)
        encoder.setVertexBytes(&part, length: MemoryLayout<PartBlock>.stride, index: 2)
        encoder.setFragmentBytes(&part, length: MemoryLayout<PartBlock>.stride, index: 2)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: item.mesh.mesh.indices.count, indexType: .uint32, indexBuffer: indices, indexBufferOffset: 0)
    }

    private func encodeStudio(_ frame: RenderFrame, block: inout FrameBlock, opaque: [DrawItem], transparent: [DrawItem], studio: StudioPipelines,
                              target: MTLTexture, commandBuffer: MTLCommandBuffer) throws {
        try bakeEnvironment(room: frame.look.roomLevel, studio: studio, commandBuffer: commandBuffer)
        let shadow = try shadowTexture(frame, block: &block, opaque: opaque + transparent, studio: studio, commandBuffer: commandBuffer)

        var occlusion = try noOcclusionTexture()
        if block.occlusion.z > 0.5, !opaque.isEmpty {
            encodeDistance(block: &block, opaque: opaque, studio: studio, commandBuffer: commandBuffer)
            encodeOcclusion(block: &block, studio: studio, commandBuffer: commandBuffer)
            if let done = targets.occlusion { occlusion = done }
        } else if let distance = targets.distance {
            // Nothing to read: a cleared distance target reads as no surface.
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = distance
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            commandBuffer.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
        }

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: mainPass(target: target)) else { return }
        encoder.label = "studio"
        encoder.setFrontFacing(.counterClockwise)
        encoder.setVertexBytes(&block, length: MemoryLayout<FrameBlock>.stride, index: 1)
        encoder.setFragmentBytes(&block, length: MemoryLayout<FrameBlock>.stride, index: 1)
        encoder.setFragmentTexture(shadow, index: 0)
        encoder.setFragmentTexture(environment, index: 1)
        encoder.setFragmentTexture(irradiance, index: 2)
        encoder.setFragmentTexture(occlusion, index: 3)
        encoder.setFragmentTexture(targets.distance, index: 4)
        encoder.setFragmentSamplerState(studio.cubeSampler, index: 0)
        encoder.setFragmentSamplerState(studio.shadowSampler, index: 1)
        encoder.setDepthStencilState(depthWriting)
        for item in opaque {
            let isCut = length_squared(SIMD3(item.material.cutPlane.x, item.material.cutPlane.y, item.material.cutPlane.z)) > 0.25
            encoder.setRenderPipelineState(isCut ? studio.opaque : studio.solid)
            draw(item, encoder, cull: Self.cull(for: item))
        }
        if frame.look.groundShadowOpacity > 0, !frame.items.isEmpty {
            encoder.setRenderPipelineState(studio.ground)
            encoder.setDepthStencilState(depthReading)
            encoder.setCullMode(.none)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.setRenderPipelineState(studio.glass)
        encoder.setDepthStencilState(depthReading)
        drawTransparent(transparent, encoder)
        encoder.endEncoding()
    }

    private func bakeEnvironment(room: Float, studio: StudioPipelines, commandBuffer: MTLCommandBuffer) throws {
        guard environmentBaked != room else { return }
        func cube(size: Int, mips: Int) throws -> MTLTexture {
            let d = MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: .rgba16Float, size: size, mipmapped: mips > 1)
            d.mipmapLevelCount = mips
            d.usage = [.shaderRead, .shaderWrite]
            d.storageMode = .private
            guard let t = device.makeTexture(descriptor: d) else { throw StageRendererError.resources("environment cubes") }
            return t
        }
        let radiance = try cube(size: 128, mips: 7), diffuse = try cube(size: 16, mips: 1)
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else { return }
        var level = room
        for mip in 0..<7 {
            guard let view = radiance.makeTextureView(pixelFormat: .rgba16Float, textureType: .typeCube, levels: mip..<(mip + 1), slices: 0..<6) else { continue }
            var roughness = Float(mip) / 6
            encoder.setComputePipelineState(studio.bakeRadiance)
            encoder.setTexture(view, index: 0)
            encoder.setBytes(&roughness, length: 4, index: 0)
            encoder.setBytes(&level, length: 4, index: 1)
            dispatch(encoder, size: 128 >> mip)
        }
        encoder.setComputePipelineState(studio.bakeIrradiance)
        encoder.setTexture(diffuse, index: 0)
        encoder.setBytes(&level, length: 4, index: 1)
        dispatch(encoder, size: 16)
        encoder.endEncoding()
        environment = radiance
        irradiance = diffuse
        environmentBaked = room
    }

    private func dispatch(_ encoder: MTLComputeCommandEncoder, size: Int) {
        let group = min(8, size)
        encoder.dispatchThreadgroups(MTLSize(width: (size + group - 1) / group, height: (size + group - 1) / group, depth: 6),
                                     threadsPerThreadgroup: MTLSize(width: group, height: group, depth: 1))
    }

    private func shadowTexture(_ frame: RenderFrame, block: inout FrameBlock, opaque items: [DrawItem], studio: StudioPipelines, commandBuffer: MTLCommandBuffer) throws -> MTLTexture {
        // What the map was drawn from: the light and every part's pose.
        var inputs: [Float] = []
        func add(_ m: simd_float4x4) {
            for c in [m.columns.0, m.columns.1, m.columns.2, m.columns.3] { inputs += [c.x, c.y, c.z, c.w] }
        }
        add(block.lightViewProjection)
        for item in items {
            add(item.model)
            inputs.append(Float(bitPattern: UInt32(truncatingIfNeeded: ObjectIdentifier(item.mesh).hashValue)))
            inputs += [item.material.cutPlane.x, item.material.cutPlane.y, item.material.cutPlane.z, item.material.cutPlane.w]
        }
        if let cached = shadowCaches[frame.sceneKey], cached.inputs == inputs { return cached.texture }

        let texture: MTLTexture
        if let cached = shadowCaches[frame.sceneKey] {
            texture = cached.texture
        } else {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: 1024, height: 1024, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            guard let made = device.makeTexture(descriptor: d) else { throw StageRendererError.resources("a shadow map") }
            texture = made
        }
        let pass = MTLRenderPassDescriptor()
        pass.depthAttachment.texture = texture
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return texture }
        encoder.label = "shadow"
        encoder.setFrontFacing(.counterClockwise)
        encoder.setDepthStencilState(studio.shadowDepth)
        encoder.setDepthBias(1.5, slopeScale: 2.5, clamp: 0.01)
        encoder.setVertexBytes(&block, length: MemoryLayout<FrameBlock>.stride, index: 1)
        for item in items {
            let isCut = length_squared(SIMD3(item.material.cutPlane.x, item.material.cutPlane.y, item.material.cutPlane.z)) > 0.25
            encoder.setRenderPipelineState(isCut ? studio.shadowCut : studio.shadow)
            draw(item, encoder, cull: Self.cull(for: item))
        }
        encoder.endEncoding()
        shadowCaches[frame.sceneKey] = ShadowCache(texture: texture, inputs: inputs)
        return texture
    }

    private func encodeDistance(block: inout FrameBlock, opaque: [DrawItem], studio: StudioPipelines, commandBuffer: MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = targets.distance
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = targets.distanceDepth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "distance"
        encoder.setFrontFacing(.counterClockwise)
        encoder.setRenderPipelineState(studio.distance)
        encoder.setDepthStencilState(depthWriting)
        encoder.setVertexBytes(&block, length: MemoryLayout<FrameBlock>.stride, index: 1)
        encoder.setFragmentBytes(&block, length: MemoryLayout<FrameBlock>.stride, index: 1)
        for item in opaque { draw(item, encoder, cull: Self.cull(for: item)) }
        encoder.endEncoding()
    }

    private func encodeOcclusion(block: inout FrameBlock, studio: StudioPipelines, commandBuffer: MTLCommandBuffer) {
        func pass(_ texture: MTLTexture?) -> MTLRenderPassDescriptor {
            let p = MTLRenderPassDescriptor()
            p.colorAttachments[0].texture = texture
            p.colorAttachments[0].loadAction = .dontCare
            p.colorAttachments[0].storeAction = .store
            return p
        }
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass(targets.rawOcclusion)) {
            encoder.label = "occlusion"
            encoder.setRenderPipelineState(studio.occlusion)
            encoder.setFragmentBytes(&block, length: MemoryLayout<FrameBlock>.stride, index: 1)
            encoder.setFragmentTexture(targets.distance, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass(targets.occlusion)) {
            encoder.label = "occlusion blur"
            encoder.setRenderPipelineState(studio.occlusionBlur)
            encoder.setFragmentBytes(&block, length: MemoryLayout<FrameBlock>.stride, index: 1)
            encoder.setFragmentTexture(targets.rawOcclusion, index: 0)
            encoder.setFragmentTexture(targets.distance, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
    }

    private func noOcclusionTexture() throws -> MTLTexture {
        if let noOcclusion { return noOcclusion }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: 1, height: 1, mipmapped: false)
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let t = device.makeTexture(descriptor: d) else { throw StageRendererError.resources("the occlusion default") }
        var one: UInt16 = 0x3C00   // 1.0 as a half float
        t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &one, bytesPerRow: 2)
        noOcclusion = t
        return t
    }

    // MARK: Ids and outline

    private func encodeIDs(block: FrameBlock, opaque: [DrawItem], transparent: [DrawItem], commandBuffer: MTLCommandBuffer) {
        var frame = block
        func pass(_ color: MTLTexture?, clearDepth: Bool) -> MTLRenderPassDescriptor {
            let p = MTLRenderPassDescriptor()
            p.colorAttachments[0].texture = color
            p.colorAttachments[0].loadAction = .clear
            p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
            p.colorAttachments[0].storeAction = .store
            p.depthAttachment.texture = targets.idDepth
            p.depthAttachment.loadAction = clearDepth ? .clear : .load
            p.depthAttachment.clearDepth = 1
            p.depthAttachment.storeAction = .store
            return p
        }
        func run(_ items: [DrawItem], _ encoder: MTLRenderCommandEncoder, depth: MTLDepthStencilState) {
            encoder.setFrontFacing(.counterClockwise)
            encoder.setRenderPipelineState(idPipeline)
            encoder.setDepthStencilState(depth)
            encoder.setVertexBytes(&frame, length: MemoryLayout<FrameBlock>.stride, index: 1)
            for item in items {
                var identifier = item.identifier
                encoder.setFragmentBytes(&identifier, length: 4, index: 3)
                draw(item, encoder, cull: Self.cull(for: item))
            }
            encoder.endEncoding()
        }
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass(targets.solidIDs, clearDepth: true)) {
            encoder.label = "ids"
            run(opaque, encoder, depth: depthWriting)
        }
        if !transparent.isEmpty, let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass(targets.clearIDs, clearDepth: false)) {
            encoder.label = "clear ids"
            run(transparent, encoder, depth: depthWriting)
        }
    }

    private func encodeOutline(pens: OutlinePens, block: FrameBlock, opaque: [DrawItem], transparent: [DrawItem], target: MTLTexture, commandBuffer: MTLCommandBuffer) {
        encodeIDs(block: block, opaque: opaque, transparent: transparent, commandBuffer: commandBuffer)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .load
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass),
              let table = neighbourTable(reach: pens.neighbourReach) else { return }
        encoder.label = "ink"
        encoder.setRenderPipelineState(pens.seamShade != nil ? inkAndSeamPipeline : inkPipeline)
        let i = pens.ink
        var ink = InkBlock(color: SIMD4(i.x * i.w, i.y * i.w, i.z * i.w, i.w), halfWidth: pens.halfWidth, seamHalfWidth: pens.seamHalfWidth,
                           seamStrength: pens.seamStrength, seamShade: pens.seamShade ?? 1)
        encoder.setFragmentBytes(&ink, length: MemoryLayout<InkBlock>.stride, index: 0)
        encoder.setFragmentBuffer(table.0, offset: 0, index: 1)
        var count = UInt32(table.1)
        encoder.setFragmentBytes(&count, length: 4, index: 2)
        var hasClear: UInt32 = transparent.isEmpty ? 0 : 1
        encoder.setFragmentBytes(&hasClear, length: 4, index: 3)
        encoder.setFragmentTexture(targets.solidIDs, index: 0)
        encoder.setFragmentTexture(targets.clearIDs, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    private func neighbourTable(reach: Int) -> (MTLBuffer, Int)? {
        let table = OutlinePens.neighbours(reach: reach)
        if let existing = neighbourTables[reach] { return (existing, table.count) }
        guard let buffer = device.makeBuffer(bytes: table, length: table.count * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared) else { return nil }
        neighbourTables[reach] = buffer
        return (buffer, table.count)
    }

    private func encodeCapsules(_ capsules: [StageCapsule], target: MTLTexture, commandBuffer: MTLCommandBuffer) {
        guard !capsules.isEmpty else { return }
        let blocks = capsules.map { CapsuleBlock(a: $0.a, b: $0.b, radius: $0.radius, haloWidth: $0.haloWidth, color: $0.color, halo: $0.halo) }
        guard let buffer = device.makeBuffer(bytes: blocks, length: blocks.count * MemoryLayout<CapsuleBlock>.stride, options: .storageModeShared) else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .load
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "leaders and dots"
        encoder.setRenderPipelineState(capsulePipeline)
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        var size = SIMD2<Float>(Float(target.width), Float(target.height))
        encoder.setVertexBytes(&size, length: 8, index: 1)
        encoder.setFragmentBuffer(buffer, offset: 0, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: blocks.count)
        encoder.endEncoding()
    }

    // MARK: Pick

    /// The part under a drawable pixel, first of the points that hits. Synchronous; called from a click. Ids ignore the
    /// high bit a cut's inside sets.
    public func pick(frame: RenderFrame, targetWidth: Int, targetHeight: Int, pixels: [CGPoint]) throws -> UInt32? {
        try pickEach(frame: frame, targetWidth: targetWidth, targetHeight: targetHeight, pixels: pixels).lazy.compactMap { $0 }.first
    }

    /// One id or nil per pixel.
    public func pickEach(frame: RenderFrame, targetWidth: Int, targetHeight: Int, pixels: [CGPoint]) throws -> [UInt32?] {
        try ensureTargets(width: targetWidth, height: targetHeight)
        let size = CGSize(width: targetWidth, height: targetHeight)
        let block = frame.lookKind == .studio && studio != nil ? StudioRig.frameBlock(frame, targetSize: size) : StudioRig.illustratedBlock(frame, targetSize: size)
        let (opaque, transparent) = FigureScene.split(frame.items)
        guard let commands = queue.makeCommandBuffer(),
              let readback = device.makeBuffer(length: max(1, pixels.count) * 8, options: .storageModeShared) else { return pixels.map { _ in nil } }
        encodeIDs(block: block, opaque: opaque, transparent: transparent, commandBuffer: commands)
        guard let blit = commands.makeBlitCommandEncoder(), let solid = targets.solidIDs, let clear = targets.clearIDs else { return pixels.map { _ in nil } }
        for (i, p) in pixels.enumerated() {
            let x = min(targetWidth - 1, max(0, Int(p.x))), y = min(targetHeight - 1, max(0, Int(p.y)))
            for (slot, texture) in [solid, clear].enumerated() where slot == 0 || !transparent.isEmpty {
                blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: x, y: y, z: 0),
                          sourceSize: MTLSize(width: 1, height: 1, depth: 1), to: readback, destinationOffset: i * 8 + slot * 4,
                          destinationBytesPerRow: 4, destinationBytesPerImage: 4)
            }
        }
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        let values = readback.contents().bindMemory(to: UInt32.self, capacity: pixels.count * 2)
        return pixels.indices.map { i in
            // Glass sits in front of what it covers, so it is read first.
            let glassID = values[i * 2 + 1] & 0x7FFF_FFFF, solidID = values[i * 2] & 0x7FFF_FFFF
            return glassID != 0 ? glassID : solidID != 0 ? solidID : nil
        }
    }

    // MARK: Resources

    private func buffers(for mesh: StageMesh) -> (MTLBuffer, MTLBuffer)? {
        let key = ObjectIdentifier(mesh)
        if let found = meshBuffers[key] { return (found.1, found.2) }
        let m = mesh.mesh
        guard !m.positions.isEmpty, !m.indices.isEmpty else { return nil }
        var vertices = [MeshVertexLayout]()
        vertices.reserveCapacity(m.positions.count)
        for i in m.positions.indices {
            let p = m.positions[i]
            let n = i < m.normals.count ? m.normals[i] : .zero
            let uv = m.uvs.flatMap { i < $0.count ? $0[i] : nil } ?? .zero
            vertices.append(MeshVertexLayout(px: p.x, py: p.y, pz: p.z, nx: n.x, ny: n.y, nz: n.z, u: uv.x, v: uv.y))
        }
        guard let vb = device.makeBuffer(bytes: vertices, length: vertices.count * MemoryLayout<MeshVertexLayout>.stride, options: .storageModeShared),
              let ib = device.makeBuffer(bytes: m.indices, length: m.indices.count * 4, options: .storageModeShared) else { return nil }
        meshBuffers[key] = (mesh, vb, ib)
        return (vb, ib)
    }

    private func ensureTargets(width: Int, height: Int) throws {
        guard targets.size != (width, height) else { return }
        func make(_ format: MTLPixelFormat, _ w: Int, _ h: Int, samples: Int = 1, usage: MTLTextureUsage) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            d.usage = usage
            d.storageMode = .private
            if samples > 1 {
                d.textureType = .type2DMultisample
                d.sampleCount = samples
            }
            guard let t = device.makeTexture(descriptor: d) else { throw StageRendererError.resources("\(w)x\(h) targets") }
            return t
        }
        var next = TargetSet()
        next.size = (width, height)
        next.multisample = try make(.bgra8Unorm, width, height, samples: 4, usage: .renderTarget)
        next.depth = try make(.depth32Float, width, height, samples: 4, usage: .renderTarget)
        next.solidIDs = try make(.r32Uint, width, height, usage: [.renderTarget, .shaderRead])
        next.clearIDs = try make(.r32Uint, width, height, usage: [.renderTarget, .shaderRead])
        next.idDepth = try make(.depth32Float, width, height, usage: .renderTarget)
        let halfW = (width + 1) / 2, halfH = (height + 1) / 2
        next.distance = try make(.r32Float, halfW, halfH, usage: [.renderTarget, .shaderRead])
        next.distanceDepth = try make(.depth32Float, halfW, halfH, usage: .renderTarget)
        next.rawOcclusion = try make(.r16Float, halfW, halfH, usage: [.renderTarget, .shaderRead])
        next.occlusion = try make(.r16Float, halfW, halfH, usage: [.renderTarget, .shaderRead])
        targets = next
    }
}
