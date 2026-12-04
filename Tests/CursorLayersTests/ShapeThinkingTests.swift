import AppKit
import CursorMotionKit
import SwiftUI
import Testing

@testable import CursorLayers

@MainActor @Suite struct ShapeThinkingTests {
    private func size(_ style: CursorShapeStyle, scale: Double) -> CGSize {
        let renderer = ImageRenderer(content: CursorShapeThinking(style: style, tint: .blue, scale: scale))
        return renderer.nsImage?.size ?? .zero
    }

    /// Every shape's animation draws, and grows with the cursor's size (the classic dots did not, before).
    @Test func everyAnimationDrawsAndFollowsTheCursorSize() {
        for style in CursorShapeStyle.allCases {
            let small = size(style, scale: 0.6), large = size(style, scale: 1.4)
            #expect(small.width > 0, "\(style) drew nothing")
            #expect(large.width > small.width * 2, "\(style) did not grow with the cursor")
        }
    }
}
