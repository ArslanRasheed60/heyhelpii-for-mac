import SwiftUI
import HelpiiDesign
import JobsKit

private extension AnswerColor {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: opacity) }
}

public struct HelpiiResultCardFace: View {
    public static let inkColor = AnswerColor.ink(1)

    let title: String
    let answer: HelpiiAnswer
    let whenLine: String
    let ink: Color
    let ringColor: Color
    let paperFill: Color
    let onChoose: (String, String?) -> Void
    let onCopyDraft: (String) -> Void
    let onOpenDone: (String) -> Void
    @ViewState private var sentChoice: String?
    @ViewState private var isDraftCopied = false

    public init(title: String, answer: HelpiiAnswer, whenLine: String = "", paper: ArcCardPaper = .cream, onChoose: @escaping (String, String?) -> Void = { _, _ in }, onCopyDraft: @escaping (String) -> Void = { _ in }, onOpenDone: @escaping (String) -> Void = { _ in }) {
        self.title = title
        self.answer = answer
        self.whenLine = whenLine
        ink = HelpiiColorValue(hex: paper.textInkHex).color  // Passes of the paper
        ringColor = HelpiiColorValue(hex: paper.inkHex).color  // The sparkline's ring is the stock's ink.
        paperFill = HelpiiColorValue(hex: paper.fillHex).color
        self.onChoose = onChoose
        self.onCopyDraft = onCopyDraft
        self.onOpenDone = onOpenDone
    }

    /// No stroke: quiet has medium, ink 0.75 on ink 0.06; otherwise semibold, ink 1 on the paper fill at 0.72.
    public struct LineStyle: Equatable, Sendable {
        public var isSemibold: Bool, inkOpacity: Double, fillOpacity: Double, fillIsInk: Bool
    }

    public static func lineStyle(quiet: Bool) -> LineStyle {
        quiet ? LineStyle(isSemibold: false, inkOpacity: 0.75, fillOpacity: 0.06, fillIsInk: true) : LineStyle(isSemibold: true, inkOpacity: 1, fillOpacity: 0.72, fillIsInk: false)
    }

    public var body: some View {
        let line = Self.lineStyle(quiet: answer.quiet == true)
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
                .tracking(-0.3)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            if !whenLine.isEmpty {
                Text(whenLine)
                    .font(.system(size: 12))
                    .foregroundStyle(ink.opacity(0.5))
                    .padding(.top, 4)
            }
            Text(answer.line)
                .font(.system(size: 14.5, weight: line.isSemibold ? .semibold : .medium))
                .lineSpacing(2)
                .foregroundStyle(ink.opacity(line.inkOpacity))
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill((line.fillIsInk ? ink : paperFill).opacity(line.fillOpacity)))
            ForEach(answer.blocks, id: \.self) { block in
                blockView(block)
            }
            if let note = answer.note { StickyNote(text: note) }
        }
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: HelpiiAnswer.Block) -> some View {
        switch block {
        case .numbers:
            numbers
        case .list:
            AnswerList(rows: answer.list ?? [], ranked: answer.ranked == true, ink: ink)
        case .done:
            DoneReceipt(rows: answer.done ?? [], ink: ink, open: onOpenDone)
        case .draft:
            if let draft = answer.draft {
                DraftSlip(draft: draft, isCopied: isDraftCopied) {
                    onCopyDraft(draft.text)
                    withAnimation(.easeOut(duration: 0.2)) { isDraftCopied = true }
                }
            }
        case .ask:
            ChoiceList(choices: answer.ask ?? [], sent: sentChoice, ink: ink) { choice, file in
                onChoose(choice, file)
                withAnimation(.easeOut(duration: 0.2)) { sentChoice = choice }
            }
        }
    }

    @ViewBuilder
    private var numbers: some View {
        let values = answer.numbers ?? []
        switch answer.numbersLook {
        case .hero?: if let first = values.first { NumberHero(number: first, ink: ink) }
        case .tiles?: NumberTiles(numbers: values, ink: ink)
        case .changes?:
            VStack(alignment: .leading, spacing: 8) {
                NumberChanges(numbers: values, ink: ink)
                if let series = HelpiiCardSparkline.series(for: values) {
                    HelpiiCardSparkline(values: series, ink: ink, ringColor: ringColor, circledEnd: true)
                        .frame(width: HelpiiCardSparkline.size.width, height: HelpiiCardSparkline.size.height)
                        .background(HelpiiCardDots())
                }
            }
        case .progress?: NumberProgress(numbers: values, ink: ink)
        case nil: EmptyView()
        }
    }
}

struct NumberHero: View {
    let number: HelpiiAnswer.Number
    let ink: Color
    var isCompact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(number.value)
                .font(.system(size: isCompact ? 32 : 46, weight: .heavy))
                .tracking(-0.9)
                .minimumScaleFactor(0.6)
            if let label = number.label {
                Text(label).font(.system(size: 14, weight: .semibold)).foregroundStyle(ink.opacity(0.6))
            }
        }
    }
}

struct NumberTiles: View {
    let numbers: [HelpiiAnswer.Number]
    let ink: Color

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(numbers.indices, id: \.self) { index in
                if index > 0 { Rectangle().fill(ink.opacity(0.12)).frame(width: 1.5) }
                VStack(alignment: .leading, spacing: 7) {
                    Text((numbers[index].label ?? "").uppercased())
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(0.85)
                        .foregroundStyle(ink.opacity(0.55))
                        .minimumScaleFactor(0.8)
                    Text(numbers[index].value)
                        .font(.system(size: 24, weight: .heavy))
                        .tracking(-0.25)
                        .minimumScaleFactor(0.6)
                }
                .padding(.vertical, 8)
            }
        }
    }
}

struct NumberChanges: View {
    let numbers: [HelpiiAnswer.Number]
    let ink: Color

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
            ForEach(numbers.indices, id: \.self) { index in
                let number = numbers[index]
                let move = number.move
                GridRow {
                    Text(number.label ?? "")
                        .font(.system(size: 13))
                        .foregroundStyle(ink.opacity(0.6))
                        .frame(maxWidth: 130, alignment: .leading)
                    if let was = number.was {
                        Text(was)
                            .strikethrough(color: ink.opacity(0.3))
                            .foregroundStyle(ink.opacity(0.45))
                    }
                    Text(number.value).font(.system(size: 13, weight: .semibold))
                    if let word = move.word {
                        Text(word)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(move.wordColor.color)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(move.pill.color))
                    }
                }
            }
        }
    }
}

struct NumberProgress: View {
    let numbers: [HelpiiAnswer.Number]
    let ink: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(numbers.indices, id: \.self) { index in
                let number = numbers[index]
                HStack(spacing: 8) {
                    Text(number.label ?? number.value)
                        .font(.system(size: 13))
                        .foregroundStyle(ink.opacity(0.6))
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(ink.opacity(0.12))
                            Capsule().fill(ink).frame(width: proxy.size.width * (number.progressFraction ?? 0))
                        }
                    }
                    .frame(height: 8)
                    Text([number.value, number.progressCaption].compactMap { $0 }.joined(separator: " "))
                        .font(.system(size: 13))
                        .foregroundStyle(ink.opacity(0.6))
                }
            }
        }
    }
}

struct AnswerList: View {
    let rows: [HelpiiAnswer.Row]
    let ranked: Bool
    let ink: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    if ranked {
                        Text("\(index + 1)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(ink.opacity(0.85))
                            .frame(width: 16, height: 16)
                            .background(Circle().fill(ink.opacity(0.1)))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(rows[index].text).font(.system(size: 13.5))
                        if let detail = rows[index].detail {
                            Text(detail).font(.system(size: 12.5)).foregroundStyle(ink.opacity(0.55))
                        }
                    }
                }
            }
        }
    }
}

struct DoneReceipt: View {
    let rows: [HelpiiAnswer.DoneRow]
    let ink: Color
    let open: (String) -> Void

    /// A row with a link shows that web or file icon in the box, else the heavy check.
    static func iconFile(for row: HelpiiAnswer.DoneRow) -> ArcFile? {
        row.link.map { ArcFile(path: $0, isLink: $0.lowercased().hasPrefix("http")) }
    }

    @ViewBuilder
    private func icon(for row: HelpiiAnswer.DoneRow) -> some View {
        if let file = Self.iconFile(for: row) {
            ArcFileChipIcon(file: file)
        } else {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                HStack(spacing: 9) {
                    icon(for: row)
                        .frame(width: 16, height: 16)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(ink.opacity(0.1)))
                    Text([row.did, row.what].compactMap { $0 }.joined(separator: " ")).font(.system(size: 13.5))
                    if let link = row.link {
                        Button { open(link) } label: {
                            Image(systemName: "arrow.up.right.square")
                                .font(.system(size: 13))
                                .foregroundStyle(ink.opacity(0.4))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

struct DraftSlip: View {
    let draft: HelpiiAnswer.Draft
    let isCopied: Bool
    let copy: () -> Void

    var body: some View {
        Button(action: copy) {
            VStack(alignment: .leading, spacing: 4) {
                if let to = draft.to {
                    Text("To \(to)").font(.system(size: 12)).foregroundStyle(Color.black.opacity(0.45))
                }
                Text(draft.text)
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .foregroundStyle(Color(.sRGB, red: 0.17, green: 0.15, blue: 0.13, opacity: 1))
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.black.opacity(0.05), lineWidth: 1))
            .shadow(color: .black.opacity(0.12), radius: 6, y: 4)
            .rotationEffect(.degrees(-0.6))
            .overlay(alignment: .topTrailing) {
                if isCopied {
                    Text("Copied")
                        .font(.system(size: 10.5, weight: .bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(.sRGB, red: 0.92, green: 0.94, blue: 0.99, opacity: 1)))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.black.opacity(0.25), lineWidth: 1))
                        .offset(y: -10)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
        }
        .buttonStyle(.plain)
    }
}

struct ChoiceList: View {
    let choices: [HelpiiAnswer.Choice]
    let sent: String?
    let ink: Color
    let choose: (String, String?) -> Void

    /// Detail or a file makes a row; the plain answers read as capsules.
    private var usesRows: Bool { choices.contains { $0.detail != nil || $0.file != nil } }

    var body: some View {
        if usesRows {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(choices.indices, id: \.self) { index in row(choices[index]) }
            }
        } else {
            FlexWrapHStackLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(choices.indices, id: \.self) { index in capsule(choices[index]) }
            }
        }
    }

    private func label(_ choice: HelpiiAnswer.Choice) -> String {
        choice.answer ?? choice.file.map { ($0 as NSString).lastPathComponent } ?? ""
    }

    private func capsule(_ choice: HelpiiAnswer.Choice) -> some View {
        let text = label(choice)
        return Button { choose(text, choice.file) } label: {
            HStack(spacing: 5) { Text(text).font(.system(size: 13.5, weight: .semibold)) }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.8)))
                .overlay(Capsule().stroke(ink.opacity(sent == text ? 0.7 : 0.16), lineWidth: 1))
        }
        .buttonStyle(ChoicePressStyle())
        .disabled(sent != nil)
        .opacity(sent != nil && sent != text ? 0.5 : 1)
    }

    private func row(_ choice: HelpiiAnswer.Choice) -> some View {
        let text = label(choice)
        return Button { choose(text, choice.file) } label: {
            HStack(spacing: 10) {
                if let file = choice.file {
                    ArcFileChoiceThumbnail(path: file).frame(width: 81)
                } else {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(ink.opacity(0.08))
                        .frame(width: 18, height: 18)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(text).font(.system(size: 13.5, weight: .semibold))
                    if let detail = choice.detail {
                        Text(detail).font(.system(size: 12)).foregroundStyle(ink.opacity(0.55))
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.75)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(ink.opacity(sent == text ? 0.7 : 0.14), lineWidth: 1))
        }
        .buttonStyle(ChoicePressStyle())
        .disabled(sent != nil)
        .opacity(sent != nil && sent != text ? 0.5 : 1)
    }
}

/// 0.97, `easeOut(0.12)`.
struct ChoicePressStyle: ButtonStyle {
    static let defaultPressScale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? Self.defaultPressScale : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct StickyNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12.5))
            .lineSpacing(1.5)
            .foregroundStyle(Color(.sRGB, red: 0.23, green: 0.2, blue: 0.17, opacity: 1))
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .frame(maxWidth: 300, alignment: .leading)
            .background(Rectangle().fill(Color(.sRGB, red: 1, green: 0.957, blue: 0.69, opacity: 1)))
            .shadow(color: .black.opacity(0.12), radius: 4, y: 3)
            .rotationEffect(.degrees(-1))
    }
}
