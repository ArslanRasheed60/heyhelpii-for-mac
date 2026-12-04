import AppKit
import SwiftUI
import Testing
@testable import HelpiiDesign

@Suite struct BrandMarkShapeTests {
    @Test func introMarkIsARoundedTrianglePointingRight() {
        // Side 40 in a 40 × 60 box, centred (20, 30). Half height 20; the tip at 20 + 40·√3/4 ≈ 37.32 is rounded in.
        let box = HelpiiIntroMark().path(in: CGRect(x: 0, y: 0, width: 40, height: 60)).boundingRect
        #expect(box.minX > 2.6 && box.maxX < 37.33 && box.maxX > 30)
        #expect(box.minY > 10 && box.maxY < 50)
        #expect(abs(box.midY - 30) < 0.001)
    }

    @Test func shapeIsTheIconsFaceFittedIntoItsBox() {
        // The ⌃ ⌃ ⌥ face. Content box 31.5 × 26 into 63 × 52: scale 2, no centring offset.
        let path = HelpiiBrandMarkShape().path(in: CGRect(x: 0, y: 0, width: 63, height: 52))
        var first: CGPoint?
        path.forEach { element in
            if first == nil, case let .move(to: point) = element { first = point }
        }
        // The left eye starts at icon (24, 43): design (9.75, 9.476…) → ((9.75-8.25)·2, (9.476-2.5)·2).
        #expect(close(first!.x, 3, tolerance: 0.0001))
        #expect(close(first!.y, (4 + 10 * 23.0 / 42 - 2.5) * 2, tolerance: 0.0001))
        let bounds = path.boundingRect
        // Top of the eyes (design y 4), bottom of the mouth (icon y 75), right end (icon x 76).
        #expect(close(bounds.minY, 3, tolerance: 0.0001))
        #expect(close(bounds.maxY, (4 + 42 * 23.0 / 42 - 2.5) * 2, tolerance: 0.0001))
        #expect(close(bounds.maxX, (9.75 + 52 * 23.0 / 42 - 8.25) * 2, tolerance: 0.0001))
    }

    @MainActor
    @Test func viewSize() {
        #expect(fittingSize(HelpiiBrandMark(width: 63, lineWidth: 2.4)) == CGSize(width: 63, height: 52))
        #expect(HelpiiBrandMark.height(width: 31.5) == 26)
    }

    @Test func gradientStops() {
        let stops = HelpiiBrandMark.gradientStops
        #expect(stops.map(\.location) == [0, 0.55, 1])
        #expect(stops[0].color == rgb(255, 255, 255))
        #expect(stops[1].color == rgb(0xC2, 0xDB, 0xFF))
        #expect(stops[2].color == rgb(0x86, 0xB6, 0xFF))
    }

    @Test func layerGeometry() {
        // w 48: h 31, unit scales, line width 3 × weight; centered in 58 × 41.
        let geometry = HelpiiBrandMarkLayerGeometry(markWidth: 48, strokeWeight: 1.35, bounds: CGSize(width: 58, height: 41))
        #expect(geometry.height == 31)
        #expect(geometry.scaleX == 1)
        #expect(geometry.scaleY == 1)
        #expect(close(geometry.lineWidth, 4.05, tolerance: 0.0001))
        #expect(geometry.originX == 5)
        #expect(geometry.originY == 5)
    }

    @Test func theFaceIsTheAppIconsDrawing() {
        // The icon's strokes (Resources/Brand/draw-app-icon.swift), mapped by 23/42 into the design box.
        typealias D = HelpiiBrandMarkDesign
        #expect(D.leftEye[1] == CGPoint(x: 9.75 + 10 * D.iconScale, y: 4))
        #expect(D.rightEye.map(\.x) == [56, 66, 76].map { 9.75 + ($0 - 24) * D.iconScale })
        #expect(D.mouth.count == 4 && D.mouthBar.count == 2)
        #expect(D.mouth[3].y == D.fromIcon(72, 75).y)
        // Everything sits inside 48 × 31 with room for a 3-unit round cap.
        for point in D.leftEye + D.rightEye + D.mouth + D.mouthBar + D.dots {
            #expect(point.x - 1.5 >= 0 && point.x + 1.5 <= 48 && point.y - 1.5 >= 0 && point.y + 1.5 <= 31)
        }
    }
}

@Suite struct BrandMarkTimelineTests {
    typealias Timeline = HelpiiBrandMarkTimeline

    @Test func resamplingKeepsCornersAndCount() {
        let mouth = Timeline.resample(HelpiiBrandMarkDesign.mouth, count: Timeline.mouthPointCount)
        #expect(mouth.count == 17)
        for corner in HelpiiBrandMarkDesign.mouth { #expect(mouth.contains(corner)) }
        let eye = Timeline.resample(HelpiiBrandMarkDesign.leftEye, count: Timeline.eyePointCount)
        #expect(eye.count == 9 && eye[4] == HelpiiBrandMarkDesign.leftEye[1])
    }

    @Test func pointCountsNeverChangeAcrossPoses() {
        // Core Animation only morphs paths with the same element count.
        for frame in Timeline.Idle.keyframes + Timeline.Working.keyframes {
            #expect(frame.pose.leftEye.count == Timeline.eyePointCount)
            #expect(frame.pose.rightEye.count == Timeline.eyePointCount)
            #expect(frame.pose.mouth.count == Timeline.mouthPointCount)
            #expect(frame.pose.mouthBar.count == Timeline.barPointCount)
        }
    }

    @Test func idleWinksTwiceThenSmiles() {
        let frames = Timeline.Idle.keyframes
        #expect(frames.first?.time == 0 && frames.last?.time == Timeline.Idle.length && Timeline.Idle.length == 7.2)
        #expect(frames.first?.pose == Timeline.face && frames.last?.pose == Timeline.face)
        #expect(frames.filter { $0.pose == Timeline.wink }.map(\.time) == [1.15, 1.35, 2.65, 2.85])
        #expect(frames.filter { $0.pose == Timeline.smile }.map(\.time) == [4.3, 5.8])
        // No eye slide or head tilt any more: the left eye never moves.
        #expect(frames.allSatisfy { $0.pose.leftEye == Timeline.face.leftEye })
        // The wink shuts the right eye flat; the smile hides the Option sign's top bar.
        #expect(Timeline.wink.rightEye.allSatisfy { $0.y == Timeline.wink.rightEye[0].y })
        #expect(Timeline.smile.mouthBarOpacity == 0 && Timeline.face.mouthBarOpacity == 1)
        #expect(Timeline.smile.mouth.first == HelpiiBrandMarkDesign.smileStart && Timeline.smile.mouth.last == HelpiiBrandMarkDesign.smileEnd)
    }

    @Test func workingGoesDotsFaceIdleDots() {
        let frames = Timeline.Working.keyframes
        let times = frames.map(\.time)
        #expect(zip(times, times.dropFirst()).allSatisfy { $0 < $1 })
        #expect(times.first == 0 && times.last == Timeline.Working.length && Timeline.Working.length == 11.8)
        #expect(frames.first?.pose == Timeline.dots() && frames.last?.pose == Timeline.dots())
        // The face at 2.4 s, the whole idle loop, the face again at 9.6 s, dots from 10.2 s.
        let idle = frames.filter { $0.time >= 2.4 && $0.time <= 9.6 }
        #expect(idle.map(\.pose) == Timeline.Idle.keyframes.map(\.pose))
        #expect(idle.map(\.time) == Timeline.Idle.keyframes(startingAt: 2.4).map(\.time))
        #expect(frames.first { $0.time == 10.2 }?.pose == Timeline.dots())
        // While dots, they hop left, middle, right.
        #expect(frames[1].pose == Timeline.dots(hop: 0) && frames[2].pose == Timeline.dots(hop: 1) && frames[3].pose == Timeline.dots(hop: 2))
        #expect(Timeline.dots(hop: 1).mouth[0].y == HelpiiBrandMarkDesign.dots[1].y - HelpiiBrandMarkDesign.dotHop)
        #expect(Timeline.dots().lineWidthScale == 1.9)
    }
}

@MainActor
@Suite struct BrandMarkLayerTests {
    private func hosted(
        isStatic: Bool = false,
        isWorking: Bool = false,
        markWidth: CGFloat = 48,
        inWindow: Bool = true
    ) -> (HelpiiBrandMarkNSView, NSWindow) {
        _ = NSApplication.shared
        let view = HelpiiBrandMarkNSView(frame: CGRect(x: 0, y: 0, width: markWidth, height: markWidth * 31 / 48))
        view.apply(
            markWidth: markWidth,
            strokeColor: NSColor.white.cgColor,
            isStatic: isStatic,
            isWorking: isWorking,
            strokeWeight: 1,
            recolorDuration: nil
        )
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        if inWindow { window.contentView?.addSubview(view) }
        return (view, window)
    }

    @Test func layerTreeOrder() {
        let (view, _) = hosted()
        #expect(view.layer?.sublayers == [
            view.mouthLayer, view.mouthBarLayer, view.leftEyeLayer, view.rightEyeLayer, view.shutLeftEyeLayer, view.shutRightEyeLayer,
        ])
    }

    @Test func hostIsFlippedAndNeverHit() {
        let (view, _) = hosted()
        #expect(view.isFlipped)
        #expect(view.hitTest(CGPoint(x: 5, y: 5)) == nil)
    }

    @Test func idleLoopMovesEveryPartForSevenPointTwoSeconds() throws {
        let (view, _) = hosted()
        for layer in [view.leftEyeLayer, view.rightEyeLayer, view.mouthLayer, view.mouthBarLayer] {
            let loop = try #require(layer.animation(forKey: "brandMarkLoop") as? CAAnimationGroup)
            #expect(loop.duration == 7.2)
            #expect(loop.repeatCount == .infinity)
            #expect(loop.isRemovedOnCompletion == false)
            let paths = try #require(loop.animations?.first as? CAKeyframeAnimation)
            #expect(paths.keyPath == "path" && paths.values?.count == HelpiiBrandMarkTimeline.Idle.keyframes.count)
        }
        #expect((view.mouthBarLayer.animation(forKey: "brandMarkLoop") as? CAAnimationGroup)?.animations?.count == 3)
        #expect((view.mouthLayer.animation(forKey: "brandMarkLoop") as? CAAnimationGroup)?.animations?.count == 2)
        #expect(view.shutLeftEyeLayer.animation(forKey: "brandMarkLoop") == nil)
    }

    @Test func workingLoopRunsElevenPointEightSeconds() throws {
        let (view, _) = hosted(isWorking: true)
        let mouth = try #require(view.mouthLayer.animation(forKey: "brandMarkLoop") as? CAAnimationGroup)
        #expect(mouth.duration == 11.8)
        #expect((mouth.animations?.first as? CAKeyframeAnimation)?.values?.count == HelpiiBrandMarkTimeline.Working.keyframes.count)
        let widths = try #require(mouth.animations?.last as? CAKeyframeAnimation)
        #expect(widths.keyPath == "lineWidth" && (widths.values?.first as? Double) == 3 * 1.9)
    }

    @Test func staticAndWindowlessInstallNothing() {
        for (view, _) in [hosted(isStatic: true), hosted(inWindow: false)] {
            #expect(view.mouthLayer.animation(forKey: "brandMarkLoop") == nil)
            #expect(view.leftEyeLayer.opacity == 1)
            #expect(view.shutLeftEyeLayer.opacity == 0)
            #expect(view.mouthBarLayer.opacity == 1)
        }
    }

    @Test func tapBlinkOnlyOnChangeAndWhenAllowed() throws {
        let (view, _) = hosted()
        view.applyBlinkTrigger(0, canPlay: true)
        #expect(view.leftEyeLayer.animation(forKey: "brandMarkTapBlink") == nil)
        view.applyBlinkTrigger(1, canPlay: false)
        #expect(view.leftEyeLayer.animation(forKey: "brandMarkTapBlink") == nil)
        // The trigger was stored while playing was refused, so repeating it does nothing.
        view.applyBlinkTrigger(1, canPlay: true)
        #expect(view.leftEyeLayer.animation(forKey: "brandMarkTapBlink") == nil)
        view.applyBlinkTrigger(2, canPlay: true)
        let blink = try #require(view.shutRightEyeLayer.animation(forKey: "brandMarkTapBlink") as? CAKeyframeAnimation)
        #expect(blink.duration == 0.36)
        #expect(blink.calculationMode == .discrete)
        #expect(blink.values as? [Double] == [1, 0, 1, 0])
    }

    @Test func tapBlinkIsSuppressedWhileWorking() {
        let (view, _) = hosted(isWorking: true)
        view.applyBlinkTrigger(1, canPlay: true)
        #expect(view.leftEyeLayer.animation(forKey: "brandMarkTapBlink") == nil)
    }

    @Test func recolorAnimatesOnlyWhenAskedAndChanged() throws {
        let (view, _) = hosted()
        func apply(_ color: NSColor, duration: Double?) {
            view.apply(markWidth: 48, strokeColor: color.cgColor, isStatic: false, isWorking: false, strokeWeight: 1, recolorDuration: duration)
        }
        apply(.white, duration: 0.28)
        #expect(view.mouthLayer.animation(forKey: "brandMarkRecolor") == nil)
        apply(.red, duration: nil)
        #expect(view.mouthLayer.animation(forKey: "brandMarkRecolor") == nil)
        apply(.blue, duration: 0.28)
        let recolor = try #require(view.shutLeftEyeLayer.animation(forKey: "brandMarkRecolor") as? CABasicAnimation)
        #expect(recolor.duration == 0.28)
        #expect(view.mouthLayer.strokeColor == NSColor.blue.cgColor)
    }

    @Test func stillFaceIsDrawnAtTheIconsPoints() throws {
        let (view, _) = hosted(markWidth: 48)
        #expect(view.mouthLayer.lineWidth == 3)
        let bar = try #require(view.mouthBarLayer.path?.boundingBox)
        #expect(close(bar.minX, HelpiiBrandMarkDesign.mouthBar[0].x, tolerance: 0.0001))
        #expect(close(bar.maxX, HelpiiBrandMarkDesign.mouthBar[1].x, tolerance: 0.0001))
    }

}

@Suite struct ConsentReplyLabelTests {
    @Test func markedMessagesShowTheirLabels() {
        #expect(ConsentReplyLabel.label(for: "  [Mac control allowed for this turn] go on") == "You let it use your Mac")
        #expect(ConsentReplyLabel.label(for: "[Helpii handled this step on your screen] HeyHelpii drove the user's screen") == "HeyHelpii did this on your Mac")
        #expect(ConsentReplyLabel.label(for: ConsentReplyLabel.declineMessage) == "You said not now")
        #expect(ConsentReplyLabel.declineMessage == "Not now. Finish it without taking over my Mac, and let me know what you managed to finish.")
        #expect(ConsentReplyLabel.label(for: "Make it blue") == nil)
        #expect(ConsentReplyLabel.shown("Make it blue") == "Make it blue")
    }
}

/// Build list 177.
@MainActor @Suite struct LiveLineGlyphTests {
    @Test func everyKindIsASymbolOrTheWorkingMark() {
        for kind in HelpiiLiveLineGlyph.Kind.allCases {
            switch HelpiiLiveLineGlyph.drawing(kind) {
            case .symbol(let name):
                #expect(kind != .thinking)
                #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name) is a symbol")
            case .workingMark:
                #expect(kind == .thinking)
            }
        }
        #expect(HelpiiLiveLineGlyph.drawing(.search) == .symbol("magnifyingglass"))
        #expect(HelpiiLiveLineGlyph.drawing(.thinking) == .workingMark)
        // The working mark's line matches the symbols' 1.6 line: 18 wide strokes 18·3/48·weight.
        let weight = HelpiiBrandMarkLayerGeometry.strokeWeight(markWidth: 18, lineWidth: 1.6)
        #expect(abs(HelpiiBrandMarkLayerGeometry(markWidth: 18, strokeWeight: weight, bounds: CGSize(width: 18, height: 18)).lineWidth - 1.6) < 0.0001)
        #expect(HelpiiLiveLineView<EmptyView>.identity(text: "searching flights", kind: .search, batchID: nil) == "searching flightssearch")
        #expect(HelpiiLiveLineView<EmptyView>.identity(text: "x", kind: .read, batchID: "p1") == "p1")
    }

    private func brandMarks(in view: NSView) -> [HelpiiBrandMarkNSView] {
        (view as? HelpiiBrandMarkNSView).map { [$0] } ?? view.subviews.flatMap(brandMarks(in:))
    }

    @Test func everyKindFillsItsSquareAndThinkingPlaysTheWorkingLoop() {
        for kind in HelpiiLiveLineGlyph.Kind.allCases {
            let host = NSHostingView(rootView: HelpiiLiveLineGlyphView(kind: kind, size: 18, ink: .black))
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize == CGSize(width: 18, height: 18), "\(kind)")
            let marks = brandMarks(in: host)
            if kind == .thinking {
                #expect(marks.count == 1 && marks.allSatisfy(\.isWorking))
            } else {
                #expect(marks.isEmpty)
            }
        }
    }

    @Test func theLineKeepsItsSize() {
        let host = NSHostingView(rootView: HelpiiLiveLineView(kind: .thinking, text: "thinking", ink: .black).frame(width: 240))
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width == 240 && host.fittingSize.height >= 18)
    }

    @Test func theLineDrawsItsGlyph() throws {
        let view = HStack(spacing: 12) {
            ForEach(HelpiiLiveLineGlyph.Kind.allCases, id: \.self) { kind in
                HelpiiLiveLineGlyphView(kind: kind, size: 18, ink: .black)
            }
        }
        .padding(8)
        .background(Color.white)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        let image = try #require(renderer.cgImage)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("live-line-glyphs.png"))
        }
        #expect(image.width > 0)
    }
}

/// Build list 183.
@MainActor @Suite struct HandShapeTests {
    @Test func theWobblyRectStaysWithinItsWobbleAndRepeats() {
        let rect = CGRect(x: 10, y: 10, width: 80, height: 40)
        let path = HelpiiWobblyRect(seed: 3, wobble: 2.2).path(in: rect)
        #expect(path.boundingRect.insetBy(dx: -0.001, dy: -0.001).contains(rect.insetBy(dx: 2.2, dy: 2.2)))
        #expect(rect.insetBy(dx: -2.2, dy: -2.2).contains(path.boundingRect))
        #expect(path == HelpiiWobblyRect(seed: 3, wobble: 2.2).path(in: rect))
        #expect(path != HelpiiWobblyRect(seed: 4, wobble: 2.2).path(in: rect))
    }

    @Test func theRingRunsPastItsStart() {
        let points = HelpiiHandRing.points(in: CGRect(x: 0, y: 0, width: 40, height: 30), seed: 5, overshoot: 0.16)
        #expect(points.count == 41)
        let view = HStack(spacing: 16) {
            HelpiiHandRingShape(seed: 1).stroke(Color.red, lineWidth: 2).frame(width: 60, height: 36)
            HelpiiWobblyRect(seed: 9, wobble: 2.2).stroke(Color.black.opacity(0.7), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)).frame(width: 80, height: 50)
        }
        .padding(12)
        .background(Color.white)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        if let image = renderer.cgImage, let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("hand-shapes.png"))
        }
    }
}
