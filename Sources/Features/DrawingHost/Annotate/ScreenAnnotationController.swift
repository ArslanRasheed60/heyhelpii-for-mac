import AppKit
import CoreGraphics
import Foundation

/// 60 Hz pointer samples. The app forwards its shared pointer source (`HelpiiPointerEventSource`).
@MainActor public protocol AnnotationPointerSource: AnyObject {
    func subscribe(samplesPerSecond: Double, _ sample: @escaping @MainActor (CGPoint) -> Void) -> AnyObject
}

public struct AnnotationDisplay: Sendable, Equatable {
    public var id: UInt32
    public var frame: CGRect
    public init(id: UInt32, frame: CGRect) {
        self.id = id
        self.frame = frame
    }
}

/// One display's panel and ink view, injected so the logic runs with no window.
@MainActor public protocol AnnotationOverlay: AnyObject {
    func orderFront()
    func orderOut()
    func update(strokes: [(points: [CGPoint], times: [Double])], color: NSColor, width: CGFloat, fade: Double)
}

/// `ScreenAnnotationManager`: the comet-tail highlighter of a held voice press.
@MainActor public final class ScreenAnnotationController {
    public struct Services {
        public var mouseLocation: () -> CGPoint
        public var uptime: () -> Double
        public var displays: @MainActor () -> [AnnotationDisplay]
        public var pointer: any AnnotationPointerSource
        public var makeOverlay: @MainActor (AnnotationDisplay) -> any AnnotationOverlay
        public var scheduleRepeating: @MainActor (_ firstDelay: Double, _ interval: Double, _ tick: @escaping @MainActor () -> Void) -> any StaleTimerDeferring

        public init(mouseLocation: @escaping () -> CGPoint = { NSEvent.mouseLocation }, uptime: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime },
                    displays: @escaping @MainActor () -> [AnnotationDisplay] = ScreenAnnotationController.liveDisplays, pointer: any AnnotationPointerSource,
                    makeOverlay: @escaping @MainActor (AnnotationDisplay) -> any AnnotationOverlay = { ScreenAnnotationPanelOverlay(display: $0) },
                    scheduleRepeating: @escaping @MainActor (Double, Double, @escaping @MainActor () -> Void) -> any StaleTimerDeferring = ScreenAnnotationController.liveTimer) {
            self.mouseLocation = mouseLocation
            self.uptime = uptime
            self.displays = displays
            self.pointer = pointer
            self.makeOverlay = makeOverlay
            self.scheduleRepeating = scheduleRepeating
        }
    }

    public private(set) var session = AnnotationSession()
    public private(set) var overlays: [UInt32: any AnnotationOverlay] = [:]
    public var strokes: [AnnotationStroke] { session.strokes }

    private let services: Services
    private var color: NSColor = .systemYellow
    private var subscription: AnyObject?
    private var fadeTimer: (any StaleTimerDeferring)?

    public init(services: Services) { self.services = services }

    /// Only for an accepted voice hold with the setting on; no panel exists yet.
    public func start(color: NSColor) {
        cancel()
        self.color = color
        session.start(at: services.mouseLocation())
        subscription = services.pointer.subscribe(samplesPerSecond: 1 / AnnotationConstants.pollInterval) { [weak self] location in
            self?.sample(location)
        }
    }

    public func sample(_ location: CGPoint) {
        let result = session.sample(location, at: services.uptime())
        if result == .strokeStarted { ensureOverlays() }
        if result != .ignored { update(forced: false) }
    }

    /// Hidden at once, no fade; strokes stay.
    public func end() {
        session.end(at: services.uptime())
        subscription = nil
        fadeTimer?.invalidate()
        fadeTimer = nil
        for overlay in overlays.values { overlay.orderOut() }
    }

    /// Held `< 0.5` s, Escape, setting off, turn consumed.
    public func cancel() {
        end()
        session.cancel()
        overlays = [:]
    }

    /// Release: long enough and not consumed keeps the strokes for the turn, else cancels.
    public func release(heldFor seconds: Double, consumedByTutorial: Bool) {
        if seconds >= AnnotationConstants.minimumHold, !consumedByTutorial {
            end()
        } else {
            cancel()
        }
    }

    public func gestureSentence() -> String? {
        AnnotationGesture(screens: services.displays().map(\.frame)).sentence(strokes)
    }

    /// All points' bounds and the longest dwell, for the harvester.
    public func harvestTarget() -> (bounds: CGRect, dwell: CGPoint?)? {
        let usable = strokes.filter { $0.points.count >= 2 }
        guard !usable.isEmpty else { return nil }
        let dwell = usable.flatMap(\.dwellEvents).max { $0.duration < $1.duration }?.location
        return (AnnotationGesture.bounds(usable.flatMap(\.points)), dwell)
    }

    private func ensureOverlays() {
        for display in services.displays() where overlays[display.id] == nil {
            let overlay = services.makeOverlay(display)
            overlay.orderFront()
            overlays[display.id] = overlay
        }
    }

    private func update(forced: Bool) {
        let mapped = strokes.map { (points: $0.points, times: $0.pointTimes) }
        for overlay in overlays.values {
            overlay.update(strokes: mapped, color: color, width: AnnotationConstants.lineWidth, fade: AnnotationConstants.fadeSeconds)
        }
        guard session.isInkAlive(now: services.uptime()), session.isWatching else {
            fadeTimer?.invalidate()
            fadeTimer = nil
            return
        }
        let delay = AnnotationConstants.pollInterval * AnnotationConstants.timerDeferral
        if let fadeTimer, !forced {
            fadeTimer.deferFire(by: delay)
            return
        }
        guard fadeTimer == nil else { return }
        fadeTimer = services.scheduleRepeating(delay, AnnotationConstants.pollInterval) { [weak self] in self?.update(forced: true) }
    }

    public static func liveDisplays() -> [AnnotationDisplay] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return AnnotationDisplay(id: id.uint32Value, frame: screen.frame)
        }
    }

    public static func liveTimer(first: Double, interval: Double, tick: @escaping @MainActor () -> Void) -> any StaleTimerDeferring {
        let timer = Timer(fire: Date().addingTimeInterval(first), interval: interval, repeats: true) { _ in MainActor.assumeIsolated { tick() } }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}

public protocol StaleTimerDeferring: AnyObject {
    func invalidate()
    func deferFire(by seconds: Double)
}

extension Timer: StaleTimerDeferring {
    public func deferFire(by seconds: Double) { fireDate = Date().addingTimeInterval(seconds) }
}

/// The panel per display. Excluded from the app's own captures through `registerCaptureExcluded`.
@MainActor public final class ScreenAnnotationPanelOverlay: AnnotationOverlay {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    public static var registerCaptureExcluded: (NSWindow) -> Void = { _ in }
    private let panel: NSPanel
    private let view: ScreenAnnotationCanvasView

    public init(display: AnnotationDisplay) {
        panel = Panel(contentRect: display.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: AnnotationConstants.panelLevel)
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = NSWindow.CollectionBehavior(rawValue: AnnotationConstants.collectionBehaviorRawValue)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        Self.registerCaptureExcluded(panel)
        view = ScreenAnnotationCanvasView(frame: CGRect(origin: .zero, size: display.frame.size))
        view.origin = display.frame.origin
        panel.contentView = view
        panel.setFrame(display.frame, display: true)
    }

    public func orderFront() { panel.orderFrontRegardless() }
    public func orderOut() { panel.orderOut(nil) }

    public func update(strokes: [(points: [CGPoint], times: [Double])], color: NSColor, width: CGFloat, fade: Double) {
        view.apply(strokes: strokes, color: color, width: width, fade: fade)
    }
}

/// `ScreenAnnotationCanvasView`: ink through a gray mask, so overlaps do not darken.
public final class ScreenAnnotationCanvasView: NSView {
    var origin: CGPoint = .zero
    private var strokes: [[SmoothedPoint]] = []
    private var strokeColor: NSColor = .systemYellow
    private var lineWidth = AnnotationConstants.defaultViewWidth
    private var fadeSeconds = AnnotationConstants.defaultViewFade
    private var previousInkRect: CGRect = .null
    var clock: () -> Double = { ProcessInfo.processInfo.systemUptime }

    func apply(strokes raw: [(points: [CGPoint], times: [Double])], color: NSColor, width: CGFloat, fade: Double) {
        strokes = raw.map { stroke in
            AnnotationSmoothing.smooth(
                points: stroke.points.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) }, times: stroke.times)
        }
        strokeColor = color
        lineWidth = width
        fadeSeconds = fade
        let ink = inkRect()
        let dirty = ink.union(previousInkRect).intersection(bounds)
        if !dirty.isNull { setNeedsDisplay(dirty) }
        previousInkRect = ink
    }

    private func inkRect() -> CGRect {
        let now = clock()
        var rect = CGRect.null
        for stroke in strokes {
            for point in stroke where now - point.time < fadeSeconds {
                rect = rect.union(CGRect(origin: point.point, size: .zero))
            }
        }
        return rect.isNull ? rect : rect.insetBy(dx: -(lineWidth / 2 + 2), dy: -(lineWidth / 2 + 2))
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard fadeSeconds > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        let scale = window?.backingScaleFactor ?? max(1, context.ctm.a)
        let area = inkRect().intersection(dirtyRect)
        guard !area.isNull, area.width >= 1, area.height >= 1,
            let mask = AnnotationInkMask.render(strokes: strokes, in: area, scale: scale, width: lineWidth, now: clock(), fade: fadeSeconds) else { return }
        context.saveGState()
        context.clip(to: area, mask: mask)
        context.setFillColor(strokeColor.withAlphaComponent(strokeColor.alphaComponent * AnnotationConstants.baseAlpha).cgColor)
        context.fill(area)
        context.restoreGState()
    }
}

public enum AnnotationInkMask {
    /// Device gray, 8 bpc, cleared to 0, Lighten blend; equal segment levels stroke together.
    public static func render(strokes: [[SmoothedPoint]], in area: CGRect, scale: CGFloat, width: CGFloat, now: Double, fade: Double) -> CGImage? {
        let w = Int((area.width * scale).rounded(.up)), h = Int((area.height * scale).rounded(.up))
        guard w > 0, h > 0, let context = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -area.minX, y: -area.minY)
        context.setBlendMode(.lighten)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for stroke in strokes where stroke.count >= 2 {
            var run: [CGPoint] = [stroke[0].point]
            var runLevel = -1
            for i in 1..<stroke.count {
                let level = AnnotationSmoothing.level(
                    AnnotationSmoothing.alpha(at: stroke[i - 1].time, now: now, fade: fade),
                    AnnotationSmoothing.alpha(at: stroke[i].time, now: now, fade: fade))
                if level != runLevel, run.count >= 2 {
                    strokeRun(context, run, level: runLevel)
                    run = [stroke[i - 1].point]
                }
                runLevel = level
                run.append(stroke[i].point)
            }
            if run.count >= 2 { strokeRun(context, run, level: runLevel) }
        }
        return context.makeImage()
    }

    private static func strokeRun(_ context: CGContext, _ run: [CGPoint], level: Int) {
        guard level > 0 else { return }
        context.setStrokeColor(gray: CGFloat(level) / CGFloat(AnnotationConstants.maskLevels), alpha: 1)
        context.addLines(between: run)
        context.strokePath()
    }
}

/// Stroke composite for the model's screenshot: full stroke, no fade, only displays the stroke touches.
public final class AnnotationComposite {
    public struct Capture: Sendable, Equatable {
        public var displayFrame: CGRect
        public var imageData: Data
        public init(displayFrame: CGRect, imageData: Data) {
            self.displayFrame = displayFrame
            self.imageData = imageData
        }
    }

    /// `(annotated, original)`, last 4.
    public private(set) var twins: [(annotated: Data, original: Data)] = []

    public init() {}

    public func annotate(_ captures: [Capture], strokes: [AnnotationStroke], color: CGColor) -> [Capture] {
        let usable = strokes.filter { $0.points.count >= 2 }
        guard !usable.isEmpty else { return captures }
        return captures.map { capture in
            guard Self.touches(capture.displayFrame, usable), let data = Self.draw(capture, usable, color: color) else { return capture }
            twins.append((data, capture.imageData))
            if twins.count > AnnotationConstants.twinCount { twins.removeFirst(twins.count - AnnotationConstants.twinCount) }
            return Capture(displayFrame: capture.displayFrame, imageData: data)
        }
    }

    public func twin(ofOriginal data: Data) -> Data? {
        twins.last { $0.original == data }?.annotated
    }

    static func touches(_ frame: CGRect, _ strokes: [AnnotationStroke]) -> Bool {
        let inflated = frame.insetBy(dx: -AnnotationConstants.lineWidth, dy: -AnnotationConstants.lineWidth)
        return strokes.contains { $0.points.contains(where: inflated.contains) }
    }

    static func draw(_ capture: Capture, _ strokes: [AnnotationStroke], color: CGColor) -> Data? {
        guard let source = CGImageSourceCreateWithData(capture.imageData as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.draw(image, in: rect)
        let scale = CGFloat(image.width) / max(1, capture.displayFrame.width)
        let scaleY = CGFloat(image.height) / max(1, capture.displayFrame.height)
        let width = AnnotationConstants.lineWidth * scale
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for stroke in strokes {
            let pixels = stroke.points.map { CGPoint(x: ($0.x - capture.displayFrame.minX) * scale, y: ($0.y - capture.displayFrame.minY) * scaleY) }
            for (alpha, widthFactor) in [(AnnotationConstants.screenshotUnderAlpha, AnnotationConstants.screenshotUnderScale), (AnnotationConstants.screenshotAlpha, 1)] {
                context.setStrokeColor(color.copy(alpha: alpha) ?? color)
                context.setLineWidth(width * widthFactor)
                context.addLines(between: pixels)
                context.strokePath()
            }
        }
        guard let result = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, result, [kCGImageDestinationLossyCompressionQuality: AnnotationConstants.screenshotJPEG] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}

/// The real AX harvest. Never prompts: untrusted means nil.
public enum AnnotationAccessibilityHarvester {
    public static func harvest(bounds: CGRect, dwell: CGPoint?, screens: [CGRect], firstScreenHeight: CGFloat, ownPID: pid_t = getpid()) -> String? {
        guard AXIsProcessTrusted(), AnnotationHarvest.isHarvestable(bounds: bounds, screens: screens) else { return nil }
        let system = AXUIElementCreateSystemWide()
        var seen: [AXUIElement] = []
        var found: [AnnotationHarvest.Element] = []
        for point in AnnotationHarvest.samplePoints(bounds: bounds, dwell: dwell) {
            var element: AXUIElement?
            guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(firstScreenHeight - point.y), &element) == .success, let element else { continue }
            var pid: pid_t = 0
            AXUIElementGetPid(element, &pid)
            if pid == ownPID || seen.contains(where: { CFEqual($0, element) }) { continue }
            seen.append(element)
            found.append(describe(element, at: CGPoint(x: point.x, y: firstScreenHeight - point.y)))
            if AnnotationHarvest.collect(found).count > 5 { break }
        }
        return AnnotationHarvest.output(AnnotationHarvest.collect(found))
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        if let url = value as? URL { return url.absoluteString }
        return value as? String
    }

    private static func parent(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    private static func describe(_ element: AXUIElement, at point: CGPoint) -> AnnotationHarvest.Element {
        let windowTitle = parent(element, "AXWindow").flatMap { string($0, "AXTitle") }
        let label = AnnotationHarvest.cleanLabel(title: string(element, "AXTitle"), description: string(element, "AXDescription"), windowTitle: windowTitle)
        let url = AnnotationHarvest.cleanURL(string(element, "AXURL"))
        var link: String?
        var walker = element
        for _ in 0..<AnnotationHarvest.parentWalk {
            guard let next = parent(walker, "AXParent") else { break }
            if let found = AnnotationHarvest.cleanURL(string(next, "AXURL")) { link = found; break }
            walker = next
        }
        if link == url { link = nil }
        var value = lineUnder(element, at: point) ?? string(element, "AXValue")
        value = value.map(AnnotationHarvest.truncate)
        if value == label { value = nil }
        return .init(roleNoun: AnnotationHarvest.roleNoun(string(element, "AXRole")), label: label, value: value, url: url, linkURL: link)
    }

    private static func lineUnder(_ element: AXUIElement, at point: CGPoint) -> String? {
        var p = point
        guard let pointValue = AXValueCreate(.cgPoint, &p) else { return nil }
        var range: AnyObject?
        guard AXUIElementCopyParameterizedAttributeValue(element, "AXRangeForPosition" as CFString, pointValue, &range) == .success, let range else { return nil }
        var loc = CFRange()
        guard CFGetTypeID(range) == AXValueGetTypeID(), AXValueGetValue(unsafeBitCast(range, to: AXValue.self), .cfRange, &loc) else { return nil }
        var index: AnyObject?
        guard AXUIElementCopyParameterizedAttributeValue(element, "AXLineForIndex" as CFString, loc.location as CFNumber, &index) == .success, let index else { return nil }
        var lineRange: AnyObject?
        guard AXUIElementCopyParameterizedAttributeValue(element, "AXRangeForLine" as CFString, index, &lineRange) == .success, let lineRange else { return nil }
        var text: AnyObject?
        guard AXUIElementCopyParameterizedAttributeValue(element, "AXStringForRange" as CFString, lineRange, &text) == .success else { return nil }
        return (text as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
