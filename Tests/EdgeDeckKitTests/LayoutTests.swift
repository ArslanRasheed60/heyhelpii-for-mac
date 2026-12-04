import CoreGraphics
import Testing
@testable import EdgeDeckKit

@Suite struct FanGeometryTests {
    let reference = TopArcScreenMetrics.fallback

    private func frame(_ i: Int, _ f: Int, h: Int? = nil) -> CGRect {
        TopArcLayout.placement(index: i, front: f, hovered: h, metrics: reference, isOpen: true).frame
    }

    @Test func referenceSizes() {
        // Reference values at 1512 x 982.
        #expect(TopArcLayout.k(reference) == 1)
        #expect(TopArcLayout.fit(reference) == 1)
        #expect(near(frame(0, 0).width, 345.8) && near(frame(0, 0).height, 219.8))
        #expect(near(frame(1, 0).width, 133.38) && near(frame(1, 0).height, 84.78))
        #expect(near(frame(2, 0).width, 98.8) && near(frame(2, 0).height, 62.8))
        #expect(near(frame(1, 0, h: 1).width, 217.36) && near(frame(1, 0, h: 1).height, 138.16))
    }

    @Test func frontIsCenteredOnFallbackAnchorWithoutRotation() {
        let p = TopArcLayout.placement(index: 2, front: 2, hovered: nil, metrics: reference, isOpen: true)
        #expect(p.center.x == 756)
        #expect(p.degrees == 0 && p.opacity == 1 && p.z == 10)
        // topY = max(32 + 6, 0 - 66 - h) = 38; y = 38 + 314 * 0.7 / 2
        let expectedY: CGFloat = 147.9
        #expect(near(p.center.y, expectedY))
    }

    @Test func offsetsLiftsAndRotation() {
        // room right = 1512 - 16 - 756 = 740; needed = 400 + 49.4; squeeze = 1.
        let right1 = TopArcLayout.placement(index: 3, front: 2, hovered: nil, metrics: reference, isOpen: true)
        #expect(near(right1.center.x, 1031))
        let right1Y: CGFloat = 30 + 42.39
        #expect(near(right1.center.y, right1Y))
        #expect(near(right1.degrees, -4.5))
        #expect(right1.z == 9)
        let left2 = TopArcLayout.placement(index: 0, front: 2, hovered: nil, metrics: reference, isOpen: true)
        #expect(near(left2.center.x, 356))
        #expect(near(left2.degrees, 9))
        let left2Y: CGFloat = 23 + 31.4
        #expect(near(left2.center.y, left2Y))
        #expect(left2.opacity == 1)
    }

    @Test func rankThreeExistsOnlyToAnimate() {
        let far = TopArcLayout.placement(index: 7, front: 0, hovered: nil, metrics: reference, isOpen: true)
        #expect(far.opacity == 0)
        #expect(near(far.center.x, 1266))
        #expect(near(far.degrees, -13.5)) // delta clamps to 3
        #expect(far.z == 7)
    }

    @Test func peekGrowsLiftsAndUntilts() {
        let p = TopArcLayout.placement(index: 3, front: 2, hovered: 3, metrics: reference, isOpen: true)
        #expect(near(p.scale, 0.44))
        #expect(near(p.degrees, -4.5 * 0.35))
        let expectedX: CGFloat = 1031 + 41.99
        let expectedY: CGFloat = 40 + 69.08
        #expect(near(p.center.x, expectedX))
        #expect(near(p.center.y, expectedY))
    }

    @Test func hoveredFrontIsNotAPeek() {
        let p = TopArcLayout.placement(index: 2, front: 2, hovered: 2, metrics: reference, isOpen: true)
        #expect(near(p.scale, 0.70) && p.degrees == 0)
    }

    @Test func hoveredRankThreeIsNotAPeek() {
        // opacities[3] is 0.
        let p = TopArcLayout.placement(index: 5, front: 2, hovered: 5, metrics: reference, isOpen: true)
        #expect(near(p.scale, 0.16))
    }

    @Test func closedCollapsesIntoNotch() {
        let metrics = TopArcScreenMetrics(panelSize: CGSize(width: 1512, height: 982), menuBarHeight: 37, notchSurface: CGRect(x: 600, y: 0, width: 200, height: 60))
        let p = TopArcLayout.placement(index: 3, front: 2, hovered: nil, metrics: metrics, isOpen: false)
        #expect(p.center == CGPoint(x: 700, y: 52))
        #expect(near(p.scale, 0.27 * 0.2))
        #expect(p.degrees == 0 && p.opacity == 0 && p.z == 9)
    }

    @Test func smallScreenScales() {
        let metrics = TopArcScreenMetrics(panelSize: CGSize(width: 1000, height: 700), menuBarHeight: 24)
        let k = min(1, 1000.0 / 1512, 580.0 / 760)
        #expect(near(TopArcLayout.k(metrics), k))
        let fit = 0.15 * k + 0.85
        let p = TopArcLayout.placement(index: 0, front: 0, hovered: nil, metrics: metrics, isOpen: true)
        #expect(near(p.scale, 0.7 * fit))
        // Rank 1 on the side with room: xScale = max(0.7, 0.661) = 0.7.
        let right = TopArcLayout.placement(index: 1, front: 0, hovered: nil, metrics: metrics, isOpen: true)
        let expectedX: CGFloat = 692.5
        #expect(near(right.center.x, expectedX))
        let liftBase: CGFloat = TopArcLayout.topY(metrics) - 8 * k
        let halfHeight: CGFloat = 314 * 0.27 * fit / 2
        #expect(near(right.center.y, liftBase + halfHeight))
    }

    @Test func squeezeOnOffCenterNotch() {
        // Notch near the right edge: room = 1512 - 16 - 1400 = 96; needed 449.4; clamp at 0.55.
        let metrics = TopArcScreenMetrics(panelSize: CGSize(width: 1512, height: 982), menuBarHeight: 32, notchSurface: CGRect(x: 1350, y: 0, width: 100, height: 32))
        let p = TopArcLayout.placement(index: 3, front: 2, hovered: nil, metrics: metrics, isOpen: true)
        let expectedX: CGFloat = 1551.25
        #expect(near(p.center.x, expectedX))
    }

    @Test func topYFollowsLowNotchSurface() {
        let metrics = TopArcScreenMetrics(panelSize: CGSize(width: 1512, height: 982), menuBarHeight: 32, notchSurface: CGRect(x: 600, y: 0, width: 300, height: 400))
        let expectedTop: CGFloat = 114.2
        #expect(near(TopArcLayout.topY(metrics), expectedTop))
    }

    @Test func exposedFaceCutsAtNeighbour() {
        let left = frame(1, 2)
        let front = frame(2, 2)
        let face = TopArcLayout.exposedFace(index: 1, front: 2, hovered: nil, metrics: reference)
        #expect(face.minX == left.minX)
        #expect(near(face.maxX, max(front.minX, left.minX + 6)))
        let right = TopArcLayout.exposedFace(index: 3, front: 2, hovered: nil, metrics: reference)
        #expect(near(right.maxX, frame(3, 2).maxX))
        #expect(TopArcLayout.exposedFace(index: 2, front: 2, hovered: nil, metrics: reference) == front)
    }

    @Test func exposedFaceKeepsSixPoints() {
        // A peek neighbour covering the card leaves the 6 pt floor.
        let metrics = TopArcScreenMetrics(panelSize: CGSize(width: 300, height: 400), menuBarHeight: 24)
        for i in 0..<5 {
            #expect(TopArcLayout.exposedFace(index: i, front: 2, hovered: nil, metrics: metrics).width >= 6)
        }
    }

    @Test func frontIndexRule() {
        #expect(TopArcLayout.frontIndex(focus: nil, count: 0) == 0)
        #expect(TopArcLayout.frontIndex(focus: nil, count: 5) == 2)
        #expect(TopArcLayout.frontIndex(focus: nil, count: 4) == 1)
        #expect(TopArcLayout.frontIndex(focus: 9, count: 4) == 3)
        #expect(TopArcLayout.frontIndex(focus: -2, count: 4) == 0)
    }

    @Test func renderedSubset() {
        #expect(TopArcLayout.isRendered(index: 5, front: 2, hovered: nil))
        #expect(!TopArcLayout.isRendered(index: 6, front: 2, hovered: nil))
        #expect(TopArcLayout.isRendered(index: 6, front: 2, hovered: 6))
    }

    @Test func railIsUnionOfVisibleCards() {
        let rail = TopArcLayout.railFrame(count: 8, front: 4, hovered: nil, metrics: reference)
        #expect(near(rail.minX, frame(2, 4).minX))
        #expect(near(rail.maxX, frame(6, 4).maxX))
    }

    @Test func overflowPills() {
        let pills = TopArcLayout.overflowPills(count: 10, front: 5, hovered: nil, metrics: reference)
        #expect(pills.count == 2)
        #expect(pills[0].side == .left && pills[0].count == 3 && pills[0].targetIndex == 2 && pills[0].frameName == "more:up")
        #expect(pills[1].side == .right && pills[1].count == 2 && pills[1].targetIndex == 8 && pills[1].frameName == "more:down")
        #expect(near(pills[0].center.x, max(52, frame(3, 5).minX - 46)))
        #expect(near(pills[0].center.y, frame(3, 5).midY))
        #expect(near(pills[1].center.x, min(1512 - 52, frame(7, 5).maxX + 46)))
        #expect(TopArcLayout.overflowPills(count: 5, front: 2, hovered: nil, metrics: reference).isEmpty)
    }

    @Test func helperRects() {
        #expect(TopArcLayout.topStrip(reference) == CGRect(x: 0, y: 0, width: 1512, height: 38))
        let fallbackRect = TopArcLayout.fallbackNotchRect(reference)
        #expect(fallbackRect.minX == 646 && fallbackRect.width == 220)
        #expect(near(fallbackRect.height, 19.2))
        let expectedHeight: CGFloat = 347.8
        #expect(near(TopArcLayout.backgroundHeight(reference), expectedHeight))
    }
}

@Suite struct MetricsTests {
    @Test func notchedScreen() {
        let input = TopArcScreenMetrics.ScreenInputs(
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 945),
            safeAreaTop: 37,
            auxiliaryTopLeftArea: CGRect(x: 0, y: 945, width: 660, height: 37),
            auxiliaryTopRightArea: CGRect(x: 852, y: 945, width: 660, height: 37),
            statusBarThickness: 24
        )
        let metrics = TopArcScreenMetrics(screen: input)
        #expect(metrics.menuBarHeight == 37)
        #expect(metrics.hardwareNotch == CGRect(x: 660, y: 0, width: 192, height: 37))
    }

    @Test func narrowGapIsNoNotch() {
        let input = TopArcScreenMetrics.ScreenInputs(frame: CGRect(x: 0, y: 0, width: 1000, height: 800), visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 776), safeAreaTop: 24, auxiliaryTopLeftArea: CGRect(x: 0, y: 0, width: 470, height: 24), auxiliaryTopRightArea: CGRect(x: 550, y: 0, width: 450, height: 24), statusBarThickness: 22)
        #expect(TopArcScreenMetrics.hardwareNotch(screen: input) == nil)
    }

    @Test func noSafeAreaIsNoNotch() {
        let input = TopArcScreenMetrics.ScreenInputs(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1055), safeAreaTop: 0, auxiliaryTopLeftArea: nil, auxiliaryTopRightArea: nil, statusBarThickness: 24)
        let metrics = TopArcScreenMetrics(screen: input)
        #expect(metrics.hardwareNotch == nil)
        #expect(metrics.menuBarHeight == 25)
    }

    @Test func fallbackStatic() {
        #expect(TopArcScreenMetrics.fallback.panelSize == CGSize(width: 1512, height: 982))
        #expect(TopArcScreenMetrics.fallback.menuBarHeight == 32)
    }

    @Test func expandedThresholds() {
        let compact = CGSize(width: 200, height: 37)
        #expect(!TopArcScreenMetrics.isNotchExpanded(notchSize: CGSize(width: 206, height: 41), compactSize: compact))
        #expect(TopArcScreenMetrics.isNotchExpanded(notchSize: CGSize(width: 206.5, height: 37), compactSize: compact))
        #expect(TopArcScreenMetrics.isNotchExpanded(notchSize: CGSize(width: 200, height: 41.5), compactSize: compact))
    }

    @MainActor @Test func theArcVoicePillSitsUnderTheHardwareNotch() {
        let notched = TopArcScreenMetrics(panelSize: CGSize(width: 1512, height: 982), menuBarHeight: 37, hardwareNotch: CGRect(x: 656, y: 0, width: 200, height: 37))
        #expect(EdgeShelfRootView.voicePillTopPadding(metrics: notched) == 39)
        let flat = TopArcScreenMetrics(panelSize: CGSize(width: 1000, height: 700), menuBarHeight: 24)
        #expect(EdgeShelfRootView.voicePillTopPadding(metrics: flat) == 10)
    }
}
