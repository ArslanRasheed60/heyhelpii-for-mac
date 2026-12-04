import QuartzCore
import AppKit
import HelpiiSound
import CursorMotionKit
import EdgeDeckKit
import Foundation
import JobsKit
import NotchCore
import AppCore
import SwiftUI

/// Work's card data. Work's `edgeShelfWork` conforms when it can; JobsKit stays out of this feature (interface added here, shell connects).
@MainActor
public protocol EdgeCardProviding: AnyObject {
    func cardContent(for item: DeckItem) -> HelpiiArcCardContent
    func prewarm(item: DeckItem) async
    func renderNoteImages(scale: CGFloat) async
    /// The paper on a card that has a note. `HelpiiInkTopOfNote`.
    func noteFace(for content: HelpiiArcCardContent) -> AnyView?
}

public extension EdgeCardProviding {
    func noteFace(for content: HelpiiArcCardContent) -> AnyView? { nil }
}

/// `EdgeDeckSoundPlaying` over `SurfaceSoundPlaying`.
@MainActor
final class EdgeDeckSound: EdgeDeckSoundPlaying {
    private let sound: any SurfaceSoundPlaying

    init(sound: any SurfaceSoundPlaying) { self.sound = sound }

    func playChime(_ chime: EdgeDeckChime, volume: Float) {
        let mapped: Chime
        switch chime {
        case .skillUp: mapped = .skillUp
        case .skillDown: mapped = .skillDown
        case .agentLaunch: mapped = .agentLaunch
        case .textSend: mapped = .textSend
        case .textOpen: mapped = .textOpen
        }
        sound.play(mapped, volume: volume)
    }

    func prepareDrawingSounds() { sound.prepareDrawingSounds() }

    func scheduleDrawingClip(_ name: String, after delay: TimeInterval, volume: Float) {
        // The one clip the kit schedules is gel-pop at 0.03, 0.2, which is the catalog's edge shelf cue.
        if name == "gel-pop" { sound.playGelPop() }
    }
}

/// Forwards to `features.work?.edgeShelfWork`, read when acting. Nil means Work is not ready, so the deck stays empty.
@MainActor
final class LateBoundEdgeShelfWork: EdgeShelfWork {
    private let features: FeatureRegistry

    init(features: FeatureRegistry) { self.features = features }

    private var work: (any EdgeShelfWork)? { features.work?.edgeShelfWork }

    func noteInteraction(key: String) { work?.noteInteraction(key: key) }
    func loadHelpii(slug: String) { work?.loadHelpii(slug: slug) }
    func startRosterStore() { work?.startRosterStore() }
    func refreshNotchFileIndex() { work?.refreshNotchFileIndex() }
    func cleanUpComposing(key: String) { work?.cleanUpComposing(key: key) }
    func markHandled(key: String) { work?.markHandled(key: key) }
    func stopHelpii(slug: String) { work?.stopHelpii(slug: slug) }
    func dismissJob(id: String) { work?.dismissJob(id: id) }
    func openJobInChat(id: String) { work?.openJobInChat(id: id) }
    func pinJob(id: String) { work?.pinJob(id: id) }
    func openHome() { work?.openHome() }
    func rebuildItems() -> [DeckItem] { work?.rebuildItems() ?? [] }
}

/// `EdgeShelfPointerDriving` over `HelpiiPointerEvaluationDriver`.
@MainActor
final class EdgeShelfDriver: EdgeShelfPointerDriving {
    private var driver: HelpiiPointerEvaluationDriver?
    private let source: PointerEventSource
    private let scheduler: any CursorScheduling
    var evaluation: () -> Void = {}

    init(source: PointerEventSource, scheduler: any CursorScheduling) {
        self.source = source
        self.scheduler = scheduler
    }

    func start() {
        if driver == nil {
            driver = HelpiiPointerEvaluationDriver(
                source: source, scheduler: scheduler, maximumPointerRateHz: HelpiiEdgeShelfController.driverRateHz,
                slowCheckIntervalSeconds: HelpiiEdgeShelfController.driverSlowInterval, evaluation: { [weak self] in self?.evaluation() })
        }
        driver?.start()
    }

    func stop() { driver?.stop() }
    func requestEvaluation() { driver?.requestEvaluation() }
    func requestEvaluation(atTime time: TimeInterval) { driver?.setDeadline(time) }
}

/// The edge deck: engine, controller, flights and card actions.
@MainActor
public final class EdgeDeckCoordinator {
    public let engine: EdgeShelfEngine
    public let pins: HelpiiEdgeShelfPins
    /// Set by the shell: the red button clears the notch's card for that key.
    public var onCardStopped: ((String) -> Void)? {
        get { host.onCardStopped }
        set { host.onCardStopped = newValue }
    }
    /// Set by the shell: the arc copy of the voice pill (`NotchVoicePill`, `.arc`), drawn at the top of the deck's panel.
    public var voicePill: (() -> AnyView)? {
        get { host.voicePillView }
        set { host.voicePillView = newValue }
    }
    public let flightPlayer: CodexLaunchFlightLayerPlayer
    public private(set) lazy var controller: HelpiiEdgeShelfController = {
        let controller = HelpiiEdgeShelfController(engine: engine, driver: driver, host: host)
        driver.evaluation = { [weak controller] in controller?.evaluate() }
        return controller
    }()

    let work: LateBoundEdgeShelfWork
    private let driver: EdgeShelfDriver
    private let host: EdgeDeckHost
    private let flightHost: any LaunchFlightPanelHosting
    public let thumbnails = SurfacesFileThumbnails()
    public var cardProvider: EdgeCardProviding? {
        get { host.cardProvider }
        set { host.cardProvider = newValue }
    }
    public var lateActions: EdgeDeckLateActions {
        get { host.late }
        set { host.late = newValue }
    }
    private let environment: AppContext
    /// Held for the composition's life, as the app holds the composition; the block does nothing once `self` is gone.
    private var moveToEarlierObserver: NSObjectProtocol?

    init(
        environment: AppContext, platform: SurfacesPlatform, notch: any EdgeShelfNotchState, pointerSource: PointerEventSource,
        flightHost: (any LaunchFlightPanelHosting)?, isYielding: @escaping () -> Bool, notchScreen: @escaping () -> NSScreen?,
        areVisualsSuppressed: @escaping () -> Bool
    ) {
        self.environment = environment
        let sound = EdgeDeckSound(sound: platform.sound)
        work = LateBoundEdgeShelfWork(features: environment.features)
        pins = HelpiiEdgeShelfPins(defaults: environment.defaults, sound: sound)
        engine = EdgeShelfEngine(
            notch: notch, work: work, pins: pins, sound: sound, analytics: environment.surfaceTelemetry, animator: SwiftUIShelfAnimator(),
            drawingSoundsEnabled: { [defaults = environment.defaults] in
                defaults.object(forKey: SharedPreferenceKey.drawingSounds) == nil || defaults.bool(forKey: SharedPreferenceKey.drawingSounds)
            },
            pointer: platform.mouseLocation)
        driver = EdgeShelfDriver(source: pointerSource, scheduler: platform.scheduler)
        host = EdgeDeckHost(
            environment: environment, sound: platform.sound, isYielding: isYielding, notchScreen: notchScreen,
            areVisualsSuppressed: areVisualsSuppressed)
        let capture = environment.capture
        let realFlightHost = flightHost ?? LaunchFlightPanelHost(isYieldingToSystemPicker: isYielding, applyCapturePolicy: { capture.excludeFromOwnCapture($0) })
        self.flightHost = realFlightHost
        flightPlayer = CodexLaunchFlightLayerPlayer(host: realFlightHost, sound: sound)
        // The Home sidebar's row `xmark`. Only this environment's window: the features object scopes it.
        moveToEarlierObserver = NotificationCenter.default.addObserver(forName: EdgeShelfRequest.moveToEarlier, object: environment.features, queue: nil) { [weak self] note in
            guard let key = note.userInfo?[EdgeShelfRequest.keyInfo] as? String else { return }
            let receipt = note.userInfo?[EdgeShelfRequest.receiptInfo] as? EdgeShelfRequest.Receipt
            MainActor.assumeIsolated {
                guard let self else { return }
                self.engine.moveToEarlier(key: key)
                receipt?.handled = true
            }
        }
    }


    /// A job or Helpii changed: re-read membership, then the controller's 250 ms debounce.
    public func membershipChanged() {
        engine.setItems(work.rebuildItems())
        controller.membershipDidChange()
    }

    /// At task creation, not on status change.
    public func playLaunchFlight(start: CGPoint, end: CGPoint, screenFrame: CGRect, color: CGColor) {
        flightPlayer.play(LaunchFlight(start: start, end: end, screenFrame: screenFrame), color: color, playsSound: true)
    }

    public func cardActions(for item: DeckItem) -> ArcCardActions { host.cardActions(for: item) }

    /// What a card shows, as the deck builds it: Work's content on its key's paper.
    public func cardContent(for item: DeckItem) -> HelpiiArcCardContent { host.cardContent(for: item) }

    /// The tap `EdgeDeckArrowKey.consume` calls, for the Companion's event tap.
    public func handleArrowKey(step: Int) -> Bool { engine.handleArrowKey(step: step) }
}

@MainActor
final class EdgeDeckHost: EdgeShelfControllerHost {
    private let environment: AppContext
    private let sound: any SurfaceSoundPlaying
    private let isYielding: () -> Bool
    private let notchScreenRead: () -> NSScreen?
    private let suppressed: () -> Bool

    init(
        environment: AppContext, sound: any SurfaceSoundPlaying, isYielding: @escaping () -> Bool, notchScreen: @escaping () -> NSScreen?,
        areVisualsSuppressed: @escaping () -> Bool
    ) {
        self.environment = environment
        self.sound = sound
        self.isYielding = isYielding
        notchScreenRead = notchScreen
        suppressed = areVisualsSuppressed
    }

    var isSetupDone: Bool { environment.defaults.bool(forKey: SharedPreferenceKey.onboardingCompleted) }
    var areVisualsSuppressed: Bool { suppressed() }
    var isYieldingToSystemPicker: Bool { isYielding() }
    var notchScreen: NSScreen? { notchScreenRead() }
    func applyCapturePolicy(_ window: NSWindow) { environment.capture.excludeFromOwnCapture(window) }
    func releaseNotchOccupancy() {}
    func frontCardSizeDidChange(_ size: CGSize) {
        NotificationCenter.default.post(name: Notification.Name(NotchNotificationName.topArcFrontCardSizeChanged), object: nil, userInfo: ["size": size])
    }

    /// Set by the shell, or Work's `edgeShelfWork` when it conforms.
    weak var cardProvider: EdgeCardProviding?
    var onCardStopped: ((String) -> Void)?
    var voicePillView: (() -> AnyView)?
    func voicePill() -> AnyView? { voicePillView?() }
    private var lastFileCue: CFTimeInterval = -.infinity

    static func mayPlayFileCue(now: CFTimeInterval, last: inout CFTimeInterval) -> Bool {
        guard now - last > 0.45 else { return false }
        last = now
        return true
    }
    var late = EdgeDeckLateActions()
    private var cards: EdgeCardProviding? { cardProvider ?? environment.features.work?.edgeShelfWork as? EdgeCardProviding }

    /// One paper per conversation key, the same store the Home sidebar reads.
    private(set) lazy var paperStocks = HelpiiPaperStockAssignments(defaults: environment.defaults)

    func cardContent(for item: DeckItem) -> HelpiiArcCardContent {
        // Work's provider is not attached: a title-only card so nothing fabricates job state.
        var content = cards?.cardContent(for: item) ?? HelpiiArcCardContent(railKey: item.railID, title: item.title, state: .working)
        content.paper = ArcCardPaper(stock: paperStocks.stock(forKey: item.key))
        return content
    }

    func cardActions(for item: DeckItem) -> ArcCardActions {
        var actions = ArcCardActions()
        let features = environment.features
        let jobID: String?
        if case .job(let id, _) = item.subject { jobID = id } else { jobID = nil }
        let sound = sound
        actions.expand = {
            if let jobID { features.work?.markSeen(jobID: jobID) }
            features.work?.openHomeWindow(key: item.key)
        }
        actions.stop = { [weak self] in
            // That key's update card goes first.
            self?.onCardStopped?(item.key)
            if let jobID { features.work?.edgeShelfWork.markHandled(key: "job:\(jobID)") }
            if case .helpii(let slug) = item.subject { features.work?.edgeShelfWork.stopHelpii(slug: slug) }
        }
        actions.openFile = { file in
            if let jobID { features.work?.markSeen(jobID: jobID) }
            let url = file.isLink ? URL(string: file.path) : URL(fileURLWithPath: file.path)
            if let url { NSWorkspace.shared.open(url) }
        }
        actions.fileCardsArrived = { [weak self] in
            guard let self, Self.mayPlayFileCue(now: CACurrentMediaTime(), last: &self.lastFileCue) else { return }
            sound.playClip(named: "paper-place", volume: 0.14)
        }
        actions.fullReport = {
            if let jobID { features.work?.markSeen(jobID: jobID) }
            features.work?.openHomeWindow(key: item.key)
        }
        actions.chooseAnswer = { choice, note in
            sound.play(.textSend, volume: 0.2)
            guard let jobID else { return }
            features.work?.followUp(jobID: jobID, text: HelpiiAnswer.choiceFollowUp(answer: choice, file: note))
            features.work?.markSeen(jobID: jobID)
        }
        actions.copyDraft = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            sound.play(.textSend, volume: 0.2)
            if let jobID { features.work?.markSeen(jobID: jobID) }
        }
        actions.voiceFollowUp = { began in
            if began {
                sound.play(.textOpen, volume: 0.35)
                features.companion?.beginVoiceCapture(source: .inlineAgentFollowUp)
            } else {
                features.companion?.endVoiceCapture()
            }
        }
        applyLateActions(&actions, item: item, jobID: jobID, late: late, features: features, sound: sound)
        return actions
    }

    func noteFace(for content: HelpiiArcCardContent) -> AnyView? { cards?.noteFace(for: content) }
    func prewarm(item: DeckItem) async { await cards?.prewarm(item: item) }
    func renderNoteImages(scale: CGFloat) async { await cards?.renderNoteImages(scale: scale) }
}
