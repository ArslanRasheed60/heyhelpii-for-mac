import AppKit
import ApplicationServices

private final class ScreenAnnotationPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Draws the comet tail through a gray mask so overlaps do not darken.
private final class ScreenAnnotationCanvasView: NSView {
    var strokes: [AnnotationStroke] = []
    var strokeColor = DriveColor(red: 1, green: 0.8, blue: 0)
    var lineWidth: CGFloat = 16  // view default until the first update
    var fade: TimeInterval = 2.0  // view default until the first update
    var screenFrame: CGRect = .zero
    private var previousInkRect: CGRect?

    override var isFlipped: Bool { false }

    private func visibleSamples(now: TimeInterval) -> [[AnnotationInkSample]] {
        strokes.compactMap { stroke in
            guard let range = AnnotationInk.visibleRange(times: stroke.pointTimes, now: now, fade: fade) else { return nil }
            let samples = AnnotationInk.smoothed(points: Array(stroke.points[range]), times: Array(stroke.pointTimes[range]))
            return samples.map { samples in samples }
        }
    }

    func invalidateInk() {
        let now = ProcessInfo.processInfo.systemUptime
        var rect: CGRect? = nil
        for samples in visibleSamples(now: now) {
            guard let ink = AnnotationInk.inkRect(samples: samples, lineWidth: lineWidth) else { continue }
            rect = rect?.union(ink) ?? ink
        }
        let local = rect.map { $0.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY) }
        let dirty = [local, previousInkRect].compactMap { $0 }.reduce(CGRect.null) { $0.union($1) }.intersection(bounds)
        previousInkRect = local
        if !dirty.isNull { setNeedsDisplay(dirty) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard fade > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let strokes = visibleSamples(now: now).map { samples in
            samples.map { AnnotationInkSample(point: CGPoint(x: $0.point.x - screenFrame.minX, y: $0.point.y - screenFrame.minY), time: $0.time) }
        }
        var ink: CGRect?
        for samples in strokes {
            guard let rect = AnnotationInk.inkRect(samples: samples, lineWidth: lineWidth) else { continue }
            ink = ink?.union(rect) ?? rect
        }
        guard let maskRect = ink?.intersection(dirtyRect).integral, maskRect.width >= 1, maskRect.height >= 1 else { return }
        let scale = window?.backingScaleFactor ?? max(1, context.ctm.a)
        guard let mask = CGContext(
            data: nil, width: Int(maskRect.width * scale), height: Int(maskRect.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return }
        mask.setFillColor(gray: 0, alpha: 1)
        mask.fill(CGRect(x: 0, y: 0, width: mask.width, height: mask.height))
        mask.scaleBy(x: scale, y: scale)
        mask.translateBy(x: -maskRect.minX, y: -maskRect.minY)
        mask.setBlendMode(.lighten)
        mask.setLineWidth(lineWidth)
        mask.setLineCap(.round)
        mask.setLineJoin(.round)
        for samples in strokes {
            for run in AnnotationInk.runs(samples: samples, now: now, fade: fade) {
                mask.setStrokeColor(gray: CGFloat(run.level) / CGFloat(AnnotationInk.grayLevels), alpha: 1)
                mask.addLines(between: run.points)
                mask.strokePath()
            }
        }
        guard let image = mask.makeImage(), let imageMask = CGImage(
            maskWidth: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: image.bytesPerRow,
            provider: image.dataProvider!, decode: [1, 0], shouldInterpolate: false)
        else { return }
        context.saveGState()
        context.clip(to: maskRect, mask: imageMask)
        context.setFillColor(CGColor(
            srgbRed: strokeColor.red, green: strokeColor.green, blue: strokeColor.blue, alpha: AnnotationConstants.baseAlpha))
        context.fill(maskRect)
        context.restoreGState()
    }
}

/// One click-through panel per display at level 1000. Applying the capture exclusion (role 1) is
/// `excludeFromCapture`'s job, since `HelpiiWindowCapturePolicy` belongs to the app shell.
@MainActor
public final class AppKitAnnotationOverlays: AnnotationOverlayPresenting {
    private var overlays: [CGDirectDisplayID: (panel: NSPanel, canvas: ScreenAnnotationCanvasViewBox)] = [:]
    private let excludeFromCapture: @MainActor (NSWindow) -> Void

    public init(excludeFromCapture: @escaping @MainActor (NSWindow) -> Void) {
        self.excludeFromCapture = excludeFromCapture
    }

    public func ensureOverlays() {
        for screen in NSScreen.screens {
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
                overlays[id] == nil
            else { continue }
            let panel = ScreenAnnotationPanel(
                contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = NSWindow.Level(rawValue: AnnotationConstants.panelLevel)
            panel.ignoresMouseEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            excludeFromCapture(panel)
            let canvas = ScreenAnnotationCanvasView(frame: CGRect(origin: .zero, size: screen.frame.size))
            canvas.screenFrame = screen.frame
            panel.contentView = canvas
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            overlays[id] = (panel, ScreenAnnotationCanvasViewBox(view: canvas))
        }
    }

    public func update(strokes: [AnnotationStroke], color: DriveColor, lineWidth: CGFloat, fade: TimeInterval) {
        for overlay in overlays.values {
            let canvas = overlay.canvas.view
            canvas.strokes = strokes
            canvas.strokeColor = color
            canvas.lineWidth = lineWidth
            canvas.fade = fade
            canvas.invalidateInk()
        }
    }

    public func orderOutAll() {
        overlays.values.forEach { $0.panel.orderOut(nil) }
    }

    public func removeAll() {
        overlays.removeAll()
    }
}

@MainActor
private final class ScreenAnnotationCanvasViewBox {
    let view: ScreenAnnotationCanvasView
    init(view: ScreenAnnotationCanvasView) { self.view = view }
}

/// A plain main-run-loop timer in common modes.
@MainActor
public final class RunLoopAnnotationTimers: AnnotationFadeTimerScheduling {
    private final class Handle: AnnotationFadeTimer {
        let timer: Timer
        init(timer: Timer) { self.timer = timer }
        func deferFire(after seconds: TimeInterval) { timer.fireDate = Date().addingTimeInterval(seconds) }
        func invalidate() { timer.invalidate() }
    }

    public init() {}

    public func scheduleRepeating(interval: TimeInterval, firstFireAfter: TimeInterval, handler: @escaping @MainActor () -> Void) -> any AnnotationFadeTimer {
        let timer = Timer(fire: Date().addingTimeInterval(firstFireAfter), interval: interval, repeats: true) { _ in
            MainActor.assumeIsolated { handler() }
        }
        RunLoop.main.add(timer, forMode: .common)
        return Handle(timer: timer)
    }
}

/// Polls `NSEvent.mouseLocation`. The sampling rate is the same and only unchanged positions differ. The app may supply
/// its own pointer source instead.
@MainActor
public final class PollingAnnotationPointerSource: AnnotationPointerSourcing {
    private var timer: Timer?

    public init() {}

    public func start(samplesPerSecond: Double, handler: @escaping @MainActor (CGPoint, TimeInterval) -> Void) {
        stop()
        let timer = Timer(timeInterval: 1 / max(1, samplesPerSecond), repeats: true) { _ in
            MainActor.assumeIsolated { handler(NSEvent.mouseLocation, ProcessInfo.processInfo.systemUptime) }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }
}

/// `AnnotationAXElement` on a real `AXUIElement`. Needs Accessibility; never touched by tests.
public struct AXAnnotationElement: AnnotationAXElement {
    let element: AXUIElement
    /// Height of the first screen, for AppKit to AX y conversion.
    let firstScreenHeight: CGFloat

    public var identity: AnyHashable { AnyHashable(element as CFTypeRef as! NSObject) }

    private func copy(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    private func string(_ attribute: String) -> String? {
        let value = copy(attribute)
        if let text = value as? String { return text }
        if let url = value as? URL { return url.absoluteString }
        return nil
    }

    private func parameterized(_ attribute: String, _ parameter: CFTypeRef) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString, parameter, &value) == .success ? value : nil
    }

    public var processIdentifier: Int32? {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : nil
    }
    public var role: String? { string("AXRole") }
    public var title: String? { string("AXTitle") }
    public var elementDescription: String? { string("AXDescription") }
    public var url: String? { string("AXURL") }
    public var value: String? { string("AXValue") }

    public var windowTitle: String? {
        guard let window = copy("AXWindow"), CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        return AXAnnotationElement(element: window as! AXUIElement, firstScreenHeight: firstScreenHeight).title
    }

    public var parent: (any AnnotationAXElement)? {
        guard let parent = copy("AXParent"), CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
        return AXAnnotationElement(element: parent as! AXUIElement, firstScreenHeight: firstScreenHeight)
    }

    /// `AXRangeForPosition` to `AXLineForIndex` to `AXRangeForLine` to `AXStringForRange`.
    public func textLine(atAppKitPoint point: CGPoint) -> String? {
        var position = CGPoint(x: point.x, y: firstScreenHeight - point.y)
        guard let pointValue = AXValueCreate(.cgPoint, &position),
            let range = parameterized("AXRangeForPosition", pointValue), CFGetTypeID(range) == AXValueGetTypeID()
        else { return nil }
        var cfRange = CFRange()
        guard AXValueGetValue(range as! AXValue, .cfRange, &cfRange) else { return nil }
        let index = cfRange.location as CFNumber
        guard let line = parameterized("AXLineForIndex", index),
            let lineRange = parameterized("AXRangeForLine", line)
        else { return nil }
        return parameterized("AXStringForRange", lineRange) as? String
    }
}

public struct AXAnnotationProvider: AnnotationAXProviding {
    public init() {}

    public var isTrusted: Bool { AXIsProcessTrusted() }
    public var ownProcessIdentifier: Int32 { ProcessInfo.processInfo.processIdentifier }
    public var screens: [CGRect] { NSScreen.screens.map(\.frame) }

    public func element(atAppKitPoint point: CGPoint) -> (any AnnotationAXElement)? {
        guard let first = NSScreen.screens.first else { return nil }
        var hit: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(
            AXUIElementCreateSystemWide(), Float(point.x), Float(first.frame.height - point.y), &hit)
        guard status == .success, let hit else { return nil }
        return AXAnnotationElement(element: hit, firstScreenHeight: first.frame.height)
    }
}
