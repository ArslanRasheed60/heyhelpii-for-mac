import Foundation

/// `HelpiiAgentTurnUsageRecord`, same shape. `cacheWriteInputTokens` is added because Anthropic bills it.
public struct HelpiiAgentTurnUsageRecord: Codable, Equatable, Sendable {
    public var taskID: String
    public var threadID: String?
    public var codexTurnID: String?
    public var helpiiSlug: String?
    public var finishedAt: Date
    public var model: String
    public var reasoningEffort: String
    /// All prompt tokens of the turn: uncached, cache writes and cache reads.
    public var inputTokens: Int
    public var cachedInputTokens: Int
    public var outputTokens: Int
    public var leaseID: String?
    public var billedCostUsd: Double?
    public var cacheWriteInputTokens: Int?

    public init(taskID: String, threadID: String? = nil, codexTurnID: String? = nil, helpiiSlug: String? = nil, finishedAt: Date, model: String, reasoningEffort: String, inputTokens: Int, cachedInputTokens: Int, outputTokens: Int, leaseID: String? = nil, billedCostUsd: Double? = nil, cacheWriteInputTokens: Int? = nil) {
        self.taskID = taskID
        self.threadID = threadID
        self.codexTurnID = codexTurnID
        self.helpiiSlug = helpiiSlug
        self.finishedAt = finishedAt
        self.model = model
        self.reasoningEffort = reasoningEffort
        self.inputTokens = inputTokens
        self.cachedInputTokens = cachedInputTokens
        self.outputTokens = outputTokens
        self.leaseID = leaseID
        self.billedCostUsd = billedCostUsd
        self.cacheWriteInputTokens = cacheWriteInputTokens
    }
}

/// The Messages API `usage` block. `inputTokens` there is the uncached remainder only.
public struct AnthropicUsage: Equatable, Sendable {
    public var inputTokens: Int
    public var cacheCreationInputTokens: Int
    public var cacheReadInputTokens: Int
    public var outputTokens: Int

    public init(inputTokens: Int, cacheCreationInputTokens: Int = 0, cacheReadInputTokens: Int = 0, outputTokens: Int) {
        self.inputTokens = inputTokens
        self.cacheCreationInputTokens = cacheCreationInputTokens
        self.cacheReadInputTokens = cacheReadInputTokens
        self.outputTokens = outputTokens
    }

    public var totalInputTokens: Int { inputTokens + cacheCreationInputTokens + cacheReadInputTokens }
}

/// Dollars per million tokens.
public struct ModelPrice: Equatable, Sendable {
    public var input: Double
    public var cachedInput: Double
    public var cacheWrite: Double
    public var output: Double

    public init(input: Double, cachedInput: Double, cacheWrite: Double, output: Double) {
        self.input = input
        self.cachedInput = cachedInput
        self.cacheWrite = cacheWrite
        self.output = output
    }
}

/// Cache writes use the documented approximate 1.25x premium. Haiku 5.5's cache read is taken at the approximate 0.1x;
/// it was not listed per model. Inject a fresher table when one is available.
public enum AnthropicPriceTable {
    public static let defaultEntries: [(needle: String, price: ModelPrice)] = [
        ("claude-fable-5-1", ModelPrice(input: 10, cachedInput: 0.25, cacheWrite: 12.5, output: 50)),
        ("claude-opus-5-5", ModelPrice(input: 4, cachedInput: 0.20, cacheWrite: 5, output: 20)),
        ("claude-sonnet-5-5", ModelPrice(input: 2, cachedInput: 0.20, cacheWrite: 2.5, output: 10)),
        ("claude-haiku-5-5", ModelPrice(input: 0.10, cachedInput: 0.01, cacheWrite: 0.125, output: 0.50)),
    ]

    /// Names for the footer's comparison rows.
    public static var comparisonRows: [(name: String, price: ModelPrice)] {
        defaultEntries.map { entry in
            let words = entry.needle.replacingOccurrences(of: "claude-", with: "").split(separator: "-").map(String.init)
            let name = (words.first?.capitalized ?? entry.needle) + " " + words.dropFirst().joined(separator: ".")
            return (name, entry.price)
        }
    }

    public static func price(forModel model: String, entries: [(needle: String, price: ModelPrice)] = defaultEntries) -> ModelPrice? {
        entries.first { model.contains($0.needle) }?.price
    }
}

/// Input, cached and output per million tokens, first match on the lowercased model name.
/// They apply here when a person's OpenAI key runs a model of those names. No cache write premium: written input is
/// billed as input.
public enum FallbackPriceTable {
    public static let entries: [(needle: String, price: ModelPrice)] = [
        ("astra", .init(input: 10, cachedInput: 1, cacheWrite: 10, output: 50)),
        ("gpt-6-luna", .init(input: 0.1, cachedInput: 0.01, cacheWrite: 0.1, output: 0.5)),
        ("gpt-6.1-sol", .init(input: 2, cachedInput: 0.1, cacheWrite: 2, output: 10)),
        ("gpt-6-sol", .init(input: 2, cachedInput: 0.2, cacheWrite: 2, output: 10)),
        ("sol", .init(input: 4, cachedInput: 0.4, cacheWrite: 4, output: 20)),
        ("terra", .init(input: 2, cachedInput: 0.2, cacheWrite: 2, output: 12)),
        ("luna", .init(input: 0.2, cachedInput: 0.02, cacheWrite: 0.2, output: 1.2)),
    ]
}

/// HeyHelpii's own rows for Gemini. Flash-Lite lists no cached input rate, so its cached input is billed as input.
public enum GeminiPriceTable {
    static func day(_ text: String) -> Date { ISO8601DateFormatter().date(from: text + "T00:00:00Z") ?? .distantPast }

    public static let entries: [(needle: String, from: Date, price: ModelPrice)] = [
        ("3.5-flash-lite", .distantPast, .init(input: 0.15, cachedInput: 0.15, cacheWrite: 0.15, output: 1.25)),
        ("3.8-flash", .distantPast, .init(input: 0.75, cachedInput: 0.075, cacheWrite: 0.75, output: 3.75)),
        ("3.8-flash", day("2027-01-01"), .init(input: 1.5, cachedInput: 0.15, cacheWrite: 1.5, output: 7.5)),
        ("4-argon", .distantPast, .init(input: 2, cachedInput: 0.1, cacheWrite: 2, output: 10)),
        ("4-argon", day("2026-12-01"), .init(input: 4, cachedInput: 0.2, cacheWrite: 4, output: 20)),
    ]

    /// The first needle that matches, at the rate in effect on `date`.
    public static func price(forModel model: String, at date: Date) -> ModelPrice? {
        guard let needle = entries.first(where: { model.contains($0.needle) })?.needle else { return nil }
        return entries.filter { $0.needle == needle && $0.from <= date }.max { $0.from < $1.from }?.price
    }
}

/// The price of a turn's model.
public enum TurnPriceTable {
    public static func price(forModel model: String, at date: Date = Date()) -> ModelPrice? {
        let lowered = model.lowercased()
        return AnthropicPriceTable.price(forModel: lowered)
            ?? AnthropicPriceTable.price(forModel: lowered, entries: FallbackPriceTable.entries)
            ?? GeminiPriceTable.price(forModel: lowered, at: date)
    }
}

public enum TurnCostFormat {
    public static func money(_ value: Double) -> String {
        if value < 0.01 { return String(format: "$%.4f", value) }
        return value < 1 ? String(format: "$%.3f", value) : String(format: "$%.2f", value)
    }

    public static func tokens(_ value: Int) -> String {
        if value < 1000 { return String(value) }
        if value < 1_000_000 { return String(format: "%.1fk", Double(value) / 1000) }
        return String(format: "%.1fM", Double(value) / 1_000_000)
    }

    /// With cache writes billed at their own rate.
    public static func cost(_ record: HelpiiAgentTurnUsageRecord, price: ModelPrice) -> Double {
        let written = record.cacheWriteInputTokens ?? 0
        let uncached = max(0, record.inputTokens - record.cachedInputTokens - written)
        return (Double(uncached) * price.input + Double(record.cachedInputTokens) * price.cachedInput + Double(written) * price.cacheWrite + Double(record.outputTokens) * price.output) / 1_000_000
    }

    /// Parts joined with a newline. The billed line appears only if a record carries a billed cost, which the own-key
    /// backend never sets.
    public static func footer(
        _ record: HelpiiAgentTurnUsageRecord, history: [HelpiiAgentTurnUsageRecord], now: Date, price: (String) -> ModelPrice? = { TurnPriceTable.price(forModel: $0) },
        comparison: [(name: String, price: ModelPrice)] = AnthropicPriceTable.comparisonRows, helpiiName: (String) -> String? = { _ in nil }
    ) -> String {
        var parts: [String] = []
        if let billed = record.billedCostUsd {
            parts.append("billed \(money(billed)) by the Worker (covers the whole agent message, cache writes and web searches included)")
        }
        let tokenText = "\(tokens(record.inputTokens)) in (\(tokens(record.cachedInputTokens)) cached), \(tokens(record.outputTokens)) out"
        let rate = price(record.model)
        if let rate {
            parts.append("≈ \(money(cost(record, price: rate))) this turn on \(record.model)/\(record.reasoningEffort) · \(tokenText)")
        } else {
            parts.append("this turn on \(record.model)/\(record.reasoningEffort) (no price on file) · \(tokenText)")
        }
        let others = comparison.filter { $0.price != rate }
        if !others.isEmpty {
            parts.append(others.map { "\($0.name) ≈ \(money(cost(record, price: $0.price)))" }.joined(separator: " · "))
        }
        if let slug = record.helpiiSlug {
            let recent = history.filter { $0.helpiiSlug == slug && now.timeIntervalSince($0.finishedAt) <= 86_400 && $0.finishedAt < record.finishedAt }
            let total = recent.reduce(0.0) { sum, item in sum + (price(item.model).map { cost(item, price: $0) } ?? 0) }
            let line = "\(helpiiName(slug) ?? slug), last 24h (\(recent.count) turns): \(money(total))"
            let rows = others.map { row in "\(row.name) \(money(recent.reduce(0.0) { sum, item in sum + cost(item, price: row.price) }))" }
            parts.append(([line] + rows).joined(separator: " · "))
        }
        return parts.joined(separator: "\n")
    }
}

/// Debug-gated by the app. The oldest go past 500.
public struct TurnCostLedger: Sendable {
    public static let cap = 500
    public let documents: JobDocumentStore

    public init(documents: JobDocumentStore) {
        self.documents = documents
    }

    public func load() -> [HelpiiAgentTurnUsageRecord] {
        guard let data = documents.data(forKey: JobKeys.turnCosts) else { return [] }
        return (try? JobJSON.decoder().decode([HelpiiAgentTurnUsageRecord].self, from: data)) ?? []
    }

    /// Adds one turn and returns the trimmed list.
    @discardableResult
    public func record(_ record: HelpiiAgentTurnUsageRecord) throws -> [HelpiiAgentTurnUsageRecord] {
        var all = load()
        all.append(record)
        if all.count > Self.cap { all.removeFirst(all.count - Self.cap) }
        try documents.set(try JobJSON.encoder().encode(all), forKey: JobKeys.turnCosts)
        return all
    }

    public static func makeRecord(taskID: String, threadID: String?, turnID: String?, helpiiSlug: String?, finishedAt: Date, model: String, effort: String, usage: AnthropicUsage) -> HelpiiAgentTurnUsageRecord {
        HelpiiAgentTurnUsageRecord(taskID: taskID, threadID: threadID, codexTurnID: turnID, helpiiSlug: helpiiSlug, finishedAt: finishedAt, model: model, reasoningEffort: effort, inputTokens: usage.totalInputTokens, cachedInputTokens: usage.cacheReadInputTokens, outputTokens: usage.outputTokens, cacheWriteInputTokens: usage.cacheCreationInputTokens)
    }
}
