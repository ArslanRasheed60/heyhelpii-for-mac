import AppKit
import Foundation
import SwiftUI
import Testing
@testable import HomeWindowKit

final class MemoryDefaults: HeyHelpiiWindowDefaultsStore {
    var values: [String: Any] = [:]
    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}

@Test func keyStringsRoundTrip() {
    #expect(HeyHelpiiWindowKey.main.rawValue == "heyhelpii:main")
    #expect(HeyHelpiiWindowKey.settings.rawValue == "heyhelpii:settings")
    #expect(HeyHelpiiWindowKey(rawValue: "helpii:ana") == .helpii(slug: "ana"))
    #expect(HeyHelpiiWindowKey(rawValue: "job:7") == .job(id: "7"))
    #expect(HeyHelpiiWindowKey(rawValue: "other") == nil)
}

@Test func defaultsKeyNames() {
    #expect(HeyHelpiiWindowDefaultsKey.frame == "helpii.heyHelpiiWindow.frame.v1")
    #expect(HeyHelpiiWindowDefaultsKey.sidebarShown == "helpii.heyHelpiiWindow.sidebarShown.v1")
    #expect(HeyHelpiiWindowDefaultsKey.documentWidth == "helpii.heyHelpiiWindow.documentWidth.v1")
}

@MainActor @Test func modelDefaultsAndPersistence() {
    let defaults = MemoryDefaults()
    let model = HeyHelpiiWindowModel(defaults: defaults)
    #expect(model.isSidebarShown)
    #expect(model.documentWidth == 540)
    model.setSidebarShown(false)
    #expect(defaults.values[HeyHelpiiWindowDefaultsKey.sidebarShown] as? Bool == false)
    model.setDocumentWidth(proposed: 900, windowWidth: 1200)
    #expect(model.documentWidth == 796)
    #expect(defaults.values[HeyHelpiiWindowDefaultsKey.documentWidth] == nil)
    model.persistDocumentWidth()
    #expect(defaults.values[HeyHelpiiWindowDefaultsKey.documentWidth] as? Double == 796)

    let reloaded = HeyHelpiiWindowModel(defaults: defaults)
    #expect(!reloaded.isSidebarShown)
    #expect(reloaded.documentWidth == 796)
}

@MainActor @Test func sidebarNonBoolFallsBackToTrue() {
    let defaults = MemoryDefaults()
    defaults.values[HeyHelpiiWindowDefaultsKey.sidebarShown] = "no"
    #expect(HeyHelpiiWindowModel(defaults: defaults).isSidebarShown)
}

@MainActor @Test func settingsRemembersAndRestoresKey() {
    let model = HeyHelpiiWindowModel(defaults: MemoryDefaults(), selectedKey: "job:1")
    model.select(HeyHelpiiWindowKey.settingsRaw)
    #expect(model.keyBeforeSettings == "job:1")
    model.leaveSettings()
    #expect(model.selectedKey == "job:1")
}

@MainActor @Test func validationFallsBackWhenGone() {
    let model = HeyHelpiiWindowModel(defaults: MemoryDefaults(), selectedKey: "job:1")
    model.validateSelection { _ in true }
    #expect(model.selectedKey == "job:1")
    model.validateSelection { _ in false }
    #expect(model.selectedKey == HeyHelpiiWindowKey.mainRaw)
}

@MainActor @Test func droppedFilesDedupeAndConsume() {
    let model = HeyHelpiiWindowModel(defaults: MemoryDefaults())
    model.appendDroppedFiles(["/a", "/b", "/a"])
    model.appendDroppedFiles(["/b", "/c"])
    #expect(model.droppedFilePaths == ["/a", "/b", "/c"])
    #expect(model.consumeDroppedFiles() == ["/a", "/b", "/c"])
    #expect(model.droppedFilePaths.isEmpty)
}

@MainActor @Test func pendingExpiresStrictlyAfter90() {
    let model = HeyHelpiiWindowModel(defaults: MemoryDefaults())
    let t0 = Date(timeIntervalSince1970: 1000)
    model.appendPendingSent(HeyHelpiiWindowPendingSent(text: "hi", sentAt: t0), forKey: "k", now: t0)
    #expect(model.pendingSent(forKey: "k", now: t0.addingTimeInterval(90)).count == 1)
    #expect(model.pendingSent(forKey: "k", now: t0.addingTimeInterval(90.5)).isEmpty)
}

@MainActor @Test func setDocumentReportsPriorStateAndClearsThread() {
    let model = HeyHelpiiWindowModel(defaults: MemoryDefaults())
    #expect(model.setDocument(path: "/a", threadID: "t") == false)
    #expect(model.documentThreadID == "t")
    #expect(model.setDocument(path: "/b", threadID: "t") == true)
    #expect(model.setDocument(path: nil, threadID: "t") == true)
    #expect(model.documentThreadID == nil)
}

private func entry(_ key: String, _ state: HelpiiStickyHeaderState, active: Bool = false, at seconds: TimeInterval) -> HeyHelpiiWindowSidebarEntry {
    HeyHelpiiWindowSidebarEntry(key: key, name: key, state: state, recency: HelpiiEdgeDockRecency(isActive: active, date: Date(timeIntervalSince1970: seconds)), symbolName: "x")
}

@Test func bucketsAndSort() {
    let buckets = HeyHelpiiWindowSidebarEntries(
        entries: [
            entry("job:q", .queued, at: 1),
            entry("job:w", .working, at: 2),
            entry("job:n", .needsYou, at: 3),
            entry("job:p", .pinning, at: 4),
            entry("job:d", .done, at: 5),
            entry("job:f", .failed, at: 9),
            entry("job:i", .idle, at: 6),
            entry("job:a", .stopped, active: true, at: 0),
        ],
        recentKeys: ["job:d", "job:f", "job:q", "job:a"]
    )
    #expect(buckets.working.map(\.key) == ["job:p", "job:n", "job:w", "job:q"])
    #expect(buckets.recents.map(\.key) == ["job:a", "job:f", "job:d"])
    #expect(buckets.earlier.map(\.key) == ["job:i"])
}

@Test func tagsAndCaseOrder() {
    #expect(HelpiiStickyHeaderState.allCases.map(\.rawValue) == Array(0...9))
    #expect(HelpiiStickyHeaderState.working.sidebarTag == "working")
    #expect(HelpiiStickyHeaderState.queued.sidebarTag == "queued")
    #expect(HelpiiStickyHeaderState.needsYou.sidebarTag == "you")
    #expect(HelpiiStickyHeaderState.failed.sidebarTag == "oops")
    #expect(HelpiiStickyHeaderState.new.sidebarTag == "new")
    #expect(HelpiiStickyHeaderState.done.sidebarTag == nil)
    #expect(HelpiiStickyHeaderState.pinning.sidebarTag == nil)
}

@Test func rowSeedAndJitter() {
    // 7 → (7*31+97)&0xffff = 314 → (314*31+98)&0xffff = 9832.
    #expect(HeyHelpiiWindowRowMath.seed(forKey: "ab") == 9832)
    #expect(HeyHelpiiWindowRowMath.jitter(seed: 9832) == Double(9832 % 7) - 3)
    #expect(HeyHelpiiWindowRowMath.glyphRotationDegrees(seed: 3, isHovered: true, isSelected: false) == 0)
    #expect(HeyHelpiiWindowRowMath.glyphRotationDegrees(seed: 6, isHovered: true, isSelected: false) == 3 * -1.4)
    #expect(HeyHelpiiWindowRowMath.glyphRotationDegrees(seed: 6, isHovered: true, isSelected: true) == 0)
    #expect(HeyHelpiiWindowRowMath.rowRotationDegrees(isSelected: true) == -0.7)
    #expect(HeyHelpiiWindowRowMath.glyphScale(isHovered: true, isSelected: false) == 1.08)
}

/// Buckets hold Helpiis and jobs only, so it never draws twice.
@Test func mainEntryIsNotBucketed() {
    let buckets = HeyHelpiiWindowSidebarEntries(
        entries: [.main(state: .working), .main(), entry("job:d", .done, at: 1), entry(HeyHelpiiWindowKey.settingsRaw, .idle, at: 2)],
        recentKeys: ["job:d"]
    )
    #expect(buckets.working.isEmpty)
    #expect(buckets.recents.map(\.key) == ["job:d"])
    #expect(buckets.earlier.isEmpty)
}

/// For Recents rows: a job always moves to Earlier, a Helpii unless pinned, the main thread never.
@Test func onlyMovableRecentsGetTheXmark() {
    func make(_ key: String, pinned: Bool = false) -> HeyHelpiiWindowSidebarEntry {
        HeyHelpiiWindowSidebarEntry(key: key, name: key, state: .done, recency: HelpiiEdgeDockRecency(isActive: false, date: .distantPast), symbolName: "x", isPinned: pinned)
    }
    #expect(make("job:7").isMovableToEarlier)
    #expect(make("job:7", pinned: true).isMovableToEarlier)
    #expect(make("helpii:ana").isMovableToEarlier)
    #expect(!make("helpii:ana", pinned: true).isMovableToEarlier)
    #expect(!HeyHelpiiWindowSidebarEntry.main().isMovableToEarlier)
    #expect(!make(HeyHelpiiWindowKey.settingsRaw).isMovableToEarlier)
}

/// The row `xmark` animates with spring(0.38, 0.86); the Earlier toggle with the gel spring at 0.25.
@Test func sidebarAnimationsBelongToTheirControls() {
    #expect(HeyHelpiiWindowSidebarAnimation.moveToEarlierResponse == 0.38)
    #expect(HeyHelpiiWindowSidebarAnimation.moveToEarlierDamping == 0.86)
    #expect(HeyHelpiiWindowSidebarAnimation.earlierToggleResponse == 0.25)
    #expect(HeyHelpiiWindowSidebarAnimation.moveToEarlier == .spring(response: 0.38, dampingFraction: 0.86, blendDuration: 0))
    #expect(HeyHelpiiWindowSidebarAnimation.earlierToggle == .spring(response: 0.25, dampingFraction: 1, blendDuration: 0))
}

@Test func paperFillsFromTable() {
    #expect(HelpiiPaperStock.allCases.count == 8)
    let sky = HelpiiPaperStock.sky.fill
    #expect(abs(sky.red - 0xD7 / 255.0) < 0.001 && abs(sky.green - 0xE5 / 255.0) < 0.001 && abs(sky.blue - 1) < 0.001)
    #expect(HelpiiPaperStock.cream.fillHex == "#F3E9CC")
}

@Test func usageNumbers() {
    let usage = HeyHelpiiWindowUsage(agentUsed: 3, agentLimit: 10, voiceUsed: 0, voiceLimit: 0, isVoiceUnlimited: true, resetsPhrase: "soon")
    #expect(usage.accessibilityValue == "3 of 10 agent messages. Unlimited voice messages.")
    #expect(usage.arcFraction == 0.3)
    let empty = HeyHelpiiWindowUsage(agentUsed: 0, agentLimit: 10, voiceUsed: 1, voiceLimit: 2, isVoiceUnlimited: false, resetsPhrase: "")
    #expect(empty.accessibilityValue == "0 of 10 agent messages. 1 of 2 voice messages.")
    #expect(HeyHelpiiWindowUsage(agentUsed: 0, agentLimit: 10, voiceUsed: 0, voiceLimit: 10, isVoiceUnlimited: false, resetsPhrase: "").arcFraction == 0.03)
}

@Test func initialsAndDuration() {
    #expect(HeyHelpiiWindowFormat.initials(name: "ada lovelace") == "AL")
    #expect(HeyHelpiiWindowFormat.initials(name: "x.y@z.com") == "XY")
    #expect(HeyHelpiiWindowFormat.initials(name: nil) == "?")
    #expect(HeyHelpiiWindowFormat.duration(5) == "5s")
    #expect(HeyHelpiiWindowFormat.duration(65) == "1m 5s")
    #expect(HeyHelpiiWindowFormat.duration(3660) == "1h 01m")
}

@Test func dateSeparatorWords() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let locale = Locale(identifier: "en_US")
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(HeyHelpiiWindowFormat.dateSeparator(now, now: now, calendar: calendar, locale: locale).day == "Today")
    #expect(HeyHelpiiWindowFormat.dateSeparator(now.addingTimeInterval(-86400), now: now, calendar: calendar, locale: locale).day == "Yesterday")
    let older = HeyHelpiiWindowFormat.dateSeparator(now.addingTimeInterval(-5 * 86400), now: now, calendar: calendar, locale: locale)
    #expect(older.day.contains("Jan"))
    #expect(older.time.hasPrefix(" at "))
}

@Test func sendPlanStrings() throws {
    #expect(HeyHelpiiWindowSendPlan(rawText: "  \n", files: [], target: .companion, input: .typed) == nil)
    let main = try #require(HeyHelpiiWindowSendPlan(rawText: " hi ", files: [], target: .companion, input: .typed))
    #expect(main.text == "hi")
    #expect(main.source == nil)
    #expect(main.appNote == "The user typed this to you in your conversation, from the HeyHelpii window.")
    let job = try #require(HeyHelpiiWindowSendPlan(rawText: "go", files: ["/a", "/b"], target: .job(id: "7", name: "Report"), input: .voice))
    #expect(job.source == "voice_direct")
    #expect(job.identifier == "job_id: 7")
    #expect(job.appNote == "[App] From the HeyHelpii window, the user voice a message directly to the job \"Report\" (with 2 files), which HeyHelpii forwarded unchanged: \"go\". It is not yours to answer; that agent handles it.")
    let helpii = try #require(HeyHelpiiWindowSendPlan(rawText: "", files: ["/a"], target: .helpii(slug: "ana", name: "Ana"), input: .typed))
    #expect(helpii.source == "typed_direct")
    #expect(helpii.identifier == "helpii_slug: ana")
    #expect(helpii.appNote?.contains("directly to Ana (with 1 file), which") == true)
}

@Test func documentRoutes() {
    #expect(HeyHelpiiDocumentRoute.route(path: "/a/B.PDF") == .pdf)
    for ext in ["png", "jpg", "jpeg", "gif", "tiff", "heic", "webp", "bmp", "svg"] {
        #expect(HeyHelpiiDocumentRoute.route(path: "/a.\(ext)") == .image)
    }
    for ext in ["html", "htm", "xhtml"] { #expect(HeyHelpiiDocumentRoute.route(path: "/a.\(ext)") == .html) }
    #expect(HeyHelpiiDocumentRoute.route(path: "/a.md") == .markdown)
    #expect(HeyHelpiiDocumentRoute.route(path: "/a.zip") == .quickLook)
    #expect(HeyHelpiiDocumentRoute.route(path: "/a.xlsx", spreadsheetExtensions: ["xlsx"]) == .spreadsheet)
}

@MainActor @Test func documentRequestsGoThroughTheOpener() {
    let model = HeyHelpiiWindowModel(defaults: MemoryDefaults())
    model.requestOpenDocument(path: "/a", threadID: nil)
    #expect(model.documentPath == "/a")
    var opened: String?
    model.documentOpener = { path, _ in opened = path }
    model.requestOpenDocument(path: "/b", threadID: nil)
    #expect(opened == "/b")
    #expect(model.documentPath == "/a")
}

@MainActor @Test func closingClearsTheDocumentAndFullScreen() {
    let model = HeyHelpiiWindowModel(defaults: MemoryDefaults())
    _ = model.setDocument(path: "/a.md", threadID: "t")
    model.isFullScreen = true
    model.windowClosed()
    #expect(model.documentPath == nil)
    #expect(model.documentThreadID == nil)
    #expect(!model.isFullScreen)
}

/// The transcript jumps to the newest row when the person sends (seen live: a send stayed out of view).
@Suite struct TranscriptScrollTests {
    @Test func theNewestSentRowIsFound() {
        let now = Date()
        let rows = HeyHelpiiWindowThreadRows.build(
            stored: [HeyHelpiiWindowTurn(id: "t1", date: now.addingTimeInterval(-60), prompt: "first", replySegments: ["one"])],
            pending: [HeyHelpiiWindowPendingSent(text: "second", sentAt: now)])
        let id = HeyHelpiiWindowThreadRows.lastSentRowID(rows)
        #expect(id?.hasPrefix("pending-") == true)
        #expect(HeyHelpiiWindowThreadRows.lastSentRowID([]) == nil)
    }
}

@Suite struct ConsentLabelRowTests {
    @Test func storedAndPendingConsentMessagesShowTheirLabels() {
        let now = Date()
        let rows = HeyHelpiiWindowThreadRows.build(
            stored: [HeyHelpiiWindowTurn(
                id: "t1", date: now.addingTimeInterval(-60), prompt: "[Helpii handled this step on your screen] HeyHelpii drove it", replySegments: ["ok"])],
            pending: [HeyHelpiiWindowPendingSent(text: "Not now. Finish it without taking over my Mac, and tell me what you did get done.", sentAt: now)])
        let sent = rows.compactMap { row -> String? in
            if case .sent(let text) = row.kind { return text }
            return nil
        }
        #expect(sent == ["HeyHelpii did this on your Mac", "You said not now"])
    }
}

@Suite struct ChangeLookMenuTests {
    @Test func onlyAHelpiiHasALookToChange() {
        #expect(HeyHelpiiWindowLookMenu.slug(forKey: HeyHelpiiWindowKey.helpii(slug: "pat").rawValue) == "pat")
        #expect(HeyHelpiiWindowLookMenu.slug(forKey: HeyHelpiiWindowKey.job(id: "j1").rawValue) == nil)
        #expect(HeyHelpiiWindowLookMenu.slug(forKey: HeyHelpiiWindowKey.main.rawValue) == nil)
        #expect(HeyHelpiiWindowLookMenu.slug(forKey: "") == nil)
        #expect(HeyHelpiiWindowLookMenu.title == "Change look…")
    }
}

@Suite struct ChecklistFontTests {
    @Test func aChecklistIsSetInTheRepliesBodySize() throws {
        for compact in [false, true] {
            let text = HeyHelpiiProseStyle.attributedText([.paragraph("Plain words")], compact: compact)
            let font = try #require(text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
            #expect(HeyHelpiiProseStyle.checklistSize(compact: compact) == font.pointSize)
        }
    }
}

/// Seen live: right-clicking the header's character did nothing, because the portrait takes no clicks and the header's
/// drag view underneath got the event. With a menu the character must be hit by SwiftUI (which shows the menu), not the
/// drag view.
@MainActor @Suite struct ChangeLookHitTests {
    private func hitAtTheCharacter(changeLook: ((String) -> Void)?) -> NSView? {
        let header = HeyHelpiiWindowColumnHeader(
            key: HeyHelpiiWindowKey.helpii(slug: "pat").rawValue, title: "Pat", subtitle: "Helper", symbolName: "sparkles", glyph: nil,
            sidebarShown: true, changeLook: changeLook
        )
        let height = HeyHelpiiWindowMetrics.columnHeaderHeight
        let host = NSHostingView(rootView: header.frame(width: 500, height: height))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 500, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let point = CGPoint(x: HeyHelpiiWindowGeometry.titleLeading(sidebarShown: true) + 11, y: height / 2)
        return host.hitTest(point)
    }

    @Test func theCharacterTakesTheClickWhenItHasAMenu() {
        // Control: with no menu the drag view underneath takes it, which is what hid the menu.
        #expect(hitAtTheCharacter(changeLook: nil) is HeyHelpiiWindowDragView)
        #expect(!(hitAtTheCharacter(changeLook: { _ in }) is HeyHelpiiWindowDragView))
    }
}
