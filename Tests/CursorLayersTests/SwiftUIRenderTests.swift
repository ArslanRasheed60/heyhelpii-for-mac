import AppKit
import CursorMotionKit
import SwiftUI
import Testing

@testable import CursorLayers

/// Offscreen with `ImageRenderer`, which opens no window. It cannot render `NSViewRepresentable`s, so only plain
/// SwiftUI pieces are covered here.
@Suite @MainActor struct SwiftUIRenderTests {
    private func pixel(_ image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        var data = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return (data[0], data[1], data[2], data[3])
    }

    @Test func triangleFillDrawsTheTintInsideItsFrameOnly() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let renderer = ImageRenderer(content: CursorTriangleFill(tint: .red))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        #expect(image.width == 32)
        #expect(image.height == 32)
        let centre = pixel(image, x: 16, y: 16)
        #expect(centre.a == 255)
        #expect(centre.r == 255)
        #expect(abs(Int(centre.g) - 76) <= 1)  // #FF4C4C
        #expect(pixel(image, x: 1, y: 1).a == 0)
        #expect(pixel(image, x: 30, y: 1).a == 0)
    }

    @Test func messageBubbleRendersAtItsLaidOutSize() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let text = "hello there"
        let view = CursorMessageBubbleView(
            text: text, tint: .blue, style: .streamed, reduceMotion: true, onSizeChange: { _ in })
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        let size = BubbleTextLayout(text: text).bubbleSize(verticalPadding: 4)
        #expect(CGFloat(image.width) >= size.width)
        #expect(CGFloat(image.height) >= size.height)
    }

    @Test func stopIconIsSevenPoints() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let renderer = ImageRenderer(
            content: RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(OverlayCursorColorChoice.blue.color)
                .frame(width: WaveformBarsGeometry.stopIconSide, height: WaveformBarsGeometry.stopIconSide))
        renderer.scale = 1
        #expect(try #require(renderer.cgImage).width == 7)
    }
}
