import AppKit
import CursorMotionKit
import QuartzCore
import Testing

@testable import CursorLayers

private let layerTestLock = NSLock()

/// Tests that touch Core Animation run one at a time inside an open transaction. Only for synchronous tests.
final class LayerTestScope {
    init() {
        layerTestLock.lock()
        CATransaction.begin()
    }

    func end() {
        CATransaction.commit()
        layerTestLock.unlock()
    }
}

func close(_ a: Double, _ b: Double, tolerance: Double = 1e-9) -> Bool { abs(a - b) <= tolerance }

func close(_ a: CGFloat, _ b: CGFloat, tolerance: CGFloat = 1e-9) -> Bool { abs(a - b) <= tolerance }

func close(_ a: CGPoint, _ b: CGPoint, tolerance: CGFloat = 1e-9) -> Bool {
    abs(a.x - b.x) <= tolerance && abs(a.y - b.y) <= tolerance
}

func numbers(_ values: [Any]?) -> [Double] { (values ?? []).compactMap { ($0 as? NSNumber)?.doubleValue } }

func doubles(_ values: [NSNumber]?) -> [Double] { (values ?? []).map(\.doubleValue) }

func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

func keyframes(_ layer: CALayer, _ key: String) -> CAKeyframeAnimation? {
    layer.animation(forKey: key) as? CAKeyframeAnimation
}

func basic(_ layer: CALayer, _ key: String) -> CABasicAnimation? {
    layer.animation(forKey: key) as? CABasicAnimation
}

/// Counts of a path's elements, to prove shapes interpolate with each other.
func elementCounts(_ path: CGPath) -> (moves: Int, curves: Int, lines: Int, closes: Int) {
    var result = (moves: 0, curves: 0, lines: 0, closes: 0)
    path.applyWithBlock { element in
        switch element.pointee.type {
        case .moveToPoint: result.moves += 1
        case .addCurveToPoint: result.curves += 1
        case .addLineToPoint: result.lines += 1
        case .closeSubpath: result.closes += 1
        case .addQuadCurveToPoint: break
        @unknown default: break
        }
    }
    return result
}

/// One overlay controller on a 1440 × 900 display, with a virtual clock and plain views for hosting.
@MainActor
final class ControllerHarness {
    static let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)

    let scheduler = ManualCursorScheduler()
    let machine: CursorOverlayMachine
    let controller: CursorOverlayController
    var outputs: [CursorOverlayOutput] = []

    init(isFirstAppearance: Bool = false, companion: CompanionCursorState = CompanionCursorState()) {
        let scheduler = self.scheduler
        let mouseBox = { CGPoint(x: 400, y: 500) }
        machine = CursorOverlayMachine(
            display: CursorDisplay(frame: Self.frame), isFirstAppearance: isFirstAppearance, companion: companion,
            environment: CursorOverlayMachine.Environment(scheduler: scheduler, mouseLocation: mouseBox),
            stepLifetimeSeconds: 0.5)
        controller = CursorOverlayController(
            machine: machine, scheduler: scheduler, audioLevel: CursorAudioLevelModel(), reduceMotion: { false },
            hosting: { _ in
                let view = NSView(frame: .zero)
                view.wantsLayer = true
                return view
            })
        controller.onOutput = { [weak self] in self?.outputs.append($0) }
    }

    var bodyMover: OverlayCursorMoverView { controller.stages.body.moverView }
    var flight: FlightTriangleLayers { bodyMover.flightTriangleView!.triangle }
}
