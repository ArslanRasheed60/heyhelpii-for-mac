import HelpiiDesign
import Foundation
import SwiftUI
import Testing
@testable import HomeWindowKit

/// The parser's last pass and the views of the blocks it makes.
@MainActor
@Suite struct ReplyCalloutTests {
    typealias Kind = HeyHelpiiMarkdownBlock.CalloutKind

    @Test func aMarkedQuoteBecomesACallout() {
        let blocks = HeyHelpiiMarkdownParser.parse("""
        > [!WARNING] Back up first.
        > It cannot be undone.

        > [!tip]
        > Use the shortcut.

        > a plain quote
        """)
        #expect(blocks == [
            .callout(kind: .warning, text: "Back up first.\nIt cannot be undone."),
            .callout(kind: .tip, text: "Use the shortcut."),
            .quote("a plain quote"),
        ])
    }

    @Test func everyKindIsReadWhateverItsCase() {
        for (word, kind) in [("note", Kind.note), ("Tip", .tip), ("IMPORTANT", .important), ("warning", .warning), ("Caution", .caution)] {
            #expect(HeyHelpiiReplyRichBlocks.callout(fromQuote: "[!\(word)] text")?.kind == kind)
        }
    }

    @Test func anUnknownWordOrAnEmptyTextStaysAQuote() {
        #expect(HeyHelpiiReplyRichBlocks.callout(fromQuote: "[!danger] text") == nil)
        #expect(HeyHelpiiReplyRichBlocks.callout(fromQuote: "[!note]") == nil)
        #expect(HeyHelpiiReplyRichBlocks.callout(fromQuote: "[!note]   ") == nil)
        #expect(HeyHelpiiReplyRichBlocks.callout(fromQuote: "[!note text") == nil)
        #expect(HeyHelpiiReplyRichBlocks.callout(fromQuote: "note] text") == nil)
        #expect(HeyHelpiiReplyRichBlocks.callout(fromQuote: "see [!note] text") == nil)
        #expect(HeyHelpiiMarkdownParser.parse("> [!danger] text") == [.quote("[!danger] text")])
    }

    @Test func iconsAndColoursAreFixed() {
        #expect(Kind.note.symbolName == "info.circle.fill")
        #expect(Kind.tip.symbolName == "lightbulb.fill")
        #expect(Kind.important.symbolName == "star.circle.fill")
        #expect(Kind.warning.symbolName == "exclamationmark.triangle.fill")
        #expect(Kind.caution.symbolName == "exclamationmark.octagon.fill")
        #expect(Kind.note.tint == (0.42, 0.66, 1.0))
        #expect(Kind.tip.tint == (0.36, 0.82, 0.54))
        #expect(Kind.important.tint == (0.7, 0.56, 1.0))
        #expect(Kind.warning.tint == (1.0, 0.72, 0.3))
        #expect(Kind.caution.tint == (1.0, 0.45, 0.42))
    }

    @Test func theBoxUsesItsNumbers() {
        typealias M = HomeSpaceReplyCalloutMetrics
        #expect(M.spacing == 9 && M.horizontalPadding == 12 && M.verticalPadding == 10 && M.cornerRadius == 9)
        #expect(M.fillOpacity == 0.11 && M.strokeOpacity == 0.26 && M.strokeWidth == 1)
        #expect(M.iconSize == 12.5 && M.iconTopPadding == 2.5 && M.textSize == 13.5 && M.lineSpacing == 4)
    }

    @Test func aCalloutIsItsOwnBlockInTheReplyAndKeepsItsLinks() {
        let segments = HeyHelpiiReplyView.segments(HeyHelpiiMarkdownParser.parse("before\n\n> [!note] See [the guide](https://example.com/guide).\n\nafter"))
        guard segments.count == 3, case .other(.callout(.note, let text)) = segments[1] else {
            Issue.record("the callout is not a block of its own: \(segments.map(\.id))")
            return
        }
        let attributed = HomeSpaceReplyCalloutView.attributed(text)
        #expect(String(attributed.characters) == "See the guide.")
        #expect(attributed.runs.contains { $0.link == URL(string: "https://example.com/guide") })
    }

    @Test func theBoxLaysOutAtAnyWidth() {
        let view = HomeSpaceReplyCalloutView(kind: .caution, text: String(repeating: "A long line of advice. ", count: 12))
        let host = NSHostingView(rootView: view.frame(width: 320))
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width == 320)
        #expect(host.fittingSize.height > 60)
    }
}

@MainActor
@Suite struct ReplyChecklistTests {
    @Test func aListOfTickBoxLinesBecomesAChecklist() {
        let blocks = HeyHelpiiMarkdownParser.parse("""
        - [ ] Book the flights
        - [x] Renew the passport
        * [X]   Pack **light**
        """)
        #expect(blocks == [.checklist([
            .init(isDone: false, text: "Book the flights"),
            .init(isDone: true, text: "Renew the passport"),
            .init(isDone: true, text: "Pack **light**"),
        ])])
    }

    @Test func oneOrdinaryItemKeepsTheWholeListAList() {
        #expect(HeyHelpiiMarkdownParser.parse("- [ ] one\n- two") == [.bullets(["[ ] one", "two"])])
        // The parser trims each line, so an empty item arrives as "[x]" and matches no prefix.
        #expect(HeyHelpiiMarkdownParser.parse("- [x] \n- [ ] two") == [.bullets(["[x]", "[ ] two"])])
        #expect(HeyHelpiiMarkdownParser.parse("1. [ ] one\n2. [x] two") == [.numbered(["[ ] one", "[x] two"])])
    }

    @Test func onlyTheThreePrefixesCount() {
        #expect(HeyHelpiiReplyRichBlocks.checklistItem(fromBullet: "[ ] a") == .init(isDone: false, text: "a"))
        #expect(HeyHelpiiReplyRichBlocks.checklistItem(fromBullet: "[x] a") == .init(isDone: true, text: "a"))
        #expect(HeyHelpiiReplyRichBlocks.checklistItem(fromBullet: "[X] a") == .init(isDone: true, text: "a"))
        for other in ["[]a", "[ ]a", "[-] a", "[✓] a", " [ ] a", "[x]", "[x]    "] {
            #expect(HeyHelpiiReplyRichBlocks.checklistItem(fromBullet: other) == nil)
        }
    }

    @Test func theRowsUseTheirNumbers() {
        typealias M = HomeSpaceReplyChecklistMetrics
        #expect(M.rowSpacing == 7 && M.boxTextSpacing == 9 && M.boxSize == 15 && M.boxCornerRadius == 4 && M.boxBaselineDrop == 3)
        #expect(M.tickSize == 8.5 && M.lineSpacing == 5 && M.emptyStrokeOpacity == 0.75 && M.emptyStrokeWidth == 1.3)
        #expect(M.doneFill == (0.3, 0.78, 0.48))
    }

    @Test func aChecklistLaysOutOneRowPerItem() {
        func height(_ count: Int) -> CGFloat {
            let items = (0..<count).map { HeyHelpiiMarkdownBlock.ChecklistItem(isDone: $0 % 2 == 0, text: "Item \($0)") }
            let host = NSHostingView(rootView: HomeSpaceReplyChecklistView(items: items).frame(width: 300))
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.height
        }
        let one = height(1), three = height(3)
        #expect(one >= 15)
        #expect(abs((three - one) - 2 * (one + 7)) < 1)
    }
}

@MainActor
@Suite struct ReplyChartTests {
    typealias Chart = HeyHelpiiReplyChart
    typealias M = HomeSpaceReplyChartMetrics

    @Test func aChartBlockBecomesAChart() {
        let blocks = HeyHelpiiMarkdownParser.parse("""
        ```chart
        title: Monthly sales
        unit: thousands of rupees
        type: bars
        Jan: 120
        Feb: 1.5k *
        Mar: 90 ✓
        ```
        """)
        #expect(blocks == [.chart(Chart(kind: .bars, title: "Monthly sales", caption: "thousands of rupees", points: [
            .init(label: "Jan", value: 120, valueText: "120"),
            .init(label: "Feb", value: 1500, valueText: "1.5k", isHighlighted: true),
            .init(label: "Mar", value: 90, valueText: "90", isHighlighted: true),
        ]))])
    }

    @Test func theLabelIsReadInAnyCaseAndOtherCodeStaysCode() {
        #expect(HeyHelpiiMarkdownParser.parse("```Chart\na: 1\nb: 2\n```").count == 1)
        if case .chart = HeyHelpiiMarkdownParser.parse("```CHART\na: 1\nb: 2\n```")[0] {} else { Issue.record("CHART was not read as a chart") }
        #expect(HeyHelpiiMarkdownParser.parse("```swift\na: 1\nb: 2\n```") == [.code(language: "swift", lines: ["a: 1", "b: 2"])])
    }

    @Test func tooFewOrTooManyPointsStayCode() {
        #expect(HeyHelpiiMarkdownParser.parse("```chart\na: 1\n```") == [.code(language: "chart", lines: ["a: 1"])])
        #expect(Chart.parse(lines: (1...12).map { "p\($0): \($0)" })?.points.count == 12)
        #expect(Chart.parse(lines: (1...13).map { "p\($0): \($0)" }) == nil)
        #expect(Chart.parse(lines: ["a: one", "b: two", "c: 3"]) == nil)
    }

    @Test func keysTypesAndLimits() {
        let chart = Chart.parse(lines: [
            "  TITLE:  \(String(repeating: "t", count: 70))  ", "Caption: first", "caption: \(String(repeating: "c", count: 90))", "Type: Line chart",
            "", "no separator here", "\(String(repeating: "l", count: 30)): 1,234.5", "Share:42%", "at 10:30: 7", ": 9", "empty:",
        ])
        #expect(chart?.title == String(repeating: "t", count: 60))
        #expect(chart?.caption == String(repeating: "c", count: 80))
        #expect(chart?.kind == .line)
        #expect(chart?.points == [
            .init(label: String(repeating: "l", count: 24), value: 1234.5, valueText: "1,234.5"),
            .init(label: "Share", value: 42, valueText: "42%"),
            .init(label: "at 10:30", value: 7, valueText: "7"),
        ])
        #expect(Chart.parse(lines: ["type: column", "a: 1", "b: 2"])?.kind == .bars)
        #expect(Chart.parse(lines: ["title:", "a: 1", "b: 2"])?.title == nil)
        #expect(Chart.parse(lines: ["a: 123456789012345", "b: 2"])?.points.first?.valueText == "123456789012")
    }

    @Test func numbersTakeCommasAndSuffixes() {
        #expect(Chart.number("1,200") == 1200)
        #expect(Chart.number("2.5K") == 2500)
        #expect(Chart.number("$3m") == 3_000_000)
        #expect(Chart.number("1.2b") == 1_200_000_000)
        #expect(Chart.number("-4") == -4)
        #expect(Chart.number("45%") == 45)
        #expect(Chart.number("about 30 km") == nil)   // "30km": the m multiplies, "30k" is no number
        #expect(Chart.number("n/a") == nil)
        #expect(Chart.number("") == nil)
        #expect(Chart.number("1.2.3") == nil)
    }

    @Test func theScaleTopClearsTheLargestValue() {
        #expect(Chart.niceMaximum(0) == 1)
        #expect(Chart.niceMaximum(-3) == 1)
        #expect(Chart.niceMaximum(90) == 100)
        #expect(Chart.niceMaximum(100) == 120)
        #expect(Chart.niceMaximum(118) == 150)
        #expect(Chart.niceMaximum(1500) == 2000)
        #expect(Chart.niceMaximum(0.42) == 0.5)
        #expect(Chart.niceMaximum(95) == 100)
    }

    @Test func barsScaleAndColour() {
        let plain = Chart(points: [.init(label: "a", value: 50, valueText: "50"), .init(label: "b", value: 100, valueText: "100")])
        #expect(plain.barScaleMaximum == 100)
        #expect(!plain.hasHighlight)
        #expect(Chart(points: [.init(label: "a", value: 0, valueText: "0"), .init(label: "b", value: -2, valueText: "-2")]).barScaleMaximum == 1e-06)
        #expect(M.barWidth(available: 286, valueColumn: 36, value: 50, maximum: 100) == 125)
        #expect(M.barWidth(available: 286, valueColumn: 36, value: 0, maximum: 100) == 4)
        #expect(M.barWidth(available: 286, valueColumn: 36, value: -5, maximum: 100) == 4)
        #expect(M.columnWidth(widest: 31.2, fallback: 40, extra: 4, limit: 160) == 36)
        #expect(M.columnWidth(widest: nil, fallback: 40, extra: 4, limit: 160) == 44)
        #expect(M.columnWidth(widest: 500, fallback: 40, extra: 4, limit: 160) == 160)
        #expect(HomeSpaceReplyChartBars.labelWidth(Chart(points: [.init(label: String(repeating: "W", count: 24), value: 1, valueText: "1")])) == 160)
        #expect(HomeSpaceReplyChartBars.valueWidth(plain) <= 80)
    }

    @Test func theLineMarksItsHighlightsAndItsLastPoint() {
        let chart = Chart(kind: .line, points: [
            .init(label: "a", value: 1, valueText: "1"), .init(label: "b", value: 2, valueText: "2", isHighlighted: true),
            .init(label: "c", value: 3, valueText: "3"), .init(label: "d", value: 4, valueText: "4"),
        ])
        #expect(chart.emphasisedIndexes == [1, 3])
        #expect(Chart(kind: .line, points: Array(chart.points.prefix(1)) + [chart.points[2]]).emphasisedIndexes == [1])
    }

    @Test func theNumbersAreFixed() {
        #expect(M.sectionSpacing == 10 && M.horizontalPadding == 13 && M.verticalPadding == 12 && M.cornerRadius == 9 && M.headerSpacing == 2)
        #expect(M.titleSize == 13 && M.captionSize == 11.5 && M.accent == (0.25, 0.62, 1.0))
        #expect(M.barRowSpacing == 7 && M.barColumnSpacing == 9 && M.barRowHeight == 18 && M.barHeight == 14 && M.barCornerRadius == 4 && M.barValueSpacing == 6)
        #expect(M.barPlainOpacity == 0.85 && M.barDimmedOpacity == 0.35)
        #expect(M.lineHeight == 150 && M.lineWidth == 2.2 && M.areaTopOpacity == 0.28 && M.areaBottomOpacity == 0.02)
        #expect(M.pointSize == 22 && M.emphasisedPointSize == 52 && M.annotationSpacing == 4 && M.annotationSize == 11 && M.axisLabelSize == 10 && M.gridOpacity == 0.18)
    }

    @Test func bothKindsLayOut() {
        let points = (1...5).map { Chart.Point(label: "Item \($0)", value: Double($0 * 10), valueText: "\($0 * 10)", isHighlighted: $0 == 3) }
        for kind in [Chart.Kind.bars, .line] {
            let host = NSHostingView(rootView: HomeSpaceReplyChartView(chart: Chart(kind: kind, title: "T", caption: "c", points: points)).frame(width: 420))
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize.width == 420)
            #expect(host.fittingSize.height > 100)
        }
    }
}

@MainActor
@Suite struct ReplySourcesTests {
    typealias Source = HeyHelpiiMarkdownBlock.Source

    @Test func aSourcesHeadingOverLinksBecomesTheSourcesRow() {
        let blocks = HeyHelpiiMarkdownParser.parse("""
        The answer.

        ## Sources:
        - [Apple Support](https://support.apple.com/guide)
        - see https://www.example.org/page?x=1 for more
        - [ Trimmed ]( HTTPS://Example.com/a )
        """)
        #expect(blocks == [
            .paragraph("The answer."),
            .sources([
                Source(title: "Apple Support", url: "https://support.apple.com/guide"),
                Source(title: "", url: "https://www.example.org/page?x=1"),
                Source(title: "Trimmed", url: "HTTPS://Example.com/a"),
            ]),
        ])
    }

    @Test func theHeadingMustBeLevelTwoOrDeeperAndNamedSources() {
        let list = "\n- [A](https://a.example)"
        #expect(HeyHelpiiMarkdownParser.parse("# Sources" + list).first == .heading(level: 1, text: "Sources"))
        #expect(HeyHelpiiMarkdownParser.parse("### **Source**" + list) == [.sources([Source(title: "A", url: "https://a.example")])])
        #expect(HeyHelpiiMarkdownParser.parse("## References" + list).first == .heading(level: 2, text: "References"))
        #expect(HeyHelpiiReplyRichBlocks.isSourcesHeading("📚 SOURCES:"))
        #expect(!HeyHelpiiReplyRichBlocks.isSourcesHeading("My sources"))
    }

    @Test func oneItemThatIsNoLinkKeepsHeadingAndList() {
        #expect(HeyHelpiiMarkdownParser.parse("## Sources\n- [A](https://a.example)\n- a book") == [
            .heading(level: 2, text: "Sources"), .bullets(["[A](https://a.example)", "a book"]),
        ])
        #expect(HeyHelpiiMarkdownParser.parse("## Sources\n\ntext") == [.heading(level: 2, text: "Sources"), .paragraph("text")])
        #expect(HeyHelpiiMarkdownParser.parse("## Sources\n1. [A](https://a.example)") == [.heading(level: 2, text: "Sources"), .numbered(["[A](https://a.example)"])])
    }

    @Test func oneLinkIsReadAsALink() {
        #expect(HeyHelpiiReplyRichBlocks.source(fromBullet: "[Docs](http://docs.example/x)") == Source(title: "Docs", url: "http://docs.example/x"))
        #expect(HeyHelpiiReplyRichBlocks.source(fromBullet: "[Mail](mailto:a@b.example)") == nil)
        #expect(HeyHelpiiReplyRichBlocks.source(fromBullet: "[Local](/docs/page)") == nil)
        #expect(HeyHelpiiReplyRichBlocks.source(fromBullet: "[broken https://x.example/y rest") == Source(title: "", url: "https://x.example/y"))
        #expect(HeyHelpiiReplyRichBlocks.source(fromBullet: "Example — https://x.example/y.") == Source(title: "", url: "https://x.example/y."))
        #expect(HeyHelpiiReplyRichBlocks.source(fromBullet: "no link") == nil)
    }

    @Test func aChipShowsAShortTitleElseTheHost() {
        #expect(Source(title: " Apple Support ", url: "https://support.apple.com/x").chipTitle == "Apple Support")
        #expect(Source(title: "", url: "https://www.example.org/page").chipTitle == "example.org")
        #expect(Source(title: String(repeating: "t", count: 32), url: "https://a.example").chipTitle.count == 32)
        #expect(Source(title: String(repeating: "t", count: 33), url: "https://www.a.example/p").chipTitle == "a.example")
        #expect(Source(title: "", url: "not a url").chipTitle == "not a url")
    }

    @Test func theNumbersAreFixed() {
        typealias M = HomeSpaceReplySourcesMetrics
        #expect(M.headingSpacing == 7 && M.headingSize == 10 && M.headingTracking == 0.9 && M.chipSpacing == 6)
        #expect(M.chipInnerSpacing == 5 && M.chipHorizontalPadding == 9 && M.chipVerticalPadding == 5 && M.chipStrokeWidth == 1)
        #expect(M.iconSize == 13 && M.iconCornerRadius == 3 && M.fallbackIconSize == 10 && M.titleSize == 11.5 && M.titleOpacity == 0.88)
    }

    @Test func chipsWrapAndOpenTheirLink() {
        let sources = (1...8).map { Source(title: "Source number \($0)", url: "https://site\($0).example/page") }
        let host = NSHostingView(rootView: HomeSpaceReplySourcesView(sources: sources).frame(width: 360))
        host.layoutSubtreeIfNeeded()
        let oneRow = NSHostingView(rootView: HomeSpaceReplySourcesView(sources: Array(sources.prefix(1))).frame(width: 360))
        oneRow.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.height > oneRow.fittingSize.height + 20)
    }
}

/// `HomeSpaceMagicalAppearModifier`, its transition and where HeyHelpii uses it.
@MainActor
@Suite struct ReplyStreamingAppearTests {
    @Test func arrivingContentIsClearAndSmall() {
        #expect(HomeSpaceMagicalAppear.opacity(isArriving: true) == 0)
        #expect(HomeSpaceMagicalAppear.opacity(isArriving: false) == 1)
        #expect(HomeSpaceMagicalAppear.scale(isArriving: true) == 0.62)
        #expect(HomeSpaceMagicalAppear.scale(isArriving: false) == 1)
    }

    @Test func theLastBlockIsTheStreamingTailAndSettledProseMerges() {
        let blocks = HeyHelpiiMarkdownParser.parse("# Title\nfirst\n\nsecond\n\n```swift\nlet a = 1\n```\nthird\n\nfourth is arriving")
        let pieces = HeyHelpiiReplyView.streamingPieces(blocks)
        #expect(pieces.map(\.id) == ["run-0", "block-3", "run-4", "tail-5"])
        #expect(pieces.map(\.blocks.count) == [3, 1, 1, 1])
        #expect(pieces.map(\.isStreamingTail) == [false, false, false, true])
        #expect(pieces.map(\.arrivesWithFade) == [false, true, false, true])
    }

    @Test func aPartKeepsItsIdentityWhileItsTextGrows() {
        func ids(_ text: String) -> [String] { HeyHelpiiReplyView.streamingPieces(HeyHelpiiMarkdownParser.parse(text)).map(\.id) }
        #expect(ids("Hel") == ["tail-0"])
        #expect(ids("Hello there, this is") == ["tail-0"])
        // A second paragraph starts: the first settles into a run, the new one arrives as the tail.
        #expect(ids("Hello there.\n\nNext") == ["run-0", "tail-1"])
        #expect(ids("Hello there.\n\nNext one grows") == ["run-0", "tail-1"])
        #expect(ids("Hello there.\n\nNext one.\n\nThird") == ["run-0", "tail-2"])
        // A block that is not prose keeps one id whether it is the tail or settled.
        #expect(ids("Text\n\n```chart\na: 1\nb: 2\n```") == ["run-0", "block-1"])
        #expect(ids("Text\n\n```chart\na: 1\nb: 2\n```\nafter") == ["run-0", "block-1", "tail-2"])
        #expect(ids("") == [])
    }

    @Test func onlyALiveTurnsReplyStreams() {
        let turn = HeyHelpiiWindowTurn(id: "t1", date: Date(timeIntervalSince1970: 0), prompt: "hi", replySegments: ["hello"])
        let live = HeyHelpiiWindowThreadRows.build(stored: [turn], live: (UUID(), turn))
        let replies = live.filter { if case .reply = $0.kind { true } else { false } }
        #expect(replies.map { HeyHelpiiWindowThreadRows.isLiveRow(id: $0.id) } == [false, true])
    }

    @Test func aStreamingReplyLaysOutLikeASettledOne() {
        let text = "First paragraph.\n\n- [x] done\n- [ ] open\n\nLast paragraph still arriving"
        func height(streaming: Bool) -> CGFloat {
            let host = NSHostingView(rootView: HeyHelpiiReplyView(text: text, isStreaming: streaming, openURL: { _ in }).frame(width: 400))
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.height
        }
        #expect(abs(height(streaming: true) - height(streaming: false)) < 1)
    }
}

/// `HomeSpaceMessageBubble` and `HomeSpaceSentBubbleBackground`.
@MainActor
@Suite struct MessageBubbleTailTests {
    private func size(_ bubble: HomeSpaceMessageBubble) -> CGSize {
        let host = NSHostingView(rootView: bubble)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    @Test func aBubbleShowsItsTailUnlessToldOtherwiseAndTheTailAddsSevenPoints() {
        #expect(HomeSpaceMessageBubble(text: "Hi", isOutgoing: true).showsTail)
        let tailed = size(HomeSpaceMessageBubble(text: "Hi", isOutgoing: true))
        let plain = size(HomeSpaceMessageBubble(text: "Hi", isOutgoing: true, showsTail: false))
        #expect(abs(tailed.height - plain.height - 7) < 0.01)
        #expect(tailed.width == plain.width)
        let incoming = size(HomeSpaceMessageBubble(text: "Hi", isOutgoing: false))
        #expect(abs(incoming.height - tailed.height) < 0.01)
    }

    @Test func theNumbersAndColoursAreFixed() {
        #expect(HomeSpaceMessageBubble.cornerRadius == 17 && HomeSpaceMessageBubble.tailDrop == 7)
        #expect(HomeSpaceMessageBubble.sentStrokeHexes == ["#221898", "#626262"] && HomeSpaceMessageBubble.sentStrokeWidth == 1.3)
        #expect(HomeSpaceMessageBubble.sentStops.map(\.hex) == ["#EDF4FF", "#D6E7FF", "#A2C7FF", "#99CBF8", "#A2D2F7"])
        #expect(HomeSpaceMessageBubble.sentStops.map(\.location) == [0, 0.18, 0.5, 0.8, 1])
    }

    @Test func aLineLimitCutsALongMessage() {
        let long = String(repeating: "A long message that wraps. ", count: 12)
        let host = NSHostingView(rootView: HomeSpaceMessageBubble(text: long, isOutgoing: true, lineLimit: 2).frame(width: 240))
        host.layoutSubtreeIfNeeded()
        let full = NSHostingView(rootView: HomeSpaceMessageBubble(text: long, isOutgoing: true).frame(width: 240))
        full.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.height < full.fittingSize.height)
    }
}

@MainActor
@Suite struct TypingDotsTests {
    typealias Dots = TypingDotsLayerView

    @Test func threeEightPointDotsThirteenApart() {
        let view = Dots(frame: NSRect(x: 0, y: 0, width: 34, height: 8))
        view.layout()
        #expect(view.dots.count == 3)
        #expect(view.dots.map(\.bounds.size) == Array(repeating: CGSize(width: 8, height: 8), count: 3))
        #expect(view.dots.map(\.cornerRadius) == [4, 4, 4])
        #expect(view.dots.map(\.position) == [CGPoint(x: 4, y: 4), CGPoint(x: 17, y: 4), CGPoint(x: 30, y: 4)])
        // The last dot ends exactly at the 34 pt width the bubble gives the view.
        #expect(Dots.centreX(index: 2) + Dots.dotDiameter / 2 == 34)
    }

    @Test func theRippleKeepsItsShape() throws {
        for index in 0..<3 {
            let group = Dots.rippleAnimation(index: index)
            #expect(group.duration == 1.1)
            #expect(group.repeatCount == .infinity)
            #expect(group.isRemovedOnCompletion == false)
            #expect(abs(group.timeOffset - (-1.1 * Double(index) / 6)) < 1e-12)
            let parts = try #require(group.animations as? [CAKeyframeAnimation])
            #expect(parts.map(\.keyPath) == ["opacity", "transform.scale"])
            #expect(parts[0].values as? [Float] == [0.38, 1, 0.38])
            #expect(parts[1].values as? [Double] == [0.86, 1.08, 0.86])
            #expect(parts.allSatisfy { $0.keyTimes == [0, 0.5, 1] })
            var mine = [Float](repeating: 0, count: 2), reference = [Float](repeating: 0, count: 2)
            group.timingFunction?.getControlPoint(at: 2, values: &mine)
            CAMediaTimingFunction(name: .easeInEaseOut).getControlPoint(at: 2, values: &reference)
            #expect(mine == reference)
        }
    }

    @Test func theDotsRippleUntilMotionIsReduced() {
        let view = Dots(frame: NSRect(x: 0, y: 0, width: 34, height: 8))
        #expect(view.dots.allSatisfy { $0.animation(forKey: "ripple") != nil && $0.opacity == 0.38 })
        view.isStatic = true
        #expect(view.dots.allSatisfy { $0.animation(forKey: "ripple") == nil })
        #expect(view.dots.map(\.opacity) == [0.38, 0.75, 0.38])
        view.isStatic = false
        #expect(view.dots.allSatisfy { $0.animation(forKey: "ripple") != nil })
    }

    @Test func theDotsAreLightOnDarkAndDarkOnLight() throws {
        let view = Dots(frame: NSRect(x: 0, y: 0, width: 34, height: 8))
        view.appearance = NSAppearance(named: .darkAqua)
        view.viewDidChangeEffectiveAppearance()
        let dark = try #require(view.dots[0].backgroundColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.genericGray) })
        #expect(abs(dark.whiteComponent - 1) < 0.01 && abs(dark.alphaComponent - 0.72) < 0.01)
        view.appearance = NSAppearance(named: .aqua)
        view.viewDidChangeEffectiveAppearance()
        let light = try #require(view.dots[0].backgroundColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.genericGray) })
        #expect(abs(light.whiteComponent) < 0.01 && abs(light.alphaComponent - 0.42) < 0.01)
    }
}

/// `HomeSpaceScrollToBottomButton`'s sent ring and what triggers it in HeyHelpii.
@MainActor
@Suite struct SentRingTests {
    typealias Button = HomeSpaceScrollToBottomButton

    @Test func aSendWhileScrolledUpRingsTheButtonAndASendAtTheBottomFollows() {
        #expect(HeyHelpiiWindowTranscript.sendEffect(isAwayFromBottom: true) == .ringOnTheJumpButton)
        #expect(HeyHelpiiWindowTranscript.sendEffect(isAwayFromBottom: false) == .jumpToNewest)
    }

    @Test func theRingsNumbersAreFixed() {
        #expect(Button.ringSweepSeconds == 0.8 && Button.ringHoldMilliseconds == 600 && Button.ringFadeSeconds == 0.5)
        #expect(Button.breathResponse == 0.3 && Button.breathDamping == 0.55)
        #expect(Button.diameter == 34 && Button.rimOpacity == 0.16 && Button.hoverRimOpacity == 0.35)
    }

    @Test func theButtonSwellsForASentMessageMoreThanForAHover() {
        #expect(Button.scale(isBreathing: true, isHovered: false) == 1.12)
        #expect(Button.scale(isBreathing: true, isHovered: true) == 1.12)
        #expect(Button.scale(isBreathing: false, isHovered: true) == 1.06)
        #expect(Button.scale(isBreathing: false, isHovered: false) == 1)
    }

    @Test func theButtonKeepsItsSizeWithOrWithoutAPulse() {
        func size(_ pulse: UUID?) -> CGSize {
            let host = NSHostingView(rootView: Button(sentPulseID: pulse, action: {}))
            host.layoutSubtreeIfNeeded()
            return host.fittingSize
        }
        #expect(size(nil) == CGSize(width: 34, height: 34))
        #expect(size(UUID()) == CGSize(width: 34, height: 34))
    }
}
