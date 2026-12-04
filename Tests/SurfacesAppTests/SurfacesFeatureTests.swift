import AppKit
import HelpiiSound
import CursorLayers
import CursorMotionKit
import EdgeDeckKit
import Foundation
import HelpiiDesign
import JobsKit
import NotchChatUI
import NotchCore
import OnboardingKit
import AppCore
import PortraitsKit
import QuartzCore
import SettingsKit
import SwiftUI
import SystemContext
import Testing
@testable import SurfacesApp

@MainActor
@Suite(.serialized)
struct NotchFeederTests {
    private func card(_ key: String, _ kind: HelpiiNotchUpdateKind) -> NotchUpdateCard {
        NotchUpdateCard(railKey: key, kind: kind, seed: key, title: key, body: nil)
    }

    @Test func updateQueueShowsOneAndAdvancesAfterDismiss() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.presentUpdate(card("a", .needsYou))
        notch.presentUpdate(card("b", .failed))
        #expect(notch.updates.current?.railKey == "a")
        #expect(notch.updates.waiting.map(\.railKey) == ["b"])
        #expect(notch.shell.presenter.world.helpiiUpdate?.railKey == "a")
        #expect(notch.updateTick == nil)  // needsYou runs no timer.
        notch.dismissCurrentUpdate()
        #expect(notch.updates.current == nil)
        h.advance(0.01)
        #expect(notch.updates.current?.railKey == "b")
    }

    @Test func doneCardCountsDownOnlyWhileShownAndNotHovered() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.presentUpdate(card("a", .done))
        #expect(notch.updates.remaining == 12)
        h.advance(0.1)
        if case .helpiiUpdate? = notch.shell.presenter.presentation.liveEvent {} else { Issue.record("the card did not win the notch") }
        h.advance(1)
        let afterOne = notch.updates.remaining ?? 0
        #expect(afterOne < 12 && afterOne > 10)
        // The pause follows the pointer over the notch, not a hover on the card.
        var over = true
        notch.notchHoverProbe = { over }
        h.advance(3)
        #expect(notch.updates.remaining == afterOne)
        over = false
        h.advance(20)
        #expect(notch.updates.current == nil)
        #expect(notch.updateTick == nil)
    }

    @Test func updateCopyAndHeightMatchContract() {
        #expect(NotchUpdateCard.defaultStatus(.failed) == "Didn't finish")
        #expect(NotchUpdateCard.doneTitle(jobName: nil) == "Your job is done")
        #expect(NotchUpdateCard.doneTitle(jobName: "Report") == "Report is done")
        #expect(NotchUpdateCard.doneTitle(jobName: "Researching") == "Finished researching")
        #expect(NotchUpdateCard.doneTitle(jobName: "Meeting") == "Meeting is done")
        // The first word decides, and the rest of the title stays.
        #expect(NotchUpdateCard.doneTitle(jobName: "Researching flights") == "Finished researching flights")
        #expect(NotchUpdateCard.doneTitle(jobName: "Reading list") == "Reading list is done")
        #expect(NotchUpdateCard.doneTitle(jobName: "Ring") == "Ring is done")  // Under five letters.
        #expect(NotchUpdateCard.doneTitle(jobName: "RESEARCHING") == "RESEARCHING is done")
        #expect(NotchUpdateCard.doneBody(summary: "**Done**\nAll good ") == "Done All good")
        #expect(NotchUpdateCard.doneBody(summary: " \n") == nil)
        let picked = NotchUpdateCard.previewPaths(["https://a.com/x", "", "/gone", "file:///ok.png", "/gone"]) { $0 == "/ok.png" }
        #expect(picked == ["/ok.png", "https://a.com/x", "/gone"])
        #expect(NotchUpdateCard.previewPaths(["/gone"]) { _ in false }.isEmpty)
        #expect(NotchUpdateCard.block(hasBody: false, kind: .done, measuredLines: 9, titleLineHeight: 17, bodyLineHeight: 14) == 78)
        #expect(NotchUpdateCard.block(hasBody: true, kind: .done, measuredLines: 9, titleLineHeight: 17, bodyLineHeight: 14) == ceil(ceil(17 + 3 + 42) + 43))
        #expect(NotchUpdateCard.block(hasBody: true, kind: .needsYou, measuredLines: 9, titleLineHeight: 17, bodyLineHeight: 14) == ceil(ceil(17 + 3 + 56) + 43))
        #expect(NotchUpdateCard.textWidth(kind: .done, hasPreview: true) == 312)
        #expect(NotchUpdateCard.textWidth(kind: .failed, hasPreview: true) == 458)
        #expect(NotchUpdateCard.cardHeight(top: 10, block: 78) == 132)
    }

    @Test func greetingCopy() {
        #expect(SurfacesHomeGreeting.title(hour: 9, firstName: "Ann") == "Morning, Ann.")
        #expect(SurfacesHomeGreeting.title(hour: 15, firstName: nil) == "Afternoon.")
        #expect(SurfacesHomeGreeting.partOfDay(hour: 20) == "Evening")
        #expect(SurfacesHomeGreeting.partOfDay(hour: 16) == "Afternoon")
        #expect(SurfacesHomeGreeting.partOfDay(hour: 17) == "Evening")
        #expect(SurfacesHomeGreeting.subtitle(working: 0, needsYou: 0, holdKeys: "K") == "Hold K and tell me what to do")
        #expect(SurfacesHomeGreeting.subtitle(working: 2, needsYou: 1, holdKeys: "K") == "2 jobs working · 1 needs you")
        #expect(SurfacesHomeGreeting.subtitle(working: 1, needsYou: 3, holdKeys: "K") == "1 job working · 3 need you")
    }

    @Test func wiggleTablesMatchKeyframes() {
        #expect(IntroSkillPingWiggle.scaleSteps(.up).map(\.value) == [0.86, 1.12, 1.04, 1])
        #expect(IntroSkillPingWiggle.rotationSteps(.down).map(\.value) == [0, 7, -8, 3, 0])
        #expect(IntroSkillPingWiggle.xSteps(.up).map(\.value) == [-7, -11, 5, 0])
        #expect(IntroSkillPingWiggle.padded(IntroSkillPingWiggle.scaleSteps(.down)).count == 5)
    }

    /// A picture of the Home body is written when `HEYHELPII_RENDER_DIR` is set.
    @Test func theGreetingNamesThePersonAndCountsWhatIsWorking() throws {
        typealias G = SurfacesHomeGreeting
        #expect(G.firstName(displayName: "  Sam  Rivera ", email: "x@y.z") == "Sam")
        #expect(G.firstName(displayName: "sam", email: nil) == "sam")  // used as it is
        #expect(G.firstName(displayName: "  ", email: "jo.smith@example.com") == "Jo")
        #expect(G.firstName(displayName: nil, email: "mary_ann-b@example.com") == "Mary")
        #expect(G.firstName(displayName: nil, email: "solo@example.com") == "Solo")
        #expect(G.firstName(displayName: nil, email: "@example.com") == nil)
        #expect(G.firstName(displayName: nil, email: nil) == nil)

        let h = Harness()
        defer { h.cleanUp() }
        let notch = h.surfaces.notch
        #expect(notch.peek.homeWorkingCount == 0)
        notch.setHomeCounts(working: 3, needsYou: 2)
        #expect(notch.peek.homeWorkingCount == 3)
        #expect(notch.peek.homeNeedsYouCount == 2)
        #expect(G.subtitle(working: notch.peek.homeWorkingCount, needsYou: notch.peek.homeNeedsYouCount, holdKeys: "K") == "3 jobs working · 2 need you")

        let view = SurfacesPeekHomeView(
            title: G.title(hour: 9, firstName: "Sam"), subtitle: G.subtitle(working: 3, needsYou: 2, holdKeys: "K"))
            .frame(width: 536, height: 64 + 44 + 20)
            .background(Color.black)
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = NSRect(x: 0, y: 0, width: 536, height: 128)
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        #expect(bitmap.pixelsWide > 0)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("peek-home-body.png"))
        }
    }

    @Test func noticeButtonsReachTheirOwnersAndClear() {
        let h = Harness()
        defer { h.cleanUp() }
        let notch = h.surfaces.notch
        var removed: [String] = []
        var dismissed = 0
        var actions = notch.noticeActions
        actions.removeLearnedWord = { removed.append($0) }
        actions.dismissMeeting = { dismissed += 1 }
        actions.joinMeeting = { nil }
        notch.noticeActions = actions
        notch.ownInputs.learnedDictationWord = "Helpii"
        notch.actions.removeLearnedWord()
        #expect(removed == ["Helpii"] && notch.ownInputs.learnedDictationWord == nil)
        notch.ownInputs.meetingCountdown = NotchMeetingCountdown(title: "x", startsAt: Date(), hasJoinAction: true)
        notch.actions.dismissMeeting()
        #expect(dismissed == 1 && notch.ownInputs.meetingCountdown == nil)
    }
}

@MainActor
@Suite(.serialized)
struct MissionControlTests {
    @Test func aFailedChildReadHoldsTheYieldAndNoValueDoesNot() {
        #expect(dockIdentifiers(from: [.identifier("a"), .failure]) == nil)
        #expect(dockIdentifiers(from: [.identifier("mc"), .failure]) == ["mc", nil])
        #expect(dockIdentifiers(from: [.identifier("a"), .ignored]) == ["a", nil])

        let h = Harness()
        defer { h.cleanUp() }
        h.dockIdentifiers = ["mc"]
        h.startCursorAndNotch()
        let surfaces = h.surfaces!
        surfaces.beginMissionControlWatch()
        surfaces.pollMissionControl()
        h.dockIdentifiers = nil
        surfaces.pollMissionControl()
        h.advance(0.5)
        surfaces.pollMissionControl()
        #expect(surfaces.missionWatch != nil)
        #expect(surfaces.notch.shell.pickerYield.isAny)
        surfaces.setPickerYield(.missionControl, active: false)
    }

    @Test func thePickerWatchYieldsOnlyForWindowSelectionThroughTheTail() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let surfaces = h.surfaces!
        surfaces.beginWindowPickerWatch()

        // Crosshair: only covering top-layer windows. Nothing yields.
        h.captureUI = CaptureUIAnalyzer.state(windows: [.init(ownerName: "screencapture", layer: 25, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))], displays: [CGRect(x: 0, y: 0, width: 100, height: 100)])
        #expect(h.captureUI.isCaptureUIOnScreen && !h.captureUI.isWindowSelectionActive)
        surfaces.pollPickerWatch()
        #expect(!surfaces.notch.shell.pickerYield.isWindowPicker)

        // Window pick: another capture window. It yields, and a pass without it does not end that.
        h.captureUI = CaptureUIState(isCaptureUIOnScreen: true, isWindowSelectionActive: true)
        surfaces.pollPickerWatch()
        #expect(surfaces.notch.shell.pickerYield.isWindowPicker)
        h.captureUI = CaptureUIState(isCaptureUIOnScreen: true, isWindowSelectionActive: false)
        surfaces.pollPickerWatch()
        #expect(surfaces.notch.shell.pickerYield.isWindowPicker)

        // Gone: holds through the 0.3 s tail, then finishes.
        h.captureUI = CaptureUIState()
        h.advance(0.1)
        surfaces.pollPickerWatch()
        #expect(surfaces.notch.shell.pickerYield.isWindowPicker)
        h.advance(0.3)
        surfaces.pollPickerWatch()
        #expect(!surfaces.notch.shell.pickerYield.isWindowPicker)
    }

    @Test func aRestartKeepsWhatARunningWatchSaw() {
        let h = Harness()
        defer { h.cleanUp() }
        h.captureUI = CaptureUIState(isCaptureUIOnScreen: true, isWindowSelectionActive: true)
        h.startCursorAndNotch()
        let surfaces = h.surfaces!
        surfaces.beginWindowPickerWatch()
        surfaces.pollPickerWatch()
        surfaces.beginWindowPickerWatch()
        h.captureUI = CaptureUIState()
        h.advance(0.4)
        surfaces.pollPickerWatch()  // lastSeen survived the restart, so the tail is already over.
        #expect(!surfaces.notch.shell.pickerYield.isWindowPicker)
    }

    @Test func watchYieldsWhileOpenAndStopsAfterClose() {
        let h = Harness()
        defer { h.cleanUp() }
        h.dockIdentifiers = ["mc"]
        h.startCursorAndNotch()
        let surfaces = h.surfaces!
        surfaces.beginMissionControlWatch()
        surfaces.pollMissionControl()
        #expect(surfaces.notch.shell.pickerYield.isAny)
        h.dockIdentifiers = ["other"]
        surfaces.pollMissionControl()
        #expect(surfaces.missionWatch != nil)
        h.advance(0.5)
        surfaces.pollMissionControl()
        #expect(surfaces.missionWatch == nil)
        #expect(!surfaces.notch.shell.pickerYield.isAny)
    }

    @Test func unknownEndsAfterTimeoutWithoutYield() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let surfaces = h.surfaces!
        surfaces.beginMissionControlWatch()
        surfaces.pollMissionControl()
        #expect(!surfaces.notch.shell.pickerYield.isAny)
        h.advance(1)
        surfaces.pollMissionControl()
        #expect(surfaces.missionWatch == nil)
    }
}

@MainActor
@Suite(.serialized)
struct EdgeContentTests {
    @Test func thumbnailLoaderCoalescesAndCaches() async {
        let loader = SurfacesFileThumbnails()
        var calls = 0
        var finish: ((NSImage?) -> Void)?
        loader.generate = { _, done in
            calls += 1
            finish = done
        }
        var received = 0
        loader.loadThumbnail(path: "/a") { _ in received += 1 }
        loader.loadThumbnail(path: "/a") { _ in received += 1 }
        #expect(calls == 1)
        finish?(NSImage(size: NSSize(width: 4, height: 4)))
        await Task.yield()
        for _ in 0..<5 where received < 2 { try? await Task.sleep(nanoseconds: 5_000_000) }
        #expect(received == 2)
        #expect(loader.cached(path: "/a") != nil)
        loader.loadThumbnail(path: "/a") { _ in received += 1 }
        #expect(calls == 1 && received == 3)
    }

    @Test func requestOutcomes() {
        let retry = HelpiiCardFooterRequest.failed(reason: nil)
        #expect(EdgeDeckHost.requestOutcome(retry, title: retry.buttons[0].title) == .followUp(JobCopy.retryVisibleAsk))
        #expect(EdgeDeckHost.requestOutcome(.extraUsage, title: "x") == .none)
    }

    @Test func showMeOnAJobsReadyCardGoesToWork() {
        let h = Harness()
        defer { h.cleanUp() }
        let ready = HelpiiCardFooterRequest.ready(.nothing)
        #expect(ready.buttons(isJob: true).map(\.title) == ready.buttons.map(\.title) + ["Show me"])
        #expect(ready.buttons(isJob: false).map(\.title) == ready.buttons.map(\.title))
        #expect(HelpiiCardFooterRequest.failed(reason: nil).buttons(isJob: true).map(\.title) == ["Retry"])
        let host = EdgeDeckHost(environment: h.environment, sound: h.sound, isYielding: { false }, notchScreen: { nil }, areVisualsSuppressed: { false })
        var actions = ArcCardActions()
        host.applyLateActions(&actions, item: deckItem(subject: .job(id: "1", isOffered: false)), jobID: "1", late: host.late, features: h.environment.features, sound: h.sound)
        actions.requestButton(ready, "Show me")
        #expect(h.work.shownMe == ["1"])
        #expect(h.work.followUps.isEmpty)
    }

    @Test func cardsComeFromTheJobAndFallBackWithoutOne() {
        let cards = SurfacesJobCards(job: { _ in nil }, task: { _ in nil }, helpiiName: { $0 == "sam" ? "Sam" : nil })
        let helpii = cards.cardContent(for: deckItem(subject: .helpii(slug: "sam")))
        #expect(helpii.title == "Sam")
    }

    @Test func hostUsesProviderAndLateActions() {
        let h = Harness()
        defer { h.cleanUp() }
        let edge = h.surfaces.edge
        let provider = SurfacesJobCards(job: { _ in nil }, task: { _ in nil }, helpiiName: { _ in "Named" })
        edge.cardProvider = provider
        var started: [String] = []
        var late = EdgeDeckLateActions()
        late.startOffered = { started.append($0) }
        late.holdKeysLabel = { "Control + Option" }
        edge.lateActions = late
        let item = deckItem(subject: .job(id: "1", isOffered: false))
        let actions = edge.cardActions(for: item)
        #expect(actions.holdKeysLabel == "Control + Option")
        actions.startNow()
        #expect(started == ["1"])
        #expect(h.sound.chimes.last?.0 == .agentLaunch)
        #expect(h.work.seen == ["1"])
    }

    @Test func showcaseFlagReachesTheModel() {
        let h = Harness()
        defer { h.cleanUp() }
        h.surfaces.edge.setTourShowcase(true)
        #expect(h.surfaces.edge.engine.model.isTourShowcase)
        h.surfaces.edge.setTourShowcase(false)
        #expect(!h.surfaces.edge.engine.model.isTourShowcase)
    }
}

@MainActor
private final class RecordingGuidePanel: PermissionGuidePanelHosting {
    var shown: [(PermissionKind, CGRect)] = []
    var moved: [CGRect] = []
    var hidden = 0
    func show(kind: PermissionKind, frame: CGRect, onDragStarted: @escaping () -> Void, onDragCompleted: @escaping () -> Void) { shown.append((kind, frame)) }
    func move(to frame: CGRect) { moved.append(frame) }
    func hide() { hidden += 1 }
}

@MainActor
private final class RecordingTourPanels: TourPanelHosting {
    var cards: [(String, CGPoint)] = []
    var clicks: [String: () -> Void] = [:]
    var starting: [String] = []
    var tucked: [[String]] = []
    var faded: [[String]] = []
    var pills: [TourNextQuestion] = []
    var tap: ((Int) -> Void)?
    var hiddenPills = 0
    var toasts: [String] = []
    func showCard(key: String, job: TourJob, origin: CGPoint, hostSize: CGSize, reduceMotion: Bool, onClick: @escaping () -> Void) {
        cards.append((key, origin))
        clicks[key] = onClick
    }
    func showStarting(key: String) { starting.append(key) }
    func tuckCards(keys: [String]) { tucked.append(keys) }
    func fadeCards(keys: [String]) { faded.append(keys) }
    func showPills(_ pills: [TourNextQuestion], onTap: @escaping (Int) -> Void, onClear: @escaping () -> Void) {
        self.pills = pills
        tap = onTap
    }
    func hidePills() { hiddenPills += 1 }
    func toast(_ text: String) { toasts.append(text) }
}

@MainActor
@Suite(.serialized)
struct OnboardingBridgeTests {
    private let settings = PermissionGuideTracker.Window(ownerBundleID: PermissionGuideTiming.systemSettingsBundleID, frame: CGRect(x: 100, y: 300, width: 800, height: 600), layer: 0)

    @Test func trackerPicksLargestSettingsWindowAndClampsPanel() {
        let small = PermissionGuideTracker.Window(ownerBundleID: PermissionGuideTiming.systemSettingsBundleID, frame: CGRect(x: 0, y: 0, width: 200, height: 200), layer: 0)
        let other = PermissionGuideTracker.Window(ownerBundleID: "com.apple.finder", frame: CGRect(x: 0, y: 0, width: 2000, height: 2000), layer: 0)
        let tiny = PermissionGuideTracker.Window(ownerBundleID: PermissionGuideTiming.systemSettingsBundleID, frame: CGRect(x: 0, y: 0, width: 900, height: 900), layer: 25)
        #expect(PermissionGuideTracker.best([small, other, tiny, settings]) == settings)
        #expect(PermissionGuideTracker.best([other]) == nil)
        // Inside the window, over the content column, 14 above its bottom edge.
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = PermissionGuideTracker.panelFrame(settings: settings.frame, visible: visible, style: .dragToAllow)
        #expect(frame.size == CGSize(width: 518, height: 112))
        #expect(frame.minX == 100 + 170 + (630 - 518) * 0.5 - 8 && frame.minY == 314)
        #expect(PermissionGuideTracker.panelFrame(settings: settings.frame, visible: visible, style: .callout).size == CGSize(width: 430, height: 84))
        let bound = PermissionGuideTracker.panelFrame(
            settings: settings.frame, visible: visible, style: .dragToAllow, boundary: PermissionGuideBoundary(topOffset: 200, dropTargetOffset: 150))
        #expect(bound.minY == CGFloat(588))
        let low = PermissionGuideTracker.panelFrame(settings: CGRect(x: -300, y: -100, width: 300, height: 300), visible: visible, style: .dragToAllow)
        #expect(low.minX == 12 && low.minY == 12)
    }

    @Test func trackerFiltersBySizeAndFindsSheets() {
        // Wider than 220 and taller than 180.
        let narrow = PermissionGuideTracker.Window(ownerBundleID: PermissionGuideTiming.systemSettingsBundleID, frame: CGRect(x: 0, y: 0, width: 220, height: 900), layer: 0)
        #expect(PermissionGuideTracker.best([narrow]) == nil)
        // Under 0.42 of the area and meeting the main window.
        let sheet = PermissionGuideTracker.Window(ownerBundleID: PermissionGuideTiming.systemSettingsBundleID, frame: CGRect(x: 300, y: 500, width: 400, height: 300), layer: 0)
        let apart = PermissionGuideTracker.Window(ownerBundleID: PermissionGuideTiming.systemSettingsBundleID, frame: CGRect(x: 2000, y: 2000, width: 400, height: 300), layer: 0)
        let big = PermissionGuideTracker.Window(ownerBundleID: PermissionGuideTiming.systemSettingsBundleID, frame: CGRect(x: 300, y: 500, width: 600, height: 500), layer: 0)
        #expect(PermissionGuideTracker.hasSheet([settings, sheet], over: settings))
        #expect(!PermissionGuideTracker.hasSheet([settings, apart], over: settings))
        #expect(!PermissionGuideTracker.hasSheet([settings, big], over: settings))
    }

    @Test func coachPointsFollowTheGuidePanel() {
        let panel = CGRect(x: 300, y: 314, width: 518, height: 112)
        let drag = PermissionCoachPresentation.forGuide(kind: .accessibility, style: .dragToAllow, panel: panel, settingsFrame: settings.frame, boundary: nil)
        #expect(!drag.showsBubble && drag.autoDismissAfter == nil)
        #expect(drag.launchOrigin == CGPoint(x: 818 - 72, y: 426 - 30))
        #expect(drag.start == CGPoint(x: 300 + 88, y: 314 + 36) && drag.neutralPoint == drag.start)
        #expect(drag.target == CGPoint(x: panel.midX, y: min(900 - 184, 426 + 208)))
        let toggle = PermissionCoachPresentation.forGuide(kind: .microphone, style: .callout, panel: panel, settingsFrame: settings.frame, boundary: nil)
        #expect(toggle.launchOrigin == CGPoint(x: 818 - 52, y: panel.midY + 2))
        #expect(toggle.start == CGPoint(x: 350, y: panel.midY))
        #expect(toggle.target == CGPoint(x: 418, y: min(716, 596)))
        let bound = PermissionCoachPresentation.guideTarget(style: .dragToAllow, panel: panel, settingsFrame: settings.frame, boundary: PermissionGuideBoundary(topOffset: 200, dropTargetOffset: 150))
        #expect(bound == CGPoint(x: panel.midX, y: 750))
    }

    @Test func handoffOpensPaneThenStartsGuideAndExpires() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let panel = RecordingGuidePanel()
        var windows: [PermissionGuideTracker.Window] = []
        let guide = SurfacesPermissionGuide(
            host: panel, scheduler: h.scheduler, cursor: h.surfaces.cursor, windows: { windows }, screenFrame: { CGRect(x: 0, y: 0, width: 1440, height: 900) })
        var opened: [URL] = []
        guide.openURL = { opened.append($0) }
        guide.transitioned(.promptedBySystem, kind: .accessibility)
        #expect(!guide.isOpenButtonRevealed)
        h.scheduler.advance(by: 1)
        #expect(guide.isOpenButtonRevealed)
        windows = [settings]
        guide.tick()
        #expect(opened.count == 1 && panel.shown.isEmpty)
        h.scheduler.advance(by: 0.2)
        guide.tick()
        #expect(panel.shown.isEmpty)
        h.scheduler.advance(by: 0.3)
        guide.tick()
        #expect(panel.shown.count == 1 && opened.count == 1)
        guide.clear()
        guide.transitioned(.promptedBySystem, kind: .microphone)
        windows = []
        h.scheduler.advance(by: 20.1)
        guide.tick()
        #expect(!guide.isOpenButtonRevealed)
    }

    @Test func screenContentHasNoGuideAndAFrontmostGateHides() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let panel = RecordingGuidePanel()
        var front = true
        let guide = SurfacesPermissionGuide(
            host: panel, scheduler: h.scheduler, cursor: h.surfaces.cursor, windows: { [settings] in [settings] }, screenFrame: { CGRect(x: 0, y: 0, width: 1440, height: 900) },
            isSettingsFrontmost: { front })
        guide.transitioned(.openedSystemSettings, kind: .screenContent)
        guide.tick()
        #expect(panel.shown.isEmpty)
        guide.transitioned(.openedSystemSettings, kind: .accessibility)
        guide.tick()
        #expect(panel.shown.count == 1)
        front = false
        guide.tick()
        #expect(panel.hidden == 1)
        guide.clear()
    }

    @Test func screenRecordingWaitsForFirstProbeThenUsesBoundary() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        final class Tracker: PermissionGuideBoundaryTracking {
            var waiting = true
            var value: PermissionGuideBoundary?
            var resets = 0
            func update(window: PermissionGuideTracker.Window) {}
            func isAwaitingFirstProbe(window: PermissionGuideTracker.Window) -> Bool { waiting }
            func boundary(window: PermissionGuideTracker.Window) -> PermissionGuideBoundary? { value }
            func reset() { resets += 1 }
        }
        let tracker = Tracker()
        let panel = RecordingGuidePanel()
        let guide = SurfacesPermissionGuide(
            host: panel, scheduler: h.scheduler, cursor: h.surfaces.cursor, windows: { [settings] in [settings] }, screenFrame: { CGRect(x: 0, y: 0, width: 1440, height: 900) })
        guide.boundaryTracker = tracker
        guide.transitioned(.openedSystemSettings, kind: .screenRecording)
        guide.tick()
        #expect(panel.shown.isEmpty)
        tracker.waiting = false
        tracker.value = PermissionGuideBoundary(topOffset: 200, dropTargetOffset: 150)
        guide.tick()
        #expect(panel.shown.count == 1 && panel.shown[0].1.minY == 900 - 200 - 112)
        #expect(h.surfaces.cursor.coachPresentation?.target.y == 750)
        guide.clear()
        #expect(tracker.resets > 0)
    }

    @Test func pillsShareARowThenStackWhenTooWide() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 760)
        let row = TourPillLayout.frames(sizes: [CGSize(width: 100, height: 40), CGSize(width: 60, height: 40)], screen: screen, visible: visible)
        #expect(row[0].minX == 500 - 82 && row[1].minX == row[0].maxX + 4 && row[0].midY == 380)
        let wide = CGSize(width: 500, height: 40)
        let stack = TourPillLayout.frames(sizes: [wide, wide], screen: screen, visible: visible)
        #expect(stack[0].midX == 500 && stack[1].midX == 500)
        #expect(stack[0].minY - stack[1].minY == 44)
    }

    @Test func guideFollowsSettingsThenClearsOnGrant() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let panel = RecordingGuidePanel()
        var windows = [settings]
        let guide = SurfacesPermissionGuide(
            host: panel, scheduler: h.scheduler, cursor: h.surfaces.cursor, windows: { windows }, screenFrame: { CGRect(x: 0, y: 0, width: 1440, height: 900) })
        guide.transitioned(.openedSystemSettings, kind: .accessibility)
        guide.tick()
        #expect(panel.shown.count == 1 && panel.shown[0].0 == .accessibility)
        #expect(h.surfaces.cursor.coachPresentation?.kind == .accessibility)
        #expect(h.surfaces.cursor.coachPresentation?.text == PermissionKind.accessibility.coachLine)
        windows[0].frame.origin.x = 200
        guide.tick()
        #expect(panel.moved.count == 1)
        guide.granted(.accessibility)
        #expect(panel.hidden == 1 && guide.activeKind == nil)
        #expect(h.surfaces.cursor.coachPresentation == nil)
    }

    @Test func relaunchRunsHelperThenQuitsAndStaysOnFailure() {
        var ran: (String, [String])?
        var quits = 0
        SurfacesPermissionGuide.relaunch(pid: 42, appPath: "/A.app", run: { ran = ($0, $1) }, quit: { quits += 1 })
        #expect(ran?.0 == "/bin/sh" && ran?.1 == PermissionCopy.relaunchArguments(pid: 42, appPath: "/A.app"))
        #expect(quits == 1)
        struct Fail: Error {}
        SurfacesPermissionGuide.relaunch(pid: 42, appPath: "/A.app", run: { _, _ in throw Fail() }, quit: { quits += 1 })
        #expect(quits == 1)
    }

    @Test func coachAutoDismissesOnlyItsOwnPresentation() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let cursor = h.surfaces.cursor
        cursor.presentPermissionCoach(PermissionCoachPresentation(kind: .microphone, start: CGPoint(x: 10, y: 10), target: CGPoint(x: 50, y: 50), autoDismissAfter: 1))
        #expect(cursor.controllers[0].coach.pose != nil)
        cursor.presentPermissionCoach(PermissionCoachPresentation(kind: .screenRecording, start: CGPoint(x: 10, y: 10), target: CGPoint(x: 50, y: 50), autoDismissAfter: 5))
        h.advance(2)
        #expect(cursor.coachPresentation?.kind == .screenRecording)
        h.advance(4)
        #expect(cursor.coachPresentation == nil)
    }

    @Test func powerUpPulseCounts() {
        let h = Harness()
        defer { h.cleanUp() }
        h.surfaces.cursor.powerUpPulse(direction: .removed)
        #expect(h.surfaces.cursor.content.powerUpCelebrationPulseID == 1)
        #expect(h.surfaces.cursor.content.powerUpCelebrationLastDirection == .removed)
    }

    @Test func tourLockFollowsTheMachine() {
        let h = Harness()
        defer { h.cleanUp() }
        let onboarding = h.surfaces.onboarding
        #expect(onboarding.toolLockResult() == nil)
        onboarding.tour.presentInvite()
        #expect(onboarding.toolLockResult() == OnboardingTutorialMachine.tourLockedToolResult)
    }

    @Test func voiceStateFeedsInterviewAndTurnEnd() {
        let h = Harness()
        defer { h.cleanUp() }
        #expect(OnboardingCoordinator.interviewVoice(.responding) == .responding)
        h.surfaces.onboarding.voiceChanged(from: .idle, to: .processing)
        #expect(h.surfaces.onboarding.tour.interview.voice == .processing)
        h.surfaces.onboarding.voiceChanged(from: .processing, to: .idle)
        #expect(h.surfaces.onboarding.tour.interview.voice == .idle)
    }

    @Test func frontAppTrackerIgnoresOwnProcess() {
        let tracker = HelpiiUsersFrontApp()
        tracker.note(NSRunningApplication.current)
        #expect(tracker.liveApp == nil)
    }

    @Test func hatchEventsDriveThePeek() {
        let h = Harness()
        defer { h.cleanUp() }
        let onboarding = h.surfaces.onboarding
        var landed = 0
        onboarding.handleHatchEvent(.notchShouldExpand, landed: { landed += 1 })
        #expect(h.surfaces.notch.shell.presenter.introHelpiiPeekActive)
        onboarding.handleHatchEvent(.landed, landed: { landed += 1 })
        #expect(landed == 1)
        onboarding.handleHatchEvent(.completed, landed: {})
        #expect(!h.surfaces.notch.shell.presenter.introHelpiiPeekActive)
    }

    private func director(_ h: Harness) -> (SurfacesTourDirector, RecordingTourPanels) {
        let panels = RecordingTourPanels()
        let director = SurfacesTourDirector(
            host: panels, sound: h.sound, scheduler: h.scheduler, now: { h.now }, reduceMotion: { false }, visibleFrame: { CGRect(x: 0, y: 0, width: 1440, height: 875) })
        return (director, panels)
    }

    @Test func rolesRefusedOutsideATour() {
        let h = Harness()
        defer { h.cleanUp() }
        let (director, _) = director(h)
        #expect(director.handle(.tuck) == " not run: neither a tour nor a morning is in progress")
    }

    @Test func cardsStackAtTheLayoutOriginAndToastDuringTour() {
        let h = Harness()
        defer { h.cleanUp() }
        let (director, panels) = director(h)
        director.begin()
        let job = tourJob("Plan Lisbon")
        #expect(director.handle(.job(job)) == nil)
        #expect(panels.cards[0].1 == TourCardLayout.origin(index: 0, cardSize: TopArcLayout.cardSize, visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875)))
        panels.clicks[job.key]?()
        panels.clicks[job.key]?()
        #expect(panels.toasts == [DrawnTourTiming.cardToast])  // Throttled to one.
        #expect(panels.starting.isEmpty)
    }

    @Test func tourEndTucksCardsInTurnThenParksTheUnstarted() {
        let h = Harness()
        defer { h.cleanUp() }
        let (director, panels) = director(h)
        var parked: [String] = []
        director.moveToSuggestions = { parked += $0.map(\.title) }
        director.begin()
        let a = tourJob("A"), b = tourJob("B"), c = tourJob("C")
        for job in [a, b, c] { director.handle(.job(job)) }
        panels.clicks[a.key]?()  // During the tour a click only toasts.
        var finished = false
        director.end { finished = true }
        #expect(panels.tucked == [[a.key]])
        // Small margins: the manual scheduler's clock is not at zero, so sums round differently from products.
        h.advance(0.175)
        #expect(panels.tucked == [[a.key], [b.key]])
        h.advance(0.17)
        #expect(panels.tucked == [[a.key], [b.key], [c.key]])
        #expect(!finished && parked.isEmpty)
        #expect(!h.sound.chimes.contains { $0.0 == .textReceive })
        h.advance(0.6)
        #expect(!finished)  // 0.65 s after the last card.
        h.advance(0.06)
        #expect(finished)
        #expect(h.sound.chimes.contains { $0.0 == .textReceive && $0.1 == 0.35 })
        #expect(parked == ["A", "B", "C"])
        #expect(director.lastParkedCount == 3)
        #expect(panels.faded.isEmpty)  // No 125 s fade on the tour's end; that is the morning brief's.
        h.advance(130)
        #expect(parked == ["A", "B", "C"])
    }

    @Test func tuckRoleParksAtOnceAndTheEndDoesNotParkTwice() {
        let h = Harness()
        defer { h.cleanUp() }
        let (director, panels) = director(h)
        var parked: [[String]] = []
        var started: [String] = []
        director.moveToSuggestions = { parked.append($0.map(\.title)) }
        director.startJob = { started.append($0.title) }
        director.begin()
        let a = tourJob("A"), b = tourJob("B")
        director.handle(.job(a))
        director.handle(.job(b))
        #expect(director.handle(.tuck) == nil)
        h.advance(0.17 + 0.65 + 0.005)
        #expect(panels.tucked == [[a.key], [b.key]])
        #expect(parked == [["A", "B"]])
        var finished = false
        director.end { finished = true }
        #expect(finished)  // Nothing shown: no tuck wait.
        #expect(parked == [["A", "B"]])
        #expect(director.lastParkedCount == 2)
        #expect(started.isEmpty)
    }

    @Test func pillsTimeOutAndTapSendsText() {
        let h = Harness()
        defer { h.cleanUp() }
        let (director, panels) = director(h)
        var sent: [String] = []
        director.sendPillText = { sent.append($0.text) }
        director.begin()
        director.handle(.asks([TourNextQuestion(text: "one"), TourNextQuestion(text: "two")]))
        #expect(panels.pills.count == 2)
        panels.tap?(1)
        #expect(sent == ["two"] && panels.hiddenPills == 1)
        director.handle(.asks([TourNextQuestion(text: "three")]))
        h.advance(121)
        #expect(panels.hiddenPills == 2)
    }

    @Test func showcaseOpensHoldsAndPopsFourApps() {
        let h = Harness()
        defer { h.cleanUp() }
        let (director, _) = director(h)
        var opens: [Bool] = []
        var shows: [Bool] = []
        director.openNotchHome = { opens.append($0) }
        director.edgeShowcase = { shows.append($0) }
        var levels: [Bool] = []
        director.canvasTourLevel = { levels.append($0) }
        director.begin()
        director.handle(.notch)
        #expect(opens == [true] && shows == [true])
        #expect(levels == [true])
        director.handle(.fade)
        #expect(opens == [true, false] && shows == [true, false])
        #expect(levels == [true, false])
    }

    @Test func roleParsing() {
        #expect(SurfacesTourDirector.role(name: "tourtuck", json: nil) == .tuck)
        #expect(SurfacesTourDirector.role(name: "tournotch", json: "\"notch\"") == .notch)
        if case .job(let job)? = SurfacesTourDirector.role(name: "tourjob", json: #"{"title":"T","new_helpii":{"name":"N"}}"#) {
            #expect(job.title == "T" && job.newHelpii?.name == "N")
        } else {
            Issue.record("tourjob did not parse")
        }
        #expect(SurfacesTourDirector.role(name: "tourjob", json: "nope") == nil)
        #expect(SurfacesTourDirector.role(name: "other", json: nil) == nil)
    }

    @Test func driveDemoUsesOwnHostWhenNoBackendGivesOne() async {
        let h = Harness()
        defer { h.cleanUp() }
        let acting = RecordingActing()
        h.surfaces.onboarding.driveActing = acting
        let notch = h.surfaces.notch
        let host = SurfacesDriveHost(notch: notch, sound: h.sound, features: h.environment.features, acting: acting, quiet: { true }, clock: h.surfaces.onboarding.tour.clock)
        host.beginTakeOverOverlay(status: "Getting started")
        #expect(notch.ownInputs.isDriving && notch.ownInputs.customStatusLabel == "Getting started")
        host.click(at: CGPoint(x: 1, y: 2))
        host.typeCharacter("x")
        #expect(acting.clicks == [CGPoint(x: 1, y: 2)] && acting.typed == ["x"])
        host.endTakeOverOverlay()
        #expect(!notch.ownInputs.isDriving && notch.ownInputs.customStatusLabel == nil)
        OnboardingDriveTargets.shared.register("row0.field", CGRect(x: 1, y: 1, width: 2, height: 2))
        #expect(host.rect(forTarget: "row0.field") == CGRect(x: 1, y: 1, width: 2, height: 2))
    }
}

private func deckItem(subject: DeckSubject) -> DeckItem {
    DeckItem(subject: subject, title: "t", state: .writing, isPinned: false)
}

private func tourJob(_ title: String) -> TourJob {
    try! JSONDecoder().decode(TourJob.self, from: Data(#"{"title":"\#(title)"}"#.utf8))
}

@MainActor
private final class RecordingActing: SurfacesDriveActing {
    var clicks: [CGPoint] = []
    var typed: [Character] = []
    func moveCursor(to point: CGPoint) {}
    func cursorPosition() -> CGPoint { .zero }
    func click(at point: CGPoint) { clicks.append(point) }
    func typeCharacter(_ character: Character) { typed.append(character) }
}

@MainActor
@Suite(.serialized)
struct SurfacesPassThreeTests {
    @Test func documentAccessCountsAndSuppresses() {
        let h = Harness()
        defer { h.cleanUp() }
        let notch = h.surfaces.notch
        let defaults = notch.environment.defaults
        #expect(notch.presentDocumentAccessDenied(filePath: NSHomeDirectory() + "/Documents/x.pdf"))
        #expect(notch.ownInputs.documentNotice == NotchDocumentAccessNotice(subtitle: "Let HeyHelpii into your Documents folder", showsDontShowAgain: false))
        #expect(notch.presentDocumentAccessDenied(filePath: "/tmp/y.pdf"))  // One showing: true, not counted.
        notch.ownInputs.documentNotice = nil
        #expect(notch.presentDocumentAccessDenied(filePath: "/tmp/y.pdf"))
        #expect(notch.ownInputs.documentNotice == NotchDocumentAccessNotice(subtitle: "Let HeyHelpii into this file's folder", showsDontShowAgain: true))
        notch.ownInputs.documentNotice = nil
        defaults.set(true, forKey: SurfacesNoticeActions.documentAccessDontShowKey)
        #expect(!notch.presentDocumentAccessDenied(filePath: "/tmp/z.pdf"))
        #expect(SurfacesDocumentAccess.folderName(path: "/U/Library/Mobile Documents/a", home: "/U") == "iCloud Drive")
        #expect(SurfacesDocumentAccess.folderName(path: "/elsewhere/U/Documents/a", home: "/U") == nil)  // by the home prefix, not anywhere
        #expect(SurfacesNoticeActions.documentAccessTitle == "This document is off-limits to HeyHelpii")
    }

    @Test func tourToastGoesToTheCursorBubble() {
        // Calls the stream bubble with 2 s.
        #expect(DrawnTourTiming.toastDuration == 2)
        #expect(HelpiiHandoffChip.rotationDegrees(seed: 11) == 1)
        #expect(HelpiiHandoffGlyph.drive.drawing == .workingMark)
        #expect(SurfacesPowerUpFace.palette.contains(SurfacesPowerUpFace.colorHex(for: "Notes")))
    }
}

/// Onboarding's own paths over fakes.
@MainActor @Suite struct OnboardingWiringTests {
    final class Reveal: OnboardingBackend {
        var quiet: [Bool] = []
        var beats: [RevealBeat] = []
        func startInterviewSession(opener: String) {}
        func sendInterviewAnswer(_ text: String, note: String) {}
        func endInterviewSession() {}
        func interviewReplyState() -> (replyDone: Bool, quiet: Double) { (true, 9) }
        func buildStarterPlan(_ request: OnboardingStarterPlanRequest) async throws -> OnboardingStarterPlanResponse { .init() }
        func starterPlanRequest(transcript: [OnboardingInterviewTranscriptLine]) -> OnboardingStarterPlanRequest { .init(interview: transcript) }
        func applyStarterPlan(_ plan: OnboardingStarterPlanResponse) -> [String] { [] }
        func hasStarterCast() -> Bool { true }
        func beginDrawnTour(noteJSON: String) {}
        func drawnTourSnapshot() -> (liveDrawing: Bool, streaming: Bool, voiceIdle: Bool) { (false, false, true) }
        func endDrawnTour(outcome: DrawnTourWaitLoop.Outcome) {}
        func revealBeats() -> [RevealBeat] { beats }
        func drawSnapshot() -> DrawStageSnapshot { DrawStageSnapshot() }
        func clearAnnotations() {}
        func clearCanvasIfDrawingVisible() {}
        func voiceEffect(_ effect: TutorialEffect) {}
        var driveHost: (any OnboardingDriveHost)? { nil }
        var firstName: String? { nil }
        func revealSpeechQuiet() -> Bool? { quiet.isEmpty ? true : quiet.removeFirst() }
        /// Reads in turn; holds the last. Nil: no reading.
        var counts: [(arrived: Int, began: Int)]?
        func speechAudioCounts() -> (arrived: Int, began: Int)? {
            guard let next = counts?.first else { return nil }
            if counts!.count > 1 { counts!.removeFirst() }
            return next
        }
    }

    private func spin(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<2000 {
            if condition() { return true }
            await Task.yield()
        }
        return condition()
    }

    @Test func aRevealBeatWaitsForAudioThenForQuiet() async {
        let h = Harness()
        let reveal = Reveal()
        h.surfaces.onboarding.backend = reveal
        // Read before the line; no audio; arrived; played. Then speaking, then quiet.
        reveal.counts = [(0, 0), (0, 0), (1, 0), (1, 1)]
        reveal.quiet = [false, false, false, false, true, true, true]
        var began = 0
        let beat = RevealBeat(key: "opener", fallback: "Hello", wait: 12)
        let ok = await h.surfaces.onboarding.speakReveal(beat, line: nil) {
            began += 1
            #expect(reveal.counts?.count == 1)  // Not before playback began.
        }
        #expect(ok)
        #expect(began == 1)
        #expect(h.companion.spoken == ["Hello"])
        #expect(reveal.quiet.count <= 1)  // It read through the speaking part to the quiet ending.
    }

    @Test func audioThatNeverArrivesEndsTheRun() async {
        let h = Harness()
        let reveal = Reveal()
        h.surfaces.onboarding.backend = reveal
        reveal.counts = [(0, 0)]
        var began = false
        let ok = await h.surfaces.onboarding.speakReveal(RevealBeat(key: "intro", fallback: "x", wait: 30), line: nil) { began = true }
        #expect(!ok)
        #expect(!began)
    }

    @Test func theHomeRevealDoesNotCutItsOwnSpeech() async {
        let h = Harness()
        let onboarding = h.surfaces.onboarding
        let reveal = Reveal()
        onboarding.backend = reveal
        reveal.beats = RevealBeat.plan(starterNames: [], extraCount: 0, helpiis: [])
        // Each beat: one not-quiet reading, then the two quiet ones of 0.2 s.
        reveal.quiet = Array(repeating: [false, false, true, true, true], count: reveal.beats.count).flatMap { $0 }
        onboarding.tour.debugJump(to: .finale)
        onboarding.tour.advance(from: .finale)
        #expect(onboarding.tour.holdingHome)
        #expect(h.companion.interrupts == 0)
        #expect(await spin { !onboarding.tour.machine.sendOffInProgress })
        #expect(h.companion.spoken.count == reveal.beats.count)
        #expect(h.companion.interrupts >= 1)
        #expect(onboarding.tour.machine.phase == .inactive)
    }

    @Test func aDeniedMicrophoneOffersOpen() {
        let h = Harness()
        h.permissions.granted = []
        let onboarding = h.surfaces.onboarding
        onboarding.requestPermission(.microphone)
        #expect(onboarding.permissions.status(.microphone) == .prompting)
        h.permissions.denied = [.microphone]
        onboarding.refreshPermissions()
        #expect(onboarding.permissions.status(.microphone) == .denied)
        #expect(onboarding.permissions.card?.primaryActionTitle == "Open")
        #expect(onboarding.permissions.card?.isPrimaryActionEnabled == true)
    }

    @Test func anAlertLeftOpenSettlesIntoOpenAtExpiry() {
        let h = Harness()
        h.permissions.granted = [.microphone]
        let onboarding = h.surfaces.onboarding
        onboarding.refreshPermissions()
        h.settingsFrontmost = false
        onboarding.requestPermission(.accessibility)
        #expect(onboarding.permissions.status(.accessibility) == .prompting)
        h.scheduler.advance(by: 21)
        #expect(onboarding.permissions.status(.accessibility) == .denied)
    }

    @Test func settingsComingForwardMovesToWaitingThenLeavingOffersReopen() {
        let h = Harness()
        h.permissions.granted = [.microphone, .accessibility]
        let onboarding = h.surfaces.onboarding
        onboarding.refreshPermissions()
        h.settingsFrontmost = true
        h.settingsWindowList = [.init(ownerBundleID: PermissionGuideTiming.systemSettingsBundleID, frame: CGRect(x: 0, y: 0, width: 800, height: 600), layer: 0)]
        onboarding.guide.openURL = { _ in }
        onboarding.requestPermission(.screenRecording)
        h.scheduler.advance(by: 1)
        #expect(onboarding.permissions.status(.screenRecording) == .waitingInSettings)
        onboarding.refreshPermissions()
        h.settingsFrontmost = false
        onboarding.refreshPermissions()
        #expect(onboarding.permissions.status(.screenRecording) == .restartRequired)
        #expect(onboarding.permissions.card?.primaryActionTitle == "Quit & Reopen HeyHelpii")
        var reopened = false
        onboarding.quitAndReopen = { reopened = true }
        onboarding.requestPermission(.screenRecording)
        #expect(reopened)
    }

    @Test func screenContentRunsTheTestScreenshot() async {
        let h = Harness()
        h.permissions.granted = [.microphone, .accessibility, .screenRecording]
        let onboarding = h.surfaces.onboarding
        onboarding.refreshPermissions()
        h.permissions.probeSucceeds = false
        onboarding.requestPermission(.screenContent)
        #expect(onboarding.permissions.status(.screenContent) == .prompting)
        #expect(await spin { onboarding.permissions.status(.screenContent) == .denied })
        #expect(h.permissions.requested.isEmpty)
        #expect(onboarding.permissions.card?.primaryActionTitle == "Try Again")
        h.permissions.probeSucceeds = true
        onboarding.requestPermission(.screenContent)
        #expect(await spin { onboarding.permissions.status(.screenContent) == .granted })
        #expect(h.permissions.probes == 2)
    }

    @Test func theIntroHandoffPinsTheWelcomeAndTheCardDismissesIt() {
        let h = Harness()
        h.startCursorAndNotch()
        let onboarding = h.surfaces.onboarding
        onboarding.handOffIntroToNotch()
        let presenter = h.surfaces.notch.shell.presenter
        #expect(presenter.introHomeWelcomeActive)
        #expect(!onboarding.flags.hasDismissedIntro)
        onboarding.acknowledgePermissionIntro()
        #expect(onboarding.flags.hasDismissedIntro)
        #expect(onboarding.flags.hasAcknowledgedPermissionIntro)
        #expect(!h.surfaces.notch.shell.presenter.introHomeWelcomeActive)
    }

    @Test func withNoVideoAShakeHasNothingToSkip() {
        let h = Harness()
        h.startCursorAndNotch()
        let onboarding = h.surfaces.onboarding
        onboarding.startOnboarding()
        #expect(!onboarding.sequence.showOnboardingVideo)
        #expect(!h.surfaces.cursor.onShake())
    }

    @Test func reopenBringsAttentionToTheIntro() {
        let h = Harness()
        var posted = 0
        let observer = NotificationCenter.default.addObserver(forName: OnboardingNotification.requestIntroAttention, object: nil, queue: nil) { _ in posted += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        #expect(h.surfaces.onboarding.handleReopen())
        #expect(posted == 1)
    }

    @Test func aClickOnTheNotchDuringTheTourToastsThrottled() {
        let h = Harness()
        let onboarding = h.surfaces.onboarding
        var bubbles: [String] = []
        onboarding.tourDirector.cursorBubble = { text, _ in bubbles.append(text) }
        onboarding.beginDrawnTour(noteJSON: "{}")
        onboarding.tourDirector.notchClicked()
        onboarding.tourDirector.notchClicked()
        #expect(bubbles == [DrawnTourTiming.notchToast])
    }

    @Test func theMicPickerListsDevicesAndWritesTheSharedKey() {
        let h = Harness()
        let env = h.surfaces.onboarding.tourPageEnvironment(accent: .red, accentCG: CGColor(gray: 1, alpha: 1))
        #expect(env.microphoneName == TourCopy.micDefaultRow)
        env.onSelectMicrophone("mic-1")
        #expect(h.environment.defaults.string(forKey: "selectedMicrophoneCaptureDeviceID") == "mic-1")
        let after = h.surfaces.onboarding.tourPageEnvironment(accent: .red, accentCG: CGColor(gray: 1, alpha: 1))
        #expect(after.selectedMicrophoneMissing)
        #expect(after.microphoneName == TourCopy.micDisconnected)
    }
}

@MainActor @Suite struct HandoffChipTests {
    @Test func theStocksAreFixed() {
        #expect(HelpiiHandoffChip.stocks.count == 7)
        #expect(HelpiiHandoffChip.stocks[0] == ("#D7E5FF", "#1B3A8C"))
        #expect(HelpiiHandoffChip.stocks[5] == ("#FFC7E1", "#7A1F35"))
        #expect(HelpiiHandoffChip.otherStock == ("#F3E9CC", "#2D5BE3"))
        #expect(HelpiiHandoffChip.rotationDegrees(seed: 11) == 1)
    }

    @Test func everyPictureDrawsOnItsPaper() throws {
        let row = HStack(spacing: 18) {
            ForEach(Array(HelpiiHandoffGlyph.allCases.enumerated()), id: \.offset) { index, glyph in
                HelpiiHandoffChip(glyph: glyph, stock: index, seed: 11 + index, size: 56)
            }
        }
        .padding(24)
        .background(Color.black)
        let renderer = ImageRenderer(content: row)
        renderer.scale = 2
        let rep = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("handoff-chips.png"))
        }
        #expect(rep.pixelsWide > 600)
    }

    @Test func eachGlyphHasItsOwnDrawing() {
        #expect(HelpiiHandoffGlyph.drive.drawing == .workingMark)
        #expect(HelpiiHandoffGlyph.macStep.drawing == .laptopWithFace)
        #expect(HelpiiHandoffGlyph.heyHelpii.drawing == .face)
        guard case .symbol(let hand) = HelpiiHandoffGlyph.yourTurn.drawing else {
            Issue.record("yourTurn is a symbol")
            return
        }
        #expect(hand == "hand.raised" && NSImage(systemSymbolName: hand, accessibilityDescription: nil) != nil)
    }

    @Test func theLaptopHoldsTheFaceOnItsScreen() {
        let rect = CGRect(x: 0, y: 0, width: 19, height: 19)
        let laptop = HelpiiHandoffLaptopShape().path(in: rect).boundingRect
        let screen = HelpiiHandoffLaptopShape.screenRect(in: rect)
        let face = HelpiiBrandMarkShape().path(in: HelpiiHandoffLaptopShape.faceRect(in: rect)).boundingRect
        #expect(rect.contains(laptop) && laptop.contains(screen))
        // The face's ink stays inside the screen's inner edge (the outline's line is centred on the screen rect).
        let edge = HelpiiHandoffChip.glyphLineWidth / 2
        let faceLine = HelpiiHandoffChip.glyphLineWidth * HelpiiHandoffGlyphView.faceLineScale
        #expect(screen.insetBy(dx: edge, dy: edge).contains(face.insetBy(dx: -faceLine / 2, dy: -faceLine / 2)))
        #expect(face.width > screen.width * 0.4)
    }

    private func brandMarks(in view: NSView) -> [HelpiiBrandMarkNSView] {
        (view as? HelpiiBrandMarkNSView).map { [$0] } ?? view.subviews.flatMap(brandMarks(in:))
    }

    @Test func chipsKeepTheirSizeAndTheDriveChipPlaysTheWorkingLoop() {
        for glyph in HelpiiHandoffGlyph.allCases {
            let host = NSHostingView(rootView: HelpiiHandoffChip(glyph: glyph, stock: 0, seed: 11, size: 28))
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize == CGSize(width: 28, height: 28), "\(glyph)")
            let marks = brandMarks(in: host)
            if glyph == .drive {
                #expect(marks.count == 1 && marks.allSatisfy(\.isWorking))
            } else {
                #expect(marks.isEmpty)
            }
        }
    }
}

