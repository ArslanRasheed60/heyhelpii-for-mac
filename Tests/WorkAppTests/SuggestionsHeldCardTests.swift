import AppKit
import HelpiiDesign
import CursorMotionKit
import Foundation
import InkNotesUI
import JobsKit
import AppCore
import PortraitsKit
import ProactiveKit
import SwiftUI
import Testing
@testable import WorkApp

/// Build list 163.
@Suite(.serialized) @MainActor
struct SuggestionsHeldCardTests {
    @Test func theCarouselPlacesPages() {
        typealias P = WorkSuggestionsPageView
        // 51 in; 100 kept free beside a full page when there are two or more, else 16; at most 600.
        #expect(P.pageWidth(available: 900, cardCount: 3) == 600)
        #expect(P.pageWidth(available: 600, cardCount: 3) == CGFloat(533))
        #expect(P.pageWidth(available: 700, cardCount: 1) == 600)
        #expect(P.pageWidth(available: 700, cardCount: 2) == CGFloat(549))
        #expect(P.pageX(offset: 0, pageWidth: 500) == 51 && P.pageX(offset: 1, pageWidth: 500) == 51 + 528 && P.pageX(offset: -1, pageWidth: 500) == 51 - 528)
    }

    @Test func theHeldHelpiiFollowsTheVoice() {
        typealias H = WorkSuggestionHeldCard
        #expect(H.expression(.idle) == .curious && H.expression(.listening) == .listening && H.expression(.processing) == .thinking && H.expression(.responding) == .happy)
        #expect(H.handPose(.idle) == (0, 0, 8) && H.handPose(.listening) == (7, -3, 14) && H.handPose(.processing) == (-9, 1, 4) && H.handPose(.responding) == (12, -6, 24))
        #expect(abs(H.visibleFraction - 0.7794871794871795) < 1e-12)
    }

    @Test func thePageFollowsTheVoiceAndDrawsTheHeldCard() throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let card = ProactiveSuggestedAgentCard(
            title: "Tidy the March invoices", description: "Three invoices in Downloads have no folder yet. I can file them under Finance and rename them by date.",
            agentPrompt: "p", checkReason: .conversation, createdAt: Date())
        _ = h.work.proactive.coordinator.suggestions.addOffer(card)
        let page = h.work.suggestionsPage
        page.open()
        h.environment.companionState.voiceState = .listening
        #expect(page.voiceState == .listening)
        let view = WorkSuggestionsPageView(model: page, talkKeyLabel: "⌃⌥")
            .environment(\.homeSpaceSurfaceMetrics, .expanded)
            .frame(width: 760, height: 620)
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(x: 0, y: 0, width: 760, height: 620)
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("suggestions-held-card.png"))
        }
        #expect(bitmap.pixelsWide > 0)
    }
}

@Suite(.serialized) @MainActor
struct SuggestionPresenterTests {
    @Test func theRoutinesEntryShowsWhoHasAnIdea() throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        #expect(h.work.settings.routines.suggestionsPresenter() == nil)
        _ = h.work.proactive.coordinator.suggestions.addOffer(
            ProactiveSuggestedAgentCard(title: "Sort receipts", description: "d", agentPrompt: "p", checkReason: .conversation, createdAt: Date()))
        h.work.suggestionsPage.rebuild()
        let presenter = try #require(h.work.settings.routines.suggestionsPresenter())
        let host = NSHostingView(rootView: presenter.padding(20).background(Color(white: 0.12)).environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("suggestion-presenter.png"))
        }
        // Full: an 88 portrait, 1.18 tall.
        #expect(host.fittingSize.height >= 88 * 1.18)
    }
}

@Suite(.serialized) @MainActor
struct SuggestionNoThanksTests {
    @Test func afterNoTheirNoThanksShowsAboveTheReasonField() throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        _ = h.work.proactive.coordinator.suggestions.addOffer(
            ProactiveSuggestedAgentCard(title: "Sort receipts", description: "Six receipts in Downloads.", agentPrompt: "p", checkReason: .conversation, createdAt: Date()))
        let page = h.work.suggestionsPage
        page.open()
        let id = try #require(page.selectedID)
        page.no(id)
        let card = try #require(page.page.cards.first)
        #expect(card.isAwaitingDenyReason)
        #expect(SuggestionsPageViewModel.noThanksBubble == "No thanks.")
        #expect(card.denyPrompt == "Tell A new Helpii why")
        let view = WorkSuggestionsPageView(model: page, talkKeyLabel: nil)
            .environment(\.homeSpaceSurfaceMetrics, .compact)
            .frame(width: 640, height: 640)
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(x: 0, y: 0, width: 640, height: 640)
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("suggestion-no-thanks.png"))
        }
        #expect(bitmap.pixelsWide > 0)
    }
}

@Suite struct NoteMarksTests {
    @Test func marksFollowTheJob() {
        typealias M = WorkNoteMarks
        #expect(M.marks(.working) == M(stamp: .writing, sticker: .live))
        #expect(M.marks(.needsYou) == M(stamp: .needsYou, sticker: .needsYou))
        #expect(M.marks(.finished(seen: false)) == M(stamp: .ready, sticker: .new))
        #expect(M.marks(.finished(seen: true)) == M(stamp: .done))
        #expect(M.marks(.routine(paused: true)) == M(stamp: .paused) && M.marks(.routine(paused: false)) == M(stamp: .watching))
        let job = HelpiiJob(id: "j", title: "T", prompt: "p", threadID: "t", folderPath: "/f", createdAt: Date(timeIntervalSinceReferenceDate: 0), outcome: .done, isSeen: false)
        #expect(M.phase(job: job, task: nil, routinePaused: nil) == .finished(seen: false))
        #expect(M.phase(job: job, task: nil, routinePaused: false) == .routine(paused: false))
        // A routine's job shows its schedule as a tag, a plan its progress.
        let routine = M.marks(.routine(paused: false), routineLabel: "Every day at 9:00", plan: (done: 1, total: 4))
        #expect(routine.stamp == nil && routine.tag == M.Tag(status: .watching, text: "Every day at 9:00") && routine.progress == 0.25)
        #expect(M.marks(.routine(paused: true), routineLabel: "Every day at 9:00", plan: nil).tag?.status == .paused)
        #expect(M.marks(.working, routineLabel: nil, plan: (done: 0, total: 0)).progress == nil)
    }

    @MainActor @Test func theSheetDrawsItsMarks() throws {
        let view = HStack(spacing: 14) {
            InkPaperStamp(status: .writing)
            InkPaperSticker(kind: .live, diameter: 40)
            InkPaperStamp(status: .ready)
            InkPaperSticker(kind: .new, diameter: 40)
            InkPaperStamp(status: .needsYou)
            InkPaperSticker(kind: .needsYou, diameter: 40)
        }
        .padding(16)
        .background(Color(red: 0.98, green: 0.96, blue: 0.9))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("note-marks.png"))
        }
        #expect(image.width > 0)
    }
}
