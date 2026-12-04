import Foundation

/// `HelpiiPaperStock` on the card side, with its palette. Case order and raw names match it.
public enum ArcPaperStock: String, CaseIterable, Sendable {
    case sky, butter, mint, periwinkle, peach, blush, kraft, cream

    public var fillHex: String {
        switch self {
        case .sky: "#D7E5FF"
        case .butter: "#FEEEC7"
        case .mint: "#D3F0DC"
        case .periwinkle: "#E3DEFF"
        case .peach: "#FFDDC9"
        case .blush: "#FFC7E1"
        case .kraft: "#EEE3CF"
        case .cream: "#F3E9CC"
        }
    }

    /// Pen ink.
    public var inkHex: String {
        switch self {
        case .sky: "#1B3A8C"
        case .butter: "#5A3A00"
        case .mint: "#1D5A33"
        case .periwinkle: "#2B3990"
        case .peach: "#8A3B0F"
        case .blush: "#7A1F35"
        case .kraft: "#5A3D16"
        case .cream: "#2D5BE3"
        }
    }

    public var softHex: String {
        switch self {
        case .sky: "#EBF1FD"
        case .butter: "#FCF5E3"
        case .mint: "#E9F6EC"
        case .periwinkle: "#F0EEFD"
        case .peach: "#FDEEE5"
        case .blush: "#FCE9F1"
        case .kraft: "#F4EEE2"
        case .cream: "#FBF7EC"
        }
    }

    public var textInkHex: String {
        switch self {
        case .sky: "#0E1A1F"
        case .butter: "#1C1606"
        case .mint: "#0F2417"
        case .periwinkle: "#141A38"
        case .peach: "#2D190B"
        case .blush: "#2C1418"
        case .kraft: "#2B2114"
        case .cream: "#2B2620"
        }
    }
}

public extension ArcCardPaper {
    /// `HelpiiHomeSpreadPaper.stock(s)`: the card sits on the stock's fill in its text ink.
    init(stock: ArcPaperStock) {
        self.init(fillHex: stock.fillHex, inkHex: stock.inkHex, softHex: stock.softHex, textInkHex: stock.textInkHex)
    }
}

/// One paper per conversation key, shared by the dock's cards and the Home sidebar's rows.
///
/// Keys are `job:<id>` and `helpii:<slug>`. Kept in `helpii.notePaperColors.v1` as `[key: stock name]`. A stored name
/// that is not a stock is replaced. A new key takes a random stock among the least used of `sky, blush, butter, mint,
/// periwinkle, peach, kraft`, and the whole dictionary is written back. This reads the store each time, which is the
/// same within one process when nothing else writes the key.
public final class HelpiiPaperStockAssignments {
    public static let defaultsKey = "helpii.notePaperColors.v1"
    public static let candidates: [ArcPaperStock] = [.sky, .blush, .butter, .mint, .periwinkle, .peach, .kraft]

    private let load: () -> [String: String]
    private let save: ([String: String]) -> Void
    private let pick: ([ArcPaperStock]) -> ArcPaperStock?

    public init(
        load: @escaping () -> [String: String],
        save: @escaping ([String: String]) -> Void,
        pick: @escaping ([ArcPaperStock]) -> ArcPaperStock? = { $0.randomElement() }
    ) {
        self.load = load
        self.save = save
        self.pick = pick
    }

    public convenience init(defaults: UserDefaults, pick: @escaping ([ArcPaperStock]) -> ArcPaperStock? = { $0.randomElement() }) {
        self.init(
            load: { defaults.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:] },
            save: { defaults.set($0, forKey: Self.defaultsKey) },
            pick: pick
        )
    }

    /// The stock already stored for the key, else a new one (stored).
    public func stock(forKey key: String) -> ArcPaperStock {
        var stored = load()
        if let name = stored[key], let stock = ArcPaperStock(rawValue: name) { return stock }
        let stock = Self.leastUsed(in: stored).flatMap(pick) ?? .sky
        stored[key] = stock.rawValue
        save(stored)
        return stock
    }

    /// Candidates whose count of stored uses is the smallest, in candidate order.
    public static func leastUsed(in stored: [String: String]) -> [ArcPaperStock]? {
        var counts = Dictionary(uniqueKeysWithValues: candidates.map { ($0, 0) })
        for name in stored.values {
            guard let stock = ArcPaperStock(rawValue: name), let count = counts[stock] else { continue }
            counts[stock] = count + 1
        }
        let least = counts.values.min() ?? 0
        return candidates.filter { counts[$0] == least }
    }
}
