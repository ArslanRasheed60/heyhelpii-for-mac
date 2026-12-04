import CoreGraphics
import Foundation

/// The cursor stream. The app may adapt its own.
@MainActor
public protocol AnnotationPointerSourcing: AnyObject {
    func start(samplesPerSecond: Double, handler: @escaping @MainActor (CGPoint, TimeInterval) -> Void)
    func stop()
}

/// The per-display click-through panels. `AppKitAnnotationOverlays` is the real one.
@MainActor
public protocol AnnotationOverlayPresenting: AnyObject {
    /// One panel per current display without one. Called only at stroke start, so a display added mid-hold gets none.
    func ensureOverlays()
    func update(strokes: [AnnotationStroke], color: DriveColor, lineWidth: CGFloat, fade: TimeInterval)
    func orderOutAll()
    func removeAll()
}

@MainActor
public protocol AnnotationFadeTimer: AnyObject {
    func deferFire(after seconds: TimeInterval)
    func invalidate()
}

@MainActor
public protocol AnnotationFadeTimerScheduling: AnyObject {
    func scheduleRepeating(interval: TimeInterval, firstFireAfter: TimeInterval, handler: @escaping @MainActor () -> Void) -> any AnnotationFadeTimer
}

/// Holds the setting's value. `UserDefaults` is the real store.
public protocol AnnotationSettingStoring: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: AnnotationSettingStoring {}

/// Hold-to-annotate: a fading highlighter stroke while the voice shortcut is held, then a marked screenshot and a
/// sentence for the turn.
@MainActor
public final class ScreenAnnotationManager {
    /// Indexed by cursor color choice. Which choice has which name belongs to the cursor.
    public static let cursorColors = [
        DriveColor(red: 1, green: 0.298, blue: 0.298),
        DriveColor(red: 0.2, green: 0.502, blue: 1),
        DriveColor(red: 0.831, green: 0.627, blue: 0.090),
        DriveColor(red: 0.149, green: 0.761, blue: 0.506),
    ]

    public private(set) var engine = AnnotationEngine()
    public private(set) var strokeColor = DriveColor(red: 1, green: 0.8, blue: 0)  // approximates systemYellow; replaced on every start
    public let twins = AnnotatedCaptureTwins()

    private let pointer: any AnnotationPointerSourcing
    private let overlays: any AnnotationOverlayPresenting
    private let timers: any AnnotationFadeTimerScheduling
    private let settings: any AnnotationSettingStoring
    private let uptime: @MainActor () -> TimeInterval
    private let mouseLocation: @MainActor () -> CGPoint
    private let screens: @MainActor () -> [CGRect]
    private var timer: (any AnnotationFadeTimer)?

    public init(
        pointer: any AnnotationPointerSourcing, overlays: any AnnotationOverlayPresenting, timers: any AnnotationFadeTimerScheduling,
        settings: any AnnotationSettingStoring, uptime: @escaping @MainActor () -> TimeInterval,
        mouseLocation: @escaping @MainActor () -> CGPoint, screens: @escaping @MainActor () -> [CGRect]
    ) {
        self.pointer = pointer
        self.overlays = overlays
        self.timers = timers
        self.settings = settings
        self.uptime = uptime
        self.mouseLocation = mouseLocation
        self.screens = screens
    }

    public var strokes: [AnnotationStroke] { engine.strokes }
    public var hasFadeTimer: Bool { timer != nil }

    /// True when absent. Turning it off cancels live annotation.
    public var isEnabled: Bool {
        get { settings.object(forKey: AnnotationConstants.settingDefaultsKey) as? Bool ?? true }
        set {
            settings.set(newValue, forKey: AnnotationConstants.settingDefaultsKey)
            if !newValue { cancel() }
        }
    }

    /// Call only for an accepted voice press with the setting on: not dictation, typed turns or refused presses.
    public func start(color: DriveColor) {
        cancel()
        strokeColor = color
        engine.start(at: mouseLocation())
        pointer.start(samplesPerSecond: 1 / AnnotationConstants.cursorPollInterval) { [weak self] point, time in
            self?.sample(point, at: time)
        }
    }

    func sample(_ point: CGPoint, at time: TimeInterval) {
        switch engine.sample(point, at: time) {
        case .ignored, .armed:
            break
        case .strokeStarted:
            overlays.ensureOverlays()
            update(force: false)
        case .strokeUpdated:
            update(force: false)
        }
    }

    /// Release of a hold of at least 0.5 s. Panels hide at once, with no fade; strokes wait for the turn.
    public func end() {
        engine.end(at: uptime())
        pointer.stop()
        invalidateTimer()
        overlays.orderOutAll()
    }

    /// A short hold, Escape, a consumed tutorial release, turning the setting off, an abort, or the turn having read
    /// the strokes.
    public func cancel() {
        end()
        engine.cancel()
        overlays.orderOutAll()
        overlays.removeAll()
    }

    private func update(force: Bool) {
        let fade = AnnotationConstants.strokeFadeDuration
        overlays.update(strokes: engine.strokes, color: strokeColor, lineWidth: AnnotationConstants.highlighterLineWidth, fade: fade)
        let poll = AnnotationConstants.cursorPollInterval
        guard engine.isWatchingCursor, AnnotationInk.isAlive(strokes: engine.strokes, now: uptime(), fade: fade) else {
            invalidateTimer()
            return
        }
        let firstFire = poll * AnnotationConstants.timerDeferralFactor
        if let timer, !force {
            timer.deferFire(after: firstFire)
            return
        }
        invalidateTimer()
        timer = timers.scheduleRepeating(interval: poll, firstFireAfter: firstFire) { [weak self] in
            self?.update(force: true)
        }
    }

    private func invalidateTimer() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: What the turn reads

    public func gestureSentence() -> String? {
        AnnotationGesture.sentence(strokes: engine.strokes, screens: screens())
    }

    /// Accessibility text under the ink. nil with no qualifying stroke, or per the harvester's rules.
    public func elementsContext(harvester: AnnotationAccessibilityHarvester) -> String? {
        let qualifying = engine.strokes.filter { $0.points.count >= 2 }
        guard !qualifying.isEmpty else { return nil }
        let bounds = AnnotationGesture.boundingBox(of: qualifying.flatMap(\.points))
        let focus = qualifying.flatMap(\.dwells).max { $0.duration < $1.duration }?.location
        return harvester.harvest(bounds: bounds, focus: focus)
    }

    /// Captures with the stroke burned in on displays it touched; others unchanged. Originals stay findable through
    /// `twins`.
    public func annotatedCaptures(_ captures: [DriveScreenCapture]) -> [DriveScreenCapture] {
        let qualifying = engine.strokes.filter { $0.points.count >= 2 }
        guard !qualifying.isEmpty else { return captures }
        return captures.map { capture in
            guard AnnotationComposite.touches(strokes: qualifying, displayFrame: capture.frame),
                let original = capture.imageData,
                let annotated = AnnotationComposite.composite(
                    imageData: original, displayFrame: capture.frame, strokes: qualifying, color: strokeColor)
            else { return capture }
            twins.remember(annotated: annotated, original: original)
            var copy = capture
            copy.imageData = annotated
            return copy
        }
    }
}
