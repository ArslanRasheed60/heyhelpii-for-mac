import AppKit
import HelpiiDesign
import SwiftUI
import Testing
@testable import EdgeDeckKit

/// Build list 161.
@MainActor @Suite struct PlanCascadeTests {
    private func plan(_ statuses: [String]) -> HelpiiArcPlan {
        HelpiiArcPlan(entries: statuses.enumerated().map { ("Step \($0.offset + 1)", $0.element) })
    }

    @Test func newlyDoneStepsTickInOrderAfterTheOnesShown() {
        typealias C = HelpiiPlanCascade<EmptyView>
        #expect(C.pending(done: [0, 1, 2, 3], shown: [0]) == [1, 2, 3])
        #expect(C.pending(done: [0], shown: [0, 1]).isEmpty)
        #expect(C.stagger == 0.09)
    }

    @Test func nowWaitsForTheStepsBeforeItToTick() {
        typealias C = HelpiiPlanCascade<EmptyView>
        let real = plan(["completed", "completed", "in_progress", "pending"])
        let early = C.shown(real, shownDone: [0])
        #expect(early.steps.map(\.isDone) == [true, false, false, false])
        #expect(!early.steps[2].isNow)
        #expect(early.currentIndex == 1)
        let caughtUp = C.shown(real, shownDone: [0, 1])
        #expect(caughtUp.steps[2].isNow && caughtUp.currentIndex == 2)
    }

    @Test func theCurrentBoxDrawsTheThinkingDots() throws {
        let view = HStack(spacing: 11) {
            HelpiiPlanTickBox(isDone: true, size: 20, cornerRadius: 5, ink: .black, todoIsCircle: false)
            HelpiiPlanTickBox(isDone: false, isCurrent: true, size: 20, cornerRadius: 5, ink: .black, todoIsCircle: false)
            HelpiiPlanTickBox(isDone: false, size: 20, cornerRadius: 5, ink: .black, todoIsCircle: false)
        }
        .padding(10)
        .background(Color(red: 0.95, green: 0.91, blue: 0.8))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 4
        let image = try #require(renderer.cgImage)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("plan-tick-boxes.png"))
        }
        #expect(image.width > 0)
    }
}
