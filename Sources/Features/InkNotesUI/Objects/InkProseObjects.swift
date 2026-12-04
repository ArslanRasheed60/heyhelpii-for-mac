import InkNotesKit
import SwiftUI

/// Copy on tags.
enum InkTagCopy {
    static func word(_ mark: InkDocument.Mark) -> String? {
        switch mark {
        case .needs: "needs you"
        case .done: "done"
        case .pick: "the pick"
        case .gone: "ruled out"
        case .new: "new"
        case .now, .new where false: nil
        default: nil
        }
    }

    static func color(_ mark: InkDocument.Mark, style: InkStyle) -> Color {
        switch mark {
        case .needs: Color(inkHex: 0xB86A00)
        case .gone: Color(inkHex: 0xC2410C)
        case .new, .pick: style.fresh
        default: style.ink
        }
    }
}

/// `HelpiiInkTag`: capsule 14, stroke 0.55 width 1, rotate -2.
struct InkTagView: View {
    @Environment(\.inkStyle) private var style
    let mark: InkDocument.Mark

    var body: some View {
        if let word = InkTagCopy.word(mark) {
            let color = InkTagCopy.color(mark, style: style)
            Text(word)
                .font(InkFont.hand(14))
                .foregroundColor(color)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .overlay(Capsule().stroke(color.opacity(0.55), lineWidth: 1))
                .rotationEffect(.degrees(-2))
        }
    }
}

struct InkAnswerView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    @Environment(\.inkContentWidth) private var width
    let block: InkLiveNote.Block

    var body: some View {
        let value = block.document(at: clock)
        let compact = width < 360
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                InkLine(words: block.words, font: InkFont.hand(compact ? 20 : 23))
                    .fixedSize(horizontal: false, vertical: true)
                if let note = value.attributes["note"] {
                    Text(note)
                        .font(InkFont.hand(16))
                        .foregroundColor(style.fresh)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let big = value.attributes["big"] {
                InkBigValue(big: big, was: value.attributes["_was"], icon: value.attributes["icon"], block: block, compact: compact)
            }
        }
    }
}

/// The big value in its ring. Rounded 44/34/38/28, min scale 0.5, ring 0.8 stroke 2.4, pop 0.45 s after 0.14, scale +0.05.
struct InkBigValue: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    let big: String
    var was: String?
    var icon: String?
    let block: InkLiveNote.Block
    var compact: Bool

    private var size: CGFloat {
        switch (big.count > 5, compact) {
        case (false, false): 44
        case (false, true): 34
        case (true, false): 38
        case (true, true): 28
        }
    }

    var body: some View {
        let shownSince = block.numberShownSince ?? block.landsAt
        let t = InkEase.progress(clock, from: shownSince + 0.14, to: shownSince + 0.14 + 0.45)
        VStack(spacing: 2) {
            if let was { InkWasValue(was: was) }
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon).font(.system(size: size * 0.5)).foregroundColor(style.ink) }
                Text(big)
                    .font(InkFont.number(size))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .foregroundColor(style.ink)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                Ellipse()
                    .trim(from: 0, to: InkEase.smootherstep(t))
                    .stroke(style.fresh.opacity(0.8), lineWidth: 2.4)
                    .rotationEffect(.degrees(-6)))
            .scaleEffect(1 + 0.05 * sin(t * .pi))
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// `HelpiiInkWasValue`: the previous value, struck, with an arrow.
struct InkWasValue: View {
    @Environment(\.inkStyle) private var style
    let was: String

    var body: some View {
        HStack(spacing: 3) {
            Text(was).strikethrough(true, color: style.quiet)
            Image(systemName: "arrow.down.right").font(.system(size: 9, weight: .semibold))
        }
        .font(InkFont.number(15, weight: .regular))
        .foregroundColor(style.quiet)
    }
}

struct InkProseView: View {
    @Environment(\.inkContentWidth) private var width
    let block: InkLiveNote.Block

    var body: some View {
        let isQuote = block.kind == .quote
        InkLine(words: block.words, font: InkFont.hand(width < 360 ? 18 : 20), lineSpacing: 2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .rotationEffect(.degrees(isQuote ? -1.2 : 0))
            .padding(.leading, isQuote ? 12 : 0)
    }
}

struct InkHeadingView: View {
    let block: InkLiveNote.Block

    var body: some View {
        InkLine(words: block.words, font: InkFont.hand(24))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
    }
}

/// `HelpiiInkMarginNote`: capsule 0.35, 3 wide bar, 19, 13.5, line spacing 3, rotate -6 on the mark.
struct InkMarginNote: View {
    @Environment(\.inkStyle) private var style
    @Environment(\.inkContentWidth) private var width
    let block: InkLiveNote.Block

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Capsule()
                .fill(style.fresh.opacity(0.35))
                .frame(width: 3)
                .rotationEffect(.degrees(-6))
            InkLine(words: block.words, font: InkFont.hand(width < 360 ? 13.5 : 19), color: style.fresh, lineSpacing: 3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .inkLanding(block.landsAt)
    }
}

struct InkRuleView: View {
    @Environment(\.inkStyle) private var style
    let block: InkLiveNote.Block

    var body: some View {
        InkSquiggle(color: style.quiet, width: 100)
            .frame(maxWidth: .infinity, alignment: .center)
            .inkLanding(block.landsAt)
    }
}

/// Code block.
struct InkCodeView: View {
    @Environment(\.inkStyle) private var style
    let block: InkLiveNote.Block

    var body: some View {
        InkLine(words: block.words, font: .system(size: 12, design: .monospaced))
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(style.ink.opacity(0.05)))
    }
}

/// `HelpiiInkList`: hand 16/15/20, checkbox stroke 0.6/1.2, row hand 19, detail hand 12, tap toggles.
struct InkListView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    @Environment(\.inkActions) private var actions
    let block: InkLiveNote.Block

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(block.items.filter { !isVanished($0) }) { item in
                row(item)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func isVanished(_ item: InkLiveNote.Item) -> Bool {
        item.vanishesAt.map { clock >= $0 } ?? false
    }

    private func row(_ item: InkLiveNote.Item) -> some View {
        let value = item.stamp(at: clock).value
        let isGone = value.mark == .gone || item.goneAt.map { clock >= $0 } == true
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            leading(item: item, value: value)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    ZStack(alignment: .leading) {
                        InkLine(words: item.words, font: InkFont.hand(19), color: isGone ? style.quiet : nil)
                            .fixedSize(horizontal: false, vertical: true)
                        if isGone { InkCrossOut(color: Color(inkHex: 0xC2410C)) }
                    }
                    if let url = value.url {
                        Button { actions.open(url) } label: {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(style.fresh.opacity(0.8))
                        }
                        .buttonStyle(.plain)
                        .help(url)
                    }
                    if let mark = value.mark, mark != .now { InkTagView(mark: mark) }
                }
                if let detail = item.detail {
                    InkLine(words: detail, font: InkFont.hand(12), color: style.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .opacity(item.landsAt <= clock ? 1 : 0)
    }

    @ViewBuilder
    private func leading(item: InkLiveNote.Item, value: InkDocument.Item) -> some View {
        switch block.kind {
        case .checklist:
            Button {
                actions.toggle(inkPlain(value.text), actions.noteID)
            } label: {
                InkBox(isChecked: value.isChecked == true, color: style.ink)
            }
            .buttonStyle(.plain)
        case .numbered:
            Text("\(value.number ?? 1).").font(InkFont.hand(16)).foregroundColor(style.quiet)
        default:
            Text("\u{2022}").font(InkFont.hand(16)).foregroundColor(style.quiet)
        }
    }
}
