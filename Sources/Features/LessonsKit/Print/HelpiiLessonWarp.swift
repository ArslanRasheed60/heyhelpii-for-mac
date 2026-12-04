import CoreGraphics
import Metal
import MetalKit
import QuartzCore
import simd

/// The uniforms the warp shader takes, one set per draw. The layout must match `lessonWarpShaderSource`. 80 bytes.
public struct LessonWarpUniforms: Sendable, Equatable {
    public var target: SIMD4<Float>
    public var photo: SIMD4<Float>
    public var paper: SIMD4<Float>
    public var focus: SIMD2<Float>
    public var progress: Float
    public var columns: Float
    public var rows: Float
    public var shadowAlpha: Float
    public var shadowDrop: Float
    public var padding: Float = 0

    public static let columnCount: Float = 56
    public static let rowCount: Float = 36
    public static let verticesPerPass = 12_096

    /// (drop, alpha) of the three shadow passes under the picture, near and dark to far and faint.
    public static let shadowPasses: [(drop: Float, alpha: Float)] = [(0.003, 0.07), (0.007, 0.055), (0.012, 0.04)]

    /// Every pass in draw order: shadows first, the picture last.
    public static func passes(progress: Float, target: CGRect, photo: CGRect, paper: CGColor) -> [LessonWarpUniforms] {
        let components = paper.components ?? [1, 1, 1, 1]
        let paperColor = SIMD4<Float>(Float(components[0]), Float(components[1]), Float(components[2]), 1)
        func uniforms(alpha: Float, drop: Float) -> LessonWarpUniforms {
            LessonWarpUniforms(
                target: SIMD4(Float(target.minX), Float(target.minY), Float(target.width), Float(target.height)),
                photo: SIMD4(Float(photo.minX), Float(photo.minY), Float(photo.width), Float(photo.height)),
                paper: paperColor,
                focus: SIMD2(Float(target.midX), Float(target.midY)),
                progress: progress,
                columns: columnCount,
                rows: rowCount,
                shadowAlpha: alpha,
                shadowDrop: drop
            )
        }
        return shadowPasses.map { uniforms(alpha: $0.alpha, drop: $0.drop) } + [uniforms(alpha: 0, drop: 0)]
    }

    /// The target as fractions of the screen, the photo as fractions of the card, as `print` computes them.
    public static func normalizedRects(placement: LessonPrintPlacement, layout: LessonPrintLayout) -> (target: CGRect, photo: CGRect) {
        let screen = placement.screenSize
        let card = placement.cardFrame
        let target = CGRect(
            x: card.minX / screen.width,
            y: card.minY / screen.height,
            width: card.width / screen.width,
            height: card.height / screen.height
        )
        let size = layout.cardSize
        let photo = CGRect(
            x: layout.photoRect.minX / size.width,
            y: layout.photoRect.minY / size.height,
            width: layout.photoRect.width / size.width,
            height: layout.photoRect.height / size.height
        )
        return (target, photo)
    }
}

/// The screen as a sheet pulled down into the polaroid: a grid of quads, independently written from the description.
/// Far parts of the sheet start later and bow toward the card on the way, a soft shadow falls away beneath it, and a
/// paper frame grows in around the picture as it lands.
public let lessonWarpShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct SheetUniforms {
    float4 cardRect;
    float4 photoInCard;
    float4 paperColor;
    float2 pullPoint;
    float amount;
    float gridColumns;
    float gridRows;
    float shadowOpacity;
    float shadowFall;
    float unused;
};

struct SheetPoint {
    float4 clipPosition [[position]];
    float2 onSheet;
};

static float2 quadCorner(uint index) {
    switch (index) {
        case 0: return float2(0, 0);
        case 1: return float2(1, 0);
        case 2: return float2(0, 1);
        case 3: return float2(1, 0);
        case 4: return float2(1, 1);
        default: return float2(0, 1);
    }
}

vertex SheetPoint lessonWarpVertex(uint vertexIndex [[vertex_id]], constant SheetUniforms &sheet [[buffer(0)]]) {
    uint quadIndex = vertexIndex / 6;
    uint rowLength = uint(sheet.gridColumns);
    float2 gridPoint = float2(float(quadIndex % rowLength), float(quadIndex / rowLength)) + quadCorner(vertexIndex % 6);
    float2 onSheet = gridPoint / float2(sheet.gridColumns, sheet.gridRows);

    float reach = length(onSheet - sheet.pullPoint);
    float lateStart = 0.28 * saturate(reach / 1.15);
    float local = saturate((sheet.amount - lateStart) / (1.0 - lateStart));
    float travel = smoothstep(0.0, 1.0, local);

    float2 inCard = sheet.cardRect.xy + onSheet * sheet.cardRect.zw;
    float2 place = mix(onSheet, inCard, travel);
    place += (sheet.pullPoint - place) * sin(M_PI_F * travel) * 0.15 * reach;
    place.y -= sheet.shadowFall * smoothstep(0.0, 0.45, sheet.amount);

    SheetPoint point;
    point.clipPosition = float4(place * 2.0 - 1.0, 0.0, 1.0);
    point.onSheet = onSheet;
    return point;
}

fragment float4 lessonWarpFragment(SheetPoint point [[stage_in]], constant SheetUniforms &sheet [[buffer(0)]], texture2d<float> picture [[texture(0)]]) {
    if (sheet.shadowOpacity > 0.0) {
        return float4(0.0, 0.0, 0.0, sheet.shadowOpacity);
    }
    constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);

    float framing = smoothstep(0.3, 0.92, sheet.amount);
    float4 window = mix(float4(0.0, 0.0, 1.0, 1.0), sheet.photoInCard, framing);
    float2 inWindow = (point.onSheet - window.xy) / window.zw;
    float4 sampled = picture.sample(smooth, float2(inWindow.x, 1.0 - inWindow.y));
    if (framing <= 0.0) {
        return sampled;
    }
    float2 toEdge = min(inWindow, 1.0 - inWindow) / max(fwidth(inWindow), float2(1e-5));
    float coverage = saturate(min(toEdge.x, toEdge.y) + 0.5);
    return mix(sheet.paperColor, sampled, coverage);
}
"""

/// Metal side of the warp: one picture, one pipeline, drawn into a layer's next drawable or any texture.
public final class HelpiiLessonWarp {
    public static let pixelFormat = MTLPixelFormat.bgra8Unorm

    public let layer = CAMetalLayer()
    public var target = CGRect.zero
    public var photo = CGRect.zero

    private let texture: any MTLTexture
    private let pipeline: any MTLRenderPipelineState
    private let queue: any MTLCommandQueue

    public enum WarpError: Error {
        case noDevice
        case pipeline(String)
    }

    /// Mipmapped, because the shrinking picture samples down hard. Not sRGB, so colours pass through as captured.
    public static func makePicture(_ image: CGImage, device: any MTLDevice) throws -> any MTLTexture {
        try MTKTextureLoader(device: device).newTexture(cgImage: image, options: [
            .SRGB: false,
            .generateMipmaps: true,
            .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
            .textureStorageMode: NSNumber(value: MTLStorageMode.private.rawValue),
        ])
    }

    /// Throws when Metal can't provide a pipeline. The printer logs `lesson print warp unavailable: ` and flies the
    /// card without a warp.
    public init(picture: CGImage, drawableSize: CGSize, device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()) throws {
        guard let device, let queue = device.makeCommandQueue() else { throw WarpError.noDevice }
        self.queue = queue
        texture = try Self.makePicture(picture, device: device)
        pipeline = try Self.makePipeline(device: device)

        layer.device = device
        layer.pixelFormat = Self.pixelFormat
        layer.isOpaque = false
        layer.framebufferOnly = true
        layer.drawableSize = drawableSize
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    }

    public static func makePipeline(device: any MTLDevice) throws -> any MTLRenderPipelineState {
        let library = try device.makeLibrary(source: lessonWarpShaderSource, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "lessonWarpVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "lessonWarpFragment")
        guard descriptor.vertexFunction != nil, descriptor.fragmentFunction != nil else {
            throw WarpError.pipeline("missing warp functions")
        }
        let color = descriptor.colorAttachments[0]
        color?.pixelFormat = pixelFormat
        color?.isBlendingEnabled = true
        color?.sourceRGBBlendFactor = .one
        color?.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color?.sourceAlphaBlendFactor = .one
        color?.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    /// Draws a frame and presents it. Skips silently when no drawable is free.
    public func render(progress: Float) {
        guard let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return }
        encode(progress: progress, into: drawable.texture, commandBuffer: buffer)
        buffer.present(drawable)
        buffer.commit()
    }

    /// Clears, then draws the three shadow passes and the picture into `texture`.
    public func encode(progress: Float, into target: any MTLTexture, commandBuffer: any MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(texture, index: 0)
        for var uniforms in LessonWarpUniforms.passes(progress: progress, target: self.target, photo: photo, paper: LessonPrintImages.paperColor) {
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<LessonWarpUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<LessonWarpUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: LessonWarpUniforms.verticesPerPass)
        }
        encoder.endEncoding()
    }
}
