import HelpiiDesign
import EdgeDeckKit
import Foundation
import HomeWindowKit
import JobsKit
import NotchChatUI
import AppCore
import Testing
@testable import WorkApp

/// `NotchHeyHelpiiChatTapedChip` on the notch chat's result rows.
@MainActor @Suite(.serialized) struct TapedChipTests {
    @Test func aResultRowCarriesItsWorksChipInItsPaper() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let id = h.work.jobs.startJob(JobStartRequest(title: "Book flights", prompt: "ask")).id
        let back = HeyHelpiiChatHandOff(kind: .cameBack, jobID: id, helpiiSlug: nil, title: "Book flights", createdAt: Date(), outcome: .finished)
        let chips = h.work.notch.chips(for: back)
        let stock = h.work.home.paperStocks.stock(forKey: "job:\(id)")
        #expect(chips.count == 1)
        #expect(chips.first?.symbolName == "checklist")
        #expect(chips.first?.fill == HelpiiColorValue(hex: stock.fillHex))
        #expect(chips.first?.seed == HeyHelpiiWindowRowMath.seed(forKey: "job:\(id)"))
        let started = HeyHelpiiChatHandOff(kind: .started, jobID: id, helpiiSlug: nil, title: "Book flights", createdAt: Date())
        #expect(h.work.notch.chips(for: started).isEmpty)
        let helpii = HeyHelpiiChatHandOff(kind: .cameBack, jobID: nil, helpiiSlug: "pat", title: "Pat", createdAt: Date(), outcome: .finished)
        #expect(h.work.notch.chips(for: helpii).first?.symbolName == "sparkles")
    }
}

@MainActor @Suite(.serialized) struct DeckOpenOrderTests {
    @Test func theReportComesFirstThenTheRowThenTheWindow() {
        let h = WorkHarness(); defer { h.cleanUp() }
        var asked: [String] = []
        var opened: [String?] = []
        h.work.shelf.openHomeAction = { opened.append($0) }
        h.work.shelf.showJobReportInNotch = { asked.append("report \($0)"); return $0 == "r" }
        h.work.shelf.showJobInNotchChat = { asked.append("row \($0)"); return $0 == "c" }
        h.work.shelf.openJobInChat(id: "r")
        h.work.shelf.openJobInChat(id: "c")
        h.work.shelf.openJobInChat(id: "w")
        #expect(asked == ["report r", "report c", "row c", "report w", "row w"])
        #expect(opened == ["job:w"])
    }
}
