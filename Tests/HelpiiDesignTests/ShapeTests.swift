import CoreGraphics
import SwiftUI
import Testing
@testable import HelpiiDesign

private enum Step: Equatable, CustomStringConvertible {
    case move(CGFloat, CGFloat)
    case line(CGFloat, CGFloat)
    case quad(to: CGPoint, control: CGPoint)
    case close

    static func quad(_ toX: CGFloat, _ toY: CGFloat, control controlX: CGFloat, _ controlY: CGFloat) -> Step {
        .quad(to: CGPoint(x: toX, y: toY), control: CGPoint(x: controlX, y: controlY))
    }

    var description: String {
        switch self {
        case .move(let x, let y): "move(\(x), \(y))"
        case .line(let x, let y): "line(\(x), \(y))"
        case .quad(let to, let control): "quad(\(to.x), \(to.y) via \(control.x), \(control.y))"
        case .close: "close"
        }
    }
}

private func steps(_ path: Path) -> [Step] {
    var result: [Step] = []
    path.forEach { element in
        switch element {
        case .move(let to): result.append(.move(to.x, to.y))
        case .line(let to): result.append(.line(to.x, to.y))
        case .quadCurve(let to, let control): result.append(.quad(to: to, control: control))
        case .curve: Issue.record("the notch outlines use quadratic curves only")
        case .closeSubpath: result.append(.close)
        }
    }
    return result
}

@Suite struct NotchSilhouetteShapeTests {
    // The nine numbered steps with t = 10, b = 14 on a 206 x 34 frame.
    @Test func outlineFollowsTheContractSteps() {
        let shape = NotchSilhouetteShape(topCornerRadius: 10, bottomCornerRadius: 14)
        let path = shape.path(in: CGRect(x: 0, y: 0, width: 206, height: 34))
        #expect(steps(path) == [
            .move(0, 0),
            .quad(10, 10, control: 10, 0),
            .line(10, 20),
            .quad(24, 34, control: 10, 34),
            .line(182, 34),
            .quad(196, 20, control: 196, 34),
            .line(196, 10),
            .quad(206, 0, control: 196, 0),
            .line(0, 0),
            .close,
        ])
    }

    @Test func outlineRespectsTheRectOrigin() {
        let shape = NotchSilhouetteShape(topCornerRadius: 10, bottomCornerRadius: 14)
        let path = shape.path(in: CGRect(x: 5, y: 7, width: 206, height: 34))
        #expect(steps(path) == [
            .move(5, 7),
            .quad(15, 17, control: 15, 7),
            .line(15, 27),
            .quad(29, 41, control: 15, 41),
            .line(187, 41),
            .quad(201, 27, control: 201, 41),
            .line(201, 17),
            .quad(211, 7, control: 201, 7),
            .line(5, 7),
            .close,
        ])
    }

    // L = min(w, h)/2; t = clamp(top, 0, L); b = clamp(bottom, 0, L).
    @Test func radiiClampToHalfTheShortSide() {
        let path = NotchSilhouetteShape(topCornerRadius: 40, bottomCornerRadius: -3)
            .path(in: CGRect(x: 0, y: 0, width: 100, height: 20))
        #expect(steps(path) == [
            .move(0, 0),
            .quad(10, 10, control: 10, 0),
            .line(10, 20),
            .quad(10, 20, control: 10, 20),
            .line(90, 20),
            .quad(90, 20, control: 90, 20),
            .line(90, 10),
            .quad(100, 0, control: 90, 0),
            .line(0, 0),
            .close,
        ])
    }

    // "the visible body is W - 2*10 wide and the frame width includes a 10 pt concave shoulder on each side".
    @Test func visibleBodyExcludesTheShoulders() {
        let path = NotchSilhouetteShape(topCornerRadius: 10, bottomCornerRadius: 14)
            .path(in: CGRect(x: 0, y: 0, width: 206, height: 34))
        #expect(!path.contains(CGPoint(x: 9.5, y: 17)))
        #expect(path.contains(CGPoint(x: 10.5, y: 17)))
        #expect(path.contains(CGPoint(x: 195.5, y: 17)))
        #expect(!path.contains(CGPoint(x: 196.5, y: 17)))
    }

    @Test func topCornersAreConcaveFlares() {
        let path = NotchSilhouetteShape(topCornerRadius: 10, bottomCornerRadius: 14)
            .path(in: CGRect(x: 0, y: 0, width: 206, height: 34))
        // On the curve from (0,0) via (10,0) to (10,10), y = 1 is at x ≈ 5.32. Inside is to the right of it.
        #expect(!path.contains(CGPoint(x: 3, y: 1)))
        #expect(path.contains(CGPoint(x: 9, y: 1)))
        #expect(!path.contains(CGPoint(x: 203, y: 1)))
        #expect(path.contains(CGPoint(x: 197, y: 1)))
    }

    @Test func bottomCornersAreConvex() {
        let path = NotchSilhouetteShape(topCornerRadius: 10, bottomCornerRadius: 14)
            .path(in: CGRect(x: 0, y: 0, width: 206, height: 34))
        #expect(!path.contains(CGPoint(x: 10.5, y: 33.5)))
        #expect(path.contains(CGPoint(x: 24, y: 33.5)))
    }

    @Test func animatesBothRadii() {
        var shape = NotchSilhouetteShape(topCornerRadius: 10, bottomCornerRadius: 14)
        #expect(shape.animatableData == AnimatablePair(10, 14))
        shape.animatableData = AnimatablePair(4, 22)
        #expect(shape.topCornerRadius == 4)
        #expect(shape.bottomCornerRadius == 22)
    }
}

@Suite struct NotchPillShapeTests {
    private let frame = CGRect(x: 0, y: 0, width: 206, height: 34)

    // Steps with c = 1: the same outline as the silhouette, drawn in the pill's order.
    @Test func fullConcavity() {
        let path = NotchPillShape(topCornerRadius: 10, bottomCornerRadius: 14, topConcavity: 1).path(in: frame)
        #expect(steps(path) == [
            .move(0, 0),
            .line(206, 0),
            .quad(196, 10, control: 196, 0),
            .line(196, 20),
            .quad(182, 34, control: 196, 34),
            .line(24, 34),
            .quad(10, 20, control: 10, 34),
            .line(10, 10),
            .quad(0, 0, control: 10, 0),
            .close,
        ])
    }

    // c = 0 is a plain convex pill. Floating sliver uses top = bottom = br.
    @Test func zeroConcavityIsAConvexPill() {
        let path = NotchPillShape(topCornerRadius: 14, bottomCornerRadius: 14, topConcavity: 0).path(in: frame)
        #expect(steps(path) == [
            .move(14, 0),
            .line(192, 0),
            .quad(206, 14, control: 206, 0),
            .line(206, 20),
            .quad(192, 34, control: 206, 34),
            .line(14, 34),
            .quad(0, 20, control: 0, 34),
            .line(0, 14),
            .quad(14, 0, control: 0, 0),
            .close,
        ])
    }

    @Test func halfConcavityInterpolatesBodyAndCap() {
        let path = NotchPillShape(topCornerRadius: 10, bottomCornerRadius: 14, topConcavity: 0.5).path(in: frame)
        #expect(steps(path) == [
            .move(5, 0),
            .line(201, 0),
            .quad(201, 10, control: 201, 0),
            .line(201, 20),
            .quad(187, 34, control: 201, 34),
            .line(19, 34),
            .quad(5, 20, control: 5, 34),
            .line(5, 10),
            .quad(5, 0, control: 5, 0),
            .close,
        ])
    }

    @Test func concavityClampsToUnitRange() {
        let over = NotchPillShape(topCornerRadius: 10, bottomCornerRadius: 14, topConcavity: 3).path(in: frame)
        let one = NotchPillShape(topCornerRadius: 10, bottomCornerRadius: 14, topConcavity: 1).path(in: frame)
        #expect(steps(over) == steps(one))
        let under = NotchPillShape(topCornerRadius: 10, bottomCornerRadius: 14, topConcavity: -2).path(in: frame)
        let zero = NotchPillShape(topCornerRadius: 10, bottomCornerRadius: 14, topConcavity: 0).path(in: frame)
        #expect(steps(under) == steps(zero))
    }

    @Test func radiiClampLikeTheSilhouette() {
        let path = NotchPillShape(topCornerRadius: 99, bottomCornerRadius: 99, topConcavity: 1)
            .path(in: CGRect(x: 0, y: 0, width: 100, height: 20))
        #expect(steps(path).first == .move(0, 0))
        #expect(steps(path)[2] == .quad(90, 10, control: 90, 0))
        #expect(steps(path)[3] == .line(90, 10))
    }

    @Test func fullConcavityCoversTheSameRegionAsTheSilhouette() {
        let pill = NotchPillShape(topCornerRadius: 10, bottomCornerRadius: 22, topConcavity: 1).path(in: frame)
        let silhouette = NotchSilhouetteShape(topCornerRadius: 10, bottomCornerRadius: 22).path(in: frame)
        for x in stride(from: 0.5, to: 206, by: 3.0) {
            for y in stride(from: 0.5, to: 34, by: 3.0) {
                #expect(pill.contains(CGPoint(x: x, y: y)) == silhouette.contains(CGPoint(x: x, y: y)), "\(x), \(y)")
            }
        }
    }

    @Test func animatesAllThreeValues() {
        var shape = NotchPillShape(topCornerRadius: 10, bottomCornerRadius: 14, topConcavity: 1)
        #expect(shape.animatableData == AnimatablePair(AnimatablePair(10, 14), 1))
        shape.animatableData = AnimatablePair(AnimatablePair(18, 22), 0.25)
        #expect(shape.topCornerRadius == 18)
        #expect(shape.bottomCornerRadius == 22)
        #expect(shape.topConcavity == 0.25)
    }
}

@Suite struct NotchOutlineTests {
    // Bottom radius 18, 14, 16, 22, 22.
    @Test func bottomRadiusByPresentation() {
        #expect(NotchOutline.Kind.liveEvent.bottomCornerRadius == 18)
        #expect(NotchOutline.Kind.idle.bottomCornerRadius == 14)
        #expect(NotchOutline.Kind.onboardingPinned.bottomCornerRadius == 16)
        #expect(NotchOutline.Kind.textInput.bottomCornerRadius == 22)
        #expect(NotchOutline.Kind.textResponse.bottomCornerRadius == 22)
    }

    @Test func constants() {
        #expect(NotchOutline.topCornerRadius == 10)
        #expect(NotchOutline.contentHorizontalInset == 18)
        #expect(NotchOutline.hardwareNotchThreshold == 1)
    }

    // Shape selection table.
    @Test(arguments: NotchOutline.Kind.allCases)
    func selectionTable(_ kind: NotchOutline.Kind) {
        let br = kind.bottomCornerRadius
        #expect(NotchOutline(hardwareNotchTopInset: 37, isFloatingSliver: false, kind: kind) == .silhouette(top: 10, bottom: br))
        // A hardware notch wins over the floating flag.
        #expect(NotchOutline(hardwareNotchTopInset: 37, isFloatingSliver: true, kind: kind) == .silhouette(top: 10, bottom: br))
        #expect(NotchOutline(hardwareNotchTopInset: 0, isFloatingSliver: false, kind: kind) == .pill(top: 10, bottom: br, topConcavity: 1))
        #expect(NotchOutline(hardwareNotchTopInset: 0, isFloatingSliver: true, kind: kind) == .pill(top: br, bottom: br, topConcavity: 0))
    }

    // Tests `hw <= 1` for the no-notch branch.
    @Test func thresholdIsExclusive() {
        #expect(NotchOutline(hardwareNotchTopInset: 1, isFloatingSliver: false, kind: .idle) == .pill(top: 10, bottom: 14, topConcavity: 1))
        #expect(NotchOutline(hardwareNotchTopInset: 1.01, isFloatingSliver: false, kind: .idle) == .silhouette(top: 10, bottom: 14))
    }

    @Test func typeErasedShapeDrawsTheSameOutline() {
        let frame = CGRect(x: 0, y: 0, width: 206, height: 34)
        let silhouette = NotchOutline.silhouette(top: 10, bottom: 14).shape.path(in: frame)
        #expect(steps(silhouette) == steps(NotchSilhouetteShape(topCornerRadius: 10, bottomCornerRadius: 14).path(in: frame)))
        let pill = NotchOutline.pill(top: 14, bottom: 14, topConcavity: 0).shape.path(in: frame)
        #expect(steps(pill) == steps(NotchPillShape(topCornerRadius: 14, bottomCornerRadius: 14, topConcavity: 0).path(in: frame)))
    }
}
