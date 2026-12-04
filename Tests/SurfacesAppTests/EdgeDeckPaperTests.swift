import EdgeDeckKit
import Foundation
import AppCore
import Testing
@testable import SurfacesApp

/// The deck's side of the Home sidebar's `xmark` and of the per-key paper.
@MainActor
@Suite(.serialized)
struct EdgeDeckPaperTests {
    private func item(job id: String) -> DeckItem {
        DeckItem(subject: .job(id: id, isOffered: false), title: "Job", state: .ready, isPinned: false)
    }

    @Test func cardsWearTheirKeysPaper() {
        let h = Harness()
        defer { h.cleanUp() }
        let content = h.surfaces.edge.cardContent(for: item(job: "a"))
        #expect(content.title == "from work: Job")
        let stored = h.defaults.dictionary(forKey: HelpiiPaperStockAssignments.defaultsKey) as? [String: String]
        let stock = try? #require(stored?["job:a"].flatMap(ArcPaperStock.init(rawValue:)))
        #expect(stock.map { content.paper == ArcCardPaper(stock: $0) } == true)
        #expect(stock != .cream)
        // The same key keeps its paper; the sidebar reads this store under the same key.
        #expect(h.surfaces.edge.cardContent(for: item(job: "a")).paper == content.paper)
    }

    @Test func theDeckTakesTheSidebarsMoveToEarlier() {
        let h = Harness()
        defer { h.cleanUp() }
        h.work.shelf.items = [item(job: "a"), item(job: "b")]
        h.surfaces.edge.engine.setItems(h.work.shelf.items)
        h.surfaces.edge.engine.model.hoveredSlug = "job:a"
        h.work.shelf.items = [item(job: "b")]
        let receipt = EdgeShelfRequest.Receipt()
        NotificationCenter.default.post(name: EdgeShelfRequest.moveToEarlier, object: h.environment.features, userInfo: [EdgeShelfRequest.keyInfo: "job:a", EdgeShelfRequest.receiptInfo: receipt])
        #expect(receipt.handled)
        #expect(h.surfaces.edge.engine.model.hoveredSlug == nil)
        #expect(h.surfaces.edge.engine.model.items.map(\.key) == ["job:b"])
        // Another environment's request is not this deck's.
        let other = EdgeShelfRequest.Receipt()
        NotificationCenter.default.post(name: EdgeShelfRequest.moveToEarlier, object: FeatureRegistry(), userInfo: [EdgeShelfRequest.keyInfo: "job:b", EdgeShelfRequest.receiptInfo: other])
        #expect(!other.handled)
    }
}
