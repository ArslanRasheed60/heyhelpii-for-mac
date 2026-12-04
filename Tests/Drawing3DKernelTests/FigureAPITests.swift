import Foundation
import Testing
@testable import Drawing3DKernel

/// `figure()`, `standStage` and the figure's other members.
@Suite struct FigureAPITests {
    private func run1280() -> (FigureRun, FigureMarkLog) {
        (FigureRun(canvasWidth: 1280, canvasHeight: 800), FigureMarkLog())
    }

    // MARK: figure

    @Test func figureWithOptionsFirstStandsAtTheCalmDefault() throws {
        var (run, sink) = run1280()
        let standing = try run.figure(options: [:], sink: &sink)
        #expect(standing?.id == "st1")
        #expect(sink.stageMarks[0].rect == FigureRect(x: 640, y: 112, width: 563, height: 480))
        #expect(sink.stageMarks[0].camera == StageCamera(tilt: 15, fieldOfView: 35, spin: 0.7))
        #expect(sink.stageMarks[0].look == "studio")
        #expect(sink.warnings == ["figure() requires x, y, width and height in pixels; put it on the right side"])
    }

    @Test func defaultRectangleCapsItsSize() throws {
        var run = FigureRun(canvasWidth: 2000, canvasHeight: 1000)
        var sink = FigureMarkLog()
        _ = try run.figure(options: [:], sink: &sink)
        #expect(sink.stageMarks[0].rect == FigureRect(x: 1000, y: 140, width: 620, height: 480))
    }

    @Test func invalidFiguresWarnAndPushNothing() throws {
        var (run, sink) = run1280()
        #expect(try run.figure(x: 0, y: 0, width: 23, height: 100, sink: &sink) == nil)
        #expect(try run.figure(x: 0, y: 0, width: 100, height: 23.9, sink: &sink) == nil)
        #expect(try run.figure(x: .nan, y: 0, width: 100, height: 100, sink: &sink) == nil)
        #expect(try run.figure(x: nil, y: 0, width: 100, height: 100, sink: &sink) == nil)
        #expect(sink.marks.isEmpty)
        #expect(sink.warnings == ["figure() requires x, y, width and height in pixels"])
        #expect(run.stageBoxes.isEmpty)
        // Nothing was counted: the next good figure is st1.
        #expect(try run.figure(x: 0, y: 0, width: 24, height: 24, sink: &sink)?.id == "st1")
    }

    // MARK: standStage

    @Test func cardRectanglePadsAndStaysInsideTheCanvas() {
        #expect(StageStanding.cardRect(for: FigureRect(x: 100, y: 100, width: 200, height: 100), canvasWidth: 1280, canvasHeight: 800)
            == FigureRect(x: 90, y: 90, width: 220, height: 120))
        #expect(StageStanding.cardRect(for: FigureRect(x: 2, y: 3, width: 1276, height: 796), canvasWidth: 1280, canvasHeight: 800)
            == FigureRect(x: 4, y: 4, width: 1272, height: 792))
    }

    @Test func busyTilesAre64WithPartialEdges() {
        // 130 × 70 gives 3 columns and 2 rows.
        var seen: [FigureRect] = []
        let counts = StageStanding.busyTiles(in: FigureRect(x: 0, y: 0, width: 130, height: 70)) { tile in
            seen.append(tile)
            return tile.x == 128 ? 0.5 : 0.02
        }
        #expect(counts.tiles == 6)
        // Exactly 0.02 is not busy.
        #expect(counts.busy == 2)
        #expect(seen[2] == FigureRect(x: 128, y: 0, width: 2, height: 64))
        #expect(seen[5] == FigureRect(x: 128, y: 64, width: 2, height: 6))
    }

    @Test func aCalmScreenFloatsInHostInk() throws {
        var (run, sink) = run1280()
        let environment = StageEnvironment(busyFor: { _ in 0 }, inkFor: { _ in "#123456" }, drawCard: { _, _ in Issue.record("no window") })
        let standing = try #require(try run.figure(x: 0, y: 0, width: 640, height: 640, environment: environment, sink: &sink))
        #expect(standing.ink == "#123456")
        #expect(!standing.windowed)
        #expect(sink.stageMarks[0].card == nil)
        #expect(sink.stageMarks[0].ink == "#123456")
    }

    @Test func inkDefaultsToWhiteWithoutAHostFunction() throws {
        var (run, sink) = run1280()
        #expect(try run.figure(x: 0, y: 0, width: 640, height: 640, sink: &sink)?.ink == "#FFFFFF")
    }

    @Test func eightPercentBusyTilesIsTheThreshold() throws {
        // 100 tiles in a 640×640 rectangle: busy from 8 of them.
        func outcome(busyTiles: Int) throws -> StandingFigure? {
            var (run, sink) = run1280()
            var counter = 0
            let box = MutableCounter()
            let environment = StageEnvironment(busyFor: { _ in
                box.value += 1
                return box.value <= busyTiles ? 1 : 0
            }, drawCard: { _, _ in counter += 1 })
            _ = counter
            return try run.figure(x: 0, y: 0, width: 640, height: 640, environment: environment, sink: &sink)
        }
        #expect(try outcome(busyTiles: 7)?.windowed == false)
        #expect(try outcome(busyTiles: 8)?.windowed == true)
        #expect(try outcome(busyTiles: 8)?.ink == "#30333A")
    }

    @Test func aBusyScreenDrawsItsWindowBeforeTheStage() throws {
        var (run, sink) = run1280()
        var drawnBeforeStage = false
        let environment = StageEnvironment(busyFor: { _ in 1 }, drawCard: { rect, options in
            drawnBeforeStage = rect == FigureRect(x: 10, y: 10, width: 100, height: 100) && options["title"] == "T"
        })
        let standing = try #require(try run.figure(x: 10, y: 10, width: 100, height: 100, options: ["title": "T"], environment: environment, sink: &sink))
        #expect(drawnBeforeStage)
        #expect(standing.windowed)
        // Windowed: the stage's own paper stays off.
        #expect(sink.stageMarks[0].card == nil)
        #expect(sink.stageMarks[0].ink == "#30333A")
    }

    @Test func withoutTheWindowPieceAStageCarriesItsOwnPaper() throws {
        var (run, sink) = run1280()
        let environment = StageEnvironment(busyFor: { _ in 1 })
        let standing = try #require(try run.figure(x: 100, y: 100, width: 100, height: 100, environment: environment, sink: &sink))
        #expect(!standing.windowed)
        #expect(sink.stageMarks[0].card == FigureRect(x: 90, y: 90, width: 120, height: 120))
    }

    @Test func cardOptionOverridesBusyness() throws {
        var (run, sink) = run1280()
        let calm = StageEnvironment(busyFor: { _ in 0 }, drawCard: { _, _ in })
        #expect(try run.figure(x: 0, y: 0, width: 100, height: 100, options: ["card": true], environment: calm, sink: &sink)?.windowed == true)
        let busy = StageEnvironment(busyFor: { _ in 1 }, drawCard: { _, _ in })
        #expect(try run.figure(x: 0, y: 0, width: 100, height: 100, options: ["card": false], environment: busy, sink: &sink)?.windowed == false)
    }

    @Test func streamModeAlwaysFloats() throws {
        var (run, sink) = run1280()
        let window = StageWindow(id: "w", rect: FigureRect(x: 0, y: 0, width: 200, height: 200), inner: "inner")
        let environment = StageEnvironment(busyFor: { _ in 1 }, figuresFloat: true, windows: [window], drawCard: { _, _ in Issue.record("no window") })
        let standing = try #require(try run.figure(x: 10, y: 10, width: 100, height: 100, options: ["card": true], environment: environment, sink: &sink))
        #expect(!standing.windowed)
        #expect(standing.onWindow == nil)
        #expect(standing.ink == "#FFFFFF")
    }

    @Test func aRectangleMostlyOnAWindowStandsOnIt() throws {
        var (run, sink) = run1280()
        let large = StageWindow(id: "large", rect: FigureRect(x: 0, y: 0, width: 500, height: 500), inner: "large inner")
        let small = StageWindow(id: "small", rect: FigureRect(x: 0, y: 0, width: 200, height: 200), inner: "small inner")
        let environment = StageEnvironment(busyFor: { _ in 1 }, windows: [large, small], drawCard: { _, _ in Issue.record("no second window") })
        let standing = try #require(try run.figure(x: 50, y: 50, width: 100, height: 100, environment: environment, sink: &sink))
        // The smallest window holding at least 60% wins.
        #expect(standing.onWindow == small)
        #expect(standing.ink == "#30333A")
        #expect(sink.stageMarks[0].cardWindow == "small inner")
    }

    @Test func under60PercentOverlapDoesNotCount() {
        let window = StageWindow(id: "w", rect: FigureRect(x: 0, y: 0, width: 100, height: 100), inner: nil)
        let exactly = FigureRect(x: 40, y: 0, width: 100, height: 100)
        #expect(StageStanding.hostWindow(for: exactly, among: [window]) == window)
        let under = FigureRect(x: 41, y: 0, width: 100, height: 100)
        #expect(StageStanding.hostWindow(for: under, among: [window]) == nil)
    }

    // MARK: Camera defaults

    @Test func stageCameraClampsAtCreation() {
        let camera = StageCamera(options: ["tilt": 200, "fov": 80, "spin": 0])
        #expect(camera.tilt == 80)
        #expect(camera.fieldOfView == 80)
        // Spin can never be 0 at creation.
        #expect(camera.spin == 0.5)
        #expect(StageCamera(options: ["tilt": -200, "spin": 9]).tilt == -80)
        #expect(StageCamera(options: ["spin": 9]).spin == 2)
        #expect(StageCamera(options: ["tilt": "x", "fov": .number(.nan), "spin": "y"]) == StageCamera())
    }

    // MARK: clearOfFigures

    @Test func clearOfFiguresLeavesAFreeBoxAlone() throws {
        var (run, sink) = run1280()
        _ = try run.figure(x: 100, y: 100, width: 100, height: 100, sink: &sink)
        let result = run.clearOfFigures(x: 300, y: 300, width: 50, height: 50, sink: &sink)
        #expect(result == (300, 300))
    }

    @Test func clearOfFiguresStepsBesideTheNearestWay() throws {
        var (run, sink) = run1280()
        _ = try run.figure(x: 100, y: 100, width: 100, height: 100, sink: &sink)
        // Overlapping near the right edge: the nearest fit is right of the box, gap 10.
        let result = run.clearOfFigures(x: 180, y: 120, width: 50, height: 50, sink: &sink)
        #expect(result == (210, 120))
        #expect(sink.warnings == ["shifted a paper piece clear of a 3D figure"])
    }

    @Test func clearOfFiguresChecksBusyness() throws {
        var (run, sink) = run1280()
        _ = try run.figure(x: 100, y: 100, width: 100, height: 100, sink: &sink)
        // Only the start spot is calm, so no candidate is acceptable.
        let result = run.clearOfFigures(x: 180, y: 120, width: 50, height: 50, busyFor: { $0.x == 180 && $0.y == 120 ? 0 : 0.5 }, sink: &sink)
        #expect(result == (180, 120))
        #expect(sink.warnings == ["a paper piece overlaps a 3D figure (no free spot next to it)"])
    }

    // MARK: Surface

    @Test func surfaceSamplesItsGrid() throws {
        var (run, sink, figure) = try figureRun()
        var calls: [(Double, Double)] = []
        let handle = try run.surface(figure: figure, options: ["segments": 4, "rows": 2, "u": [0, 8], "v": [10, 20], "mat": "gold"], sink: &sink) { u, v in
            calls.append((u, v))
            return [.number(u), .number(v), 1.23456]
        }
        #expect(handle?.id == "st1p1")
        #expect(calls.count == 5 * 3)
        #expect(calls[1].0 == 2 && calls[1].1 == 10)
        #expect(calls[5].0 == 0 && calls[5].1 == 15)
        let mark = try #require(sink.partMarks.first)
        #expect(mark.kind == "surface")
        #expect(mark.material["mat"] == "gold")
        let recipe = try RecipeValue(parsingJSON: mark.recipe)
        // Sampling options are removed, and points round to 3 decimals.
        #expect(recipe["segments"] == nil)
        #expect(recipe["u"] == nil)
        #expect(recipe["grid"]?.arrayValue?.count == 3)
        #expect(recipe["grid"]?.arrayValue?[0].arrayValue?.count == 5)
        #expect(recipe["grid"]?.arrayValue?[0].arrayValue?[1] == [2, 10, 1.235])
    }

    @Test func surfaceDefaultsAndClamps() throws {
        var (run, sink, figure) = try figureRun()
        var count = 0
        _ = try run.surface(figure: figure, sink: &sink) { _, _ in
            count += 1
            return [0, 0, 0]
        }
        #expect(count == 81 * 17)
        count = 0
        _ = try run.surface(figure: figure, options: ["segments": 1, "rows": 1], sink: &sink) { _, _ in
            count += 1
            return [0, 0, 0]
        }
        #expect(count == 5 * 3)
        count = 0
        _ = try run.surface(figure: figure, options: ["segments": 999, "rows": 999], sink: &sink) { _, _ in
            count += 1
            return [0, 0, 0]
        }
        #expect(count == 161 * 81)
    }

    @Test func aBadSurfacePointIsTheOrigin() throws {
        var (run, sink, figure) = try figureRun()
        _ = try run.surface(figure: figure, options: ["segments": 4, "rows": 2], sink: &sink) { _, _ in "not a point" }
        let recipe = try RecipeValue(parsingJSON: sink.partMarks[0].recipe)
        #expect(recipe["grid"]?.arrayValue?[0].arrayValue?[0] == [0, 0, 0])
    }

    @Test func aThrowingSurfaceFunctionWarnsAndPushesNothing() throws {
        struct Failure: Error, CustomStringConvertible { let description = "boom" }
        var (run, sink, figure) = try figureRun()
        let handle = try run.surface(figure: figure, sink: &sink) { _, _ in throw Failure() }
        #expect(handle == nil)
        #expect(sink.partMarks.isEmpty)
        #expect(sink.warnings == ["surface() function failed: boom"])
    }

    // MARK: Handles and part(id)

    @Test func partIDPatternResolvesOnThisFigure() throws {
        let (run, _, figure) = try figureRun()
        #expect(run.partHandle(figure: figure, id: "st1p3")?.id == "st1p3")
        // The stage prefix is discarded.
        #expect(run.partHandle(figure: figure, id: "st9p3")?.id == "st1p3")
        #expect(run.partHandle(figure: figure, id: "p3")?.id == "st1p3")
        #expect(run.partHandle(figure: figure, id: 3)?.id == "st1p3")
        #expect(run.partHandle(figure: figure, id: " 3 ")?.id == "st1p3")
        // A bare stage id backtracks: its last digit is the part.
        #expect(run.partHandle(figure: figure, id: "st12")?.id == "st1p2")
        #expect(run.partHandle(figure: figure, id: "st1") == nil)
        #expect(run.partHandle(figure: figure, id: "x") == nil)
        #expect(run.partHandle(figure: figure, id: "") == nil)
        #expect(run.partHandle(figure: figure, id: nil) == nil)
        #expect(run.partHandle(figure: figure, id: "p") == nil)
        #expect(run.partHandle(figure: figure, id: "st2p") == nil)
    }

    @Test func motionsFillTheirDefaults() throws {
        var (run, sink, figure) = try figureRun()
        let part = try run.part(figure: figure, kind: "box", params: [:], sink: &sink)
        try part.spin(sink: &sink)
        try part.bob(sink: &sink)
        try part.orbit(sink: &sink)
        try part.pulse(sink: &sink)
        try part.path(points: [[0, 0, 0], [1, 0, 0]], sink: &sink)
        let ops = sink.motionOps
        #expect(ops[0] == MotionOp(target: "st1p1", kind: .spin, axis: SIMD3(0, 1, 0), period: 6))
        #expect(ops[1] == MotionOp(target: "st1p1", kind: .bob, axis: SIMD3(0, 1, 0), period: 3, amount: 0.1))
        #expect(ops[2] == MotionOp(target: "st1p1", kind: .orbit, axis: SIMD3(0, 1, 0), period: 8, center: .zero))
        #expect(ops[3] == MotionOp(target: "st1p1", kind: .pulse, period: 1, amount: 0.08))
        #expect(ops[4] == MotionOp(target: "st1p1", kind: .path, period: 6, points: [SIMD3(0, 0, 0), SIMD3(1, 0, 0)], closed: true))
    }

    @Test func motionsTakeAxisNames() throws {
        var (run, sink, figure) = try figureRun()
        let part = try run.part(figure: figure, kind: "box", params: [:], sink: &sink)
        try part.spin(["axis": "-z", "period": 2], sink: &sink)
        #expect(sink.motionOps[0].axis == SIMD3(0, 0, -1))
        #expect(sink.motionOps[0].period == 2)
    }

    @Test func pulseAmountClamps() throws {
        var (run, sink, figure) = try figureRun()
        let part = try run.part(figure: figure, kind: "box", params: [:], sink: &sink)
        try part.pulse(["amount": 9], sink: &sink)
        try part.pulse(["amount": -9], sink: &sink)
        #expect(sink.motionOps[0].amount == 0.5)
        #expect(sink.motionOps[1].amount == -0.5)
    }

    @Test func pathRulesForOnceAndClosed() throws {
        var (run, sink, figure) = try figureRun()
        let part = try run.part(figure: figure, kind: "box", params: [:], sink: &sink)
        // Fewer than 2 valid points: no op.
        try part.path(points: [[0, 0, 0], "bad"], sink: &sink)
        #expect(sink.motionOps.isEmpty)
        let points: RecipeValue = [[0, 0, 0], [1, 0, 0]]
        try part.path(points: points, options: ["once": true, "closed": true], sink: &sink)
        #expect(sink.motionOps[0].closed == false)
        #expect(sink.motionOps[0].once == true)
        try part.path(points: points, options: ["closed": false], sink: &sink)
        #expect(sink.motionOps[1].closed == false)
        #expect(sink.motionOps[1].once == nil)
    }

    @Test func moveGlidesOnce() throws {
        var (run, sink, figure) = try figureRun()
        let part = try run.part(figure: figure, kind: "box", params: [:], sink: &sink)
        let returned = try run.move(part, options: ["to": [1, 2, 3], "secs": 2], sink: &sink)
        #expect(returned?.id == part.id)
        #expect(sink.motionOps[0] == MotionOp(target: part.id, kind: .tween, period: 2, to: SIMD3(1, 2, 3)))
        // Default .8 seconds, floor .05.
        try run.move(part, options: ["rot": [0, 90, 0]], sink: &sink)
        #expect(sink.motionOps[1].period == 0.8)
        #expect(sink.motionOps[1].rot == SIMD3(0, 90, 0))
        try run.move(part, options: ["to": [0, 0, 0], "secs": 0], sink: &sink)
        #expect(sink.motionOps[2].period == 0.05)
    }

    @Test func moveWithoutTargetsDoesNothing() throws {
        var (run, sink, figure) = try figureRun()
        let part = try run.part(figure: figure, kind: "box", params: [:], sink: &sink)
        #expect(try run.move(part, options: ["to": "x"], sink: &sink) == nil)
        #expect(sink.motionOps.isEmpty)
        #expect(try run.move(nil, options: [:], sink: &sink) == nil)
        #expect(sink.warnings == ["move() needs a part"])
    }

    @Test func viewClampsItsOp() throws {
        var (run, sink, figure) = try figureRun()
        try run.view(figure: figure, options: ["tilt": 200, "fov": 50, "spin": 0, "target": [1, 2, 3], "turn": 999, "zoom": 9], sink: &sink)
        let op = sink.cameraOps[0]
        #expect(op.tilt == 80)
        #expect(op.fieldOfView == 50)
        // Any finite spin here, unlike creation.
        #expect(op.spin == 0)
        #expect(op.target == SIMD3(1, 2, 3))
        #expect(op.turn == 180)
        #expect(op.zoom == 3)
        try run.view(figure: figure, options: ["zoom": 0.1, "turn": -999], sink: &sink)
        #expect(sink.cameraOps[1].zoom == 0.5)
        #expect(sink.cameraOps[1].turn == -180)
        #expect(sink.cameraOps[1].tilt == nil)
        _ = run
    }

    // MARK: Pose properties

    @Test func poseWritesOutsideATickBecomeTimedMoves() throws {
        var (run, sink, figure) = try figureRun()
        var part = try run.part(figure: figure, kind: "box", params: ["at": [1, 1, 1]], sink: &sink)
        try run.setPosition(&part, [2, 3, 4], sink: &sink)
        try run.setRotation(&part, [0, 90, 0], sink: &sink)
        try run.setScale(&part, 2, sink: &sink)
        try run.setShown(&part, false, sink: &sink)
        try run.setGlow(&part, 5, sink: &sink)
        try run.setColor(&part, "red", sink: &sink)
        let ops = sink.motionOps
        #expect(ops[0] == MotionOp(target: part.id, kind: .tween, period: 0.35, to: SIMD3(2, 3, 4)))
        #expect(ops[1] == MotionOp(target: part.id, kind: .tween, period: 0.35, rot: SIMD3(0, 90, 0)))
        #expect(ops[2] == MotionOp(target: part.id, kind: .set, scale: 2))
        #expect(ops[3] == MotionOp(target: part.id, kind: .set, show: false))
        #expect(ops[4] == MotionOp(target: part.id, kind: .set, glow: 1))
        #expect(ops[5] == MotionOp(target: part.id, kind: .set, color: "#A8352D"))
        // The handle reads back what is planned, and no pose was set.
        #expect(run.position(of: part) == SIMD3(2, 3, 4))
        #expect(run.scale(of: part) == 2)
        let shown = run.isShown(part)
        #expect(!shown)
        #expect(run.glow(of: part) == 1)
        #expect(run.color(of: part) == "#A8352D")
    }

    @Test func poseWritesInATickSetTheFramePoseAndPushNothing() throws {
        var (run, sink, figure) = try figureRun()
        var part = try run.part(figure: figure, kind: "box", params: [:], sink: &sink)
        run.isInTick = true
        try run.setPosition(&part, [2, 3, 4], sink: &sink)
        try run.setRotation(&part, [5, 6, 7], sink: &sink)
        try run.setScale(&part, 0, sink: &sink)
        try run.setShown(&part, 0, sink: &sink)
        try run.setGlow(&part, "0.5", sink: &sink)
        try run.setColor(&part, "sky", sink: &sink)
        run.isInTick = false
        #expect(sink.motionOps.isEmpty)
        let pose = try #require(run.poses[part.id])
        #expect(pose == PartPose(pos: SIMD3(2, 3, 4), rot: SIMD3(5, 6, 7), scale: 0, show: false, glow: 0.5, color: "#8AAFCC"))
        // Reads see the frame pose, and a scale of 0 stays 0.
        #expect(run.scale(of: part) == 0)
    }

    @Test func invalidPoseWritesAreIgnored() throws {
        var (run, sink, figure) = try figureRun()
        var part = try run.part(figure: figure, kind: "box", params: [:], sink: &sink)
        try run.setPosition(&part, [1, 2], sink: &sink)
        try run.setRotation(&part, "x", sink: &sink)
        try run.setScale(&part, -1, sink: &sink)
        try run.setScale(&part, "2", sink: &sink)
        try run.setGlow(&part, "x", sink: &sink)
        try run.setColor(&part, "", sink: &sink)
        try run.setColor(&part, 5, sink: &sink)
        #expect(sink.motionOps.isEmpty)
        #expect(run.poses[part.id] == nil)
    }

    @Test func poseReadsFallBackToTheMarkThenDefaults() throws {
        var (run, sink, figure) = try figureRun()
        let part = try run.part(figure: figure, kind: "box", params: ["at": [1, 2, 3], "rot": [4, 5, 6], "scale": 2, "color": "red"], sink: &sink)
        #expect(run.position(of: part) == SIMD3(1, 2, 3))
        #expect(run.rotation(of: part) == SIMD3(4, 5, 6))
        #expect(run.scale(of: part) == 2)
        let shown = run.isShown(part)
        #expect(shown)
        #expect(run.glow(of: part) == 0)
        #expect(run.color(of: part) == "#A8352D")

        let bare = try #require(run.partHandle(figure: figure, id: "p99"))
        #expect(run.position(of: bare) == .zero)
        #expect(run.scale(of: bare) == 1)
        #expect(run.color(of: bare) == nil)
    }

    @Test func aMarkScaleOfZeroReadsAsOne() throws {
        var (run, sink, figure) = try figureRun()
        let part = try run.part(figure: figure, kind: "box", params: ["scale": 0], sink: &sink)
        #expect(sink.partMarks[0].scale3 == 0)
        #expect(run.scale(of: part) == 1)
    }

    @Test func readingAPoseCreatesAnEmptyEntry() throws {
        var (run, sink, figure) = try figureRun()
        let part = try run.part(figure: figure, kind: "box", params: [:], sink: &sink)
        #expect(run.poses.ids.isEmpty)
        _ = run.position(of: part)
        #expect(run.poses.ids == [part.id])
        #expect(run.poses[part.id] == PartPose())
    }

    // MARK: Labels

    @Test func labelsFollowAPointOrAPart() throws {
        var (run, sink, figure) = try figureRun()
        let part = try run.part(figure: figure, kind: "box", params: [:], sink: &sink)
        let onPart = try #require(try run.label(figure: figure, point: .part(part.id), text: "  Piston  ", sink: &sink))
        #expect(onPart.point == nil)
        #expect(onPart.follow == part.id)
        #expect(onPart.text == "Piston")
        let onPoint = try #require(try run.label(figure: figure, point: .point([1, 2, 3]), text: 42, sink: &sink))
        #expect(onPoint.point == SIMD3(1, 2, 3))
        #expect(onPoint.text == "42")
        // Not a 3-vector: the origin.
        #expect(try run.label(figure: figure, point: .point("x"), text: "a", sink: &sink)?.point == .zero)
    }

    @Test func labelRules() throws {
        var (run, sink, figure) = try figureRun()
        #expect(try run.label(figure: figure, point: .point(nil), text: "  ", sink: &sink) == nil)
        #expect(try run.label(figure: figure, point: .point(nil), text: nil, sink: &sink) == nil)
        #expect(try run.label(figure: figure, point: .point(nil), text: .null, sink: &sink) == nil)
        #expect(sink.labelMarks.isEmpty)

        let long = String(repeating: "x", count: 100)
        let label = try #require(try run.label(figure: figure, point: .point(nil), text: .string(long),
                                               options: ["side": "left", "size": 99, "tone": "coral"], sink: &sink))
        #expect(label.id == "st1l1")
        #expect(label.text.count == 60)
        #expect(label.side == .left)
        #expect(label.size == 28)
        #expect(label.tone == "coral")

        let plain = try #require(try run.label(figure: figure, point: .point(nil), text: "y", options: ["side": "top", "size": 1], sink: &sink))
        #expect(plain.side == nil)
        #expect(plain.size == 15)
        // Tone defaults to the figure's ink.
        #expect(plain.tone == "#FFFFFF")
        #expect(try run.label(figure: figure, point: .point(nil), text: "z", sink: &sink)?.size == 19)
    }

    // MARK: Readouts and ticks

    @Test func readoutKeepsTheFirstSixKeysCutToSize() throws {
        var (run, _, figure) = try figureRun()
        var values: [(key: String, value: RecipeValue)] = []
        for i in 0..<8 { values.append((key: "k\(i)", value: .number(Double(i)))) }
        run.readout(figure: figure, values: values)
        #expect(run.readouts[figure]?.count == 6)
        #expect(run.readouts[figure]?["k0"] == "0")
        #expect(run.readouts[figure]?["k6"] == nil)
        run.readout(figure: figure, values: [(key: String(repeating: "a", count: 30), value: .string(String(repeating: "b", count: 40)))])
        #expect(run.readouts[figure]?[String(repeating: "a", count: 24)] == String(repeating: "b", count: 32))
        // Null deletes.
        run.readout(figure: figure, values: [(key: "k0", value: .null)])
        #expect(run.readouts[figure]?["k0"] == nil)
    }

    @Test func tickNeedsAFunction() throws {
        var (run, sink, figure) = try figureRun()
        #expect(try run.tick(figure: figure, hasFunction: false, sink: &sink) == nil)
        #expect(sink.warnings == ["tick() expects a function, e.g. tick(t => part.pos = [x, y, z])"])
        #expect(run.liveTicks == nil)
    }

    // MARK: Colors

    @Test func toneTablesMatchTheContract() {
        let rows: [(String, String, String)] = [
            ("ink", "#2C2E33", "#30333A"), ("white", "#E8E6E1", "#FFFFFF"), ("grey", "#8B8E93", "#7E838D"),
            ("butter", "#E0C477", "#FFD84D"), ("sun", "#D6A83C", "#FFB930"), ("orange", "#C9692E", "#FF9A3C"),
            ("peach", "#D8A287", "#FFB59A"), ("coral", "#C1604F", "#F2706B"), ("red", "#A8352D", "#E5484D"),
            ("pink", "#C7848F", "#F59AB5"), ("lilac", "#9E92C0", "#A897F5"), ("violet", "#5D4D90", "#6E5BD8"),
            ("sky", "#8AAFCC", "#5AA8F5"), ("blue", "#2F5689", "#1F5FCC"), ("mint", "#94BCA2", "#7ED6A0"),
            ("leaf", "#53794A", "#3E9E5C"), ("brown", "#6D4A2F", "#A0673D"), ("tan", "#B9946F", "#D9A877"),
            ("cream", "#E4D9C2", "#FFF3D6"),
        ]
        #expect(FigureColors.realTones.count == rows.count)
        #expect(FigureColors.tones.count == rows.count)
        for (name, real, helpii) in rows {
            #expect(FigureColors.realTones[name] == real)
            #expect(FigureColors.tones[name] == helpii)
        }
    }

    @Test func normColorRules() {
        #expect(FigureColors.normalized("Sky Blue") == "sky")
        #expect(FigureColors.normalized("light_green") == "mint")
        #expect(FigureColors.normalized("dark-blue") == "blue")
        #expect(FigureColors.normalized("yellow") == "sun")
        #expect(FigureColors.normalized("golden") == "sun")
        #expect(FigureColors.normalized("purple") == "violet")
        #expect(FigureColors.normalized("lavender") == "lilac")
        #expect(FigureColors.normalized("green") == "leaf")
        #expect(FigureColors.normalized("lime") == "mint")
        #expect(FigureColors.normalized("navy") == "blue")
        #expect(FigureColors.normalized("black") == "ink")
        #expect(FigureColors.normalized("gray") == "grey")
        #expect(FigureColors.normalized("lightgrey") == "grey")
        #expect(FigureColors.normalized("beige") == "cream")
        #expect(FigureColors.normalized("rose") == "pink")
        #expect(FigureColors.normalized("magenta") == "pink")
        #expect(FigureColors.normalized("salmon") == "peach")
        #expect(FigureColors.normalized("teal") == "#2A9D8F")
        #expect(FigureColors.normalized("turquoise") == "#2EC4B6")
        #expect(FigureColors.normalized("  #ABCDEF ") == "#ABCDEF")
        #expect(FigureColors.normalized("  Tomato ") == "Tomato")
    }

    @Test func colorConversionsPassThroughWhatIsNotATone() {
        #expect(FigureColors.real("red") == "#A8352D")
        #expect(FigureColors.helpii("red") == "#E5484D")
        #expect(FigureColors.real("#123456") == "#123456")
        #expect(FigureColors.real("yellow") == "#D6A83C")
        #expect(FigureColors.real("") == "#2C2E33")
        #expect(FigureColors.helpii("") == "#30333A")
    }

    @Test func materialConversionByKey() {
        let material = FigureColors.material(from: ["color": "red", "emissive": "red", "bands": ["red", "#111111", 5], "colors": ["sky"],
                                                    "roughness": "keep", "glow": true, "double": 1, "other": "drop"])
        #expect(material["color"] == "#A8352D")
        // Emissive uses the 2D tones, so light stays vivid.
        #expect(material["emissive"] == "#E5484D")
        #expect(material["bands"] == ["#A8352D", "#111111", 5])
        #expect(material["colors"] == ["#8AAFCC"])
        #expect(material["roughness"] == "keep")
        #expect(material["glow"] == true)
        #expect(material["double"] == 1)
        #expect(material["other"] == nil)
    }

    @Test func matParsing() {
        func parse(_ text: RecipeValue) -> [String: RecipeValue] { FigureColors.material(from: ["mat": text]) }
        #expect(parse("steel") == ["mat": "steel"])
        #expect(parse(" STEEL ") == ["mat": "steel"])
        // Tint through real tones.
        #expect(parse("paint:red") == ["mat": "paint", "tint": "#A8352D"])
        // Except glow, whose tint stays vivid.
        #expect(parse("glow:orange") == ["mat": "glow", "tint": "#FF9A3C"])
        // A bare colour is gloss in that colour.
        #expect(parse("red") == ["mat": "gloss", "tint": "#A8352D"])
        #expect(parse("#123456") == ["mat": "gloss", "tint": "#123456"])
        // An unknown word with a tint keeps the tint.
        #expect(parse("foo:blue") == ["mat": "gloss", "tint": "#2F5689"])
        #expect(parse("steel: ") == ["mat": "steel"])
        #expect(parse("") == [:])
        #expect(parse(5) == [:])
    }

    @Test func aColorNamedMaterialWinsTheMatTable() {
        // 'gold' is a known mat, not a tint.
        #expect(FigureColors.material(from: ["mat": "gold"]) == ["mat": "gold"])
    }
}

private final class MutableCounter {
    var value = 0
}
