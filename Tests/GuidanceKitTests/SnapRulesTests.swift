import CoreGraphics
import Testing

@testable import GuidanceKit

@Suite struct SnapRulesTests {
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let model = CGRect(x: 300, y: 800, width: 100, height: 30)

    @Test func controlsQualifyAndContainersDoNot() {
        #expect(GuidedSnapRules.isCandidate(role: "AXButton", actions: []))
        #expect(!GuidedSnapRules.isCandidate(role: "AXWebArea", actions: ["AXPress"]))
        #expect(GuidedSnapRules.isCandidate(role: "AXGroup", actions: ["AXPress"]))
        #expect(!GuidedSnapRules.isCandidate(role: "AXStaticText", actions: []))
    }

    @Test func aMatchingControlIsAccepted() {
        #expect(GuidedSnapRules.accepts(frame: CGRect(x: 295, y: 798, width: 110, height: 34), modelBox: model, screen: screen))
    }

    @Test func tooSmallTooLargeOrElsewhereIsRefused() {
        #expect(!GuidedSnapRules.accepts(frame: CGRect(x: 340, y: 810, width: 6, height: 6), modelBox: model, screen: screen))
        // Half the screen: over the 25% cap.
        #expect(!GuidedSnapRules.accepts(frame: CGRect(x: 0, y: 400, width: 1512, height: 491), modelBox: model, screen: screen))
        // Over 8 times the model's area.
        #expect(!GuidedSnapRules.accepts(frame: CGRect(x: 200, y: 700, width: 400, height: 200), modelBox: model, screen: screen))
        // Right size, but the model's centre is not in it.
        #expect(!GuidedSnapRules.accepts(frame: CGRect(x: 600, y: 800, width: 100, height: 30), modelBox: model, screen: screen))
    }

    @Test func aBoxUnderSixPointsFallsBackToThePoint() {
        let mapping = GuidedCoordinateMapping(imageSize: CGSize(width: 1280, height: 831), displayFrame: screen)
        #expect(mapping.boxRect(CGRect(x: 10, y: 10, width: 4, height: 30)) == nil)
        #expect(mapping.boxRect(CGRect(x: 10, y: 10, width: 40, height: 30)) != nil)
        let request = GuidedTargetRequest(
            modelPoint: CGPoint(x: 640, y: 415), modelRadius: 20, modelBox: CGRect(x: 10, y: 10, width: 2, height: 2), label: "x", spokenInstruction: nil,
            isHover: false, followUpRound: 0, mapping: mapping, source: .screenDrawing)
        let target = request.makeTarget(id: .init(), now: .init())
        #expect(target.elementFrame == nil)
        #expect(abs(target.screenLocation.x - mapping.point(CGPoint(x: 640, y: 415)).x) < 0.001)
    }
}
