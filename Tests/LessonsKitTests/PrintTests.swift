import CoreGraphics
import CoreText
import Foundation
import Metal
import QuartzCore
import Testing
@testable import LessonsKit

@Suite("Polaroid layout")
struct LessonPrintLayoutTests {
    /// S 1440×900: width 460.8, margin 21, photo 418.8×262, caption 71, height 21 + 262 + 71.
    @Test func cardOnATypicalScreen() {
        let layout = LessonPrintLayout(screenSize: CGSize(width: 1440, height: 900))
        #expect(layout.cardSize == CGSize(width: 460.8, height: 354))
        #expect(isClose(Double(layout.photoRect.minX), 21))
        #expect(isClose(Double(layout.photoRect.minY), 71))
        #expect(isClose(Double(layout.photoRect.width), 418.8))
        #expect(isClose(Double(layout.photoRect.height), 262))
        #expect(isClose(Double(layout.captionRect.minX), 21))
        #expect(layout.captionRect.minY == 0)
        #expect(isClose(Double(layout.captionRect.width), 418.8))
        #expect(isClose(Double(layout.captionRect.height), 71))
    }

    @Test func widthIsClampedBetween300And560() {
        #expect(LessonPrintLayout(screenSize: CGSize(width: 800, height: 600)).cardSize.width == 300)
        #expect(LessonPrintLayout(screenSize: CGSize(width: 3000, height: 1600)).cardSize.width == 560)
    }

    @Test func thePictureHasTheScreensShape() {
        let layout = LessonPrintLayout(screenSize: CGSize(width: 1600, height: 1000))
        #expect(isClose(Double(layout.photoRect.width / layout.photoRect.height), 1.6, accuracy: 0.01))
    }

    @Test func aspectIsFlooredAt0Point2() {
        let layout = LessonPrintLayout(cardWidth: 100, aspect: 0.01)
        // Margin 5 (4.5 rounds away from zero), photo 90 wide, 90 / 0.2 tall.
        #expect(layout.photoRect.height == 450)
    }

    @Test func aZeroHeightScreenDoesNotDivideByZero() {
        let layout = LessonPrintLayout(screenSize: CGSize(width: 1000, height: 0))
        #expect(layout.cardSize.height.isFinite)
    }
}

@Suite("Polaroid placement")
struct LessonPrintPlacementTests {
    private let screen = LessonScreen(
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875)
    )

    @Test func topInsetPrefersSafeAreaThenMenuBarThen24() {
        var candidate = screen
        candidate.safeAreaTop = 37
        #expect(LessonPrintPlacement.topInset(screen: candidate) == 37)
        #expect(LessonPrintPlacement.topInset(screen: screen) == 25)
        let bare = LessonScreen(frame: screen.frame, visibleFrame: screen.frame)
        #expect(LessonPrintPlacement.topInset(screen: bare) == 24)
    }

    @Test func positionsOnThePanel() {
        let layout = LessonPrintLayout(screenSize: screen.frame.size)
        let placement = LessonPrintPlacement(screen: screen, layout: layout)
        #expect(placement.containerFrame == CGRect(x: 0, y: 0, width: 1440, height: 875))
        #expect(placement.cardFrame.minX == 490)
        #expect(placement.cardFrame.minY == 309)
        #expect(placement.home == CGPoint(x: 720, y: 882))
        #expect(isClose(placement.dockedScale, 68 / 460.8))
        #expect(isClose(placement.dockedHeight, 354 * 68 / 460.8))
        #expect(placement.cardPosition == CGPoint(x: placement.cardFrame.midX, y: placement.cardFrame.maxY))
    }
}

@Suite("Print timeline")
struct LessonPrintTimelineTests {
    @Test func theGrowPathMatchesTheContractsTimes() {
        let timeline = LessonPrintTimeline(path: .grow, start: 100)
        #expect(isClose(timeline.flightStart, 100.62))
        #expect(isClose(timeline.swingStart, 101.24))
        #expect(isClose(timeline.tuckStart, 101.79))
        #expect(isClose(timeline.finish, 102.08))
    }

    /// The warp path holds the flight until the warp has landed and rested: 0.04 + 0.55 + 0.4.
    @Test func theWarpPathStartsTheFlightLater() {
        let timeline = LessonPrintTimeline(path: .warp, start: 100)
        #expect(isClose(timeline.warpStart, 100.04))
        #expect(isClose(timeline.warpEnd, 100.59))
        #expect(isClose(timeline.flightStart, 100.99))
        #expect(isClose(timeline.dimEnd, 101.41))
        #expect(isClose(timeline.swingStart, 101.61))
        #expect(isClose(timeline.tuckStart, 102.16))
        #expect(isClose(timeline.finish, 102.45))
    }

    @Test func reduceMotionFinishesAt1Point45() {
        #expect(isClose(LessonPrintTimeline(path: .reduceMotion, start: 100).finish, 101.45))
    }

    @Test func pathChoice() {
        #expect(LessonPrintTimeline.path(reduceMotion: true, hasWarp: true) == .reduceMotion)
        #expect(LessonPrintTimeline.path(reduceMotion: true, hasWarp: false) == .reduceMotion)
        #expect(LessonPrintTimeline.path(reduceMotion: false, hasWarp: true) == .warp)
        #expect(LessonPrintTimeline.path(reduceMotion: false, hasWarp: false) == .grow)
    }

    @Test func warpProgressClampsAndStopsAfter0Point63() {
        #expect(LessonPrintTimeline.warpProgress(elapsed: -1).progress == 0)
        #expect(!LessonPrintTimeline.warpProgress(elapsed: -1).isFinished)
        #expect(isClose(Double(LessonPrintTimeline.warpProgress(elapsed: 0.275).progress), 0.5, accuracy: 1e-6))
        #expect(LessonPrintTimeline.warpProgress(elapsed: 0.6).progress == 1)
        #expect(!LessonPrintTimeline.warpProgress(elapsed: 0.6).isFinished)
        #expect(LessonPrintTimeline.warpProgress(elapsed: 0.63).isFinished)
    }
}

@MainActor
@Suite("Print scene")
struct LessonPrintSceneTests {
    private let screen = LessonScreen(
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875)
    )

    private func scene(_ path: LessonPrintTimeline.Path, warpLayer: CALayer? = nil) -> (scene: LessonPrintScene, root: CALayer, timeline: LessonPrintTimeline, placement: LessonPrintPlacement) {
        let root = CALayer()
        root.bounds = CGRect(origin: .zero, size: screen.frame.size)
        let placement = LessonPrintPlacement(screen: screen, layout: LessonPrintLayout(screenSize: screen.frame.size))
        let timeline = LessonPrintTimeline(path: path, start: 100)
        let scene = LessonPrintScene(root: root, placement: placement, timeline: timeline, scale: 2, cardImage: Fixtures.image(), titleImage: Fixtures.image(), warpLayer: warpLayer)
        return (scene, root, timeline, placement)
    }

    private func keyframes(_ animation: CAAnimation?) -> CAKeyframeAnimation? {
        animation as? CAKeyframeAnimation
    }

    @Test func layersAreBuiltAsTheContractLists() {
        let (scene, root, _, placement) = scene(.grow)
        #expect(root.sublayers?.first === scene.containerLayer)
        #expect(scene.containerLayer.frame == placement.containerFrame)
        #expect(scene.containerLayer.masksToBounds)
        #expect(scene.cardLayer.superlayer === scene.containerLayer)
        #expect(scene.cardLayer.anchorPoint == CGPoint(x: 0.5, y: 1))
        #expect(scene.cardLayer.position == placement.cardPosition)
        #expect(scene.cardLayer.sublayers?.first === scene.paperLayer)
        #expect(scene.cardLayer.sublayers?.last === scene.titleLayer)
        #expect(scene.paperLayer.contentsScale == 2)
        #expect(scene.paperLayer.contents != nil)
        #expect(scene.paperLayer.shadowOpacity == 0.34)
        #expect(scene.paperLayer.shadowRadius == 12)
        #expect(scene.paperLayer.shadowOffset == CGSize(width: 0, height: -5))
        #expect(scene.paperLayer.shadowPath != nil)
    }

    @Test func growPops() throws {
        let (scene, _, _, _) = scene(.grow)
        let fade = try #require(scene.cardLayer.animation(forKey: "fade-100.0") as? CABasicAnimation)
        #expect(fade.fromValue as? Float == 0)
        #expect(fade.toValue as? Float == 1)
        #expect(fade.beginTime == 100)
        #expect(fade.duration == 0.2)
        #expect(fade.fillMode == .both)
        #expect(!fade.isRemovedOnCompletion)

        let grow = try #require(scene.cardLayer.animation(forKey: "grow") as? CABasicAnimation)
        #expect(grow.keyPath == "transform.scale")
        #expect(grow.fromValue as? Double == 0.88)
        #expect(grow.toValue as? Int == 1)
        #expect(grow.duration == 0.3)
        #expect(grow.beginTime == 100)
        #expect(grow.fillMode == .backwards)
        #expect(controlPoints(grow.timingFunction) == [0.2, 0.9, 0.3, 1])
    }

    @Test func theFlightCurvesOutAndUpToHome() throws {
        let (scene, _, timeline, placement) = scene(.grow)
        let flight = try #require(scene.cardLayer.animation(forKey: "flight") as? CAAnimationGroup)
        #expect(flight.duration == 0.62)
        #expect(flight.beginTime == timeline.flightStart)
        #expect(flight.fillMode == .both)
        #expect(!flight.isRemovedOnCompletion)
        #expect(controlPoints(flight.timingFunction) == [0.42, 0, 0.2, 1])

        let animations = try #require(flight.animations)
        let position = try #require(animations[0] as? CAKeyframeAnimation)
        #expect(position.keyPath == "position")
        #expect(position.calculationMode == .paced)
        var points: [CGPoint] = []
        position.path?.applyWithBlock { element in
            let kind = element.pointee.type
            let count = kind == .addCurveToPoint ? 3 : (kind == .closeSubpath ? 0 : 1)
            for index in 0..<count {
                points.append(element.pointee.points[index])
            }
        }
        let start = placement.cardPosition
        #expect(points == [
            start,
            CGPoint(x: start.x + 1440 * 0.15, y: start.y + 900 * 0.05),
            CGPoint(x: 720 + 1440 * 0.02, y: 882 - 900 * 0.2),
            CGPoint(x: 720, y: 882),
        ])

        let scale = try #require(animations[1] as? CABasicAnimation)
        #expect(scale.keyPath == "transform.scale")
        #expect(scale.fromValue as? Int == 1)
        #expect(isClose(try #require(scale.toValue as? Double), 68 / 460.8))

        let rotation = try #require(animations[2] as? CAKeyframeAnimation)
        #expect(rotation.keyPath == "transform.rotation.z")
        #expect(numbers(rotation.values) == [0, -0.1, 0.04, 0])
        #expect(rotation.keyTimes == [0, 0.35, 0.8, 1])
    }

    @Test func theSwingSettlesOnItsClip() throws {
        let (scene, _, timeline, placement) = scene(.grow)
        let swing = try #require(scene.cardLayer.animation(forKey: "swing") as? CAAnimationGroup)
        #expect(swing.duration == 0.55)
        #expect(swing.beginTime == timeline.swingStart)
        #expect(swing.fillMode == .forwards)
        #expect(!swing.isRemovedOnCompletion)

        let animations = try #require(swing.animations)
        let rotation = try #require(animations[0] as? CAKeyframeAnimation)
        #expect(rotation.keyPath == "transform.rotation.z")
        #expect(numbers(rotation.values) == [0, 0.13, -0.09, 0.05, -0.02, 0])
        #expect(rotation.keyTimes == [0, 0.18, 0.42, 0.64, 0.84, 1])
        #expect(rotation.timingFunctions?.count == 5)

        let bounce = try #require(animations[1] as? CAKeyframeAnimation)
        #expect(bounce.keyPath == "position.y")
        #expect(bounce.values as? [CGFloat] == [placement.home.y, placement.home.y - 3, placement.home.y])
        #expect(bounce.keyTimes == [0, 0.3, 1])
        #expect(bounce.timingFunctions?.count == 2)
    }

    /// The docked card's bottom is then six points above the clip, so nothing is left hanging.
    @Test func theTuckGoesUpBehindTheClip() throws {
        let (scene, _, timeline, placement) = scene(.grow)
        let tuck = try #require(scene.cardLayer.animation(forKey: "tuck") as? CABasicAnimation)
        #expect(tuck.keyPath == "position.y")
        #expect(tuck.fromValue as? CGFloat == placement.home.y)
        let target = try #require(tuck.toValue as? Double)
        #expect(isClose(target, Double(placement.home.y) + placement.dockedHeight + 6))
        #expect(target - placement.dockedHeight > Double(placement.containerFrame.maxY), "fully out of the clip")
        #expect(tuck.duration == 0.24)
        #expect(tuck.beginTime == timeline.tuckStart)
        #expect(tuck.fillMode == .forwards)
        #expect(!tuck.isRemovedOnCompletion)
        #expect(controlPoints(tuck.timingFunction) == [0.5, 0, 0.9, 0.5])
    }

    @Test func theWarpPathHasDimWarpCardFlashInThatOrder() throws {
        let warpLayer = CALayer()
        let (scene, root, _, _) = scene(.warp, warpLayer: warpLayer)
        let dim = try #require(scene.dimLayer)
        let flash = try #require(scene.flashLayer)
        #expect(root.sublayers == [dim, warpLayer, scene.containerLayer, flash])
        #expect(warpLayer.frame == root.bounds)
        #expect(warpLayer.contentsScale == 2)
    }

    /// Up to 0.3 by 0.34 s, held until the flight starts, gone by 1.41 s.
    @Test func dimKeysAreDerivedFromTheTimeline() throws {
        let (scene, _, _, _) = scene(.warp)
        let dim = try #require(scene.dimLayer)
        #expect(dim.backgroundColor == CGColor(gray: 0, alpha: 1))
        #expect(dim.opacity == 0)
        let animation = try #require(keyframes(dim.animation(forKey: "dim")))
        #expect(animation.keyPath == "opacity")
        #expect(numbers(animation.values) == [0, 0.3, 0.3, 0])
        #expect(animation.beginTime == 100)
        #expect(isClose(animation.duration, 1.41))
        let keys = try #require(animation.keyTimes).map(\.doubleValue)
        #expect(keys[0] == 0)
        #expect(isClose(keys[1], 0.34 / 1.41))
        #expect(isClose(keys[2], 0.99 / 1.41))
        #expect(keys[3] == 1)
        #expect(animation.fillMode == .both)
        #expect(!animation.isRemovedOnCompletion)
    }

    @Test func theCardStaysHiddenUntilTheWarpLands() throws {
        let (scene, _, timeline, _) = scene(.warp)
        let hidden = try #require(scene.cardLayer.animation(forKey: "hidden") as? CABasicAnimation)
        #expect(hidden.keyPath == "opacity")
        #expect(hidden.fromValue as? Int == 0)
        #expect(hidden.toValue as? Int == 0)
        #expect(hidden.beginTime == 100)
        #expect(isClose(hidden.duration, 0.59))
        #expect(hidden.fillMode == .backwards)

        let title = try #require(scene.titleLayer.animation(forKey: "fade-\(timeline.warpEnd)") as? CABasicAnimation)
        #expect(title.beginTime == timeline.warpEnd)
        #expect(title.duration == 0.25)
        #expect(title.fromValue as? Float == 0)
        #expect(title.toValue as? Float == 1)
    }

    @Test func theFlashIsShortAndWhite() throws {
        let (scene, _, _, _) = scene(.warp)
        let flash = try #require(scene.flashLayer)
        #expect(flash.backgroundColor == CGColor(gray: 1, alpha: 1))
        let animation = try #require(keyframes(flash.animation(forKey: "flash")))
        #expect(numbers(animation.values) == [0, 0.32, 0])
        #expect(animation.keyTimes == [0, 0.3, 1])
        #expect(animation.beginTime == 100)
        #expect(animation.duration == 0.22)
    }

    @Test func reduceMotionOnlyFades() throws {
        let (scene, _, _, _) = scene(.reduceMotion)
        #expect(scene.dimLayer == nil)
        #expect(scene.flashLayer == nil)
        #expect(scene.cardLayer.animation(forKey: "flight") == nil)
        #expect(scene.cardLayer.animation(forKey: "grow") == nil)
        let fadeIn = try #require(scene.cardLayer.animation(forKey: "fade-100.0") as? CABasicAnimation)
        #expect(fadeIn.duration == 0.2)
        let fadeOut = try #require(scene.cardLayer.animation(forKey: "fade-101.1") as? CABasicAnimation)
        #expect(fadeOut.beginTime == 101.1)
        #expect(fadeOut.duration == 0.3)
        #expect(fadeOut.fromValue as? Float == 1)
        #expect(fadeOut.toValue as? Float == 0)
    }

    @Test func soundsAreTheContractsCuesAndLevels() {
        #expect(HelpiiLessonPrinter.skillUpVolume == 0.30)
        #expect(HelpiiLessonPrinter.textReceiveVolume == 0.32)
    }
}

@Suite("Polaroid images")
struct LessonPrintImageTests {
    private let layout = LessonPrintLayout(cardWidth: 400, aspect: 1.6)

    @Test func theCardIsPaperWithAPlaceholderPhoto() throws {
        let image = try #require(LessonPrintImages.card(picture: nil, layout: layout, scale: 2))
        #expect(image.width == 800)
        let pixels = rgba(of: image)

        let photo = pixel(pixels, x: Int(layout.photoRect.midX * 2), yFromBottom: Int(layout.photoRect.midY * 2))
        #expect(abs(photo.r - 237) <= 1, "0.93")
        #expect(abs(photo.g - 240) <= 1, "0.94")
        #expect(abs(photo.b - 245) <= 1, "0.96")

        let caption = pixel(pixels, x: Int(layout.captionRect.midX * 2), yFromBottom: Int(layout.captionRect.midY * 2))
        #expect(abs(caption.r - 253) <= 1, "0.992")
        #expect(abs(caption.g - 252) <= 1, "0.988")
        #expect(abs(caption.b - 248) <= 1, "0.972")
    }

    @Test func thePictureFillsThePhoto() throws {
        let picture = Fixtures.image(width: 8, height: 8, red: 1, green: 0, blue: 0)
        let image = try #require(LessonPrintImages.card(picture: picture, layout: layout, scale: 1))
        let pixels = rgba(of: image)
        let photo = pixel(pixels, x: Int(layout.photoRect.midX), yFromBottom: Int(layout.photoRect.midY))
        #expect(photo.r > 250)
        #expect(photo.g < 5)
    }

    @Test func titleFontFollowsTheCaptionWithAFloor() {
        // A caption of 61 gives 28.06. A tiny card floors at 11.
        #expect(isClose(LessonPrintImages.titleFontSize(layout: layout), Double(layout.captionRect.height) * 0.46))
        #expect(LessonPrintImages.titleFontSize(layout: LessonPrintLayout(cardWidth: 50, aspect: 1)) == 11)
    }

    @Test func theTitleIsInkOnAClearSheetInsideTheCaption() throws {
        let image = try #require(LessonPrintImages.title("Tides", layout: layout, scale: 2) { LessonPrintImages.defaultTitleFont(size: $0) })
        let pixels = rgba(of: image)
        var inked = 0
        var outside = 0
        for y in 0..<pixels.height {
            for x in 0..<pixels.width where pixel(pixels, x: x, yFromBottom: y).a > 0 {
                if CGFloat(y) / 2 < layout.captionRect.maxY {
                    inked += 1
                } else {
                    outside += 1
                }
            }
        }
        #expect(inked > 0)
        #expect(outside == 0, "nothing above the caption strip")
        #expect(pixel(pixels, x: 2, yFromBottom: pixels.height - 2).a == 0, "clear elsewhere")
    }

    @Test func aLongTitleIsCutToFit() throws {
        let long = String(repeating: "A very long title ", count: 30)
        let image = try #require(LessonPrintImages.title(long, layout: layout, scale: 1) { LessonPrintImages.defaultTitleFont(size: $0) })
        let pixels = rgba(of: image)
        var minX = pixels.width
        var maxX = 0
        for y in 0..<pixels.height {
            for x in 0..<pixels.width where pixel(pixels, x: x, yFromBottom: y).a > 0 {
                minX = min(minX, x)
                maxX = max(maxX, x)
            }
        }
        #expect(CGFloat(maxX - minX) <= layout.captionRect.width * 0.94 + 2)
        #expect(minX >= Int(layout.captionRect.minX), "centred, not spilling")
    }

    @Test func aZeroSizedCardDrawsNothing() {
        let layout = LessonPrintLayout(cardWidth: 0, aspect: 1)
        #expect(LessonPrintImages.card(picture: nil, layout: layout, scale: 2) == nil)
    }
}

@Suite("Warp")
struct HelpiiLessonWarpTests {
    @Test func uniformsAre80Bytes() {
        #expect(MemoryLayout<LessonWarpUniforms>.stride == 0x50)
        #expect(MemoryLayout<LessonWarpUniforms>.offset(of: \.focus) == 48)
        #expect(MemoryLayout<LessonWarpUniforms>.offset(of: \.progress) == 56)
        #expect(MemoryLayout<LessonWarpUniforms>.offset(of: \.shadowAlpha) == 68)
        #expect(MemoryLayout<LessonWarpUniforms>.offset(of: \.shadowDrop) == 72)
    }

    @Test func threeShadowPassesThenThePicture() {
        let target = CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25)
        let photo = CGRect(x: 0.1, y: 0.2, width: 0.8, height: 0.7)
        let passes = LessonWarpUniforms.passes(progress: 0.5, target: target, photo: photo, paper: LessonPrintImages.paperColor)
        #expect(passes.map(\.shadowDrop) == [0.003, 0.007, 0.012, 0])
        #expect(passes.map(\.shadowAlpha) == [0.07, 0.055, 0.04, 0])
        #expect(passes.allSatisfy { $0.progress == 0.5 && $0.columns == 56 && $0.rows == 36 })
        #expect(passes[0].focus == SIMD2(0.5, 0.625), "the card's middle")
        #expect(passes[0].target == SIMD4(0.25, 0.5, 0.5, 0.25))
        #expect(isClose(Double(passes[0].paper.x), 0.992, accuracy: 1e-5))
        #expect(passes[0].paper.w == 1)
    }

    @Test func aGridOf56By36TwoTrianglesEach() {
        #expect(LessonWarpUniforms.verticesPerPass == 56 * 36 * 6)
    }

    @Test func rectsAreFractionsOfTheScreenAndCard() {
        let screen = LessonScreen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875))
        let layout = LessonPrintLayout(screenSize: screen.frame.size)
        let placement = LessonPrintPlacement(screen: screen, layout: layout)
        let rects = LessonWarpUniforms.normalizedRects(placement: placement, layout: layout)
        #expect(isClose(Double(rects.target.minX), 490.0 / 1440))
        #expect(isClose(Double(rects.target.minY), 309.0 / 900))
        #expect(isClose(Double(rects.target.width), 460.8 / 1440))
        #expect(isClose(Double(rects.target.height), 354.0 / 900))
        #expect(isClose(Double(rects.photo.minX), 21 / 460.8))
        #expect(isClose(Double(rects.photo.minY), 71.0 / 354))
    }

    /// The independently written shader compiles and draws. Runs only where a Metal device exists.
    @Test func theShaderDrawsTheSheetAndTheCard() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return }
        let picture = Fixtures.image(width: 64, height: 64, red: 1, green: 0, blue: 0)
        let warp = try HelpiiLessonWarp(picture: picture, drawableSize: CGSize(width: 256, height: 256), device: device)
        warp.target = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        warp.photo = CGRect(x: 0.1, y: 0.3, width: 0.8, height: 0.6)

        func render(progress: Float) throws -> (bytes: [UInt8], width: Int, height: Int) {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 256, height: 256, mipmapped: false)
            descriptor.usage = [.renderTarget]
            descriptor.storageMode = .shared
            let target = try #require(device.makeTexture(descriptor: descriptor))
            let buffer = try #require(queue.makeCommandBuffer())
            warp.encode(progress: progress, into: target, commandBuffer: buffer)
            buffer.commit()
            buffer.waitUntilCompleted()
            var bytes = [UInt8](repeating: 0, count: 256 * 256 * 4)
            target.getBytes(&bytes, bytesPerRow: 256 * 4, from: MTLRegionMake2D(0, 0, 256, 256), mipmapLevel: 0)
            return (bytes, 256, 256)
        }

        // BGRA, row 0 at the top.
        func color(_ data: (bytes: [UInt8], width: Int, height: Int), x: Int, yFromBottom y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
            let offset = ((data.height - 1 - y) * data.width + x) * 4
            return (Int(data.bytes[offset + 2]), Int(data.bytes[offset + 1]), Int(data.bytes[offset]), Int(data.bytes[offset + 3]))
        }

        let start = try render(progress: 0)
        let corner = color(start, x: 4, yFromBottom: 4)
        #expect(corner.r > 240 && corner.a > 240, "at 0 the picture covers the whole screen")

        let end = try render(progress: 1)
        let outside = color(end, x: 8, yFromBottom: 8)
        #expect(outside.a == 0, "at 1 the screen around the card is clear")
        // Photo centre in screen fractions: 0.25 + 0.5 × (0.1 + 0.4), 0.25 + 0.5 × (0.3 + 0.3).
        let inPhoto = color(end, x: Int(0.5 * 256), yFromBottom: Int(0.55 * 256))
        #expect(inPhoto.r > 240 && inPhoto.g < 15, "the picture sits in the photo rect")
        // The caption strip: 0.25 + 0.5 × 0.15 up the screen.
        let inCaption = color(end, x: Int(0.5 * 256), yFromBottom: Int(0.325 * 256))
        #expect(inCaption.r > 240 && inCaption.g > 240 && inCaption.b > 230, "paper around the photo")
    }

    @Test func pipelineFromTheSourceHasTheContractsBlending() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        _ = try HelpiiLessonWarp.makePipeline(device: device)
        #expect(HelpiiLessonWarp.pixelFormat == .bgra8Unorm)
    }
}
