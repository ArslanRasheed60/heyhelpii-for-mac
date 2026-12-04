import Foundation
import Testing
@testable import JobsKit

@Suite("Standing context ledger")
struct StandingContextLedgerTests {
    @Test func emptyTextNeverSendsAndNilThreadAlwaysSends() {
        let ledger = StandingContextLedger()
        #expect(!ledger.shouldSend(.userMemory, text: nil, thread: "t"))
        #expect(!ledger.shouldSend(.userMemory, text: "", thread: "t"))
        #expect(ledger.shouldSend(.userMemory, text: "x", thread: nil))
        #expect(ledger.shouldSend(.userMemory, text: "x", thread: "t"))
    }

    @Test func sameTextIsNotResentChangedTextIs() {
        var ledger = StandingContextLedger()
        ledger.record([.activeSkills: "x"], thread: "t")
        #expect(!ledger.shouldSend(.activeSkills, text: "x", thread: "t"))
        #expect(ledger.shouldSend(.activeSkills, text: "y", thread: "t"))
        #expect(ledger.shouldSend(.userMemory, text: "x", thread: "t"))
        #expect(ledger.shouldSend(.activeSkills, text: "x", thread: "other"))
    }

    @Test func fingerprintIsSHA256Hex() {
        #expect(StandingContextLedger.fingerprint("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func forgetMeansSendAgain() {
        var ledger = StandingContextLedger()
        ledger.record([.userMemory: "x"], thread: "t")
        ledger.forget(thread: "t")
        #expect(ledger.shouldSend(.userMemory, text: "x", thread: "t"))
        #expect(ledger.threadOrder.isEmpty)
    }

    @Test func threadCapRemovesOldestAndRecordingMovesToEnd() {
        var ledger = StandingContextLedger()
        for index in 0..<2000 { ledger.record([.userMemory: "x"], thread: "t\(index)") }
        ledger.record([.userMemory: "x"], thread: "t0")
        ledger.record([.userMemory: "x"], thread: "new")
        #expect(ledger.threadOrder.count == 2000)
        #expect(!ledger.threadOrder.contains("t1"))
        #expect(ledger.threadOrder.contains("t0"))
        #expect(ledger.threadOrder.last == "new")
        #expect(ledger.fingerprintsByThreadID["t1"] == nil)
    }

    @Test func jsonShapeMatchesContract() throws {
        var ledger = StandingContextLedger()
        ledger.record([.userMemory: "x"], thread: "t")
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ledger)) as! [String: Any]
        #expect(object["threadOrder"] as? [String] == ["t"])
        let map = object["fingerprintsByThreadID"] as! [String: [String: String]]
        #expect(map["t"]?["userMemory"] == StandingContextLedger.fingerprint("x"))
    }

    @Test func storeRoundTrip() throws {
        let store = StandingContextStore(documents: JobDocumentStore(directory: "/d", files: InMemoryJobFileAccess()))
        var ledger = store.loadLedger()
        ledger.record([.learnedHowTos: "x"], thread: "t")
        try store.save(ledger)
        #expect(store.loadLedger() == ledger)
        var marker = store.loadMarker()
        marker.mark(thread: "t", instructions: "I")
        try store.save(marker)
        #expect(store.loadMarker().isCovered(thread: "t", instructions: "I"))
        #expect(!store.loadMarker().isCovered(thread: "t", instructions: "J"))
    }

    @Test func markerCapAndForget() {
        var marker = ThreadInstructionsMarker()
        for index in 0...2000 { marker.mark(thread: "t\(index)", instructions: "I") }
        #expect(marker.threadOrder.count == 2000)
        #expect(!marker.isCovered(thread: "t0", instructions: "I"))
        marker.forget(thread: "t5")
        #expect(!marker.isCovered(thread: "t5", instructions: "I"))
    }
}

@Suite("Learned how-tos step 7")
struct LearnedHowToTests {
    @Test func keepsNewest60AndPersists() {
        let documents = JobDocumentStore(directory: "/d", files: InMemoryJobFileAccess())
        let store = LearnedHowToStore(documents: documents)
        store.add((0..<65).map { "line \($0)" }, jobID: "j", now: referenceDate)
        #expect(store.all.count == 60)
        #expect(store.all.first?.text == "line 5")
        #expect(store.all.last?.jobID == "j")
        #expect(LearnedHowToStore(documents: documents).all.count == 60)
    }

    @Test func knownLinesAreDroppedAndLongOnesCut() {
        let documents = JobDocumentStore(directory: "/d", files: InMemoryJobFileAccess())
        let store = LearnedHowToStore(documents: documents)
        store.add(["Invoices live in Finance/2026."], jobID: "a", now: referenceDate)
        store.add(["invoices live in finance 2026", "The VPN must be on for Jira.", String(repeating: "x", count: 300)], jobID: "b", now: referenceDate)
        #expect(store.all.map(\.text.count) == [30, 28, 240])
        #expect(store.all.map(\.jobID) == ["a", "b", "b"])
        #expect(documents.data(forKey: JobKeys.learnedHowTos) != nil)
        store.add(["THE VPN must be on for jira!"], jobID: "c", now: referenceDate)
        #expect(store.all.count == 3)
    }

    @Test func emptyLinesSkippedAndPromptSection() {
        let store = LearnedHowToStore(documents: JobDocumentStore(directory: "/d", files: InMemoryJobFileAccess()))
        #expect(store.promptSection() == nil)
        store.add(["  ", "Topic: worked"], jobID: nil, now: referenceDate)
        #expect(store.all.count == 1)
        #expect(store.promptSection()?.contains("- Topic: worked") == true)
        #expect(store.promptSection()?.contains("out of date") == true)
    }
}

@Suite("Turn costs")
struct TurnCostTests {
    @Test func moneyFormatThresholds() {
        #expect(TurnCostFormat.money(0.00999) == "$0.0100")
        #expect(TurnCostFormat.money(0.001) == "$0.0010")
        #expect(TurnCostFormat.money(0.01) == "$0.010")
        #expect(TurnCostFormat.money(0.999) == "$0.999")
        #expect(TurnCostFormat.money(1) == "$1.00")
    }

    @Test func tokenFormatThresholds() {
        #expect(TurnCostFormat.tokens(999) == "999")
        #expect(TurnCostFormat.tokens(1000) == "1.0k")
        #expect(TurnCostFormat.tokens(999_999) == "1000.0k")
        #expect(TurnCostFormat.tokens(1_000_000) == "1.0M")
    }

    func record(model: String = "claude-opus-5-5", input: Int = 1_000_000, cached: Int = 0, output: Int = 0, write: Int? = nil, at: Date = referenceDate, billed: Double? = nil) -> HelpiiAgentTurnUsageRecord {
        HelpiiAgentTurnUsageRecord(taskID: "t", finishedAt: at, model: model, reasoningEffort: "high", inputTokens: input, cachedInputTokens: cached, outputTokens: output, billedCostUsd: billed, cacheWriteInputTokens: write)
    }

    @Test func usageMapsUncachedInputToTotal() {
        let usage = AnthropicUsage(inputTokens: 10, cacheCreationInputTokens: 20, cacheReadInputTokens: 30, outputTokens: 40)
        let made = TurnCostLedger.makeRecord(taskID: "t", threadID: nil, turnID: nil, helpiiSlug: nil, finishedAt: referenceDate, model: "m", effort: "e", usage: usage)
        #expect(made.inputTokens == 60 && made.cachedInputTokens == 30 && made.cacheWriteInputTokens == 20 && made.outputTokens == 40)
    }

    @Test func costFormula() {
        let price = ModelPrice(input: 4, cachedInput: 0.2, cacheWrite: 5, output: 20)
        let value = TurnCostFormat.cost(record(input: 3_000_000, cached: 1_000_000, output: 1_000_000, write: 1_000_000), price: price)
        #expect(abs(value - (4 + 0.2 + 5 + 20)) < 0.0001)
    }

    @Test func priceLookupIsSubstringFirstMatch() {
        #expect(AnthropicPriceTable.price(forModel: "claude-sonnet-5-5")?.output == 10)
        #expect(AnthropicPriceTable.price(forModel: "unknown") == nil)
    }

    @Test func everyProvidersModelsArePriced() throws {
        #expect(TurnPriceTable.price(forModel: "GPT-6.1-Sol-2026") == ModelPrice(input: 2, cachedInput: 0.1, cacheWrite: 2, output: 10))
        #expect(TurnPriceTable.price(forModel: "gpt-6-sol")?.cachedInput == 0.2)
        #expect(TurnPriceTable.price(forModel: "gpt-6-luna-mini")?.output == 0.5)
        #expect(TurnPriceTable.price(forModel: "gpt-5.6-sol")?.output == 20)
        #expect(TurnPriceTable.price(forModel: "gpt-6-astra")?.input == 10)
        #expect(TurnPriceTable.price(forModel: "gpt-6.1-terra")?.output == 12)
        #expect(TurnPriceTable.price(forModel: "gpt-5.6-luna")?.output == 1.2)
        #expect(TurnPriceTable.price(forModel: "claude-opus-5-5")?.output == 20)
        let november = GeminiPriceTable.day("2026-11-22"), december = GeminiPriceTable.day("2026-12-01")
        #expect(TurnPriceTable.price(forModel: "gemini-4-argon", at: november)?.input == 2)
        #expect(TurnPriceTable.price(forModel: "gemini-4-argon", at: december)?.output == 20)
        #expect(TurnPriceTable.price(forModel: "gemini-3.8-flash", at: november)?.cachedInput == 0.075)
        #expect(TurnPriceTable.price(forModel: "gemini-3.8-flash", at: GeminiPriceTable.day("2027-01-02"))?.input == 1.5)
        #expect(TurnPriceTable.price(forModel: "gemini-3.5-flash-lite", at: november)?.output == 1.25)
        #expect(TurnPriceTable.price(forModel: "mystery-model") == nil)
    }

    @Test func footerForms() {
        let now = referenceDate
        let priced = TurnCostFormat.footer(record(input: 1000, output: 500), history: [], now: now, price: { _ in ModelPrice(input: 1, cachedInput: 1, cacheWrite: 1, output: 1) }, comparison: [])
        #expect(priced == "≈ $0.0015 this turn on claude-opus-5-5/high · 1.0k in (0 cached), 500 out")
        let unpriced = TurnCostFormat.footer(record(model: "x"), history: [], now: now, price: { _ in nil }, comparison: [])
        #expect(unpriced == "this turn on x/high (no price on file) · 1.0M in (0 cached), 0 out")
        let billed = TurnCostFormat.footer(record(billed: 0.5), history: [], now: now)
        #expect(billed.hasPrefix("billed $0.500 by the Worker"))
    }

    @Test func footerCountsLast24Hours() {
        let price: (String) -> ModelPrice? = { _ in ModelPrice(input: 1, cachedInput: 1, cacheWrite: 1, output: 1) }
        func mine(_ at: Date, slug: String? = "scout") -> HelpiiAgentTurnUsageRecord {
            var item = record(at: at)
            item.helpiiSlug = slug
            return item
        }
        // The same slug, within 24h, earlier than this turn.
        let history = [
            mine(referenceDate), mine(referenceDate.addingTimeInterval(-60)), mine(referenceDate.addingTimeInterval(-86_400)), mine(referenceDate.addingTimeInterval(-86_401)),
            mine(referenceDate.addingTimeInterval(-60), slug: "other"), mine(referenceDate.addingTimeInterval(-60), slug: nil),
        ]
        let text = TurnCostFormat.footer(mine(referenceDate), history: history, now: referenceDate, price: price, comparison: [], helpiiName: { $0 == "scout" ? "Scout" : nil })
        #expect(text.split(separator: "\n").last == "Scout, last 24h (2 turns): $2.00")
        let noHelpii = TurnCostFormat.footer(record(), history: history, now: referenceDate, price: price, comparison: [])
        #expect(!noHelpii.contains("last 24h"))
    }

    @Test func footerComparesOtherModelsOnItsOwnLines() {
        let same = ModelPrice(input: 1, cachedInput: 1, cacheWrite: 1, output: 1)
        let double = ModelPrice(input: 2, cachedInput: 2, cacheWrite: 2, output: 2)
        var item = record()
        item.helpiiSlug = "scout"
        let past = { () -> HelpiiAgentTurnUsageRecord in var old = record(at: referenceDate.addingTimeInterval(-60)); old.helpiiSlug = "scout"; return old }()
        let text = TurnCostFormat.footer(item, history: [past], now: referenceDate, price: { _ in same }, comparison: [("Same", same), ("Double", double)])
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.count == 3)
        #expect(lines[0].hasPrefix("≈ $1.00 this turn on"))
        // Leaves out the row at this turn's price.
        #expect(lines[1] == "Double ≈ $2.00")
        // The 24h line first, then the rows.
        #expect(lines[2] == "scout, last 24h (1 turns): $1.00 · Double $2.00")
        // No price for the turn: every row stays.
        #expect(TurnCostFormat.footer(item, history: [], now: referenceDate, price: { _ in nil }, comparison: [("Same", same)]).contains("Same ≈ $1.00"))
    }

    @Test func ledgerKeepsNewest500() throws {
        let ledger = TurnCostLedger(documents: JobDocumentStore(directory: "/d", files: InMemoryJobFileAccess()))
        for index in 0..<503 {
            try ledger.record(HelpiiAgentTurnUsageRecord(taskID: "\(index)", finishedAt: referenceDate, model: "m", reasoningEffort: "e", inputTokens: 0, cachedInputTokens: 0, outputTokens: 0))
        }
        let all = ledger.load()
        #expect(all.count == 500 && all.first?.taskID == "3" && all.last?.taskID == "502")
    }
}
