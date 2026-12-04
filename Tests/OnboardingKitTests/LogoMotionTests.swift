import CoreGraphics
import Testing
@testable import OnboardingKit

/// The onboarding logo's face moves: it winks twice and smiles, on a loop.
@Suite struct LogoMotionTests {
    private let still = OnboardingLogoMotion.still
    private let winking = OnboardingLogoMotion.winking
    private let smiling = OnboardingLogoMotion.smiling

    @Test func theLoopRestsOnTheStillFace() {
        #expect(OnboardingLogoMotion.pose(at: 0) == still)
        #expect(OnboardingLogoMotion.pose(at: 0.5) == still)
        #expect(OnboardingLogoMotion.pose(at: 7.0) == still)
    }

    @Test func itWinksTwiceThenSmiles() {
        #expect(OnboardingLogoMotion.pose(at: 1.25) == winking)
        #expect(OnboardingLogoMotion.pose(at: 2.75) == winking)
        #expect(OnboardingLogoMotion.pose(at: 5.0) == smiling)
        #expect(OnboardingLogoMotion.pose(at: 5.0).mouthBarOpacity == 0)
        #expect(winking != still && smiling != still)
    }

    @Test func aWinkClosesOnlyTheRightEyeAndPassesThroughHalfShut() {
        let halfway = OnboardingLogoMotion.pose(at: 1.075)
        #expect(halfway.leftEye == still.leftEye)
        #expect(halfway.mouth == still.mouth)
        #expect(halfway.rightEye != still.rightEye)
        #expect(halfway.rightEye != winking.rightEye)
        #expect(halfway.rightEye.count == still.rightEye.count)
    }

    @Test func theLoopRepeats() {
        #expect(OnboardingLogoMotion.length == 7.2)
        #expect(OnboardingLogoMotion.pose(at: OnboardingLogoMotion.length + 1.25) == winking)
        #expect(OnboardingLogoMotion.pose(at: OnboardingLogoMotion.length * 3 + 5.0) == smiling)
    }

    /// A time before zero counts back from the end of the loop. The first two land on the wink and on the smile: a
    /// time left where it is, before the first pose, would show the still face instead.
    @Test func aTimeBeforeZeroWrapsBackIntoTheLoop() {
        #expect(OnboardingLogoMotion.pose(at: 1.25 - OnboardingLogoMotion.length) == winking)
        #expect(OnboardingLogoMotion.pose(at: 5.0 - 2 * OnboardingLogoMotion.length) == smiling)
        #expect(OnboardingLogoMotion.pose(at: -0.2) == still)
    }

    /// A time that is not a number has no place in the loop: the face rests.
    @Test func aTimeThatIsNotANumberGivesTheStillFace() {
        #expect(OnboardingLogoMotion.pose(at: .infinity) == still)
        #expect(OnboardingLogoMotion.pose(at: -.infinity) == still)
        #expect(OnboardingLogoMotion.pose(at: .nan) == still)
    }

    @Test func mixingMovesEveryPointPartOfTheWay() {
        #expect(still.mixed(with: winking, amount: 0) == still)
        let half = still.mixed(with: smiling, amount: 0.5)
        #expect(abs(half.mouthBarOpacity - 0.5) < 0.0001)
        for (index, point) in half.mouth.enumerated() {
            #expect(abs(point.x - (still.mouth[index].x + smiling.mouth[index].x) / 2) < 0.0001)
            #expect(abs(point.y - (still.mouth[index].y + smiling.mouth[index].y) / 2) < 0.0001)
        }
    }

    @Test func strokesAreFittedToTheRect() {
        // The left eye starts 9.75 units in and 4 units down in the 48 by 31 design box; at twice the size that doubles.
        let box = OnboardingLogoStrokes(strokes: [still.leftEye]).path(in: CGRect(x: 0, y: 0, width: 96, height: 62)).boundingRect
        #expect(abs(box.minX - 19.5) < 0.01)
        #expect(abs(box.minY - 8) < 0.01)
        #expect(OnboardingLogoStrokes(strokes: [[]]).path(in: CGRect(x: 0, y: 0, width: 96, height: 62)).isEmpty)
    }
}
