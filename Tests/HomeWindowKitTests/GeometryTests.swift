import Foundation
import Testing
@testable import HomeWindowKit

private let screenA = HeyHelpiiWindowScreenInfo(frame: CGRect(x: 0, y: 0, width: 1600, height: 1000), visibleFrame: CGRect(x: 0, y: 40, width: 1600, height: 930))
private let screenB = HeyHelpiiWindowScreenInfo(frame: CGRect(x: 1600, y: 0, width: 1000, height: 800), visibleFrame: CGRect(x: 1600, y: 0, width: 1000, height: 800))

@Test func defaultFrameCapsAndCenters() {
    let large = HeyHelpiiWindowGeometry.defaultFrame(in: CGRect(x: 0, y: 40, width: 1600, height: 930))
    #expect(large.size == CGSize(width: 1120, height: 780))
    #expect(large.midX == 800 && large.midY == 505)
    let small = HeyHelpiiWindowGeometry.defaultFrame(in: CGRect(x: 0, y: 0, width: 1000, height: 600))
    #expect(abs(small.width - 860) < 0.001 && abs(small.height - 516) < 0.001)
}

@Test func savedFrameParseRejectsSmallAndMissing() {
    #expect(HeyHelpiiWindowGeometry.parseSavedFrame(nil) == nil)
    #expect(HeyHelpiiWindowGeometry.parseSavedFrame(NSStringFromRect(CGRect(x: 0, y: 0, width: 100, height: 500))) == nil)
    #expect(HeyHelpiiWindowGeometry.parseSavedFrame(NSStringFromRect(CGRect(x: 0, y: 0, width: 500, height: 100))) == nil)
    #expect(HeyHelpiiWindowGeometry.parseSavedFrame(NSStringFromRect(CGRect(x: 3, y: 4, width: 500, height: 400))) == CGRect(x: 3, y: 4, width: 500, height: 400))
}

@Test func restoreTransfersProportionallyBetweenScreens() {
    // On screen A at fractions x = 300/(1600-800), y from top = (970-870)/(930-600).
    let saved = CGRect(x: 300, y: 270, width: 800, height: 600)
    let result = HeyHelpiiWindowGeometry.restoredFrame(saved: saved, screens: [screenA, screenB], target: screenB)
    #expect(result.size == CGSize(width: 800, height: 600))
    #expect(abs(result.minX - (1600 + 0.375 * 200)) < 0.001)
    let fy = 100.0 / 330.0
    #expect(abs(result.minY - (800 - 600 - fy * 200)) < 0.001)
}

@Test func restoreClampsSizeToTarget() {
    let saved = CGRect(x: 0, y: 40, width: 1500, height: 900)
    let result = HeyHelpiiWindowGeometry.restoredFrame(saved: saved, screens: [screenA, screenB], target: screenB)
    #expect(result.size == CGSize(width: 1000, height: 800))
    #expect(screenB.visibleFrame.contains(result))
}

@Test func restoreOnSameScreenClampsPosition() {
    let saved = CGRect(x: 1200, y: 600, width: 800, height: 600)
    let result = HeyHelpiiWindowGeometry.restoredFrame(saved: saved, screens: [screenA], target: screenA)
    #expect(result == CGRect(x: 800, y: 370, width: 800, height: 600))
}

@Test func restoreOffscreenCenters() {
    let saved = CGRect(x: 9000, y: 9000, width: 800, height: 600)
    let result = HeyHelpiiWindowGeometry.restoredFrame(saved: saved, screens: [screenA], target: screenA)
    #expect(result.midX == screenA.visibleFrame.midX && result.midY == screenA.visibleFrame.midY)
    #expect(result.size == saved.size)
}

@Test func documentClampMatchesFormula() {
    #expect(HeyHelpiiWindowGeometry.clampedDocumentWidth(proposed: 900, windowWidth: 1200, sidebarShown: true) == 552)
    #expect(HeyHelpiiWindowGeometry.clampedDocumentWidth(proposed: 900, windowWidth: 1200, sidebarShown: false) == 796)
    #expect(HeyHelpiiWindowGeometry.clampedDocumentWidth(proposed: 100, windowWidth: 1200, sidebarShown: true) == 340)
    // The floor wins even when the window cannot fit it.
    #expect(HeyHelpiiWindowGeometry.clampedDocumentWidth(proposed: 900, windowWidth: 640, sidebarShown: true) == 340)
}

@Test func documentWidthDefaults() {
    #expect(HeyHelpiiWindowGeometry.initialDocumentWidth(saved: nil) == 540)
    #expect(HeyHelpiiWindowGeometry.initialDocumentWidth(saved: 0) == 540)
    #expect(HeyHelpiiWindowGeometry.initialDocumentWidth(saved: 200) == 340)
    #expect(HeyHelpiiWindowGeometry.initialDocumentWidth(saved: 610) == 610)
}

@Test func widening() {
    let visible = CGRect(x: 0, y: 0, width: 1400, height: 900)
    #expect(HeyHelpiiWindowGeometry.requiredWidth(documentWidth: 540, sidebarShown: true) == 1188)
    #expect(HeyHelpiiWindowGeometry.requiredWidth(documentWidth: 540, sidebarShown: false) == 944)
    let same = CGRect(x: 0, y: 0, width: 1188, height: 700)
    #expect(HeyHelpiiWindowGeometry.widenedFrame(same, documentWidth: 540, sidebarShown: true, visible: visible) == same)
    let shifted = HeyHelpiiWindowGeometry.widenedFrame(CGRect(x: 500, y: 0, width: 800, height: 700), documentWidth: 540, sidebarShown: true, visible: visible)
    #expect(shifted == CGRect(x: 212, y: 0, width: 1188, height: 700))
    let capped = HeyHelpiiWindowGeometry.widenedFrame(CGRect(x: 100, y: 0, width: 800, height: 700), documentWidth: 540, sidebarShown: true, visible: CGRect(x: 0, y: 0, width: 1000, height: 800))
    #expect(capped == CGRect(x: 0, y: 0, width: 1000, height: 700))
}

@Test func wideningAndSaveGates() {
    #expect(HeyHelpiiWindowGeometry.shouldWiden(documentWasOpen: false, isFullScreen: false, flightInProgress: false))
    #expect(!HeyHelpiiWindowGeometry.shouldWiden(documentWasOpen: true, isFullScreen: false, flightInProgress: false))
    #expect(!HeyHelpiiWindowGeometry.shouldWiden(documentWasOpen: false, isFullScreen: true, flightInProgress: false))
    #expect(!HeyHelpiiWindowGeometry.shouldWiden(documentWasOpen: false, isFullScreen: false, flightInProgress: true))
    #expect(HeyHelpiiWindowGeometry.shouldSaveFrame(alpha: 1, isFullScreen: false, isMiniaturized: false))
    #expect(!HeyHelpiiWindowGeometry.shouldSaveFrame(alpha: 0.99, isFullScreen: false, isMiniaturized: false))
    #expect(!HeyHelpiiWindowGeometry.shouldSaveFrame(alpha: 1, isFullScreen: true, isMiniaturized: false))
    #expect(!HeyHelpiiWindowGeometry.shouldSaveFrame(alpha: 1, isFullScreen: false, isMiniaturized: true))
}

@Test func paddingsAndLeadings() {
    #expect(HeyHelpiiWindowGeometry.cardLeadingPadding(sidebarShown: true) == 0)
    #expect(HeyHelpiiWindowGeometry.cardLeadingPadding(sidebarShown: false) == 8)
    #expect(HeyHelpiiWindowGeometry.titleLeading(sidebarShown: true) == 16)
    #expect(HeyHelpiiWindowGeometry.titleLeading(sidebarShown: false) == 116)
    #expect(HeyHelpiiWindowGeometry.settingsHeaderLeading(titleLeading: 16) == 140)
    #expect(HeyHelpiiWindowGeometry.settingsHeaderLeading(titleLeading: 200) == 200)
}

@Test func doubleClickDefault() {
    #expect(HeyHelpiiWindowDoubleClickAction(defaultsValue: "Minimize") == .miniaturize)
    #expect(HeyHelpiiWindowDoubleClickAction(defaultsValue: "Fullscreen") == .toggleFullScreen)
    #expect(HeyHelpiiWindowDoubleClickAction(defaultsValue: "Maximize") == .zoom)
    #expect(HeyHelpiiWindowDoubleClickAction(defaultsValue: nil) == .zoom)
}

@Test func keyDecisions() {
    typealias D = HeyHelpiiWindowKeyDecision
    #expect(D.decide(keyCode: 13, hasCommand: true, isEditingText: true, hasDocument: true) == .closeWindow)
    #expect(D.decide(keyCode: 13, hasCommand: false, isEditingText: false, hasDocument: false) == .pass)
    #expect(D.decide(keyCode: 0x35, hasCommand: false, isEditingText: true, hasDocument: true) == .resignEditing)
    #expect(D.decide(keyCode: 0x35, hasCommand: false, isEditingText: false, hasDocument: true) == .closeDocument)
    #expect(D.decide(keyCode: 0x35, hasCommand: false, isEditingText: false, hasDocument: false) == .pass)
}

@Test func responderGate() {
    typealias G = HeyHelpiiWindowResponderGate
    for type: UInt in [1, 2, 3, 0x19] {
        #expect(G.allowsEditableResponder(eventType: type, keyCode: nil, eventBelongsToWindow: true))
        #expect(!G.allowsEditableResponder(eventType: type, keyCode: nil, eventBelongsToWindow: false))
    }
    #expect(G.allowsEditableResponder(eventType: 10, keyCode: 0x30, eventBelongsToWindow: true))
    #expect(!G.allowsEditableResponder(eventType: 10, keyCode: 0, eventBelongsToWindow: true))
    #expect(!G.allowsEditableResponder(eventType: nil, keyCode: nil, eventBelongsToWindow: true))
    #expect(!G.allowsEditableResponder(eventType: 22, keyCode: nil, eventBelongsToWindow: true))
}

/// The main chat never does.
@Suite struct WindowStopButtonTests {
    private func thread(busy: Bool, target: HeyHelpiiWindowSendPlan.Target) -> HeyHelpiiWindowThreadContent {
        HeyHelpiiWindowThreadContent(key: "k", title: "T", subtitle: "", isBusy: busy, symbolName: "s", sendTarget: target, turns: [], liveTurn: nil, liveTurnID: nil, didFinishLoading: true)
    }

    @Test func stopShowsForAWorkingAgentOnly() {
        #expect(HeyHelpiiWindowComposer.showsStop(thread(busy: true, target: .job(id: "j", name: "Reports"))))
        #expect(HeyHelpiiWindowComposer.showsStop(thread(busy: true, target: .helpii(slug: "pdf", name: "PDF Desk"))))
        #expect(!HeyHelpiiWindowComposer.showsStop(thread(busy: false, target: .job(id: "j", name: "Reports"))))
        #expect(!HeyHelpiiWindowComposer.showsStop(thread(busy: true, target: .companion)))
        #expect(HeyHelpiiWindowCopy.stopTask == "Stop this task")
    }
}

@Suite struct FirstAsksTests {
    private func thread(_ target: HeyHelpiiWindowSendPlan.Target, asks: [String], turns: [HeyHelpiiWindowTurn] = [], busy: Bool = false) -> HeyHelpiiWindowThreadContent {
        var content = HeyHelpiiWindowThreadContent(key: "k", title: "T", subtitle: "", isBusy: busy, symbolName: "s", sendTarget: target, turns: turns, liveTurn: nil, liveTurnID: nil, didFinishLoading: true)
        content.firstAsks = asks
        return content
    }

    @Test func blankOnesDropAndThreeAreKept() {
        #expect(HeyHelpiiWindowFirstAsks.visible([" one ", "", "  \n", "two", "three", "four"]) == ["one", "two", "three"])
        #expect(HeyHelpiiWindowFirstAsks.limit == 3)
    }

    @Test func theyShowOnlyInAHelpiisEmptyChat() {
        let helpii = HeyHelpiiWindowSendPlan.Target.helpii(slug: "ada", name: "Ada")
        #expect(HeyHelpiiWindowFirstAsks.shows(thread(helpii, asks: ["Plan it"]), pendingCount: 0))
        #expect(!HeyHelpiiWindowFirstAsks.shows(thread(helpii, asks: []), pendingCount: 0))
        #expect(!HeyHelpiiWindowFirstAsks.shows(thread(helpii, asks: ["Plan it"]), pendingCount: 1))
        #expect(!HeyHelpiiWindowFirstAsks.shows(thread(helpii, asks: ["Plan it"], busy: true), pendingCount: 0))
        let turn = HeyHelpiiWindowTurn(id: "t1", date: Date(timeIntervalSince1970: 0), prompt: "hi", replySegments: ["hello"])
        #expect(!HeyHelpiiWindowFirstAsks.shows(thread(helpii, asks: ["Plan it"], turns: [turn]), pendingCount: 0))
        #expect(!HeyHelpiiWindowFirstAsks.shows(thread(.job(id: "j", name: "J"), asks: ["Plan it"]), pendingCount: 0))
        #expect(!HeyHelpiiWindowFirstAsks.shows(thread(.companion, asks: ["Plan it"]), pendingCount: 0))
    }
}
