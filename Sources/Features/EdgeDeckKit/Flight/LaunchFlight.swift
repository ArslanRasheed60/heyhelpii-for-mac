import AppKit
import QuartzCore

public struct UnitBezier: Equatable, Sendable {
    public var x1, y1, x2, y2: Double

    public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    private func curve(_ a: Double, _ b: Double, _ t: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
    }

    private func slopeX(_ t: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * x1 + 6 * u * t * (x2 - x1) + 3 * t * t * (1 - x2)
    }

    public func value(at x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        let tolerance = 1e-7
        var t = x
        for _ in 0..<8 {
            let error = curve(x1, x2, t) - x
            if abs(error) < tolerance { return curve(y1, y2, t) }
            let slope = slopeX(t)
            if abs(slope) < 1e-9 { break }
            t -= error / slope
        }
        var low = 0.0, high = 1.0
        t = x
        while high - low > tolerance {
            let value = curve(x1, x2, t)
            if abs(value - x) < tolerance { break }
            if value < x { low = t } else { high = t }
            t = (low + high) / 2
        }
        return curve(y1, y2, t)
    }
}

public struct LaunchFlight: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var start: CGPoint
    public var end: CGPoint
    public var screenFrame: CGRect

    public init(id: UUID = UUID(), start: CGPoint, end: CGPoint, screenFrame: CGRect) {
        self.id = id
        self.start = start
        self.end = end
        self.screenFrame = screenFrame
    }

    public static func defaultStart(mouse: CGPoint) -> CGPoint { CGPoint(x: mouse.x + 35, y: mouse.y - 25) }
    public static func defaultEnd(visibleFrame: CGRect) -> CGPoint { CGPoint(x: visibleFrame.maxX - 38, y: visibleFrame.maxY - 38) }

    public struct Screen: Equatable, Sendable {
        public var frame, visibleFrame: CGRect
        public init(frame: CGRect, visibleFrame: CGRect) {
            self.frame = frame
            self.visibleFrame = visibleFrame
        }
    }

    /// Screen: first containing the start, then main.
    public static func endpoints(mouse: CGPoint, cursor: CGPoint?, dockIsRunning: Bool, screens: [Screen], main: Screen?) -> (start: CGPoint, end: CGPoint, screen: Screen)? {
        let start = cursor ?? defaultStart(mouse: mouse)
        guard let screen = screens.first(where: { $0.frame.contains(start) }) ?? screens.first(where: { $0.frame.contains(mouse) }) ?? main else { return nil }
        let end = dockIsRunning ? CGPoint(x: screen.frame.midX, y: screen.visibleFrame.maxY) : defaultEnd(visibleFrame: screen.visibleFrame)
        return (start, end, screen)
    }
}

/// Keyframes of the launch flight.
public enum LaunchFlightTimeline {
    public static let duration = 0.87
    public static let sampleRate = 240.0
    public static let shapeSize: CGFloat = 26
    public static let teardownDelay: TimeInterval = 1.1
    public static let chimeVolume: Float = 0.55
    public static let panelLevel = 101

    public static var sampleCount: Int { max(2, Int((duration * sampleRate).rounded(.up))) }

    private static func window(_ t: Double, _ start: Double, _ length: Double) -> Double {
        min(1, max(0, (t - start) / length))
    }

    public static func easeA(_ t: Double) -> Double { UnitBezier(0, 0, 0.58, 1).value(at: window(t, 0, 0.12)) }
    public static func easeB(_ t: Double) -> Double { UnitBezier(0.42, 0, 1, 1).value(at: window(t, 0.62, 0.25)) }
    public static func easeC(_ t: Double) -> Double { UnitBezier(0.42, 0, 0.58, 1).value(at: window(t, 0.05, 0.70)) }

    public struct Sample: Equatable, Sendable {
        public var time: Double
        public var keyTime: Double
        public var position: CGPoint
        public var opacity: Double
        public var scale: Double
        public var rotationRadians: Double
    }

    public static func sample(_ t: Double, start: CGPoint, end: CGPoint) -> Sample {
        let a = easeA(t), b = easeB(t), c = easeC(t)
        let degrees = (1 - c) * 108 - 140
        return Sample(
            time: t,
            keyTime: t / duration,
            position: CGPoint(x: start.x + (end.x - start.x) * c, y: start.y + (end.y - start.y) * c),
            opacity: min(1, max(0, a - b)),
            scale: (0.35 - 0.25 * (1 - a)) + 0.9 * (1 - c),
            rotationRadians: -degrees * .pi / 180
        )
    }

    public static func samples(start: CGPoint, end: CGPoint) -> [Sample] {
        let n = sampleCount
        return (0...n).map { sample(Double($0) / Double(n) * duration, start: start, end: end) }
    }

    /// Rounded equilateral triangle in the 26 rect, flipped vertically.
    public static func trianglePath(side s: CGFloat = shapeSize) -> CGPath {
        let h = s * sqrt(3) / 2
        let mid = s / 2
        let radius = s * 0.09
        func flip(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: s - y) }
        let apex = flip(mid, mid - h / 1.5)
        let right = flip(mid + s / 2, mid + h / 3)
        let left = flip(mid - s / 2, mid + h / 3)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: (left.x + apex.x) / 2, y: (left.y + apex.y) / 2))
        path.addArc(tangent1End: apex, tangent2End: right, radius: radius)
        path.addArc(tangent1End: right, tangent2End: left, radius: radius)
        path.addArc(tangent1End: left, tangent2End: apex, radius: radius)
        path.closeSubpath()
        return path
    }

    /// Screen to panel-local.
    public static func panelLocal(_ point: CGPoint, screenFrame: CGRect) -> CGPoint {
        CGPoint(x: point.x - screenFrame.minX, y: point.y - screenFrame.minY)
    }

    /// Root layer with glow and shape.
    public static func makeLayers(color: CGColor) -> (root: CALayer, shape: CAShapeLayer) {
        let bounds = CGRect(x: 0, y: 0, width: shapeSize, height: shapeSize)
        let root = CALayer()
        root.bounds = bounds
        root.allowsGroupOpacity = true
        root.shadowColor = color
        root.shadowOpacity = 0.4
        root.shadowRadius = 3
        root.shadowOffset = CGSize(width: 0, height: -1)
        let glow = CALayer()
        glow.frame = bounds
        glow.shadowColor = color
        glow.shadowOpacity = 0.8
        glow.shadowRadius = 14
        glow.shadowOffset = .zero
        let shape = CAShapeLayer()
        shape.frame = bounds
        shape.fillColor = color
        shape.path = trianglePath()
        glow.shadowPath = shape.path
        root.addSublayer(glow)
        root.addSublayer(shape)
        return (root, shape)
    }

    /// Keys `codexLaunchFlight.position`, `.opacity`, `.transform`. Position and opacity on root, transform on shape.
    public static func makeAnimations(flight: LaunchFlight) -> [(key: String, animation: CAKeyframeAnimation, onRoot: Bool)] {
        let samples = samples(
            start: panelLocal(flight.start, screenFrame: flight.screenFrame),
            end: panelLocal(flight.end, screenFrame: flight.screenFrame)
        )
        let keyTimes = samples.map { NSNumber(value: $0.keyTime) }
        func make(_ path: String, _ values: [Any]) -> CAKeyframeAnimation {
            let animation = CAKeyframeAnimation(keyPath: path)
            animation.values = values
            animation.keyTimes = keyTimes
            animation.duration = duration
            animation.calculationMode = .linear
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            return animation
        }
        return [
            ("codexLaunchFlight.position", make("position", samples.map { NSValue(point: $0.position) }), true),
            ("codexLaunchFlight.opacity", make("opacity", samples.map { NSNumber(value: $0.opacity) }), true),
            ("codexLaunchFlight.transform", make("transform", samples.map { sample in
                let rotation = CATransform3DMakeRotation(sample.rotationRadians, 0, 0, 1)
                return NSValue(caTransform3D: CATransform3DScale(rotation, sample.scale, sample.scale, 1))
            }), false),
        ]
    }
}

/// Panel side of a flight player, so tests never create a window.
@MainActor
public protocol LaunchFlightPanelHosting: AnyObject {
    var hostLayer: CALayer { get }
    func prepare(screenFrame: CGRect)
    func orderFront()
    func orderOut()
    var isYieldingToSystemPicker: Bool { get }
}

@MainActor
public final class CodexLaunchFlightLayerPlayer {
    public private(set) var flightLayers: [UUID: CALayer] = [:]
    private let host: any LaunchFlightPanelHosting
    private let sound: (any EdgeDeckSoundPlaying)?
    private let sleep: @Sendable (TimeInterval) async -> Void

    public init(
        host: any LaunchFlightPanelHosting,
        sound: (any EdgeDeckSoundPlaying)? = nil,
        sleep: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    ) {
        self.host = host
        self.sound = sound
        self.sleep = sleep
    }

    /// Returns the teardown task.
    @discardableResult
    public func play(_ flight: LaunchFlight, color: CGColor, playsSound: Bool) -> Task<Void, Never> {
        host.prepare(screenFrame: flight.screenFrame)
        let (root, shape) = LaunchFlightTimeline.makeLayers(color: color)
        root.position = LaunchFlightTimeline.panelLocal(flight.start, screenFrame: flight.screenFrame)
        root.opacity = 0
        for entry in LaunchFlightTimeline.makeAnimations(flight: flight) {
            (entry.onRoot ? root : shape).add(entry.animation, forKey: entry.key)
        }
        host.hostLayer.addSublayer(root)
        flightLayers[flight.id] = root
        if !host.isYieldingToSystemPicker { host.orderFront() }
        if playsSound { sound?.playChime(.agentLaunch, volume: LaunchFlightTimeline.chimeVolume) }
        let id = flight.id
        let sleep = sleep
        return Task { [weak self] in
            await sleep(LaunchFlightTimeline.teardownDelay)
            self?.finish(id)
        }
    }

    private func finish(_ id: UUID) {
        flightLayers.removeValue(forKey: id)?.removeFromSuperlayer()
        if flightLayers.isEmpty { host.orderOut() }
    }

    public func cancelAll() {
        for layer in flightLayers.values { layer.removeFromSuperlayer() }
        flightLayers = [:]
        host.orderOut()
    }

    public func systemPickerYieldChanged() {
        if host.isYieldingToSystemPicker { host.orderOut() } else if !flightLayers.isEmpty { host.orderFront() }
    }
}

/// The real panel. Created lazily on the first flight.
@MainActor
public final class LaunchFlightPanelHost: LaunchFlightPanelHosting {
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: LaunchFlightTimeline.panelLevel)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        applyCapturePolicy(panel)
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        view.autoresizingMask = [.width, .height]
        panel.contentView = view
        return panel
    }()

    private let yieldState: () -> Bool
    private let applyCapturePolicy: (NSWindow) -> Void

    public init(isYieldingToSystemPicker: @escaping () -> Bool = { false }, applyCapturePolicy: @escaping (NSWindow) -> Void = { _ in }) {
        yieldState = isYieldingToSystemPicker
        self.applyCapturePolicy = applyCapturePolicy
    }

    public var hostLayer: CALayer { panel.contentView!.layer! }
    public var isYieldingToSystemPicker: Bool { yieldState() }
    public func prepare(screenFrame: CGRect) { panel.setFrame(screenFrame, display: false) }
    public func orderFront() { panel.orderFrontRegardless() }
    public func orderOut() { panel.orderOut(nil) }
}
