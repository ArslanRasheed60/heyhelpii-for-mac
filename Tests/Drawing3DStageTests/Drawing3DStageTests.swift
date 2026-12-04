import CoreGraphics
@testable import Drawing3DKernel
import Foundation
import Metal
import Testing
import simd
@testable import Drawing3DStage

// MARK: Fixtures

final class FixedMeasure: LabelMeasuring {
    /// 10 units a character at size 20.
    func width(of text: String, size: CGFloat) -> CGFloat { CGFloat(text.count) * size / 2 }
}

final class SceneClock {
    var t = 0.0
    lazy var read: () -> Double = { [unowned self] in self.t }
}

func makeModel(rect: CGRect = CGRect(x: 100, y: 100, width: 600, height: 400), spin: Double = 0.7, look: String? = "studio",
               env: [String: String] = [:], clock: SceneClock) -> FigureStageModel {
    FigureStageModel(spec: StageSpec(id: "st1", rect: rect, camera: .object(["spin": .number(spin), "tilt": 15, "fov": 35]),
                                     canvas: CGSize(width: 1400, height: 900), look: look),
                     measure: FixedMeasure(), knobs: StageKnobs(environment: env), now: clock.read)
}

func addBall(_ model: FigureStageModel, id: String = "st1p1", start: Double = 0, at: SIMD3<Float> = .zero, material: [String: RecipeValue] = ["color": "#E5484D"],
             store: KernelMeshStore = KernelMeshStore(), parent: String? = nil, name: String? = nil) {
    model.addPart(PartSpec(id: id, kind: "sphere", at: at, material: material, parent: parent, three: true, recipe: #"{"r":1}"#, name: name),
                  start: start, duration: 0.65, meshes: store)
}

/// Runs a model forward at 60 Hz through `frame`.
func run(_ model: FigureStageModel, _ clock: SceneClock, until end: Double) {
    while clock.t < end {
        clock.t += 1.0 / 60
        _ = model.frame(now: clock.t, px: 2)
    }
}

// MARK: Rectangles

@Test func wideFigureFramesTheObjectInTheMiddle() {
    let r = StageRects(rect: CGRect(x: 100, y: 100, width: 800, height: 400), card: nil, canvas: CGSize(width: 1400, height: 900))
    #expect(r.objectRect == CGRect(x: 230, y: 106, width: 540, height: 388))   // m = min(130, max(56, 160)) = 130
    #expect(r.labelArea == CGRect(x: 100, y: 100, width: 800, height: 400))
    #expect(r.outerRect == r.labelArea)
    #expect(r.paperArea == nil)
}

@Test func narrowFigureKeepsItsWholeRect() {
    let rect = CGRect(x: 0, y: 0, width: 190, height: 100)
    #expect(StageRects(rect: rect, card: nil, canvas: .zero).objectRect == rect)
    let wider = CGRect(x: 0, y: 0, width: 193, height: 100)
    #expect(StageRects(rect: wider, card: nil, canvas: .zero).objectRect == wider.insetBy(dx: 56, dy: 6))
}

@Test func stageIsClippedToCanvasInsetThenUnitedWithTheObject() {
    let r = StageRects(rect: CGRect(x: -20, y: 10, width: 800, height: 300), card: nil, canvas: CGSize(width: 700, height: 500))
    // ∩ (4,4,692,492) = (4,10,692,300); object = (110,16,540,288) already inside.
    #expect(r.labelArea == CGRect(x: 4, y: 10, width: 692, height: 300))
}

@Test func cardRectanglesFollowTheDormantPath() {
    let r = StageRects(rect: CGRect(x: 100, y: 100, width: 200, height: 200), card: CGRect(x: 90, y: 90, width: 220, height: 220), canvas: CGSize(width: 1000, height: 1000))
    #expect(r.paperArea == CGRect(x: 90, y: 90, width: 220, height: 220))
    #expect(r.outerRect == CGRect(x: 88, y: 78, width: 227, height: 239))
}

@Test func drawableSizeRoundsUp() {
    let r = StageRects(rect: CGRect(x: 0, y: 0, width: 100.5, height: 50.25), card: nil, canvas: .zero)
    #expect(r.drawableSize(pixelsPerUnit: 2) == CGSize(width: 201, height: 101))
}

// MARK: Outline and look

@Test func studioDrawsAnOutlineWithSeamsAsAShade() {
    let pens = OutlinePens.make(look: .studio, ink: SIMD4(1, 1, 1, 1), px: 2, knobs: StageKnobs(environment: [:]))
    #expect(abs(pens.width - 1.8) < 1e-5)
    #expect(abs(pens.seamWidth! - 1.2) < 1e-5)
    #expect(pens.seamStrength == 1)
    #expect(pens.seamShade == 0.6)
    let ill = OutlinePens.make(look: .illustrated, ink: SIMD4(1, 1, 1, 1), px: 2, knobs: StageKnobs(environment: [:]))
    #expect(abs(ill.width - 3.8) < 1e-5)
    #expect(ill.seamWidth == nil && ill.seamShade == nil)
}

@Test func seamShadeAtOrBelowZeroBecomesNil() {
    let pens = OutlinePens.make(look: .studio, ink: .zero, px: 1, knobs: StageKnobs(environment: ["CANVAS_3D_SEAM_SHADE": "0"]))
    #expect(pens.seamShade == nil)
}

@Test func neighbourTableIsSortedNearestFirstAndSkipsTheCentre() {
    let table = OutlinePens.neighbours(reach: 3)
    #expect(!table.contains { $0.x == 0 && $0.y == 0 })
    #expect(table.first?.z == 1)
    #expect(zip(table, table.dropFirst()).allSatisfy { $0.z <= $1.z })
    #expect(table.allSatisfy { $0.z <= 3 })
}

@Test func lookDefaultsSwitchWithTheToneMap() {
    let agx = StudioLook()
    #expect(agx.exposure == 1.7 && agx.lookPower == 1.3 && agx.lookSaturation == 1.365 && agx.roomLevel == 0.3)
    #expect(agx.keyIntensity == 2.4 && agx.rimIntensity == 0.55 && agx.environmentIntensity == 0.9)
    #expect(agx.groundShadowOpacity == 0.3 && agx.shadowSoftness == 1.6 && agx.occlusionRadius == 0.2 && agx.occlusionStrength == 2.2)
    let neutral = StudioLook(knobs: StageKnobs(environment: ["CANVAS_STUDIO_TONEMAP": "neutral"]))
    #expect(neutral.exposure == 1 && neutral.lookPower == 1 && neutral.lookSaturation == 1 && neutral.roomLevel == 0.85)
    #expect(StudioLook(knobs: StageKnobs(environment: ["CANVAS_STUDIO_DEBUG": "ao"])).debug == .ambientOcclusion)
}

// MARK: Frame driver

@Test func rateIsSixtyWhileBuildingThenTurnRate() {
    let clock = SceneClock()
    let model = makeModel(clock: clock)
    addBall(model)
    #expect(model.buildEnd == 0.65)
    #expect(model.frameRate(at: 0.9) == 60)    // < buildEnd + 0.3
    #expect(model.frameRate(at: 0.96) == 30)
    let custom = makeModel(env: ["CANVAS_3D_TURN_FPS": "24"], clock: clock)
    #expect(custom.frameRate(at: 100) == 24)
}

@Test func framesInsideTheToleranceAreSkipped() {
    let clock = SceneClock()
    clock.t = 100
    let model = makeModel(clock: clock)
    #expect(model.acceptFrame(timestamp: 10, now: 100).shouldDraw)
    #expect(!model.acceptFrame(timestamp: 10 + 1.0 / 30 - 0.0021, now: 100).shouldDraw)
    #expect(model.acceptFrame(timestamp: 10 + 1.0 / 30 - 0.0019, now: 100).shouldDraw)
}

@Test func aLongGapCatchesUpAtMostOneSecond() {
    let clock = SceneClock()
    let model = makeModel(clock: clock)
    addBall(model)                                        // simulatedTime = 0
    _ = model.acceptFrame(timestamp: 1, now: 0)
    clock.t = 50
    _ = model.acceptFrame(timestamp: 51, now: 50)
    #expect(model.simulatedTime == 49)
}

@Test func simulationStepsAtOneSixtiethAndEndsAtNow() {
    let clock = SceneClock()
    let model = makeModel(clock: clock)
    addBall(model)
    model.turnScene(to: 0.1)
    #expect(model.simulatedTime == 0.1)
    #expect(model.scene.lastUpdateTime == 0.1)
}

@Test func aSpinningFigureDoesNotPauseUntilItRests() {
    let clock = SceneClock()
    let model = makeModel(spin: 0.7, clock: clock)
    addBall(model)
    run(model, clock, until: 5)
    #expect(!model.shouldPause(at: clock.t))              // spinScale 1 and spin ≠ 0
    run(model, clock, until: 32)                          // past 0.65 + 20 s and the swing
    #expect(model.scene.spinScale == 0)
    #expect(model.shouldPause(at: clock.t))
}

@Test func finishedTestMatchesTheContract() {
    let node = PartNodeState(position: .zero, rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1))
    let tween = SceneMotion(nodeID: "a", motion: ActiveMotion(op: MotionOp(target: "a", kind: .tween, period: 1), start: 0, node: node))
    #expect(!tween.isFinished(at: 2.4))
    #expect(tween.isFinished(at: 2.5))
    let set = SceneMotion(nodeID: "a", motion: ActiveMotion(op: MotionOp(target: "a", kind: .set), start: 3, node: node))
    #expect(!set.isFinished(at: 2.9) && set.isFinished(at: 3))
    let loop = SceneMotion(nodeID: "a", motion: ActiveMotion(op: MotionOp(target: "a", kind: .spin), start: 0, node: node))
    #expect(!loop.isFinished(at: 1e6))
}

// MARK: Turning and swings

@Test func turntableIsSpinTimesTwoAndAHalfRPM() {
    let scene = FigureScene(id: "s", size: CGSize(width: 300, height: 300), camera: SceneCamera(value: .object(["spin": 0.7])))
    var t = 0.0
    scene.update(to: t)
    for _ in 0..<600 { t += 1.0 / 60; scene.update(to: t) }     // let damping reach steady state
    let start = scene.theta
    for _ in 0..<60 { t += 1.0 / 60; scene.update(to: t) }
    let rate = abs(scene.theta - start)
    #expect(abs(2 * Double.pi / rate - 34.2857) < 0.02)
    #expect(scene.theta < start)                                // θ decreases
}

@Test func figureTurnsTwentySecondsAfterBuildThenSwingsToRestYawOnce() {
    let clock = SceneClock()
    let model = makeModel(spin: 0.7, clock: clock)
    addBall(model)
    run(model, clock, until: 20.6)
    #expect(model.scene.spinScale == 1)
    #expect(!model.hasBegunRestingSwing)
    run(model, clock, until: 20.7)                              // idle > 0 at 20.65
    #expect(model.hasBegunRestingSwing)
    #expect(model.scene.spinScale == 0)
    run(model, clock, until: 30)
    #expect(!model.scene.isSwinging)
    let yaw = -20 * Double.pi / 180
    let turns = (model.scene.theta - yaw) / (2 * Double.pi)
    #expect(abs(turns - turns.rounded()) < 1e-6)                // rests at −20° on some revolution
}

@Test func holdStillSwingsAndStopsTurningUntilAViewRestartsIt() {
    let clock = SceneClock()
    let model = makeModel(spin: 0.7, clock: clock)
    addBall(model)
    run(model, clock, until: 2)
    model.holdStill()
    #expect(model.heldStillSince == clock.t)
    #expect(model.scene.isSwinging)
    let swing = model.scene.frontSwing!
    #expect(swing.duration >= 0.35 && swing.duration <= 1.0)
    #expect(model.spinScale(at: clock.t) == 0)
    // spin: 0 leaves the held state alone
    var zero = CameraOp(options: [:]); zero.spin = 0
    model.applyCamera(zero, start: clock.t)
    #expect(model.heldStillSince != nil)
    // nonzero spin restarts the twenty seconds
    var spin = CameraOp(options: [:]); spin.spin = 0.7
    model.applyCamera(spin, start: 100)
    #expect(model.heldStillSince == nil && model.turnRestartedAt == 100)
    #expect(model.spinScale(at: 110) == 1)
}

/// The click's answer does not hold it still; a later follow-up does.
@Test func aClickedFigureKeepsTurningThroughTheAnswer() {
    let clock = SceneClock()
    let model = makeModel(spin: 0.7, clock: clock)
    addBall(model)
    run(model, clock, until: 2)
    let inside = CGPoint(x: model.rects.objectRect.midX, y: model.rects.objectRect.midY)
    model.pointerDown(at: inside)
    model.pointerUp(at: inside) { _, _ in "st1p1" }
    #expect(model.partClickedAt == clock.t)
    model.holdStill()
    #expect(model.heldStillSince == nil)
    #expect(model.spinScale(at: clock.t) == 1)
    model.holdStill()
    #expect(model.heldStillSince == clock.t)
}

@Test func cameraTurnIsMeasuredFromTheRestYawNotThePreviousView() {
    let clock = SceneClock()
    let model = makeModel(spin: 0, clock: clock)
    addBall(model)
    var a = CameraOp(options: [:]); a.turn = 90
    model.applyCamera(a, start: 0)
    var b = CameraOp(options: [:]); b.turn = 90
    model.applyCamera(b, start: 0)
    #expect(abs(model.viewYaw - (-20 + 90) * Double.pi / 180) < 1e-9)
}

@Test func swingPicksTheNearerRevolutionAndClampsItsDuration() {
    let scene = FigureScene(id: "s", size: CGSize(width: 300, height: 300), camera: SceneCamera())
    scene.theta = 2 * Double.pi + 0.5
    scene.beginFrontSwing(start: 0, yaw: 0, speed: 1, minDuration: 0.6, maxDuration: 2)
    #expect(abs(scene.frontSwing!.to - 2 * Double.pi) < 1e-9)
    #expect(abs(scene.frontSwing!.duration - 0.6) < 1e-9)
    scene.theta = 3
    scene.beginFrontSwing(start: 0, yaw: 0, speed: 0.1, minDuration: 0.6, maxDuration: 2)
    #expect(abs(scene.frontSwing!.duration - 2) < 1e-9)
}

@Test func swingIgnoredWhileDraggingAndSkippedWhenAlreadyThere() {
    let scene = FigureScene(id: "s", size: CGSize(width: 300, height: 300), camera: SceneCamera())
    scene.isUserDragging = true
    scene.beginFrontSwing(start: 0, yaw: 1, speed: 1, minDuration: 0, maxDuration: 1)
    #expect(scene.frontSwing == nil && !scene.hasRestingView)
    scene.isUserDragging = false
    scene.theta = 1.001
    scene.beginFrontSwing(start: 0, yaw: 1, speed: 1, minDuration: 0, maxDuration: 1)
    #expect(scene.frontSwing == nil && scene.theta == 1)
}

@Test func hermiteHasItsEndpointsAndStartVelocity() {
    #expect(FigureScene.hermite(u: 0, from: 2, to: 5, velocity: 3, duration: 1) == 2)
    #expect(FigureScene.hermite(u: 1, from: 2, to: 5, velocity: 3, duration: 1) == 5)
    let h = 1e-5
    let slope = (FigureScene.hermite(u: h, from: 2, to: 2, velocity: 3, duration: 2) - 2) / (h * 2)
    #expect(abs(slope - 3) < 1e-3)
}

@Test func keepTurningNeverRests() {
    let clock = SceneClock()
    let model = makeModel(env: ["CANVAS_3D_KEEP_TURNING": "1"], clock: clock)
    addBall(model)
    #expect(model.spinScale(at: 1000) == 1)
}

@Test func tiltFollowsTheHandWithHysteresis() {
    let scene = FigureScene(id: "s", size: CGSize(width: 300, height: 300), camera: SceneCamera(value: .object(["spin": 0])))
    scene.update(to: 0)
    scene.phi -= 1 * Double.pi / 180                            // 1° below the threshold of 2
    scene.update(to: 1.0 / 60)
    #expect(scene.camera.tilt == 15)
    scene.phi -= 2 * Double.pi / 180
    scene.update(to: 2.0 / 60)
    #expect(abs(scene.camera.tilt - 18) < 1e-6)
    #expect(scene.needsRefit)
}

@Test func dampingFollowsTheFrameCount() {
    let scene = FigureScene(id: "s", size: CGSize(width: 300, height: 300), camera: SceneCamera(value: .object(["spin": 0])))
    scene.update(to: 0)
    scene.dragThetaDelta = 1
    scene.update(to: 1.0 / 60)
    #expect(abs(scene.theta - 0.05) < 1e-9)
    #expect(abs(scene.dragThetaDelta - 0.95) < 1e-9)
    // n clamps to 4
    let k = 1 - pow(0.95, 4.0)
    let theta = scene.theta, delta = scene.dragThetaDelta
    scene.update(to: 100)
    #expect(abs(scene.theta - (theta + delta * k)) < 1e-9)
}

@Test func cutSceneSwaysAroundRestYawInsteadOfTurning() {
    let scene = FigureScene(id: "s", size: CGSize(width: 300, height: 300), camera: SceneCamera(value: .object(["spin": 0.7])))
    scene.setRestingYaw(-20 * Double.pi / 180)
    scene.addPart(PartSpec(id: "s1", kind: "sphere", material: ["cut": [0, 0, 1, 0], "cutFacing": true], three: true, recipe: "{}"),
                  start: 0, duration: 0.01, meshes: KernelMeshStore())
    #expect(scene.hasViewerFacingCut)
    var t = 0.0, low = Double.infinity, high = -Double.infinity
    for _ in 0..<(60 * 40) {
        t += 1.0 / 60
        scene.update(to: t)
        low = min(low, scene.theta)
        high = max(high, scene.theta)
    }
    let rest = -20 * Double.pi / 180, sway = 28 * Double.pi / 180
    #expect(low > rest - sway - 0.3 && high < rest + sway + 0.3)
    #expect(high - low > sway)
}

@Test func viewerFacingCutPicksTheNearestAxis() {
    let scene = FigureScene(id: "s", size: CGSize(width: 300, height: 300), camera: SceneCamera())
    #expect(scene.viewerFacingNormal() == SIMD3(0, 0, 1))
    scene.setRestingYaw(Double.pi / 2)
    scene.beginFrontSwing(start: 0, yaw: Double.pi / 2, speed: 1, minDuration: 0, maxDuration: 1)
    #expect(scene.viewerFacingNormal() == SIMD3(1, 0, 0))
    scene.setRestingYaw(-Double.pi / 2)
    #expect(scene.viewerFacingNormal() == SIMD3(-1, 0, 0))
    scene.setRestingYaw(Double.pi)
    #expect(scene.viewerFacingNormal() == SIMD3(0, 0, -1))
}

// MARK: Scene update

@Test func growIsCubicEaseOutWithAFloor() {
    let clock = SceneClock()
    let model = makeModel(clock: clock)
    addBall(model, start: 1)
    let scene = model.scene
    scene.update(to: 0.5)
    #expect(scene.nodes["st1p1"]!.state.growScale == 0.0001)
    scene.update(to: 1 + 0.325)
    #expect(abs(scene.nodes["st1p1"]!.state.growScale - 0.875) < 1e-4)
    scene.update(to: 2)
    #expect(scene.nodes["st1p1"]!.state.growScale == 1)
}

@Test func replacementKeepsGrowTimingParentAndMotions() {
    let store = KernelMeshStore()
    let clock = SceneClock()
    let model = makeModel(clock: clock)
    addBall(model, id: "st1p1", start: 1, store: store, name: "wheel")
    addBall(model, id: "st1p2", start: 2, store: store, parent: "st1p1")
    model.addMotion(MotionOp(target: "st1p1", kind: .bob, period: 1, amount: 1), start: 0)
    addBall(model, id: "st1p1", start: 9, material: ["color": "#1F5FCC"], store: store)
    let node = model.scene.nodes["st1p1"]!
    #expect(node.growStart == 1)
    #expect(node.name == "wheel")
    #expect(node.children.count == 1 && node.children[0].parent === node)
    #expect(model.scene.rootNodes.count == 1)
    model.scene.update(to: 0.25)
    #expect(abs(model.scene.nodes["st1p1"]!.state.position.y - 1) < 1e-4)
}

@Test func aFailedMeshLeavesThePartOut() {
    let scene = FigureScene(id: "s", size: CGSize(width: 300, height: 300), camera: SceneCamera())
    let store = KernelMeshStore()
    #expect(!scene.addPart(PartSpec(id: "s1", kind: "no-such-kind", three: true, recipe: "{}"), start: 0, duration: 1, meshes: store))
    #expect(scene.nodes.isEmpty)
    #expect(store.lastFailure != nil)
    #expect(!scene.addPart(PartSpec(id: nil, kind: "sphere", three: true, recipe: "{}"), start: 0, duration: 1, meshes: store))
}

@Test func nativeShapesReachTheKernelAndGroupsHaveNoMesh() {
    let scene = FigureScene(id: "s", size: CGSize(width: 300, height: 300), camera: SceneCamera())
    let store = KernelMeshStore()
    for kind in ["sphere", "box", "cylinder", "cone", "torus", "capsule", "ring"] {
        #expect(scene.addPart(PartSpec(id: "s" + kind, kind: kind), start: 0, duration: 1, meshes: store))
        #expect(scene.nodes["s" + kind]?.mesh != nil, "\(kind)")
    }
    scene.addPart(PartSpec(id: "g", kind: "group"), start: 0, duration: 1, meshes: store)
    #expect(scene.nodes["g"]?.mesh == nil)
}

@Test func spinPivotOnlyForOffCentreParts() {
    let scene = FigureScene(id: "s", size: CGSize(width: 300, height: 300), camera: SceneCamera())
    let store = KernelMeshStore()
    scene.addPart(PartSpec(id: "centered", kind: "sphere", at: SIMD3(3, 0, 0), three: true, recipe: "{}"), start: 0, duration: 1, meshes: store)
    #expect(scene.spinPivot(of: scene.nodes["centered"]!) == nil)
}

@Test func highlightRisesAndFallsInSevenTenths() {
    let clock = SceneClock()
    let model = makeModel(spin: 0, clock: clock)
    addBall(model)
    model.scene.highlight(partID: "st1p1", at: 1)
    model.scene.update(to: 1.35)
    #expect(abs(model.scene.nodes["st1p1"]!.highlight - 1) < 1e-5)
    model.scene.update(to: 1.71)
    #expect(model.scene.nodes["st1p1"]!.highlight == 0)
    #expect(model.scene.highlightStarts.isEmpty)
}

@Test func drawItemsFollowHideHighlightAndGlowRules() {
    let clock = SceneClock()
    let model = makeModel(spin: 0, clock: clock)
    let store = KernelMeshStore()
    addBall(model, id: "st1p1", material: ["color": "#000000"], store: store)
    addBall(model, id: "st1p2", material: ["color": "#000000"], store: store, parent: "st1p1")
    model.scene.nodes["st1p1"]!.highlight = 1
    var items = model.scene.drawItems()
    #expect(items.count == 2)
    // rgb 0: emissive = 0.1·h, inherited by the child
    #expect(abs(items[1].material.emissive.x - 0.1) < 1e-5)
    model.scene.nodes["st1p1"]!.highlight = 0
    model.scene.nodes["st1p2"]!.state.tickGlow = 1
    items = model.scene.drawItems()
    #expect(items[0].material.emissive == .zero)
    #expect(abs(items[1].material.emissive.x - 0.08) < 1e-5)
    // hiding skips the whole subtree
    model.scene.nodes["st1p1"]!.state.isHiddenByTick = true
    #expect(model.scene.drawItems().isEmpty)
}

@Test func transparentItemsSortBackToFront() {
    let store = KernelMeshStore()
    let scene = FigureScene(id: "s", size: CGSize(width: 300, height: 300), camera: SceneCamera(value: .object(["spin": 0])))
    scene.addPart(PartSpec(id: "a", kind: "sphere", material: ["mat": "glass"], three: true, recipe: "{}"), start: 0, duration: 1, meshes: store)
    scene.addPart(PartSpec(id: "b", kind: "sphere", at: SIMD3(0, 0, 3), material: ["mat": "glass"], three: true, recipe: "{}"), start: 0, duration: 1, meshes: store)
    scene.addPart(PartSpec(id: "c", kind: "sphere", three: true, recipe: "{}"), start: 0, duration: 1, meshes: store)
    scene.update(to: 1)
    let (opaque, clear) = FigureScene.split(scene.drawItems())
    #expect(opaque.map(\.nodeID) == ["c"])
    #expect(clear.first?.depth ?? 0 >= clear.last?.depth ?? 0)
}

// MARK: Ticks

@Test func ticksFilterSortClampAndWriteTheirBits() {
    let clock = SceneClock()
    let model = makeModel(clock: clock)
    addBall(model)
    model.addTick(id: "st1t2", start: 0)
    model.addTick(id: "st1t1", start: 0)
    model.addTick(id: "st1t3", start: 50)
    var seen: [(String, Double)] = []
    var dts: [Double] = []
    model.tickProvider = { stage, entries, dt in
        seen = entries
        dts.append(dt)
        let pose = PartPose(pos: SIMD3(1, 2, 3), rot: nil, scale: 0, show: false, glow: 5, color: "#FF0000")
        return TickRecord(partNumber: 1, pose: pose).flat
    }
    clock.t = 10
    model.runTicks(at: 10)
    #expect(seen.map(\.0) == ["st1t1", "st1t2"])              // sorted, start ≤ now
    #expect(abs(dts[0] - 1.0 / 60) < 1e-9)
    let state = model.scene.nodes["st1p1"]!.state
    #expect(state.tickPosition == SIMD3(1, 2, 3))
    #expect(state.tickScale == 0.0001)
    #expect(state.isHiddenByTick)
    #expect(state.tickGlow == 1)
    #expect(state.tickColor?.x == 1)
    #expect(model.scene.tickedPartIDs == ["st1p1"])
    model.runTicks(at: 10.0001)
    #expect(dts[1] == 1.0 / 120)
    model.runTicks(at: 50)
    #expect(dts[2] == 0.1)
}

@Test func tickPoseBeatsMotionsAndClearsWithTheLastTick() {
    let clock = SceneClock()
    let model = makeModel(clock: clock)
    addBall(model)
    model.addMotion(MotionOp(target: "st1p1", kind: .bob, period: 1, amount: 1), start: 0)
    model.addTick(id: "t", start: 0)
    model.tickProvider = { _, _, _ in TickRecord(partNumber: 1, pose: PartPose(pos: SIMD3(9, 9, 9))).flat }
    model.runTicks(at: 1)
    model.scene.update(to: 1.25)
    #expect(model.scene.nodes["st1p1"]!.state.position == SIMD3(9, 9, 9))
    model.removeTick(id: "t")
    #expect(model.scene.tickedPartIDs.isEmpty)
    #expect(model.scene.nodes["st1p1"]!.state.tickPosition == nil)
}

@Test func missingPartsAndZeroPartNumbersAreSkipped() {
    let clock = SceneClock()
    let model = makeModel(clock: clock)
    addBall(model)
    model.scene.applyTickRecords(TickRecord(partNumber: 0, pose: PartPose(scale: 2)).flat + TickRecord(partNumber: 9, pose: PartPose(scale: 2)).flat)
    #expect(model.scene.tickedPartIDs.isEmpty)
}

// MARK: Framing

@Test func unitSphereFitsAtTheAnalyticDistance() {
    let clock = SceneClock()
    let model = makeModel(rect: CGRect(x: 0, y: 0, width: 190, height: 190), spin: 0, clock: clock)   // square object rect
    addBall(model)
    model.scene.update(to: 0)
    // A sphere of radius 1 under plane normals k·right − forward needs d = √(k² + 1), k = f/0.88.
    let f = 1 / tan(35 * Double.pi / 360), k = f / 0.88
    let distance = model.scene.framing!.distance
    #expect(abs(distance - (k * k + 1).squareRoot()) < 0.05)
    #expect(model.scene.nearPlane == max(0.01, distance / 500))
    #expect(model.scene.farPlane == 500)
    #expect(length(model.scene.framing!.center) < 0.01)
}

@Test func bisectionClampsToItsRange() {
    #expect(abs(FigureScene.bisectDistance(required: 12) - 12) < 1e-4)
    #expect(FigureScene.bisectDistance(required: 0.01) < 0.1001)
    #expect(FigureScene.bisectDistance(required: 5000) == 1000)
}

@Test func zoomAboveOnePointOneActsAsOnePointOne() {
    let clock = SceneClock()
    let a = makeModel(spin: 0, clock: clock), b = makeModel(spin: 0, clock: clock), c = makeModel(spin: 0, clock: clock)
    for m in [a, b, c] { addBall(m) }
    b.scene.camera.zoom = 1.1
    c.scene.camera.zoom = 3
    for m in [a, b, c] { m.scene.update(to: 0) }
    #expect(abs(b.scene.framing!.distance - a.scene.framing!.distance / 1.1) < 1e-4)
    #expect(c.scene.framing!.distance == b.scene.framing!.distance)
}

@Test func growAndPulseNeverDisturbFraming() {
    let clock = SceneClock()
    let model = makeModel(spin: 0, clock: clock)
    addBall(model, start: 100)                                    // still tiny
    model.scene.update(to: 0)
    let early = model.scene.framing!.distance
    model.scene.needsRefit = true
    model.scene.update(to: 200)
    #expect(abs(model.scene.framing!.distance - early) < 1e-4)
}

@Test func turningFiguresFrameEightYawsStillOnesOne() {
    let turning = FigureScene(id: "a", size: CGSize(width: 300, height: 300), camera: SceneCamera(value: .object(["spin": 0.5])))
    #expect(turning.framingViews().count == 8)
    #expect(abs(turning.framingViews()[1].yaw + Double.pi / 4) < 1e-9)
    let still = FigureScene(id: "b", size: CGSize(width: 300, height: 300), camera: SceneCamera(value: .object(["spin": 0])))
    #expect(still.framingViews().count == 1)
    #expect(still.framingViews()[0].yaw == 0)
    still.beginFrontSwing(start: 0, yaw: 1, speed: 1, minDuration: 0, maxDuration: 1)
    still.setRestingYaw(1)
    #expect(still.framingViews()[0].yaw == 1)
}

@Test func settledExtentIsInsideTheRectAndStartsSnapped() {
    let clock = SceneClock()
    let model = makeModel(rect: CGRect(x: 0, y: 0, width: 300, height: 300), spin: 0, clock: clock)
    addBall(model)
    model.scene.update(to: 0)
    let extent = model.scene.settledExtent!
    #expect(extent.minX > 0 && extent.maxX < 300 && extent.minY > 0 && extent.maxY < 300)
    #expect(model.scene.framingRevision == 1)
    #expect(model.scene.settledLeft.count == 145)                 // object height 288: ceil(288/2) + 1
}

@Test func tickedFramesOnlyGrow() {
    let clock = SceneClock()
    let model = makeModel(spin: 0, clock: clock)
    addBall(model)
    model.scene.update(to: 0)
    model.scene.applyTickRecords(TickRecord(partNumber: 1, pose: PartPose(scale: 3)).flat)
    model.scene.refit()
    let big = model.scene.framing!.distance
    model.scene.applyTickRecords(TickRecord(partNumber: 1, pose: PartPose(scale: 1)).flat)
    model.scene.refit()
    #expect(model.scene.framing!.distance == big)
}

@Test func onceMotionRefitsEveryQuarterSecondWhileTravelling() {
    let clock = SceneClock()
    let model = makeModel(spin: 0, clock: clock)
    addBall(model)
    model.scene.update(to: 0)
    model.addMotion(MotionOp(target: "st1p1", kind: .path, period: 1, points: [SIMD3(0, 0, 0), SIMD3(1, 0, 0)], once: true), start: 0)
    let revision = model.scene.framingRevision
    for i in 1...60 { model.scene.update(to: Double(i) / 60) }
    #expect(model.scene.framingRevision - revision == 4 || model.scene.framingRevision - revision == 5)
}

// MARK: Camera math

@Test func eyeLooksFromPlusZAtThetaZero() {
    let scene = FigureScene(id: "s", size: CGSize(width: 300, height: 300), camera: SceneCamera(value: .object(["tilt": 0, "spin": 0, "distance": 5])))
    #expect(abs(scene.eye.z - 5) < 1e-6 && abs(scene.eye.x) < 1e-6 && abs(scene.eye.y) < 1e-6)
    let centre = scene.projectLive(.zero)
    #expect(abs(centre.x - 150) < 1e-3 && abs(centre.y - 150) < 1e-3)
    #expect(scene.projectLive(SIMD3(1, 0, 0)).x > 150)            // right is +x
    #expect(scene.projectLive(SIMD3(0, 1, 0)).y < 150)            // up is up on the canvas
}

@Test func rectFoldMatchesTheContractFormula() {
    let fold = StageMath.rectFold(rect: CGRect(x: 100, y: 50, width: 200, height: 100), targetWidth: 400, targetHeight: 200)
    #expect(fold.columns.0.x == 0.5 && fold.columns.1.y == 0.5)
    #expect(fold.columns.3.x == (200 + 200) / 400 - 1)
    #expect(fold.columns.3.y == 1 - (100 + 100) / 200)
    #expect(StageMath.rectFold(rect: nil, targetWidth: 400, targetHeight: 200) == matrix_identity_float4x4)
}

// MARK: Studio uniforms

func studioFrame(_ model: FigureStageModel, width: CGFloat = 1200, height: CGFloat = 800) -> RenderFrame {
    let output = StageFrameOutput(items: model.scene.drawItems(), capsules: [], words: [])
    return RenderFrame(model: model, output: output, drawablePx: 2, knobs: StageKnobs(environment: [:]))
}

@Test func frameBlockIsFourHundredBytesAndMatchesTheTable() {
    #expect(MemoryLayout<FrameBlock>.stride == 400)
    let clock = SceneClock()
    let model = makeModel(spin: 0, clock: clock)
    addBall(model)
    run(model, clock, until: 1)
    let frame = studioFrame(model)
    let block = StudioRig.frameBlock(frame, targetSize: CGSize(width: 1200, height: 800))
    let (c, r, minY) = StudioRig.bounds(of: frame.items)
    #expect(abs(block.shadow.x - 1.0 / 1024) < 1e-7)
    #expect(block.shadow.y == 0.0015)
    #expect(abs(block.shadow.z - 0.004 * r) < 1e-6)
    #expect(block.shadow.w == 1.6)
    #expect(abs(block.ground.x - (minY - 0.004 * r)) < 1e-6)
    #expect(abs(block.ground.w - 1.9 * r) < 1e-6)
    #expect(block.groundColor == SIMD4(0.2, 0.25, 0.36, 0.3))
    #expect(abs(block.occlusion.x - r * 0.2) < 1e-6 && block.occlusion.y == 2.2 && block.occlusion.z == 1)
    #expect(abs(block.key.w - 7.5 * r * StudioRig.overheadLight.y) < 1e-4)
    #expect(block.grade == SIMD4(1, 1.3, 1.365, 0))
    #expect(block.environment.w == 1.7 && block.environment.z == 0.9)
    #expect(abs(block.keyColor.x - 2.4) < 1e-5 && abs(block.rimColor.z - 0.55) < 1e-5)
    #expect(length(c) < 0.01)
}

@Test func lightsFollowTheCameraInAzimuth() {
    let clock = SceneClock()
    let model = makeModel(spin: 0, clock: clock)
    addBall(model)
    run(model, clock, until: 1)
    model.scene.theta = 0
    let a = StudioRig.frameBlock(studioFrame(model), targetSize: CGSize(width: 400, height: 400))
    #expect(length(SIMD3(a.key.x, a.key.y, a.key.z) - StudioRig.keyDirection) < 1e-5)
    model.scene.theta = 1
    let yaw = StudioRig.cameraYaw(view: model.scene.viewMatrix)
    #expect(abs(yaw - 1) < 1e-5)
    let b = StudioRig.frameBlock(studioFrame(model), targetSize: CGSize(width: 400, height: 400))
    #expect(abs(b.key.y - a.key.y) < 1e-5)
    let expected = simd_quatf(angle: 1, axis: SIMD3(0, 1, 0)).act(StudioRig.keyDirection)
    #expect(length(SIMD3(b.key.x, b.key.y, b.key.z) - expected) < 1e-5)
}

@Test func emptyStudioFrameUsesTheContractBounds() {
    let (c, r, _) = StudioRig.bounds(of: [])
    #expect(c == .zero && r == 1)
}

@Test func hatchSpacingFollowsPixelWorld() {
    let clock = SceneClock()
    let model = makeModel(spin: 0, clock: clock)
    addBall(model)
    run(model, clock, until: 1)
    let frame = studioFrame(model)
    let block = StudioRig.frameBlock(frame, targetSize: CGSize(width: 3200, height: 800))
    let pixelWorld = 2 * frame.orbitRadius * tan(frame.fieldOfViewDegrees * .pi / 360) / Float(frame.objectPixels.height)
    #expect(abs(block.cutHatch.x - pixelWorld * 9 * 2) < 1e-5)
}

@Test func rayBaseReachesTheProjectedPoint() {
    let clock = SceneClock()
    let model = makeModel(spin: 0, clock: clock)
    addBall(model)
    run(model, clock, until: 1)
    let frame = studioFrame(model)
    let size = CGSize(width: 1200, height: 800)
    let block = StudioRig.frameBlock(frame, targetSize: size)
    // A half-resolution pixel's ray at any depth must project back to that pixel.
    let p = SIMD2<Float>(300, 100)
    let ray = SIMD3(block.rayBase.x, block.rayBase.y, block.rayBase.z)
        + p.x * SIMD3(block.rayStepX.x, block.rayStepX.y, block.rayStepX.z) + p.y * SIMD3(block.rayStepY.x, block.rayStepY.y, block.rayStepY.z)
    let world = frame.eye + ray * 7
    let clip = block.viewProjection * SIMD4(world, 1)
    #expect(abs((clip.x / clip.w + 1) / 2 * 600 - 300.5) < 0.01)
    #expect(abs((1 - clip.y / clip.w) / 2 * 400 - 100.5) < 0.01)
    let forwardDepth = dot(world - frame.eye, SIMD3(block.viewForward.x, block.viewForward.y, block.viewForward.z))
    #expect(abs(forwardDepth - 7) < 1e-3)
}

// MARK: Labels

@Test func fitFollowsItsFourSteps() {
    // One line 200 wide at size 20.
    #expect(LabelLayout.fit(slot: .right, width: 300, height: 20, size: 20, oneLineWidth: 200, twoLineWidth: 110) == nil)
    #expect(LabelLayout.fit(slot: .right, width: 300, height: 100, size: 20, oneLineWidth: 200, twoLineWidth: 110)?.lines == 1)
    #expect(LabelLayout.fit(slot: .right, width: 150, height: 100, size: 20, oneLineWidth: 200, twoLineWidth: 110)?.lines == 2)
    let tooLow = LabelLayout.fit(slot: .right, width: 150, height: 40, size: 20, oneLineWidth: 200, twoLineWidth: 110)!
    #expect(tooLow.lines == 1 && tooLow.size == 15)
    #expect(LabelLayout.fit(slot: .right, width: 130, height: 40, size: 20, oneLineWidth: 200, twoLineWidth: 110) == nil)
    #expect(LabelLayout.fit(slot: .top, width: 150, height: 0, size: 20, oneLineWidth: 200, twoLineWidth: 110)?.lines == 2)
}

@Test func wrapLimitAndHalosAreExact() {
    #expect(LabelLayout.wrapLimit(labelAreaWidth: 300) == 120)
    #expect(LabelLayout.wrapLimit(labelAreaWidth: 600) == 200)
    #expect(LabelLayout.wrapLimit(labelAreaWidth: 1000) == 240)
    #expect(LabelLayout.halo(ink: "#FFFFFF") == SIMD4(0.031373, 0.054902, 0.117647, 0.55))
    #expect(LabelLayout.halo(ink: "#15171C") == SIMD4(1, 1, 1, 0.6))
    #expect(LabelLayout.halo(ink: "#30333A") == SIMD4(0, 0, 0, 0))
}

@Test func firstWishFollowsWideAndTallRules() {
    let wide = CGRect(x: 0, y: 0, width: 300, height: 100)
    #expect(LabelLayout.firstWish(dot: CGPoint(x: 40, y: 50), extent: wide) == .left)
    #expect(LabelLayout.firstWish(dot: CGPoint(x: 260, y: 50), extent: wide) == .right)
    #expect(LabelLayout.firstWish(dot: CGPoint(x: 150, y: 50), extent: wide) == .bottom)   // midY ≤ dot.y
    #expect(LabelLayout.firstWish(dot: CGPoint(x: 150, y: 49), extent: wide) == .top)
    let tall = CGRect(x: 0, y: 0, width: 100, height: 100)
    #expect(LabelLayout.firstWish(dot: CGPoint(x: 50, y: 10), extent: tall) == .right)
    #expect(LabelLayout.firstWish(dot: CGPoint(x: 49, y: 10), extent: tall) == .left)
}

@Test func spreadKeepsGapsOrderAndBounds() {
    let out = LabelLayout.spread(wishes: [100, 101, 102], lengths: [20, 20, 20], gap: 6, low: 0, high: 1000)
    #expect(out[1] - out[0] >= 26 - 1e-9 && out[2] - out[1] >= 26 - 1e-9)
    #expect(abs(out[1] - 101) < 1e-6)
    let clamped = LabelLayout.spread(wishes: [5, 6], lengths: [20, 20], gap: 14, low: 0, high: 1000)
    #expect(clamped[0] - 10 >= 0)
    let apart = LabelLayout.spread(wishes: [100, 300], lengths: [20, 20], gap: 6, low: 0, high: 1000)
    #expect(apart == [100, 300])
}

@Test func labelsStandOffTheExtentAndWriteFromTheirBaseline() {
    let clock = SceneClock()
    let model = makeModel(rect: CGRect(x: 100, y: 100, width: 600, height: 400), spin: 0, clock: clock)
    addBall(model)
    model.addLabel(LabelSpec(id: "l1", point: SIMD3(1, 0, 0), text: "ribs", side: "right", fontSize: 20), start: 0, duration: 0.5)
    run(model, clock, until: 2)
    let label = model.labels[0]
    let extent = model.avoidedExtent()!
    let box = label.shownBox!
    #expect(label.slot == .right)
    #expect(abs(box.minX - (extent.maxX + 22)) < 2)
    #expect(box.height == 20 * 1.12)
    let output = model.frame(now: clock.t, px: 2)
    let words = output.words[0]
    #expect(words.anchor == .start)
    #expect(abs(words.baseline - (box.minY + 17.9)) < 1)
    #expect(output.capsules.count == 2)
    #expect(abs(output.capsules[0].radius - 2.2) < 1e-5)
    #expect(abs(output.capsules[0].haloWidth - 2.8) < 1e-5)
    #expect(abs(output.capsules[1].radius - 7.2) < 1e-5)
    #expect(abs(output.capsules[1].haloWidth - 3.2) < 1e-5)
    #expect(output.capsules[1].a == output.capsules[1].b)
}

@Test func labelReplacementBySameIDFollowOrNearbyPoint() {
    let clock = SceneClock()
    let model = makeModel(clock: clock)
    model.addLabel(LabelSpec(id: "a", point: SIMD3(0, 0, 0), text: "x"), start: 0, duration: 1)
    model.addLabel(LabelSpec(id: "b", point: SIMD3(0.01, 0, 0), text: "y"), start: 0, duration: 1)
    #expect(model.labels.map(\.spec.id) == ["b"])
    model.addLabel(LabelSpec(id: "c", point: SIMD3(1, 0, 0), follow: "p", text: "y"), start: 0, duration: 1)
    model.addLabel(LabelSpec(id: "d", follow: "p", text: "z"), start: 0, duration: 1)
    #expect(model.labels.map(\.spec.id) == ["b", "d"])
    #expect(LabelSpec(id: "e", text: "z", fontSize: 0).fontSize == 19)
}

@Test func leaderEdgesAndFadeAreExact() {
    let box = CGRect(x: 10, y: 20, width: 100, height: 30)
    #expect(LabelLayout.leaderStart(box: box, slot: .left) == CGPoint(x: 115, y: 35))
    #expect(LabelLayout.leaderStart(box: box, slot: .right) == CGPoint(x: 5, y: 35))
    #expect(LabelLayout.leaderStart(box: box, slot: .top) == CGPoint(x: 60, y: 53))
    #expect(LabelLayout.leaderStart(box: box, slot: .bottom) == CGPoint(x: 60, y: 17))
    let label = StageLabel(spec: LabelSpec(id: "a", text: "x"), start: 1, duration: 1, measure: FixedMeasure())
    label.shownBox = box
    label.slot = .right
    let half = LabelLayout.capsules(label: label, now: 1.125, origin: .zero, px: 1, ink: SIMD4(1, 1, 1, 1), halo: SIMD4(0, 0, 0, 0))
    #expect(half[0].color.w == 0.5)
}

@Test func boxesEaseByTheContractRateAndFirstTimeSnaps() {
    let label = StageLabel(spec: LabelSpec(id: "a", text: "x"), start: 0, duration: 1, measure: FixedMeasure())
    label.targetBox = CGRect(x: 100, y: 0, width: 10, height: 10)
    #expect(!LabelLayout.easeBoxes(labels: [label], now: 1, lastEase: nil))
    #expect(label.shownBox?.minX == 100)
    label.targetBox = CGRect(x: 200, y: 0, width: 20, height: 10)
    #expect(LabelLayout.easeBoxes(labels: [label], now: 1 + 1.0 / 60, lastEase: 1))
    #expect(abs(label.shownBox!.minX - 122) < 0.01)
    #expect(label.shownBox!.width == 20)                          // size jumps
}

@Test func penWaypointsGiveDotThenStart() {
    let clock = SceneClock()
    let model = makeModel(spin: 0, clock: clock)
    addBall(model)
    model.addLabel(LabelSpec(id: "l", follow: "st1p1", text: "hello", side: "top", fontSize: 20), start: 0, duration: 1)
    #expect(model.penWaypoints(forPart: "st1p1").count == 1)
    model.scene.update(to: 0)
    let points = model.penWaypoints(forLabel: "l")
    #expect(points.count == 2)
    let extent = model.scene.settledExtent!.offsetBy(dx: model.rects.objectRect.minX, dy: model.rects.objectRect.minY)
    #expect(abs(points[1].y - (extent.minY - 16 - 10)) < 1e-6)
    #expect(abs(points[1].x - (points[0].x - 25)) < 1e-6)
}

// MARK: Pointer

@Test func dragNeedsThreeUnitsThenTakesControlForGood() {
    let clock = SceneClock()
    let model = makeModel(clock: clock)
    addBall(model)
    model.pointerDown(at: CGPoint(x: 300, y: 300))
    model.pointerDragged(to: CGPoint(x: 302, y: 300))
    #expect(!model.isDragging && model.scene.dragThetaDelta == 0)
    model.pointerDragged(to: CGPoint(x: 304, y: 300))
    #expect(model.isDragging && model.userTookControl && model.scene.isUserDragging)
    let h = Double(model.scene.size.height)
    #expect(abs(model.scene.dragThetaDelta - (-2 * Double.pi * 2 / h)) < 1e-9)
    model.pointerUp(at: CGPoint(x: 304, y: 300)) { _, _ in nil }
    #expect(!model.isDragging && model.relayoutAfterTurn && !model.scene.isUserDragging)
    #expect(model.spinScale(at: 1) == 0)                          // never auto-turns again
    run(model, clock, until: 3)
    #expect(!model.relayoutAfterTurn)                             // settled
    #expect(model.viewExtent != nil)
}

@Test func clickTakesLabelsFirstThenPicksInsideTheObject() {
    let clock = SceneClock()
    let model = makeModel(spin: 0, clock: clock)
    addBall(model, name: "front_wheel")
    model.addLabel(LabelSpec(id: "l", follow: "st1p1", text: "wheel", fontSize: 20), start: 0, duration: 0.1)
    run(model, clock, until: 2)
    var clicks: [StageClick] = []
    model.onPartClicked = { clicks.append($0) }
    let dot = model.labels[0].dot
    model.pointerDown(at: dot)
    model.pointerUp(at: CGPoint(x: dot.x + 8, y: dot.y)) { _, _ in Issue.record("no pick for a label hit"); return nil }
    #expect(clicks.last?.isLabelled == true)
    #expect(clicks.last?.partID == "st1p1")
    #expect(!model.scene.highlightStarts.isEmpty)

    model.labels[0].shownBox = CGRect(x: -1000, y: -1000, width: 1, height: 1)
    model.labels[0].dot = CGPoint(x: -1000, y: -1000)
    let inside = CGPoint(x: model.rects.objectRect.midX, y: model.rects.objectRect.midY)
    model.pointerDown(at: inside)
    model.pointerUp(at: inside) { _, _ in "st1p1" }
    // Its own label names a picked part, wherever the label sits.
    #expect(clicks.last == StageClick(name: "wheel", partID: "st1p1", isLabelled: true))
    model.removeLabel(id: "l")
    model.pointerDown(at: inside)
    model.pointerUp(at: inside) { _, _ in "st1p1" }
    #expect(clicks.last == StageClick(name: "the front wheel", partID: "st1p1", isLabelled: false))

    clicks.removeAll()
    let outside = CGPoint(x: model.rects.objectRect.minX - 5, y: inside.y)
    model.pointerDown(at: outside)
    model.pointerUp(at: outside) { _, _ in Issue.record("no pick outside the object"); return nil }
    #expect(clicks.isEmpty)
}

@Test func partNamesFollowTheOrder() {
    #expect(PartNaming.name(of: nil) == "this part")
    let store = KernelMeshStore()
    let scene = FigureScene(id: "s", size: CGSize(width: 300, height: 300), camera: SceneCamera())
    scene.addPart(PartSpec(id: "a", kind: "sphere", material: ["color": "#E5484D"], three: true, recipe: "{}"), start: 0, duration: 1, meshes: store)
    #expect(PartNaming.name(of: scene.nodes["a"]) == "the red ball")
    scene.addPart(PartSpec(id: "b", kind: "box", material: ["bands": ["#FFFFFF", "#000000"]], three: true, recipe: "{}"), start: 0, duration: 1, meshes: store)
    #expect(PartNaming.name(of: scene.nodes["b"]) == "the striped block")
    scene.addPart(PartSpec(id: "c", kind: "cone", material: ["color": "#5AA8F5"], three: true, recipe: "{}", name: "nose-cone"), start: 0, duration: 1, meshes: store)
    #expect(PartNaming.name(of: scene.nodes["c"]) == "the nose cone")
    #expect(PartNaming.colorWords.count == 19)
    #expect(PartNaming.colorWord(linear: SIMD3(0, 0, 0)) == "black")
    #expect(PartNaming.shapeWord(kind: "gear") == "part")
}

// MARK: Interactive rect and handle

@Test func interactiveRectIsStageDuringBuildThenExtentAndLabels() {
    let clock = SceneClock()
    let model = makeModel(spin: 0, clock: clock)
    addBall(model)
    model.addLabel(LabelSpec(id: "l", follow: "st1p1", text: "wheel", fontSize: 20), start: 0, duration: 0.1)
    #expect(model.computeInteractiveRect(at: 0.1) == model.rects.rect.insetBy(dx: -10, dy: -10))
    var reports: [CGRect?] = []
    model.onInteractiveRectChange = { reports.append($0) }
    run(model, clock, until: 2)
    let box = model.labels[0].shownBox!
    let rect = model.interactiveRect!
    #expect(rect.contains(box))
    #expect(rect.width < model.rects.rect.width + 20)
    let count = reports.count
    model.updateInteractiveRect(at: clock.t)
    #expect(reports.count == count)                               // under one unit: no report
}

@Test func handleFrameFollowsTheContract() {
    let display = CGRect(x: 100, y: 200, width: 1000, height: 800)
    #expect(HandlePlacement.frame(rect: CGRect(x: 10, y: 20, width: 100, height: 50), display: display, pointsPerUnit: 2) == CGRect(x: 120, y: 860, width: 200, height: 100))
    #expect(HandlePlacement.frame(rect: nil, display: display, pointsPerUnit: 2) == nil)
    #expect(HandlePlacement.frame(rect: CGRect(x: 0, y: 0, width: 7.9, height: 50), display: display, pointsPerUnit: 2) == nil)
    let point = HandlePlacement.canvasPoint(viewPoint: CGPoint(x: 10, y: 10), panelFrame: CGRect(x: 120, y: 860, width: 200, height: 100), display: display, pointsPerUnit: 2)
    #expect(point == CGPoint(x: 15, y: 65))
}

// MARK: Board

@Test func boardRoutesElementsAndReplacesStages() {
    let clock = SceneClock()
    clock.t = 5
    let board = FigureStageBoard(environment: .init(canvasSize: CGSize(width: 1400, height: 900), now: clock.read, meshes: KernelMeshStore(),
                                                    measure: FixedMeasure(), knobs: StageKnobs(environment: [:])))
    var gone = 0
    board.onStageGone = { _, _ in gone += 1 }
    board.paintStage(StageSpec(id: "st1", rect: CGRect(x: 0, y: 0, width: 300, height: 300), canvas: .zero, look: "studio"))
    #expect(board.stages["st1"]?.look == .studio)
    #expect(board.stages["st1"]?.rects.outerRect == CGRect(x: 4, y: 4, width: 296, height: 296))
    board.paintPart(PartSpec(id: "st1p1", kind: "sphere", three: true, recipe: "{}"), stage: "st1")
    #expect(board.stages["st1"]?.scene.nodes["st1p1"]?.growStart == 5)
    #expect(board.stages["st1"]?.scene.nodes["st1p1"]?.growDuration == 0.65)
    board.paintTick(id: "t", stage: "st1", timing: ElementTiming(start: 7))
    #expect(board.stages["st1"]?.ticks["t"] == 7)
    board.paintPart(PartSpec(id: "x", kind: "sphere", three: true, recipe: "{}"), stage: "nobody")   // ignored
    board.paintStage(StageSpec(id: "st1", rect: CGRect(x: 0, y: 0, width: 300, height: 300), canvas: .zero))
    #expect(gone == 1)
    #expect(board.stages["st1"]?.scene.nodes.isEmpty == true)
    #expect(board.stages["st1"]?.look == .illustrated)
    board.holdAllStill()
    #expect(board.stages["st1"]?.heldStillSince == 5)
    board.clear()
    #expect(board.stages.isEmpty && gone == 2)
}

@Test func boardTakesARunsMarks() throws {
    let clock = SceneClock()
    let board = FigureStageBoard(environment: .init(canvasSize: CGSize(width: 1400, height: 900), now: clock.read, meshes: KernelMeshStore(),
                                                    measure: FixedMeasure(), knobs: StageKnobs(environment: [:])))
    board.apply(.stage(StageMark(id: "st1", rect: FigureRect(x: 0, y: 0, width: 400, height: 300), ink: "#15171C", camera: StageCamera(), look: "studio")))
    board.apply(.part(PartMark(id: "st1p1", stage: "st1", kind: "sphere", recipe: "{}", pos: SIMD3(1, 0, 0), rotate3: .zero, scale3: 2, material: [:], params: [:])))
    board.apply(.label(LabelMark(id: "st1l1", stage: "st1", follow: "st1p1", text: "a", size: 20, tone: "ink")))
    board.apply(.motion(MotionMark(stage: "st1", op: MotionOp(target: "st1p1", kind: .pulse, period: 1, amount: 0.1))))
    board.apply(.camera(CameraMark(stage: "st1", op: CameraOp(options: ["turn": 90]))))
    let model = try #require(board.stages["st1"])
    #expect(model.scene.nodes["st1p1"]?.state.fullScale == 2)
    #expect(model.labels.count == 1 && model.scene.motions.count == 1)
    #expect(abs(model.viewYaw - 70 * Double.pi / 180) < 1e-9)
    #expect(model.haloRGBA == SIMD4(1, 1, 1, 0.6))
}

@Test func wireValuesDecode() throws {
    let part = PartSpec(value: .object(["id": "st1p1", "kind": "sphere", "at": .array([1, 2, 3]), "scale": 2, "three": true, "recipe": "{}", "name": "n"]))
    #expect(part.id == "st1p1" && part.at == SIMD3(1, 2, 3) && part.scale == 2 && part.three && part.name == "n")
    #expect(PartSpec(value: .object([:])).scale == 1)
    let op = try #require(MotionOp(value: .object(["target": "a", "period": 2])))
    #expect(op.kind == .spin && op.period == 2)
    #expect(MotionOp(value: .object(["kind": "spin"])) == nil)
    let cam = SceneCamera(value: .object(["tilt": 20, "fits": false]))
    #expect(cam.tilt == 20 && !cam.fits && cam.fieldOfView == 35 && cam.spin == 0.3 && cam.distance == 6)
}

@Test func illustratedMaterialDefaults() {
    let plain = IllustratedMaterial.resolve(["color": "#FFFFFF", "opacity": 1, "double": true])
    #expect(plain.color == SIMD4(1, 1, 1, 1) && plain.opacity == 1 && plain.isDoubleSided)
    let glow = IllustratedMaterial.resolve(["glow": true])
    #expect(abs(glow.emissive.x - 0.8) < 1e-6)
    let emissive = IllustratedMaterial.resolve(["emissive": "#FFFFFF", "emissiveIntensity": 2, "opacity": 0.5])
    #expect(abs(emissive.emissive.y - 2) < 1e-6 && emissive.opacity == 0.5)
}

// MARK: Registry

final class RecordingReporter: StageRendererReporting {
    var logs: [String] = []
    var events: [(String, String)] = []
    func log(_ line: String) { logs.append(line) }
    func track(event: String, detail: String) { events.append((event, detail)) }
}

@Test func noGPUFlagsTheBuild() throws {
    let suite = "stage-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let reporter = RecordingReporter()
    let registry = StageRendererRegistry(devices: { [] }, reporter: reporter, defaults: defaults, buildVersion: "69")
    #expect(!registry.isUnavailableForThisBuild)
    #expect(registry.sharedRenderer() == nil)
    #expect(registry.isUnavailableForThisBuild)
    #expect(reporter.events.first?.0 == "3d_renderer_unavailable")
    #expect(defaults.string(forKey: "helpii.screenDrawing.3dUnavailableBuild.v1") == "69")
    let later = StageRendererRegistry(devices: { [] }, defaults: defaults, buildVersion: "70")
    #expect(!later.isUnavailableForThisBuild)
}

@Test func secondGPUIsUsedAfterTheDefaultFails() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { return }
    let suite = "stage-tests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let reporter = RecordingReporter()
    var calls = 0
    let registry = StageRendererRegistry(devices: { [device, device] }, make: { d in
        calls += 1
        if calls == 1 { throw StageRendererError.resources("test") }
        return try StageRenderer(device: d)
    }, reporter: reporter, defaults: defaults, buildVersion: "69")
    #expect(registry.sharedRenderer() != nil)
    #expect(reporter.logs.contains { $0.hasPrefix("3D renderer failed on ") })
    #expect(reporter.events.first?.0 == "3d_renderer_default_gpu_failed")
    #expect(!registry.isUnavailableForThisBuild)
}

// MARK: GPU (skipped when no Metal device exists)

enum GPU {
    static let device = MTLCreateSystemDefaultDevice()
    static func renderer() throws -> StageRenderer? {
        guard let device else { return nil }
        return try StageRenderer(device: device)
    }
}

/// Offscreen. No window, no drawable.
func render(_ renderer: StageRenderer, _ model: FigureStageModel, clock: SceneClock, size: Int = 400, labels: Bool = false) throws -> (pixels: [UInt8], frame: RenderFrame) {
    let px = CGFloat(size) / model.rects.outerRect.width
    let output = model.frame(now: clock.t, px: px)
    let frame = RenderFrame(model: model, output: output, drawablePx: px, knobs: model.knobs)
    let height = Int((model.rects.outerRect.height * px).rounded(.up))
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size, height: height, mipmapped: false)
    d.usage = [.renderTarget, .shaderRead]
    d.storageMode = .shared
    let target = try #require(renderer.device.makeTexture(descriptor: d))
    let commands = try #require(renderer.queue.makeCommandBuffer())
    try renderer.encode(frame, into: target, commandBuffer: commands)
    commands.commit()
    commands.waitUntilCompleted()
    #expect(commands.error == nil, "\(String(describing: commands.error))")
    return (StagePixels.read(target), frame)
}

func pixel(_ bytes: [UInt8], _ x: Int, _ y: Int, width: Int) -> (b: UInt8, g: UInt8, r: UInt8, a: UInt8) {
    let i = (y * width + x) * 4
    return (bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3])
}

@Test func shadersCompileAndStudioPipelinesExist() throws {
    guard let renderer = try GPU.renderer() else { return }
    #expect(renderer.hasStudio, "\(String(describing: renderer.studioError))")
}

@Test func studioFigureFloatsOnAClearLayer() throws {
    guard let renderer = try GPU.renderer() else { return }
    let clock = SceneClock()
    let model = makeModel(rect: CGRect(x: 0, y: 0, width: 150, height: 150), spin: 0, clock: clock)
    addBall(model)
    run(model, clock, until: 3)
    let (bytes, _) = try render(renderer, model, clock: clock)
    let centre = pixel(bytes, 200, 200, width: 400)
    #expect(centre.a == 255)
    #expect(centre.r > centre.b && centre.r > centre.g)           // the part's own colour under the lights
    #expect(pixel(bytes, 2, 2, width: 400).a == 0)                // nothing paints behind the figure
    #expect(pixel(bytes, 397, 2, width: 400).a == 0)
}

@Test func studioGroundShadowIsTranslucentUnderTheFigure() throws {
    guard let renderer = try GPU.renderer() else { return }
    let clock = SceneClock()
    let model = makeModel(rect: CGRect(x: 0, y: 0, width: 150, height: 150), spin: 0, clock: clock)
    addBall(model)
    run(model, clock, until: 3)
    let (bytes, _) = try render(renderer, model, clock: clock)
    var soft = 0
    for y in stride(from: 200, to: 400, by: 2) {
        for x in stride(from: 100, to: 300, by: 2) {
            let p = pixel(bytes, x, y, width: 400)
            if p.a > 0 && p.a < 100 { soft += 1 }
        }
    }
    #expect(soft > 10)
}

@Test func illustratedFigureRendersWithItsInkOutline() throws {
    guard let renderer = try GPU.renderer() else { return }
    let clock = SceneClock()
    let model = FigureStageModel(spec: StageSpec(id: "st1", rect: CGRect(x: 0, y: 0, width: 150, height: 150), camera: .object(["spin": 0]),
                                                 canvas: CGSize(width: 400, height: 400), ink: "#00FF00"),
                                 measure: FixedMeasure(), knobs: StageKnobs(environment: [:]), now: clock.read)
    model.addPart(PartSpec(id: "st1p1", kind: "sphere", material: ["color": "#E5484D"]), start: 0, duration: 0.1, meshes: KernelMeshStore())
    run(model, clock, until: 3)
    let (bytes, _) = try render(renderer, model, clock: clock)
    #expect(pixel(bytes, 200, 200, width: 400).a == 255)
    #expect(pixel(bytes, 2, 2, width: 400).a == 0)
    // Walk left from the centre to the edge: an ink-green pixel must appear at the silhouette.
    var sawInk = false
    for x in stride(from: 200, through: 0, by: -1) {
        let p = pixel(bytes, x, 200, width: 400)
        if p.g > 180 && p.r < 120 && p.b < 120 { sawInk = true; break }
    }
    #expect(sawInk)
}

@Test func glassCutAndLabelsAllEncodeWithoutValidationErrors() throws {
    guard let renderer = try GPU.renderer() else { return }
    let clock = SceneClock()
    let model = makeModel(rect: CGRect(x: 0, y: 0, width: 400, height: 300), spin: 0.7, clock: clock)
    let store = KernelMeshStore()
    addBall(model, id: "st1p1", material: ["mat": "glass", "double": true], store: store)
    addBall(model, id: "st1p2", at: SIMD3(2, 0, 0), material: ["mat": "steel", "cut": [0, 0, 1, 0]], store: store)
    addBall(model, id: "st1p3", at: SIMD3(-2, 0, 0), material: ["mat": "glow", "bands": ["#FF0000", "#00FF00"]], store: store)
    model.addLabel(LabelSpec(id: "l", follow: "st1p2", text: "steel", fontSize: 20), start: 0, duration: 0.2)
    run(model, clock, until: 2)
    let (bytes, frame) = try render(renderer, model, clock: clock)
    #expect(!frame.capsules.isEmpty)
    #expect(bytes.contains { $0 != 0 })
}

@Test func debugAndNeutralModesCompileAndDraw() throws {
    guard let renderer = try GPU.renderer() else { return }
    for env in [["CANVAS_STUDIO_DEBUG": "shadow"], ["CANVAS_STUDIO_DEBUG": "ao"], ["CANVAS_STUDIO_TONEMAP": "neutral"], ["CANVAS_STUDIO_AO": "0"]] {
        let clock = SceneClock()
        let model = makeModel(rect: CGRect(x: 0, y: 0, width: 150, height: 150), spin: 0, env: env, clock: clock)
        addBall(model)
        run(model, clock, until: 2)
        let (bytes, _) = try render(renderer, model, clock: clock)
        #expect(pixel(bytes, 200, 200, width: 400).a == 255, "\(env)")
    }
}

@Test func hostConfiguresItsLayersWithoutAWindow() throws {
    guard let renderer = try GPU.renderer() else { return }
    let clock = SceneClock()
    let model = makeModel(rect: CGRect(x: 100, y: 50, width: 300, height: 200), clock: clock)
    let host = FigureStageHost(model: model, renderer: renderer, pixelsPerUnit: 2, knobs: StageKnobs(environment: [:]))
    #expect(host.layer.position == CGPoint(x: 100, y: 50))
    #expect(host.layer.bounds.size == CGSize(width: 300, height: 200))
    #expect(!host.metalLayer.isOpaque && host.metalLayer.framebufferOnly && host.metalLayer.pixelFormat == .bgra8Unorm)
    #expect(host.metalLayer.drawableSize == CGSize(width: 600, height: 400))
    #expect(host.px == 2)
    host.fadeIn(duration: 0.35, delay: 0)
    #expect(host.layer.animation(forKey: "fadein")?.duration == 0.35)
    host.invalidate()
}

@Test func pickFindsThePartAtACentrePixelAndNothingInACorner() throws {
    guard let renderer = try GPU.renderer() else { return }
    let clock = SceneClock()
    let model = makeModel(rect: CGRect(x: 0, y: 0, width: 150, height: 150), spin: 0, clock: clock)
    addBall(model)
    run(model, clock, until: 3)
    let (_, frame) = try render(renderer, model, clock: clock)
    let id = model.scene.nodes["st1p1"]!.identifier
    #expect(try renderer.pick(frame: frame, targetWidth: 400, targetHeight: 400, pixels: [CGPoint(x: 200, y: 200)]) == id)
    #expect(try renderer.pick(frame: frame, targetWidth: 400, targetHeight: 400, pixels: [CGPoint(x: 1, y: 1)]) == nil)
    #expect(try renderer.pick(frame: frame, targetWidth: 400, targetHeight: 400, pixels: [CGPoint(x: 1, y: 1), CGPoint(x: 200, y: 200)]) == id)
}

/// Writes sample figures as PNGs when STAGE_TEST_PNG_DIR is set, for looking at. Asserts nothing about appearance.
@Test func writeSampleFiguresWhenAsked() throws {
    guard let directory = ProcessInfo.processInfo.environment["STAGE_TEST_PNG_DIR"], let renderer = try GPU.renderer() else { return }
    let clock = SceneClock()
    let model = FigureStageModel(spec: StageSpec(id: "st1", rect: CGRect(x: 0, y: 0, width: 500, height: 320), camera: .object(["spin": 0]),
                                                 canvas: CGSize(width: 520, height: 340), ink: "#15171C", look: "studio"),
                                 measure: FixedMeasure(), knobs: StageKnobs(environment: [:]), now: clock.read)
    let store = KernelMeshStore()
    addBall(model, id: "st1p1", material: ["mat": "paint", "color": "#A8352D"], store: store)
    addBall(model, id: "st1p2", at: SIMD3(2.4, 0, 0), material: ["mat": "steel", "cut": [0, 0, 1, 0]], store: store)
    addBall(model, id: "st1p3", at: SIMD3(-2.4, 0, 0), material: ["mat": "glass"], store: store)
    addBall(model, id: "st1p4", at: SIMD3(0, 1.6, 0), material: ["mat": "gold"], store: store)
    model.addLabel(LabelSpec(id: "l", follow: "st1p2", text: "steel", fontSize: 20), start: 0, duration: 0.2)
    run(model, clock, until: 3)
    let (bytes, _) = try render(renderer, model, clock: clock, size: 1000)
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1000, height: bytes.count / 4000, mipmapped: false)
    d.storageMode = .shared
    let t = try #require(renderer.device.makeTexture(descriptor: d))
    bytes.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, 1000, bytes.count / 4000), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 4000) }
    try #require(StagePixels.png(t)).write(to: URL(fileURLWithPath: directory).appendingPathComponent("studio.png"))
}

/// A new placement reissues the interactive rect through it; the same one does not.
@Test func placementMovesTheInteractiveRectAndTheHitPoint() throws {
    let clock = SceneClock()
    let model = makeModel(clock: clock)
    var rects: [CGRect?] = []
    model.onInteractiveRectChange = { rects.append($0) }
    model.updateInteractiveRect(at: 0)
    let built = try #require(model.interactiveRect)
    rects = []
    let moved = CGAffineTransform(a: 2, b: 0, c: 0, d: 2, tx: 30, ty: 40)
    model.setPlacement(moved, at: 0)
    #expect(rects == [built.applying(moved)])
    model.setPlacement(moved, at: 0)
    #expect(rects.count == 1)

    addBall(model)
    let inside = CGPoint(x: model.rects.objectRect.midX, y: model.rects.objectRect.midY)
    var asked: CGPoint?
    _ = model.hitTest(at: inside.applying(moved), pick: { point, _ in asked = point; return nil })
    #expect(asked.map { abs($0.x - inside.x) < 0.001 && abs($0.y - inside.y) < 0.001 } == true)
    asked = nil
    _ = model.hitTest(at: inside, pick: { point, _ in asked = point; return nil })
    #expect(asked == nil || asked != inside)
}

// MARK: Labels, clicks, built-in parts

private func measured(_ text: String, requested: String? = nil, size: CGFloat = 20, dot: CGPoint) -> StageLabel {
    let label = StageLabel(spec: LabelSpec(id: text, text: text, side: requested, fontSize: size), start: 0, duration: 0.1, measure: FixedMeasure())
    label.dot = dot
    return label
}

@Test func candidatesAreFiveNotSix() {
    let list = LabelLayout.candidates(wish: .left, dot: CGPoint(x: 90, y: 90), extent: CGRect(x: 0, y: 0, width: 100, height: 100))
    #expect(list == [.left, .right, .right, .left, .bottom])
}

@Test func aLabelFittingNowhereIsSizeFourteenInTwoLines() {
    let label = measured("alphabetagamma deltaepsilonzeta", dot: CGPoint(x: 50, y: 50))
    let extent = CGRect(x: 0, y: 0, width: 100, height: 100)
    LabelLayout.layOut(labels: [label], extent: extent, labelArea: CGRect(x: -5, y: -5, width: 110, height: 110))
    #expect(label.fitting?.size == 14)
    #expect(label.fitting?.lines == 2)
    #expect(label.fitting?.width == label.twoLines!.width * 14 / 20)
}

@Test func crowdedSidesRebalance() {
    // Tall extent: left and right, tolerance 2. All dots just left of centre, each under width·0.2 from it.
    let extent = CGRect(x: 400, y: 100, width: 200, height: 400)
    let labels = (0..<4).map { measured("n\($0)", dot: CGPoint(x: 495 - CGFloat($0), y: 150 + CGFloat($0) * 60)) }
    LabelLayout.layOut(labels: labels, extent: extent, labelArea: CGRect(x: 0, y: 0, width: 1000, height: 600))
    #expect(labels.filter { $0.slot == .left }.count == 2)
    #expect(labels.filter { $0.slot == .right }.count == 2)
    #expect(labels.allSatisfy { $0.targetBox != nil })
    // The two moved were nearest the centre line.
    #expect(labels[0].slot == .right && labels[1].slot == .right)
}

@Test func requestedAndPlacedLabelsDoNotRebalance() {
    let extent = CGRect(x: 400, y: 100, width: 200, height: 400)
    let asked = (0..<4).map { measured("n\($0)", requested: "left", dot: CGPoint(x: 495, y: 150 + CGFloat($0) * 60)) }
    LabelLayout.layOut(labels: asked, extent: extent, labelArea: CGRect(x: 0, y: 0, width: 1000, height: 600))
    #expect(asked.allSatisfy { $0.slot == .left })
    let placed = (0..<4).map { measured("p\($0)", dot: CGPoint(x: 495, y: 150 + CGFloat($0) * 60)) }
    for label in placed {
        label.slot = .left
        label.fitting = LabelFitting(lines: 1, size: 20, width: 20)
    }
    LabelLayout.layOut(labels: placed, extent: extent, labelArea: CGRect(x: 0, y: 0, width: 1000, height: 600))
    #expect(placed.allSatisfy { $0.slot == .left })
}

@Test func aFarLabelDoesNotMoveAcross() {
    let extent = CGRect(x: 400, y: 100, width: 200, height: 400)
    let labels = (0..<4).map { measured("n\($0)", dot: CGPoint(x: 410, y: 150 + CGFloat($0) * 60)) }  // 90 from centre, threshold 40.
    LabelLayout.layOut(labels: labels, extent: extent, labelArea: CGRect(x: 0, y: 0, width: 1000, height: 600))
    #expect(labels.allSatisfy { $0.slot == .left })
}

@Test func labelHitsCarryTheRawTextAndPickedPartsTakeTheirLabel() {
    let clock = SceneClock()
    let model = makeModel(spin: 0, clock: clock)
    addBall(model, material: ["color": "#E5484D"])
    model.addLabel(LabelSpec(id: "l", follow: "st1p1", text: "Heart", fontSize: 20), start: 0, duration: 0.1)
    run(model, clock, until: 2)
    let label = model.labels[0]
    let onDot = model.hitTest(at: label.dot, pick: { _, _ in nil })
    #expect(onDot?.name == "Heart" && onDot?.isLabelled == true)

    // The part, picked away from the label: its own label names it.
    let far = CGPoint(x: label.dot.x + 15, y: label.dot.y + 15)
    label.shownBox = CGRect(x: -1000, y: -1000, width: 1, height: 1)
    let own = model.hitTest(at: far, pickEach: { _ in ["st1p1", nil] })
    #expect(own == StageClick(name: "Heart", partID: "st1p1", isLabelled: true))
}

@Test func anotherPartTakesANearLabelOnlyUnderForty() {
    let clock = SceneClock()
    let model = makeModel(spin: 0, clock: clock)
    addBall(model, material: ["color": "#E5484D"])
    addBall(model, id: "st1p2", at: SIMD3(0, 0, 0), material: ["color": "#E5484D"])
    model.addLabel(LabelSpec(id: "l", follow: "st1p1", text: "Heart", fontSize: 20), start: 0, duration: 0.1)
    run(model, clock, until: 2)
    let label = model.labels[0]
    label.shownBox = CGRect(x: -1000, y: -1000, width: 1, height: 1)
    let inside = CGPoint(x: model.rects.objectRect.midX, y: model.rects.objectRect.midY)
    label.dot = CGPoint(x: inside.x + 30, y: inside.y)
    #expect(model.hitTest(at: inside, pickEach: { _ in ["st1p2", nil] }) == StageClick(name: "Heart", partID: "st1p2", isLabelled: true))
    label.dot = CGPoint(x: inside.x + 50, y: inside.y)
    #expect(model.hitTest(at: inside, pickEach: { _ in ["st1p2", nil] }) == StageClick(name: "the red ball", partID: "st1p2", isLabelled: false))
    // A label whose dot picked the same part wins at any distance.
    #expect(model.hitTest(at: inside, pickEach: { _ in ["st1p2", "st1p2"] })?.isLabelled == true)
    // Nothing under the point: no click at all.
    #expect(model.hitTest(at: inside, pickEach: { _ in [nil, "st1p2"] }) == nil)
}

@Test func unnamedFigureKindsReadAsPart() {
    #expect(PartNaming.shapeWord(kind: "cyl") == "part")
    #expect(PartNaming.shapeWord(kind: "pipe") == "part")
    #expect(PartNaming.shapeWord(kind: "tube") == "tube")
    #expect(PartNaming.shapeWord(kind: "cylinder") == "cylinder")
}

private func nativeMesh(_ kind: String, _ params: [String: RecipeValue]) throws -> PartMesh {
    let recipe = try #require(NativeShapeRecipe.make(kind: kind, params: params))
    return try PartKernel.build(kind: PartKernel.nativePrefix + recipe.kind, recipeJSON: recipe.recipe.canonicalJSON)
}

@Test func figureRecipesCannotReachTheNativeTessellation() throws {
    // Only the native stand-in reads them.
    let torus = try PartKernel.build(kind: "torus", recipeJSON: #"{"radialSeg":32,"tubularSeg":128}"#)
    #expect(torus.vertexCount == 25 * 73)
    let sphere = try PartKernel.build(kind: "sphere", recipeJSON: #"{"seg":64,"heightSeg":40}"#)
    #expect(sphere.vertexCount == 65 * 44)
    #expect(throws: PartKernelError.unknownKind("native:teapot")) { try PartKernel.build(kind: "native:teapot", recipeJSON: "{}") }
}

@Test func nativeTessellationHasItsCounts() throws {
    #expect(try nativeMesh("sphere", [:]).vertexCount == 65 * 41)
    #expect(try nativeMesh("torus", [:]).vertexCount == 33 * 129)
}

@Test func aFromToCylinderConnectsItsPoints() throws {
    let params: [String: RecipeValue] = ["r": 0.1, "from": .array([0, 0, 0]), "to": .array([2, 0, 0])]
    let store = KernelMeshStore()
    let scene = FigureScene(id: "s", size: CGSize(width: 300, height: 300), camera: SceneCamera())
    scene.addPart(PartSpec(id: "c", kind: "cylinder", params: params), start: 0, duration: 1, meshes: store)
    let node = try #require(scene.nodes["c"])
    #expect(node.basePosition == SIMD3(1, 0, 0))
    let mesh = try #require(node.mesh?.mesh)
    #expect(abs((mesh.positions.map(\.x).max() ?? 0) - 1) < 1e-4)
    #expect(abs((mesh.positions.map(\.x).min() ?? 0) + 1) < 1e-4)
    #expect(abs((mesh.positions.map(\.y).max() ?? 0) - 0.1) < 1e-3)
}

@Test func colorsBecomeARampByHeightAndAlongATube() throws {
    let store = KernelMeshStore()
    let scene = FigureScene(id: "s", size: CGSize(width: 300, height: 300), camera: SceneCamera())
    scene.addPart(PartSpec(id: "b", kind: "sphere", material: ["colors": ["#FF0000", "#0000FF"]]), start: 0, duration: 1, meshes: store)
    let node = try #require(scene.nodes["b"])
    #expect(node.material.usesVertexColors)
    #expect(node.material.bands.count == 2)
    let mesh = try #require(node.mesh?.mesh)
    let top = try #require(mesh.positions.indices.max { mesh.positions[$0].y < mesh.positions[$1].y })
    let bottom = try #require(mesh.positions.indices.min { mesh.positions[$0].y < mesh.positions[$1].y })
    #expect(try #require(mesh.uvs)[top].y == 1)
    #expect(try #require(mesh.uvs)[bottom].y == 0)
    #expect(PartNaming.name(of: node).contains("striped") == false)
    #expect(try nativeMesh("sphere", [:]).uvs != mesh.uvs)
}

@Test func shaderKeepsThePhysicalRoughnessRule() {
    #expect(StageShaderSource.all.contains("max(part.surface.x, 0.0525) + max(max(variation.x, variation.y), variation.z)"))
}

/// The illustrated look's light is `normalize(−0.5·right + 0.85·up + 0.6·back)` in the camera's own axes, so it turns
/// with the camera.
@Test func theIllustratedLightIsUpperLeftFrontOfTheCamera() {
    let front = StageMath.lookAt(eye: SIMD3(0, 0, 5), target: .zero, up: SIMD3(0, 1, 0))
    let expected = simd_normalize(SIMD3<Float>(-0.5, 0.85, 0.6))
    #expect(simd_length(StudioRig.illustratedLight(view: front) - expected) < 1e-5)
    let side = StageMath.lookAt(eye: SIMD3(5, 0, 0), target: .zero, up: SIMD3(0, 1, 0))
    #expect(simd_length(StudioRig.illustratedLight(view: side) - simd_normalize(SIMD3<Float>(0.6, 0.85, 0.5))) < 1e-5)
}

/// On the GPU: a ball in the illustrated look is lit on its upper left and shaded on its lower right.
@Test func anIllustratedBallIsLitUpperLeft() throws {
    guard let renderer = try GPU.renderer() else { return }
    let clock = SceneClock()
    let model = makeModel(rect: CGRect(x: 0, y: 0, width: 400, height: 400), spin: 0, look: nil, clock: clock)
    addBall(model, material: ["color": "#3B82F6"])
    run(model, clock, until: 3)
    let (bytes, frame) = try render(renderer, model, clock: clock, size: 400)
    #expect(frame.lookKind == .illustrated)
    let height = bytes.count / 1600
    var xs: [Int] = [], ys: [Int] = []
    for y in 0..<height { for x in 0..<400 where pixel(bytes, x, y, width: 400).a > 200 && pixel(bytes, x, y, width: 400).b > 120 { xs.append(x); ys.append(y) } }
    let minX = try #require(xs.min()), maxX = try #require(xs.max()), minY = try #require(ys.min()), maxY = try #require(ys.max())
    let cx = (minX + maxX) / 2, cy = (minY + maxY) / 2, r = (maxX - minX) / 2
    func brightness(_ dx: Double, _ dy: Double) -> Int {
        let p = pixel(bytes, cx + Int(dx * Double(r)), cy + Int(dy * Double(r)), width: 400)
        return Int(p.r) + Int(p.g) + Int(p.b)
    }
    #expect(brightness(-0.45, -0.45) > brightness(0.55, 0.55) + 40)
    if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 400, height: height, mipmapped: false)
        d.storageMode = .shared
        let t = try #require(renderer.device.makeTexture(descriptor: d))
        bytes.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, 400, height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 1600) }
        try #require(StagePixels.png(t)).write(to: URL(fileURLWithPath: folder).appendingPathComponent("illustrated-ball-light.png"))
    }
}

/// Every sample up to 200; past that the first 6 (the extremes) and every step-th after them, 200 in all; with no
/// samples, every step-th vertex.
@Test func penSamplesFollowTheTwoHundredRule() {
    let few = (0..<150).map { SIMD3<Float>(Float($0), 0, 0) }
    #expect(FigureStageModel.penSamples(samples: few, positions: []) == few)
    let many = (0..<600).map { SIMD3<Float>(Float($0), 0, 0) }
    let picked = FigureStageModel.penSamples(samples: many, positions: [])
    #expect(picked.count == 200)
    #expect(Array(picked.prefix(6)) == Array(many.prefix(6)))
    #expect(picked[6] == many[6] && picked[7] == many[9])  // step (600 − 6) / 194 = 3
    let vertices = (0..<1000).map { SIMD3<Float>(Float($0), 0, 0) }
    let strided = FigureStageModel.penSamples(samples: [], positions: vertices)
    #expect(strided.count == 200 && strided[1] == vertices[5])
}

/// Picture: a figure with its pen stops marked (red: each part's spot; orange: a label's dot, then its start), on the
/// illustrated render. Written only with `HEYHELPII_RENDER_DIR`.
@Test func writePenStopsPictureWhenAsked() throws {
    guard let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"], let renderer = try GPU.renderer() else { return }
    let clock = SceneClock()
    let model = makeModel(rect: CGRect(x: 0, y: 0, width: 500, height: 360), spin: 0.5, look: nil, clock: clock)
    let store = KernelMeshStore()
    addBall(model, id: "st1p1", material: ["color": "#F59E0B"], store: store)
    addBall(model, id: "st1p2", at: SIMD3(2.6, 0.4, 0), material: ["color": "#3B82F6"], store: store)
    addBall(model, id: "st1p3", at: SIMD3(-2.4, -0.3, 0.5), material: ["color": "#10B981"], store: store)
    model.addLabel(LabelSpec(id: "l", follow: "st1p2", text: "planet", side: "top", fontSize: 20), start: 0, duration: 0.5)
    run(model, clock, until: 3)
    let size = 1000
    let (bytes, _) = try render(renderer, model, clock: clock, size: size)
    let height = bytes.count / (size * 4)
    var pixels = bytes
    let scale = CGFloat(size) / model.rects.outerRect.width
    func dot(_ p: CGPoint, _ colour: (UInt8, UInt8, UInt8)) {
        let cx = Int((p.x - model.rects.outerRect.minX) * scale), cy = Int((p.y - model.rects.outerRect.minY) * scale)
        for y in max(0, cy - 9)...min(height - 1, cy + 9) {
            for x in max(0, cx - 9)...min(size - 1, cx + 9) where (x - cx) * (x - cx) + (y - cy) * (y - cy) <= 81 {
                let i = (y * size + x) * 4
                pixels[i] = colour.2; pixels[i + 1] = colour.1; pixels[i + 2] = colour.0; pixels[i + 3] = 255
            }
        }
    }
    for id in ["st1p1", "st1p2", "st1p3"] { model.penWaypoints(forPart: id).forEach { dot($0, (220, 38, 38)) } }
    model.penWaypoints(forLabel: "l").forEach { dot($0, (234, 88, 12)) }
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size, height: height, mipmapped: false)
    d.storageMode = .shared
    let t = try #require(renderer.device.makeTexture(descriptor: d))
    pixels.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, size, height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: size * 4) }
    try #require(StagePixels.png(t)).write(to: URL(fileURLWithPath: folder).appendingPathComponent("pen-stops-3d.png"))
}
