import CoreGraphics
import Foundation
import Testing

@testable import CursorMotionKit

func close(_ a: Double, _ b: Double, tolerance: Double = 1e-9) -> Bool { abs(a - b) <= tolerance }

func close(_ a: CGFloat, _ b: CGFloat, tolerance: CGFloat = 1e-9) -> Bool { abs(a - b) <= tolerance }

func close(_ a: CGPoint, _ b: CGPoint, tolerance: CGFloat = 1e-9) -> Bool {
    abs(a.x - b.x) <= tolerance && abs(a.y - b.y) <= tolerance
}

func close(_ a: CGVector, _ b: CGVector, tolerance: CGFloat = 1e-9) -> Bool {
    abs(a.dx - b.dx) <= tolerance && abs(a.dy - b.dy) <= tolerance
}

final class ScriptedRandom: CursorRandomSource {
    var uniformValue: Double
    var index: Int
    private(set) var uniformRanges: [ClosedRange<Double>] = []
    private(set) var indexCounts: [Int] = []

    init(uniformValue: Double = 0.03, index: Int = 0) {
        self.uniformValue = uniformValue
        self.index = index
    }

    func nextUniform(in range: ClosedRange<Double>) -> Double {
        uniformRanges.append(range)
        return uniformValue
    }

    func nextIndex(below count: Int) -> Int {
        indexCounts.append(count)
        return index
    }
}

final class FakeHandoff: CursorPenHandoffClient {
    enum Call: Equatable {
        case clearIfDeparted(CGRect)
        case reclaim(CGRect)
        case arrivedHome(CGRect, CGPoint)
    }

    var calls: [Call] = []
    var reclaimedPoint: CGPoint?

    func clearIfDeparted(frame: CGRect) { calls.append(.clearIfDeparted(frame)) }

    func reclaim(frame: CGRect) -> CGPoint? {
        calls.append(.reclaim(frame))
        return reclaimedPoint
    }

    func arrivedHome(frame: CGRect, globalPosition: CGPoint) {
        calls.append(.arrivedHome(frame, globalPosition))
    }
}

final class FakeFollower: CursorPenStrokeFollower {
    var begun: [(stroke: PenStrokeMessage, points: [CGPoint])] = []
    var steps: [(position: CGPoint, isDone: Bool)] = []
    var stepCalls: [(now: Double, position: CGPoint)] = []

    func begin(stroke: PenStrokeMessage, localPoints: [CGPoint]) { begun.append((stroke, localPoints)) }

    func step(now: Double, from position: CGPoint) -> (position: CGPoint, isDone: Bool) {
        stepCalls.append((now, position))
        return steps.removeFirst()
    }
}

/// One overlay machine on one 1440 × 900 display, with a virtual clock and recorded outputs.
final class Harness {
    static let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)

    let scheduler: ManualCursorScheduler
    let random: ScriptedRandom
    let handoff = FakeHandoff()
    let follower = FakeFollower()
    let display: CursorDisplay
    var mouseGlobal: CGPoint
    var reduceMotion = false
    private(set) var outputs: [CursorOverlayOutput] = []
    private(set) var machine: CursorOverlayMachine!

    var companion: CompanionCursorState {
        get { machine.companion }
        set { machine.update(companion: newValue) }
    }

    var state: CursorOverlayState { machine.state }
    var performance: CursorPerformanceController { machine.performance }
    var now: Double { scheduler.now }

    /// `mouseLocal` is in the display's top-left space.
    init(
        mouseLocal: CGPoint = CGPoint(x: 100, y: 200), display: CursorDisplay = CursorDisplay(frame: Harness.frame),
        companion: CompanionCursorState = CompanionCursorState(), isFirstAppearance: Bool = false,
        reduceMotion: Bool = false, random: ScriptedRandom = ScriptedRandom(),
        attachStages: Bool = true, appear: Bool = true
    ) {
        scheduler = ManualCursorScheduler()
        self.display = display
        self.random = random
        self.reduceMotion = reduceMotion
        mouseGlobal = display.global(fromLocal: mouseLocal)
        let environment = CursorOverlayMachine.Environment(
            scheduler: scheduler, mouseLocation: { [unowned self] in self.mouseGlobal }, random: random,
            reduceMotion: { [unowned self] in self.reduceMotion }, penHandoff: handoff, penFollower: follower)
        machine = CursorOverlayMachine(
            display: display, isFirstAppearance: isFirstAppearance, companion: companion, environment: environment)
        machine.output = { [unowned self] in self.outputs.append($0) }
        if attachStages {
            for role in OverlayCursorStageRole.allCases { machine.performance.stageDidAttach(role) }
        }
        if appear { machine.appear() }
        outputs.removeAll()
    }

    func setMouse(local: CGPoint) { mouseGlobal = display.global(fromLocal: local) }

    /// Moves the pointer and delivers a moved tick.
    func movePointer(local: CGPoint) {
        setMouse(local: local)
        machine.pointerTick(global: mouseGlobal, isMoved: true)
    }

    func clearOutputs() { outputs.removeAll() }

    var layerCommands: [CursorLayerCommand] {
        outputs.compactMap { if case .layer(let command) = $0 { command } else { nil } }
    }

    /// Flies to a detected element in this display and returns the park position it heads for.
    @discardableResult
    func detect(global: CGPoint, bubbleText: String? = nil) -> CGPoint {
        var next = machine.companion
        next.detectedElementDisplayFrame = display.frame
        next.detectedElementBubbleText = bubbleText
        next.detectedElementScreenLocation = global
        machine.update(companion: next)
        return CursorPlacement.parkPosition(display.local(fromGlobal: global), in: display.size)
    }

    /// Runs the performance flight in progress through to its completion timer.
    func finishFlight() {
        guard let path = performance.activeFlightPath else {
            Issue.record("no active flight")
            return
        }
        scheduler.advance(by: path.completionDelay)
    }
}
