import CoreGraphics
import CursorMotionKit
import Foundation
import QuartzCore
import SwiftUI
import Testing

@testable import CursorLayers

private typealias G = GuidedTargetGeometry

@Suite struct GuidedTargetGeometryTests {
    @Test func elementFrameExpandsByFiveWithAContinuousCorner() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let g = G(elementFrame: CGRect(x: 10, y: 10, width: 100, height: 40), radius: 0)
        #expect(g.size == CGSize(width: 110, height: 50))
        #expect(g.cornerRadius == 12)
        #expect(g.cornerStyle == .continuous)
        let thin = G(elementFrame: CGRect(x: 0, y: 0, width: 100, height: 4), radius: 0)
        #expect(thin.cornerRadius == 7)  // height 14, halved
    }

    @Test func withoutAFrameItIsACircleOfAtLeast20() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let small = G(elementFrame: nil, radius: 5)
        #expect(small.size == CGSize(width: 20, height: 20))
        #expect(small.cornerRadius == 10)
        #expect(small.cornerStyle == .circular)
        #expect(G(elementFrame: nil, radius: 30).size.width == 60)
    }

    @Test func revealScalesWithFloorAndContainer() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let g = G(elementFrame: CGRect(x: 0, y: 0, width: 90, height: 40), radius: 0)
        #expect(g.revealedSize(progress: 1) == CGSize(width: 100, height: 50))
        #expect(g.revealedSize(progress: 0) == CGSize(width: 4, height: 4))
        #expect(g.revealedSize(progress: 0.5) == CGSize(width: 50, height: 25))
        #expect(g.containerSize(progress: 1) == CGSize(width: 118, height: 68))
        #expect(G.clampedReveal(-1) == 0.001)
        #expect(G.clampedReveal(2) == 1)
    }

    @Test func pulseVisibilityStartsAt082() {
        let scope = LayerTestScope()
        defer { scope.end() }
        #expect(G.pulseVisibility(progress: 0.82) == 0)
        #expect(G.pulseVisibility(progress: 1) == 1)
        #expect(close(G.pulseVisibility(progress: 0.91), 0.5, tolerance: 1e-9))
    }

    @Test func labelRules() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let g = G(elementFrame: CGRect(x: 0, y: 0, width: 90, height: 40), radius: 0)
        #expect(g.labelOffsetY(progress: 1) == CGFloat(-49))
        #expect(G.labelOpacity(progress: 0.72) == 0)
        #expect(G.labelOpacity(progress: 0.73) == 1)
    }

    @Test func outlineStyleConstants() {
        let scope = LayerTestScope()
        defer { scope.end() }
        #expect(G.fillOpacity == 0.08)
        #expect(G.strokeOpacity == 0.95)
        #expect(G.lineWidth == 2.5)
        #expect(G.dash == [7, 5])
        #expect(G.shadowOpacity == 0.65)
        #expect(G.shadowRadius == 12)
    }

    @Test func pulsePaddingVectors() {
        let scope = LayerTestScope()
        defer { scope.end() }
        #expect(G.pulsePadding(ringSize: CGSize(width: 100, height: 40)) == 20)
        // 110·0.08 + 12 = 20.8, rounded up
        #expect(G.pulsePadding(ringSize: CGSize(width: 40, height: 110)) == 21)
        #expect(G.pulseFrameSize(ringSize: CGSize(width: 100, height: 40)) == CGSize(width: 140, height: 80))
    }

    @Test func pulseScaleOfAControlOutlineGrowsBySixteenPoints() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let plain = G.pulseScales(ringSize: CGSize(width: 100, height: 40), isControlOutline: false)
        #expect(plain.x == 1.16)
        #expect(plain.y == 1.16)
        let control = G.pulseScales(ringSize: CGSize(width: 100, height: 40), isControlOutline: true)
        #expect(close(control.x, 1.16))
        #expect(close(control.y, 1.4))
    }

    @Test func paleCapsulesHaveFixedColoursAndBlueHasNone() {
        let scope = LayerTestScope()
        defer { scope.end() }
        #expect(GuidedTargetLabelStyle.capsuleHex(for: .red) == "#FFB8B0")
        #expect(GuidedTargetLabelStyle.capsuleHex(for: .yellow) == "#FFDF8A")
        #expect(GuidedTargetLabelStyle.capsuleHex(for: .green) == "#C9F0CF")
        #expect(GuidedTargetLabelStyle.capsuleHex(for: .blue) == nil)
        #expect(GuidedTargetLabelStyle.capsuleHex(for: .pink) == "#FFB8B0")
        #expect(GuidedTargetLabelStyle.capsuleHex(for: .orange) == "#FFDF8A")
        #expect(GuidedTargetLabelStyle.capsuleHex(for: .teal) == "#C9F0CF")
        #expect(GuidedTargetLabelStyle.capsuleHex(for: .purple) == nil)
    }
}

@Suite struct GuidedTargetPulseLayersTests {
    private func update(_ p: GuidedTargetPulseLayers, pulsing: Bool, control: Bool = false, visibility: CGFloat = 1) {
        p.update(
            bounds: CGRect(x: 0, y: 0, width: 140, height: 80), ringSize: CGSize(width: 100, height: 40), cornerRadius: 12,
            cornerStyle: .continuous, isControlOutline: control, tint: .green, visibility: visibility, isPulsing: pulsing,
            pulseBeganAtMediaTime: 33)
    }

    @Test func restingRingIsInvisible() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let p = GuidedTargetPulseLayers()
        update(p, pulsing: false)
        #expect(p.ring.opacity == 0)
        #expect(p.ring.lineWidth == 2)
        #expect(p.ring.fillColor == nil)
        #expect(p.ring.strokeColor == OverlayCursorColorChoice.green.cgColor)
        #expect(p.ring.bounds.size == CGSize(width: 100, height: 40))
        #expect(p.ring.position == CGPoint(x: 70, y: 40))
        #expect(p.glowContainer.shadowOpacity == 0)
        #expect(p.ring.animationKeys() == nil)
    }

    @Test func breatheGroupMatchesTheContract() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let p = GuidedTargetPulseLayers()
        update(p, pulsing: true)
        let group = try #require(p.ring.animation(forKey: GuidedTargetPulseLayers.breatheKey) as? CAAnimationGroup)
        #expect(close(group.duration, 0.9))
        #expect(group.autoreverses)
        #expect(group.repeatCount == .infinity)
        #expect(group.fillMode == .backwards)
        #expect(group.isRemovedOnCompletion == false)
        #expect(close(group.beginTime, 33))
        let parts = try #require(group.animations as? [CABasicAnimation])
        #expect(parts.map(\.keyPath) == ["opacity", "transform.scale.x", "transform.scale.y"])
        #expect(number(parts[0].fromValue) == 0.72)
        #expect(number(parts[0].toValue) == 0.28)
        #expect(close(number(parts[1].toValue)!, 1.16, tolerance: 1e-6))
        #expect(close(number(parts[2].toValue)!, 1.16, tolerance: 1e-6))
    }

    @Test func aControlOutlineGrowsAxesSeparately() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let p = GuidedTargetPulseLayers()
        update(p, pulsing: true, control: true)
        let group = try #require(p.ring.animation(forKey: GuidedTargetPulseLayers.breatheKey) as? CAAnimationGroup)
        let parts = try #require(group.animations as? [CABasicAnimation])
        #expect(close(number(parts[1].toValue)!, 1.16, tolerance: 1e-6))
        #expect(close(number(parts[2].toValue)!, 1.4, tolerance: 1e-6))
    }

    @Test func stoppingClearsAndVisibilityDrivesTheContainer() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let p = GuidedTargetPulseLayers()
        update(p, pulsing: true, visibility: 0.5)
        #expect(p.glowContainer.opacity == 0.5)
        update(p, pulsing: false, visibility: 2)
        #expect(p.ring.animationKeys() == nil)
        #expect(p.ring.opacity == 0)
        #expect(p.glowContainer.opacity == 1)
    }
}

@Suite struct AnnotationHighlightTests {
    @Test func opacitiesFollowProgress() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rect = CGRect(x: 0, y: 0, width: 200, height: 100)
        let done = AnnotationHighlightGeometry(rect: rect, selectionProgress: 1)
        #expect(done.marqueeOpacity == 0)
        #expect(close(done.leaderLineOpacity, 0.35))
        #expect(done.revealedSize == rect.size)
        #expect(done.leaderEnd == CGPoint(x: 197, y: 97))
        let start = AnnotationHighlightGeometry(rect: rect, selectionProgress: 0)
        #expect(start.progress == 0.001)
        #expect(close(start.marqueeOpacity, 0.999))
        #expect(start.leaderEnd == CGPoint(x: 3, y: 3))
    }

    @Test func styleConstants() {
        let scope = LayerTestScope()
        defer { scope.end() }
        typealias A = AnnotationHighlightGeometry
        #expect(A.cornerRadius == 7)
        #expect(A.marqueeFillOpacity == 0.18)
        #expect(A.marqueeDash == [5, 6])
        #expect(A.frameFillOpacity == 0.08)
        #expect(A.frameLineWidth == 2.5)
        #expect(A.frameDash == [8, 5])
        #expect(A.frameShadowOpacity == 0.55)
        #expect(A.frameShadowRadius == 12)
        #expect(A.leaderDash == [4, 4])
        #expect(A.leaderLineWidth == 1.5)
        #expect(A.leaderOpacity == 0.45)
        #expect(A.handleSide == 6)
    }
}

@Suite struct NotchDwellRingTests {
    @Test func layersAndBackdatedFill() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let scheduler = ManualCursorScheduler(now: 200)
        let ring = NotchDwellRingLayers(scheduler: scheduler)
        ring.layout(bounds: CGRect(x: 0, y: 0, width: 16, height: 16), isYDown: true)
        #expect(ring.track.lineWidth == 2.5)
        #expect(ring.fill.lineWidth == 2.5)
        #expect(ring.track.fillColor == nil)
        #expect(ring.fill.lineCap == .round)
        #expect(ring.fill.strokeEnd == 0)
        #expect(ring.fill.frame == CGRect(x: 0, y: 0, width: 16, height: 16))

        ring.update(dwell: NotchHoverDwellVisual(startedAt: 199.5, duration: 1.2, visibility: 0.5), tint: .blue)
        #expect(ring.fill.strokeEnd == 1)
        #expect(close(ring.track.strokeColor!.alpha, 0.11, tolerance: 1e-6))
        #expect(ring.fill.strokeColor == OverlayCursorColorChoice.blue.cgColor)
        let fill = try #require(basic(ring.fill, NotchDwellRingLayers.fillKey))
        #expect(fill.keyPath == "strokeEnd")
        #expect(number(fill.fromValue) == 0)
        #expect(number(fill.toValue) == 1)
        #expect(close(fill.duration, 1.2))
        #expect(close(fill.beginTime, 199.5))  // began half a second before this view existed
    }

    @Test func sameDwellDoesNotRestart() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let scheduler = ManualCursorScheduler(now: 200)
        let ring = NotchDwellRingLayers(scheduler: scheduler)
        let dwell = NotchHoverDwellVisual(startedAt: 200, duration: 1)
        ring.update(dwell: dwell, tint: .blue)
        let began = basic(ring.fill, NotchDwellRingLayers.fillKey)?.beginTime
        scheduler.advance(by: 0.5)
        ring.update(dwell: dwell, tint: .red)
        #expect(basic(ring.fill, NotchDwellRingLayers.fillKey)?.beginTime == began)
    }
}
