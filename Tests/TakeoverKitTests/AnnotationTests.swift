import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import TakeoverKit

private let screen = CGRect(x: 0, y: 0, width: 2000, height: 1000)

private func stroke(_ points: [(CGFloat, CGFloat)], dwells: [AnnotationDwell] = []) -> AnnotationStroke {
    AnnotationStroke(
        points: points.map { CGPoint(x: $0.0, y: $0.1) }, pointTimes: points.indices.map(Double.init), startTime: 0,
        endTime: Double(points.count), dwells: dwells)
}

private func circlePoints(center: CGPoint, radius: CGFloat, count: Int = 40, turns: Double = 1) -> [(CGFloat, CGFloat)] {
    (0..<count).map { index in
        let angle = Double(index) / Double(count - 1) * 2 * .pi * turns
        return (center.x + radius * cos(angle), center.y + radius * sin(angle))
    }
}

@Suite("Annotation engine")
struct AnnotationEngineTests {
    private func started(at p: CGPoint = .zero) -> AnnotationEngine {
        var engine = AnnotationEngine()
        engine.start(at: p)
        return engine
    }

    @Test func noStrokeBelowEightPoints() {
        var engine = started()
        #expect(engine.sample(CGPoint(x: 7.9, y: 0), at: 1) == .armed)
        #expect(engine.strokes.isEmpty)
        engine.end(at: 2)
        #expect(engine.strokes.isEmpty)
    }

    @Test func strokeStartsAtEightWithHoldStartAndPoint() {
        var engine = started(at: CGPoint(x: 1, y: 1))
        #expect(engine.sample(CGPoint(x: 9, y: 1), at: 5) == .strokeStarted)
        #expect(engine.strokes.count == 1)
        #expect(engine.strokes[0].points == [CGPoint(x: 1, y: 1), CGPoint(x: 9, y: 1)])
        #expect(engine.strokes[0].pointTimes == [5, 5])
        #expect(engine.dwellAnchor == CGPoint(x: 9, y: 1))
    }

    @Test func pointsNeedOnePointFiveSpacing() {
        var engine = started()
        _ = engine.sample(CGPoint(x: 10, y: 0), at: 1)
        #expect(engine.sample(CGPoint(x: 11.4, y: 0), at: 2) == .strokeUpdated)
        #expect(engine.strokes[0].points.count == 2)
        #expect(engine.strokes[0].endTime == 1)
        _ = engine.sample(CGPoint(x: 11.5, y: 0), at: 3)
        #expect(engine.strokes[0].points.count == 3)
        #expect(engine.strokes[0].endTime == 3)
    }

    @Test func oneHoldMakesOneStroke() {
        var engine = started()
        for index in 1...50 { _ = engine.sample(CGPoint(x: Double(index) * 20, y: 0), at: Double(index)) }
        #expect(engine.strokes.count == 1)
    }

    @Test func dwellRecordedOnLeavingTwelvePointsAfterMinimumTime() {
        var engine = started()
        _ = engine.sample(CGPoint(x: 10, y: 0), at: 1)
        _ = engine.sample(CGPoint(x: 22, y: 0), at: 1.5)  // exactly 12: not beyond
        #expect(engine.strokes[0].dwells.isEmpty)
        _ = engine.sample(CGPoint(x: 22.1, y: 0), at: 1.6)
        #expect(engine.strokes[0].dwells.count == 1)
        #expect(engine.strokes[0].dwells[0].location == CGPoint(x: 10, y: 0))
        #expect(abs(engine.strokes[0].dwells[0].duration - 0.6) < 1e-9)
    }

    @Test func briefStopIsNotADwell() {
        var engine = started()
        _ = engine.sample(CGPoint(x: 10, y: 0), at: 1)
        _ = engine.sample(CGPoint(x: 30, y: 0), at: 1.34)
        #expect(engine.strokes[0].dwells.isEmpty)
    }

    @Test func endRecordsTheFinalDwellAndKeepsStrokes() {
        var engine = started()
        _ = engine.sample(CGPoint(x: 10, y: 0), at: 1)
        engine.end(at: 1.35)
        #expect(engine.strokes[0].dwells.count == 1)
        #expect(!engine.isWatchingCursor)
        #expect(engine.sample(CGPoint(x: 100, y: 0), at: 2) == .ignored)
        #expect(engine.strokes[0].points.count == 2)
    }

    @Test func cancelClearsAndStartClearsEarlierStrokes() {
        var engine = started()
        _ = engine.sample(CGPoint(x: 10, y: 0), at: 1)
        engine.start(at: .zero)
        #expect(engine.strokes.isEmpty)
        _ = engine.sample(CGPoint(x: 10, y: 0), at: 1)
        engine.cancel()
        #expect(engine == AnnotationEngine())
    }
}

@Suite("Annotation gesture words")
struct AnnotationGestureTests {
    @Test func regionNames() {
        func name(_ x: CGFloat, _ yFromTop: CGFloat) -> String {
            AnnotationGesture.regionName(CGPoint(x: x, y: 1000 - yFromTop), screens: [screen])
        }
        #expect(name(100, 100) == "top-left")
        #expect(name(1000, 100) == "top")
        #expect(name(1900, 100) == "top-right")
        #expect(name(100, 500) == "left")
        #expect(name(1000, 500) == "center")
        #expect(name(1900, 500) == "right")
        #expect(name(100, 900) == "bottom-left")
        #expect(name(1000, 900) == "bottom")
        #expect(name(1900, 900) == "bottom-right")
        // boundaries at 0.34 and 0.67
        #expect(name(679, 500) == "left")
        #expect(name(680, 500) == "center")
        #expect(name(1339, 500) == "center")
        #expect(name(1340, 500) == "right")
    }

    @Test func regionUsesTheContainingScreenThenFirstThenUnit() {
        let second = CGRect(x: 2000, y: 0, width: 1000, height: 1000)
        #expect(AnnotationGesture.regionName(CGPoint(x: 2900, y: 500), screens: [screen, second]) == "right")
        #expect(AnnotationGesture.regionName(CGPoint(x: -50, y: 500), screens: [screen, second]) == "left")
        #expect(AnnotationGesture.regionName(CGPoint(x: 0.5, y: 0.5), screens: []) == "center")
    }

    @Test func shapeThresholds() {
        #expect(AnnotationGesture.shape(of: []) == .scribble)
        #expect(AnnotationGesture.shape(of: [.zero]) == .scribble)
        #expect(AnnotationGesture.shape(of: [.zero, CGPoint(x: 0.5, y: 0.5)]) == .scribble)  // diagonal <= 1
        #expect(AnnotationGesture.shape(of: [.zero, CGPoint(x: 100, y: 19)]) == .line)
        let pts = stroke(circlePoints(center: CGPoint(x: 500, y: 500), radius: 100)).points
        #expect(AnnotationGesture.shape(of: pts) == .circle)
    }

    @Test func partialArcOverOnePointTwoFivePiIsACircleByWinding() {
        // 0.7 of a turn: ends far enough from the start that only the winding rule can qualify it.
        let arc = stroke(circlePoints(center: CGPoint(x: 500, y: 500), radius: 100, turns: 0.7)).points
        #expect(abs(AnnotationGesture.winding(of: arc)) >= 1.25 * .pi)
        #expect(AnnotationGesture.shape(of: arc) == .circle)
    }

    @Test func nearlyClosedPathIsACircleByDistance() {
        let path = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100), CGPoint(x: 30, y: 30)]
        #expect(AnnotationGesture.shape(of: path) == .circle)
    }

    @Test func openZigZagIsAScribble() {
        let path = [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 60), CGPoint(x: 100, y: 0), CGPoint(x: 150, y: 60), CGPoint(x: 200, y: 0)]
        #expect(AnnotationGesture.shape(of: path) == .scribble)
    }

    @Test func windingSumsWrappedSteps() {
        let square = [CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1), CGPoint(x: -1, y: 0), CGPoint(x: 0, y: -1), CGPoint(x: 1, y: 0)]
        #expect(abs(AnnotationGesture.winding(of: square) - 2 * .pi) < 0.5)
    }

    @Test func sentenceNilWithNoQualifyingStroke() {
        #expect(AnnotationGesture.sentence(strokes: [], screens: [screen]) == nil)
        #expect(AnnotationGesture.sentence(strokes: [stroke([(1, 1)])], screens: [screen]) == nil)
    }

    @Test func lineAcrossRegionsSentence() {
        let sentence = AnnotationGesture.sentence(strokes: [stroke([(100, 500), (1900, 500)])], screens: [screen])
        #expect(sentence == "While asking, the user drew a line from the left toward the right. Take this as precisely what they mean to point at.")
    }

    @Test func lineInsideOneRegion() {
        let part = AnnotationGesture.part(for: stroke([(800, 500), (1200, 500)]), screens: [screen])
        #expect(part == "drew a line across the center area")
    }

    @Test func circleUsesTheCentroidRegion() {
        let part = AnnotationGesture.part(for: stroke(circlePoints(center: CGPoint(x: 1000, y: 500), radius: 100)), screens: [screen])
        #expect(part == "circled the center area")
    }

    @Test func scribbleAppendsMovementWhenRegionsDiffer() {
        let part = AnnotationGesture.part(for: stroke([(100, 300), (600, 700), (1000, 300), (1400, 700), (1900, 300)]), screens: [screen])
        #expect(part == "scribbled over the center area, moving from the bottom-left toward the bottom-right")
    }

    @Test func longestDwellIsRoundedToATenth() {
        let dwells = [AnnotationDwell(location: CGPoint(x: 1900, y: 900), duration: 0.5), AnnotationDwell(location: CGPoint(x: 100, y: 500), duration: 1.26)]
        let part = AnnotationGesture.part(for: stroke([(800, 500), (1200, 500)], dwells: dwells), screens: [screen])
        #expect(part == "drew a line across the center area, pausing about 1.3s on the left")
    }

    @Test func pluralCopyListsOrdinals() {
        let sentence = AnnotationGesture.sentence(strokes: [stroke([(800, 500), (1200, 500)]), stroke([(100, 500), (1900, 500)])], screens: [screen])
        #expect(sentence == "While asking, the user drew 2 marks in order — first drew a line across the center area, then drew a line from the left toward the right. Take this as precisely what they mean to point at.")
    }

    @Test func inkCenterForTheTutorialNote() {
        #expect(AnnotationGesture.inkCenter(strokes: [stroke([(0, 0), (10, 20)])]) == CGPoint(x: 5, y: 10))
        // Has no point-count filter: every point of every stroke counts.
        #expect(AnnotationGesture.inkCenter(strokes: [stroke([(4, 6)])]) == CGPoint(x: 4, y: 6))
        #expect(AnnotationGesture.inkCenter(strokes: [stroke([(0, 0), (10, 0)]), stroke([(30, 40)])]) == CGPoint(x: 15, y: 20))
        #expect(AnnotationGesture.inkCenter(strokes: []) == nil)
        #expect(AnnotationGesture.inkCenter(strokes: [stroke([])]) == nil)
    }

    @Test func turnTexts() {
        #expect(AnnotationTurnText.stableNote(gesture: "G") == "\nWhile asking, they marked an area of the screen: G")
        #expect(AnnotationTurnText.highlight(gesture: "G", elements: nil) == ["gesture": "G", "text": ""])
        #expect(AnnotationTurnText.gestureLog(nil) == "[Annotation] PTT gesture summary: <none — user drew nothing>")
        let size = CGSize(width: 1000, height: 500)
        #expect(AnnotationTurnText.captureLabel("Screen 1", pixelSize: size, isCursorScreen: false, activeAppName: "A", activeAppBundle: "b", gesture: "G", elements: "E") == "Screen 1 (image dimensions: 1000x500 pixels)")
        #expect(AnnotationTurnText.captureLabel("Screen 1", pixelSize: size, isCursorScreen: true, activeAppName: "A", activeAppBundle: "b", gesture: "G", elements: "E") == "Screen 1 (image dimensions: 1000x500 pixels) — active app: A (b) — G — E")
        #expect(AnnotationTurnText.jobBrief("B", gesture: nil, elements: "E") == "B")
        #expect(AnnotationTurnText.jobBrief("B", gesture: "G", elements: nil) == "B\n\nThe user highlighted part of the attached screenshot before handing this off — focus on what they marked. G")
    }
}

@Suite("Annotation ink")
struct AnnotationInkTests {
    @Test func constants() {
        #expect(AnnotationConstants.movementActivationThreshold == 8)
        #expect(AnnotationConstants.highlighterLineWidth == 8)
        #expect(AnnotationConstants.strokeFadeDuration == 1)
        #expect(AnnotationConstants.panelLevel == 1000)
        #expect(AnnotationConstants.settingDefaultsKey == "screenHighlightDrawingDevelopmentPreviewEnabled")
    }

    @Test func alphaFallsLinearlyOverTheFade() {
        #expect(AnnotationInk.alpha(pointTime: 10, now: 10, fade: 1) == 1)
        #expect(AnnotationInk.alpha(pointTime: 10, now: 10.5, fade: 1) == 0.5)
        #expect(AnnotationInk.alpha(pointTime: 10, now: 12, fade: 1) == 0)
        #expect(AnnotationInk.alpha(pointTime: 10, now: 10, fade: 0) == 0)
    }

    @Test func aliveWhileAnyPointIsWithinTheFade() {
        let s = AnnotationStroke(points: [.zero, .zero], pointTimes: [0, 5], startTime: 0, endTime: 5)
        #expect(AnnotationInk.isAlive(strokes: [s], now: 5.9, fade: 1))
        #expect(!AnnotationInk.isAlive(strokes: [s], now: 6.1, fade: 1))
        #expect(!AnnotationInk.isAlive(strokes: [s], now: 5, fade: 0))
        #expect(!AnnotationInk.isAlive(strokes: [], now: 5, fade: 1))
    }

    @Test func visibleRangeKeepsOnePriorPoint() {
        #expect(AnnotationInk.visibleRange(times: [0, 1, 2, 3], now: 3.5, fade: 1) == 2..<4)
        #expect(AnnotationInk.visibleRange(times: [3, 3.1], now: 3.5, fade: 1) == 0..<2)
        #expect(AnnotationInk.visibleRange(times: [0, 1], now: 9, fade: 1) == nil)
    }

    @Test func smoothingPassesThroughKnotsAtSpacedSamples() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 25, y: 0), CGPoint(x: 50, y: 25)]
        let samples = AnnotationInk.smoothed(points: points, times: [0, 1, 2])
        #expect(samples.first?.point == points[0])
        // 25 / 2.5 = 10 samples in the first segment
        #expect(abs(samples[10].point.x - 25) < 1e-6)
        #expect(abs(samples[10].point.y) < 1e-6)
        #expect(abs(samples[10].time - 1) < 1e-9)
        #expect(abs(samples[5].time - 0.5) < 1e-9)
        #expect(abs((samples.last?.point.x ?? 0) - 50) < 1e-6)
    }

    @Test func smoothingCapsSamplesAndFloorsAtOne() {
        let far = AnnotationInk.smoothed(points: [.zero, CGPoint(x: 1000, y: 0)], times: [0, 1])
        #expect(far.count == 49)
        let near = AnnotationInk.smoothed(points: [.zero, CGPoint(x: 0.1, y: 0)], times: [0, 1])
        #expect(near.count == 2)
        let duplicate = AnnotationInk.smoothed(points: [.zero, .zero, .zero], times: [0, 1, 2])
        #expect(duplicate.allSatisfy { $0.point.x.isFinite && $0.point.y.isFinite })
    }

    @Test func runsGroupEqualLevelsAndDropZero() {
        let samples = [
            AnnotationInkSample(point: CGPoint(x: 0, y: 0), time: 0),
            AnnotationInkSample(point: CGPoint(x: 1, y: 0), time: 8),
            AnnotationInkSample(point: CGPoint(x: 2, y: 0), time: 10),
            AnnotationInkSample(point: CGPoint(x: 3, y: 0), time: 10),
            AnnotationInkSample(point: CGPoint(x: 4, y: 0), time: 10),
        ]
        let runs = AnnotationInk.runs(samples: samples, now: 10, fade: 1)
        #expect(runs.map(\.level) == [64 , 128])
        #expect(runs[1].points.count == 3)
    }

    @Test func inkRectInsetsByHalfWidthPlusTwo() {
        let rect = AnnotationInk.inkRect(samples: [AnnotationInkSample(point: CGPoint(x: 10, y: 10), time: 0), AnnotationInkSample(point: CGPoint(x: 20, y: 30), time: 0)], lineWidth: 8)
        #expect(rect == CGRect(x: 4, y: 4, width: 22, height: 32))
        #expect(AnnotationInk.inkRect(samples: [], lineWidth: 8) == nil)
    }
}

// MARK: Manager fakes

@MainActor
private final class FakePointer: AnnotationPointerSourcing {
    var handler: (@MainActor (CGPoint, TimeInterval) -> Void)?
    var rates: [Double] = []
    var stops = 0
    func start(samplesPerSecond: Double, handler: @escaping @MainActor (CGPoint, TimeInterval) -> Void) {
        rates.append(samplesPerSecond)
        self.handler = handler
    }
    func stop() {
        handler = nil
        stops += 1
    }
}

@MainActor
private final class FakeOverlays: AnnotationOverlayPresenting {
    var ensures = 0, orderOuts = 0, removes = 0
    var updates: [(strokes: [AnnotationStroke], color: DriveColor, width: CGFloat, fade: TimeInterval)] = []
    func ensureOverlays() { ensures += 1 }
    func update(strokes: [AnnotationStroke], color: DriveColor, lineWidth: CGFloat, fade: TimeInterval) { updates.append((strokes, color, lineWidth, fade)) }
    func orderOutAll() { orderOuts += 1 }
    func removeAll() { removes += 1 }
}

@MainActor
private final class FakeTimers: AnnotationFadeTimerScheduling {
    final class Handle: AnnotationFadeTimer {
        var deferrals: [TimeInterval] = []
        var invalidated = false
        func deferFire(after seconds: TimeInterval) { deferrals.append(seconds) }
        func invalidate() { invalidated = true }
    }
    var scheduled: [(interval: TimeInterval, first: TimeInterval, handler: @MainActor () -> Void, handle: Handle)] = []
    func scheduleRepeating(interval: TimeInterval, firstFireAfter: TimeInterval, handler: @escaping @MainActor () -> Void) -> any AnnotationFadeTimer {
        let handle = Handle()
        scheduled.append((interval, firstFireAfter, handler, handle))
        return handle
    }
}

private final class FakeSettings: AnnotationSettingStoring {
    var values: [String: Any] = [:]
    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}

@MainActor
private final class AnnotationHarness {
    let pointer = FakePointer()
    let overlays = FakeOverlays()
    let timers = FakeTimers()
    let settings = FakeSettings()
    var uptime: TimeInterval = 100
    var mouse = CGPoint(x: 1000, y: 500)
    lazy var manager = ScreenAnnotationManager(
        pointer: pointer, overlays: overlays, timers: timers, settings: settings,
        uptime: { [unowned self] in self.uptime }, mouseLocation: { [unowned self] in self.mouse }, screens: { [screen] })

    func send(_ point: CGPoint) {
        pointer.handler?(point, uptime)
    }
}

@MainActor
@Suite("Annotation manager")
struct AnnotationManagerTests {
    @Test func settingDefaultsOnAndTurningOffCancels() {
        let h = AnnotationHarness()
        #expect(h.manager.isEnabled)
        h.manager.start(color: ScreenAnnotationManager.cursorColors[0])
        h.send(CGPoint(x: 1100, y: 500))
        h.manager.isEnabled = false
        #expect(h.settings.values["screenHighlightDrawingDevelopmentPreviewEnabled"] as? Bool == false)
        #expect(!h.manager.isEnabled)
        #expect(h.manager.strokes.isEmpty)
        #expect(!h.manager.engine.isWatchingCursor)
    }

    @Test func noPanelUntilEightPoints() {
        let h = AnnotationHarness()
        h.manager.start(color: ScreenAnnotationManager.cursorColors[1])
        #expect(h.pointer.rates == [60])
        h.send(CGPoint(x: 1007, y: 500))
        #expect(h.overlays.ensures == 0)
        #expect(h.overlays.updates.isEmpty)
        h.send(CGPoint(x: 1008, y: 500))
        #expect(h.overlays.ensures == 1)
        #expect(h.overlays.updates.count == 1)
        #expect(h.overlays.updates[0].width == 8)
        #expect(h.overlays.updates[0].fade == 1)
        #expect(h.overlays.updates[0].color == ScreenAnnotationManager.cursorColors[1])
        h.send(CGPoint(x: 1100, y: 500))
        #expect(h.overlays.ensures == 1)
    }

    @Test func timerIsDeferredByMovingThenRepaintsTheTailUntilItFades() {
        let h = AnnotationHarness()
        h.manager.start(color: ScreenAnnotationManager.cursorColors[0])
        h.send(CGPoint(x: 1100, y: 500))
        #expect(h.timers.scheduled.count == 1)
        #expect(abs(h.timers.scheduled[0].interval - 1.0 / 60) < 1e-9)
        #expect(abs(h.timers.scheduled[0].first - 1.5 / 60) < 1e-9)
        h.send(CGPoint(x: 1200, y: 500))
        #expect(h.timers.scheduled.count == 1)
        #expect(h.timers.scheduled[0].handle.deferrals.count == 1)

        // The mouse stopped: the timer's forced update keeps painting, then stops once the ink is gone.
        let updates = h.overlays.updates.count
        h.timers.scheduled[0].handler()
        #expect(h.overlays.updates.count == updates + 1)
        #expect(h.manager.hasFadeTimer)
        h.uptime += 1.5
        h.timers.scheduled.last?.handler()
        #expect(!h.manager.hasFadeTimer)
        #expect(h.timers.scheduled.last?.handle.invalidated == true)
    }

    @Test func endHidesAtOnceAndKeepsStrokes() {
        let h = AnnotationHarness()
        h.manager.start(color: ScreenAnnotationManager.cursorColors[0])
        h.send(CGPoint(x: 1100, y: 500))
        let orderOuts = h.overlays.orderOuts  // start's own cancel counted already
        let removes = h.overlays.removes
        h.manager.end()
        #expect(h.overlays.orderOuts == orderOuts + 1)
        #expect(h.overlays.removes == removes)
        #expect(h.manager.strokes.count == 1)
        #expect(!h.manager.hasFadeTimer)
        #expect(h.pointer.handler == nil)
        #expect(h.manager.gestureSentence() != nil)
    }

    @Test func cancelRemovesEverythingAndNewPressCancelsTheOld() {
        let h = AnnotationHarness()
        h.manager.start(color: ScreenAnnotationManager.cursorColors[0])
        h.send(CGPoint(x: 1100, y: 500))
        h.manager.start(color: ScreenAnnotationManager.cursorColors[2])
        #expect(h.manager.strokes.isEmpty)
        #expect(h.overlays.removes == 2)
        #expect(h.manager.strokeColor == ScreenAnnotationManager.cursorColors[2])
        #expect(h.manager.engine.isWatchingCursor)
        h.manager.cancel()
        #expect(h.manager.gestureSentence() == nil)
    }

    @Test func cursorColorsAreExact() {
        #expect(ScreenAnnotationManager.cursorColors.map(\.red) == [1, 0.2, 0.831, 0.149])
        #expect(ScreenAnnotationManager.cursorColors.map(\.blue) == [0.298, 1, 0.090, 0.506])
    }

    @Test func untouchedDisplaysPassThroughAndNoStrokeLeavesCapturesAlone() throws {
        let h = AnnotationHarness()
        let image = try #require(makeJPEG(width: 200, height: 100, gray: 0.5))
        let touched = DriveScreenCapture(displayID: 1, frame: screen, pixelSize: CGSize(width: 200, height: 100), imageData: image)
        let other = DriveScreenCapture(displayID: 2, frame: CGRect(x: 2000, y: 0, width: 1000, height: 1000), pixelSize: CGSize(width: 200, height: 100), imageData: image)
        #expect(h.manager.annotatedCaptures([touched, other]) == [touched, other])

        h.manager.start(color: DriveColor(red: 1, green: 0, blue: 0))
        h.send(CGPoint(x: 1100, y: 500))
        h.manager.end()
        let result = h.manager.annotatedCaptures([touched, other])
        #expect(result[0].imageData != image)
        #expect(result[1] == other)
        #expect(h.manager.twins.annotatedTwin(of: image) == result[0].imageData)
    }

    @Test func elementsContextUsesAllPointsAndLongestDwell() throws {
        let h = AnnotationHarness()
        let provider = FakeAX()
        provider.trusted = true
        h.manager.start(color: ScreenAnnotationManager.cursorColors[0])
        #expect(h.manager.elementsContext(harvester: AnnotationAccessibilityHarvester(provider: provider)) == nil)
        h.send(CGPoint(x: 1100, y: 600))
        h.uptime += 1
        h.manager.end()
        _ = h.manager.elementsContext(harvester: AnnotationAccessibilityHarvester(provider: provider))
        #expect(provider.queries.first == CGPoint(x: 1100, y: 600))  // the dwell point goes first
    }
}

@Suite("Annotation screenshot")
struct AnnotationCompositeTests {
    @Test func touchTestAllowsEightPointsOutside() {
        let frame = CGRect(x: 100, y: 100, width: 100, height: 100)
        #expect(AnnotationComposite.touches(strokes: [stroke([(92.5, 150), (0, 0)])], displayFrame: frame))
        #expect(!AnnotationComposite.touches(strokes: [stroke([(91, 150), (0, 0)])], displayFrame: frame))
    }

    @Test func compositeBurnsTheWholeStrokeAndKeepsSizeAndFarPixels() throws {
        let image = try #require(makeJPEG(width: 400, height: 200, gray: 0.5))
        let frame = CGRect(x: 1000, y: 0, width: 200, height: 100)  // 2 px per point
        // A horizontal stroke at AppKit y = 75: 25 points below the top, so 50 px from the top of the image.
        let s = stroke([(1020, 75), (1180, 75)])
        let output = try #require(AnnotationComposite.composite(imageData: image, displayFrame: frame, strokes: [s], color: DriveColor(red: 1, green: 0, blue: 0)))
        let pixels = try #require(decode(output))
        #expect(pixels.width == 400)
        #expect(pixels.height == 200)
        let inked = pixels.rgb(x: 200, yFromTop: 50)
        // Over gray 0.5: 0.22 then 0.55 of pure red.
        let expectedRed = (0.5 * 0.78 + 0.22) * 0.45 + 0.55
        let expectedGreen = 0.5 * 0.78 * 0.45
        #expect(abs(inked.r - expectedRed) < 0.08)
        #expect(abs(inked.g - expectedGreen) < 0.08)
        let far = pixels.rgb(x: 200, yFromTop: 170)
        #expect(abs(far.r - 0.5) < 0.05)
        #expect(abs(far.g - 0.5) < 0.05)
        // Width 8 × 2 = 16 px core, 21.6 px under: at 13 px from the center there is no ink.
        let beyond = pixels.rgb(x: 200, yFromTop: 63)
        #expect(abs(beyond.g - 0.5) < 0.06)
    }

    @Test func compositeIsJPEG() throws {
        let image = try #require(makeJPEG(width: 40, height: 20, gray: 0.5))
        let output = try #require(AnnotationComposite.composite(imageData: image, displayFrame: CGRect(x: 0, y: 0, width: 40, height: 20), strokes: [stroke([(0, 0), (40, 20)])], color: DriveColor(red: 0, green: 1, blue: 0)))
        #expect(output.prefix(2) == Data([0xFF, 0xD8]))
        #expect(AnnotationComposite.composite(imageData: Data([1, 2]), displayFrame: .zero, strokes: [], color: DriveColor(red: 0, green: 1, blue: 0)) == nil)
    }

    @MainActor @Test func twinListKeepsTheLastFour() {
        let twins = AnnotatedCaptureTwins()
        for index in 0..<6 { twins.remember(annotated: Data([UInt8(index), 1]), original: Data([UInt8(index)])) }
        #expect(twins.pairs.count == 4)
        #expect(twins.annotatedTwin(of: Data([0])) == nil)
        #expect(twins.annotatedTwin(of: Data([5])) == Data([5, 1]))
    }
}

private func makeJPEG(width: Int, height: Int, gray: CGFloat) -> Data? {
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    context.setFillColor(CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let image = context.makeImage() else { return nil }
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 1.0] as CFDictionary)
    return CGImageDestinationFinalize(destination) ? data as Data : nil
}

private struct Pixels {
    var width: Int
    var height: Int
    var bytes: [UInt8]
    func rgb(x: Int, yFromTop: Int) -> (r: Double, g: Double, b: Double) {
        let offset = (yFromTop * width + x) * 4
        return (Double(bytes[offset]) / 255, Double(bytes[offset + 1]) / 255, Double(bytes[offset + 2]) / 255)
    }
}

private func decode(_ data: Data) -> Pixels? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let drawn: Bool = bytes.withUnsafeMutableBytes { buffer in
        guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return true
    }
    return drawn ? Pixels(width: image.width, height: image.height, bytes: bytes) : nil
}

// MARK: Harvest

private final class FakeElement: AnnotationAXElement {
    let id = UUID()
    var identity: AnyHashable { id }
    var processIdentifier: Int32? = 7
    var role: String?
    var title: String?
    var elementDescription: String?
    var url: String?
    var value: String?
    var windowTitle: String?
    var parent: (any AnnotationAXElement)?
    var line: String?
    init(role: String? = nil, title: String? = nil) {
        self.role = role
        self.title = title
    }
    func textLine(atAppKitPoint point: CGPoint) -> String? { line }
}

private final class FakeAX: AnnotationAXProviding {
    var trusted = true
    var ownProcessIdentifier: Int32 = 1
    var screens: [CGRect] = [screen]
    var elements: [FakeElement] = []
    var queries: [CGPoint] = []
    var isTrusted: Bool { trusted }
    func element(atAppKitPoint point: CGPoint) -> (any AnnotationAXElement)? {
        queries.append(point)
        guard !elements.isEmpty else { return nil }
        return elements[(queries.count - 1) % elements.count]
    }
}

@Suite("Annotation accessibility harvest")
struct AnnotationHarvestTests {
    private let bounds = CGRect(x: 100, y: 100, width: 400, height: 200)

    @Test func refusesUntrustedThinAndHugeRegions() {
        let ax = FakeAX()
        ax.elements = [FakeElement(role: "AXButton", title: "OK")]
        let harvester = AnnotationAccessibilityHarvester(provider: ax)
        ax.trusted = false
        #expect(harvester.harvest(bounds: bounds, focus: nil) == nil)
        #expect(ax.queries.isEmpty)
        ax.trusted = true
        #expect(harvester.harvest(bounds: CGRect(x: 0, y: 0, width: 1, height: 100), focus: nil) == nil)
        #expect(harvester.harvest(bounds: CGRect(x: 0, y: 0, width: 1900, height: 900), focus: nil) == nil)  // 0.855 of the screen
        #expect(harvester.harvest(bounds: CGRect(x: 0, y: 0, width: 1600, height: 1000), focus: nil) != nil)  // exactly 0.8
    }

    @Test func samplesDwellCenterThenGrid() {
        let points = AnnotationAccessibilityHarvester.samplePoints(bounds: bounds, focus: CGPoint(x: 95, y: 100))
        #expect(points.count == 11)
        #expect(points[0] == CGPoint(x: 95, y: 100))
        #expect(points[1] == CGPoint(x: 300, y: 200))
        #expect(points[2] == CGPoint(x: 200, y: 150))
        #expect(points[10] == CGPoint(x: 400, y: 250))
        #expect(AnnotationAccessibilityHarvester.samplePoints(bounds: bounds, focus: CGPoint(x: 91, y: 100)).count == 10)
    }

    @Test func outputFormatsAllFields() {
        let ax = FakeAX()
        let parent = FakeElement()
        parent.url = "https://parent.example/x"
        let link = FakeElement(role: "AXLink", title: "Docs")
        link.value = "the value"
        link.url = " https://a.example "
        link.parent = parent
        ax.elements = [link]
        let output = AnnotationAccessibilityHarvester(provider: ax).harvest(bounds: bounds, focus: nil)
        #expect(output == AnnotationAccessibilityHarvester.outputPrefix + "a link \"Docs\" (value: \"the value\") → https://a.example (linked from https://parent.example/x).")
    }

    @Test func skipsOwnProcessAndNamelessAndDuplicates() {
        let ax = FakeAX()
        let own = FakeElement(role: "AXButton", title: "Own")
        own.processIdentifier = 1
        let nameless = FakeElement(role: "AXGroup")
        let a = FakeElement(role: "AXButton", title: "Same")
        let b = FakeElement(role: "AXButton", title: "Same")
        ax.elements = [own, nameless, a, b]
        let output = AnnotationAccessibilityHarvester(provider: ax).harvest(bounds: bounds, focus: nil)
        #expect(output == AnnotationAccessibilityHarvester.outputPrefix + "a button \"Same\".")
    }

    @Test func stopsAfterSixElements() {
        let ax = FakeAX()
        ax.elements = (0..<9).map { FakeElement(role: "AXButton", title: "B\($0)") }
        let output = AnnotationAccessibilityHarvester(provider: ax).harvest(bounds: bounds, focus: nil)
        #expect(ax.queries.count == 6)
        #expect(output?.components(separatedBy: "; ").count == 6)
    }

    @Test func nothingUsableIsNil() {
        let ax = FakeAX()
        #expect(AnnotationAccessibilityHarvester(provider: ax).harvest(bounds: bounds, focus: nil) == nil)
        #expect(ax.queries.count == 10)
    }

    @Test func labelRules() throws {
        let inWindow = FakeElement(role: "AXStaticText", title: "My Window - Safari")
        inWindow.windowTitle = "my window"
        inWindow.value = "kept"
        let described = try #require(AnnotationAccessibilityHarvester.describe(inWindow, at: .zero))
        #expect(described.label == nil)
        #expect(described.value == "kept")

        let fallback = FakeElement(role: "AXImage")
        fallback.elementDescription = " A cat "
        #expect(AnnotationAccessibilityHarvester.describe(fallback, at: .zero)?.label == "A cat")

        let long = FakeElement(title: String(repeating: "x", count: 121))
        #expect(AnnotationAccessibilityHarvester.describe(long, at: .zero)?.label == String(repeating: "x", count: 120) + "…")
        let exact = FakeElement(title: String(repeating: "x", count: 120))
        #expect(AnnotationAccessibilityHarvester.describe(exact, at: .zero)?.label == String(repeating: "x", count: 120))
    }

    @Test func valueRules() {
        let lined = FakeElement(title: "T")
        lined.line = "line under point"
        lined.value = "whole value"
        #expect(AnnotationAccessibilityHarvester.describe(lined, at: .zero)?.value == "line under point")
        let same = FakeElement(title: "T")
        same.value = "T"
        #expect(AnnotationAccessibilityHarvester.describe(same, at: .zero)?.value == nil)
    }

    @Test func urlRules() {
        let notURL = FakeElement(title: "T")
        notURL.url = "not a url"
        #expect(AnnotationAccessibilityHarvester.describe(notURL, at: .zero)?.url == nil)

        let sameAsParent = FakeElement(title: "T")
        sameAsParent.url = "https://a.example"
        let parent = FakeElement()
        parent.url = "https://a.example"
        sameAsParent.parent = parent
        #expect(AnnotationAccessibilityHarvester.describe(sameAsParent, at: .zero)?.linkURL == nil)

        // Five parents are walked; the sixth is not.
        var chain: FakeElement = FakeElement()
        chain.url = "https://deep.example"
        for _ in 0..<5 {
            let next = FakeElement()
            next.parent = chain
            chain = next
        }
        let leaf = FakeElement(title: "T")
        leaf.parent = chain
        #expect(AnnotationAccessibilityHarvester.describe(leaf, at: .zero)?.linkURL == nil)
        let nearer = FakeElement(title: "T")
        nearer.parent = chain.parent
        #expect(AnnotationAccessibilityHarvester.describe(nearer, at: .zero)?.linkURL == "https://deep.example")
    }

    @Test func roleNouns() {
        let expected: [String?: String] = [
            "AXLink": "link", "AXPopUpButton": "button", "AXMenuButton": "button", "AXText": "text", "AXSearchField": "text field",
            "AXComboBox": "text field", "AXImage": "image", "AXCheckBox": "checkbox", "AXRadioButton": "radio button",
            "AXHeading": "heading", "AXRow": "table cell", "AXMenuItem": "menu item", "AXGroup": "element",
        ]
        for (role, noun) in expected { #expect(AnnotationAccessibilityHarvester.roleNoun(role) == noun) }
        #expect(AnnotationAccessibilityHarvester.roleNoun(nil) == "element")
    }
}
