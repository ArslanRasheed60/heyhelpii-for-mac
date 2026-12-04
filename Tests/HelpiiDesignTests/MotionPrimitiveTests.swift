import AppKit
import QuartzCore
import SwiftUI
import Testing
@testable import HelpiiDesign

@MainActor
@Suite(.serialized)
struct MotionPrimitiveTests {
    @Test func pingPongBuildsContractAnimations() throws {
        let scale = CoreAnimationPingPongTrack.handoffDot[0].animation(size: CGSize(width: 8, height: 8))
        #expect(scale.keyPath == "transform" && scale.duration == 0.8 && scale.autoreverses && scale.repeatCount == .infinity && !scale.isRemovedOnCompletion)
        let from = try #require(scale.fromValue as? NSValue).caTransform3DValue
        #expect(from.m11 == 0.85)
        let fade = CoreAnimationPingPongTrack.skillShimmerRow[0].animation(size: .zero)
        #expect(fade.keyPath == "opacity" && fade.duration == 0.9)
        #expect(fade.fromValue as? CGFloat == 1 && fade.toValue as? CGFloat == 0.45)
    }

    @Test func pingPongRestsAtFromValuesWithoutAWindow() {
        let view = CoreAnimationPingPongHostView(frame: NSRect(x: 0, y: 0, width: 8, height: 8))
        view.tracks = CoreAnimationPingPongTrack.handoffDot
        view.hostingView.wantsLayer = true
        view.reinstall()
        #expect(view.hostingView.layer?.opacity == 0.55)
        #expect(view.hostingView.layer?.animationKeys() == nil)
    }

    @Test func orbitPathMatchesGlyphNumbers() {
        let path = CoreAnimationOrbitPath.skill(index: 1, count: 4, baseOffset: 0.5)
        #expect(path.orbitRadius == 44 && path.bobAmplitude == 2.5)
        #expect(abs(path.orbitAngleOffset - (0.5 + .pi / 2)) < 1e-9)
        #expect(abs(path.bobPhaseOffset - 2.1) < 1e-9)
        let orbit = path.orbitAnimation(time: 0, sign: 1)
        #expect(abs(orbit.duration - 11.424) < 0.001)
        #expect(orbit.isAdditive && orbit.values?.count == 97)
        #expect(abs(path.bobAnimation(time: 0, sign: 1).duration - 3.927) < 0.001)
        let at = path.position(at: 0)
        #expect(abs(at.x - 44 * cos(0.5 + .pi / 2)) < 1e-6)
    }

    @Test func orbitPhaseStaysPositive() {
        let phase = CoreAnimationOrbitPath.phaseOffset(duration: 10, time: 0, speed: 1, offset: -.pi / 2)
        #expect(abs(phase - 7.5) < 1e-9)
    }

    @Test func phaseBarsAndDotsMatchTables() {
        #expect(PillPhaseMotion.barSamples.count == 37 && PillPhaseMotion.barSamples[0] == 5 && abs(PillPhaseMotion.barSamples[18] - 13) < 1e-6)
        #expect(PillPhaseMotion.dotSamples.count == 49)
        #expect(abs(PillPhaseMotion.dotSamples[12] - 1) < 0.0001 && abs(PillPhaseMotion.dotSamples[36] - 0.35) < 0.0001)
        let bar = PillPhaseMotion.barAnimation(index: 2, isEnergetic: true, time: 0)
        #expect(abs(bar.duration - .pi / 7) < 1e-9)
        #expect(abs(bar.timeOffset - (1.8 / 7)) < 1e-9)
        let slow = PillPhaseMotion.barAnimation(index: 0, isEnergetic: false, time: 0)
        #expect(abs(slow.duration - .pi / 4.2) < 1e-9)
        let dot = PillPhaseMotion.dotAnimation(index: 1, time: 0)
        #expect(abs(dot.timeOffset - ((2 * .pi - 0.8) / 3.4)) < 1e-9)
    }

    @Test func phaseViewLaysOutRestingPieces() {
        let view = PillPhaseLayerView(frame: NSRect(x: 0, y: 0, width: 17.5, height: 16))
        view.kind = .bars(isEnergetic: false)
        view.rebuild()
        #expect(view.pieces.map(\.bounds.height) == PillPhaseMotion.barRest)
        #expect(view.pieces[1].position.x == 1.25 + 5)
        view.kind = .dots
        view.rebuild()
        #expect(view.pieces.count == 3 && view.pieces[0].opacity == 0.7 && view.pieces[2].position.x == (17.5 - 20.5) / 2 + 2.25 + 16)
    }

    @Test func breathingMatchesContract() {
        let animation = HelpiiBreathingMotion.animation()
        #expect(animation.duration == 1.7 && animation.autoreverses)
        #expect(animation.fromValue as? [NSNumber] == [-0.45, -0.22, 0])
        #expect(animation.toValue as? [NSNumber] == [1, 1.22, 1.45])
        let font = HelpiiBreathingMotion.font(size: 13, italic: false)
        let size = HelpiiBreathingMotion.size(text: "hello", font: font, proposedWidth: 2)
        #expect(size.width == 2)
        let view = HelpiiBreathingTextView(frame: .zero)
        view.apply(text: "a", font: font, rest: .white, light: .white, breathes: false)
        #expect(view.lightLayer.isHidden)
    }

    @Test func morphTokens() {
        let words = HelpiiTextMorphIdentity.tokens("hi  there", byWord: true)
        #expect(words.map(\.text) == ["hi", "  ", "there"])
        #expect(words[2].range == NSRange(location: 4, length: 5))
        let characters = HelpiiTextMorphIdentity.tokens("a👍b", byWord: false)
        #expect(characters.map(\.text) == ["a", "👍", "b"])
        #expect(characters[2].range.location == 3)
    }

    @Test func morphMatchKeepsPrefixSuffixAndMovedTokens() {
        let map = HelpiiTextMorphIdentity.match(old: ["a", "b", "c", "d"], new: ["a", "c", "x", "b", "d"])
        #expect(map[0] == 0)
        #expect(map[4] == 3)
        #expect(map[1] == 2)
        #expect(map[3] == 1)  // Moved token keeps identity through the fill pass.
        #expect(map[2] == nil)
        // Above the table limit only prefix and suffix survive.
        let big = (0..<70).map { "o\($0)" }, other = (0..<70).map { "n\($0)" }
        #expect(HelpiiTextMorphIdentity.match(old: ["p"] + big, new: ["p"] + other) == [0: 0])
    }

    @Test func morphViewRasterizesAndReusesLayers() throws {
        let view = HelpiiTextMorphView(frame: NSRect(x: 0, y: 0, width: 300, height: 40))
        view.update(text: "Connecting now", font: .systemFont(ofSize: 13), color: .white, duration: 2, animated: false, animatesReflow: true, byWord: true)
        #expect(view.duration == 0.5)  // min(0.5, …)
        view.layout()
        #expect(view.painted.count == 2)
        let first = try #require(view.painted.first?.layer)
        view.update(text: "Connecting soon", font: .systemFont(ofSize: 13), color: .white, duration: 0.28, animated: false, animatesReflow: true, byWord: true)
        view.layout()
        #expect(view.painted.count == 2)
        #expect(view.painted.first?.layer === first)
        #expect(view.layer?.sublayers?.count == 2)
    }

    @Test func morphingFallsBackToPlainText() {
        #expect(HelpiiMorphingText.usesPlainText(count: 513, layoutDirection: .leftToRight))
        #expect(HelpiiMorphingText.usesPlainText(count: 3, layoutDirection: .rightToLeft))
        #expect(!HelpiiMorphingText.usesPlainText(count: 512, layoutDirection: .leftToRight))
    }
}
