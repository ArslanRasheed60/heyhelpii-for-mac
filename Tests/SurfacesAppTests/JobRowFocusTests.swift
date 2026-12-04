import Foundation
import NotchCore
import Testing

@testable import SurfacesApp

/// A card's "open in chat".
@MainActor @Suite struct JobRowFocusTests {
    @Test func theChatTabOpensOnTheJobsNewestRow() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.recordWork(jobID: "j1", helpiiSlug: nil, title: "Book flights", threadID: "t1", taskTitle: "Book flights", isRoutineRun: false, outcome: nil, reply: nil, fullReply: nil, artifacts: [], followUps: [])
        notch.recordWork(jobID: "j2", helpiiSlug: nil, title: "Other", threadID: "t2", taskTitle: "Other", isRoutineRun: false, outcome: nil, reply: nil, fullReply: nil, artifacts: [], followUps: [])
        let row = notch.handOffs.entries.last { $0.jobID == "j1" }
        #expect(notch.showJobInChat(jobID: "j1"))
        #expect(notch.shell.presenter.tabs.selected == .chat)
        #expect(notch.shell.presenter.tabs.chatFocusEntryID == row?.id)
        #expect(notch.shell.presenter.isNotchAgentPeekOpenRequested)
        #expect(notch.chatView.focusedEntryID == row?.id)
    }

    @Test func aJobWithNoRowIsNotShownHere() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        #expect(!h.surfaces.notch.showJobInChat(jobID: "missing"))
        #expect(!h.surfaces.showJobInNotchChat(jobID: "missing"))
    }

    @Test func aJobThatCameBackOpensOnItsReport() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.recordWork(jobID: "j1", helpiiSlug: nil, title: "Book flights", threadID: "t1", taskTitle: "Book flights", isRoutineRun: false,
                         outcome: nil, reply: nil, fullReply: nil, artifacts: [], followUps: [])
        #expect(!notch.showJobReport(jobID: "j1", source: .arcCard))
        notch.recordWork(jobID: "j1", helpiiSlug: nil, title: "Book flights", threadID: "t1", taskTitle: "Book flights", isRoutineRun: false,
                         outcome: "finished", reply: "Booked the 9:40 flight.", fullReply: "Booked the 9:40 flight.\n\nDetails…", artifacts: [], followUps: [])
        let back = notch.handOffs.entries.last { $0.jobID == "j1" && $0.kind == .cameBack }
        #expect(back != nil)
        #expect(notch.showJobReport(jobID: "j1", source: .notchCard))
        #expect(notch.shell.presenter.tabs.expandedReplyEntryID == back?.id)
        #expect(notch.shell.presenter.isNotchAgentPeekOpenRequested)
        #expect(h.surfaces.showJobReportInNotch(jobID: "j1"))
        #expect(!h.surfaces.showJobReportInNotch(jobID: "none"))
    }
}
