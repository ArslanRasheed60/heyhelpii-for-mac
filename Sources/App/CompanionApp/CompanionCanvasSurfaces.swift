import os
import AppKit
import HelpiiModel
import HelpiiSound
import CoreGraphics
import Drawing3DStage
import DrawingHost
import DrawingMarks
import DrawingRender
import Foundation
import ImageIO
import AppCore
import VoiceKit

/// One button panel as this feature uses it. Live is `ActionButtonPanel`.
@MainActor public protocol CompanionButtonPanel: RidingPanel {
    var markIndex: Int? { get }
    var isCoveredByNotch: Bool { get set }
    var isHiddenForFullScreenCard: Bool { get set }
    var isRetired: Bool { get }
    /// `isLink`, `isAsk`, `isFinishedAsk` of `ScreenDrawingActionButtonPanel`.
    var isLink: Bool { get }
    var isAsk: Bool { get }
    var isFinishedAsk: Bool { get }
    func show(above canvas: NSWindow?)
    func tearDown()
}

extension CompanionButtonPanel {
    public var isLink: Bool { false }
    public var isAsk: Bool { false }
    public var isFinishedAsk: Bool { false }
}

extension ActionButtonPanel: CompanionButtonPanel {
    public var markIndex: Int? { mark }
    public var isFinishedAsk: Bool { model.state.isFinishedAsk }
}

/// A figure's click panel, as far as teardown goes. Live is `FigureStageHandle`.
@MainActor public protocol CompanionFigureHandle: AnyObject {
    func tearDown()
}

extension FigureStageHandle: CompanionFigureHandle {}

/// The card handle panels. Live is `CardDragHandles`.
@MainActor public protocol CompanionCardHandles: AnyObject {
    var buttonsRidingCard: (DraggableCard) -> [any RidingPanel] { get set }
    func update(cards: [DraggableCard], mapping: CanvasScreenMapping)
    func tearDown()
}

extension CardDragHandles: CompanionCardHandles {}

/// Builds the panels. A factory so tests never create an AppKit panel.
@MainActor public struct CompanionCanvasSurfaceFactory {
    public var makeButton: @MainActor (ActionButton, Int?, CGRect, CanvasScreenMapping, Double, NSWindow?, any ActionButtonServices, any RenderScheduler) -> any CompanionButtonPanel
    public var makeHandles: @MainActor (CardHandleServices, (any CardDragPainting)?, NSWindow?, any RenderScheduler) -> any CompanionCardHandles
    public var makeFigureHandle: @MainActor (FigureStageHost, CGRect, CGFloat, NSWindow?) -> AnyObject?
    /// A button's real panel size in points. A closure since measuring builds a hosting view. The default is its
    /// no-layout branch.
    public var measureButton: @MainActor (ActionButton) -> CGSize

    public init(
        makeButton: @escaping @MainActor (ActionButton, Int?, CGRect, CanvasScreenMapping, Double, NSWindow?, any ActionButtonServices, any RenderScheduler) -> any CompanionButtonPanel,
        makeHandles: @escaping @MainActor (CardHandleServices, (any CardDragPainting)?, NSWindow?, any RenderScheduler) -> any CompanionCardHandles,
        makeFigureHandle: @escaping @MainActor (FigureStageHost, CGRect, CGFloat, NSWindow?) -> AnyObject?,
        measureButton: @escaping @MainActor (ActionButton) -> CGSize = { ActionButtonLayout.panelSize(fitting: .zero, titleCount: $0.title.count) }
    ) {
        self.measureButton = measureButton
        self.makeButton = makeButton
        self.makeHandles = makeHandles
        self.makeFigureHandle = makeFigureHandle
    }

    public static let live = CompanionCanvasSurfaceFactory(
        makeButton: { button, mark, box, mapping, ppu, window, services, scheduler in
            ActionButtonPanel(button: button, mark: mark, box: box, mapping: mapping, pointsPerUnit: ppu, canvasWindow: window, services: services, scheduler: scheduler)
        },
        makeHandles: { services, painter, window, scheduler in
            CardDragHandles(services: services, painter: painter, canvasWindow: window, scheduler: scheduler)
        },
        makeFigureHandle: { host, frame, ppu, window in
            FigureStageHandle(host: host, displayFrame: frame, pointsPerUnit: ppu, canvasWindow: window)
        },
        measureButton: { ActionButtonPanel.measuredSize(of: $0) })
}

enum DrawingFlowLog {
    static let logger = Logger(subsystem: "com.devfamz.helpii", category: "Drawing")
}

@MainActor public final class CompanionCanvasSurfaces: CanvasSurfaces, ActionButtonServices {
    nonisolated static let zoomSideMargin = 64.0
    nonisolated static let zoomTopMargin = 72.0
    nonisolated static let zoomLimit = 3.0
    nonisolated static let pinAfterZoomDelay = 0.45
    nonisolated static let clearAfterLastCardDelay = 0.55

    private weak var owner: CompanionFeature?
    private let factory: CompanionCanvasSurfaceFactory
    private(set) var buttons: [any CompanionButtonPanel] = []
    private var handles: (any CompanionCardHandles)?
    private var figureHandles: [ObjectIdentifier: AnyObject] = [:]
    private var stageWords: [ObjectIdentifier: CompanionStageWords] = [:]
    private var notchObserver: NSObjectProtocol?
    private(set) var zoomedCardMarks: [Int]?
    private(set) var lastLog: String?
    /// Cards on the edge of the screen. Live panel set by the system.
    public private(set) var pinnedCards = PinnedCardStack()
    public var pinnedCardPresenter: (any PinnedCardPresenting)?
    /// Set by the shell: `ProactiveKit` starts a suggestion's job, true when it started. Nil means the button does
    /// nothing.
    public var startSuggestion: ((UUID) -> Bool)?
    /// The titles of the drawing's card and open buttons, for the notes after a press.
    private var suggestionButtonTitles: [UUID: String] = [:]
    private var openButtonTitles: [String: String] = [:]
    /// The bridge forwards to surfaces other features own.
    weak var effects: (any CompanionSurfaceEffects)?

    init(owner: CompanionFeature, factory: CompanionCanvasSurfaceFactory) {
        self.owner = owner
        self.factory = factory
        notchObserver = NotificationCenter.default.addObserver(forName: Notification.Name("helpiiNotchVisibleSurfacesDidChange"), object: nil, queue: .main) { [weak self] note in
            let surfaces = note.userInfo?["surfaces"] as? [CGRect]
            MainActor.assumeIsolated { self?.notchSurfacesChanged(surfaces: surfaces ?? []) }
        }
    }

    deinit {
        if let notchObserver { NotificationCenter.default.removeObserver(notchObserver) }
    }

    // MARK: Buttons

    /// A button's beat was heard: it goes up when its beat is painted, as `buttonReady` says.
    func buttonHeard(mark index: Int, beat: Int, payload: String?) {
        guard let owner else { return }
        guard let payload, let data = payload.data(using: .utf8), let button = ActionButton(payload: data, suggestionCards: owner.suggestionCards),
            let box = owner.engine?.mark(at: index)?.box
        else {
            log("button in beat \(beat + 1) skipped: unreadable \(payload?.prefix(80) ?? "")")
            return
        }
        if case .startSuggestion(let id) = button.action { suggestionButtonTitles[id] = button.title }
        if case .open(let url) = button.action { openButtonTitles[url.absoluteString] = button.title }
        log("button in beat \(beat + 1): \(button.title)")
        owner.canvas.registerWaitingButton(mark: index) { [weak self] in
            self?.showButton(button, mark: index, box: box)
        }
    }

    /// The canvas gates. Nil when it can show; a live drawing is what the mapping reads.
    private func notShownReason() -> String? {
        guard let owner, owner.engine != nil else { return "no canvas" }
        guard owner.panel.isVisible else { return "canvas hidden" }
        return owner.canvas.liveDrawing == nil ? "no drawing" : nil
    }

    /// Non-link: real size centred on the mark's box, beside an ask button on its row, then clear of the words and of
    /// open panels.
    private func showButton(_ button: ActionButton, mark index: Int, box: Box) {
        if let reason = notShownReason() {
            log("button \"\(button.title)\" not shown: \(reason)")
            return
        }
        guard let owner, let engine = owner.engine, let mapping = mapping() else { return }
        for panel in buttons where panel.isFinishedAsk { panel.tearDown() }
        buttons.removeAll { $0.isFinishedAsk || $0.isRetired }
        let ppu = owner.painter?.metrics.pointsPerUnit ?? 1
        let wanted = ButtonPlacement.centred(size: factory.measureButton(button), on: box, pointsPerUnit: ppu)
        let rect: (any CompanionButtonPanel) -> Box = { ButtonPlacement.canvasBox($0.passThroughRect, display: mapping.displayFrame, pointsPerUnit: ppu) }
        let onRow = button.action.isAsk ? ButtonPlacement.besideRow(wanted, asks: buttons.filter(\.isAsk).map(rect), displayWidth: mapping.displayFrame.width, pointsPerUnit: ppu) : wanted
        if onRow != wanted { log("button \"\(button.title)\" shifted next to the button on its row by \(Int(onRow.x - wanted.x)) units") }
        let avoid = buttons.filter { !$0.isLink }.map(rect)
        let spot = engine.buttonSpot(box: onRow, gap: ButtonPlacement.gapPoints / ppu, avoid: avoid) ?? onRow
        if spot != onRow { log("button \"\(button.title)\" shifted away from the drawing's words by \(Int(spot.x - onRow.x)), \(Int(spot.y - onRow.y)) units") }
        let frame = CGRect(x: spot.x, y: spot.y, width: spot.w, height: spot.h)
        let panel = factory.makeButton(button, index, frame, mapping, ppu, owner.panel.nsWindow, self, owner.system.renderScheduler)
        buttons.append(panel)
        panel.show(above: owner.panel.nsWindow)
        owner.soundDirector?.realButtonAppeared()
    }

    /// A text link's words were heard.
    func linkHeard(mark index: Int, url: URL) {
        owner?.canvas.registerWaitingButton(mark: index) { [weak self] in self?.showLink(mark: index, url: url) }
    }

    private func showLink(mark index: Int, url: URL) {
        let title = url.host ?? url.absoluteString
        if let reason = notShownReason() {
            log("button \"\(title)\" not shown: \(reason)")
            return
        }
        guard let owner, let engine = owner.engine, let mapping = mapping() else { return }
        // More than 1 unit each way, else the area would be nothing to click.
        guard let rect = engine.drawnBox(at: index), rect.width > 1, rect.height > 1 else {
            log("link inactive: its words weren't drawn")
            return
        }
        let ppu = owner.painter?.metrics.pointsPerUnit ?? 1
        // Builds `.link(URL)` from the URL host and address. No sound: the area is invisible.
        let panel = factory.makeButton(ActionButton(title: title, action: .link(url)), index, rect, mapping, ppu, owner.panel.nsWindow, self, owner.system.renderScheduler)
        buttons.append(panel)
        panel.show(above: owner.panel.nsWindow)
    }

    public func perform(_ action: ActionButton.Action) {
        guard let owner else { return }
        switch action {
        case .open(let url):
            // The model is told which button opened which page.
            let title = openButtonTitles[url.absoluteString] ?? ""
            Task { [weak owner] in
                guard let owner, await owner.openLink(url) else { return }
                owner.addDrawingNote("The user hit the \"\(title)\" button on the drawing, and \(url.absoluteString) opened in their browser.")
            }
        case .link(let url):
            Task { [weak owner] in
                guard let owner, await owner.openLink(url) else { return }
                owner.addDrawingNote("The user followed the drawing's link, and \(url.absoluteString) opened in their browser.")
            }
        case .copy(let text):
            _ = owner.copyToClipboard(text)
        case .ask(let question):
            owner.runAppTurn(words: question)
        case .handOff(let payload):
            Task { [weak self] in
                if let reason = await self?.startHandOff(payloadData: payload) { self?.log("handOff not started: \(reason)") }
            }
        case .startSuggestion(let id):
            // The model is told when the press started the suggested task.
            if startSuggestion?(id) == true {
                owner.addDrawingNote("The user pressed \"\(suggestionButtonTitles[id] ?? "")\" on the drawing, which started that suggested task in the background.")
            }
        case .dismiss:
            owner.canvas.clear(fade: true)
        @unknown default:
            break
        }
    }

    public func playAskChime(volume: Double) {
        owner?.system.chimes.play(.drawingActionButtonPressed)
    }

    /// The asked drawing stays; narration of the old answer stops.
    public func askPressed() { owner?.canvas.cancelStream() }
    public func log(_ message: String) {
        lastLog = message
        DrawingFlowLog.logger.notice("\(message, privacy: .public)")
    }

    // MARK: Hand-off

    /// The drawing starts work through the voice lane's spawn: `{status, helpii_name, helpii_slug, message}` come back.
    /// The program's keys map onto that tool's. Nil when started, otherwise the reason, including the unreadable and
    /// no-dispatcher cases.
    func startHandOff(payloadText: String?) async -> String? {
        await startHandOff(payloadData: payloadText?.data(using: .utf8) ?? Data())
    }

    func startHandOff(payloadData: Data) async -> String? {
        guard let owner else { return DrawingActionLine.handOffNoDispatcher }
        // Tests the dispatcher first.
        guard let work = owner.environment.features.work else { return DrawingActionLine.handOffNoDispatcher }
        guard let source = try? JSONDecoder().decode(JSONValue.self, from: payloadData), let json = DrawingHandOffInput.spawnInput(from: source) else { return DrawingActionLine.handOffUnreadable }
        let result = await work.execute(StreamedToolCall(id: UUID().uuidString, name: "sessions_spawn", input: withDrawingScreen(json)), threadKey: owner.currentThreadKey)
        let status = result?.content["status"]?.stringValue ?? "error"
        guard !(result?.isError ?? true), status != "error" else {
            owner.say("No job got started for that yet. Ask again in a moment.")
            return [status, result?.content["message"]?.stringValue ?? ""].joined(separator: " ")
        }
        // Waiting on a choice isn't started.
        guard status == "started" else { return nil }
        let name = result?.content["taken_by"]?.stringValue ?? "a Helpii"
        let task = json["label"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? json["task"]?.stringValue ?? ""
        owner.addDrawingNote("The drawing gave this work to \(name), and it has begun: \(task). It is running now, so do not start it a second time; send any follow-ups about it to that Helpii.")
        return nil
    }

    /// Adds the drawing's screenshot when the program sets `include_screenshot`.
    private func withDrawingScreen(_ input: JSONValue) -> JSONValue {
        guard let owner, input["include_screenshot"] == .bool(true), let jpeg = owner.driver.state.capture?.imageData, case .object(var fields) = input else { return input }
        let folder = owner.environment.paths.support.appendingPathComponent("HighlightHandOffs", isDirectory: true)
        let file = folder.appendingPathComponent(UUID().uuidString + ".jpg")
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil, (try? jpeg.write(to: file, options: .atomic)) != nil else { return input }
        fields[CompanionHighlightInput.imagePath] = .string(file.path)
        return .object(fields)
    }

    private func playCue(_ cue: DrawingSoundCue) {
        guard let owner else { return }
        owner.system.soundPlayer.play(cue, owner: DrawingSoundOwner(rawValue: UInt(bitPattern: ObjectIdentifier(self).hashValue)), preferences: owner.drawingSoundPreferences())
    }

    // MARK: CanvasSurfaces

    public func tearDownSurfaces() {
        for button in buttons { button.tearDown() }
        buttons = []
        handles?.tearDown()
        handles = nil
        for handle in figureHandles.values { (handle as? any CompanionFigureHandle)?.tearDown() }
        figureHandles = [:]
        stageWords = [:]
        if zoomedCardMarks != nil { restoreAfterFullScreen(fade: false) }
        zoomedCardMarks = nil
        effects?.tearDownCanvasSurfaces()
    }

    public func cleanUpForNewTurn() {
        for button in buttons where button.markIndex == nil { button.tearDown() }
        buttons.removeAll { $0.markIndex == nil }
        effects?.cleanUpCanvasSurfacesForNewTurn()
    }

    /// Handles only exist when not streaming, not replaying, not stale, not faded, with a live drawing and a visible
    /// panel. Narration starting puts a full-screen card back, with no log line or sound.
    public func reevaluateCardHandles(allowed: Bool) {
        effects?.reevaluateCanvasCardHandles(allowed: allowed)
        guard let owner else { return }
        if owner.canvas.isStreamingNarration { putFullScreenCardBack() }
        guard allowed, let engine = owner.engine, let mapping = mapping() else {
            handles?.tearDown()
            handles = nil
            return
        }
        if handles == nil {
            let made = factory.makeHandles(cardServices(), owner.painter, owner.panel.nsWindow, owner.system.renderScheduler)
            made.buttonsRidingCard = { [weak self] card in
                (self?.buttons ?? []).filter { panel in panel.markIndex.map(card.marks.contains) ?? false }
            }
            handles = made
        }
        handles?.update(cards: CardDragHandles.eligible(engine.cards.map(DraggableCard.init)), mapping: mapping)
    }

    /// A button the notch covers fades and takes no clicks until uncovered.
    func notchSurfacesChanged(surfaces: [CGRect] = []) {
        for button in buttons where !button.isRetired {
            let covered = surfaces.contains { $0.intersects(button.passThroughRect) }
            if covered != button.isCoveredByNotch { button.isCoveredByNotch = covered }
        }
        guard let owner, owner.canvas.isDrawingOnScreen else { return }
        reevaluateCardHandles(allowed: handles != nil)
    }

    /// Test features: the canvas window's number, and where a download lands. Live: the panel, and Downloads.
    var canvasWindowNumber: () -> Int? = { nil }
    var downloadFolder: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory

    /// Test interface: panels made outside a mark's schedule.
    func adoptForTest(_ panels: [any CompanionButtonPanel]) { buttons.append(contentsOf: panels) }

    func mapping() -> CanvasScreenMapping? {
        guard let owner, let live = owner.canvas.liveDrawing else { return nil }
        return CanvasScreenMapping(displayFrame: live.displayFrame, canvasSize: live.canvasSize)
    }

    // MARK: Cards

    private func cardServices() -> CardHandleServices {
        CardHandleServices(
            onWindowButton: { [weak self] button, card, _ in self?.windowButton(button, card: card) },
            onDownload: { [weak self] card, done in
                guard let self else { return done(false) }
                self.download(card, done: done)
            },
            onMove: { [weak self] dx, dy, marks in self?.owner?.engine?.moveCard(marks: marks, dx: dx, dy: dy) },
            setCursor: { CardHandleServices.systemCursor($0) },
            log: { [weak self] in self?.log($0) })
    }

    func windowButton(_ button: WindowChromeLayout.Button, card: DraggableCard) {
        switch button {
        case .close:
            close(card)
        case .pin:
            if button.isShownOnCards { pin(card) }
        case .fullScreen:
            if isFullScreen(card) { zoomCardBack() } else { zoomCard(card) }
        @unknown default:
            break
        }
    }

    private func isFullScreen(_ card: DraggableCard) -> Bool {
        card.window?.isFullScreen == true || zoomedCardMarks == card.marks
    }

    /// A full-screen card's backdrop goes first, with no animation; its buttons leave with it.
    func close(_ card: DraggableCard) {
        guard let owner, let engine = owner.engine, let live = owner.canvas.liveDrawing else { return }
        if isFullScreen(card) { restoreAfterFullScreen(fade: false) }
        retireButtons(of: card)
        let result = engine.closeCard(marks: card.marks)
        log("the user closed a card (\(result?.closed ?? 0) marks, \(result.map { String($0.left) } ?? "-1") left on the drawing)")
        playCue(.userClosedCard)
        reevaluateCardHandles(allowed: true)
        clearIfEmptied(left: result?.left, live: live)
    }

    /// A full-screen card first goes back and is looked up again 0.45 s later, then it is pictured and moved to the
    /// edge. Each step writes a log line only.
    func pin(_ card: DraggableCard) {
        guard let owner, let live = owner.canvas.liveDrawing else { return }
        guard isFullScreen(card) else {
            pinNow(card, live: live)
            return
        }
        zoomCardBack()
        owner.system.renderScheduler.schedule(after: Self.pinAfterZoomDelay) { [weak self] in
            guard let self, let owner = self.owner, owner.canvas.liveDrawing === live, let again = owner.engine?.cards.map(DraggableCard.init).first(where: { $0.marks == card.marks })
            else { return }
            self.pinNow(again, live: live)
        }
    }

    private func pinNow(_ card: DraggableCard, live: LiveDrawing) {
        guard let mapping = mapping() else { return }
        takePicture(of: card, mapping: mapping) { [weak self] picture in
            guard let self, self.owner?.canvas.liveDrawing === live else { return }
            guard let picture else {
                self.log("pin: card image unavailable (capturing the canvas window failed)")
                self.reevaluateCardHandles(allowed: true)
                return
            }
            self.pinNow(card, picture: picture, mapping: mapping, live: live)
        }
    }

    private func pinNow(_ card: DraggableCard, picture: CGImage, mapping: CanvasScreenMapping, live: LiveDrawing) {
        guard let owner, let engine = owner.engine else { return }
        owner.pen?.requestHandBack()
        retireButtons(of: card)
        let result = engine.closeCard(marks: card.marks)
        let scale = mapping.scale
        let frame = CGRect(
            x: mapping.displayFrame.minX + card.box.x * scale, y: mapping.displayFrame.maxY - (card.box.y + card.box.h) * scale, width: card.box.w * scale, height: card.box.h * scale)
        // The card joins the stack and flies there from where it was; its whoosh plays as it leaves.
        if let insertion = pinnedCards.insert(picture: picture, title: card.window?.title, size: frame.size) {
            pinnedCardPresenter?.pinned(insertion, in: pinnedCards, flyingFrom: frame)
            playCue(.cardPinnedToEdge)
        }
        log("the user docked a card at the screen edge (\(result.map { String($0.left) } ?? "-1") marks left on the drawing)")
        reevaluateCardHandles(allowed: true)
        clearIfEmptied(left: result?.left, live: live)
    }

    /// The panels on those marks leave.
    private func retireButtons(of card: DraggableCard) {
        for button in buttons where button.markIndex.map(card.marks.contains) ?? false { button.tearDown() }
        buttons.removeAll { $0.markIndex.map(card.marks.contains) ?? false }
    }

    nonisolated static func clearsAfterCardLeaves(left: Int?, buttonsRetired: [Bool]) -> Bool {
        left == 0 && buttonsRetired.allSatisfy { $0 }
    }

    /// Nothing left and no button still up: 0.55 s later the drawing clears, if it is the same one and no narration
    /// runs.
    private func clearIfEmptied(left: Int?, live: LiveDrawing) {
        guard Self.clearsAfterCardLeaves(left: left, buttonsRetired: buttons.map(\.isRetired)), let owner else { return }
        owner.system.renderScheduler.schedule(after: Self.clearAfterLastCardDelay) { [weak self] in
            guard let owner = self?.owner, owner.canvas.liveDrawing === live, !owner.canvas.isStreamingNarration else { return }
            owner.canvas.clear(fade: false)
        }
    }

    /// Fits the card between the margins, centred. Margins read in canvas units at the painter's scale.
    public static func fullScreenTransform(card: CGRect, canvas: CGSize, pointsPerUnit ppu: Double) -> MarkTransform? {
        let side = zoomSideMargin / max(ppu, 0.0001)
        let top = zoomTopMargin / max(ppu, 0.0001)
        let availableWidth = canvas.width - side * 2
        let availableHeight = canvas.height - top - side
        guard availableWidth > 0, availableHeight > 0, card.width > 0, card.height > 0 else { return nil }
        let k = min(availableWidth / card.width, availableHeight / card.height, zoomLimit)
        let tx = (canvas.width - card.width * k) / 2 - card.minX * k
        let ty = top + (availableHeight - card.height * k) / 2 - card.minY * k
        return MarkTransform(k: k, tx: tx, ty: ty)
    }

    func zoomCard(_ card: DraggableCard) {
        guard let owner, let engine = owner.engine, let mapping = mapping() else { return }
        let rect = CGRect(x: card.box.x, y: card.box.y, width: card.box.w, height: card.box.h)
        guard let transform = Self.fullScreenTransform(card: rect, canvas: mapping.canvasSize, pointsPerUnit: owner.painter?.metrics.pointsPerUnit ?? 1) else { return }
        owner.painter?.fadeOutBackdrop(animated: false)
        owner.painter?.endIsolation()
        owner.painter?.isolate(keeping: Set(card.units))
        owner.painter?.fadeInBackdrop()
        engine.zoomCard(marks: card.marks, to: transform)
        zoomedCardMarks = card.marks
        for button in buttons where !button.isRetired { button.isHiddenForFullScreenCard = true }
        log("the user expanded a card to full screen (x\(String(format: "%.1f", transform.k)))")
        playCue(.cardFullScreenOrRestored)
        reevaluateCardHandles(allowed: handles != nil)  // The panel becomes the display.
    }

    func zoomCardBack() {
        guard zoomedCardMarks != nil else { return }
        putFullScreenCardBack()
        log("the user returned a full-screen card to its place")
        playCue(.cardFullScreenOrRestored)
        reevaluateCardHandles(allowed: handles != nil)
    }

    /// Silent, as narration starts.
    func putFullScreenCardBack() {
        guard let owner, let marks = zoomedCardMarks else { return }
        owner.engine?.zoomCard(marks: marks, to: nil)
        restoreAfterFullScreen()
    }

    private func restoreAfterFullScreen(fade: Bool = true) {
        zoomedCardMarks = nil
        owner?.painter?.endIsolation()
        owner?.painter?.fadeOutBackdrop(animated: fade)
        for button in buttons { button.isHiddenForFullScreenCard = false }
    }

    /// `done` says whether it was saved.
    func download(_ card: DraggableCard, done: @escaping (Bool) -> Void = { _ in }) {
        guard let mapping = mapping() else { return done(false) }
        takePicture(of: card, mapping: mapping) { [weak self] image in
            guard let self else { return done(false) }
            guard let image else {
                self.log("download: card image unavailable (capturing the canvas window failed)")
                return done(false)
            }
            let target = Self.downloadTarget(title: card.window?.title, folder: self.downloadFolder, date: Date())
            let scale = mapping.displayFrame.width > 0 ? Double(image.width) / (card.box.w * mapping.scale) : 1
            guard Self.writePNG(image, to: target, pixelsPerPoint: scale) else {
                self.log("download: could not write \(target.lastPathComponent)")
                return done(false)
            }
            self.log("download: saved \(target.lastPathComponent)")
            self.playCue(.downloadSaved)
            done(true)
        }
    }

    /// Each run of `/:\?%*|"<>` and control characters becomes one space, the ends are trimmed (spaces inside stay),
    /// the first 60 characters are kept, then a space and the date; while the name is taken, ` 2`, ` 3`… before `.png`.
    nonisolated static func downloadTarget(title: String?, folder: URL, date: Date, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL {
        let banned = CharacterSet(charactersIn: "/:\\?%*|\"<>").union(.controlCharacters)
        let cleaned = (title ?? "").components(separatedBy: banned).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = (cleaned.isEmpty ? "HeyHelpii drawing" : String(cleaned.prefix(60))) + " " + formatter.string(from: date)
        var target = folder.appendingPathComponent(base + ".png")
        var number = 2
        while exists(target.path) {
            target = folder.appendingPathComponent("\(base) \(number).png")
            number += 1
        }
        return target
    }

    /// CGImageDestination, PNG (`UTType.png`), DPI `max(pixelsPerPoint, 1) · 72`.
    nonisolated static func writePNG(_ image: CGImage, to url: URL, pixelsPerPoint: Double) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return false }
        let dpi = downloadDPI(pixelsPerPoint: pixelsPerPoint)
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }

    /// `max(scale, 1.0) · 72`, so a capture below one pixel per point is still marked 72.
    nonisolated static func downloadDPI(pixelsPerPoint: Double) -> Double { max(pixelsPerPoint, 1) * 72 }

    /// The card's rect in a window capture: y from the top, at the capture's own pixel scale.
    nonisolated static func captureCrop(card: Box, mapping: CanvasScreenMapping, imageWidth: Int) -> CGRect {
        let pixels = Double(imageWidth) / max(mapping.displayFrame.width, 1) * mapping.scale
        return CGRect(x: card.x * pixels, y: card.y * pixels, width: card.w * pixels, height: card.h * pixels).integral
    }

    /// The canvas window captured with only this card showing, so figures are in the picture. Runs `done` at once in
    /// that case.
    private func takePicture(of card: DraggableCard, mapping: CanvasScreenMapping, done: @escaping @MainActor (CGImage?) -> Void) {
        guard let owner else { return done(nil) }
        guard let capture = owner.system.captureCanvasWindow, let number = owner.panel.nsWindow?.windowNumber ?? canvasWindowNumber() else {
            return done(owner.renderCanvas(cropping: card, mapping: mapping))
        }
        let hidden = owner.painter?.hideForPicture(keeping: Set(card.units)) ?? []
        Task { @MainActor [weak self] in
            let image = await capture(number)
            self?.owner?.painter?.restoreAfterPicture(hidden)
            done(image.flatMap { $0.cropping(to: Self.captureCrop(card: card.box, mapping: mapping, imageWidth: $0.width)) })
        }
    }

    // MARK: 3D

    /// `onStageCreated`: the layer goes among the marks, the handle takes clicks. 3d.
    func stageCreated(model: FigureStageModel, host: FigureStageHost?) {
        guard let owner, let host, let live = owner.canvas.liveDrawing else { return }
        let ppu = CGFloat(owner.painter?.metrics.pointsPerUnit ?? 1)
        figureHandles[ObjectIdentifier(model)] = factory.makeFigureHandle(host, live.displayFrame, ppu, owner.panel.nsWindow)
        model.onPartClicked = { [weak self] click in self?.partClicked(click) }
        if let painter = owner.painter {
            let words = CompanionStageWords(painter: painter, placement: { [weak model] in model?.placement ?? .identity })
            host.wordsPainter = words
            stageWords[ObjectIdentifier(model)] = words
        }
    }

    func stageGone(model: FigureStageModel) {
        (figureHandles[ObjectIdentifier(model)] as? any CompanionFigureHandle)?.tearDown()
        figureHandles[ObjectIdentifier(model)] = nil
        stageWords[ObjectIdentifier(model)]?.removeAll()
        stageWords[ObjectIdentifier(model)] = nil
    }

    func partClicked(_ click: StageClick) { partClicked(name: click.name, partID: click.partID, isLabelled: click.isLabelled) }

    func partClicked(name: String, partID: String?, isLabelled: Bool) {
        log("3D figure: the user clicked \"\(name)\" (part \(partID ?? "none"))")
        // Wraps the raw label once. The model's click carries the raw text.
        let part = isLabelled ? "the part labelled \"\(name)\"" : name
        owner?.runAppTurn(words: "What's this? (I just clicked \(part) on the 3D model you drew.)")
    }
}

/// A program's hand-off payload as `sessions_spawn`'s arguments.
enum DrawingHandOffInput {
    private static func trimmed(_ value: JSONValue?) -> String {
        value?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// Nil when there is no task. `helpii` wins over `newHelpii`, whose name is required.
    static func spawnInput(from payload: JSONValue) -> JSONValue? {
        let task = trimmed(payload["task"])
        guard !task.isEmpty else { return nil }
        var input: [String: JSONValue] = ["task": .string(task), "label": .string(trimmed(payload["label"])), "include_screenshot": .bool(true)]
        let slug = trimmed(payload["helpii"] ?? payload["helpii_slug"])
        if !slug.isEmpty {
            input["helpii_slug"] = .string(slug)
        } else if let new = payload["newHelpii"] ?? payload["new_helpii"], !trimmed(new["name"]).isEmpty {
            input["new_helpii"] = .object(["name": .string(trimmed(new["name"])), "role": .string(trimmed(new["role"])), "description": .string(trimmed(new["description"]))])
        }
        return .object(input)
    }
}

/// Where a real button goes. Canvas units; sizes come in points.
enum ButtonPlacement {
    /// `6 / ppu` passed to `buttonSpot`. Points.
    static let gapPoints = 6.0
    static let rowGapPoints = 7.0
    static let displayMarginUnits = 4.0

    static func centred(size: CGSize, on box: Box, pointsPerUnit ppu: Double) -> Box {
        let w = size.width / ppu, h = size.height / ppu
        return Box(box.x + box.w / 2 - w / 2, box.y + box.h / 2 - h / 2, w, h)
    }

    /// A panel's frame on the canvas, y down.
    static func canvasBox(_ frame: CGRect, display: CGRect, pointsPerUnit ppu: Double) -> Box {
        Box((frame.minX - display.minX) / ppu, (display.maxY - frame.maxY) / ppu, frame.width / ppu, frame.height / ppu)
    }

    /// Ask buttons on its row that end at or left of it: beside the rightmost, centred on it, unless that passes the
    /// display's edge.
    static func besideRow(_ box: Box, asks: [Box], displayWidth: Double, pointsPerUnit ppu: Double) -> Box {
        let row = asks.filter { abs(($0.y + $0.h / 2) - (box.y + box.h / 2)) < box.h * 0.75 && $0.x + $0.w <= box.x + 1 }
        guard let last = row.max(by: { $0.x + $0.w < $1.x + $1.w }) else { return box }
        let moved = Box(last.x + last.w + rowGapPoints / ppu, last.y + (last.h - box.h) / 2, box.w, box.h)
        return moved.x + moved.w > displayWidth / ppu - displayMarginUnits ? box : moved
    }
}

extension CompanionFeature {
    /// True when the page was opened.
    @discardableResult
    func openLink(_ url: URL) async -> Bool {
        let decision = await environment.approvals.request(
            ApprovalRequest(kind: .externalTool, title: "Open this link", payload: url.absoluteString, threadKey: currentThreadKey, turnID: currentTurnID))
        guard decision != .decline else { return false }
        _ = system.openURL(url)
        return true
    }

    func addDrawingNote(_ text: String) {
        pendingNotes.append(ContextNote(prefix: "[helpii drawing]", body: text))
    }

    func drawingSoundPreferences() -> DrawingSoundPreferences {
        let defaults = environment.defaults
        return DrawingSoundPreferences(
            soundsValue: defaults.object(forKey: DrawingSoundPreferences.soundsKey) as? Bool, penSoundsValue: defaults.object(forKey: DrawingSoundPreferences.penSoundsKey) as? Bool)
    }

    /// The painter's layers rendered offscreen, optionally onto the screen under the drawing, cropped to a card. In
    /// canvas units, which equal screenshot pixels, so a coordinate read from the picture is a canvas coordinate. A
    /// `CAMetalLayer` renders nothing this way.
    func renderCanvas(cropping card: DraggableCard?, mapping: CanvasScreenMapping) -> CGImage? {
        guard let layer = painter?.stageLayer else { return nil }
        let size = mapping.canvasSize
        let points = mapping.displayFrame.size
        guard size.width > 0, size.height > 0, points.width > 0,
            let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        if let under = canvas.screenUnderDrawing?.imageData, let source = CGImageSourceCreateWithData(under as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            context.draw(image, in: CGRect(origin: .zero, size: size))
        }
        context.saveGState()
        context.scaleBy(x: size.width / points.width, y: size.height / points.height)
        context.translateBy(x: 0, y: points.height)
        context.scaleBy(x: 1, y: -1)
        layer.render(in: context)
        context.restoreGState()
        guard let picture = context.makeImage() else { return nil }
        guard let card else { return picture }
        return picture.cropping(to: CGRect(x: card.box.x, y: card.box.y, width: card.box.w, height: card.box.h))
    }

    /// The continuation picture for the model: what the person sees, drawing and figures included. A stale drawing is
    /// already cleared (`clearStale`).
    func continuationPictureAllowed(windowNumber: Int?) -> Bool {
        guard let windowNumber, let onScreen = system.canvasWindowIsOnScreen else { return true }
        return onScreen(windowNumber)
    }

    func continuationPicture() async -> Data? {
        guard let live = canvas.liveDrawing else { return nil }
        guard continuationPictureAllowed(windowNumber: panel.nsWindow?.windowNumber) else {
            canvasSurfaces.log("continuation picture skipped: the drawing's window is not on screen, so the new screenshot goes")
            return nil
        }
        let mapping = CanvasScreenMapping(displayFrame: live.displayFrame, canvasSize: live.canvasSize)
        var captured: CGImage?
        if let capture = system.captureCanvasWindow, let number = panel.nsWindow?.windowNumber { captured = await capture(number) }
        guard let image = captured.flatMap({ composite(window: $0, size: mapping.canvasSize) }) ?? renderCanvas(cropping: nil, mapping: mapping) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }

    private func composite(window: CGImage, size: CGSize) -> CGImage? {
        guard size.width > 0, size.height > 0,
            let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let rect = CGRect(origin: .zero, size: size)
        if let under = canvas.screenUnderDrawing?.imageData, let source = CGImageSourceCreateWithData(under as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            context.draw(image, in: rect)
        }
        context.draw(window, in: rect)
        return context.makeImage()
    }
}
