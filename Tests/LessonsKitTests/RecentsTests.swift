import CoreGraphics
import Foundation
import Testing
@testable import LessonsKit

@MainActor
@Suite("Recent drawings")
struct HelpiiRecentDrawingsTests {
    @Test func handlesAreFourLowercaseHexDigits() {
        #expect(HelpiiRecentDrawings.handle(from: 0) == "0000")
        #expect(HelpiiRecentDrawings.handle(from: 0x00AB) == "00ab")
        #expect(HelpiiRecentDrawings.handle(from: 0xFFFF) == "ffff")
    }

    @Test func aTakenHandleIsRedrawn() {
        var values: [UInt16] = [1, 1, 1, 2]
        let recents = HelpiiRecentDrawings(randomValue: { values.removeFirst() })
        recents.remember(draft: Fixtures.draft(), finalFrame: nil, displayFrame: .zero)
        let second = recents.remember(draft: Fixtures.draft(), finalFrame: nil, displayFrame: .zero)
        #expect(second.handle == "0002")
    }

    @Test func keepsTheLastFive() {
        var next: UInt16 = 0
        let recents = HelpiiRecentDrawings(randomValue: {
            next += 1
            return next
        })
        for _ in 0..<7 {
            recents.remember(draft: Fixtures.draft(), finalFrame: nil, displayFrame: .zero)
        }
        #expect(recents.entries.map(\.handle) == ["0003", "0004", "0005", "0006", "0007"])
    }

    @Test func aNilOrBlankReferenceMeansTheLatest() {
        var next: UInt16 = 0
        let recents = HelpiiRecentDrawings(randomValue: {
            next += 1
            return next
        })
        #expect(recents.find(nil) == nil)
        recents.remember(draft: Fixtures.draft(), finalFrame: nil, displayFrame: .zero)
        recents.remember(draft: Fixtures.draft(), finalFrame: nil, displayFrame: .zero)
        #expect(recents.find(nil)?.handle == "0002")
        #expect(recents.find("  \n")?.handle == "0002")
    }

    @Test func handlesMatchIgnoringCaseAndSpacesAndTitlesNeverMatch() {
        let recents = HelpiiRecentDrawings(randomValue: { 0x00AB })
        recents.remember(draft: Fixtures.draft(title: "Tides"), finalFrame: nil, displayFrame: .zero)
        #expect(recents.find(" 00AB\n")?.handle == "00ab")
        #expect(recents.find("Tides") == nil)
        #expect(recents.find("beef") == nil)
    }

    @Test func markSavedSetsOnlyThatEntry() {
        var next: UInt16 = 0
        let recents = HelpiiRecentDrawings(randomValue: {
            next += 1
            return next
        })
        recents.remember(draft: Fixtures.draft(), finalFrame: nil, displayFrame: .zero)
        recents.remember(draft: Fixtures.draft(), finalFrame: nil, displayFrame: .zero)
        let stored = StoredHelpiiLesson(lesson: Fixtures.lesson(), folderURL: URL(fileURLWithPath: "/x"))
        recents.markSaved(handle: "0001", stored: stored)
        #expect(recents.entries[0].saved == stored)
        #expect(recents.entries[1].saved == nil)
    }
}

@MainActor
final class FakeSaveCanvas: LessonSaveCanvas {
    var onScreenDrawingHandle: String?
    var awaiting: [HelpiiLessonPrintJob?] = []
    var clears: [(fade: Bool, print: Bool)] = []

    func setLessonAwaitingPrint(_ job: HelpiiLessonPrintJob?) {
        awaiting.append(job)
    }

    func clear(fade: Bool, printLesson: Bool) {
        clears.append((fade, printLesson))
    }
}

@MainActor
final class FakePrinter: LessonPrinting {
    var prints: [(job: HelpiiLessonPrintJob, screen: LessonScreen, usesWarp: Bool)] = []

    func print(_ job: HelpiiLessonPrintJob, on screen: LessonScreen, usesWarp: Bool) {
        prints.append((job, screen, usesWarp))
    }
}

@MainActor
@Suite("Saving and the tool")
struct HelpiiDrawingSaverTests {
    @MainActor private final class Rig {
        let folder = TemporaryFolder()
        let recents = HelpiiRecentDrawings(randomValue: { 0xBEEF })
        let store: HelpiiLessonStore
        let canvas = FakeSaveCanvas()
        let offer = FakeOffer()
        let printer = FakePrinter()
        let screens = FakeScreens()
        let saver: HelpiiDrawingSaver

        init(files: any LessonFileWriting = DiskLessonFiles()) {
            store = HelpiiLessonStore(root: folder.url, writer: LessonFolderWriter(files: files), workspace: FakeWorkspace())
            saver = HelpiiDrawingSaver(recents: recents, store: store, canvas: canvas, offer: offer, printer: printer, screens: screens)
        }
    }

    @Test func nothingRememberedIsNotFound() async {
        let rig = Rig()
        #expect(await rig.saver.save(nil) == .notFound)
        #expect(rig.offer.dismissed.isEmpty)
    }

    @Test func anUnknownHandleIsNotFound() async {
        let rig = Rig()
        rig.recents.remember(draft: Fixtures.draft(), finalFrame: nil, displayFrame: .zero)
        #expect(await rig.saver.save("0000") == .notFound)
    }

    @Test func savingWhileNotOnScreenPrintsAtOnceWithoutAWarp() async {
        let rig = Rig()
        let picture = Fixtures.image()
        rig.recents.remember(draft: Fixtures.draft(), finalFrame: picture, displayFrame: .zero)

        #expect(await rig.saver.save(nil) == .saved(title: "How tides work"))
        #expect(rig.offer.dismissed == ["beef"])
        #expect(rig.store.lessons.count == 1)
        #expect(rig.recents.entries[0].saved == rig.store.lessons[0])
        #expect(rig.canvas.clears.isEmpty)
        #expect(rig.printer.prints.count == 1)
        #expect(rig.printer.prints[0].job.stored == rig.store.lessons[0])
        #expect(rig.printer.prints[0].job.finalFrame === picture)
        #expect(rig.printer.prints[0].screen == Fixtures.screen)
        #expect(!rig.printer.prints[0].usesWarp)
    }

    @Test func savingTheDrawingOnScreenPrintsAsItLeaves() async {
        let rig = Rig()
        rig.recents.remember(draft: Fixtures.draft(), finalFrame: nil, displayFrame: .zero)
        rig.canvas.onScreenDrawingHandle = "beef"

        #expect(await rig.saver.save("beef") == .saved(title: "How tides work"))
        #expect(rig.printer.prints.isEmpty)
        #expect(rig.canvas.awaiting.count == 1)
        #expect(rig.canvas.awaiting[0]?.stored == rig.store.lessons[0])
        #expect(rig.canvas.clears.count == 1)
        #expect(rig.canvas.clears[0] == (true, true))
    }

    @Test func savingTwiceSaysAlreadySavedAndWritesOnce() async {
        let rig = Rig()
        rig.recents.remember(draft: Fixtures.draft(), finalFrame: nil, displayFrame: .zero)
        _ = await rig.saver.save(nil)
        #expect(await rig.saver.save(nil) == .alreadySaved(title: "How tides work"))
        #expect(rig.store.lessons.count == 1)
        #expect(rig.printer.prints.count == 1)
    }

    @Test func aFailedWriteIsFailed() async {
        let files = RecordingFiles()
        files.failOn = "program.js"
        let rig = Rig(files: files)
        rig.recents.remember(draft: Fixtures.draft(), finalFrame: nil, displayFrame: .zero)
        #expect(await rig.saver.save(nil) == .failed)
        #expect(rig.recents.entries[0].saved == nil)
        #expect(rig.printer.prints.isEmpty)
    }

    @Test func noScreenSkipsThePrintOnly() async {
        let rig = Rig()
        rig.screens.screens = []
        rig.screens.mainScreen = nil
        rig.recents.remember(draft: Fixtures.draft(), finalFrame: nil, displayFrame: .zero)
        #expect(await rig.saver.save(nil) == .saved(title: "How tides work"))
        #expect(rig.printer.prints.isEmpty)
    }

    // Tool results: keys and messages.

    @Test func toolResultsMatchTheTable() {
        #expect(SaveDrawingTool.name == "save_drawing")
        #expect(SaveDrawingTool.resultFields(.saved(title: "T")) == [
            "status": "saved", "title": "T", "message": "It is now in the user's Drawings in Home.",
        ])
        #expect(SaveDrawingTool.resultFields(.alreadySaved(title: "T")) == [
            "status": "already_saved", "title": "T", "message": "The user's Drawings already hold that drawing.",
        ])
        #expect(SaveDrawingTool.resultFields(.notFound) == [
            "status": "not_found", "message": "Nothing recent to save: only explanations drawn during this session can be saved.",
        ])
        #expect(SaveDrawingTool.resultFields(.failed) == [
            "status": "failed", "message": "Saving the drawing failed.",
        ])
    }

    @Test func toolResultIsJSON() throws {
        let data = Data(SaveDrawingTool.resultJSON(.saved(title: "T")).utf8)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: String])
        #expect(object["status"] == "saved")
    }

    @Test func toolArgumentIsAnOptionalStringNamedDrawing() {
        #expect(SaveDrawingTool.drawingReference(fromArguments: Data(#"{"drawing":"beef"}"#.utf8)) == "beef")
        #expect(SaveDrawingTool.drawingReference(fromArguments: Data("{}".utf8)) == nil)
        #expect(SaveDrawingTool.drawingReference(fromArguments: nil) == nil)
        #expect(SaveDrawingTool.drawingReference(fromArguments: Data("not json".utf8)) == nil)
        #expect(SaveDrawingTool.drawingReference(fromArguments: Data(#"{"drawing":3}"#.utf8)) == nil)
    }

    /// With the flags off nothing is ever remembered, so the tool the model can still call answers `not_found`.
    @Test func withTheFlagsOffTheToolIsAlwaysNotFound() async {
        let rig = Rig()
        let result = await SaveDrawingTool.run(arguments: nil, saver: rig.saver)
        #expect(result.contains("not_found"))
        #expect(rig.store.lessons.isEmpty)
    }
}

@Suite("Offer placement")
struct SaveOfferPlacementTests {
    private let size = CGSize(width: 200, height: 50)
    private let screen = LessonScreen(
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 870)
    )

    @Test func insetIsTheMenuBarNeverBelow24() {
        #expect(SaveOfferPlacement.topInset(screen: screen) == 30)
        let short = LessonScreen(frame: screen.frame, visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 890))
        #expect(SaveOfferPlacement.topInset(screen: short) == 24)
    }

    @Test func centredUnderTheTop() {
        #expect(SaveOfferPlacement.frame(contentSize: size, screen: screen, notchSurface: nil) == CGRect(x: 620, y: 808, width: 200, height: 50))
    }

    @Test func offsetScreensUseTheirOwnFrame() {
        let right = LessonScreen(frame: CGRect(x: 1440, y: 100, width: 1000, height: 800), visibleFrame: CGRect(x: 1440, y: 100, width: 1000, height: 770))
        #expect(SaveOfferPlacement.frame(contentSize: size, screen: right, notchSurface: nil) == CGRect(x: 1840, y: 808, width: 200, height: 50))
    }

    @Test func oddSizesRound() {
        let frame = SaveOfferPlacement.frame(contentSize: CGSize(width: 201, height: 51), screen: screen, notchSurface: nil)
        #expect(frame.minX == 620)  // 619.5 rounds up
        #expect(frame.minY == 807)
    }

    @Test func aNotchSurfaceInTheWayPushesItBelow() {
        let notch = CGRect(x: 500, y: 700, width: 440, height: 200)
        let frame = SaveOfferPlacement.frame(contentSize: size, screen: screen, notchSurface: notch)
        #expect(frame == CGRect(x: 620, y: 640, width: 200, height: 50), "700 − 10 − 50")
    }

    @Test func aNotchWithinEightPointsCounts() {
        let touching = CGRect(x: 500, y: 865, width: 440, height: 35)  // 7 above the offer's top at 858
        #expect(SaveOfferPlacement.frame(contentSize: size, screen: screen, notchSurface: touching).minY == 805)
        let clear = CGRect(x: 500, y: 867, width: 440, height: 33)  // 9 above
        #expect(SaveOfferPlacement.frame(contentSize: size, screen: screen, notchSurface: clear).minY == 808)
    }

    @Test func aNotchFarAwayChangesNothing() {
        let notch = CGRect(x: 10, y: 870, width: 100, height: 30)
        #expect(SaveOfferPlacement.frame(contentSize: size, screen: screen, notchSurface: notch).minY == 808)
    }

    @Test func aHugeNotchSurfaceStopsTwelveAboveTheScreenBottom() {
        let notch = CGRect(x: 0, y: 40, width: 1440, height: 860)
        #expect(SaveOfferPlacement.frame(contentSize: size, screen: screen, notchSurface: notch).minY == 12)
    }
}

@MainActor
final class FakeOfferHost: LessonOfferPanelHosting {
    enum Call: Equatable {
        case content(String?)
        case present(CGRect)
        case move(CGRect, animated: Bool)
        case fadeOut
        case orderOut
    }

    var hasPanel = false
    var panelFrame = CGRect.zero
    var fitting = CGSize(width: 200, height: 50)
    var calls: [Call] = []
    var onSave: (() -> Void)?
    var onClear: (() -> Void)?

    func makeContent(saveTitle: String?, onSave: @escaping () -> Void, onClear: @escaping () -> Void) -> CGSize {
        calls.append(.content(saveTitle))
        self.onSave = onSave
        self.onClear = onClear
        return fitting
    }

    func present(frame: CGRect) {
        calls.append(.present(frame))
        hasPanel = true
        panelFrame = frame
    }

    func move(to frame: CGRect, animated: Bool) {
        calls.append(.move(frame, animated: animated))
        panelFrame = frame
    }

    func fadeOut() {
        calls.append(.fadeOut)
        hasPanel = false
    }

    func orderOut() {
        calls.append(.orderOut)
        hasPanel = false
    }
}

@MainActor
final class FakeNotch: LessonNotchSurfaces {
    var surface: CGRect?

    func visibleSurface(onScreenFrame frame: CGRect) -> CGRect? {
        surface
    }
}

@MainActor
final class FakeOfferCanvas: LessonOfferCanvas {
    var onScreenDrawingDidEnd: (() -> Void)?
    var onDrawingDidLeaveScreen: (() -> Void)?
    var pageClears = 0
    var clears: [(fade: Bool, print: Bool)] = []

    func playPageClearSound() {
        pageClears += 1
    }

    func clear(fade: Bool, printLesson: Bool) {
        clears.append((fade, printLesson))
    }
}

@MainActor
@Suite("Save offer")
struct HelpiiDrawingSaveOfferTests {
    @MainActor private final class Rig {
        let host = FakeOfferHost()
        let screens = FakeScreens()
        let notch = FakeNotch()
        let canvas = FakeOfferCanvas()
        let center = NotificationCenter()
        let log = LogRecorder()
        var reduceMotion = false
        lazy var offer = HelpiiDrawingSaveOffer(
            host: host,
            screens: screens,
            notch: notch,
            canvas: canvas,
            reduceMotion: { [unowned self] in reduceMotion },
            notificationCenter: center,
            log: log.closure
        )
    }

    private func entry(title: String = "Tides", handle: String = "beef") -> HelpiiRecentDrawings.Entry {
        HelpiiRecentDrawings.Entry(handle: handle, draft: Fixtures.draft(title: title), finalFrame: nil, displayFrame: .zero)
    }

    @Test func copyIsExact() {
        #expect(HelpiiDrawingSaveOffer.saveTitleText == "Save drawing")
        #expect(HelpiiDrawingSaveOffer.saveSystemImage == "bookmark.fill")
        #expect(HelpiiDrawingSaveOffer.clearTitleText == "Clear")
        #expect(HelpiiDrawingSaveOffer.clearSystemImage == "xmark")
        #expect(HelpiiDrawingSaveOffer.clearHelp == "Clear the drawing (esc)")
        #expect(HelpiiDrawingSaveOffer.saveHelp(title: "Tides") == "Keep “Tides” in Home → Drawings")
        #expect(HelpiiDrawingSaveOffer.buttonCornerRadius == 100)
    }

    @Test func showingWithAnEntryOffersSave() {
        let rig = Rig()
        rig.offer.show(displayFrame: Fixtures.screen.frame, entry: entry())
        #expect(rig.host.calls == [.content("Tides"), .present(CGRect(x: 620, y: 813, width: 200, height: 50))])
        #expect(rig.offer.shownHandle == "beef")
        #expect(rig.offer.shownScreenFrame == Fixtures.screen.frame)
    }

    @Test func showingWithoutAnEntryIsClearOnly() {
        let rig = Rig()
        rig.offer.show(displayFrame: Fixtures.screen.frame, entry: nil)
        #expect(rig.host.calls.first == .content(nil))
        #expect(rig.offer.shownHandle == nil)
    }

    @Test func showingAgainReplacesThePanel() {
        let rig = Rig()
        rig.offer.show(displayFrame: Fixtures.screen.frame, entry: nil)
        rig.offer.show(displayFrame: Fixtures.screen.frame, entry: entry())
        #expect(rig.host.calls.dropFirst(2).first == .orderOut)
        #expect(rig.host.calls.last == .present(CGRect(x: 620, y: 813, width: 200, height: 50)))
    }

    @Test func anUnknownDisplayFallsBackToMain() {
        let rig = Rig()
        rig.offer.show(displayFrame: CGRect(x: 9, y: 9, width: 9, height: 9), entry: nil)
        #expect(rig.offer.shownScreenFrame == Fixtures.screen.frame)
    }

    @Test func noScreenAtAllShowsNothing() {
        let rig = Rig()
        rig.screens.screens = []
        rig.screens.mainScreen = nil
        rig.offer.show(displayFrame: Fixtures.screen.frame, entry: nil)
        #expect(rig.host.calls.isEmpty)
    }

    @Test func dismissMatchesOnHandleOrNil() {
        let rig = Rig()
        rig.offer.dismiss(handle: nil)
        #expect(rig.host.calls.isEmpty, "no panel")

        rig.offer.show(displayFrame: Fixtures.screen.frame, entry: entry())
        rig.offer.dismiss(handle: "0000")
        #expect(rig.host.hasPanel, "someone else's handle")
        rig.offer.dismiss(handle: "beef")
        #expect(!rig.host.hasPanel)
        #expect(rig.host.calls.last == .fadeOut)
        #expect(rig.offer.shownHandle == nil)

        rig.offer.show(displayFrame: Fixtures.screen.frame, entry: entry())
        rig.offer.dismiss(handle: nil)
        #expect(!rig.host.hasPanel)
    }

    @Test func aClearOnlyPanelIgnoresAHandleButNotNil() {
        let rig = Rig()
        rig.offer.show(displayFrame: Fixtures.screen.frame, entry: nil)
        rig.offer.dismiss(handle: "beef")
        #expect(rig.host.hasPanel)
        rig.offer.dismiss(handle: nil)
        #expect(!rig.host.hasPanel)
    }

    @Test func itGoesWhenTheDrawingGoes() {
        let rig = Rig()
        rig.offer.show(displayFrame: Fixtures.screen.frame, entry: entry())
        rig.canvas.onScreenDrawingDidEnd?()
        #expect(!rig.host.hasPanel)

        rig.offer.show(displayFrame: Fixtures.screen.frame, entry: nil)
        rig.canvas.onDrawingDidLeaveScreen?()
        #expect(!rig.host.hasPanel)
    }

    @Test func aNotchChangeMovesItAnimated() {
        let rig = Rig()
        rig.offer.show(displayFrame: Fixtures.screen.frame, entry: nil)
        rig.notch.surface = CGRect(x: 500, y: 700, width: 440, height: 200)
        rig.center.post(name: HelpiiDrawingSaveOffer.notchSurfacesDidChange, object: nil)
        #expect(rig.host.calls.last == .move(CGRect(x: 620, y: 640, width: 200, height: 50), animated: true))
    }

    @Test func theNotificationNameIsExact() {
        #expect(HelpiiDrawingSaveOffer.notchSurfacesDidChange.rawValue == "helpiiNotchVisibleSurfacesDidChange")
    }

    @Test func reduceMotionMovesWithoutAnimating() {
        let rig = Rig()
        rig.reduceMotion = true
        rig.offer.show(displayFrame: Fixtures.screen.frame, entry: nil)
        rig.notch.surface = CGRect(x: 500, y: 700, width: 440, height: 200)
        rig.offer.reposition(animated: true)
        #expect(rig.host.calls.last == .move(CGRect(x: 620, y: 640, width: 200, height: 50), animated: false))
    }

    @Test func nothingMovesWhenTheRectIsTheSame() {
        let rig = Rig()
        rig.offer.show(displayFrame: Fixtures.screen.frame, entry: nil)
        let before = rig.host.calls
        rig.offer.reposition(animated: true)
        #expect(rig.host.calls == before)
    }

    @Test func noMoveWhenItsScreenIsGone() {
        let rig = Rig()
        rig.offer.show(displayFrame: Fixtures.screen.frame, entry: nil)
        rig.screens.screens = []
        rig.notch.surface = CGRect(x: 500, y: 700, width: 440, height: 200)
        let before = rig.host.calls
        rig.offer.reposition(animated: true)
        #expect(rig.host.calls == before)
    }

    @Test func clearLogsPlaysPageClearAndClearsAnimatedWithoutPrinting() throws {
        let rig = Rig()
        rig.offer.show(displayFrame: Fixtures.screen.frame, entry: nil)
        let clear = try #require(rig.host.onClear)
        clear()
        #expect(rig.log.messages.last == "Clear button removed the drawing")
        #expect(rig.canvas.pageClears == 1)
        #expect(rig.canvas.clears.count == 1)
        #expect(rig.canvas.clears[0] == (true, false))
    }

    @Test func saveSendsItsHandleToTheSaver() throws {
        let rig = Rig()
        var saved: [String?] = []
        rig.offer.onSave = { saved.append($0) }
        rig.offer.show(displayFrame: Fixtures.screen.frame, entry: entry())
        let save = try #require(rig.host.onSave)
        save()
        #expect(saved == ["beef"])
    }
}
