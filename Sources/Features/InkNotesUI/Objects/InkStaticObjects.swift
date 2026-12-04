import AppKit
import InkNotesKit
import SwiftUI


struct InkTableView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    @Environment(\.inkContentWidth) private var contentWidth
    let block: InkLiveNote.Block

    var body: some View {
        let value = block.stamp(at: clock).value
        let metrics = InkTableMetrics(columns: value.columns.map(inkPlain), rows: value.items.map { $0.cells.map(inkPlain) }, available: contentWidth)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(value.columns.enumerated()), id: \.offset) { index, column in
                    Text(inkPlain(column).uppercased())
                        .font(.system(size: metrics.headerSize, weight: .semibold))
                        .tracking(0.4)
                        .foregroundColor(style.quiet)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.trailing, 8)
                        .frame(width: metrics.widths[safe: index] ?? InkTableMetrics.minColumn, alignment: .leading)
                }
            }
            .padding(.bottom, 6)
            // Which colour takes the 0.3 and 0.09 is not resolved; the note's ink.
            Rectangle().fill(style.ink.opacity(0.3)).frame(height: 1.2)
            ForEach(block.items.filter { $0.vanishesAt.map { clock < $0 } ?? true }) { item in
                let itemValue = item.stamp(at: clock).value
                let isGone = itemValue.mark == .gone || item.goneAt.map { clock >= $0 } == true
                let isPick = itemValue.mark == .pick
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    ForEach(Array(item.cells.enumerated()), id: \.offset) { index, cell in
                        InkLine(words: cell, font: metrics.cellFont(column: index, isPick: isPick), color: isGone ? style.quiet : nil)
                            .strikethrough(isGone)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.trailing, 8)
                            .frame(width: metrics.widths[safe: index] ?? InkTableMetrics.minColumn, alignment: .leading)
                    }
                }
                .padding(.vertical, 7)
                .background(alignment: .leading) { if isPick { InkTablePick(landsAt: item.landsAt) } }
                .opacity(InkEase.progress(clock, from: item.landsAt, to: item.landsAt + 0.4))
                Rectangle().fill(style.ink.opacity(0.09)).frame(height: 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The marker on a picked row. `#FFE27A` 0.55, corner 3, height 20, rotation -0.6, drawn across from `landsAt + 0.3` to
/// `+ 0.8`.
private struct InkTablePick: View {
    @Environment(\.inkClock) private var clock
    let landsAt: Double

    var body: some View {
        GeometryReader { proxy in
            RoundedRectangle(cornerRadius: 3)
                .fill(Color(inkHex: 0xFFE27A, opacity: 0.55))
                .frame(width: proxy.size.width * InkEase.progress(clock, from: landsAt + 0.3, to: landsAt + 0.8), height: 20)
                .rotationEffect(.degrees(-0.6))
                .frame(maxHeight: .infinity, alignment: .center)
        }
    }
}

/// Widths already include the 10 gap, so rows lay out with spacing 0.
struct InkTableMetrics {
    static let steps: [CGFloat] = [1.0, 0.94, 0.88, 0.82, 0.76, 0.7]
    static let minColumn: CGFloat = 40

    var scale: CGFloat
    var widths: [CGFloat]
    var headerSize: CGFloat { Self.headerSize(scale: scale) }

    static func headerSize(scale: CGFloat) -> CGFloat { max(8, 9.5 * scale) }

    /// Hand 17.5 in the first column, system 13 elsewhere.
    func cellFont(column: Int, isPick: Bool) -> Font {
        column == 0 ? InkFont.hand(17.5 * scale) : .system(size: 13 * scale, weight: isPick ? .semibold : .regular)
    }

    /// A cell that does not need to wrap: at most 10 characters, or under 17 and a number.
    static func isCompact(_ cell: String) -> Bool {
        let trimmed = cell.trimmingCharacters(in: .whitespaces)
        if trimmed.count <= 10 { return true }
        return trimmed.count < 17 && InkNumber(trimmed) != nil
    }

    /// Never the first column; otherwise a non-empty column of compact cells.
    static func isRigid(column: Int, rows: [[String]]) -> Bool {
        guard column >= 1 else { return false }
        let cells = rows.map { column < $0.count ? $0[column] : "" }
        return !cells.isEmpty && cells.allSatisfy(isCompact)
    }

    init(columns: [String], rows: [[String]], available: CGFloat) {
        let count = max(columns.count, rows.map(\.count).max() ?? 0)
        guard count > 0 else {
            scale = 1
            widths = []
            return
        }
        func measure(_ text: String, _ font: NSFont) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }
        let rigid = (0..<count).map { Self.isRigid(column: $0, rows: rows) }
        var fallback: (widths: [CGFloat], scale: CGFloat)?
        for step in Self.steps {
            let cellFont = NSFont.systemFont(ofSize: 13 * step, weight: .semibold)
            let firstFont = InkFont.handNSFont(17.5 * step)
            let headerFont = NSFont.systemFont(ofSize: Self.headerSize(scale: step), weight: .semibold)
            var ideal: [CGFloat] = []
            var least: [CGFloat] = []
            for column in 0..<count {
                let font = column == 0 ? firstFont : cellFont
                let maxCell = rows.map { column < $0.count ? measure($0[column], font) : 0 }.max() ?? 0
                let header = column < columns.count ? columns[column].uppercased() : ""
                let headerWidth = measure(header, headerFont)
                let wordWidth = header.split(separator: " ").map { measure(String($0), headerFont) }.max() ?? 0
                let full = max(maxCell, headerWidth) + 10
                ideal.append(full)
                least.append(rigid[column] ? full : max(min(maxCell, 200 * step), wordWidth, Self.minColumn) + 10)
            }
            let fixed = zip(ideal, rigid).filter(\.1).map(\.0).reduce(0, +)
            let flexibleLeast = zip(least, rigid).filter { !$0.1 }.map(\.0).reduce(0, +)
            if fixed + flexibleLeast <= available {
                scale = step
                widths = Self.share(ideal: ideal, least: least, rigid: rigid, fixed: fixed, available: available)
                return
            }
            let total = least.reduce(0, +)
            fallback = (least.map { $0 / total * available }, step)
        }
        // The last step's minimums, scaled to fit.
        scale = fallback?.scale ?? 0.7
        widths = fallback?.widths ?? Array(repeating: available / CGFloat(count), count: count)
    }

    private static func share(ideal: [CGFloat], least: [CGFloat], rigid: [Bool], fixed: CGFloat, available: CGFloat) -> [CGFloat] {
        let flexibleIdeal = zip(ideal, rigid).filter { !$0.1 }.map(\.0).reduce(0, +)
        if flexibleIdeal <= 0 { return ideal.map { $0 / fixed * available } }
        if fixed + flexibleIdeal <= available { return ideal.map { $0 / (fixed + flexibleIdeal) * available } }
        let free = available - fixed
        var result = ideal.indices.map { rigid[$0] ? ideal[$0] : ideal[$0] / flexibleIdeal * free }
        for _ in 0..<4 {
            let pinned = result.indices.filter { !rigid[$0] && result[$0] < least[$0] }
            if pinned.isEmpty { break }
            let deficit = pinned.map { least[$0] - result[$0] }.reduce(0, +)
            for index in pinned { result[index] = least[index] }
            let loose = result.indices.filter { !rigid[$0] && result[$0] > least[$0] }
            let excess = loose.map { result[$0] - least[$0] }.reduce(0, +)
            if excess <= 0 { break }
            for index in loose { result[index] -= deficit * (result[index] - least[index]) / excess }
        }
        return result
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// `HelpiiInkFigures`: max 210 wide each, gap 12; value rounded 30, min scale; old value 15, struck; delta semibold
/// 15.
struct InkFiguresView: View {
    let group: InkGroup

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(group.blocks) { block in
                InkFigureView(block: block).frame(maxWidth: 210, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
    }
}

struct InkFigureView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    let block: InkLiveNote.Block

    var body: some View {
        let value = block.document(at: clock)
        VStack(alignment: .leading, spacing: 1) {
            if let number = value.attribute("value", "number", "big") {
                if let was = value.attribute("was", "_was") {
                    Text(was).font(InkFont.number(15, weight: .regular)).foregroundColor(style.quiet).strikethrough(true, color: style.quiet)
                }
                InkTickingNumber(block: block, value: number)
                    .font(InkFont.number(30))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .foregroundColor(style.ink)
            }
            InkLine(words: block.words, font: InkFont.hand(16), color: style.quiet)
            if let delta = value.attributes["delta"] {
                InkDeltaTag(delta: delta, good: value.attributes["good"])
            }
        }
        .inkLanding(block.landsAt)
    }
}

struct InkStickiesView: View {
    let group: InkGroup

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(Array(group.blocks.enumerated()), id: \.element.id) { index, block in
                InkStickyView(block: block, index: index)
            }
            Spacer(minLength: 0)
        }
    }

    static func color(named name: String?) -> Color {
        switch name?.lowercased() {
        case "pink": Color(inkHex: 0xFFD3DE)
        case "blue": Color(inkHex: 0xCFE6FF)
        case "green": Color(inkHex: 0xCDEFD6)
        case "orange", "peach": Color(inkHex: 0xFFD9BF)
        case "purple", "lilac": Color(inkHex: 0xE2DAFC)
        default: Color(inkHex: 0xFFE98A)
        }
    }

    static let rotations: [Double] = [-2.2, 1.6, -1.1]
}

struct InkStickyView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkContentWidth) private var width
    let block: InkLiveNote.Block
    let index: Int

    var body: some View {
        let value = block.stamp(at: clock).value
        InkLine(words: block.words, font: InkFont.hand(width < 360 ? 16.5 : 19), color: Color(inkHex: 0x3A3226))
            .fixedSize(horizontal: false, vertical: true)
            .padding(14)
            .background(
                InkStickiesView.color(named: value.attributes["color"])
                    .shadow(color: .black.opacity(0.14), radius: 3, x: 0, y: 1.5))
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(.white.opacity(0.55))
                    .frame(width: 44, height: 14)
                    .rotationEffect(.degrees(4))
                    .offset(y: -3)
            }
            .rotationEffect(.degrees(InkStickiesView.rotations[index % InkStickiesView.rotations.count]))
            .inkLanding(block.landsAt, duration: 0.55, scaleFrom: 0.12)
    }
}

struct InkTicketView: View {
    @Environment(\.inkClock) private var clock
    let block: InkLiveNote.Block

    private static let ink = Color(inkHex: 0x16213A)
    private static let accent = Color(inkHex: 0x1F4FA8)
    private static let paper = LinearGradient(colors: [Color(inkHex: 0xEAF2FF), Color(inkHex: 0xDCE8FB)], startPoint: .top, endPoint: .bottom)

    /// No `from` means it is not a trip, so a ticket rather than a plane.
    static func symbol(kind: String?, from: String?) -> String {
        switch kind?.lowercased() {
        case "train": "tram.fill"
        case "event", "show", "concert", "game": "ticket.fill"
        case "bus": "bus.fill"
        default: from == nil ? "ticket.fill" : "airplane"
        }
    }

    /// The code in parentheses, or the first three letters.
    static func code(_ place: String) -> String {
        if let open = place.lastIndex(of: "("), let close = place.lastIndex(of: ")"), open < close {
            return String(place[place.index(after: open)..<close]).uppercased()
        }
        return String(place.prefix(3)).uppercased()
    }

    var body: some View {
        let value = block.stamp(at: clock).value
        let kind = value.attributes["kind"]
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: Self.symbol(kind: kind, from: value.attribute("from"))).foregroundColor(Self.accent)
                    InkLine(words: block.words, font: InkFont.hand(16), color: Self.ink)
                }
                if let from = value.attributes["from"], let to = value.attributes["to"] {
                    HStack {
                        Text(Self.code(from)).font(.system(size: 28, weight: .heavy, design: .rounded)).frame(width: 70, alignment: .leading)
                        Image(systemName: "arrow.right").foregroundColor(Self.accent)
                        Text(Self.code(to)).font(.system(size: 28, weight: .heavy, design: .rounded)).frame(width: 70, alignment: .leading)
                    }
                    .foregroundColor(Self.ink)
                } else if let what = value.attributes["what"] {
                    Text(what).font(InkFont.hand(20)).foregroundColor(Self.ink)
                }
                HStack(spacing: 12) {
                    field("WHEN", value.attributes["when"])
                    field("GATE", value.attributes["gate"])
                    field("SEAT", value.attributes["seat"])
                    field("PRICE", value.attributes["price"])
                }
                if let carrier = value.attributes["carrier"] {
                    Text(carrier).font(InkFont.hand(12)).foregroundColor(Self.ink.opacity(0.7))
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 6) {
                Text("ADMIT").font(.system(size: 9, weight: .bold)).tracking(1)
                Text("1").font(.system(size: 22, weight: .heavy, design: .rounded))
                InkBarcode(seed: inkPlain(value.text) + (value.attributes["from"] ?? "")).frame(height: 44)
            }
            .foregroundColor(Self.ink)
            .padding(10)
            .frame(width: 126 - 22)
            .overlay(alignment: .leading) {
                Rectangle().stroke(style: StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundColor(Self.ink.opacity(0.3)).frame(width: 1)
            }
        }
        .frame(width: 370)
        .background(Self.paper.mask(InkTicketShape()))
        .overlay(InkTicketShape().stroke(Self.ink.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.13), radius: 4, x: 0, y: 2)
        .rotationEffect(.degrees(-0.8))
        .inkLanding(block.landsAt)
    }

    @ViewBuilder
    private func field(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(label).font(.system(size: 8, weight: .bold)).tracking(0.8).foregroundColor(Self.ink.opacity(0.55))
                Text(value).font(.system(size: 12, weight: .semibold)).foregroundColor(Self.ink).lineLimit(1)
            }
        }
    }
}

/// Stub with notches 8 x 7, 126 from the right.
struct InkTicketShape: Shape {
    func path(in rect: CGRect) -> Path {
        let notchX = rect.maxX - 126
        var path = Path(roundedRect: rect, cornerRadius: 10)
        path.addEllipse(in: CGRect(x: notchX - 4, y: rect.minY - 3.5, width: 8, height: 7))
        path.addEllipse(in: CGRect(x: notchX - 4, y: rect.maxY - 3.5, width: 8, height: 7))
        return path.normalized(eoFill: true)
    }
}

/// `HelpiiInkBarcode`: bars from the text.
struct InkBarcode: View {
    let seed: String

    var body: some View {
        Canvas { context, size in
            var random = InkSketchRandom(seed: InkSketchRandom.seed(for: seed))
            var x: CGFloat = 0
            while x < size.width {
                let width = 1 + CGFloat(random.next()) * 2.5
                context.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)), with: .color(.primary))
                x += width + 1 + CGFloat(random.next()) * 2
            }
        }
    }
}

struct InkReceiptView: View {
    @Environment(\.inkClock) private var clock
    let block: InkLiveNote.Block

    private static let ink = Color(inkHex: 0x2A2A2A)

    /// An item named `total` or `grand total` is the total.
    static func isTotal(_ text: String) -> Bool {
        let lowered = inkPlain(text).inkTrimmedLowercased
        return lowered == "total" || lowered == "grand total"
    }

    /// Sums the amounts when the note gave no total.
    static func total(of items: [InkDocument.Item], attribute: String?) -> String? {
        if let attribute { return attribute }
        if let named = items.first(where: { isTotal($0.text) })?.detail { return named }
        let numbers = items.compactMap { $0.detail.flatMap(InkNumber.init) }
        guard let first = numbers.first else { return nil }
        let sum = numbers.reduce(0) { $0 + $1.value }
        return first.formatted(sum)
    }

    var body: some View {
        let value = block.stamp(at: clock).value
        let items = block.items.filter { $0.vanishesAt.map { clock < $0 } ?? true }
        VStack(alignment: .leading, spacing: 4) {
            Text(value.text.isEmpty ? "Receipt" : inkPlain(value.text))
                .font(InkFont.hand(16))
            ForEach(items.filter { !Self.isTotal($0.current.text) }) { item in
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    InkLine(words: item.cells.first ?? item.words, font: .system(size: 12.5, design: .monospaced), color: Self.ink)
                    InkLeader()
                    if item.cells.count > 1 {
                        InkLine(words: item.cells[1], font: .system(size: 12.5, design: .monospaced), color: Self.ink)
                    }
                }
                .opacity(item.landsAt <= clock ? 1 : 0)
            }
            if let total = Self.total(of: value.items, attribute: value.attributes["total"]) {
                Rectangle().fill(Self.ink.opacity(0.4)).frame(height: 1)
                HStack {
                    Text("TOTAL").font(.system(size: 12.5, weight: .bold, design: .monospaced))
                    Spacer()
                    Text(total).font(.system(size: 14, weight: .bold, design: .monospaced))
                }
            }
        }
        .foregroundColor(Self.ink)
        .padding(14)
        .padding(.bottom, 6)
        .frame(minWidth: 250, maxWidth: 300)
        .background(InkZigzagFoot().fill(Color(inkHex: 0xFDFDFB)))
        .shadow(color: .black.opacity(0.12), radius: 4, x: 0, y: 2)
        .rotationEffect(.degrees(1.1))
        .frame(maxWidth: .infinity, alignment: .leading)
        .inkLanding(block.landsAt)
    }
}

/// `HelpiiInkLeader`: dotted leader, 0.4 opacity, 0.1 / 4.5 / 1.4.
struct InkLeader: View {
    var body: some View {
        GeometryReader { geometry in
            Path { path in
                path.move(to: CGPoint(x: 0, y: geometry.size.height - 3))
                path.addLine(to: CGPoint(x: geometry.size.width, y: geometry.size.height - 3))
            }
            .stroke(style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [0.1, 4.5]))
            .foregroundColor(.black.opacity(0.4))
        }
        .frame(height: 12)
    }
}

struct InkZigzagFoot: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: rect.origin)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - 5))
        var x = rect.maxX
        var low = true
        while x > rect.minX {
            x -= 6
            path.addLine(to: CGPoint(x: max(rect.minX, x), y: low ? rect.maxY : rect.maxY - 5))
            low.toggle()
        }
        path.closeSubpath()
        return path
    }
}

/// `HelpiiInkPhotos`. Single 230, multi 172, three 116, gaps 6 and 14.
struct InkPhotosView: View {
    let group: InkGroup

    private var side: CGFloat {
        switch group.blocks.count {
        case 1: 230
        case 2: 172
        default: 116
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ForEach(Array(group.blocks.enumerated()), id: \.element.id) { index, block in
                InkPolaroid(block: block, side: side, index: index)
            }
            Spacer(minLength: 0)
        }
    }
}

struct InkPolaroid: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkActions) private var actions
    let block: InkLiveNote.Block
    let side: CGFloat
    let index: Int
    @ViewState private var image: NSImage?

    private static let rotations: [Double] = [-2.5, 1.8, -1.2]

    var body: some View {
        let value = block.stamp(at: clock).value
        VStack(spacing: 6) {
            ZStack {
                Color(inkHex: 0x2B2D33)
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").font(.system(size: 26)).foregroundColor(.white.opacity(0.5))
                }
            }
            .frame(width: side, height: side)
            .clipped()
            InkLine(words: block.words, font: InkFont.hand(side > 150 ? 16 : 14), color: Color(inkHex: 0x2B2620))
                .lineLimit(2)
                .frame(width: side)
        }
        .padding(6)
        .padding(.bottom, 4)
        .background(Color(inkHex: 0xFBFAF6))
        .shadow(color: .black.opacity(0.16), radius: 4, x: 0, y: 2)
        .rotationEffect(.degrees(Self.rotations[index % Self.rotations.count]))
        .inkLanding(block.landsAt + 0.2, duration: 1.6 * 0.3)
        .task(id: value.attribute("path", "src", "url", "query")) {
            guard let images = actions.images else { return }
            if let query = value.attributes["query"], value.attribute("path", "src", "url") == nil {
                image = await images.photo(query: query)
            } else if let location = value.attribute("path", "src", "url") {
                image = await images.image(at: actions.resolvePath(location))
            }
        }
    }
}

struct InkPlaceView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    let block: InkLiveNote.Block

    var body: some View {
        let value = block.stamp(at: clock).value
        HStack(alignment: .top, spacing: 12) {
            InkMapThumb(seed: inkPlain(value.text))
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                InkLine(words: block.words, font: InkFont.hand(20))
                if let note = value.attributes["note"] {
                    Text(note).font(InkFont.hand(12)).foregroundColor(style.quiet)
                }
                if let rating = value.attributes["rating"] {
                    Label(rating, systemImage: "star.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(inkHex: 0xB7791F))
                }
                if let hours = value.attributes["hours"] {
                    Text(hours).font(InkFont.hand(12)).foregroundColor(style.quiet)
                }
            }
            Spacer(minLength: 0)
        }
        .inkLanding(block.landsAt)
    }
}

struct InkMapThumb: View {
    let seed: String

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(inkHex: 0xEEF1E6)))
            let hash = Double(InkSketchRandom.seed(for: seed) % 1000) / 1000
            let green = Path(ellipseIn: CGRect(x: size.width * hash * 0.6, y: size.height * 0.1, width: size.width * 0.5, height: size.height * 0.4))
            context.fill(green, with: .color(Color(inkHex: 0xCFE7C4)))
            let blue = Path(ellipseIn: CGRect(x: size.width * (0.6 - hash * 0.5), y: size.height * 0.6, width: size.width * 0.55, height: size.height * 0.35))
            context.fill(blue, with: .color(Color(inkHex: 0xBFD9F2)))
        }
        .overlay(
            Image(systemName: "mappin.circle.fill")
                .font(.system(size: 26))
                .foregroundColor(Color(inkHex: 0xE5484D))
                .offset(y: -18 / 2))
    }
}

struct InkDayView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    let block: InkLiveNote.Block

    var body: some View {
        let value = block.stamp(at: clock).value
        let label = InkDayLabel(label: inkPlain(value.text))
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Text(label.weekday ?? label.month?.uppercased() ?? "DAY")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 64, height: 18)
                    .background(Color(inkHex: 0xE5484D))
                Group {
                    if let day = label.day {
                        Text(day).font(.system(size: 30, weight: .heavy, design: .rounded))
                    } else {
                        Image(systemName: "calendar").font(.system(size: 24))
                    }
                }
                .foregroundColor(Color(inkHex: 0x2B2620))
                .frame(width: 64, height: 42)
                .background(Color.white)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .shadow(color: .black.opacity(0.12), radius: 3, x: 0, y: 1)
            .rotationEffect(.degrees(-2))
            VStack(alignment: .leading, spacing: 5) {
                if let caption = label.caption { Text(caption).font(InkFont.hand(18)) }
                ForEach(block.items.filter { $0.vanishesAt.map { clock < $0 } ?? true }) { item in
                    row(item)
                }
            }
            Spacer(minLength: 0)
        }
        .inkLanding(block.landsAt)
    }

    private func row(_ item: InkLiveNote.Item) -> some View {
        let value = item.stamp(at: clock).value
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Group {
                if let detail = item.detail {
                    InkLine(words: detail, font: InkFont.hand(11.5), color: style.quiet)
                } else {
                    Color.clear
                }
            }
            .frame(width: 58, alignment: .trailing)
            InkLine(words: item.cells.first ?? item.words, font: InkFont.hand(17))
                .fixedSize(horizontal: false, vertical: true)
            if let mark = value.mark, mark != .now { InkTagView(mark: mark) }
        }
    }
}

struct InkClipView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkActions) private var actions
    let block: InkLiveNote.Block

    private static let ink = Color(inkHex: 0x26231E)

    /// Drops `www.` and the path.
    static func sourceHost(_ source: String) -> String {
        var host = source
        for prefix in ["https://", "http://"] where host.hasPrefix(prefix) { host = String(host.dropFirst(prefix.count)) }
        if let slash = host.firstIndex(of: "/") { host = String(host[..<slash]) }
        if host.hasPrefix("www.") { host = String(host.dropFirst(4)) }
        return host
    }

    var body: some View {
        let value = block.stamp(at: clock).value
        VStack(alignment: .leading, spacing: 6) {
            InkLine(words: block.words, font: InkFont.hand(18), color: Self.ink, lineSpacing: 2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                if let by = value.attributes["by"] {
                    Text(by).font(.system(size: 11, weight: .semibold))
                }
                if let source = value.attribute("source", "url") {
                    Button(Self.sourceHost(source)) { actions.open(source) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .opacity(0.55)
                }
            }
            .foregroundColor(Self.ink)
        }
        .padding(12)
        .background(Color(inkHex: 0xF1ECE1))
        .shadow(color: .black.opacity(0.12), radius: 3, x: 0, y: 1)
        .rotationEffect(.degrees(-1.3))
        .frame(maxWidth: .infinity, alignment: .leading)
        .inkLanding(block.landsAt)
    }
}

/// `HelpiiInkChart`: hand bars. Row 18, value 15, label scale 0.85, widths 150-70 by 7.2 per char, 100/0.5/1.6 jitter,
/// 0.0001 zero guard.
struct InkChartView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    @Environment(\.inkContentWidth) private var contentWidth
    let block: InkLiveNote.Block

    var body: some View {
        let value = block.stamp(at: clock).value
        let unit = value.attributes["unit"] ?? ""
        let numbers = block.items.map { $0.stamp(at: clock).value.detail.flatMap(InkNumber.init)?.value ?? 0 }
        let top = max(numbers.max() ?? 0, 0.0001)
        let labelWidth = min(150, max(70, (value.items.map { CGFloat(inkPlain($0.text).count) * 7.2 }.max() ?? 70)))
        VStack(alignment: .leading, spacing: 6) {
            if !value.text.isEmpty { InkLine(words: block.words, font: InkFont.hand(18)) }
            ForEach(Array(block.items.enumerated()), id: \.element.id) { index, item in
                let itemValue = item.stamp(at: clock).value
                let isPick = itemValue.mark == .pick
                let t = InkEase.progress(clock, from: item.landsAt, to: item.landsAt + 0.45)
                HStack(spacing: 6) {
                    Text(inkPlain(itemValue.text))
                        .font(InkFont.hand(18))
                        .minimumScaleFactor(0.85)
                        .lineLimit(1)
                        .foregroundColor(isPick ? style.fresh : style.ink)
                        .frame(width: labelWidth, alignment: .leading)
                    GeometryReader { geometry in
                        InkSketchBar(fraction: numbers[index] / top * t, seed: inkPlain(itemValue.text), isPick: isPick, height: 18)
                            .frame(width: geometry.size.width)
                    }
                    .frame(height: 18)
                    Text((itemValue.detail ?? "") + unit)
                        .font(InkFont.number(15, weight: .semibold))
                        .foregroundColor(isPick ? style.fresh : style.ink)
                        .frame(minWidth: 40, alignment: .trailing)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// `HelpiiSketchBar`: bar fill `#A8C7EA`, edge `#4E76A6`.
struct InkSketchBar: View {
    let fraction: Double
    let seed: String
    var isPick = false
    let height: CGFloat

    var body: some View {
        Canvas { context, size in
            var random = InkSketchRandom(seed: InkSketchRandom.seed(for: seed))
            let width = size.width * min(1, max(0, fraction))
            guard width > 0 else { return }
            var path = Path()
            path.move(to: CGPoint(x: 0, y: random.wobble(1.6)))
            path.addLine(to: CGPoint(x: width + random.wobble(1.6), y: random.wobble(1.6)))
            path.addLine(to: CGPoint(x: width + random.wobble(1.6), y: size.height + random.wobble(1.6)))
            path.addLine(to: CGPoint(x: random.wobble(1.6), y: size.height + random.wobble(1.6)))
            path.closeSubpath()
            context.fill(path, with: .color(Color(inkHex: isPick ? 0x4E76A6 : 0xA8C7EA)))
            context.stroke(path, with: .color(Color(inkHex: 0x4E76A6)), lineWidth: 1)
        }
    }
}

/// `HelpiiInkSources`: `sources` header hand 15, bold host then medium title.
struct InkSourcesView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    @Environment(\.inkActions) private var actions
    let group: InkGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if group.blocks.first?.current.attributes["_labelled"] == nil {
                Text("sources").font(InkFont.hand(15)).foregroundColor(style.quiet)
            }
            ForEach(group.blocks) { block in
                let value = block.stamp(at: clock).value
                if let url = value.attributes["url"] {
                    Button { actions.open(url) } label: {
                        HStack(spacing: 6) {
                            Text(InkClipView.sourceHost(url)).font(.system(size: 12, weight: .bold))
                            Text(inkPlain(value.text)).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        }
                        .foregroundColor(style.fresh)
                    }
                    .buttonStyle(.plain)
                    .inkLanding(block.landsAt)
                } else {
                    InkLine(words: block.words, font: InkFont.hand(15))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum InkMadeLinks {
    struct Match: Equatable {
        var name: String
        var symbol: String
        var tintHex: UInt32
    }

    private static let liveHosts = [".vercel.app", ".netlify.app", ".github.io", ".pages.dev"]

    static func match(url: String) -> Match {
        let lowered = url.lowercased()
        let parts = URL(string: url)
        let host = parts?.host?.lowercased() ?? ""
        let path = parts?.path.lowercased() ?? ""
        if host == "mail.google.com" {
            let isDraft = lowered.contains("draft") || lowered.contains("#drafts")
            return Match(name: isDraft ? "Gmail draft" : "Gmail", symbol: "envelope.fill", tintHex: 0xD93025)
        }
        if host == "sheets.google.com" || (host == "docs.google.com" && path.hasPrefix("/spreadsheets")) {
            return Match(name: "Google Sheet", symbol: "tablecells.fill", tintHex: 0x188038)
        }
        if host == "docs.google.com" {
            if path.hasPrefix("/presentation") { return Match(name: "Google Slides", symbol: "rectangle.on.rectangle", tintHex: 0xE8A200) }
            if path.hasPrefix("/forms") { return Match(name: "Google Form", symbol: "list.bullet.rectangle", tintHex: 0x7248B9) }
            return Match(name: "Google Doc", symbol: "doc.text.fill", tintHex: 0x1A73E8)
        }
        if host == "drive.google.com" { return Match(name: "Google Drive", symbol: "folder.fill", tintHex: 0x1A73E8) }
        if host == "calendar.google.com" { return Match(name: "Calendar event", symbol: "calendar", tintHex: 0x1A73E8) }
        if host.hasSuffix("notion.so") || host.hasSuffix(".notion.site") { return Match(name: "Notion page", symbol: "doc.richtext", tintHex: 0x37352F) }
        if host.hasSuffix("figma.com") { return Match(name: "Figma file", symbol: "paintpalette.fill", tintHex: 0xA259FF) }
        if host.hasSuffix("canva.com") { return Match(name: "Canva design", symbol: "paintbrush.pointed.fill", tintHex: 0x00A3AD) }
        if host.hasSuffix("airtable.com") { return Match(name: "Airtable", symbol: "square.grid.3x3.fill", tintHex: 0xD68A00) }
        if liveHosts.contains(where: { host.hasSuffix($0) }) { return Match(name: "Live page", symbol: "globe", tintHex: 0x2F6FDB) }
        return Match(name: host.isEmpty ? "Link" : host, symbol: "link", tintHex: 0x2F6FDB)
    }
}

struct InkMadeLinkCard: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    @Environment(\.inkActions) private var actions
    let block: InkLiveNote.Block
    let url: String
    let made: InkMadeLinks.Match

    var body: some View {
        let title = inkPlain(block.stamp(at: clock).value.text)
        Button { actions.open(url) } label: {
            HStack(spacing: 10) {
                Image(systemName: made.symbol)
                    .font(.system(size: 20))
                    .foregroundColor(Color(inkHex: made.tintHex))
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.85)))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.black.opacity(0.08), lineWidth: 1))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.isEmpty ? made.name : title).font(InkFont.hand(18)).foregroundColor(style.ink).lineLimit(1)
                    Text(made.name).font(InkFont.hand(13)).foregroundColor(style.quiet)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(height: 86)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(inkHex: made.tintHex, opacity: 0.08)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(inkHex: made.tintHex, opacity: 0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.1), radius: 3, x: 0, y: 1)
            .rotationEffect(.degrees(-1.5))
        }
        .buttonStyle(.plain)
        .inkLanding(block.landsAt)
    }
}

/// `HelpiiInkAsks`: height 30, font 14, grouped row gap 8.
struct InkAsksView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    @Environment(\.inkActions) private var actions
    let group: InkGroup

    var body: some View {
        HStack(spacing: 8) {
            ForEach(group.blocks) { block in
                let value = block.stamp(at: clock).value
                // Height 30, padding 14, font 12.5.
                InkPaperGelButton(title: inkPlain(value.text), gel: .white, height: 30, horizontalPadding: 14, fontSize: 12.5) {
                    actions.perform(InkNoteActions.ask(block: value))
                }
                .inkLanding(block.landsAt)
            }
            Spacer(minLength: 0)
        }
    }
}

/// `HelpiiInkFileCard`. White 196, corner 10, thumb 182 corner 6, hover scale 1.03.
struct InkFileCard: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkActions) private var actions
    let block: InkLiveNote.Block
    @ViewState private var isHovering = false
    @ViewState private var thumbnail: NSImage?

    private var path: String { block.stamp(at: clock).value.attributes["path"] ?? "" }

    var body: some View {
        let resolved = actions.resolvePath(path)
        let name = (resolved as NSString).lastPathComponent
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.03))
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().scaledToFit().padding(10)
                }
                InkFileBadge(fileName: name).padding(4)
            }
            .frame(width: 182, height: 120)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.black.opacity(0.22), lineWidth: 0.5))
            InkLine(words: block.words, font: InkFont.hand(14), color: Color(inkHex: 0x2B2620))
                .lineLimit(2)
        }
        .padding(7)
        .frame(width: 196, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.black.opacity(0.07), lineWidth: 0.5))
        .shadow(color: .black.opacity(isHovering ? 0.24 : 0.16), radius: isHovering ? 10 : 5, x: 0, y: isHovering ? 6 : 3)
        .scaleEffect(isHovering ? 1.03 : 1)
        .rotationEffect(.degrees(-1.5))
        .animation(.spring(response: 0.28, dampingFraction: 0.8), value: isHovering)
        .onHover { isHovering = $0 }
        .onTapGesture { actions.open(resolved) }
        .help("Open \(name)")
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: resolved)])
            }
        }
        .inkLanding(block.landsAt)
        .task(id: resolved) {
            thumbnail = await actions.images?.image(at: resolved) ?? NSWorkspace.shared.icon(forFile: resolved)
        }
    }
}

/// `HelpiiPaperFileChip` used as a badge: 9.5/11/2.5 on the file card.
struct InkFileBadge: View {
    let fileName: String

    var body: some View {
        let kind = InkFileKind(fileName: fileName)
        Text(kind.label)
            .font(.system(size: 9.5, weight: .bold))
            .foregroundColor(.white)
            .padding(.horizontal, 2.5)
            .frame(height: 11)
            .background(RoundedRectangle(cornerRadius: 2.5).fill(Color(inkHex: kind.topHex)))
    }
}

/// `HelpiiInkSupportingFiles`: `also made`, rows 26 thumb corner 4.
struct InkSupportingFilesView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    @Environment(\.inkActions) private var actions
    let group: InkGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("also made").font(InkFont.hand(15)).foregroundColor(style.quiet)
            ForEach(group.blocks) { block in
                let path = actions.resolvePath(block.stamp(at: clock).value.attributes["path"] ?? "")
                Button { actions.open(path) } label: {
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                            .resizable()
                            .frame(width: 26, height: 26)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                        Text((path as NSString).lastPathComponent)
                            .font(InkFont.hand(14))
                            .foregroundColor(style.ink)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension String {
    var inkTrimmedLowercased: String { trimmingCharacters(in: .whitespaces).lowercased() }
}

/// Short alias, so objects read as the rest of the project does (`ViewState` is the project's alias).
typealias ViewState = SwiftUI.State
