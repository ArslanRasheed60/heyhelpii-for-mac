import AppKit
import Combine
import OSLog
import ShortcutsKit

private let logger = Logger(subsystem: "com.devfamz.helpii", category: "shortcuts")

/// Thin host of `GlobalShortcutEngine`: a listen-only session tap on the main run loop plus a local NSEvent monitor.
///
/// `start()` creates a real event tap. Tests never call it, and nothing here asks for a permission; a tap that
/// cannot be created only logs. Call it from the permission refresh (see `ShortcutTapController`).
///
/// Global keyDown and keyUp are not in the tap: only the local monitor sees keys. Both paths can deliver the same
/// flagsChanged or mouse event while the app is frontmost.
@MainActor
public final class GlobalShortcutMonitor {
    public weak var recorder: HelpiiHotkeyRecorder?
    public var syntheticEventTag: Int64

    private var engine: GlobalShortcutEngine
    private let outputSubject = PassthroughSubject<ShortcutOutput, Never>()
    private let clock: () -> TimeInterval
    private let activity: () -> ModifierTapActivitySnapshot

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tapContext: ShortcutTapContext?
    private var localMonitor: Any?

    public init(
        bindings: ShortcutBindings,
        recorder: HelpiiHotkeyRecorder? = nil,
        syntheticEventTag: Int64 = SyntheticEventTag.appDefault,
        clock: @escaping () -> TimeInterval = { Date().timeIntervalSinceReferenceDate },
        activity: @escaping () -> ModifierTapActivitySnapshot = GlobalShortcutMonitor.liveActivitySnapshot
    ) {
        engine = GlobalShortcutEngine(bindings: bindings)
        self.recorder = recorder
        self.syntheticEventTag = syntheticEventTag
        self.clock = clock
        self.activity = activity
    }

    public nonisolated static func liveActivitySnapshot() -> ModifierTapActivitySnapshot {
        ModifierTapActivitySnapshot(
            keyDownCount: CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown),
            scrollWheelCount: CGEventSource.counterForEventType(.combinedSessionState, eventType: .scrollWheel)
        )
    }

    // MARK: State

    public var bindings: ShortcutBindings {
        get { engine.bindings }
        set { engine.bindings = newValue }
    }

    public var isRunning: Bool { eventTap != nil || localMonitor != nil }
    public var isShortcutCurrentlyPressed: Bool { engine.isShortcutCurrentlyPressed }
    public var lastObservedKeyboardActivityTime: TimeInterval? { engine.lastObservedKeyboardActivityTime }

    // MARK: Publishers, one per event stream

    public var outputs: AnyPublisher<ShortcutOutput, Never> { outputSubject.eraseToAnyPublisher() }

    public var shortcutTransitionPublisher: AnyPublisher<ShortcutTransition, Never> {
        outputs.compactMap { if case let .voice(value) = $0 { value } else { nil } }.eraseToAnyPublisher()
    }

    public var dictationShortcutTransitionPublisher: AnyPublisher<ShortcutTransition, Never> {
        outputs.compactMap { if case let .dictation(value) = $0 { value } else { nil } }.eraseToAnyPublisher()
    }

    public var handsFreeDictationTogglePublisher: AnyPublisher<Void, Never> { signal(.handsFreeDictationToggle) }
    public var shiftOptionTapPublisher: AnyPublisher<Void, Never> { signal(.shiftOptionTap) }
    public var textTriggerPressedPublisher: AnyPublisher<Void, Never> { signal(.textTriggerPressed) }
    /// Do not wire a toggle to it.
    public var alwaysOnVoiceModeTogglePublisher: AnyPublisher<Void, Never> { signal(.alwaysOnVoiceModeToggle) }

    public var optionClickPublisher: AnyPublisher<ShortcutPoint, Never> {
        outputs.compactMap { if case let .optionClick(value) = $0 { value } else { nil } }.eraseToAnyPublisher()
    }

    public var mouseDownPublisher: AnyPublisher<ShortcutPoint, Never> {
        outputs.compactMap { if case let .mouseDown(value) = $0 { value } else { nil } }.eraseToAnyPublisher()
    }

    public var leftMouseDownPublisher: AnyPublisher<ShortcutPoint, Never> {
        outputs.compactMap { if case let .leftMouseDown(value) = $0 { value } else { nil } }.eraseToAnyPublisher()
    }

    private func signal(_ output: ShortcutOutput) -> AnyPublisher<Void, Never> {
        outputs.filter { $0 == output }.map { _ in () }.eraseToAnyPublisher()
    }

    // MARK: Start and stop

    public func start() {
        if localMonitor == nil {
            let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .otherMouseDown]
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                MainActor.assumeIsolated { self?.handleLocalEvent(event) }
                return event
            }
        }
        guard eventTap == nil else { return }

        let context = ShortcutTapContext(monitor: self)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: ShortcutTapMasks.listenOnlyMask,
            callback: shortcutTapCallback,
            userInfo: Unmanaged.passUnretained(context).toOpaque()
        ) else {
            logger.error("Global push-to-talk: no event tap for modifiers and mouse")
            return
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            logger.error("Global push-to-talk: no run loop source for the event tap")
            CFMachPortInvalidate(tap)
            return
        }
        tapContext = context
        eventTap = tap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    public func stop() {
        engine.reset()
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        runLoopSource = nil
        if let eventTap { CFMachPortInvalidate(eventTap) }
        eventTap = nil
        tapContext = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        localMonitor = nil
    }

    // MARK: Event paths

    fileprivate func handleTapEvent(type: CGEventType, event: CGEvent) {
        if TapDisabledEventType.contains(type.rawValue) {
            if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
            return
        }
        guard event.getIntegerValueField(.eventSourceUserData) != syntheticEventTag,
              let kind = ShortcutEventKind(rawValue: type.rawValue)
        else { return }
        let location = kind.isMouseDown
            ? ShortcutPoint.appKit(fromQuartzX: event.location.x, y: event.location.y, firstScreenHeight: firstScreenHeight())
            : nil
        consume(ShortcutInputEvent(
            kind: kind,
            keyCode: UInt16(clamping: event.getIntegerValueField(.keyboardEventKeycode)),
            flags: ModifierMask(rawValue: UInt(truncatingIfNeeded: event.flags.rawValue)),
            location: location
        ))
    }

    private func handleLocalEvent(_ event: NSEvent) {
        if let cgEvent = event.cgEvent, cgEvent.getIntegerValueField(.eventSourceUserData) == syntheticEventTag { return }
        guard let kind = ShortcutEventKind(rawValue: UInt32(event.type.rawValue)) else { return }
        let location: ShortcutPoint? = kind.isMouseDown
            ? ShortcutPoint(x: NSEvent.mouseLocation.x, y: NSEvent.mouseLocation.y)
            : nil
        consume(ShortcutInputEvent(
            kind: kind,
            keyCode: kind.isMouseDown ? 0 : event.keyCode,
            flags: ModifierMask(rawValue: event.modifierFlags.rawValue),
            location: location
        ))
    }

    private func consume(_ event: ShortcutInputEvent) {
        let now = clock()
        let snapshot = event.kind == .flagsChanged ? activity() : ModifierTapActivitySnapshot()
        let outputs: [ShortcutOutput]
        if let recorder, recorder.isRecording {
            outputs = recorder.update { engine.handle(event, now: now, activity: snapshot, recorder: &$0) }
        } else {
            outputs = engine.handle(event, now: now, activity: snapshot)
        }
        outputs.forEach(outputSubject.send)
    }

    private func firstScreenHeight() -> Double {
        Double((NSScreen.screens.first ?? NSScreen.main)?.frame.height ?? 0)
    }
}

/// What the tap's C callback receives. It holds the monitor weakly, so a released monitor cannot be reached.
private final class ShortcutTapContext {
    weak var monitor: GlobalShortcutMonitor?
    init(monitor: GlobalShortcutMonitor) { self.monitor = monitor }
}

private let shortcutTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    if let userInfo {
        let context = Unmanaged<ShortcutTapContext>.fromOpaque(userInfo).takeUnretainedValue()
        MainActor.assumeIsolated { context.monitor?.handleTapEvent(type: type, event: event) }
    }
    return Unmanaged.passUnretained(event) // Listen-only: the event always passes unchanged.
}
