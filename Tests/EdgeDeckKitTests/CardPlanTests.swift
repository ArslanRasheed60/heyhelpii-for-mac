import AppKit
import SwiftUI
import Testing
@testable import EdgeDeckKit

@MainActor @Suite struct CardPlanTests {
    private func plan(_ statuses: [String]) -> HelpiiArcPlan {
        HelpiiArcPlan(entries: statuses.enumerated().map { ("Step \($0.offset + 1)", $0.element) })
    }

    @Test func statusesMakeDoneAndNow() {
        let made = plan(["completed", "in_progress", "pending"])
        #expect(made.steps.map(\.isDone) == [true, false, false] && made.steps.map(\.isNow) == [false, true, false])
        #expect(plan(["completed", "inProgress"]).steps[1].isNow)
        // The current step: the first now and not done, else the first not done.
        #expect(plan(["completed", "pending", "in_progress"]).currentIndex == 2)
        #expect(plan(["completed", "pending", "pending"]).currentIndex == 1)
        #expect(plan(["completed", "completed"]).currentIndex == nil)
    }

    @Test func fourRowsSlideWithOneDoneAbove() {
        #expect(plan(["in_progress", "pending", "pending", "pending", "pending", "pending"]).visibleRange == 0..<4)
        #expect(plan(["completed", "completed", "completed", "in_progress", "pending", "pending"]).visibleRange == 2..<6)
        #expect(plan(["completed", "completed", "in_progress", "pending", "pending", "pending"]).visibleRange == 1..<5)
        #expect(plan(["completed", "completed", "completed"]).visibleRange == 0..<3)
        let finishing = plan(["completed", "in_progress"]).finishing()
        #expect(finishing.steps.map(\.text) == ["Step 1", "Step 2", "Finalizing"] && finishing.currentIndex == 2 && finishing.doneCount == 2)
    }

    @Test func theBarSaysWhatTheCardMeans() {
        let two = plan(["completed", "in_progress", "pending"])
        #expect(HelpiiArcProgressBar.label(plan: two, isLarge: true, showsLabel: true) == "1 of 3 steps")
        #expect(HelpiiArcProgressBar.label(plan: two, isLarge: false, showsLabel: true) == "1/3")
        #expect(HelpiiArcProgressBar.label(plan: nil, isLarge: true, showsLabel: true) == "Working")
        #expect(HelpiiArcProgressBar.label(plan: nil, isLarge: true, showsLabel: false) == nil)
        #expect(HelpiiArcProgressBar.label(plan: HelpiiArcPlan(steps: []), isLarge: false, showsLabel: true) == "Working")
        #expect([HelpiiArcProgressBar.trackHeight(isLarge: true, isCompact: false), HelpiiArcProgressBar.trackHeight(isLarge: false, isCompact: true), HelpiiArcProgressBar.trackHeight(isLarge: false, isCompact: false)] == [16, 9, 12])
        #expect([HelpiiArcProgressBar.labelSize(isLarge: true, isCompact: false), HelpiiArcProgressBar.labelSize(isLarge: false, isCompact: true), HelpiiArcProgressBar.labelSize(isLarge: false, isCompact: false)] == [21, 11, 14])
    }

    @Test func aWorkingCardDrawsTheWindowAndTheBar() throws {
        var content = HelpiiArcCardContent(railKey: "job:1", title: "Plan the Lisbon trip", state: .working)
        content.plan = plan(["completed", "completed", "completed", "in_progress", "pending", "pending"])
        content.liveLine = "Comparing three hotels near the river"
        content.taskIsRunning = true
        let view = HelpiiArcCard(content: content, isLive: true, showsCover: false)
            .frame(width: HelpiiArcCard.innerSize.width + 14, height: HelpiiArcCard.innerSize.height + 14)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("working-card-plan.png"))
        }
        #expect(image.width > 0)
    }

    @Test func theWorkingFaceFitsBetweenTheBarAndTheFooter() {
        var content = HelpiiArcCardContent(railKey: "job:1", title: "Plan the Lisbon trip", state: .working)
        content.plan = plan(["completed", "completed", "completed", "in_progress", "pending", "pending"])
        content.liveLine = "Comparing three hotels near the river"
        content.taskIsRunning = true
        let face = NSHostingView(rootView: ArcCardBody(content: content, actions: ArcCardActions()).frame(width: HelpiiArcCard.innerSize.width).fixedSize(horizontal: false, vertical: true))
        let footer = NSHostingView(rootView: HelpiiCardFooter(content: content, actions: ArcCardActions()).frame(width: HelpiiArcCard.innerSize.width).fixedSize(horizontal: false, vertical: true))
        #expect(footer.fittingSize.height == 44) // 8 + the 28 stop button + 8.
        #expect(face.fittingSize.height <= HelpiiArcCard.innerSize.height - HelpiiStickyScreenTitleBar.height - footer.fittingSize.height)
    }

    @Test func aQueuedOrWorkingCoverCarriesTheLargeBar() {
        #expect(HelpiiArcCover.showsBar(state: .queued) && HelpiiArcCover.showsBar(state: .working))
        #expect(!HelpiiArcCover.showsBar(state: .done) && !HelpiiArcCover.showsBar(state: .needsYou))
    }

    @Test func theLiveLineCarriesItsSitesAndApps() throws {
        var content = HelpiiArcCardContent(railKey: "job:1", title: "Compare flights", state: .working)
        content.liveLine = "reading kayak.com"
        content.liveLineKind = "read"
        content.liveLineIcons = [.site(host: "kayak.com"), .site(host: "skyscanner.net"), .app(toolkit: "gmail", name: "Gmail")]
        content.liveLineMoreIcons = 2
        content.taskIsRunning = true
        let view = HelpiiArcCard(content: content, isLive: true, showsCover: false)
            .frame(width: HelpiiArcCard.innerSize.width + 14, height: HelpiiArcCard.innerSize.height + 14)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("live-line-icons.png"))
        }
        #expect(image.width > 0)
    }

    @Test func theCoverLiftsInAndAway() throws {
        func render(_ progress: CGFloat) throws -> NSBitmapImageRep {
            let view = HelpiiArcCover(state: .working, title: "Plan the trip")
                .modifier(HelpiiArcCoverLift(progress: progress))
                .frame(width: 300, height: 180)
                .background(Color.black)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let rep = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("cover-lift-\(Int(progress * 100)).png"))
            }
            return rep
        }
        let gone = try render(0), half = try render(0.5), shown = try render(1)
        func brightness(_ rep: NSBitmapImageRep) -> CGFloat { rep.colorAt(x: 150, y: 90)?.brightnessComponent ?? 0 }
        #expect(brightness(gone) < 0.05)
        #expect(brightness(half) > brightness(gone) && brightness(shown) > brightness(half) - 0.01)
    }
}
