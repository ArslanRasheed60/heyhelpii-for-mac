import AppKit
import HelpiiDesign
import CursorLayers
import SwiftUI
import Testing
@testable import EdgeDeckKit

@MainActor private func hostedSubviews(_ view: some View) -> [NSView] {
    // No window: only the tree is built, nothing is shown. The hosted representables are what the screen would use.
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

@MainActor @Suite(.serialized) struct GelTrackMotionTests {
    @Test func indeterminateTrackSlides() {
        let hosts = hostedSubviews(HelpiiArcGelTrack(segmentCount: 0, doneCount: 0, currentIndex: nil, height: 16, isIndeterminate: true).frame(width: 200, height: 16))
            .compactMap { $0 as? CoreAnimationPingPongHostView }
        #expect(hosts.count == 1)
        #expect(HelpiiArcGelTrack.indeterminateTracks(width: 200) == [CoreAnimationPingPongTrack(.translationX, from: 0, to: 140, half: 1.4)])
        #expect(HelpiiArcGelTrack.indeterminateOffset(width: 200, reduceMotion: true) == 70)
        #expect(HelpiiArcGelTrack.indeterminateOffset(width: 200, reduceMotion: false) == 0)
    }

    @Test func currentSegmentBreathesAndShimmers() {
        let views = hostedSubviews(HelpiiArcGelTrack(segmentCount: 4, doneCount: 1, currentIndex: 1, height: 16, isIndeterminate: false).frame(width: 200, height: 16))
        #expect(views.contains { $0 is CoreAnimationPingPongHostView })
        #expect(views.contains { $0 is CoreAnimationShimmerSweepView })
        #expect(HelpiiArcGelTrack.currentSegmentTracks == [CoreAnimationPingPongTrack(.opacity, from: 0.25, to: 0.45, half: 1.1)])
        let segment = HelpiiArcGelTrack.liveSegment(count: 4, current: 1, width: 200)
        #expect(segment?.x == 50 && segment?.end == 100 && segment?.width == 50)
        #expect(HelpiiArcGelTrack.liveSegment(count: 4, current: 4, width: 200) == nil)
        #expect(!HelpiiArcGelTrack.showsShimmer(reduceMotion: true, segmentWidth: 50))
        #expect(!HelpiiArcGelTrack.showsShimmer(reduceMotion: false, segmentWidth: 0))
    }

    @Test func progressBarHostsTheTrackForAPlanAndForNoPlan() {
        let plan = HelpiiArcPlan(steps: [.init(text: "a", isDone: true), .init(text: "b", isDone: false)])
        #expect(HelpiiArcGelTrack.currentIndex(in: plan) == 1)
        #expect(hostedSubviews(HelpiiArcProgressBar(plan: nil).frame(width: 300)).contains { $0 is CoreAnimationPingPongHostView })
        #expect(hostedSubviews(HelpiiArcProgressBar(plan: plan).frame(width: 300)).contains { $0 is CoreAnimationShimmerSweepView })
    }

    @Test func workingCardLiveLineBreathes() {
        var content = HelpiiArcCardContent(railKey: "r", title: "t", state: .working)
        content.liveLine = "Reading the docs"
        let views = hostedSubviews(ArcCardBody(content: content, actions: ArcCardActions()).frame(width: 400, height: 300))
        #expect(views.contains { $0 is HelpiiBreathingTextView })
    }
}
