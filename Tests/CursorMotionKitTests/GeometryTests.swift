import CoreGraphics
import Foundation
import Testing

@testable import CursorMotionKit

@Suite("Coordinates")
struct CoordinateTests {
    private let display = CursorDisplay(frame: CGRect(x: 100, y: 50, width: 1000, height: 800))

    /// `x = global.x − frame.minX`, `y = frame.height − (global.y − frame.minY)`.
    @Test func toLocal() {
        #expect(display.local(fromGlobal: CGPoint(x: 100, y: 50)) == CGPoint(x: 0, y: 800))
        #expect(display.local(fromGlobal: CGPoint(x: 350, y: 650)) == CGPoint(x: 250, y: 200))
    }

    /// `globalX = local.x + frame.minX`, `globalY = frame.minY + frame.height − local.y`.
    @Test func toGlobalInverts() {
        let local = CGPoint(x: 123, y: 456)
        #expect(display.global(fromLocal: local) == CGPoint(x: 223, y: 394))
        #expect(display.local(fromGlobal: display.global(fromLocal: local)) == local)
    }

    @Test func poseConstants() {
        #expect(CursorConstants.restingRotationDegrees == -35)
        #expect(CursorConstants.followOffset == CGVector(dx: 35, dy: 25))
        #expect(CursorConstants.triangleSide == 16)
        #expect(CursorPlacement.followTarget(pointerLocal: CGPoint(x: 10, y: 20)) == CGPoint(x: 45, y: 45))
    }

    @Test func screenFrameKey() {
        #expect(ScreenFrameKey(CGRect(x: -1440, y: 0, width: 1440, height: 900)).description == "-1440,0,1440,900")
        #expect(display.key == ScreenFrameKey(CGRect(x: 100, y: 50, width: 1000, height: 800)))
    }

    @Test(arguments: [(Int?.none, 60), (30, 60), (60, 60), (120, 120)])
    func pointerRate(fps: Int?, rate: Int) {
        #expect(CursorDisplay(frame: .zero, maximumFramesPerSecond: fps).pointerRateHz == rate)
    }

    /// `1 / min(120, max(60, fps))`, default 60.
    @Test(arguments: [(Int?.none, 60), (30, 60), (90, 90), (240, 120)])
    func followerRate(fps: Int?, rate: Int) {
        #expect(CursorDisplay(frame: .zero, maximumFramesPerSecond: fps).followerRateHz == rate)
    }

    /// `visibleFrame` converted to local, falling back to the screen frame.
    @Test func localVisibleFrame() {
        let withBars = CursorDisplay(
            frame: CGRect(x: 100, y: 50, width: 1000, height: 800),
            visibleFrame: CGRect(x: 100, y: 120, width: 1000, height: 705))
        #expect(withBars.localVisibleFrame == CGRect(x: 0, y: 25, width: 1000, height: 705))
        #expect(display.localVisibleFrame == CGRect(x: 0, y: 0, width: 1000, height: 800))
    }

    /// Centre inside this screen, or the rects are equal.
    @Test func displayMatching() {
        #expect(display.matches(displayFrame: display.frame))
        #expect(display.matches(displayFrame: CGRect(x: 200, y: 200, width: 100, height: 100)))
        #expect(!display.matches(displayFrame: CGRect(x: 2000, y: 200, width: 100, height: 100)))
    }
}

@Suite("Stages")
struct StageTests {
    @Test func canvases() {
        #expect(OverlayCursorStageRole.bubble.canvasSize == CGSize(width: 820, height: 580))
        #expect(OverlayCursorStageRole.bubble.localAnchor == CGPoint(x: 420, y: 300))
        #expect(OverlayCursorStageRole.navigation.canvasSize == CGSize(width: 640, height: 120))
        #expect(OverlayCursorStageRole.navigation.localAnchor == CGPoint(x: 40, y: 40))
        #expect(OverlayCursorStageRole.body.canvasSize == CGSize(width: 360, height: 260))
        #expect(OverlayCursorStageRole.body.localAnchor == CGPoint(x: 180, y: 110))
    }

    @Test func moverTranslation() {
        let translation = MoverGeometry.translation(
            model: CGPoint(x: 200.3, y: 300.8), role: .body, backingScale: 2, ySign: -1)
        #expect(close(translation.dx, 20.5))
        #expect(close(translation.dy, -191))
    }

    /// "Rounds to the nearest backing pixel using the window's scale, else the main screen's, else 2."
    @Test func snapping() {
        #expect(MoverGeometry.snapped(10.3, backingScale: 1) == 10)
        #expect(MoverGeometry.snapped(10.3, backingScale: 2) == 10.5)
        #expect(MoverGeometry.snapped(10.3, backingScale: nil) == 10.5)
        #expect(MoverGeometry.snapped(10.25, backingScale: 2) == 10.5)
    }
}

@Suite("Park position")
struct ParkPositionTests {
    private let size = CGSize(width: 1440, height: 900)

    @Test func offsetsInTheMiddle() {
        #expect(CursorPlacement.parkPosition(CGPoint(x: 500, y: 300), in: size) == CGPoint(x: 508, y: 312))
    }

    @Test(arguments: [
        (CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 20)),
        (CGPoint(x: 11, y: 7), CGPoint(x: 20, y: 20)),
        (CGPoint(x: 12, y: 8), CGPoint(x: 20, y: 20)),
        (CGPoint(x: 13, y: 9), CGPoint(x: 21, y: 21)),
        (CGPoint(x: 1412, y: 868), CGPoint(x: 1420, y: 880)),
        (CGPoint(x: 1413, y: 869), CGPoint(x: 1420, y: 880)),
        (CGPoint(x: 5000, y: 5000), CGPoint(x: 1420, y: 880)),
    ])
    func clampsAtTheInset(point: CGPoint, expected: CGPoint) {
        #expect(CursorPlacement.parkPosition(point, in: size) == expected)
    }

    @Test func aTinyDisplayKeepsTheLowInset() {
        #expect(CursorPlacement.parkPosition(.zero, in: CGSize(width: 30, height: 30)) == CGPoint(x: 20, y: 20))
    }
}

@Suite("Exit point")
struct ExitPointTests {
    private let size = CGSize(width: 1000, height: 800)

    /// The ray stops at the first border 20 pt outside the view.
    @Test func stopsAtTheBand() {
        let exit = CursorPlacement.exitPoint(from: CGPoint(x: 500, y: 400), toward: CGPoint(x: 2000, y: 400), in: size)
        #expect(close(exit, CGPoint(x: 1020, y: 400)))
        let left = CursorPlacement.exitPoint(from: CGPoint(x: 500, y: 400), toward: CGPoint(x: -2000, y: 400), in: size)
        #expect(close(left, CGPoint(x: -20, y: 400)))
        let down = CursorPlacement.exitPoint(from: CGPoint(x: 500, y: 400), toward: CGPoint(x: 500, y: 3000), in: size)
        #expect(close(down, CGPoint(x: 500, y: 820)))
        let up = CursorPlacement.exitPoint(from: CGPoint(x: 500, y: 400), toward: CGPoint(x: 500, y: -3000), in: size)
        #expect(close(up, CGPoint(x: 500, y: -20)))
    }

    /// "`min(k, 1)` means ... a target nearer than that stops at the target."
    @Test func aNearTargetStopsAtTheTarget() {
        let exit = CursorPlacement.exitPoint(from: CGPoint(x: 500, y: 400), toward: CGPoint(x: 600, y: 500), in: size)
        #expect(exit == CGPoint(x: 600, y: 500))
    }

    @Test func theSmallestReachWinsOnADiagonal() {
        let exit = CursorPlacement.exitPoint(from: CGPoint(x: 900, y: 400), toward: CGPoint(x: 1900, y: 1400), in: size)
        #expect(close(exit, CGPoint(x: 1020, y: 520)))
    }

    /// "If `k` is finite and positive ... otherwise `exit = from`."
    @Test func aPointBeyondTheBandStaysPut() {
        let from = CGPoint(x: 1100, y: 400)
        #expect(CursorPlacement.exitPoint(from: from, toward: CGPoint(x: 2000, y: 400), in: size) == from)
    }

    @Test func noMovementIsNoExit() {
        let from = CGPoint(x: 10, y: 10)
        #expect(CursorPlacement.exitPoint(from: from, toward: from, in: size) == from)
    }
}

@Suite("Panel placement")
struct PanelPlacementTests {
    private let visible = CGRect(x: 0, y: 25, width: 1440, height: 800)
    private let panel = CGSize(width: 300, height: 100)

    private func placement(
        anchor: CGPoint, panel: CGSize? = nil, reserve: CGSize? = nil,
        previous: CursorAdjacentPanelPlacement = CursorAdjacentPanelPlacement()
    ) -> CursorAdjacentPanelPlacement {
        let size = panel ?? self.panel
        return previous.updated(panelSize: size, reserveSize: reserve ?? size, anchor: anchor, visible: visible)
    }

    /// `originX = anchor.x + 10`, `originY = anchor.y + 18`; the offset stores `origin − anchor`.
    @Test func defaultOrigin() {
        let result = placement(anchor: CGPoint(x: 400, y: 300))
        #expect(!result.isFlippedLeft)
        #expect(!result.isFlippedAbove)
        #expect(result.originOffsetFromAnchor == CGPoint(x: 10, y: 18))
    }

    /// Too little room right and more on the left: `originX = cursorX − 12 − width`.
    @Test func flipsLeft() {
        let anchor = CGPoint(x: 1300, y: 300)
        let result = placement(anchor: anchor)
        #expect(result.isFlippedLeft)
        #expect(!result.isFlippedAbove)
        // cursorX = 1265; origin = 1265 − 12 − 300 = 953.
        #expect(result.originOffsetFromAnchor == CGPoint(x: 953 - 1300, y: 18))
    }

    /// Too little room below and more above: `originY = cursorY − 12 − height`.
    @Test func flipsAbove() {
        let anchor = CGPoint(x: 400, y: 790)
        let result = placement(anchor: anchor)
        #expect(result.isFlippedAbove)
        // cursorY = 765; origin = 765 − 12 − 100 = 653.
        #expect(result.originOffsetFromAnchor == CGPoint(x: 10, y: 653 - 790))
    }

    /// Both conditions are needed: no room right but even less on the left keeps the default side, then clamps.
    @Test func noFlipWhenTheOtherSideIsSmaller() {
        let narrow = CGRect(x: 0, y: 0, width: 200, height: 800)
        let anchor = CGPoint(x: 60, y: 100)
        let result = CursorAdjacentPanelPlacement().updated(
            panelSize: panel, reserveSize: panel, anchor: anchor, visible: narrow)
        #expect(!result.isFlippedLeft)
        // min(max(70, 8), max(8, 200 − 8 − 300)) = 8.
        #expect(result.originOffsetFromAnchor.x == CGFloat(8 - 60))
    }

    @Test func clampsToTheVisibleMargin() {
        let result = placement(anchor: CGPoint(x: 20, y: 40), panel: CGSize(width: 2000, height: 2000))
        #expect(result.originOffsetFromAnchor == CGPoint(x: 8 - 20, y: 33 - 40))
        let low = placement(anchor: CGPoint(x: 1000, y: 40))
        #expect(low.originOffsetFromAnchor == CGPoint(x: 10, y: 18))
    }

    /// The fit test uses the reserve size; placement uses the panel size.
    @Test func reserveDecidesPanelPlaces() {
        // roomRight = 1432 − 1110 = 322 fits the 300 wide panel, but not a 340 reserve.
        let anchor = CGPoint(x: 1100, y: 300)
        let free = placement(anchor: anchor)
        #expect(!free.isFlippedLeft)
        let reserved = placement(anchor: anchor, reserve: CGSize(width: 340, height: 100))
        #expect(reserved.isFlippedLeft)
        #expect(reserved.originOffsetFromAnchor.x == CGFloat(1065 - 12 - 300 - 1100))
    }

    /// Already flipped, an axis needs 24 pt more room to flip back.
    @Test func hysteresis() {
        let anchor = CGPoint(x: 1120, y: 300)
        // roomRight = 1432 − 1130 = 302: fits a 300 panel when not flipped.
        #expect(!placement(anchor: anchor).isFlippedLeft)
        let flipped = CursorAdjacentPanelPlacement(isFlippedLeft: true)
        #expect(placement(anchor: anchor, previous: flipped).isFlippedLeft)
        // 324 of room fits 300 + 24.
        let roomy = CGPoint(x: 1098, y: 300)
        #expect(!placement(anchor: roomy, previous: flipped).isFlippedLeft)
    }

    @Test func hysteresisAppliesToEachAxisSeparately() {
        let anchor = CGPoint(x: 400, y: 700)
        // roomDown = 817 − 718 = 99 is not enough for 100, so the prompt flips above; with 110 of room it does not.
        #expect(placement(anchor: anchor).isFlippedAbove)
        let roomy = CGPoint(x: 400, y: 680)
        #expect(!placement(anchor: roomy).isFlippedAbove)
        // 119 of room fails 100 + 24 once flipped.
        let flipped = CursorAdjacentPanelPlacement(isFlippedAbove: true)
        #expect(placement(anchor: roomy, previous: flipped).isFlippedAbove)
        // The other axis's flag does not matter.
        let flippedLeft = CursorAdjacentPanelPlacement(isFlippedLeft: true)
        #expect(!placement(anchor: roomy, previous: flippedLeft).isFlippedAbove)
    }

    /// Video size and reserve (330, 214), both bubbles reserve width 316 with measured height.
    @Test func threePanels() {
        let anchor = CGPoint(x: 1090, y: 300)
        let next = CursorAdjacentPanelPlacements().updated(
            promptSize: CGSize(width: 200, height: 60), streamedBubbleSize: CGSize(width: 150, height: 40), anchor: anchor,
            visible: visible)
        // roomRight = 1432 − 1100 = 332: fits 330 and 316.
        #expect(!next.onboardingVideo.isFlippedLeft)
        #expect(!next.onboardingPrompt.isFlippedLeft)

        let tighter = CGPoint(x: 1095, y: 300)
        let flipped = CursorAdjacentPanelPlacements().updated(
            promptSize: CGSize(width: 200, height: 60), streamedBubbleSize: CGSize(width: 150, height: 40), anchor: tighter,
            visible: visible)
        // roomRight = 327: the video no longer fits, while 316 still does for both bubbles.
        #expect(flipped.onboardingVideo.isFlippedLeft)
        #expect(!flipped.onboardingPrompt.isFlippedLeft)
        #expect(!flipped.streamedCursorBubble.isFlippedLeft)
        #expect(flipped.onboardingVideo.originOffsetFromAnchor.x == CGFloat((1095 - 35 - 12 - 330) - 1095))

        let tightest = CGPoint(x: 1110, y: 300)
        let bubbles = CursorAdjacentPanelPlacements().updated(
            promptSize: CGSize(width: 200, height: 60), streamedBubbleSize: CGSize(width: 150, height: 40), anchor: tightest,
            visible: visible)
        // roomRight = 312: bubble reserve 316 no longer fits although the panels are narrower. They place by measured width.
        #expect(bubbles.onboardingPrompt.isFlippedLeft)
        #expect(bubbles.onboardingPrompt.originOffsetFromAnchor.x == CGFloat((1110 - 35 - 12 - 200) - 1110))
        #expect(bubbles.streamedCursorBubble.originOffsetFromAnchor.x == CGFloat((1110 - 35 - 12 - 150) - 1110))
    }
}

@Suite("Triangle geometry")
struct TriangleGeometryTests {
    private let rect = CursorTriangleGeometry.standInBounds

    @Test func vertices() {
        let points = CursorTriangleGeometry.vertices(in: rect)
        #expect(close(points[0], CGPoint(x: 0, y: -9.238), tolerance: 0.001))
        #expect(close(points[1], CGPoint(x: -8, y: 4.619), tolerance: 0.001))
        #expect(close(points[2], CGPoint(x: 8, y: 4.619), tolerance: 0.001))
    }

    /// Uses `min(width, height)` about the rect's centre.
    @Test func smallestSideCentred() {
        let points = CursorTriangleGeometry.vertices(in: CGRect(x: 100, y: 100, width: 40, height: 16))
        #expect(close(points[1].x, 112))
        #expect(close(points[2].x, 128))
    }

    /// Corner radius 1.44: the rounded apex sits 7.798 above the centre, so the box tops out there, and the base stays on
    /// `h/3` because a rounded corner leaves its edges.
    @Test func roundedBounds() {
        let box = CursorTriangleGeometry.path(in: rect).boundingBoxOfPath
        #expect(close(box.minY, -7.798, tolerance: 0.001))
        #expect(close(box.maxY, 4.619, tolerance: 0.001))
    }

    /// "the unrounded apex is at (−5.30, −7.57) from the layer position, the rounded apex at about (−4.47, −6.39)".
    @Test func restingRotationApex() {
        let path = CursorTriangleGeometry.path(in: rect, rotationDegrees: CursorConstants.restingRotationDegrees)
        #expect(path.contains(CGPoint(x: -4.45, y: -6.36)))
        #expect(!path.contains(CGPoint(x: -4.50, y: -6.43)))
        #expect(!path.contains(CGPoint(x: -5.30, y: -7.57)))
    }

    /// "`remainder(120)` with threshold 0.001".
    @Test func identityJumps() {
        #expect(!CursorRotation.isIdentityJump(from: nil, to: -35))
        #expect(!CursorRotation.isIdentityJump(from: -35, to: -35))
        #expect(CursorRotation.isIdentityJump(from: -35, to: 85))
        #expect(CursorRotation.isIdentityJump(from: 85, to: -155))
        #expect(CursorRotation.isIdentityJump(from: -35, to: 85.0005))
        #expect(!CursorRotation.isIdentityJump(from: -35, to: 85.01))
        #expect(!CursorRotation.isIdentityJump(from: -35, to: 25))
    }

    @Test func copy() {
        #expect(CursorCopy.welcome == "hi, im heyhelpii")
        #expect(CursorCopy.detachedPillHovered == "click again to stop recording")
        #expect(CursorCopy.detachedPill == "click to stop")
        #expect(CursorCopy.hideFloatingCursorLabel == "Hide floating cursor")
        #expect(CursorCopy.hideFloatingCursorDetail == "The cursor goes away and no longer follows you.")
        #expect(CursorCopy.hideFloatingCursorAnalyticsID == "dock_cursor")
        #expect(CursorConstants.goodbyeBubbleText == "okay see you <3")
    }

    /// "clamp to `[22, size − 22]`".
    @Test func permissionCoachAnchor() {
        let size = CGSize(width: 1000, height: 800)
        #expect(CursorPlacement.permissionCoachAnchor(.zero, in: size) == CGPoint(x: 22, y: 22))
        #expect(CursorPlacement.permissionCoachAnchor(CGPoint(x: 5000, y: 5000), in: size) == CGPoint(x: 978, y: 778))
        #expect(CursorPlacement.permissionCoachAnchor(CGPoint(x: 500, y: 300), in: size) == CGPoint(x: 500, y: 300))
    }
}
