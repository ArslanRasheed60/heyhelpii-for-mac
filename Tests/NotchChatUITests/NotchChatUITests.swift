import HelpiiDesign
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import NotchChatUI

@MainActor
final class ManualScheduler: NotchChatScheduling {
    var items: [(at: TimeInterval, work: NotchChatScheduledWork, action: @MainActor () -> Void)] = []
    var now: TimeInterval = 0

    func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> NotchChatScheduledWork {
        let work = NotchChatScheduledWork()
        items.append((now + seconds, work, action))
        return work
    }

    func advance(to time: TimeInterval) {
        now = time
        while let index = items.indices.filter({ items[$0].at <= time }).min(by: { items[$0].at < items[$1].at }) {
            let item = items.remove(at: index)
            if !item.work.isCancelled { item.action() }
        }
    }
}

@MainActor
final class RecordingHost: NotchTextComposerHost {
    var submits: [(String, [URL], NotchTextComposerContext)] = []
    var awaited = 0
    var dismissals: [String] = []
    var submitted = 0
    var extra: [Int] = []
    var counts: [Int] = []
    var suspended: [Bool] = []
    func submitText(_ text: String, attachments: [URL], context: NotchTextComposerContext) { submits.append((text, attachments, context)) }
    func markAwaitingExplicitAgentFollowUp() { awaited += 1 }
    func dismissComposer(reason: String, context: NotchTextComposerContext) { dismissals.append(reason) }
    func composerDidSubmit(context: NotchTextComposerContext) { submitted += 1 }
    func setExtraLineCount(_ count: Int, context: NotchTextComposerContext) { extra.append(count) }
    func setAttachmentCount(_ count: Int, context: NotchTextComposerContext) { counts.append(count) }
    func setComposerSuspended(_ value: Bool) { suspended.append(value) }
}

@MainActor
final class RecordingServices: NotchChatServices {
    var chats: [(String, [URL])] = []
    var followUps: [(String, String)] = []
    var opened: [NotchChatSessionOpenVia] = []
    var events: [(String, [String: String])] = []
    var earlier = 0
    func openChatSessionIfNeeded(via: NotchChatSessionOpenVia) { opened.append(via) }
    func submitChat(text: String, attachments: [URL]) { chats.append((text, attachments)) }
    func submitFollowUp(entry: HeyHelpiiChatHandOff, text: String, attachments: [URL], note: String) { followUps.append((text, note)) }
    func loadEarlierPage() { earlier += 1 }
    func retryLoadingConversation() {}
    func openAgent(for entry: HeyHelpiiChatHandOff) {}
    func open(url: URL) {}
    var documents: [(String, String?)] = []
    func openDocument(path: String, threadID: String?) { documents.append((path, threadID)) }
    func revealInFinder(url: URL) {}
    func copyToClipboard(_ text: String) {}
    func expandToWindow(from: String, key: String?) {}
    func replayDrawing(lessonID: String, onWhiteBoard: Bool) {}
    func removeHandOff(_ entry: HeyHelpiiChatHandOff) {}
    func actionSummary(for message: HeyHelpiiConversationMessage) -> String? { nil }
    func telemetry(_ event: String, _ properties: [String: String]) { events.append((event, properties)) }
}

private func url(_ n: Int) -> URL { URL(fileURLWithPath: "/tmp/f\(n).png") }
private let t0 = Date(timeIntervalSince1970: 1_000_000)

@Suite struct ComposerMetricsTests {
    @Test func widthFormula() {
        typealias M = NotchTextComposerMetrics
        #expect(M.surfaceWidth(availableWidth: 400, measured: 10) == 384)
        #expect(M.surfaceWidth(availableWidth: nil, measured: 300) == 300)
        #expect(M.surfaceWidth(availableWidth: 0, measured: 0) == 360)
        #expect(M.chrome(attachVisible: true) == 88)
        #expect(M.chrome(attachVisible: false) == 54)
        #expect(M.inputWidth(surfaceWidth: 360, attachVisible: true) == 272)
        #expect(M.inputWidth(surfaceWidth: 100, attachVisible: true) == 220)
    }

    @Test func heightClampsToEightLines() {
        typealias M = NotchTextComposerMetrics
        #expect(M.inputHeight(lines: 0, lineHeight: 16) == 22)
        #expect(M.inputHeight(lines: 3, lineHeight: 16) == 54)
        #expect(M.inputHeight(lines: 20, lineHeight: 16) == 134)
        #expect(M.extraLines(1) == 0 && M.extraLines(4) == 3 && M.extraLines(0) == 0)
    }

    @Test func placeholders() {
        typealias M = NotchTextComposerMetrics
        #expect(M.placeholder(context: .textResponseFollowUp, isAgentFollowUp: true) == "ask a follow-up…")
        #expect(M.placeholder(context: .notchTakeover, isAgentFollowUp: true) == "follow up with agent…")
        #expect(M.placeholder(context: .notchTakeover, isAgentFollowUp: false) == "ask HeyHelpii…")
        #expect(NotchChatComposerMetrics.placeholder(isFollowUp: true) == "Follow up…")
        #expect(NotchChatComposerMetrics.placeholder(isFollowUp: false) == "Ask HeyHelpii…")
        #expect(M.agentFollowUpTarget(firstActiveJobName: "  ") == "this agent")
        #expect(M.agentFollowUpTarget(firstActiveJobName: " Bob ") == "Bob")
        #expect(M.attachHelp(isFull: true) == "Up to 10 files")
    }

    @Test func draftTakesPrefixAndReportsOverflow() {
        var draft = NotchComposerDraft()
        let first = draft.add((0..<8).map(url))
        let second = draft.add((8..<13).map(url))
        #expect(first == false)
        #expect(second == true)
        #expect(draft.attachments.count == 10)
        #expect(draft.attachments.last == url(9))
        #expect(draft.isFull)
    }

    @Test func canSendTrimsAndAcceptsAttachmentsOnly() {
        var draft = NotchComposerDraft(text: " \n ")
        #expect(!draft.canSend)
        draft.add([url(1)])
        #expect(draft.canSend)
    }

    @Test func lineMeasurer() {
        #expect(NotchComposerLineMeasurer.lines(of: "", width: 200) == 1)
        #expect(NotchComposerLineMeasurer.lines(of: "a", width: 200) == 1)
        #expect(NotchComposerLineMeasurer.lines(of: "a\n", width: 200) == 2)
        #expect(NotchComposerLineMeasurer.lines(of: "a\nb\nc", width: 200) == 3)
        #expect(NotchComposerLineMeasurer.lines(of: String(repeating: "word ", count: 60), width: 100) > 3)
    }

    @Test func focusRetry() {
        var state = NotchFocusRetryState()
        for _ in 0..<12 { let took = state.takeGentleAttempt(); #expect(took) }
        let extra = state.takeGentleAttempt()
        #expect(!extra)
        var moved = NotchFocusRetryState()
        moved.noteOtherAppActivated()
        let movedTook = moved.takeGentleAttempt()
        #expect(!moved.mayForceFocus && !movedTook)
    }

    @Test func chatComposerExtraHeight() {
        #expect(NotchChatComposerMetrics.extraHeight(measured: 50) == 0)
        #expect(NotchChatComposerMetrics.extraHeight(measured: 80) == 16)
        #expect(!NotchChatComposerMetrics.shouldPublish(extraHeight: 10.4, current: 10))
        #expect(NotchChatComposerMetrics.shouldPublish(extraHeight: 10.6, current: 10))
        #expect(NotchChatComposerMetrics.verticalCentering(lineHeight: 16) == 7)
    }

    @Test func voicePlateCopy() {
        #expect(NotchVoicePlate.title(.idle, shortcut: "FN") == "Hold fn to talk")
        #expect(NotchVoicePlate.title(.listening, shortcut: "x") == "Listening… release to send")
        #expect(NotchVoicePlate.help(shortcut: "fn", hasEntry: true) == "Hold fn to follow up")
        #expect(NotchVoicePlate.help(shortcut: "fn", hasEntry: false) == "Hold fn to talk to HeyHelpii")
    }

    @Test func pasteFileNameAndWrite() throws {
        #expect(NotchClipboardImageAttachments.fileName(epochMilliseconds: 123, ext: "png") == "helpii-paste-123.png")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let board = NSPasteboard(name: .init("notchchatui-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setData(Data([1, 2, 3]), forType: .init("com.compuserve.gif"))
        let urls = NotchClipboardImageAttachments.writeImages(from: board, directory: dir, now: Date(timeIntervalSince1970: 1))
        #expect(urls.map(\.lastPathComponent) == ["helpii-paste-1000.gif"])
        #expect(try Data(contentsOf: urls[0]) == Data([1, 2, 3]))
    }
}

@MainActor @Suite struct ComposerModelTests {
    @Test func capNoticeHidesAfter2_5AndRetriggerExtends() {
        let scheduler = ManualScheduler()
        let model = NotchTextComposerModel(context: .notchTakeover, host: nil, scheduler: scheduler)
        model.addAttachments((0..<11).map(url))
        #expect(model.capNotice.isVisible)
        scheduler.advance(to: 2)
        model.removeAttachment(url(0))
        model.addAttachments([url(20), url(21)])
        scheduler.advance(to: 2.5)
        #expect(model.capNotice.isVisible)
        scheduler.advance(to: 4.5)
        #expect(!model.capNotice.isVisible)
    }

    @Test func sendInAgentFollowUpTakeover() {
        let host = RecordingHost()
        let model = NotchTextComposerModel(context: .notchTakeover, host: host, scheduler: ManualScheduler(), isAgentFollowUp: true)
        model.setText("  hi ")
        model.addAttachments([url(1)])
        model.send()
        #expect(host.awaited == 1)
        #expect(host.submits.first?.0 == "hi")
        #expect(host.submits.first?.1 == [url(1)])
        #expect(host.submitted == 1)
        #expect(model.draft == NotchComposerDraft())
        #expect(host.counts.last == 0)
    }

    @Test func emptySendDoesNothing() {
        let host = RecordingHost()
        NotchTextComposerModel(context: .notchTakeover, host: host, scheduler: ManualScheduler()).send()
        #expect(host.submits.isEmpty && host.submitted == 0)
    }

    @Test func followUpContextHasNoAgentStateAndSuspends() {
        let host = RecordingHost()
        let model = NotchTextComposerModel(context: .textResponseFollowUp, host: host, scheduler: ManualScheduler(), isAgentFollowUp: true)
        #expect(!model.isAgentFollowUp)
        model.setText("x")
        #expect(host.suspended.last == true)
        model.setText("")
        #expect(host.suspended.last == false)
        model.isFocused = true
        #expect(host.suspended.last == true)
        model.disappear()
        #expect(host.suspended.last == false)
        #expect(host.extra.last == 0)
    }

    @Test func escapeReasons() {
        let host = RecordingHost()
        NotchTextComposerModel(context: .notchTakeover, host: host, scheduler: ManualScheduler()).escape()
        NotchTextComposerModel(context: .textResponseFollowUp, host: host, scheduler: ManualScheduler()).escape()
        #expect(host.dismissals == ["text_input_field_escape", "text_response_close_button"])
    }

    @Test func chatSendAndFollowUp() {
        let services = RecordingServices()
        let model = NotchChatComposerModel(services: services, scheduler: ManualScheduler())
        model.setText(" hello ")
        model.send()
        #expect(services.opened == [.send])
        #expect(services.opened.first?.rawValue == 5)
        #expect(services.chats.first?.0 == "hello")
        #expect(services.events.first?.0 == "chat_send")
        #expect(services.events.first?.1["has_text"] == "true")

        let entry = HeyHelpiiChatHandOff(kind: .cameBack, title: "t", createdAt: t0)
        let follow = NotchChatComposerModel(services: services, scheduler: ManualScheduler(), followUpEntry: entry)
        follow.setText("more")
        follow.send()
        #expect(services.followUps.first?.0 == "more")
        #expect(services.events.last?.0 == "chat_follow_up_typed")
        #expect(services.opened.count == 1)
    }

    @Test func restoreFiltersMissing() {
        let model = NotchChatComposerModel(services: nil, scheduler: ManualScheduler())
        model.restore(text: "a", attachments: [url(1), url(2)], exists: { $0 == url(2) })
        #expect(model.draft.attachments == [url(2)])
    }
}

@Suite struct AutoDismissTests {
    private func words(_ n: Int) -> String { Array(repeating: "w", count: n).joined(separator: " ") }

    @Test func tiers() {
        typealias D = NotchAutoDismissDuration
        #expect(D.duration(for: "   ") == 10)
        #expect(D.duration(for: words(32)) == 10)
        #expect(D.duration(for: words(33)) == 20)
        #expect(D.duration(for: words(90)) == 20)
        #expect(D.duration(for: words(91)) == 30)
        #expect(D.duration(for: "a\nb\nc") == 10)
        #expect(D.duration(for: "a\nb\nc\nd") == 20)
        #expect(D.duration(for: Array(repeating: "a", count: 8).joined(separator: "\n")) == 20)
        #expect(D.duration(for: Array(repeating: "a", count: 9).joined(separator: "\n")) == 30)
        #expect(D.duration(for: "x", explicit: 42) == 42)
        #expect(D.duration(for: words(91), startedDuringOnboardingTour: true) == 6)
        #expect(D.duration(for: "x", explicit: 3, startedDuringOnboardingTour: true) == 3)
    }

    @Test func lineCountUsesCeilAt74() {
        typealias D = NotchAutoDismissDuration
        #expect(D.lineCount(String(repeating: "a", count: 74)) == 1)
        #expect(D.lineCount(String(repeating: "a", count: 75)) == 2)
        #expect(D.lineCount("") == 1)
        #expect(D.lineCount("\n") == 2)
    }

    @Test func tickSuspendPauseAndExpire() {
        var c = NotchAutoDismissCountdown()
        c.start(duration: 10, now: t0)
        let a = c.tick(now: t0 + 4, isHoverSuspended: false, isComposerSuspended: false)
        #expect(!a)
        #expect(c.remaining == 6)
        #expect(c.progress == 0.6)
        let b = c.tick(now: t0 + 9, isHoverSuspended: true, isComposerSuspended: false)
        #expect(!b)
        #expect(c.remaining == 6)
        let d = c.tick(now: t0 + 14, isHoverSuspended: false, isComposerSuspended: true)
        #expect(!d)
        #expect(c.remaining == 6)
        let e = c.tick(now: t0 + 20, isHoverSuspended: false, isComposerSuspended: false)
        #expect(e)
        #expect(c.remaining == 0)
        var p = NotchAutoDismissCountdown()
        p.start(duration: 10, now: t0)
        p.pause()
        #expect(p.userPaused && p.lastTick == nil)
        let f = p.tick(now: t0 + 100, isHoverSuspended: false, isComposerSuspended: false)
        #expect(!f)
        #expect(p.remaining == 10)
    }

    @Test func controlStrip() {
        #expect(NotchResponseControl.resolve(isCountdownActive: false, userPaused: true, isNotchHovered: true) == .close)
        #expect(NotchResponseControl.resolve(isCountdownActive: true, userPaused: true, isNotchHovered: true) == .dismissPill)
        #expect(NotchResponseControl.resolve(isCountdownActive: true, userPaused: false, isNotchHovered: false) == .clock)
        #expect(NotchResponseControl.resolve(isCountdownActive: true, userPaused: false, isNotchHovered: true) == .pausePill)
        #expect(NotchAutoDismissCountdown.percentValue(progress: 0.421) == "43 percent remaining")
    }

    @Test func finishing() {
        typealias F = NotchResponseFinishAction
        #expect(F.resolve(text: " ", isGuidedClickFollowUpInFlight: false, isChatSessionOpen: true) == .dismissEmpty)
        #expect(F.resolve(text: " ", isGuidedClickFollowUpInFlight: true, isChatSessionOpen: false) == .keepForGuidedClick)
        #expect(F.resolve(text: "x", isGuidedClickFollowUpInFlight: false, isChatSessionOpen: true) == .moveToConversationHistory)
        #expect(F.resolve(text: "x", isGuidedClickFollowUpInFlight: false, isChatSessionOpen: false) == .startCountdown(10))
        #expect(NotchResponseComposerRule.isVisible(startedDuringOnboardingTour: false, tutorialLocked: false, hasFinishedStreaming: true))
        #expect(!NotchResponseComposerRule.isVisible(startedDuringOnboardingTour: true, tutorialLocked: false, hasFinishedStreaming: true))
        #expect(!NotchResponseComposerRule.isVisible(startedDuringOnboardingTour: false, tutorialLocked: true, hasFinishedStreaming: true))
    }
}

@MainActor @Suite struct ResponseModelTests {
    @Test func countdownDismissesAtZeroWith100msTicks() {
        let scheduler = ManualScheduler()
        var nowValue = t0
        let model = NotchTextResponseModel(scheduler: scheduler, clock: { nowValue })
        var reasons: [String] = []
        model.onDismiss = { reasons.append($0) }
        model.text = "hello"
        model.streamingFinished()
        #expect(model.hasFinishedStreaming)
        #expect(model.control == .clock)
        #expect(scheduler.items.first?.at == 0.1)
        for step in 1...99 {
            nowValue = t0 + Double(step) / 10
            scheduler.advance(to: Double(step) / 10)
        }
        #expect(reasons.isEmpty)
        nowValue = t0 + 10.05
        scheduler.advance(to: 10.05)
        #expect(reasons == ["auto_dismiss"])
        #expect(model.text.isEmpty && !model.hasFinishedStreaming)
    }

    @Test func pauseStopsTicking() {
        let scheduler = ManualScheduler()
        let model = NotchTextResponseModel(scheduler: scheduler, clock: { t0 })
        model.text = "x"
        model.streamingFinished()
        model.pause()
        #expect(model.control == .dismissPill)
        scheduler.advance(to: 50)
        #expect(model.countdown.remaining == 10)
    }

    @Test func chatSessionRoutesToHistory() {
        let model = NotchTextResponseModel(scheduler: ManualScheduler())
        var moved: [String] = []
        model.onMoveToHistory = { moved.append($0) }
        model.isChatSessionOpen = true
        model.text = "reply"
        model.streamingFinished()
        #expect(moved == ["reply"])
        #expect(!model.hasFinishedStreaming)
        #expect(model.text.isEmpty)
    }
}

@MainActor @Suite struct ChatSizeTests {
    private func defaults() -> UserDefaults {
        let name = "notchchatui-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test func persistsDeltasAndRemovesAtZero() {
        let d = defaults()
        let store = NotchChatSizeStore(defaults: d)
        store.apply(width: 600, height: 400, screenHeight: 982, top: 32)
        let saved = d.dictionary(forKey: "helpii.notch.chatSize.v1")
        #expect(saved?["width"] as? Double == 100)
        #expect(saved?["height"] as? Double == 38)
        let reloaded = NotchChatSizeStore(defaults: d)
        #expect(reloaded.width == 600)
        #expect(reloaded.height(screenHeight: 982, top: 32) == 400)
        store.reset()
        #expect(d.object(forKey: "helpii.notch.chatSize.v1") == nil)
    }

    @Test func clamps() {
        let store = NotchChatSizeStore(defaults: defaults())
        store.apply(width: 2000, height: 100, screenHeight: 982, top: 32)
        #expect(store.width == 784)
        #expect(store.height(screenHeight: 982, top: 32) == 260)
        store.apply(width: 100, height: 5000, screenHeight: 982, top: 32)
        #expect(store.width == 500)
        #expect(store.height(screenHeight: 982, top: 32) == 848)
    }

    @Test func dragMath() {
        let start = CGSize(width: 500, height: 362)
        let a = CGPoint(x: 100, y: 500), b = CGPoint(x: 110, y: 470)
        #expect(NotchChatResizeDrag.size(edges: .right, startMouse: a, mouse: b, startSize: start) == CGSize(width: 520, height: 362))
        #expect(NotchChatResizeDrag.size(edges: .left, startMouse: a, mouse: b, startSize: start) == CGSize(width: 480, height: 362))
        #expect(NotchChatResizeDrag.size(edges: .bottom, startMouse: a, mouse: b, startSize: start) == CGSize(width: 500, height: 392))
        #expect(NotchChatResizeDrag.size(edges: [.right, .bottom], startMouse: a, mouse: b, startSize: start) == CGSize(width: 520, height: 392))
    }

    @Test func cursorPositions() {
        #expect(NotchChatResizeEdges([.left, .bottom]).cursorPositionRawValue == 6)
        #expect(NotchChatResizeEdges([.right, .bottom]).cursorPositionRawValue == 12)
        #expect(NotchChatResizeEdges.left.cursorPositionRawValue == 2)
        #expect(NotchChatResizeEdges.right.cursorPositionRawValue == 8)
        #expect(NotchChatResizeEdges.bottom.cursorPositionRawValue == 4)
    }

    @Test func gripDragDrivesStore() {
        let view = NotchChatResizeGripView()
        #expect(!view.mouseDownCanMoveWindow)
        #expect(view.acceptsFirstMouse(for: nil))
    }
}

struct MemoryPersistence: HandOffPersisting {
    func load(accountID: String) -> [HeyHelpiiChatHandOff] { [] }
    func save(_ entries: [HeyHelpiiChatHandOff], accountID: String) {}
}

final class Ticking: @unchecked Sendable {
    var date = t0
}

@MainActor @Suite struct HandOffStoreTests {
    @Test func truncationExact() {
        #expect(HandOffTruncation.title(String(repeating: "a", count: 70)).count == 70)
        let long = HandOffTruncation.title(String(repeating: "a", count: 71))
        #expect(long == String(repeating: "a", count: 69) + "…")
        #expect(HandOffTruncation.title("  a   b\nc ") == "a b c")
        #expect(HandOffTruncation.reply(String(repeating: "a", count: 601)) == String(repeating: "a", count: 599) + "…")
        #expect(HandOffTruncation.fullReply(String(repeating: "a", count: 40001)).count == 40000)
        #expect(HandOffTruncation.deliveredText(String(repeating: "a", count: 4001)).count == 4000)
    }

    @Test func capRemovesOldest() {
        let store = HeyHelpiiChatHandOffs(persistence: MemoryPersistence())
        for index in 0..<205 { store.recordStarted(title: "t\(index)") }
        #expect(store.entries.count == 200)
        #expect(store.entries.first?.title == "t5")
    }

    @Test func cameBackDedup3s() {
        let tick = Ticking()
        let store = HeyHelpiiChatHandOffs(persistence: MemoryPersistence(), clock: { tick.date })
        #expect(store.recordCameBack(jobID: "j", title: "t", outcome: .finished) != nil)
        tick.date = t0 + 2.9
        #expect(store.recordCameBack(jobID: "j", title: "t", outcome: .finished) == nil)
        #expect(store.recordCameBack(jobID: "k", title: "t", outcome: .finished) != nil)
        tick.date = t0 + 3
        #expect(store.recordCameBack(jobID: "j", title: "t", outcome: .finished) != nil)
    }

    @Test func interruptedReplyAndConstants() {
        let store = HeyHelpiiChatHandOffs(persistence: MemoryPersistence())
        store.recordInterrupted(jobID: "j", title: "t")
        #expect(store.entries.last?.outcome == .failed)
        #expect(store.entries.last?.replyText == "This stopped when HeyHelpii restarted.")
        #expect(HeyHelpiiChatHandOffs.defaultAgentName == "Your Helpii")
    }

    @Test func filePersistenceUsesSecondsAndContractPath() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let persistence = HandOffFilePersistence(root: root)
        let path = persistence.fileURL(accountID: "a b@c").path
        #expect(path.hasSuffix("/Helpii/HeyHelpiiHistory/a_b_c-handoffs.json"))
        let entry = HeyHelpiiChatHandOff(id: "1", kind: .cameBack, title: "t", createdAt: t0, outcome: .needsYou, answer: .object(["k": .array([.number(1), .null])]))
        persistence.save([entry], accountID: "a b@c")
        #expect(persistence.load(accountID: "a b@c") == [entry])
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: persistence.fileURL(accountID: "a b@c"))) as! [[String: Any]]
        #expect(json[0]["createdAt"] as? Double == 1_000_000)
        #expect(json[0]["kind"] as? String == "cameBack")
        #expect(json[0]["outcome"] as? String == "needsYou")
    }

    @Test func artifactThreadSearchesNewestFirst() {
        let store = HeyHelpiiChatHandOffs(persistence: MemoryPersistence())
        store.recordCameBack(jobID: "a", title: "t", outcome: .finished, artifactEntries: ["/x/y.md"], threadID: "old")
        store.recordCameBack(jobID: "b", title: "t", outcome: .finished, artifactEntries: ["/x/./y.md"], threadID: "new")
        #expect(store.threadID(forArtifactPath: "/x/y.md") == "new")
        #expect(store.threadID(forArtifactPath: "/none") == nil)
    }

    @Test func stampsAndRowRules() {
        func stamp(_ kind: HeyHelpiiChatHandOff.Kind, _ outcome: HeyHelpiiChatHandOff.Outcome? = nil, followUp: Bool = false) -> String? {
            HandOffStamp.resolve(.init(kind: kind, title: "", createdAt: t0, isFollowUp: followUp, outcome: outcome))?.word
        }
        #expect(stamp(.started) == "started")
        #expect(stamp(.started, followUp: true) == "sent")
        #expect(stamp(.cameBack, .finished) == "done")
        #expect(stamp(.cameBack, .failed) == "oops")
        #expect(stamp(.cameBack, .stopped) == "stopped")
        #expect(stamp(.cameBack, .needsYou) == "you")
        let started = HeyHelpiiChatHandOff(kind: .started, title: "", createdAt: t0)
        let failed = HeyHelpiiChatHandOff(kind: .cameBack, title: "", createdAt: t0, outcome: .failed)
        let done = HeyHelpiiChatHandOff(kind: .cameBack, title: "", createdAt: t0, outcome: .finished)
        #expect(HandOffRowRules.showsLiveCardBeforeReply(started, isNewest: true))
        #expect(!HandOffRowRules.showsLiveCardBeforeReply(started, isNewest: false))
        #expect(HandOffRowRules.showsLiveCardAfterReply(failed, isNewest: true))
        #expect(!HandOffRowRules.showsLiveCardAfterReply(done, isNewest: true))
        #expect(HandOffRowRules.shouldFold(done, now: t0 + 5, reduceMotion: false, alreadyFolded: [], hasPlan: true))
        #expect(!HandOffRowRules.shouldFold(done, now: t0 + 6, reduceMotion: false, alreadyFolded: [], hasPlan: true))
        #expect(!HandOffRowRules.shouldFold(done, now: t0, reduceMotion: true, alreadyFolded: [], hasPlan: true))
        #expect(HandOffRowRules.sitesTitle(["a.com"]) == "Read a.com")
        #expect(HandOffRowRules.sitesTitle(["a", "b"]) == "Read 2 sites")
        #expect(HandOffRowRules.textRowTitle(wasCopied: true, app: "X") == "Copied to your clipboard")
        #expect(HandOffRowRules.textRowTitle(wasCopied: false, app: "X") == "Typed into X")
        #expect(HandOffRowRules.textRowTitle(wasCopied: false, app: nil) == "Typed it in")
        #expect(HandOffRowRules.artifactTarget("job:1") == .job("1"))
        #expect(HandOffRowRules.artifactTarget("helpii:s") == .helpii("s"))
        #expect(HandOffRowRules.normalizedFollowUp("“Do it.”") == "do it")
    }
}

@Suite struct MarkdownTests {
    @Test func citationsMoveToSourcesDeduped() {
        let text = "Fact ([A](https://a.com)) and more ([A](https://a.com)) then ([B](https://b.com))."
        let out = ReplyMarkdown.movingCitationsToSources(text)
        #expect(out == "Fact and more then.\n\n## Sources\n\n- [A](https://a.com)\n- [B](https://b.com)")
    }

    @Test func existingSourcesSectionNotDuplicated() {
        let out = ReplyMarkdown.movingCitationsToSources("X ([A](https://a.com))\n\n### Sources\n- y")
        #expect(out == "X\n\n### Sources\n- y")
    }

    @Test func noCitationIsUnchanged() {
        #expect(ReplyMarkdown.movingCitationsToSources("[a](https://a.com)") == "[a](https://a.com)")
    }

    @Test func chartFenceBecomesTable() {
        let out = ReplyMarkdown.convertingChartFences("x\n```chart\ntitle: T\ntype: bar\ncaption: C\nA: 1\nB, 2\nC, d: 3\n```\ny")
        #expect(out.contains("**T**"))
        #expect(out.contains("|---|---|"))
        #expect(out.contains("| A | 1 |"))
        #expect(!out.contains("| B | 2 |"))  // Only `:` separates, so a comma line is no row and a label keeps its comma.
        #expect(out.contains("| C, d | 3 |"))
        #expect(!out.contains("bar"))
        #expect(out.contains("C"))
        #expect(!out.contains("```"))
    }

    @Test func previewFlatten() {
        let input = "# Head\n| a | b |\n|---|---|\n- [ ] no\n- [x] yes\n- [X] also\n* star\n- dash\n```\ncode\n```\n---\nplain"
        #expect(ReplyMarkdown.previewFlatten(input) == "**Head**\na · b\n○ no\n✓ yes\n✓ also\n• star\n• dash\nplain")
    }

    @Test func dropFirstHeadingAndEstimate() {
        #expect(ReplyMarkdown.droppingFirstHeading("\n# T\nbody") == "body")
        #expect(ReplyMarkdown.droppingFirstHeading("body\n# T") == "body\n# T")
        #expect(ReplyMarkdown.estimatedLineCount(String(repeating: "a", count: 53)) == 2)
        #expect(ReplyMarkdown.estimatedLineCount("a\n\nb") == 3)
    }

    @Test func alerts() {
        #expect(ReplyMarkdown.convertingAlerts("> [!NOTE]\n> body") == "> **NOTE** ·\n> body")
    }

    @Test func captionTable() {
        #expect(NotchActionCaption.forTool("web_search") == .init(symbolName: "magnifyingglass", text: "Searched the web"))
        #expect(NotchActionCaption.forTool("do_a_thing") == .init(symbolName: "wrench.and.screwdriver", text: "Used do a thing"))
    }

    @Test func captionParser() {
        let a = NotchActionCaption.parse(summary: "called web_search, recall; sources: a.com, b.com")
        #expect(a.map(\.text) == ["Searched the web (sources: a.com, b.com)", "Searched past chats"])
        let b = NotchActionCaption.parse(summary: "called recall; sources: a.com")
        #expect(b.last == .init(symbolName: "link", text: "Sources: a.com"))
    }
}

@Suite struct TimelineTests {
    private func msg(_ id: String, _ role: HeyHelpiiConversationMessage.Role, _ offset: TimeInterval, sentTo: String? = nil) -> HeyHelpiiConversationMessage {
        .init(id: id, role: role, content: id, createdAt: t0 + offset, sentToAgentName: sentTo)
    }
    private func ids(_ rows: [NotchChatRow]) -> [String] { rows.map(\.id) }

    @Test func separatorOnlyAboveAnHour() {
        let at = t0 + 100_000
        let rows = NotchChatTimeline.rows(.init(messages: [msg("a", .assistant, 0), msg("b", .assistant, 3600), msg("c", .assistant, 7201)], now: at))
        #expect(ids(rows) == ["a", "b", "separator-\(Int((t0 + 7201).timeIntervalSince1970))", "c"])
    }

    @Test func runs() {
        let rows = NotchChatTimeline.rows(.init(messages: [msg("a", .user, 0), msg("b", .user, 1), msg("c", .assistant, 2)], now: t0 + 90_000))
        guard case .message(_, let lastA, let firstA) = rows[0], case .message(_, let lastB, let firstB) = rows[1] else { Issue.record("rows"); return }
        #expect(firstA && !lastA && !firstB && lastB)
    }

    @Test func readDelivered() {
        let delivered = NotchChatTimeline.rows(.init(messages: [msg("u", .user, 0)], now: t0 + 100))
        #expect(delivered.contains(.status("Delivered", key: "sent-status")))
        let read = NotchChatTimeline.rows(.init(messages: [msg("u", .user, 0), msg("r", .assistant, 1)], now: t0 + 100))
        #expect(read.contains(.status("Read", key: "sent-status")))
        #expect(ids(read) == ["u", "sent-status", "r"])
        let old = NotchChatTimeline.rows(.init(messages: [msg("u", .user, 0)], now: t0 + 86_400))
        #expect(!ids(old).contains("sent-status"))
    }

    /// Every message sent to an agent gets its own status row; with no target key there is no live row.
    @Test func sentToRowsForEveryNamedMessage() {
        let rows = NotchChatTimeline.rows(.init(messages: [msg("a", .user, 0, sentTo: "Bob"), msg("b", .user, 1, sentTo: "Bob")], activeAgentTargetKeys: ["Bob"], now: t0 + 90_000))
        #expect(ids(rows) == ["a", "sent-to-a", "b", "sent-to-b"])
    }

    @Test func typingWithin90Seconds() {
        #expect(ids(NotchChatTimeline.rows(.init(messages: [msg("u", .user, 0)], now: t0 + 89))).last == "typing")
        #expect(ids(NotchChatTimeline.rows(.init(messages: [msg("u", .user, 0)], now: t0 + 90))).last != "typing")
        #expect(ids(NotchChatTimeline.rows(.init(messages: [msg("a", .assistant, 0)], now: t0 + 1))).last != "typing")
    }

    @Test func liveReply() {
        #expect(NotchLiveReply.resolve(streamingText: nil, thinkingStatus: "  ", now: t0) == nil)
        #expect(NotchLiveReply.resolve(streamingText: nil, thinkingStatus: " Hm ", now: t0) == .thinking(status: "Hm"))
        guard case .streaming(let message)? = NotchLiveReply.resolve(streamingText: "a\n\nb\n\n", thinkingStatus: nil, now: t0) else { Issue.record("no stream"); return }
        #expect(message.content == "a b")
        #expect(message.source == "text")
    }

    @Test func mergeAttachRules() {
        let messages = [msg("u", .user, 0), msg("r", .assistant, 1), msg("s", .assistant, 10)]
        let cameBack = HeyHelpiiChatHandOff(id: "u", kind: .cameBack, title: "", createdAt: t0)
        #expect(NotchChatTimeline.merge(messages: messages, handOffs: [cameBack]) == [.message(messages[0]), .handOff(cameBack), .message(messages[1]), .message(messages[2])])
        let started = HeyHelpiiChatHandOff(id: "u", kind: .started, title: "", createdAt: t0)
        #expect(NotchChatTimeline.merge(messages: messages, handOffs: [started])[2] == .handOff(started))
        // Assistant anchor: next assistant 9 s away, outside 5 s, stays on the anchor.
        let onAssistant = HeyHelpiiChatHandOff(id: "r", kind: .text, title: "", createdAt: t0)
        #expect(NotchChatTimeline.merge(messages: messages, handOffs: [onAssistant])[2] == .handOff(onAssistant))
    }

    @Test func unanchoredMergesByDate() {
        let messages = [msg("a", .user, 0), msg("b", .assistant, 10)]
        let middle = HeyHelpiiChatHandOff(id: "x", kind: .started, title: "", createdAt: t0 + 5)
        let late = HeyHelpiiChatHandOff(id: "y", kind: .started, title: "", createdAt: t0 + 20)
        #expect(NotchChatTimeline.merge(messages: messages, handOffs: [late, middle]) == [.message(messages[0]), .handOff(middle), .message(messages[1]), .handOff(late)])
    }

    @Test func windowing() {
        let idsList = (0..<200).map(String.init)
        var window = NotchChatWindow()
        #expect(window.startIndex(rowIDs: idsList) == 160)
        let held = window.loadEarlier(rowCount: 200)
        #expect(held == .heldRows)
        #expect(window.shownRowCount == 80)
        let server = window.loadEarlier(rowCount: 80)
        #expect(server == .server)
        window.topRowID = "60"   // distance 140 ≤ 80 + 80
        #expect(window.startIndex(rowIDs: idsList) == 60)
        window.topRowID = "30"   // distance 170 > 160
        #expect(window.startIndex(rowIDs: idsList) == 120)
    }

    @Test func scrollThresholds() {
        #expect(NotchChatScrollRules.isAwayFromBottom(contentHeight: 1000, bottomInset: 0, offsetY: 500, containerHeight: 379))
        #expect(!NotchChatScrollRules.isAwayFromBottom(contentHeight: 1000, bottomInset: 0, offsetY: 500, containerHeight: 380))
        #expect(NotchChatScrollRules.isNearTop(offsetY: 239, topInset: 0))
        #expect(!NotchChatScrollRules.isNearTop(offsetY: 240, topInset: 0))
    }

    @Test func peekTelemetry() {
        #expect(NotchPeekRules.closeTelemetry(openedOnTab: "chat", openSeconds: 2.9) == nil)
        let event = NotchPeekRules.closeTelemetry(openedOnTab: "chat", openSeconds: 3.14)
        #expect(event?.action == "opened_chat")
        #expect(event?.openSeconds == 3.1)
    }
}

@MainActor @Suite struct ChatModelTests {
    @Test func earlierPagingHeldThenServer() {
        let services = RecordingServices()
        let store = HeyHelpiiChatHandOffs(persistence: MemoryPersistence())
        let composer = NotchChatComposerModel(services: services, scheduler: ManualScheduler())
        let model = NotchChatViewModel(handOffs: store, composer: composer, services: services, liveWork: nil, clock: { t0 + 200_000 })
        model.messages = (0..<50).map { .init(id: "m\($0)", role: .assistant, content: "x", createdAt: t0 + Double($0)) }
        #expect(model.shownRows.count == 40)
        model.loadEarlier(trigger: "scroll")
        #expect(model.shownRows.count == 50)
        #expect(services.events.last?.1["source"] == "held_rows")
        model.loadEarlier(trigger: "button")
        #expect(services.earlier == 1 && model.isWaitingForEarlierPage)
        model.loadEarlier(trigger: "scroll")
        #expect(services.earlier == 1)
        model.earlierPageFinished(hasMore: false)
        #expect(!model.isWaitingForEarlierPage)
        #expect(services.events.last?.1["trigger"] == "button")
        #expect(services.events.last?.1["page_count"] == "2")
    }
}

/// Offscreen layout: hosting views measured with no window and no app activation.
@MainActor @Suite struct OffscreenLayoutTests {
    private func fit<V: View>(_ view: V, width: CGFloat = 536) -> CGSize {
        let host = NSHostingView(rootView: view.frame(width: width))
        host.frame = CGRect(x: 0, y: 0, width: width, height: 800)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    /// Build list 51: the notch draws the laptop screen 96 by 62 under its header; with the drawing gone, only the
    /// header.
    @Test func drawingRowIsAThumbnailUnderItsHeader() {
        final class Live: NotchLiveWorkProviding {
            func steps(for key: String) -> [NotchLiveWorkStep] { [] }
            func avatar(for entry: HeyHelpiiChatHandOff) -> Image? { nil }
            func displayName(for entry: HeyHelpiiChatHandOff) -> String? { nil }
            func favicon(forHost host: String) -> Image? { nil }
            func poster(forLessonID id: String) -> NSImage? { nil }
            func durationText(forLessonID id: String) -> String? { nil }
            func drawingFileURL(forLessonID id: String) -> URL? { nil }
            func chips(for entry: HeyHelpiiChatHandOff) -> [NotchHandOffChip] { [] }
            func drawingScreen(for entry: HeyHelpiiChatHandOff, play: @escaping (Bool) -> Void, remove: @escaping () -> Void) -> AnyView? {
                AnyView(Color.gray.frame(width: 96, height: 62))
            }
        }
        let entry = HeyHelpiiChatHandOff(kind: .drawing, title: "T", createdAt: t0, lessonID: "l")
        let shown = NSHostingView(rootView: NotchHeyHelpiiChatDrawingRow(entry: entry, services: nil, live: Live()).frame(width: 300))
        let gone = NSHostingView(rootView: NotchHeyHelpiiChatDrawingRow(entry: entry, services: nil, live: nil).frame(width: 300))
        let added: CGFloat = 62 + 6
        #expect(shown.fittingSize.height - gone.fittingSize.height == added)
    }

    @Test func clockButtonIs24() {
        let host = NSHostingView(rootView: NotchAutoDismissClockButton(progress: 0.5, diameter: 24) {})
        #expect(host.fittingSize == CGSize(width: 24, height: 24))
    }

    @Test func switcherButtonIs34By24() {
        struct Wrap: View {
            @Namespace var ns
            var body: some View { NotchHeyHelpiiPeekSwitcherButton(tab: .chat, isSelected: true, namespace: ns) {} }
        }
        #expect(NSHostingView(rootView: Wrap()).fittingSize == CGSize(width: 34, height: 24))
    }

    /// A picture is written when `HEYHELPII_RENDER_DIR` is set.
    @Test func theHomeTabIsTheLittleFaceAndBlinksWhenPressed() throws {
        typealias B = NotchHeyHelpiiPeekSwitcherButton
        #expect(B.markWidth == 16)
        #expect(B.markStrokeWeight == 1.35)
        #expect(B.blinkCount(afterPressing: .home, current: 0) == 1)
        #expect(B.blinkCount(afterPressing: .home, current: 4) == 5)
        #expect(B.blinkCount(afterPressing: .chat, current: 4) == 4)
        #expect(B.blinkCount(afterPressing: .settings, current: 0) == 0)
        #expect(B.labelOpacity(isSelected: true, isHovered: false) == 0.92)
        #expect(B.labelOpacity(isSelected: false, isHovered: true) == 0.75)
        #expect(B.labelOpacity(isSelected: false, isHovered: false) == 0.5)

        struct Wrap: View {
            @Namespace var ns
            var body: some View {
                HStack(spacing: 2) {
                    NotchHeyHelpiiPeekSwitcherButton(tab: .home, isSelected: true, namespace: ns) {}
                    NotchHeyHelpiiPeekSwitcherButton(tab: .chat, isSelected: false, namespace: ns) {}
                    NotchHeyHelpiiPeekSwitcherButton(tab: .settings, isSelected: false, namespace: ns) {}
                }
                .padding(2)
                .background(Capsule().fill(Color.white.opacity(0.05)))
                .padding(10)
                .background(Color.black)
            }
        }
        struct Home: View {
            @Namespace var ns
            var body: some View { NotchHeyHelpiiPeekSwitcherButton(tab: .home, isSelected: false, namespace: ns) {} }
        }
        #expect(NSHostingView(rootView: Home()).fittingSize == CGSize(width: 34, height: 24))

        let host = NSHostingView(rootView: Wrap())
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        #expect(bitmap.pixelsWide > 0)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("peek-switcher-home-face.png"))
        }
    }

    /// A picture is written when `HEYHELPII_RENDER_DIR` is set.
    @Test func sentFilesLeanByTurnsAndShowFourThenACount() throws {
        typealias A = NotchHeyHelpiiSentAttachments
        #expect(A.tilt(index: 0, count: 1) == 0)
        #expect((0..<6).map { A.tilt(index: $0, count: 6) } == [-5, 4, -2.5, 6, -5, 4])
        #expect(A.overflow(count: 4) == nil)
        #expect(A.overflow(count: 7) == 3)
        #expect(A.hoverScale == 1.06)

        let paths = (0..<6).map { "/tmp/heyhelpii-missing-\($0).png" }
        let host = NSHostingView(rootView: A(paths: paths, open: { _ in }).padding(12).background(Color.black))
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        #expect(bitmap.pixelsWide > 0)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("sent-files-strip.png"))
        }
    }

    /// A picture is written when `HEYHELPII_RENDER_DIR` is set.
    @Test func theTypingRowIsTheHomeWindowsBubbleWithItsStatusBelow() throws {
        let bubble = NSHostingView(rootView: HomeSpaceTypingBubble())
        // 34 of dots, 13 each side, 30 high, then 8 on the leading and bottom edges for the tail.
        #expect(bubble.fittingSize == CGSize(width: 34 + 26 + 8, height: 30 + 8))

        let row = VStack(alignment: .leading, spacing: 4) {
            HomeSpaceTypingBubble()
            Text(verbatim: "Reading your calendar").font(.system(size: 10.5)).foregroundStyle(HomeSpaceWindowTheme.tertiaryText).lineLimit(1).padding(.leading, 8)
        }
        .padding(12)
        .frame(width: 260, alignment: .leading)
        .background(Color.black)
        let host = NSHostingView(rootView: row)
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("notch-typing-row.png"))
        }
        #expect(bitmap.pixelsWide > 0)
    }

    /// Pictures are written when `HEYHELPII_RENDER_DIR` is set.
    @Test func theHandOffHeaderHasTheWorksChipAndARubberStamp() throws {
        typealias S = NotchHeyHelpiiChatStamp
        #expect(S.colorValue(.needsYou) == HelpiiColorValue(hex: "#FFB547"))
        #expect(S.colorValue(.working) == HelpiiColorValue(hex: "#8EC5FF"))
        #expect(S.colorValue(.ready) == HelpiiColorValue(hex: "#5BD08A"))
        #expect(S.colorValue(.paused) == HelpiiColorValue(hex: "#9093A0"))
        #expect((0..<5).map(S.rotation(seed:)) == [-6, -5, -4, -3, -2])
        #expect(HandOffRowRules.seed("") == 7)
        #expect(HandOffRowRules.seed("a") == (7 * 31 + 97) & 0xffff)
        #expect(HandOffRowRules.faceSize == 22)

        // 7.5 heavy, text width + 16 by 7.5 + 10, rounded up; the same text and ink come back from the cache.
        #expect(HelpiiStampRenderer.size(textWidth: 20.2, fontSize: 7.5) == CGSize(width: 37, height: 18))
        let image = HelpiiStampRenderer.image(text: "DONE", size: 7.5, color: S.colorValue(.ready))
        #expect(image.size.height == 18)
        #expect(image.size.width > 16)
        #expect(HelpiiStampRenderer.image(text: "DONE", size: 7.5, color: S.colorValue(.ready)) === image)
        var a = HelpiiStampRenderer.Flecks(text: "DONE"), b = HelpiiStampRenderer.Flecks(text: "DONE")
        let first = (0..<4).map { _ in a.next() }
        #expect(first == (0..<4).map { _ in b.next() })
        #expect(first.allSatisfy { $0 >= 0 && $0 < 1 })

        final class Live: NotchLiveWorkProviding {
            func steps(for key: String) -> [NotchLiveWorkStep] { [] }
            func avatar(for entry: HeyHelpiiChatHandOff) -> Image? { nil }
            func displayName(for entry: HeyHelpiiChatHandOff) -> String? { entry.jobID == nil ? "Scout" : "Trip plan" }
            func favicon(forHost host: String) -> Image? { nil }
            func poster(forLessonID id: String) -> NSImage? { nil }
            func durationText(forLessonID id: String) -> String? { nil }
            func drawingFileURL(forLessonID id: String) -> URL? { nil }
            func chips(for entry: HeyHelpiiChatHandOff) -> [NotchHandOffChip] { [] }
            func faceChip(for entry: HeyHelpiiChatHandOff, size: CGFloat) -> NotchHandOffChip? {
                entry.helpiiSlug == "missing" ? nil
                    : NotchHandOffChip(symbolName: "sparkles", seed: 11, size: size, fill: HelpiiColorValue(hex: "#D7E5FF"), ink: HelpiiColorValue(hex: "#1E3A8A"))
            }
            func isWorking(for entry: HeyHelpiiChatHandOff) -> Bool { true }
        }
        let live = Live()
        let at = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let rows = VStack(alignment: .leading, spacing: 10) {
            NotchHeyHelpiiChatHandOffRow(entry: HeyHelpiiChatHandOff(id: "h1", kind: .started, helpiiSlug: "scout", title: "x", createdAt: at), isNewest: true, services: nil, live: live, openFullReply: { _ in })
            NotchHeyHelpiiChatHandOffRow(entry: HeyHelpiiChatHandOff(id: "h2", kind: .cameBack, jobID: "j", title: "x", createdAt: at, outcome: .finished, isRoutineRun: true), isNewest: false, services: nil, live: live, openFullReply: { _ in })
            NotchHeyHelpiiChatHandOffRow(entry: HeyHelpiiChatHandOff(id: "h3", kind: .cameBack, helpiiSlug: "missing", title: "x", createdAt: at, outcome: .needsYou), isNewest: false, services: nil, live: live, openFullReply: { _ in })
        }
        .padding(14)
        .frame(width: 380, alignment: .leading)
        .background(Color.black)
        let host = NSHostingView(rootView: rows)
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        #expect(bitmap.pixelsWide > 0)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("handoff-headers.png"))
        }
    }

    /// Pictures of the two phases are written when `HEYHELPII_RENDER_DIR` is set.
    @Test func thePlanFoldsIntoTheAnswerOnItsOriginalTimeline() throws {
        typealias T = PlanFoldTiming
        let steps = [
            NotchLiveWorkStep(text: "Find flights", isDone: true, isCurrent: false),
            NotchLiveWorkStep(text: "Compare hotels", isDone: false, isCurrent: true),
            NotchLiveWorkStep(text: "Write the plan", isDone: false, isCurrent: false),
        ]
        #expect(T.doneBefore(steps) == [0])
        #expect(T.cascadeOrder(stepCount: 3, doneBefore: [0]) == [1, 2])
        #expect(abs(T.tickingHold(remainingRows: 2) - (2 * 0.09 + 0.7)) < 1e-9)
        #expect(abs(T.duration(remainingRows: 2) - (0.18 + 0.7 + 1.35 + 0.12)) < 1e-9)
        #expect(abs(T.duration(remainingRows: 0) - 2.17) < 1e-9)
        #expect(T.answerLine(answer: .object(["line": .string("Booked for Friday.")]), fallback: "reply") == "Booked for Friday.")
        #expect(T.answerLine(answer: .object(["line": .string("")]), fallback: "reply") == "reply")
        #expect(T.answerLine(answer: nil, fallback: nil) == "")

        let ink = Color(red: 0x2B / 255, green: 0x26 / 255, blue: 0x20 / 255)
        let rows = VStack(alignment: .leading, spacing: 9) {
            NotchPlanStepRow(text: "Find flights", isDone: true, ink: ink)
            NotchPlanStepRow(text: "Compare hotels", isDone: false, ink: ink)
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
        .background(Color(red: 0xF7 / 255, green: 0xF7 / 255, blue: 0xF7 / 255))
        let host = NSHostingView(rootView: rows)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        #expect(bitmap.pixelsWide > 0)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("plan-fold-rows.png"))
        }
    }

    @Test func theFoldCardIsTheMascotsSpeechBubble() throws {
        let ink = Color(red: 0x2B / 255, green: 0x26 / 255, blue: 0x20 / 255)
        let steps = [
            NotchLiveWorkStep(text: "Find flights", isDone: true, isCurrent: false),
            NotchLiveWorkStep(text: "Compare hotels", isDone: false, isCurrent: true),
        ]
        let card = NotchPlanFoldIntoAnswer(steps: steps, doneBefore: [0], answerLine: "Booked.", ink: ink, wash: Color(red: 0.95, green: 0.91, blue: 0.8)) {}
            .frame(width: 320)
            .padding(12)
            .background(Color.black)
        let host = NSHostingView(rootView: card)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("plan-fold-bubble.png"))
        }
        // The tail's 7 points sit inside the card's height.
        #expect(host.fittingSize.height > 7 + 24 + 2 * 12)
    }

    /// A picture is written when `HEYHELPII_RENDER_DIR` is set.
    @Test func theSitesChipStacksEachSitesOwnIcon() throws {
        #expect(HelpiiLiveLineIconStack.overlapFraction == 0.28)
        #expect(HelpiiLiveLineIconStack.iconFraction == 0.66)
        func icon(_ color: NSColor) -> NSImage {
            NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
                color.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
                return true
            }
        }
        let store = HelpiiSiteIconStore.shared
        store.setIcon(icon(.systemRed), forHost: "bbc.co.uk")
        store.setIcon(icon(.systemBlue), forHost: "metoffice.gov.uk")
        store.setIcon(icon(.systemGreen), forHost: "weather.com")
        let hosts = ["bbc.co.uk", "metoffice.gov.uk", "weather.com", "no-icon.example", "fifth.example", "sixth.example"]
        #expect(HandOffRowRules.sitesTitle(hosts) == "Read 6 sites")
        #expect(HandOffRowRules.sitesTitle(["bbc.co.uk"]) == "Read bbc.co.uk")

        let chip = NotchHeyHelpiiChatSitesReadChip(hosts: hosts, live: nil, open: { _ in })
            .padding(12)
            .frame(width: 320, alignment: .leading)
            .background(Color.black)
        let host = NSHostingView(rootView: chip)
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        #expect(bitmap.pixelsWide > 0)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("sites-read-chip.png"))
        }
    }

    /// A picture is written when `HEYHELPII_RENDER_DIR` is set.
    @Test func eachFileTheWorkMadeGetsItsOwnCard() throws {
        typealias S = HelpiiFileTypeStyle
        #expect(S.style(forEntry: "/a/report.pdf") == S(symbolName: "doc.richtext.fill", tintHex: "#EF4444", kindLabel: "PDF"))
        #expect(S.style(forEntry: "/a/Sheet.XLSX").kindLabel == "Spreadsheet")
        #expect(S.style(forEntry: "/a/notes.md").symbolName == "text.alignleft")
        #expect(S.style(forEntry: "/a/site/index.html").kindLabel == "Web page")
        #expect(S.style(forEntry: "/a/main.swift").kindLabel == "Code")
        #expect(S.style(forEntry: "/a/output") == S(symbolName: "folder.fill", tintHex: "#0EA5E9", kindLabel: "Folder"))
        #expect(S.style(forEntry: "/a/thing.xyz") == S(symbolName: "doc.fill", tintHex: "#94A3B8", kindLabel: "XYZ"))
        #expect(S.style(forEntry: "https://github.com/x/y/pull/1") == S(symbolName: "link", tintHex: "#3B82F6", kindLabel: "Link"))
        #expect(S.title(forEntry: "https://github.com/x/y/pull/1") == "github.com")

        typealias R = HelpiiFileCardRow
        #expect((0..<5).map { R.tilt(index: $0, isHovered: false, reduceMotion: false) } == [-3, 2.5, -1.5, 3.5, -3])
        #expect(R.tilt(index: 0, isHovered: true, reduceMotion: false) == 0)
        #expect(R.tilt(index: 1, isHovered: false, reduceMotion: true) == 0)
        #expect(R.hoverScale == 1.04)
        #expect(R.shownEntries(["/a", "/b", "/a"]) == ["/a", "/b"])

        #expect(HandOffRowRules.artifactKind("/a/b.pdf") == "pdf")
        #expect(HandOffRowRules.artifactKind("/a/b.key") == "presentation")
        #expect(HandOffRowRules.artifactKind("/a/b.txt") == "document")
        #expect(HandOffRowRules.artifactKind("https://x.com") == "web_link")
        #expect(HandOffRowRules.artifactKind("/a/folder") == "other")
        func exists(_ dir: Bool) -> (String, inout Bool) -> Bool { { _, isDir in isDir = dir; return true } }
        let missing: (String, inout Bool) -> Bool = { _, _ in false }
        #expect(HandOffRowRules.opensInDocumentView("/a/b.pdf", fileExists: exists(false)))
        #expect(!HandOffRowRules.opensInDocumentView("/a/folder", fileExists: exists(true)))
        #expect(!HandOffRowRules.opensInDocumentView("/a/site/index.html", fileExists: exists(false)))
        #expect(!HandOffRowRules.opensInDocumentView("https://x.com/a.pdf", fileExists: exists(false)))
        #expect(!HandOffRowRules.opensInDocumentView("/a/gone.pdf", fileExists: missing))

        let row = HelpiiFileCardRow(entries: ["/tmp/Trip plan.pdf", "/tmp/hotels.xlsx", "/tmp/notes.md", "/tmp/output"]) { _ in }
            .padding(10)
            .frame(width: 480, alignment: .leading)
            .background(Color.black)
        let host = NSHostingView(rootView: row)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        #expect(bitmap.pixelsWide > 0)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("file-cards.png"))
        }
    }

    /// A picture is written when `HEYHELPII_RENDER_DIR` is set.
    @Test func theFullReportIsLaidOutAsADocument() throws {
        let at = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let time = HandOffRowRules.timeText(at)
        let plain = HeyHelpiiChatHandOff(kind: .cameBack, title: "Trip plan", createdAt: at, outcome: .finished)
        #expect(NotchHeyHelpiiChatFullReply.titles(plain) == ("Trip plan", time))
        let tasked = HeyHelpiiChatHandOff(kind: .cameBack, title: "Trip plan", createdAt: at, outcome: .finished, taskTitle: "Book the hotel")
        #expect(NotchHeyHelpiiChatFullReply.titles(tasked) == ("Book the hotel", "Trip plan  ·  " + time))
        #expect(NotchHeyHelpiiChatFullReply.contentWidth(markdown: "short") == 476)
        #expect(NotchHeyHelpiiChatFullReply.contentWidth(markdown: nil) == 476)
        #expect(NotchHeyHelpiiChatFullReply.contentWidth(markdown: "| a | b |\n| --- | --- |\n| 1 | 2 |") == 760)

        let store = HeyHelpiiChatHandOffs(persistence: MemoryPersistence())
        let first = try #require(store.recordCameBack(jobID: "j", title: "Trip", outcome: .finished, reply: "a", threadID: "t", followUps: ["Book it"]))
        #expect(store.followUps(for: first) == ["Book it"])
        let second = try #require(store.recordCameBack(jobID: "j2", title: "Trip", outcome: .finished, reply: "b", threadID: "t", followUps: ["Again"]))
        #expect(store.followUps(for: first).isEmpty)
        #expect(store.followUps(for: second) == ["Again"])
        let failed = try #require(store.recordCameBack(jobID: "k", title: "Other", outcome: .failed, reply: "c", threadID: "u", followUps: ["Retry"]))
        #expect(store.followUps(for: failed).isEmpty)

        let markdown = "# Trip plan\n\nBooked **both** flights.\n\n| Day | Plan |\n| --- | --- |\n| Fri | Fly |\n| Sat | Museum |\n\n```\nconfirm ABC123\n```"
        let entry = HeyHelpiiChatHandOff(
            kind: .cameBack, title: "Trip plan", createdAt: at, outcome: .finished, replyText: "Booked", fullReply: markdown,
            artifactEntries: ["/tmp/Trip.pdf"], taskTitle: "Book the trip", sitesRead: ["bbc.co.uk", "metoffice.gov.uk"])
        let composer = NotchChatComposerModel(services: nil, scheduler: ManualScheduler())
        let view = NotchHeyHelpiiChatFullReply(entry: entry, agentName: "Scout", composer: composer, services: nil, close: {}, publishHeight: { _ in })
            .content
            .frame(width: 784)
            .background(Color.black)
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(origin: .zero, size: CGSize(width: 784, height: host.fittingSize.height))
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        #expect(bitmap.pixelsWide > 0)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("full-report.png"))
        }
    }

    @Test func messageColumnRespects390() {
        let long = String(repeating: "word ", count: 200)
        let message = HeyHelpiiConversationMessage(id: "a", role: .assistant, content: long, createdAt: t0)
        let host = NSHostingView(rootView: NotchHeyHelpiiMessageRow(message: message, isLastOfRun: true, captions: [], openAttachment: { _ in }).frame(width: 600))
        host.frame = CGRect(x: 0, y: 0, width: 600, height: 2000)
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.height > 100)
    }

    @Test func takeoverOneLineHeight() {
        let model = NotchTextComposerModel(context: .notchTakeover, host: nil, scheduler: ManualScheduler())
        let height = fit(NotchTextInputSurface(model: model, availableWidth: 376), width: 376).height
        let line = NotchComposerLineMeasurer.lineHeight()
        // Table: lines × lineHeight + 6 + 16.
        #expect(abs(height - max(line + 6, 24) - 16) <= 1)
    }

    @Test func chatSurfacesBuildWithoutWindow() {
        let services = RecordingServices()
        let store = HeyHelpiiChatHandOffs(persistence: MemoryPersistence())
        store.recordStarted(jobID: "j", title: "Job")
        store.recordCameBack(jobID: "j", title: "Job", outcome: .failed, reply: "**bad**", fullReply: "# t\nmore", followUps: ["Try"], sitesRead: ["a.com"])
        store.recordText("typed", wasCopied: false)
        let composer = NotchChatComposerModel(services: services, scheduler: ManualScheduler())
        let model = NotchChatViewModel(handOffs: store, composer: composer, services: services, liveWork: nil)
        model.messages = [.init(id: "u", role: .user, content: "hi", createdAt: Date(), attachmentPaths: ["/nonexistent.png"])]
        model.live = .thinking(status: "Hm")
        #expect(fit(NotchHeyHelpiiChatView(model: model).frame(height: 400)).height == 400)
        model.loadState = .failed
        #expect(fit(NotchHeyHelpiiChatView(model: model).frame(height: 400)).height == 400)
        let peek = NotchPeekModel()
        peek.select(.chat)
        let surface = NotchHeyHelpiiPeekSurface(model: peek, hardwareNotchTopInset: 32, home: { Color.red }, chat: { NotchHeyHelpiiChatView(model: model) }, settings: { Color.blue }, document: { Color.green }, fullReply: { _ in Color.gray })
        #expect(fit(surface.frame(height: 402)).width == 536)
        let entry = store.entries[1]
        #expect(fit(NotchHeyHelpiiChatFullReply(entry: entry, agentName: "Your Helpii", composer: composer, services: services, close: {}, publishHeight: { _ in }).frame(height: 400)).height == 400)
        #expect(fit(NotchDocumentViewer(path: "/tmp/x.md", composer: composer, services: services, close: {}) { _ in Color.white }.frame(height: 400)).height == 400)
    }

    @Test func responseSurfaceBuilds() {
        let response = NotchTextResponseModel(scheduler: ManualScheduler())
        response.text = "**hello**"
        let surface = NotchTextResponseSurface(model: response, hardwareNotchTopInset: 32, open: { _ in }, copy: { _ in }) { Color.clear.frame(height: 40) }
        #expect(fit(surface.frame(height: 200)).height == 200)
    }

    @Test func focusProbeStopsWithoutWindow() {
        let probe = NotchFocusProbeView(retries: [], forcesActivation: false, isFocused: { false }, focus: {})
        #expect(probe.window == nil)
        probe.stop()
    }

    @Test func artifactRowTitles() {
        // Build list 50: "Files" and the single name were the follow-up send's title, not an artifact row.
        #expect(HelpiiFileTypeStyle.title(forEntry: "/a/b.md") == "b.md")
    }

    @Test func topFadeRamp() {
        let stops = NotchHeyHelpiiTopFade.rampStops()
        #expect(stops.count == 31)
        #expect(stops.first?.location == 0 && stops.last?.location == 1)
    }

    @Test func growingTextViewMeasuresClamped() {
        let view = HelpiiGrowingTextView(text: .constant(""), isFocused: .constant(false), font: .systemFont(ofSize: 13), textColor: .white, maximumLines: 3, onSubmit: {})
        let coordinator = view.makeCoordinator()
        let line = NotchComposerLineMeasurer.lineHeight()
        let one = coordinator.measure(text: "", width: 200, font: .systemFont(ofSize: 13), maximumLines: 3)
        #expect(one.height == line.rounded() && !one.isClamped)
        let many = coordinator.measure(text: "a\nb\nc\nd\ne", width: 200, font: .systemFont(ofSize: 13), maximumLines: 3)
        #expect(many.height == (line * 3).rounded() && many.isClamped)
    }
}

private extension Date {
    static func + (date: Date, offset: TimeInterval) -> Date { date.addingTimeInterval(offset) }
}

@MainActor private func hostedSubviews(_ view: some View) -> [NSView] {
    let host = NSHostingView(rootView: view)
    host.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
    host.layoutSubtreeIfNeeded()
    var found: [NSView] = [], stack: [NSView] = [host]
    while let next = stack.popLast() {
        found.append(next)
        stack.append(contentsOf: next.subviews)
    }
    return found
}

@MainActor @Suite(.serialized) struct RoundTwoRowTests {
    @Test func voicePlateUsesThePhaseIndicators() {
        #expect(HelpiiVoicePlateLabel.indicator(for: .idle) == .mic)
        #expect(HelpiiVoicePlateLabel.indicator(for: .listening) == .bars(isEnergetic: false))
        #expect(HelpiiVoicePlateLabel.indicator(for: .speaking) == .bars(isEnergetic: true))
        #expect(HelpiiVoicePlateLabel.indicator(for: .thinking) == .dots)
    }

    @Test func foldPlaysOncePerEntry() {
        let entry = HeyHelpiiChatHandOff(id: "fold", kind: .cameBack, title: "t", createdAt: t0, outcome: .finished)
        var folded = Set<String>()
        #expect(!HandOffRowRules.claimFold(entry, now: t0, reduceMotion: false, folded: &folded, hasPlan: false))
        #expect(!HandOffRowRules.claimFold(entry, now: t0, reduceMotion: true, folded: &folded, hasPlan: true))
        #expect(!HandOffRowRules.claimFold(entry, now: t0.addingTimeInterval(6), reduceMotion: false, folded: &folded, hasPlan: true))
        #expect(folded.isEmpty)
        #expect(HandOffRowRules.claimFold(entry, now: t0.addingTimeInterval(5), reduceMotion: false, folded: &folded, hasPlan: true))
        #expect(!HandOffRowRules.claimFold(entry, now: t0.addingTimeInterval(5), reduceMotion: false, folded: &folded, hasPlan: true))
    }

    @Test func tapedChipRotatesBySeed() {
        #expect(NotchHeyHelpiiChatTapedChip.rotation(seed: 0) == -3)
        #expect(NotchHeyHelpiiChatTapedChip.rotation(seed: 6) == 3)
        #expect(NotchHeyHelpiiChatTapedChip.rotation(seed: 7) == -3)
    }

    @Test func growingTextViewDoesNotBounce() throws {
        let view = HelpiiGrowingTextView(text: .constant(""), isFocused: .constant(false), font: .systemFont(ofSize: 13), textColor: .white, maximumLines: 8, onSubmit: {})
        let scroll = try #require(hostedSubviews(view).compactMap { $0 as? NSScrollView }.first)
        #expect(scroll.verticalScrollElasticity == .none)  // Raw value 1.
    }

    @Test func voicePlateHostsBarsAndDotsOutsideIdle() {
        for state in [NotchVoicePlate.VoiceState.listening, .thinking, .speaking] {
            #expect(hostedSubviews(HelpiiVoicePlateLabel(voiceState: state, title: "t")).contains { String(describing: type(of: $0)) == "PillPhaseLayerView" })
        }
        #expect(!hostedSubviews(HelpiiVoicePlateLabel(voiceState: .idle, title: "t")).contains { String(describing: type(of: $0)) == "PillPhaseLayerView" })
    }
}

@MainActor @Suite struct TapedChipViewTests {
    @Test func theTurnAndTapeAreFixed() {
        #expect(NotchHeyHelpiiChatTapedChip.rotation(seed: 10) == 0)
        #expect(NotchHeyHelpiiChatTapedChip.rotation(seed: 6) == 3)
        #expect(NotchHeyHelpiiChatTapedChip.rotation(seed: -1) == -4)
        #expect(NotchHeyHelpiiChatTapedChip.tapeOpacity == 0.9 && NotchHeyHelpiiChatTapedChip.tapeRotation == -32)
        #expect(NotchHeyHelpiiChatTapedChip.tapeWidthFraction == 0.62 && NotchHeyHelpiiChatTapedChip.tapeHeightFraction == 0.24)
    }

    @Test func theChipIsItsOwnSize() {
        let chip = NotchHandOffChip(symbolName: "checklist", seed: 3, size: 20, fill: HelpiiColorValue(hex: "#D7E5FF"), ink: HelpiiColorValue(hex: "#1B3A8C"))
        let host = NSHostingView(rootView: NotchHeyHelpiiChatTapedChip(chip: chip))
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize == CGSize(width: 20, height: 20))
    }
}

/// The chat's Read aloud switch.
@MainActor @Suite struct ChatReadAloudSwitchTests {
    @Test func theSwitchIsThirtyPointsAndItsToggleIsReported() {
        #expect(NotchChatComposerMetrics.readAloudDiameter == 30)
        let services = RecordingServices()
        let model = NotchChatComposerModel(services: services, scheduler: ManualScheduler())
        model.readAloudToggled(true)
        #expect(services.events.contains { $0.0 == "read_aloud_toggled" && $0.1["is_on"] == "true" && $0.1["has_draft"] == "false" })
    }

    @Test func theRowHoldsTheSwitch() {
        let model = NotchChatComposerModel(services: RecordingServices(), scheduler: ManualScheduler())
        let host = NSHostingView(rootView: NotchHeyHelpiiComposer(model: model).frame(width: 420))
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.height >= 30 + 10)
    }
}

/// An open full report is the only thing in the notch: under glass it has no backing, so the chat tab must not show
/// through it (the report and the chat were drawn on top of each other after a job finished).
@MainActor @Suite struct FullReplyCoversTheChatTests {
    @Test func theTabUnderAnOpenReportIsHidden() {
        typealias S = NotchHeyHelpiiPeekSurface<Color, Color, Color, Color, Color>
        #expect(S.tabOpacity(fullReplyIsOpen: true) == 0)
        #expect(S.tabOpacity(fullReplyIsOpen: false) == 1)
    }

    /// The chat is red and the report is see-through, like the report under glass. A picture is written when
    /// `HEYHELPII_RENDER_DIR` is set.
    @Test func noChatShowsThroughASeeThroughReport() throws {
        func middlePixel(reportOpen: Bool, name: String) throws -> NSColor {
            let peek = NotchPeekModel()
            peek.select(.chat)
            if reportOpen { peek.tabs.openFullReply(entryID: "e", source: nil, isOnAgentPeek: true) }
            #expect((peek.tabs.expandedReplyEntryID != nil) == reportOpen)
            let surface = NotchHeyHelpiiPeekSurface(
                model: peek, hardwareNotchTopInset: 32, home: { Color.blue }, chat: { Color.red }, settings: { Color.blue },
                document: { Color.green }, fullReply: { _ in Color.clear })
            let host = NSHostingView(rootView: surface.frame(width: 400, height: 300))
            host.appearance = NSAppearance(named: .darkAqua)
            host.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
                try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
            }
            let color = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh * 2 / 3))
            return try #require(color.usingColorSpace(.sRGB))
        }
        // Closed, the chat is what is seen at this point.
        let closed = try middlePixel(reportOpen: false, name: "full-reply-closed.png")
        #expect(closed.redComponent > 0.8 && closed.greenComponent < 0.3)
        // Open, none of the chat is.
        let open = try middlePixel(reportOpen: true, name: "full-reply-open.png")
        #expect(open.redComponent < 0.1)
    }
}
