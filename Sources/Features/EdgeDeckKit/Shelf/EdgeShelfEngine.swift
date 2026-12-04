import CoreGraphics
import Foundation

/// The shelf's state machine without AppKit: pointer evaluation, open, focus, close, navigation, removal. The panel
/// controller feeds it pointer ticks and applies `ignoresMouseEvents`.
@MainActor
public final class EdgeShelfEngine {
    public static let statusTickInterval: TimeInterval = 20
    public static let warmUpInterval: TimeInterval = 5
    public static let openTravel: CGFloat = 8
    public static let scrollThreshold: CGFloat = 26
    public static let scrollLineMultiplier: CGFloat = 12
    public static let soundMinimumInterval: TimeInterval = 0.12
    public static let soundLead: TimeInterval = 0.03
    public static let soundVolume: Float = 0.2

    public let model: HelpiiEdgeShelfModel
    public private(set) var geometry = HelpiiEdgeShelfGeometry()
    public private(set) var ignoresMouseEvents = true

    public var onIgnoresMouseChanged: ((Bool) -> Void)?
    public var onWake: ((TimeInterval) -> Void)?
    public var onReevaluate: (() -> Void)?
    /// Current pointer in panel top-left coordinates, read by turns and opens that have no tick to take it from.
    public var pointer: () -> CGPoint

    private let notch: any EdgeShelfNotchState
    private let work: any EdgeShelfWork
    private let pins: HelpiiEdgeShelfPins
    private let sound: (any EdgeDeckSoundPlaying)?
    private let analytics: (any EdgeDeckAnalytics)?
    private let animator: any ShelfAnimating
    private let drawingSoundsEnabled: () -> Bool
    private let now: () -> TimeInterval

    public private(set) var leftAt: TimeInterval?
    public private(set) var railOpenedAtPointer: CGPoint?
    public private(set) var deckFocusKeyToRestore: String?
    public var isAutoPresentedWindowAwaitingVisit = false
    private var lastStatusTickAt: TimeInterval?
    private var lastSoundPrepareAt: TimeInterval?
    private var lastSwitchSoundAt: TimeInterval?
    private var scrollAccumulation: CGFloat = 0
    private var scrollStepTaken = false
    private var arcOpenedAt: TimeInterval?
    private var arcOpenedReason: String?
    private var arcOpenedWindowCount = 0

    public init(
        model: HelpiiEdgeShelfModel? = nil,
        notch: any EdgeShelfNotchState,
        work: any EdgeShelfWork,
        pins: HelpiiEdgeShelfPins,
        sound: (any EdgeDeckSoundPlaying)? = nil,
        analytics: (any EdgeDeckAnalytics)? = nil,
        animator: any ShelfAnimating,
        drawingSoundsEnabled: @escaping () -> Bool = { true },
        pointer: @escaping () -> CGPoint = { .zero },
        now: @escaping () -> TimeInterval = { Date().timeIntervalSinceReferenceDate }
    ) {
        self.model = model ?? HelpiiEdgeShelfModel()
        self.notch = notch
        self.work = work
        self.pins = pins
        self.sound = sound
        self.analytics = analytics
        self.animator = animator
        self.drawingSoundsEnabled = drawingSoundsEnabled
        self.pointer = pointer
        self.now = now
    }

    public var actions: HelpiiEdgeShelfActions {
        HelpiiEdgeShelfActions(
            framesChanged: { [weak self] in self?.setFrames($0) },
            togglePin: { [weak self] in self?.togglePin(key: $0) },
            openJob: { [weak self] in self?.openJob(key: $0) },
            pinJob: { [weak self] in self?.pinJob(key: $0) },
            dismissJob: { [weak self] in self?.dismissJob(key: $0) },
            openHome: { [weak self] in self?.work.openHome() },
            closeCard: { [weak self] in self?.closeCard() },
            removeFromDock: { [weak self] in self?.removeFromDock(key: $0) },
            showDeckWindow: { [weak self] in self?.showDeckWindow(index: $0, via: $1) }
        )
    }

    public func setFrames(_ frames: [String: CGRect]) {
        geometry = HelpiiEdgeShelfGeometry(frames: frames)
    }

    public func setGeometry(_ geometry: HelpiiEdgeShelfGeometry) {
        self.geometry = geometry
    }

    public var isPeekShowing: Bool {
        model.isNotchExpanded && notch.isTabHome && notch.isLiveEventAgentPeek
    }

    public var isComposing: Bool {
        model.composingSlug != nil || model.voiceFollowUpSlug != nil
    }

    private var metrics: TopArcScreenMetrics { model.topArcMetrics ?? .fallback }
    private var hasWindows: Bool { !model.items.isEmpty }
    private var notchHit: CGRect { TopArcLayout.notchHitRect(metrics) }

    // MARK: Pointer evaluation

    public func evaluate(pointer point: CGPoint, isPanelVisible: Bool = true) {
        guard isPanelVisible else { return }
        let time = now()
        if lastStatusTickAt.map({ time - $0 >= Self.statusTickInterval }) ?? true {
            if lastStatusTickAt != nil { model.statusTick += 1 }
            lastStatusTickAt = time
        }
        if deckFocusKeyToRestore != nil, !notch.isLiveEventAgentPeek { deckFocusKeyToRestore = nil }
        if model.isTourShowcase {
            if !model.isOpen, isPeekShowing, hasWindows { openArc(reason: ShelfReason.tourShowing, pointer: point) }
            setIgnoresMouse(true)
            return
        }
        if isComposing, model.hoveredSlug != nil {
            leftAt = nil
            applyHitTest(point)
            return
        }
        warmSoundIfNeeded(point, time: time)
        if isAutoPresentedWindowAwaitingVisit {
            if model.hoveredSlug == nil {
                isAutoPresentedWindowAwaitingVisit = false
            } else if !hitTest(point) {
                setIgnoresMouse(true)
                return
            } else {
                isAutoPresentedWindowAwaitingVisit = false
            }
        }
        decideOpenState(point, time: time)
        applyHitTest(point)
    }

    private func decideOpenState(_ point: CGPoint, time: TimeInterval) {
        if model.isOpen, !notch.isTabHome {
            close(keepArcOpen: false, animated: false, reason: ShelfReason.notchNotOnHome)
            return
        }
        if !model.isOpen, isPeekShowing, hasWindows {
            openArc(reason: ShelfReason.notchOpenOnHome, pointer: point)
        }
        if let origin = railOpenedAtPointer, hypot(point.x - origin.x, point.y - origin.y) > Self.openTravel {
            railOpenedAtPointer = nil
        }
        let hovered = model.hoveredSlug != nil
        if model.isOpen, hovered, geometry.cardFrame.contains(point) {
            leftAt = nil
            return
        }
        if model.isOpen, railOpenedAtPointer == nil, let key = geometry.faceKey(at: point) {
            leftAt = nil
            focusWindow(key: key, reason: ShelfReason.pointerOnWindow)
            return
        }
        if hovered, geometry.cardFrame.insetBy(dx: -18, dy: -18).contains(point) {
            leftAt = nil
            return
        }
        guard model.isOpen else { return }
        if geometry.railFrame.insetBy(dx: -10, dy: -10).contains(point)
            || TopArcLayout.topStrip(metrics).contains(point)
            || geometry.faceKey(at: point) != nil
            || notchHit.contains(point) {
            leftAt = nil
            return
        }
        if isPeekShowing, notch.isHeldOpen {
            guard hovered else {
                leftAt = nil
                return
            }
            if graceElapsed(time) {
                leftAt = nil
                close(keepArcOpen: true, animated: true, reason: ShelfReason.shrankBack)
            }
            return
        }
        if graceElapsed(time) {
            leftAt = nil
            close(keepArcOpen: false, animated: true, reason: ShelfReason.pointerLeft)
        }
    }

    /// 0.45 s when something is hovered, else 0.30 s. Asks to wake at the deadline.
    private func graceElapsed(_ time: TimeInterval) -> Bool {
        let grace: TimeInterval = model.hoveredSlug != nil ? 0.45 : 0.30
        let start = leftAt ?? time
        leftAt = start
        if time - start >= grace { return true }
        onWake?(start + grace + 0.001)
        return false
    }

    private func warmSoundIfNeeded(_ point: CGPoint, time: TimeInterval) {
        guard !model.isOpen, drawingSoundsEnabled() else { return }
        if let last = lastSoundPrepareAt, time - last <= Self.warmUpInterval { return }
        let zone = (metrics.notchSurface ?? TopArcLayout.fallbackNotchRect(metrics)).insetBy(dx: -60, dy: -30)
        guard zone.contains(point) else { return }
        lastSoundPrepareAt = time
        sound?.prepareDrawingSounds()
    }

    // MARK: Hit test

    public func hitTest(_ point: CGPoint) -> Bool {
        if model.hoveredSlug != nil, geometry.cardFrame.insetBy(dx: -2, dy: -2).contains(point) { return true }
        let onFace = geometry.faceKey(at: point) != nil
        // Returns false here: the panel sits above the notch, and the notch's own buttons must get this click.
        if let surface = model.topArcMetrics?.notchSurface, surface.contains(point), !onFace { return false }
        if !model.isOpen {
            return !model.isTabTucked && geometry.handleFrame.insetBy(dx: -4, dy: -4).contains(point)
        }
        return geometry.railFrame.insetBy(dx: -4, dy: -4).contains(point) || onFace
    }

    private func applyHitTest(_ point: CGPoint) { setIgnoresMouse(!hitTest(point)) }

    private func setIgnoresMouse(_ value: Bool) {
        guard value != ignoresMouseEvents else { return }
        ignoresMouseEvents = value
        onIgnoresMouseChanged?(value)
    }

    // MARK: Opening, focus, close

    public func openArc(reason: String, pointer point: CGPoint? = nil) {
        railOpenedAtPointer = point ?? pointer()
        arcOpenedAt = now()
        arcOpenedReason = reason
        arcOpenedWindowCount = model.items.count
        analytics?.record("open", ["reason": ShelfReason.slug(reason), "window_count": String(model.items.count)])
        if !model.isOpen {
            let restore = deckFocusKeyToRestore
            deckFocusKeyToRestore = nil
            if let restore, let index = model.items.firstIndex(where: { $0.key == restore }) {
                model.deckFocusIndex = index
            } else {
                model.deckFocusIndex = model.items.isEmpty ? nil : model.items.count - 1
            }
        }
        work.startRosterStore()
        work.refreshNotchFileIndex()
        playSwitchSound(key: "rail")
        animator.perform(.openAndFocus) {
            model.closesInstantly = false
            model.isOpen = true
        }
    }

    public func focusWindow(key: String, reason: String) {
        if model.hoveredSlug == key, model.isOpen { return }
        work.noteInteraction(key: key)
        playSwitchSound(key: key)
        if let previous = model.hoveredSlug { work.cleanUpComposing(key: previous) }
        let item = model.items.first { $0.key == key }
        if case .helpii(let slug)? = item?.subject { work.loadHelpii(slug: slug) }
        animator.perform(.openAndFocus) {
            model.isOpen = true
            if case .helpii(let slug)? = item?.subject {
                model.shownHelpiiSlug = slug
            } else {
                model.shownJobRailKey = key
            }
            model.hoveredSlug = key
        }
    }

    public func close(keepArcOpen: Bool, animated: Bool, reason: String, notifyNotch: Bool = false) {
        if !keepArcOpen {
            recordClose(reason: reason)
            railOpenedAtPointer = nil
            leftAt = nil
        }
        if let hovered = model.hoveredSlug { work.cleanUpComposing(key: hovered) }
        animator.perform(animated ? .close : .disabled) {
            if !keepArcOpen {
                model.closesInstantly = !animated
                model.isOpen = false
            }
            model.hoveredSlug = nil
        }
        if notifyNotch { notch.shelfDidClose(reason: reason) }
        if !keepArcOpen { pins.dockDidClose() }
    }

    private func recordClose(reason: String) {
        guard let opened = arcOpenedAt, model.isOpen else { return }
        arcOpenedAt = nil
        let seconds = now() - opened
        guard seconds >= 3 else { return }
        analytics?.record("closed", [
            "reason": ShelfReason.slug(reason),
            "opened_reason": ShelfReason.slug(arcOpenedReason ?? ""),
            "window_count": String(arcOpenedWindowCount),
            "open_seconds": String((seconds * 10).rounded() / 10),
        ])
    }

    /// Do not call it from the app unless a live path is established; a finishing job does not open the fan.
    @discardableResult
    public func autoPresent(key: String, isRunning: Bool = true, pointer point: CGPoint) -> Bool {
        guard isRunning, !model.isTabTucked, model.items.contains(where: { $0.key == key }) else { return false }
        if let hovered = model.hoveredSlug, hovered != key, hitTest(point) || isComposing { return false }
        animator.perform(.autoPresent) {
            focusWindow(key: key, reason: ShelfReason.autoPresented)
        }
        isAutoPresentedWindowAwaitingVisit = true
        onReevaluate?()
        return true
    }

    // MARK: Navigation

    /// Returns whether the key is consumed.
    public func handleArrowKey(step: Int) -> Bool {
        guard model.topArcMetrics != nil, model.topArcMetrics != .fallback,
              model.isOpen, isPeekShowing, model.items.count >= 2 else { return false }
        let front = model.frontIndex
        let target = max(0, min(model.items.count - 1, front + step))
        if target != front { turnDeck(to: target, via: "arrow_key") }
        return true
    }

    public struct ScrollInput: Equatable, Sendable {
        public var deltaX: CGFloat
        public var deltaY: CGFloat
        public var hasPreciseDeltas: Bool
        public var hasBegan: Bool
        public var hasPhase: Bool
        public var isMomentum: Bool
        public init(deltaX: CGFloat = 0, deltaY: CGFloat = 0, hasPreciseDeltas: Bool = false, hasBegan: Bool = false, hasPhase: Bool = false, isMomentum: Bool = false) {
            self.deltaX = deltaX
            self.deltaY = deltaY
            self.hasPreciseDeltas = hasPreciseDeltas
            self.hasBegan = hasBegan
            self.hasPhase = hasPhase
            self.isMomentum = isMomentum
        }
    }

    /// Returns true when the event is swallowed.
    public func handleScroll(_ event: ScrollInput, pointer point: CGPoint) -> Bool {
        guard model.isOpen, !isComposing else { return false }
        let onRail = geometry.railFrame.insetBy(dx: -10, dy: -10).contains(point)
        let onCard = model.hoveredSlug != nil && geometry.cardFrame.contains(point)
        guard onRail || onCard else { return false }
        if event.isMomentum { return true }
        let dominant = abs(event.deltaX) > abs(event.deltaY) ? event.deltaX : event.deltaY
        let delta = dominant * (event.hasPreciseDeltas ? 1 : Self.scrollLineMultiplier)
        if event.hasBegan {
            scrollAccumulation = 0
            scrollStepTaken = false
        }
        scrollAccumulation += delta
        guard abs(scrollAccumulation) >= Self.scrollThreshold else { return true }
        if scrollStepTaken, event.hasPhase { return true }
        let step = scrollAccumulation > 0 ? -1 : 1
        scrollAccumulation = 0
        scrollStepTaken = event.hasPhase
        let front = model.frontIndex
        let target = max(0, min(model.items.count - 1, front + step))
        if target != front { turnDeck(to: target, via: "scroll") }
        return true
    }

    public func turnDeck(to index: Int, via: String) {
        railOpenedAtPointer = pointer()
        if model.hoveredSlug != nil {
            close(keepArcOpen: true, animated: true, reason: ShelfReason.shrankBack)
        }
        let previous = model.frontIndex
        model.deckFocusIndex = index
        if previous != index, model.items.indices.contains(index) {
            analytics?.record("deck_turned", [
                "via": via,
                "direction": index < previous ? "left" : "right",
                "steps": String(abs(index - previous)),
                "window_count": String(model.items.count),
                "window_kind": model.items[index].subject.windowKind,
            ])
        }
        playSwitchSound(key: "deck-\(index)")
        if model.items.indices.contains(index) {
            focusWindow(key: model.items[index].key, reason: ShelfReason.deckTurned)
        }
    }

    public func showDeckWindow(index: Int, via: String) {
        guard !model.items.isEmpty else { return }
        let target = max(0, min(model.items.count - 1, index))
        if target == model.frontIndex, model.hoveredSlug == nil { return }
        railOpenedAtPointer = pointer()
        turnDeck(to: target, via: via)
    }

    private func playSwitchSound(key: String) {
        guard drawingSoundsEnabled(), key != model.hoveredSlug else { return }
        let time = now()
        if let last = lastSwitchSoundAt, time - last < Self.soundMinimumInterval { return }
        lastSwitchSoundAt = time
        sound?.scheduleDrawingClip("gel-pop", after: Self.soundLead, volume: Self.soundVolume)
    }

    // MARK: Pin, remove, dismiss

    public func setItems(_ items: [DeckItem]) {
        model.items = items
    }

    private func slug(of key: String) -> String? {
        key.hasPrefix("helpii:") ? String(key.dropFirst(7)) : nil
    }

    private func jobID(of key: String) -> String? {
        key.hasPrefix("job:") ? String(key.dropFirst(4)) : nil
    }

    /// The action takes a slug or a key.
    public func togglePin(key: String) {
        pins.togglePin(slug(of: key) ?? key, isDockOpen: model.isOpen)
        setItems(work.rebuildItems())
    }

    public func pinJob(key: String) {
        let id = jobID(of: key) ?? key
        work.pinJob(id: id)
        analytics?.record("pinned", ["job_id": id])
        setItems(work.rebuildItems())
    }

    public func openJob(key: String) {
        close(keepArcOpen: false, animated: false, reason: ShelfReason.jobOpened)
        let id = jobID(of: key) ?? key
        work.openJobInChat(id: id)
        analytics?.record("opened_in_chat", ["job_id": id])
    }

    public func dismissJob(key: String) {
        let id = jobID(of: key) ?? key
        let railKey = "job:\(id)"
        if model.hoveredSlug == railKey || model.hoveredSlug == key {
            close(keepArcOpen: false, animated: false, reason: ShelfReason.jobDismissed)
        }
        work.dismissJob(id: id)
        analytics?.record("dismissed", ["job_id": id])
        setItems(work.rebuildItems())
    }

    public func closeCard() {
        if let hovered = model.hoveredSlug { work.markHandled(key: hovered) }
        close(keepArcOpen: false, animated: false, reason: ShelfReason.redButton)
    }

    /// Next item, else previous, else none.
    public func neighbor(of key: String) -> String? {
        guard let index = model.items.firstIndex(where: { $0.key == key }) else { return nil }
        if index + 1 < model.items.count { return model.items[index + 1].key }
        return index > 0 ? model.items[index - 1].key : nil
    }

    public func removeFromDock(key: String) {
        if let slug = slug(of: key), pins.isPinned(slug) {
            work.markHandled(key: key)
            close(keepArcOpen: false, animated: false, reason: ShelfReason.pinnedRedButton)
            return
        }
        analytics?.record("removed_from_dock", ["stops_work": model.items.first { $0.key == key }?.state == .writing ? "true" : "false"])
        let next = neighbor(of: key)
        if model.hoveredSlug == key { model.hoveredSlug = nil }
        animator.perform(.removal) {
            removeUnderlying(key: key)
            setItems(work.rebuildItems())
        }
        if let next, model.items.contains(where: { $0.key == next }) {
            focusWindow(key: next, reason: ShelfReason.besideRemoved)
        } else {
            close(keepArcOpen: false, animated: true, reason: ShelfReason.lastRemoved)
        }
    }

    /// A job key always; otherwise unless pinned. Keys that are neither job nor Helpii are refused here; the sidebar
    /// never offers them (its main row passes false).
    public func isMovableToEarlier(key: String) -> Bool {
        if jobID(of: key) != nil { return true }
        guard let slug = slug(of: key) else { return false }
        return !pins.isPinned(slug)
    }

    /// The Home sidebar's row `xmark`. The dock's own removal without its close or neighbour focus: a hovered window
    /// that is the one moved loses its hover.
    public func moveToEarlier(key: String) {
        guard isMovableToEarlier(key: key) else { return }
        if model.hoveredSlug == key { model.hoveredSlug = nil }
        removeUnderlying(key: key)
        setItems(work.rebuildItems())
    }

    private func removeUnderlying(key: String) {
        if let slug = slug(of: key) {
            work.stopHelpii(slug: slug)
            pins.removeFromDocked(slug)
            model.closedFromDockAt[slug] = Date(timeIntervalSinceReferenceDate: now())
        } else if let id = jobID(of: key) {
            work.dismissJob(id: id)
        }
    }

    public func notchTabChanged(name: String) {
        guard !notch.isTabHome, model.isOpen else { return }
        deckFocusKeyToRestore = currentWindowKey
        close(keepArcOpen: false, animated: false, reason: ShelfReason.tabPrefix + name)
    }

    /// Hovered, else the front.
    public var currentWindowKey: String? {
        if let hovered = model.hoveredSlug { return hovered }
        return model.items.indices.contains(model.frontIndex) ? model.items[model.frontIndex].key : nil
    }

    public func setTucked(_ tucked: Bool) {
        guard tucked != model.isTabTucked else { return }
        animator.perform(.tuck) { model.isTabTucked = tucked }
    }

    /// The hide path's model part.
    public func panelHidden(reason: String) {
        if model.isOpen { recordClose(reason: "panel hidden: \(reason)") }
        model.composingSlug = nil
        model.voiceFollowUpSlug = nil
        if model.isOpen { model.isOpen = false }
        if model.hoveredSlug != nil { model.hoveredSlug = nil }
        leftAt = nil
    }
}

/// The Home window's sidebar asking the dock to move a conversation to Earlier. Here the window and the dock live in
/// slices that can't see each other, so the request goes by notification, posted and handled on the main thread. The
/// dock marks the receipt so the poster can tell whether a dock took it.
public enum EdgeShelfRequest {
    public static let moveToEarlier = Notification.Name("heyhelpii.edgeShelf.moveToEarlier")
    public static let keyInfo = "key"
    public static let receiptInfo = "receipt"

    public final class Receipt {
        public var handled = false
        public init() {}
    }
}
