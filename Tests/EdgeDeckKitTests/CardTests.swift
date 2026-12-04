import AppKit
import JobsKit
import SwiftUI
import Testing
@testable import EdgeDeckKit

@MainActor
private func fitting<V: View>(_ view: V) -> CGSize {
    _ = NSApplication.shared
    return NSHostingView(rootView: view).fittingSize
}

/// Renders offscreen. No window is shown.
@MainActor
private func renders<V: View>(_ view: V, width: CGFloat = 494, height: CGFloat = 314) -> Bool {
    let renderer = ImageRenderer(content: view.frame(width: width, height: height))
    renderer.scale = 1
    return renderer.cgImage != nil
}

@Suite struct CopyTests {
    @Test func coverLabels() {
        #expect(HelpiiStickyHeaderState.failed.coverLabel == "Didn't finish")
        #expect(HelpiiStickyHeaderState.new.coverLabel == "Ready to view")
        #expect(HelpiiStickyHeaderState.idle.coverLabel == "No work yet")
        #expect(HelpiiStickyHeaderState.stopped.coverLabel == "Interrupted")
        #expect(HelpiiStickyHeaderState.suggested.coverLabel == "Ready to start")
        #expect(HelpiiStickyHeaderState.allCases.map(\.plainLabel) == ["Queued", "Working", "Needs you", "Failed", "Interrupted", "New", "Done", "Idle", "Pinning", "Ready to start"])
    }

    @Test func coverSymbols() {
        #expect(HelpiiStickyHeaderState.needsYou.coverSymbol == "hand.raised.fill")
        #expect(HelpiiStickyHeaderState.failed.coverSymbol == "exclamationmark.triangle.fill")
        #expect(HelpiiStickyHeaderState.stopped.coverSymbol == "stop.circle.fill")
        #expect(HelpiiStickyHeaderState.done.coverSymbol == "checkmark.circle.fill")
        #expect(HelpiiStickyHeaderState.pinning.coverSymbol == "pin.fill")
        #expect(HelpiiStickyHeaderState.new.coverSymbol == "sparkles" && HelpiiStickyHeaderState.suggested.coverSymbol == "sparkles")
        #expect(HelpiiStickyHeaderState.working.coverSymbol == nil && HelpiiStickyHeaderState.queued.coverSymbol == nil)
    }

    @Test func fitTables() {
        #expect(ArcTextFit.body.count == 7)
        #expect(ArcTextFit.body.first == .init(title: 30, body: 20, spacing: 14))
        #expect(ArcTextFit.body.last == .init(title: 19, body: 14, spacing: 7))
        #expect(ArcTextFit.sixStep == [30, 28, 26, 24, 22, 20])
        #expect(ArcTextFit.cover.count == 8)
        #expect(ArcTextFit.cover.first == .init(state: 50, title: 38))
        #expect(ArcTextFit.cover.last == .init(state: 34, title: 21))
    }

    @Test func requests() {
        #expect(HelpiiCardFooterRequest.computerUse(reason: nil).title == "One step on your Mac")
        #expect(HelpiiCardFooterRequest.computerUse(reason: nil).symbol == "cursorarrow.click.2")
        #expect(HelpiiCardFooterRequest.computerUse(reason: nil).detail == "HeyHelpii can do this on your screen.")
        #expect(HelpiiCardFooterRequest.extraUsage.title == "Needs more agent messages")
        #expect(HelpiiCardFooterRequest.extraUsage.detail == "This one's big. Let it keep going?")
        #expect(HelpiiCardFooterRequest.userStep(step: "s").title == "Your turn")
        #expect(HelpiiCardFooterRequest.failed(reason: nil).title == "Didn't finish")
        #expect(HelpiiCardFooterRequest.failed(reason: nil).detail == "Something went wrong.")
        #expect(HelpiiCardFooterRequest.stopped(.stoppedByYou).detail == "Stopped by you.")
        #expect(HelpiiCardFooterRequest.stopped(.stoppedBeforeFinish).detail == "Stopped before it finished.")
        #expect(HelpiiCardFooterRequest.stopped(.cutOff).detail == "Cut off before it finished.")
        #expect(HelpiiCardFooterRequest.failed(reason: nil).buttons.first?.title == "Retry")
        #expect(extraUsageAlwaysApproveKey == "extra_usage_always_approve")
    }

    @Test func readyOutput() {
        let link = ReadyOutput.link(url: "https://www.example.com/a").copy
        #expect(link.title == "Your Example link is ready" && link.detail.isEmpty && link.button == "Open link" && link.tintHex == "#3B82F6")
        #expect(ReadyOutput.linkButton("https://github.com/o/r/pull/3") == "Open PR")
        #expect(ReadyOutput.linkButton("not a url") == "Open link")
        let file = ReadyOutput.file(path: "/x/plan.pdf", isDirectory: false).copy
        #expect(file.title == "Your pdf is ready" && file.detail == "plan.pdf" && file.button == "Open PDF")
        #expect(ReadyOutput.file(path: "/x/thing.zzz", isDirectory: false).copy.title == "Your file")
        let many = ReadyOutput.files(count: 3).copy
        #expect(many.title == "3 files are ready" && many.button == "Open" && many.symbol == "doc.on.doc.fill")
        let none = ReadyOutput.nothing.copy
        #expect(none.title == "Done" && none.detail.isEmpty && none.symbol == "checkmark" && none.tintHex == "#22A06B")
        #expect(ReadyOutput.nothing.analyticsKind == "nothing" && ReadyOutput.files(count: 2).analyticsKind == "several")
    }

    @Test func fileButtons() {
        #expect(ArcFileKind.webPage.openLabel == "Open page")
        #expect(ArcFileKind.spreadsheet.openLabel == "Open sheet")
        #expect(ArcFileKind.markdown.openLabel == "Open doc" && ArcFileKind.text.openLabel == "Open doc")
        #expect(ArcFileKind.slides.openLabel == "Open slides")
        #expect(ArcFileKind.video.openLabel == "Play video" && ArcFileKind.audio.openLabel == "Play audio")
        #expect(ArcFileKind.classify(path: "/a", isDirectory: true) == .folder)
    }

    @Test func removeHelp() {
        #expect(ArcCopy.removeHelp(isLive: true) == "Stop and remove from the dock")
        #expect(ArcCopy.removeHelp(isLive: false) == "Remove from the dock")
        #expect(ArcCopy.stepsLabel(done: 1, total: 3) == "1 of 3 steps")
        #expect(ArcCopy.compactSteps(done: 1, total: 3) == "1/3")
        #expect(ArcCopy.holdToFollowUp(keys: "⌥⌘") == "Hold ⌥⌘ to follow up")
    }

    @Test func nextStepChoice() {
        let link = ArcNextStep.choose(next: ("See it", "https://a"), hasDraft: true, isDraftCopied: false, hasAsk: true)
        #expect(link?.kind == .nextLink && link?.title == "See it" && link?.symbol == "arrow.up.right")
        #expect(ArcNextStep.choose(next: ("Open", "/a/b"), hasDraft: false, isDraftCopied: false, hasAsk: false)?.kind == .nextFile)
        #expect(ArcNextStep.choose(next: nil, hasDraft: true, isDraftCopied: false, hasAsk: false)?.title == "Copy")
        #expect(ArcNextStep.choose(next: nil, hasDraft: true, isDraftCopied: true, hasAsk: false)?.title == "Copy again")
        let ask = ArcNextStep.choose(next: nil, hasDraft: false, isDraftCopied: false, hasAsk: true)
        #expect(ask?.title == "Type an answer" && ask?.symbol == "keyboard")
        #expect(ArcNextStep.choose(next: nil, hasDraft: false, isDraftCopied: false, hasAsk: false) == nil)
        let props = ask?.analytics(output: .files(count: 2), isRepeat: true)
        #expect(props == ["kind": "type_answer", "output_kind": "several", "is_repeat": "true"])
    }

    @Test func holdLabels() {
        #expect(HoldFollowUpState.idle(keys: "fn").label == "Hold fn to follow up")
        #expect(HoldFollowUpState.listening.label == "Listening… let go to send")
        #expect(HoldFollowUpState.sending.label == "Sending")
    }

    @Test func radiiRule() {
        #expect(HelpiiArcCard.radii().inner == 10 && HelpiiArcCard.radii().outer == 17)
        #expect(HelpiiArcCard.radii(outer: 20).inner == 13)
        #expect(HelpiiArcCard.radii(outer: 3).inner == 0)
    }

    @Test func moreButtonHelp() {
        #expect(HelpiiEdgeDeckMoreButton.help(.left) == "Show the windows on the left")
        #expect(HelpiiEdgeDeckMoreButton.help(.right) == "Show the windows on the right")
    }
}

@Suite struct ContentTests {
    private func job(outcome: HelpiiJob.Outcome = .done, seen: Bool = false, artifacts: [String] = [], answer: HelpiiAnswer? = nil, summary: String? = nil) -> HelpiiJob {
        HelpiiJob(id: "x", title: "Title", prompt: "p", threadID: "t", folderPath: "/f", createdAt: Date(timeIntervalSinceReferenceDate: 0), outcome: outcome, summary: summary, artifactEntries: artifacts, isSeen: seen, answer: answer)
    }

    /// The card builder and the sidebar both read the job's display name.
    @Test func cardShowsTheShortName() {
        var named = job()
        named.nickname = "Scout"
        #expect(HelpiiArcCardContent(job: named, task: nil).title == "Scout")
        named.nickname = "  "
        #expect(HelpiiArcCardContent(job: named, task: nil).title == "Title")
    }

    @Test func doneJobGetsReadyRequest() {
        let content = HelpiiArcCardContent(job: job(artifacts: ["/a/b.pdf"]), task: nil)
        #expect(content.state == .new && content.railKey == "job:x" && content.jobID == "x")
        #expect(content.request == .ready(.file(path: "/a/b.pdf", isDirectory: false)))
        #expect(content.face == .summary)
    }

    @Test func answerSuppressesReadyRequest() {
        let content = HelpiiArcCardContent(job: job(answer: HelpiiAnswer(line: "L")), task: nil)
        #expect(content.request == nil && content.face == .answer)
    }

    @Test func failedAndStopped() {
        #expect(HelpiiArcCardContent(job: job(outcome: .failed, summary: "boom"), task: nil).request == .failed(reason: "boom"))
        #expect(HelpiiArcCardContent(job: job(outcome: .stopped, summary: JobCopy.stoppedByYou), task: nil).request == .stopped(.stoppedByYou))
        #expect(HelpiiArcCardContent(job: job(outcome: .stopped), task: nil).request == .stopped(.cutOff))
    }

    @Test func workingIsLive() {
        let content = HelpiiArcCardContent(job: job(outcome: .working), task: nil)
        #expect(content.taskIsRunning && content.face == .working && content.state == .working)
    }

    @Test func linkFileTitle() {
        #expect(ArcFile(path: "https://github.com/o/r", isLink: true).title == "GitHub repo")
        #expect(ArcFile(path: "https://", isLink: true).title == "Link")
        #expect(ArcFile(path: "/x/y.txt").title == "y.txt")
    }

    @Test func readyFromFiles() {
        #expect(ReadyOutput.make(from: []) == .nothing)
        #expect(ReadyOutput.make(from: [ArcFile(path: "https://a", isLink: true)]) == .link(url: "https://a"))
        #expect(ReadyOutput.make(from: [ArcFile(path: "/a"), ArcFile(path: "/b")]) == .files(count: 2))
    }

    @Test func themeWashAlpha() {
        #expect(ArcCardPaper.cream.theme.washAlpha == 0.62)
    }

    @Test func progressFraction() {
        #expect(HelpiiArcProgressBar.fraction(done: 1, total: 4) == 0.25)
        #expect(HelpiiArcProgressBar.fraction(done: 1, total: 0) == 0)
        #expect(HelpiiArcPlan(steps: [.init(text: "a", isDone: true), .init(text: "b", isDone: false)]).doneCount == 1)
    }
}

@MainActor
@Suite struct OffscreenLayoutTests {
    private func content(_ state: HelpiiStickyHeaderState) -> HelpiiArcCardContent {
        var c = HelpiiArcCardContent(railKey: "job:x", title: "A task with a title", state: state)
        c.summary = "Summary line"
        return c
    }

    @Test func cardIsDesignSize() {
        let size = fitting(HelpiiArcCard(content: content(.done), isLive: true, showsCover: false))
        #expect(size == CGSize(width: 494, height: 314))
    }

    @Test func allFacesRender() {
        var plan = content(.working)
        plan.plan = HelpiiArcPlan(steps: [.init(text: "one", isDone: true), .init(text: "two", isDone: false)])
        plan.taskIsRunning = true
        var answered = content(.new)
        answered.answer = HelpiiAnswer(line: "Line", numbers: [.init(value: "4", label: "Count")], list: [.init(text: "row", detail: "d")], ranked: true)
        var request = content(.needsYou)
        request.request = .computerUse(reason: nil)
        for c in [content(.done), content(.pinning), content(.idle), plan, answered, request] {
            #expect(renders(HelpiiArcCard(content: c, isLive: true, showsCover: false)))
            #expect(renders(HelpiiArcCard(content: c, isLive: false, showsCover: true)))
        }
    }

    @Test func resultBlocksRender() {
        let answers: [HelpiiAnswer] = [
            HelpiiAnswer(line: "tiles", numbers: [.init(value: "1", label: "a"), .init(value: "2", label: "b")]),
            HelpiiAnswer(line: "changes", numbers: [.init(value: "2", label: "a", was: "1", better: "higher")]),
            HelpiiAnswer(line: "progress", numbers: [.init(value: "2", label: "a", of: "4")]),
            HelpiiAnswer(line: "done", done: [.init(did: "Did", what: "it", link: "https://a")]),
            HelpiiAnswer(line: "draft", draft: .init(text: "Hello", to: "Sam")),
            HelpiiAnswer(line: "ask", ask: [.init(answer: "Yes"), .init(answer: "No")]),
            HelpiiAnswer(line: "ask rows", ask: [.init(answer: "Yes", detail: "d"), .init(file: "/a/b.pdf")]),
            HelpiiAnswer(line: "note", note: "Sticky"),
            HelpiiAnswer(line: "quiet", quiet: true),
        ]
        for answer in answers {
            #expect(renders(HelpiiResultCardFace(title: "T", answer: answer, whenLine: "Checked at 3"), width: 428, height: 240))
        }
    }

    @Test func moreButtonHeight() {
        #expect(fitting(HelpiiEdgeDeckMoreButton(side: .left, count: 3, action: {})).height == 26)
    }

    @Test func titleBarHeight() {
        let bar = HelpiiStickyScreenTitleBar(state: .done, paper: .cream, name: "N", closeHelp: "h", onClose: {}, onExpand: {})
        #expect(fitting(bar).height == 34)
    }

    @Test func deckRendersWithItems() {
        let rig = Rig(count: 7)
        rig.tick()
        rig.model.deckFocusIndex = 3
        let root = EdgeShelfRootView(
            model: rig.model,
            actions: rig.engine.actions,
            content: { HelpiiArcCardContent(railKey: $0.key, title: $0.title, state: .done) },
            cardActions: { _ in ArcCardActions() }
        )
        #expect(renders(root, width: 1512, height: 982))
    }

    @Test func framesFlowIntoEngineGeometry() {
        // Hosting offscreen runs preferences on layout; no window is ordered.
        let rig = Rig(count: 5)
        rig.tick()
        rig.model.deckFocusIndex = 2
        let root = EdgeShelfRootView(
            model: rig.model,
            actions: rig.engine.actions,
            content: { HelpiiArcCardContent(railKey: $0.key, title: $0.title, state: .done) },
            cardActions: { _ in ArcCardActions() }
        )
        let hosting = NSHostingView(rootView: root.frame(width: 1512, height: 982))
        hosting.frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        hosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        hosting.layoutSubtreeIfNeeded()
        let metrics = rig.model.topArcMetrics!
        let expected = TopArcLayout.exposedFace(index: 1, front: 2, hovered: nil, metrics: metrics)
        let face = rig.engine.geometry.faceFrames[rig.model.items[1].key]
        #expect(face == expected)
        #expect(rig.engine.geometry.railFrame == TopArcLayout.railFrame(count: 5, front: 2, hovered: nil, metrics: metrics))
    }

    @Test func removalShrinkValues() {
        #expect(DeckShrink.anchor(center: CGPoint(x: 50, y: 25), panel: CGSize(width: 100, height: 100)) == UnitPoint(x: 0.5, y: 0.25))
        #expect(DeckShrink.anchor(center: CGPoint(x: 50, y: 25), panel: .zero) == UnitPoint(x: 0.5, y: 0.5))
    }

    @Test func itemAnimationIsNilOnlyWhenClosingInstantly() {
        #expect(DeckAnimation.item(isOpen: false, closesInstantly: true, rank: 2) == nil)
        #expect(DeckAnimation.item(isOpen: false, closesInstantly: false, rank: 2) != nil)
        #expect(DeckAnimation.item(isOpen: true, closesInstantly: true, rank: 2) != nil)
    }

    @Test func backgroundStops() {
        #expect(HelpiiTopArcBackground.radialStops.map(\.location) == [0, 0.38, 0.60, 0.80, 0.92, 1.0])
        #expect(HelpiiTopArcBackground.radialStops.map(\.opacity) == [1, 0.96, 0.78, 0.42, 0.12, 0])
    }

    @Test func panelConfiguration() {
        // Creating a panel does not order it on screen.
        _ = NSApplication.shared
        let panel = HelpiiEdgeShelfPanel.make(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        #expect(panel.level.rawValue == 27)
        #expect(!panel.isOpaque && !panel.hasShadow && !panel.hidesOnDeactivate && !panel.isReleasedWhenClosed)
        #expect(panel.ignoresMouseEvents && !panel.canBecomeKey)
        #expect(panel.collectionBehavior == [.canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle])
        panel.allowsKeyFocusForTextEntry = true
        #expect(panel.canBecomeKey)
        #expect(!panel.isVisible)
    }
}

@MainActor
private final class RecordingThumbnails: ArcFileThumbnailLoading {
    var iconPaths: [String] = []
    var loaded: [String] = []
    func icon(forPath path: String) -> NSImage? {
        iconPaths.append(path)
        return NSImage(size: NSSize(width: 8, height: 8))
    }
    func loadThumbnail(path: String, completion: @escaping @MainActor (NSImage?) -> Void) {
        loaded.append(path)
        completion(NSImage(size: NSSize(width: 8, height: 8)))
    }
}

@MainActor
@Suite struct ArcFileThumbnailTests {
    @Test func specMatchesContract() {
        #expect(ArcFileThumbnailSpec.requestSize == CGSize(width: 180, height: 124))
        #expect(ArcFileThumbnailSpec.scale == 2)
        #expect(ArcFileThumbnailSpec.displayHeight == 56)
        #expect(ArcFileThumbnailSpec.cornerRadius == 4)
    }

    @Test func chipAsksLoaderForFileIconButNotForLinks() {
        let loader = RecordingThumbnails()
        let view = VStack {
            ArcFileChipIcon(file: ArcFile(path: "/tmp/report.pdf"))
            ArcFileChipIcon(file: ArcFile(path: "https://example.com", isLink: true))
        }
        .environment(\.arcFileThumbnails, loader)
        _ = fitting(view)
        #expect(loader.iconPaths.contains("/tmp/report.pdf"))
        #expect(!loader.iconPaths.contains("https://example.com"))
    }

    @Test func holdLabelShowsItsState() {
        #expect(HoldFollowUpState.listening.label == ArcCopy.listening)
        #expect(HoldFollowUpState.sending.label == ArcCopy.sending)
    }
}

@MainActor @Suite struct CardPaperFindings {
    @Test func theResultLineFollowsQuiet() {
        #expect(HelpiiResultCardFace.lineStyle(quiet: true) == .init(isSemibold: false, inkOpacity: 0.75, fillOpacity: 0.06, fillIsInk: true))
        #expect(HelpiiResultCardFace.lineStyle(quiet: false) == .init(isSemibold: true, inkOpacity: 1, fillOpacity: 0.72, fillIsInk: false))
    }

    @Test func aQuietAnswerReadsCheckedInTheBar() {
        var content = HelpiiArcCardContent(railKey: "r", title: "T", state: .done)
        content.answer = HelpiiAnswer(line: "All fine", quiet: true)
        #expect(HelpiiArcCard.titleOverride(for: content) == "Checked")
        content.answer = HelpiiAnswer(line: "All fine")
        #expect(HelpiiArcCard.titleOverride(for: content) == nil)
    }

    @Test func aSuggestedCoverFitsByTheSixStepTable() {
        #expect(ArcTextFit.coverTable(for: .suggested).map(\.state) == [30, 28, 26, 24, 22, 20])
        #expect(ArcTextFit.coverTable(for: .suggested).map(\.title) == [30, 28, 26, 24, 22, 20])
        #expect(ArcTextFit.coverTable(for: .working) == ArcTextFit.cover)
        #expect(HelpiiArcCover.titleOpacity(state: .done) == 1)
        #expect(HelpiiArcCover.titleOpacity(state: .idle) == 1)
        #expect(HelpiiArcCover.titleOpacity(state: .working) == 0.85)
    }

    @Test func planRowOpacitiesFollowState() {
        #expect(HelpiiArcPlanStepRow.textOpacity(isDone: true, isNow: false) == 0.5)
        #expect(HelpiiArcPlanStepRow.textOpacity(isDone: false, isNow: true) == 0.95)
        #expect(HelpiiArcPlanStepRow.textOpacity(isDone: false, isNow: false) == 0.7)
    }

    @Test func theFileStackIsOnAnswerAndNoteFacesOnly() {
        var content = HelpiiArcCardContent(railKey: "r", title: "T", state: .done)
        content.files = [ArcFile(path: "/tmp/a.pdf")]
        #expect(!HelpiiArcCard.showsFileStack(content, hasNote: false))
        #expect(HelpiiArcCard.showsFileStack(content, hasNote: true))
        content.answer = HelpiiAnswer(line: "L")
        #expect(HelpiiArcCard.showsFileStack(content, hasNote: false))
        content.files = []
        #expect(!HelpiiArcCard.showsFileStack(content, hasNote: true))
        #expect(HelpiiArcCard.fileStackTrailingInset == 132)
        #expect(HelpiiStickyFileCardStack.rotation(index: 1, arrived: true) == 2.5)
        #expect(HelpiiStickyFileCardStack.rotation(index: 0, arrived: false) == 7)
        #expect(HelpiiStickyFileCardStack.arrivalDelay(index: 2) == 0.08 + 0.14)
    }

    @Test func doneRowsShowTheirLinkOrFile() {
        #expect(DoneReceipt.iconFile(for: HelpiiAnswer.DoneRow(did: "Sent", what: "x")) == nil)
        #expect(DoneReceipt.iconFile(for: HelpiiAnswer.DoneRow(did: "Sent", what: "x", link: "https://a.example/b"))?.isLink == true)
        #expect(DoneReceipt.iconFile(for: HelpiiAnswer.DoneRow(did: "Saved", what: "x", link: "/tmp/a.pdf"))?.isLink == false)
    }

    @Test func theRestartedLine() {
        #expect(HelpiiCardFooterRequest.stopped(.restarted).detail == "This stopped when HeyHelpii restarted.")
    }

    @Test func cardsRenderOnPaperForEveryFace() {
        var content = HelpiiArcCardContent(railKey: "r", title: "T", state: .done)
        content.paper = ArcCardPaper(fillHex: "#D7E5FF", inkHex: "#1B3A8C", softHex: "#EBF1FD", textInkHex: "#0E1A1F")
        content.files = [ArcFile(path: "/tmp/a.pdf")]
        content.answer = HelpiiAnswer(line: "L", done: [HelpiiAnswer.DoneRow(did: "Saved", what: "x", link: "/tmp/a.pdf")])
        #expect(renders(HelpiiArcCard(content: content, isLive: false, showsCover: true), width: 494, height: 314))
    }
}

/// One paper per key, least used first, cream never picked; the card wears the stock.
@Suite struct PaperStockTests {
    private final class Store {
        var stored: [String: String] = [:]
        var picks: [[ArcPaperStock]] = []
        lazy var assignments = HelpiiPaperStockAssignments(
            load: { [unowned self] in stored },
            save: { [unowned self] in stored = $0 },
            pick: { [unowned self] in picks.append($0); return $0.last }
        )
    }

    @Test func storedPaperIsReused() {
        let store = Store()
        store.stored = ["job:a": "mint"]
        #expect(store.assignments.stock(forKey: "job:a") == .mint)
        #expect(store.picks.isEmpty)
    }

    @Test func newKeyTakesALeastUsedStockAndIsSaved() {
        let store = Store()
        #expect(store.assignments.stock(forKey: "job:a") == .kraft)
        #expect(store.picks.last == HelpiiPaperStockAssignments.candidates)
        #expect(store.stored["job:a"] == "kraft")
        // kraft is used once, so it drops out of the next pick.
        #expect(store.assignments.stock(forKey: "helpii:b") == .peach)
        #expect(store.picks.last == [.sky, .blush, .butter, .mint, .periwinkle, .peach])
        #expect(store.stored == ["job:a": "kraft", "helpii:b": "peach"])
    }

    @Test func candidatesExcludeCreamInOrder() {
        #expect(HelpiiPaperStockAssignments.candidates == [.sky, .blush, .butter, .mint, .periwinkle, .peach, .kraft])
        #expect(HelpiiPaperStockAssignments.defaultsKey == "helpii.notePaperColors.v1")
        // Stored creams and unknown names are not counted; a key with an unknown name is assigned again.
        let least = HelpiiPaperStockAssignments.leastUsed(in: ["x": "cream", "y": "plaid", "z": "sky"])
        #expect(least == [.blush, .butter, .mint, .periwinkle, .peach, .kraft])
        let store = Store()
        store.stored = ["job:a": "plaid"]
        #expect(store.assignments.stock(forKey: "job:a") == .kraft)
        #expect(store.stored["job:a"] == "kraft")
    }

    @Test func paperFromStock() {
        let sky = ArcCardPaper(stock: .sky)
        #expect(sky.fillHex == "#D7E5FF" && sky.textInkHex == "#0E1A1F" && sky.inkHex == "#1B3A8C" && sky.softHex == "#EBF1FD")
        #expect(ArcCardPaper(stock: .cream) == .cream)
        #expect(ArcPaperStock.allCases.map(\.rawValue) == ["sky", "butter", "mint", "periwinkle", "peach", "blush", "kraft", "cream"])
    }
}
