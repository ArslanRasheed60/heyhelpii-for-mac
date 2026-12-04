import Testing
@testable import ViewersKit

private func kinds(_ text: String) -> [MarkdownViewerBlock.Kind] { MarkdownViewerParser.parse(text).map(\.kind) }

@Suite struct MarkdownParserTests {
    @Test func paragraphBufferJoinsBySpaceAndBlankFlushes() {
        #expect(kinds("one\ntwo\n\nthree") == [.paragraph(inlineMarkdown: "one two"), .paragraph(inlineMarkdown: "three")])
    }

    @Test func fencesUseTheSameThreeCharacterMarker() {
        #expect(kinds("```swift\nlet a\n~~~\n```") == [.codeBlock(language: "swift", code: "let a\n~~~")])
        #expect(kinds("~~~\nx\n~~~") == [.codeBlock(language: nil, code: "x")])
    }

    @Test func unterminatedFenceTakesTheRest() {
        #expect(kinds("```\na\nb") == [.codeBlock(language: nil, code: "a\nb")])
    }

    @Test func setextOnlyAfterABuffer() {
        #expect(kinds("Title\n==") == [.heading(level: 1, inlineMarkdown: "Title")])
        #expect(kinds("Title\n--") == [.heading(level: 2, inlineMarkdown: "Title")])
        #expect(kinds("---") == [.horizontalRule])
        #expect(kinds("==") == [.paragraph(inlineMarkdown: "==")])
    }

    @Test func atxLimits() {
        #expect(kinds("###### six") == [.heading(level: 6, inlineMarkdown: "six")])
        #expect(kinds("####### seven") == [.paragraph(inlineMarkdown: "####### seven")])
        #expect(kinds("#nospace") == [.paragraph(inlineMarkdown: "#nospace")])
        #expect(kinds("## closed ##") == [.heading(level: 2, inlineMarkdown: "closed")])
        #expect(kinds("#") == [.heading(level: 1, inlineMarkdown: "")])
    }

    @Test func rulesIgnoreSpaces() {
        #expect(kinds("* * *") == [.horizontalRule])
        #expect(kinds("___") == [.horizontalRule])
        #expect(kinds("-*-") != [.horizontalRule])
    }

    @Test func quotesRecurse() {
        #expect(kinds("> # H\n>body") == [.blockquote(childBlocks: [
            .init(kind: .heading(level: 1, inlineMarkdown: "H")),
            .init(kind: .paragraph(inlineMarkdown: "body")),
        ])])
    }

    @Test func tableNeedsASeparatorAndEndsAtBlankOrNoPipe() {
        #expect(kinds("| a | b |\n|---|:-:|\n| 1 | 2 |\n3 | 4\nend") == [
            .table(headerCells: ["a", "b"], rows: [["1", "2"], ["3", "4"]]),
            .paragraph(inlineMarkdown: "end"),
        ])
        #expect(kinds("a | b\nc | d") == [.paragraph(inlineMarkdown: "a | b c | d")])
    }

    @Test func separatorRule() {
        #expect(MarkdownViewerParser.isTableSeparator("|---|"))
        #expect(MarkdownViewerParser.isTableSeparator(":--"))
        #expect(!MarkdownViewerParser.isTableSeparator("---"))
        #expect(!MarkdownViewerParser.isTableSeparator("|-x-|"))
    }

    @Test func listMarkersIndentAndCheckboxes() {
        let item = MarkdownViewerParser.listItem
        #expect(item("- a") == .init(indentLevel: 0, inlineMarkdown: "a"))
        #expect(item("  * a")?.indentLevel == 1)
        #expect(item("\t+ a")?.indentLevel == 2)
        #expect(item("                  - a")?.indentLevel == 5) // capped
        #expect(item("3) a") == .init(indentLevel: 0, ordinalLabel: "3.", inlineMarkdown: "a")) // always a dot
        #expect(item("12. a")?.ordinalLabel == "12.")
        #expect(item("- [ ] a")?.checkboxState == false)
        #expect(item("- [X] a")?.checkboxState == true)
        #expect(item("-a") == nil)
        #expect(item("1.a") == nil)
    }

    @Test func listBlankAndContinuationRules() {
        #expect(kinds("- a\n  more\n\n- b\n\nafter") == [
            .list(items: [
                .init(indentLevel: 0, inlineMarkdown: "a more"),
                .init(indentLevel: 0, inlineMarkdown: "b"),
            ]),
            .paragraph(inlineMarkdown: "after"),
        ])
    }

    @Test func wholeLineImage() {
        #expect(kinds("![alt](a/b.png)") == [.image(alternateText: "alt", source: "a/b.png")])
        #expect(kinds("![alt]( a.png \"title\" )") == [.image(alternateText: "alt", source: "a.png")])
        #expect(kinds("text ![a](b.png)") == [.paragraph(inlineMarkdown: "text ![a](b.png)")])
    }

    @Test func calloutPrefixes() {
        func callout(_ text: String) -> Bool {
            MarkdownViewerParser.isCallout([.init(kind: .paragraph(inlineMarkdown: text))])
        }
        #expect(callout("**Note** · hello"))
        #expect(callout("**CAUTION** · x"))
        #expect(!callout("**Note** hello"))
        #expect(!MarkdownViewerParser.isCallout([.init(kind: .horizontalRule)]))
    }

    @Test func equalityIgnoresIdentifiers() {
        #expect(MarkdownViewerParser.parse("a") == MarkdownViewerParser.parse("a"))
    }
}
