import AppKit
import HelpiiDesign
import EdgeDeckKit
import NotchChatUI
import NotchCore
import SwiftUI
import Testing

@testable import SurfacesApp

/// The notch job-update card.
@MainActor @Suite struct NotchUpdateCardTests {
    private func card(_ kind: HelpiiNotchUpdateKind, title: String = "Trip plan", body: String? = nil) -> NotchUpdateCard {
        NotchUpdateCard(railKey: "job:abc", kind: kind, seed: "abc", title: title, body: body)
    }

    @Test func theStampAndStatusLineFollowTheOutcome() {
        #expect(card(.needsYou).stamp.word == "you" && card(.needsYou).stamp.status == .needsYou)
        #expect(card(.failed).stamp.word == "oops" && card(.failed).stamp.status == .needsYou)
        #expect(card(.done).stamp.word == "done" && card(.done).stamp.status == .ready)
        var stopped = card(.failed)
        stopped.isStopped = true
        #expect(stopped.stamp.word == "stopped" && stopped.stamp.status == .paused)
        #expect(stopped.statusLine == "Interrupted")
        #expect(card(.failed).statusLine == "Didn't finish")
        #expect(card(.needsYou).statusLine == "Needs you" && card(.done).statusLine == "Done")
        // The status line is only the fallback: a summary wins.
        #expect(card(.done, body: "Booked both flights.").secondLine == "Booked both flights.")
        #expect(card(.done).secondLine == "Done")
        #expect(NotchUpdateCard.stampSeed(railKey: "") == 7)
        #expect(NotchUpdateCard.stampSeed(railKey: "a") == (7 * 31 + 97) & 0xffff)
    }

    @Test func theDoneTitle() {
        #expect(NotchUpdateCard.doneTitle(jobName: "Report", routineTitle: nil, readyOutput: nil) == "Report is done")
        #expect(NotchUpdateCard.doneTitle(jobName: "Report", routineTitle: nil, readyOutput: .file(path: "/a.pdf", isDirectory: false)) == "Report is ready")
        #expect(NotchUpdateCard.doneTitle(jobName: "Researching flights", routineTitle: nil, readyOutput: nil) == "Finished researching flights")
        #expect(NotchUpdateCard.doneTitle(jobName: "Researching flights", routineTitle: nil, readyOutput: .files(count: 3)) == "Researching flights is ready")
        #expect(NotchUpdateCard.doneTitle(jobName: "Job", routineTitle: "Morning digest", readyOutput: nil) == "Morning digest is done")
        #expect(NotchUpdateCard.doneTitle(jobName: " ", routineTitle: nil, readyOutput: nil) == "Your job is done")
        #expect(NotchUpdateCard.doneTitle(jobName: nil, routineTitle: nil, readyOutput: .files(count: 2)) == "Your job has something ready")
        #expect(NotchUpdateCard.doneTitle(jobName: "Report", routineTitle: nil, readyOutput: .nothing) == "Report is done")
    }

    @Test func theRequestRowsWords() {
        let failed = NotchUpdateCard.requestCopy(.failed(reason: "No network."), title: "Trip plan")
        #expect(failed.title == "Didn't finish Trip plan" && failed.detail == "No network.")
        #expect(NotchUpdateCard.requestCopy(.extraUsage, title: "Trip plan").detail == "Trip plan is a big one. Let it keep going?")
        let step = HelpiiCardFooterRequest.userStep(step: "Sign in to the site.")
        #expect(NotchUpdateCard.requestCopy(step, title: "Trip plan").title == step.title)
        #expect(NotchUpdateCard.requestCopy(.failed(reason: nil), title: "  ").title == HelpiiCardFooterRequest.failed(reason: nil).title)
        #expect(NotchUpdateCard.requestShowsStamp(step) && NotchUpdateCard.requestShowsStamp(.computerUse(reason: nil)))
        #expect(!NotchUpdateCard.requestShowsStamp(.failed(reason: nil)) && !NotchUpdateCard.requestShowsStamp(.extraUsage))
        #expect(NotchUpdateCard.requestGlyph(.computerUse(reason: nil)) == .macStep)
        #expect(NotchUpdateCard.requestGlyph(step) == .yourTurn)
        #expect(NotchUpdateCard.requestGlyph(.stopped(.cutOff)) == nil)
    }

    @Test func whichLayoutAndButtonsShow() {
        var needs = card(.needsYou)
        #expect(!needs.showsRequestRow)
        needs.request = .userStep(step: "Sign in.")
        needs.contentTitle = "Trip plan"
        #expect(needs.showsRequestRow)
        #expect(needs.sizingBodyText == "Sign in.")
        var done = card(.done, body: "All set.")
        done.request = .ready(.nothing)
        #expect(!done.showsRequestRow && done.sizingBodyText == "All set.")
        #expect(card(.failed, body: "Summary").sizingBodyText == nil)

        // Full report leads with nothing single to open; a file leads otherwise.
        done.hasReply = true
        done.readyOutput = nil
        #expect(done.reportIsPrimary && !done.showsReadyButton)
        done.readyOutput = .files(count: 3)
        #expect(done.reportIsPrimary && !done.showsReadyButton)
        done.readyOutput = .file(path: "/a.pdf", isDirectory: false)
        #expect(!done.reportIsPrimary && done.showsReadyButton && done.readyButtonSymbol == "arrow.up.right")
        done.hasReply = false
        #expect(!done.reportIsPrimary && done.showsReadyButton)
        done.readyOutput = .nothing
        #expect(done.showsReadyButton && done.readyButtonSymbol == nil)
        #expect(NotchUpdateCard.routineChipText(.init(title: "Digest", cadence: "Every day", runCount: 0)) == "Every day · run 1")
        #expect(NotchUpdateCard.routineChipText(.init(title: "Digest", cadence: "Every 2 hours", runCount: 14)) == "Every 2 hours · run 14")
    }

    @Test func fileKindsAndThePreviewSize() {
        #expect(NotchUpdateFileKind.kind(forPath: "/a/Report.PDF") == NotchUpdateFileKind(symbol: "doc.richtext.fill", tintHex: "#EF4444", label: "PDF"))
        #expect(NotchUpdateFileKind.kind(forPath: "/a/x.heic").label == "Image")
        #expect(NotchUpdateFileKind.kind(forPath: "/a/x.numbers").label == "Spreadsheet")
        #expect(NotchUpdateFileKind.kind(forPath: "/a/x.md") == NotchUpdateFileKind(symbol: "text.alignleft", tintHex: "#6366F1", label: "Markdown"))
        #expect(NotchUpdateFileKind.kind(forPath: "/a/x.key").label == "Slides")
        #expect(NotchUpdateFileKind.kind(forPath: "/a/x.kt").label == "Code" && NotchUpdateFileKind.kind(forPath: "/a/x.7z").label == "Archive")
        #expect(NotchUpdateFileKind.kind(forPath: "https://example.com/x") == NotchUpdateFileKind(symbol: "link", tintHex: "#3B82F6", label: "Link"))
        #expect(NotchUpdateFileKind.kind(forPath: "/a/folder").symbol == "folder.fill")
        #expect(NotchUpdateFileKind.kind(forPath: "/a/x.xyz") == NotchUpdateFileKind(symbol: "doc.fill", tintHex: "#94A3B8", label: "XYZ"))
        #expect(NotchUpdatePreviewSize.size(blockHeight: 78) == CGSize(width: 101, height: 78))
        #expect(NotchUpdatePreviewSize.size(blockHeight: 110) == CGSize(width: 132, height: 110))
        #expect(HelpiiHandoffGlyph.allCases.count == 4)
        for glyph in HelpiiHandoffGlyph.allCases {
            let host = NSHostingView(rootView: HelpiiHandoffGlyphView(glyph: glyph, ink: .black, size: 24))
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize == CGSize(width: 24, height: 24))
        }
    }

    // MARK: Pictures (written when `HEYHELPII_RENDER_DIR` is set)

    private func picture(_ card: NotchUpdateCard, block: CGFloat, name: String) -> NSBitmapImageRep? {
        let size = CGSize(width: 560, height: 32 + 4 + block + 20)
        let view = HelpiiNotchUpdateSurfaceView(card: card, top: 32, remaining: 8, blockHeight: block, thumbnail: { _ in nil }, actions: NotchUpdateCardActions())
            .frame(width: size.width, height: size.height, alignment: .top)
            .background(Color.black)
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        return bitmap
    }

    private var chip: NotchHandOffChip {
        NotchHandOffChip(symbolName: "doc.text", seed: 3, size: 32, fill: HelpiiColorValue(hex: "#D3F0DC"), ink: HelpiiColorValue(hex: "#0F5132"))
    }

    @Test func theThreeLayoutsDraw() throws {
        var done = card(.done, title: "Trip plan is ready", body: "Booked both flights and put the hotel options in a sheet for you to pick from.")
        done.chip = chip
        done.hasReply = true
        done.readyOutput = .file(path: "/tmp/Trip.pdf", isDirectory: false)
        done.routine = .init(title: "Weekly trip check", cadence: "Every day", runCount: 4)
        done.previewPaths = ["/tmp/Trip.pdf", "/tmp/Hotels.xlsx", "/tmp/Notes.md"]
        #expect(try #require(picture(done, block: 96, name: "update-card-done")).pixelsWide > 0)

        var stopped = card(.failed, title: "Trip plan")
        stopped.isStopped = true
        #expect(try #require(picture(stopped, block: 78, name: "update-card-interrupted")).pixelsWide > 0)

        var needs = card(.needsYou, title: "Trip plan")
        needs.chip = chip
        needs.contentTitle = "Trip plan"
        needs.request = .userStep(step: "Sign in to the airline's site, then come back here.")
        #expect(try #require(picture(needs, block: 96, name: "update-card-request")).pixelsWide > 0)
    }

    // MARK: Buttons

    /// Full report puts the card away, then opens the report (the shell opens it inside the notch).
    @Test func fullReportDismissesTheCardThenOpensTheReport() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        var opened: [String] = []
        var currentWhenOpened: String?? = nil
        notch.noticeActions.openUpdate = { key in
            opened.append(key)
            currentWhenOpened = .some(notch.updates.current?.railKey)
        }
        var done = card(.done, title: "Trip plan is done")
        done.hasReply = true
        notch.presentUpdate(done)
        #expect(notch.updates.current?.railKey == "job:abc")
        notch.updateCardActions(railKey: "job:abc", card: done).fullReport()
        #expect(opened == ["job:abc"])
        #expect(currentWhenOpened == .some(nil))
    }

    /// The preview and the ready button open and put the card away; an answer button goes to the request handler and
    /// leaves the card until the request is resolved.
    @Test func thePreviewReadyAndAnswerButtons() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        var previews: [String] = []
        var readies: [String] = []
        var answers: [String] = []
        notch.noticeActions.updateOpenPreview = { _, path in previews.append(path) }
        notch.noticeActions.updateOpenReady = { readies.append($0) }
        notch.noticeActions.updateRequest = { _, _, title in answers.append(title) }
        var done = card(.done)
        done.previewPaths = ["/tmp/a.pdf", "/tmp/b.pdf"]
        notch.presentUpdate(done)
        notch.updateCardActions(railKey: "job:abc", card: done).openPreview()
        #expect(previews == ["/tmp/a.pdf"] && notch.updates.current == nil)
        notch.presentUpdate(done)
        notch.updateCardActions(railKey: "job:abc", card: done).openReady()
        #expect(readies == ["job:abc"] && notch.updates.current == nil)
        var needs = card(.needsYou)
        needs.request = .userStep(step: "Sign in.")
        notch.presentUpdate(needs)
        notch.updateCardActions(railKey: "job:abc", card: needs).request(.userStep(step: "Sign in."), "I'm done")
        #expect(answers == ["I'm done"] && notch.updates.current?.railKey == "job:abc")
    }
}

