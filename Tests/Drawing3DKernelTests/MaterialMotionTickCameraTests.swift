import Foundation
import Testing
import simd
@testable import Drawing3DKernel

@Suite struct MaterialTests {
    private func linear(_ hex: String) -> SIMD3<Float> { MaterialColor.parseHexLinear(hex)! }

    @Test func sRGBDecode() {
        #expect(sRGBToLinear(0) == 0)
        #expect(near(sRGBToLinear(1), 1, 1e-6))
        #expect(near(sRGBToLinear(0.5), 0.2140411, 1e-5))
        #expect(near(sRGBToLinear(0.04), 0.04 / 12.92, 1e-7))
        // At the boundary it takes the power branch.
        #expect(near(sRGBToLinear(0.04045), 0.0031308, 1e-5))
    }

    @Test func hexParsing() {
        #expect(MaterialColor.parseHex("#FF0000") == SIMD3(1, 0, 0))
        #expect(MaterialColor.parseHex(" #ff0000 ") == SIMD3(1, 0, 0))
        #expect(MaterialColor.parseHex("#f00") == SIMD3(1, 0, 0))
        #expect(MaterialColor.parseHex("#f00a") == SIMD3(1, 0, 0))
        #expect(MaterialColor.parseHex("#ff0000aa") == SIMD3(1, 0, 0))
        #expect(MaterialColor.parseHex("ff0000") == nil)
        #expect(MaterialColor.parseHex("#ff00") != nil)
        #expect(MaterialColor.parseHex("#ff000") == nil)
        #expect(MaterialColor.parseHex("#gg0000") == nil)
        #expect(MaterialColor.parseHex("red") == nil)
    }

    @Test func presetTableMatchesTheContract() {
        let rows: [(String, String, Float, Float, Float, Float, Float, Bool)] = [
            ("steel", "#C2C8CF", 0.95, 0.24, 0, 0, 1, false),
            ("alu", "#D3D5D6", 0.55, 0.55, 0, 0, 1, false),
            ("aluminum", "#D3D5D6", 0.55, 0.55, 0, 0, 1, false),
            ("aluminium", "#D3D5D6", 0.55, 0.55, 0, 0, 1, false),
            ("titanium", "#8E99A8", 0.85, 0.34, 0, 0, 1, false),
            ("chrome", "#EEF2F6", 1, 0.08, 0, 0, 1, false),
            ("brass", "#D2A64C", 0.95, 0.30, 0, 0, 1, false),
            ("copper", "#CC7F55", 0.95, 0.30, 0, 0, 1, false),
            ("gold", "#F2C14E", 1, 0.22, 0, 0, 1, false),
            ("iron", "#5E636B", 0.45, 0.70, 0, 0, 1, false),
            ("black", "#33373D", 0.10, 0.40, 0.40, 0, 1, false),
            ("rubber", "#34383D", 0, 0.85, 0, 0.30, 1, false),
            ("glass", "#DCEBFA", 0, 0.06, 1, 0, 0.28, true),
            ("water", "#3F7390", 0, 0.05, 1, 0, 0.72, true),
            ("wood", "#C99A68", 0, 0.70, 0, 0, 1, false),
            ("ceramic", "#F5F0E6", 0, 0.25, 0.60, 0, 1, false),
            ("paper", "#FAF7F0", 0, 0.95, 0, 0, 1, false),
            ("paint", "#5AA8F5", 0.05, 0.40, 0.50, 0, 1, false),
            ("plastic", "#5AA8F5", 0, 0.50, 0.20, 0, 1, false),
            ("soft", "#5AA8F5", 0, 0.85, 0, 0.35, 1, false),
            ("matte", "#5AA8F5", 0, 0.85, 0, 0.35, 1, false),
            ("metal", "#C9D1DC", 0.65, 0.30, 0.30, 0, 1, false),
            ("glow", "#FF9A3C", 0, 0.40, 0, 0, 1, false),
            ("gloss", "#B9BEC4", 0, 0.42, 0.30, 0, 1, false),
        ]
        #expect(StudioPreset.table.count == rows.count)
        for (name, hex, metal, rough, coat, sheen, opacity, glass) in rows {
            let material = StudioMaterial.resolve(["mat": .string(name)])
            let rgb = linear(hex)
            #expect(material.color == SIMD4(rgb, 1), "\(name)")
            #expect(material.metalness == metal, "\(name)")
            #expect(material.roughness == rough, "\(name)")
            #expect(material.clearcoat == coat, "\(name)")
            #expect(material.sheen == sheen, "\(name)")
            #expect(material.opacity == opacity, "\(name)")
            #expect(material.isGlass == glass, "\(name)")
        }
    }

    @Test func clearcoatRoughnessIsTheStartingValueExceptGloss() {
        #expect(StudioMaterial.resolve(["mat": "paint"]).clearcoatRoughness == 0.12)
        #expect(StudioMaterial.resolve(["mat": "gloss"]).clearcoatRoughness == 0.25)
    }

    @Test func noMatAndUnknownNamesTakeTheGlossRow() {
        let gloss = StudioMaterial.resolve(["mat": "gloss"])
        #expect(StudioMaterial.resolve([:]) == gloss)
        #expect(StudioMaterial.resolve(["mat": "nope"]) == gloss)
    }

    @Test func aColorAloneIsGlossWithItsRGBReplaced() {
        let material = StudioMaterial.resolve(["color": "#FF0000"])
        #expect(material.color == SIMD4(1, 0, 0, 1))
        #expect(material.roughness == 0.42)
        #expect(material.clearcoat == 0.30)
    }

    @Test func initialValuesKeptForFieldsARowDoesNotSet() {
        let initial = StudioMaterial.initial
        #expect(near(initial.color.x, Double(sRGBToLinear(221.0 / 255)), 1e-5))
        #expect(initial.roughness == 0.5)
        #expect(initial.metalness == 0.05)
        #expect(initial.emissive == .zero)
        #expect(initial.opacity == 1)
        #expect(initial.clearcoatRoughness == 0.12)
        #expect(!initial.isDoubleSided && !initial.isFlatShaded && !initial.usesVertexColors && !initial.isGlass)
        #expect(initial.cutPlane == .zero)
    }

    @Test func tintReplacesThePresetColorWhenItParses() {
        #expect(StudioMaterial.resolve(["mat": "paint", "tint": "#00FF00"]).color == SIMD4(0, 1, 0, 1))
        #expect(StudioMaterial.resolve(["mat": "paint", "tint": "nope"]).color == SIMD4(linear("#5AA8F5"), 1))
    }

    @Test func glowEmissiveFollowsColorAtOnePointTwo() {
        let preset = StudioMaterial.resolve(["mat": "glow"])
        #expect(preset.emissive == linear("#FF9A3C") * 1.2)
        let tinted = StudioMaterial.resolve(["mat": "glow", "tint": "#FF0000"])
        #expect(tinted.emissive == SIMD3<Float>(1, 0, 0) * 1.2)
        // `color` replaces rgb, and on a glow the emissive follows.
        let colored = StudioMaterial.resolve(["mat": "glow", "color": "#00FF00"])
        #expect(colored.color == SIMD4(0, 1, 0, 1))
        #expect(colored.emissive == SIMD3<Float>(0, 1, 0) * 1.2)
        // Not on other kinds.
        #expect(StudioMaterial.resolve(["mat": "steel", "color": "#00FF00"]).emissive == .zero)
    }

    @Test func roughnessAndMetalnessClamp() {
        let high = StudioMaterial.resolve(["roughness": 2, "metalness": 2])
        #expect(high.roughness == 1)
        #expect(high.metalness == 1)
        let low = StudioMaterial.resolve(["roughness": -1, "metalness": -1])
        #expect(low.roughness == 0)
        #expect(low.metalness == 0)
        #expect(StudioMaterial.resolve(["roughness": "0.5"]).roughness == 0.42)
    }

    @Test func opacityAppliesOnlyBelowOne() {
        // `opacity: 1` does not make preset glass opaque.
        #expect(StudioMaterial.resolve(["mat": "glass", "opacity": 1]).opacity == 0.28)
        #expect(StudioMaterial.resolve(["mat": "glass", "opacity": 0.5]).opacity == 0.5)
        #expect(StudioMaterial.resolve(["opacity": -1]).opacity == 0)
        #expect(StudioMaterial.resolve(["opacity": 3]).opacity == 1)
    }

    @Test func glowFlagAndEmissiveTruthTable() {
        let base = SIMD3<Float>(1, 0, 0)
        // Neither: no emissive source.
        #expect(StudioMaterial.resolve(["color": "#FF0000"]).emissive == .zero)
        #expect(StudioMaterial.resolve(["color": "#FF0000", "emissiveIntensity": 3]).emissive == .zero)
        #expect(StudioMaterial.resolve(["color": "#FF0000", "glow": false]).emissive == .zero)
        // Flag alone: base colour × 0.9.
        #expect(StudioMaterial.resolve(["color": "#FF0000", "glow": true]).emissive == base * 0.9)
        #expect(StudioMaterial.resolve(["color": "#FF0000", "glow": true, "emissiveIntensity": 2]).emissive == base * 2)
        // Emissive alone: that colour × 1.
        let green = SIMD3<Float>(0, 1, 0)
        #expect(StudioMaterial.resolve(["emissive": "#00FF00"]).emissive == green)
        #expect(StudioMaterial.resolve(["emissive": "#00FF00", "emissiveIntensity": 2]).emissive == green * 2)
        // Both: emissive wins as the source, at the flag's default intensity.
        #expect(StudioMaterial.resolve(["emissive": "#00FF00", "glow": true]).emissive == green * 0.9)
        // An unparseable emissive is no emissive.
        #expect(StudioMaterial.resolve(["emissive": "nope"]).emissive == .zero)
        // A preset glow keeps its own emissive when nothing else asks for one.
        #expect(StudioMaterial.resolve(["mat": "glow"]).emissive == linear("#FF9A3C") * 1.2)
    }

    @Test func booleans() {
        let on = StudioMaterial.resolve(["double": true, "flat": true])
        #expect(on.isDoubleSided && on.isFlatShaded)
        let off = StudioMaterial.resolve(["double": false, "flat": "yes"])
        #expect(!off.isDoubleSided && !off.isFlatShaded)
        #expect(!StudioMaterial.resolve(["colors": ["#FF0000"]]).usesVertexColors)
    }

    @Test func bandsWhitenTheBaseAndCapAtSixteen() {
        let bands = StudioMaterial.resolve(["color": "#FF0000", "bands": ["#00FF00", "nope", "#0000FF"]])
        #expect(bands.bands == [SIMD4(0, 1, 0, 1), SIMD4(0, 0, 1, 1)])
        #expect(bands.color == SIMD4(1, 1, 1, 1))
        let many = RecipeValue.array((0..<20).map { _ in "#00FF00" })
        #expect(StudioMaterial.resolve(["bands": many]).bands.count == 16)
        // No usable bands leave the colour alone.
        #expect(StudioMaterial.resolve(["color": "#FF0000", "bands": ["nope"]]).color == SIMD4(1, 0, 0, 1))
    }

    @Test func cutPlane() {
        let cut = StudioMaterial.resolve(["cut": [0, 0, 1, 0.5], "cutFacing": true])
        #expect(cut.cutPlane == SIMD4(0, 0, 1, 0.5))
        #expect(cut.cutFacesViewer)
        // Normal length tested against .001, and normalized.
        let scaled = StudioMaterial.resolve(["cut": [0, 2, 0, 1]])
        #expect(scaled.cutPlane == SIMD4(0, 1, 0, 1))
        #expect(!scaled.cutFacesViewer)
        #expect(StudioMaterial.resolve(["cut": [0, 0, 0.0005, 1]]).cutPlane == .zero)
        #expect(StudioMaterial.resolve(["cut": [0, 0, 1]]).cutPlane == .zero)
        #expect(!StudioMaterial.resolve(["cutFacing": true]).cutFacesViewer)
    }

    @Test func aHostColorParserIsUsed() {
        let material = StudioMaterial.resolve(["color": "tomato"], parseColor: { $0 == "tomato" ? SIMD3(0.5, 0.25, 0) : MaterialColor.parseHexLinear($0) })
        #expect(material.color == SIMD4(0.5, 0.25, 0, 1))
    }

    @Test func pipelineMaterialReachesTheShader() throws {
        var (run, sink, figure) = try figureRun()
        _ = try run.part(figure: figure, kind: "box", params: ["mat": "paint:red", "cut": true], sink: &sink)
        let material = StudioMaterial.resolve(sink.partMarks[0].material)
        #expect(material.color == SIMD4(linear("#A8352D"), 1))
        #expect(material.cutPlane == SIMD4(0, 0, 1, 0))
        #expect(material.cutFacesViewer)
    }
}

@Suite struct MotionTests {
    private let origin = PartNodeState(position: .zero, rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1))

    private func at(_ position: SIMD3<Float>) -> PartNodeState {
        PartNodeState(position: position, rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1))
    }

    private func near(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ tolerance: Float = 1e-5) -> Bool {
        abs(a.x - b.x) <= tolerance && abs(a.y - b.y) <= tolerance && abs(a.z - b.z) <= tolerance
    }

    private func same(_ a: simd_quatf, _ b: simd_quatf, _ tolerance: Float = 1e-5) -> Bool {
        let direct = abs(a.imag.x - b.imag.x) <= tolerance && abs(a.imag.y - b.imag.y) <= tolerance && abs(a.imag.z - b.imag.z) <= tolerance && abs(a.real - b.real) <= tolerance
        let opposite = abs(a.imag.x + b.imag.x) <= tolerance && abs(a.imag.y + b.imag.y) <= tolerance && abs(a.imag.z + b.imag.z) <= tolerance && abs(a.real + b.real) <= tolerance
        return direct || opposite
    }

    // MARK: Grow

    @Test func growIsCubicEaseOutWithItsFloor() {
        #expect(PartNodeState.growScale(now: 1, growStart: 0, growDuration: 2) == 0.875)
        #expect(PartNodeState.growScale(now: 2, growStart: 0, growDuration: 2) == 1)
        #expect(PartNodeState.growScale(now: 99, growStart: 0, growDuration: 2) == 1)
        #expect(PartNodeState.growScale(now: 0, growStart: 0, growDuration: 2) == Float(0.0001))
        #expect(PartNodeState.growScale(now: -5, growStart: 0, growDuration: 2) == Float(0.0001))
    }

    @Test func scalesMultiply() {
        var node = origin
        node.fullScale = 2
        node.tickScale = 3
        node.growScale = 0.5
        node.pulseScale = 1.5
        #expect(node.scale == 4.5)
        #expect(node.settledScale == 6)
    }

    // MARK: Phase and parsing

    @Test func phaseIsTwoPiOfTheFractionOfAPeriod() {
        let motion = ActiveMotion(op: MotionOp(target: "p", kind: .bob, period: 4), start: 10, node: origin)
        #expect(Swift.abs(motion.phase(now: 11) - Float.pi / 2) < 1e-6)
    }

    @Test func nativeDefaultsAndFloors() {
        let motion = ActiveMotion(op: MotionOp(target: "p", kind: .bob), start: 0, node: origin)
        #expect(motion.axis == SIMD3(0, 1, 0))
        #expect(motion.period == 6)
        #expect(motion.amount == Float(0.1))
        // A period below .05 is raised, and a zero axis falls back to y.
        let quick = ActiveMotion(op: MotionOp(target: "p", kind: .bob, axis: .zero, period: 0.001), start: 0, node: origin)
        #expect(quick.axis == SIMD3(0, 1, 0))
        #expect(abs(quick.period - 0.05) < 1e-6)
        // The axis is normalized.
        #expect(ActiveMotion(op: MotionOp(target: "p", kind: .bob, axis: SIMD3(0, 0, 3)), start: 0, node: origin).axis == SIMD3(0, 0, 1))
    }

    // MARK: Bob, pulse, spin, orbit

    @Test func bobIsBasePlusAxisTimesAmountTimesSine() {
        let motion = ActiveMotion(op: MotionOp(target: "p", kind: .bob, axis: SIMD3(0, 1, 0), period: 4, amount: 0.5), start: 0, node: at(SIMD3(1, 2, 3)))
        var node = at(SIMD3(1, 2, 3))
        motion.apply(to: &node, now: 1)
        #expect(near(node.position, SIMD3(1, 2.5, 3)))
        motion.apply(to: &node, now: 2)
        #expect(near(node.position, SIMD3(1, 2, 3)))
        motion.apply(to: &node, now: 3)
        #expect(near(node.position, SIMD3(1, 1.5, 3)))
    }

    @Test func pulseIsOnePlusAmountTimesARaisedCosine() {
        let motion = ActiveMotion(op: MotionOp(target: "p", kind: .pulse, period: 1, amount: 0.08), start: 0, node: origin)
        var node = origin
        motion.apply(to: &node, now: 0)
        #expect(node.pulseScale == 1)
        motion.apply(to: &node, now: 0.5)
        #expect(Swift.abs(node.pulseScale - 1.08) < 1e-6)
        motion.apply(to: &node, now: 0.25)
        #expect(Swift.abs(node.pulseScale - 1.04) < 1e-6)
    }

    @Test func spinTurnsAboutItsAxisOnTopOfTheBaseRotation() {
        // A quarter period is a quarter turn about y, applied after the base rotation.
        let base = eulerQuaternion(degrees: SIMD3(90, 0, 0))
        let start = PartNodeState(position: SIMD3(1, 0, 0), rotation: base)
        let motion = ActiveMotion(op: MotionOp(target: "p", kind: .spin, axis: SIMD3(0, 1, 0), period: 4), start: 0, node: start)
        var node = start
        motion.apply(to: &node, now: 1)
        let quarter = simd_quatf(angle: Float.pi / 2, axis: SIMD3(0, 1, 0))
        #expect(same(node.rotation, quarter * base))
        // No pivot: the part stays where it stands.
        #expect(node.position == SIMD3(1, 0, 0))
    }

    @Test func spinAboutAPivotCarriesThePosition() {
        let start = at(SIMD3(2, 0, 0))
        let motion = ActiveMotion(op: MotionOp(target: "p", kind: .spin, axis: SIMD3(0, 1, 0), period: 4), start: 0, node: start, spinPivot: SIMD3(1, 0, 0))
        var node = start
        motion.apply(to: &node, now: 1)
        // (1,0,0) from the pivot, a quarter turn about +y goes to −z.
        #expect(near(node.position, SIMD3(1, 0, -1)))
    }

    @Test func orbitCirclesItsCenterAndLeavesRotation() {
        let start = at(SIMD3(2, 0, 0))
        let motion = ActiveMotion(op: MotionOp(target: "p", kind: .orbit, axis: SIMD3(0, 1, 0), period: 8, center: SIMD3(1, 0, 0)), start: 0, node: start)
        var node = start
        motion.apply(to: &node, now: 2)
        #expect(near(node.position, SIMD3(1, 0, -1)))
        #expect(same(node.rotation, start.rotation))
        motion.apply(to: &node, now: 4)
        #expect(near(node.position, SIMD3(0, 0, 0)))
    }

    // MARK: Path

    @Test func loopingPathWrapsItsFraction() {
        let points: [SIMD3<Double>] = [SIMD3(0, 0, 0), SIMD3(1, 0, 0)]
        let motion = ActiveMotion(op: MotionOp(target: "p", kind: .path, period: 2, points: points, closed: false), start: 0, node: origin)
        var node = origin
        motion.apply(to: &node, now: 1)
        #expect(near(node.position, SIMD3(0.5, 0, 0), 1e-4))
        // Past one period it starts over.
        motion.apply(to: &node, now: 2.5)
        #expect(near(node.position, SIMD3(0.25, 0, 0), 1e-4))
    }

    @Test func oncePathClampsAndEases() {
        let points: [SIMD3<Double>] = [SIMD3(0, 0, 0), SIMD3(1, 0, 0)]
        let motion = ActiveMotion(op: MotionOp(target: "p", kind: .path, period: 4, points: points, once: true), start: 0, node: origin)
        var node = origin
        // u = .25: u²(3 − 2u) = .15625.
        motion.apply(to: &node, now: 1)
        #expect(near(node.position, SIMD3(0.15625, 0, 0), 1e-4))
        motion.apply(to: &node, now: 99)
        #expect(near(node.position, SIMD3(1, 0, 0), 1e-4))
        motion.apply(to: &node, now: -1)
        #expect(near(node.position, SIMD3(0, 0, 0), 1e-4))
    }

    @Test func oncePathFromTheOriginIsRelativeToThePart() {
        let points: [SIMD3<Double>] = [SIMD3(0, 0, 0), SIMD3(1, 0, 0)]
        let start = at(SIMD3(5, 5, 5))
        let motion = ActiveMotion(op: MotionOp(target: "p", kind: .path, period: 4, points: points, once: true), start: 0, node: start)
        var node = start
        motion.apply(to: &node, now: 4)
        #expect(near(node.position, SIMD3(6, 5, 5), 1e-4))
        // A path not starting at the origin stays absolute.
        let absolute: [SIMD3<Double>] = [SIMD3(1, 0, 0), SIMD3(2, 0, 0)]
        let other = ActiveMotion(op: MotionOp(target: "p", kind: .path, period: 4, points: absolute, once: true), start: 0, node: start)
        other.apply(to: &node, now: 4)
        #expect(near(node.position, SIMD3(2, 0, 0), 1e-4))
    }

    @Test func aClosedPathLoopsThroughItsFirstPoint() {
        let points: [SIMD3<Double>] = [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)]
        let motion = ActiveMotion(op: MotionOp(target: "p", kind: .path, period: 1, points: points, closed: true), start: 0, node: origin)
        var node = origin
        motion.apply(to: &node, now: 0.999)
        #expect(near(node.position, SIMD3(0, 0, 0), 0.02))
    }

    // MARK: Tween

    @Test func tweenEasesWithSmoothstepAndHoldsAtTheEnd() {
        let start = at(SIMD3(0, 0, 0))
        let motion = ActiveMotion(op: MotionOp(target: "p", kind: .tween, period: 2, to: SIMD3(4, 0, 0)), start: 1, node: start)
        var node = start
        motion.apply(to: &node, now: 2)
        #expect(near(node.position, SIMD3(2, 0, 0)))
        motion.apply(to: &node, now: 1.5)
        #expect(near(node.position, SIMD3(0.625, 0, 0)))
        motion.apply(to: &node, now: 99)
        #expect(near(node.position, SIMD3(4, 0, 0)))
    }

    @Test func tweenDoesNothingBeforeItsStart() {
        let start = at(SIMD3(7, 0, 0))
        let motion = ActiveMotion(op: MotionOp(target: "p", kind: .tween, period: 2, to: SIMD3(4, 0, 0)), start: 5, node: start)
        var node = start
        motion.apply(to: &node, now: 4.9)
        #expect(node.position == SIMD3(7, 0, 0))
    }

    @Test func tweenRotationSlerps() {
        let motion = ActiveMotion(op: MotionOp(target: "p", kind: .tween, period: 2, rot: SIMD3(0, 90, 0)), start: 0, node: origin)
        var node = origin
        motion.apply(to: &node, now: 1)
        #expect(same(node.rotation, simd_quatf(angle: Float.pi / 4, axis: SIMD3(0, 1, 0))))
        #expect(node.position == .zero)
    }

    @Test func aLaterMotionOverwritesFromItsOwnBase() {
        let start = at(SIMD3(1, 0, 0))
        let bob = ActiveMotion(op: MotionOp(target: "p", kind: .bob, axis: SIMD3(0, 1, 0), period: 4, amount: 1), start: 0, node: start)
        let tween = ActiveMotion(op: MotionOp(target: "p", kind: .tween, period: 1, to: SIMD3(5, 0, 0)), start: 0, node: start)
        var node = start
        bob.apply(to: &node, now: 1)
        tween.apply(to: &node, now: 1)
        #expect(near(node.position, SIMD3(5, 0, 0)))
    }

    // MARK: Set

    @Test func setSwitchesAtItsStart() {
        let show = ActiveMotion(op: MotionOp(target: "p", kind: .set, show: false), start: 2, node: origin)
        var node = origin
        show.apply(to: &node, now: 1)
        #expect(!node.isHiddenByTick)
        show.apply(to: &node, now: 2)
        #expect(node.isHiddenByTick)

        let others = ActiveMotion(op: MotionOp(target: "p", kind: .set, scale: 3, glow: 0.5, color: "#FF0000"), start: 0, node: origin)
        others.apply(to: &node, now: 0)
        #expect(node.tickScale == 3)
        #expect(node.tickGlow == 0.5)
        #expect(node.tickColor == SIMD3(1, 0, 0))
    }

    @Test func tickedPartsIgnoreSet() {
        let motion = ActiveMotion(op: MotionOp(target: "p", kind: .set, scale: 3), start: 0, node: origin)
        var node = origin
        motion.apply(to: &node, now: 1, isTicked: true)
        #expect(node.tickScale == 1)
    }

    @Test func aPoseWriteGlideUsesThePointThreeFivePeriod() throws {
        var (run, sink, figure) = try figureRun()
        var part = try run.part(figure: figure, kind: "box", params: [:], sink: &sink)
        try run.setPosition(&part, [1, 0, 0], sink: &sink)
        let motion = ActiveMotion(op: sink.motionOps[0], start: 0, node: origin)
        var node = origin
        motion.apply(to: &node, now: 0.175)
        #expect(near(node.position, SIMD3(0.5, 0, 0), 1e-4))
    }
}

@Suite struct TickFrameTests {
    private struct Failure: Error, CustomStringConvertible { var description: String }

    // MARK: Record

    @Test func recordHasFourteenNumbersInOrder() {
        let pose = PartPose(pos: SIMD3(1, 2, 3), rot: SIMD3(4, 5, 6), scale: 2, show: true, glow: 0.5, color: "#FF8000")
        let flat = TickRecord(partNumber: 7, pose: pose).flat
        #expect(flat.count == 14)
        #expect(Array(flat[0..<11]) == [7, 63, 1, 2, 3, 4, 5, 6, 2, 1, 0.5])
        #expect(flat[11] == 1)
        #expect(near(flat[12], 128.0 / 255, 1e-6))
        #expect(flat[13] == 0)
    }

    @Test func unsetFieldsTakeTheirDefaultsWithAClearMask() {
        let flat = TickRecord(partNumber: 3, pose: PartPose()).flat
        #expect(flat == [3, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 0, 0, 0])
    }

    @Test func maskBitsAreOnePerField() {
        #expect(TickRecord(partNumber: 1, pose: PartPose(pos: .zero)).mask.rawValue == 1)
        #expect(TickRecord(partNumber: 1, pose: PartPose(rot: .zero)).mask.rawValue == 2)
        #expect(TickRecord(partNumber: 1, pose: PartPose(scale: 1)).mask.rawValue == 4)
        #expect(TickRecord(partNumber: 1, pose: PartPose(show: true)).mask.rawValue == 8)
        #expect(TickRecord(partNumber: 1, pose: PartPose(glow: 0)).mask.rawValue == 16)
        #expect(TickRecord(partNumber: 1, pose: PartPose(color: "#000000")).mask.rawValue == 32)
    }

    @Test func shownIsZeroOnlyWhenShowIsFalse() {
        #expect(TickRecord(partNumber: 1, pose: PartPose(show: false)).shown == 0)
        #expect(TickRecord(partNumber: 1, pose: PartPose(show: true)).shown == 1)
        #expect(TickRecord(partNumber: 1, pose: PartPose()).shown == 1)
    }

    @Test func colorBitOnlyForSixHexDigits() {
        #expect(TickRecord(partNumber: 1, pose: PartPose(color: "ff0000")).mask.contains(.color))
        #expect(TickRecord(partNumber: 1, pose: PartPose(color: " #FF0000 ")).mask.contains(.color))
        #expect(!TickRecord(partNumber: 1, pose: PartPose(color: "red")).mask.contains(.color))
        #expect(!TickRecord(partNumber: 1, pose: PartPose(color: "#f00")).mask.contains(.color))
        #expect(!TickRecord(partNumber: 1, pose: PartPose(color: "#ff00000")).mask.contains(.color))
        #expect(TickRecord(partNumber: 1, pose: PartPose(color: "red")).color == .zero)
    }

    @Test func recordsDecodeBack() {
        let first = TickRecord(partNumber: 1, pose: PartPose(pos: SIMD3(1, 2, 3)))
        let second = TickRecord(partNumber: 2, pose: PartPose(show: false))
        let decoded = TickRecord.decode(first.flat + second.flat + [9, 9])
        #expect(decoded == [first, second])
    }

    @Test func recordIntoNodeFollowsTheMask() {
        var node = PartNodeState(position: .zero, rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1))
        // A clear mask writes nothing.
        node.apply(TickRecord(partNumber: 1, pose: PartPose()))
        #expect(node.tickPosition == nil && node.tickRotation == nil && node.tickColor == nil)
        #expect(node.tickScale == 1 && !node.isHiddenByTick)

        node.apply(TickRecord(partNumber: 1, pose: PartPose(pos: SIMD3(1, 2, 3), rot: SIMD3(0, 90, 0), scale: 0, show: false, glow: 5, color: "#FF0000")))
        #expect(node.tickPosition == SIMD3(1, 2, 3))
        #expect(node.tickScale == Float(0.0001))
        #expect(node.isHiddenByTick)
        #expect(node.tickGlow == 1)
        #expect(node.tickColor == SIMD3(1, 0, 0))

        node.applyTickPoseOverride()
        #expect(node.position == SIMD3(1, 2, 3))
        #expect(node.rotation == node.tickRotation)
    }

    // MARK: Strikes

    @Test func theSixthOverBudgetRunStops() {
        var strikes = TickStrikes()
        for run in 1...5 {
            let stopped = strikes.record(id: "t", elapsedMilliseconds: 9)
            #expect(!stopped, "run \(run)")
            #expect(strikes.count(for: "t") == run)
        }
        let stopped = strikes.record(id: "t", elapsedMilliseconds: 9)
        #expect(stopped)
    }

    @Test func exactlyEightMillisecondsIsWithinBudget() {
        var strikes = TickStrikes()
        for _ in 0..<20 {
            let stopped = strikes.record(id: "t", elapsedMilliseconds: 8)
            #expect(!stopped)
        }
        #expect(strikes.count(for: "t") == 0)
    }

    @Test func strikesAreCumulativeAndNeverDecay() {
        var strikes = TickStrikes()
        for _ in 0..<5 {
            _ = strikes.record(id: "t", elapsedMilliseconds: 50)
            _ = strikes.record(id: "t", elapsedMilliseconds: 1)
        }
        #expect(strikes.count(for: "t") == 5)
        let stopped = strikes.record(id: "t", elapsedMilliseconds: 50)
        #expect(stopped)
    }

    @Test func clearNowResetsThem() {
        var strikes = TickStrikes()
        for _ in 0..<5 { _ = strikes.record(id: "t", elapsedMilliseconds: 50) }
        strikes.reset()
        #expect(strikes.count(for: "t") == 0)
        let stopped = strikes.record(id: "t", elapsedMilliseconds: 50)
        #expect(!stopped)
    }

    // MARK: Frames

    /// A run with one tick and one part, its body writing through the run's in-tick pose.
    private func tickingRun() throws -> (run: FigureRun, sink: FigureMarkLog, part: PartHandle, tick: String) {
        var (run, sink, figure) = try figureRun()
        let part = try run.part(figure: figure, kind: "box", params: [:], sink: &sink)
        let tick = try #require(try run.tick(figure: figure, sink: &sink))
        return (run, sink, part, tick)
    }

    @Test func noTicksAtAllMeansNoFrame() throws {
        var (run, _, figure) = try figureRun()
        var strikes = TickStrikes()
        let frame = run.tickFrame(stage: figure, entries: [], dt: nil, strikes: &strikes, nowMilliseconds: { 0 }, log: { _ in }) { _, _, _, _ in
            Issue.record("nothing to call")
        }
        #expect(frame == nil)
    }

    @Test func aFrameRunsItsTicksThenEmitsThePoses() throws {
        var (run, sink, part, tick) = try tickingRun()
        var strikes = TickStrikes()
        var seen: (String, Double, Double)?
        var flagDuring = false
        let frame = run.tickFrame(stage: "st1", entries: [TickEntry(id: tick, seconds: 1.5)], dt: 0.02, strikes: &strikes,
                                  nowMilliseconds: { 0 }, log: { _ in Issue.record("no log") }) { id, t, dt, run in
            seen = (id, t, dt)
            flagDuring = run.isInTick
            try run.setPosition(&part, [.number(t), 0, 0], sink: &sink)
        }
        #expect(seen?.0 == tick && seen?.1 == 1.5 && seen?.2 == 0.02)
        #expect(flagDuring)
        #expect(!run.isInTick)
        #expect(frame == [1, 1, 1.5, 0, 0, 0, 0, 0, 1, 1, 0, 0, 0, 0])
        #expect(sink.motionOps.isEmpty)
    }

    @Test func dtAndSecondsFallBack() throws {
        var (run, _, _, tick) = try tickingRun()
        var strikes = TickStrikes()
        var seen: [(Double, Double)] = []
        func frame(seconds: Double, dt: Double?) {
            _ = run.tickFrame(stage: "st1", entries: [TickEntry(id: tick, seconds: seconds)], dt: dt, strikes: &strikes,
                              nowMilliseconds: { 0 }, log: { _ in }) { _, t, step, _ in seen.append((t, step)) }
        }
        frame(seconds: .nan, dt: nil)
        frame(seconds: 2, dt: 0)
        frame(seconds: 2, dt: .nan)
        #expect(seen[0] == (0, 1.0 / 60.0))
        #expect(seen[1].1 == 1.0 / 60.0)
        #expect(seen[2].1 == 1.0 / 60.0)
    }

    @Test func aThrowStopsTheTickForGoodAndLogs() throws {
        var (run, _, _, tick) = try tickingRun()
        var strikes = TickStrikes()
        var logs: [String] = []
        var calls = 0
        for _ in 0..<3 {
            _ = run.tickFrame(stage: "st1", entries: [TickEntry(id: tick, seconds: 0)], dt: nil, strikes: &strikes,
                              nowMilliseconds: { 100 }, log: { logs.append($0) }) { _, _, _, _ in
                calls += 1
                throw Failure(description: "bad")
            }
            #expect(!run.isInTick)
        }
        #expect(calls == 1)
        #expect(logs == ["tick st1t1 stopped: bad"])
        #expect(run.liveTicks?.contains(tick) == false)
    }

    @Test func aThrownTickDoesNotAlsoStrike() throws {
        var (run, _, _, tick) = try tickingRun()
        var strikes = TickStrikes()
        var clock: Int64 = 0
        _ = run.tickFrame(stage: "st1", entries: [TickEntry(id: tick, seconds: 0)], dt: nil, strikes: &strikes,
                          nowMilliseconds: {
                              defer { clock += 100 }
                              return clock
                          }, log: { _ in }) { _, _, _, _ in throw Failure(description: "bad") }
        #expect(strikes.count(for: tick) == 0)
    }

    @Test func aSlowTickStopsOnItsSixthFrame() throws {
        var (run, _, _, tick) = try tickingRun()
        var strikes = TickStrikes()
        var logs: [String] = []
        var calls = 0
        var clock: Int64 = 0
        for _ in 0..<10 {
            _ = run.tickFrame(stage: "st1", entries: [TickEntry(id: tick, seconds: 0)], dt: nil, strikes: &strikes,
                              nowMilliseconds: { clock }, log: { logs.append($0) }) { _, _, _, _ in
                calls += 1
                clock += 9
            }
        }
        #expect(calls == 6)
        #expect(logs == ["tick st1t1 stopped: too slow"])
    }

    @Test func allPosedPartsAreReEmittedEveryFrameEvenAfterTheirTickStopped() throws {
        var (run, sink, part, tick) = try tickingRun()
        var strikes = TickStrikes()
        _ = run.tickFrame(stage: "st1", entries: [TickEntry(id: tick, seconds: 0)], dt: nil, strikes: &strikes, nowMilliseconds: { 0 }, log: { _ in }) { _, _, _, run in
            try run.setGlow(&part, 0.5, sink: &sink)
            throw Failure(description: "done")
        }
        let frame = run.tickFrame(stage: "st1", entries: [TickEntry(id: tick, seconds: 1)], dt: nil, strikes: &strikes, nowMilliseconds: { 0 }, log: { _ in }) { _, _, _, _ in
            Issue.record("stopped for good")
        }
        #expect(frame == [1, 16, 0, 0, 0, 0, 0, 0, 1, 1, 0.5, 0, 0, 0])
    }

    @Test func framesCarryOnlyThisStagesNumberedParts() throws {
        var run = FigureRun(canvasWidth: 1280, canvasHeight: 800)
        var sink = FigureMarkLog()
        _ = try run.figure(x: 0, y: 0, width: 100, height: 100, sink: &sink)
        _ = try run.figure(x: 200, y: 0, width: 100, height: 100, sink: &sink)
        _ = try run.tick(figure: "st1", sink: &sink)
        run.poses.edit("st1p2") { $0.glow = 1 }
        run.poses.edit("st2p1") { $0.glow = 1 }
        run.poses.edit("st11p1") { $0.glow = 1 }
        run.poses.edit("st1p0") { $0.glow = 1 }
        run.poses.edit("st1px") { $0.glow = 1 }
        run.poses.touch("st1p5")
        var strikes = TickStrikes()
        let frame = try #require(run.tickFrame(stage: "st1", entries: [], dt: nil, strikes: &strikes, nowMilliseconds: { 0 }, log: { _ in }) { _, _, _, _ in })
        let records = TickRecord.decode(frame)
        // In first-touched order, and a read-only entry is a mask-0 record.
        #expect(records.map(\.partNumber) == [2, 5])
        #expect(records[1].mask.rawValue == 0)
    }

    @Test func aTickWithoutALiveFunctionIsSkipped() throws {
        var (run, _, _, _) = try tickingRun()
        var strikes = TickStrikes()
        var calls = 0
        _ = run.tickFrame(stage: "st1", entries: [TickEntry(id: "st1t99", seconds: 0)], dt: nil, strikes: &strikes, nowMilliseconds: { 0 }, log: { _ in }) { _, _, _, _ in
            calls += 1
        }
        #expect(calls == 0)
    }
}

@Suite struct StudioCameraTests {
    @Test func elevationFromTilt() {
        #expect(near(StudioCamera.elevation(tiltDegrees: 15), Double.pi / 2 - 15 * Double.pi / 180))
        #expect(near(StudioCamera.elevation(tiltDegrees: 0), Double.pi / 2))
        #expect(near(StudioCamera.elevation(tiltDegrees: 90), 0))
    }

    @Test func turntableRateIsTwoAndAHalfRPMPerSpinUnit() {
        #expect(near(StudioCamera.turntableRate(spin: 1), 2 * Double.pi / 60 * 2.5, 1e-12))
    }

    @Test func secondsPerTurnMatchTheContract() {
        // spin .3 is 80 s a turn.
        #expect(near(StudioCamera.secondsPerTurn(spin: 0.3), 80, 1e-9))
        // Default .7 is about 34.3 s, minimum .5 is 48 s, maximum 2 is 12 s.
        #expect(near(StudioCamera.secondsPerTurn(spin: 0.7), 60 / 1.75, 1e-9))
        #expect(near(StudioCamera.secondsPerTurn(spin: 0.5), 48, 1e-9))
        #expect(near(StudioCamera.secondsPerTurn(spin: 2), 12, 1e-9))
    }

    @Test func spinScaleMultiplies() {
        #expect(near(StudioCamera.turntableRate(spin: 1, spinScale: 0.5), StudioCamera.turntableRate(spin: 0.5), 1e-12))
    }

    @Test func aSecondOfThetaStepsAddsUpToTheRate() {
        // 60 frames of one step each make one second at the rate.
        let perFrame = StudioCamera.thetaStep(spin: 0.7, steps: 1)
        #expect(near(perFrame * 60, StudioCamera.turntableRate(spin: 0.7), 1e-12))
    }

    @Test func frameStepsClampAtFour() {
        #expect(StudioCamera.frameSteps(elapsed: 1.0 / 60) == 1)
        #expect(StudioCamera.frameSteps(elapsed: 1) == 4)
        #expect(StudioCamera.frameSteps(elapsed: -1) == 0)
    }

    @Test func zoomApplication() {
        #expect(StudioCamera.appliedZoom(0) == nil)
        #expect(StudioCamera.appliedZoom(-1) == nil)
        #expect(StudioCamera.appliedZoom(0.1) == 0.5)
        #expect(StudioCamera.appliedZoom(9) == 3)
        #expect(StudioCamera.appliedZoom(1.5) == 1.5)
    }

    @Test func eyeOnTheOrbit() {
        let target = SIMD3<Double>(1, 2, 3)
        // φ = π/2 is level: at θ = 0 the eye is along +z, and at θ = π/2 along +x.
        #expect(near(StudioCamera.eyePosition(target: target, radius: 2, theta: 0, phi: Double.pi / 2), SIMD3(1, 2, 5), 1e-12))
        #expect(near(StudioCamera.eyePosition(target: target, radius: 2, theta: Double.pi / 2, phi: Double.pi / 2), SIMD3(3, 2, 3), 1e-12))
        // φ = 0 is straight above.
        #expect(near(StudioCamera.eyePosition(target: target, radius: 2, theta: 0, phi: 0), SIMD3(1, 4, 3), 1e-12))
    }

    @Test func recordedEnvironmentDefaults() {
        #expect(StudioCamera.defaultTurnFramesPerSecond == 30)
        #expect(StudioCamera.defaultRestYawDegrees == -20)
        #expect(StudioCamera.defaultCutSwayDegrees == 28)
    }
}
