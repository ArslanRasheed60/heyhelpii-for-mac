import AppKit
import Testing
@testable import ViewersKit

private func render(_ text: String) -> NSAttributedString {
    MarkdownViewerTextRenderer.render(MarkdownViewerParser.parse(text), baseDirectory: nil).attributedText
}

private func style(_ text: NSAttributedString, at index: Int = 0) -> NSParagraphStyle {
    text.attribute(.paragraphStyle, at: index, effectiveRange: nil) as! NSParagraphStyle
}

private func font(_ text: NSAttributedString, at index: Int = 0) -> NSFont {
    text.attribute(.font, at: index, effectiveRange: nil) as! NSFont
}

@Suite struct MarkdownRenderTests {
    @Test(arguments: [(1, 28.0, 18.0), (2, 22, 24), (3, 18, 18), (4, 16, 14), (6, 16, 14)] as [(Int, CGFloat, CGFloat)])
    func headingMetrics(level: Int, size: CGFloat, before: CGFloat) {
        let text = render(String(repeating: "#", count: level) + " H")
        #expect(font(text).pointSize == size)
        #expect(style(text).paragraphSpacingBefore == before)
        #expect(style(text).paragraphSpacing == 6)
    }

    @Test func paragraphMetrics() {
        let text = render("body")
        #expect(font(text).pointSize == 16)
        #expect(style(text).lineSpacing == 5.5)
        #expect(style(text).paragraphSpacingBefore == 7)
        #expect(style(text).paragraphSpacing == 7)
    }

    @Test func spacerGoesBetweenBlocksOnly() {
        let text = render("a\n\nb")
        #expect(text.string == "a\n\nb\n")
        #expect(font(text, at: 2).pointSize == 1)
        #expect(style(text, at: 2).maximumLineHeight == 1)
    }

    @Test func codeLinesAreSeparateBlocksWithRoomForTheButton() {
        let text = render("```\nx\ny\n```")
        let first = style(text, at: 0)
        let last = style(text, at: 2)
        #expect(font(text).pointSize == 13)
        #expect(first.lineSpacing == 3.5)
        #expect(first.paragraphSpacingBefore == 8)
        #expect(first.paragraphSpacing == 0)
        #expect(last.paragraphSpacing == 8)
        let top = first.textBlocks[0]
        let bottom = last.textBlocks[0]
        #expect(top !== bottom)
        #expect(top.width(for: .padding, edge: .maxX) == 46)
        #expect(bottom.width(for: .padding, edge: .maxX) == 16)
        #expect(top.width(for: .padding, edge: .minY) == 12)
        #expect(bottom.width(for: .padding, edge: .maxY) == 12)
        let copy = text.attribute(.markdownViewerCopyBlock, at: 2, effectiveRange: nil) as? MarkdownViewerCopyBlock
        #expect(copy?.text == "x\ny")
    }

    @Test func quotePaddingAndCalloutDifference() throws {
        let plain = render("> quoted")
        let plate = try #require(style(plain).textBlocks.first as? MarkdownViewerQuotePlateBlock)
        #expect(plate.width(for: .padding, edge: .minX) == 24)
        #expect(plate.width(for: .padding, edge: .maxX) == 42)
        #expect(plate.width(for: .margin, edge: .minY) == 4)
        #expect((plain.attribute(.markdownViewerCopyBlock, at: 0, effectiveRange: nil) as? MarkdownViewerCopyBlock)?.text == "quoted")

        let callout = render("> **Note** · hi")
        let calloutPlate = try #require(style(callout).textBlocks.first)
        #expect(calloutPlate.width(for: .padding, edge: .maxX) == 12)
        #expect(callout.attribute(.markdownViewerCopyBlock, at: 0, effectiveRange: nil) == nil)
    }

    @Test func plateGeometryExample() {
        let geometry = MarkdownViewerQuotePlateGeometry(
            frame: CGRect(x: 10, y: 20, width: 200, height: 100), marginTop: 4, marginBottom: 4, topPadding: 10
        )
        #expect(geometry.plate == CGRect(x: 10.5, y: 24.5, width: 199, height: 91))
        #expect(geometry.accentBar == CGRect(x: 22.5, y: 34.5, width: 2, height: 71))
        let tiny = MarkdownViewerQuotePlateGeometry(
            frame: CGRect(x: 0, y: 0, width: 100, height: 28), marginTop: 4, marginBottom: 4, topPadding: 10
        )
        #expect(tiny.accentBar == nil)
    }

    @Test func listIndentsAndSpacing() {
        let text = render("- a\n  - b")
        let first = style(text, at: 0)
        #expect(first.firstLineHeadIndent == 0)
        #expect(first.headIndent == 24)
        #expect(first.paragraphSpacingBefore == 7)
        #expect(first.paragraphSpacing == 5)
        #expect(first.tabStops.first?.location == 24)
        let secondStart = (text.string as NSString).range(of: "◦").location
        let second = style(text, at: secondStart)
        #expect(second.firstLineHeadIndent == 22)
        #expect(second.headIndent == 46)
        #expect(second.paragraphSpacing == 12)
    }

    @Test func markers() {
        #expect(MarkdownViewerTextRenderer.marker(for: .init(indentLevel: 0, checkboxState: true, inlineMarkdown: "")).string == "☑")
        #expect(MarkdownViewerTextRenderer.marker(for: .init(indentLevel: 0, checkboxState: false, inlineMarkdown: "")).string == "☐")
        #expect(MarkdownViewerTextRenderer.marker(for: .init(indentLevel: 0, ordinalLabel: "2.", inlineMarkdown: "")).string == "2.")
        #expect(MarkdownViewerTextRenderer.marker(for: .init(indentLevel: 0, inlineMarkdown: "")).string == "•")
        #expect(MarkdownViewerTextRenderer.marker(for: .init(indentLevel: 1, inlineMarkdown: "")).string == "◦")
    }

    @Test func tablePadsRowsAndGivesPlainText() throws {
        let content = try #require(MarkdownViewerTableContent(headers: ["a"], rows: [["1", "2"]]))
        #expect(content.headers == ["a", ""])
        #expect(content.plainText == "a\t\n1\t2")
        #expect(MarkdownViewerTableContent(headers: [], rows: []) == nil)
    }

    @Test func selectionCopyExpandsTables() {
        let text = render("before\n\n| a | b |\n|--|--|\n| 1 | 2 |")
        let whole = NSRange(location: 0, length: text.length)
        let plain = MarkdownViewerSelectableTextView.plainText(of: text, in: whole)
        #expect(plain.contains("a\tb\n1\t2"))
        #expect(!plain.contains("\u{FFFC}"))
    }

    @Test func imageScaleRule() {
        #expect(MarkdownViewerTextRenderer.displayedImageSize(for: CGSize(width: 100, height: 50)) == CGSize(width: 100, height: 50))
        #expect(MarkdownViewerTextRenderer.displayedImageSize(for: CGSize(width: 1320, height: 100)) == CGSize(width: 660, height: 50))
        #expect(MarkdownViewerTextRenderer.displayedImageSize(for: CGSize(width: 100, height: 720)) == CGSize(width: 50, height: 360))
    }

    @Test func remoteImagesAreQueuedAndFallBack() {
        let result = MarkdownViewerTextRenderer.render(
            MarkdownViewerParser.parse("![](https://example.com/a.png)\n\n![cat](https://example.com/b.png)"),
            baseDirectory: nil
        )
        #expect(result.remoteImageSourcesToLoad == ["https://example.com/a.png", "https://example.com/b.png"])
        #expect(result.attributedText.string.contains("🖼 Loading image…"))
        #expect(result.attributedText.string.contains("🖼 cat"))
    }

    @Test func localPathResolution() {
        let base = URL(fileURLWithPath: "/tmp/docs")
        #expect(MarkdownViewerTextRenderer.localImagePath(source: "a.png", baseDirectory: base) == "/tmp/docs/a.png")
        #expect(MarkdownViewerTextRenderer.localImagePath(source: "/x/a.png", baseDirectory: base) == "/x/a.png")
        #expect(MarkdownViewerTextRenderer.localImagePath(source: "file:///x/a%20b.png", baseDirectory: base) == "/x/a b.png")
    }

    @Test func inlineStyling() {
        func run(_ markdown: String) -> NSAttributedString {
            MarkdownViewerTextRenderer.inline(markdown, size: 16, weight: .regular, color: .black)
        }
        #expect(run("`c`").attribute(.backgroundColor, at: 0, effectiveRange: nil) != nil)
        #expect(font(run("`c`")).pointSize == 14)
        #expect(font(run("`c`")).isFixedPitch)
        #expect(font(run("*i*")).fontDescriptor.symbolicTraits.contains(.italic))
        #expect(run("~~s~~").attribute(.strikethroughStyle, at: 0, effectiveRange: nil) as? Int == 1)
        let link = run("[l](https://example.com)")
        #expect(link.attribute(.link, at: 0, effectiveRange: nil) != nil)
        #expect(link.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int == 1)
        #expect(run("x ![a](https://e.com/i.png)").attribute(.link, at: 2, effectiveRange: nil) != nil)
    }

    @Test func inlineScale() {
        let source = render("# Big\n\n- item")
        #expect(source.string.hasSuffix("\n"))
        let scaled = MarkdownViewerTextRenderer.scaled(source, by: 0.875)
        #expect(!scaled.string.hasSuffix("\n"))
        #expect(font(scaled).pointSize == CGFloat(24)) // 24.5 ties to even
        let spacerIndex = (scaled.string as NSString).range(of: "\n").location + 1
        #expect(font(scaled, at: spacerIndex).pointSize == 1) // 1 pt spacers stay
        let listStart = (scaled.string as NSString).range(of: "•").location
        #expect(style(scaled, at: listStart).headIndent == 21)
        #expect(style(scaled, at: listStart).tabStops.first?.location == 21)
    }

    @Test func pageInsetRule() {
        #expect(MarkdownViewerPageLayout.horizontalInset(forWidth: 500) == 36)
        #expect(MarkdownViewerPageLayout.horizontalInset(forWidth: 1000) == 170)
    }

    @Test func copyButtonFrameExample() {
        let frame = MarkdownViewerCopyBlockButton.frame(
            originX: 36, originY: 52,
            lineFragment: CGRect(x: 0, y: 100, width: 500, height: 20),
            blockRightPadding: 46, blockTopPadding: 12, containerWidth: 660
        )
        #expect(frame == CGRect(x: 36 + 546 - 28, y: 52 + 88 + 6, width: 22, height: 22))
        let capped = MarkdownViewerCopyBlockButton.frame(
            originX: 0, originY: 0,
            lineFragment: CGRect(x: 0, y: 0, width: 700, height: 20),
            blockRightPadding: 46, blockTopPadding: 0, containerWidth: 660
        )
        #expect(capped.minX == CGFloat(632))
    }

    @Test func copyButtonAlphas() {
        #expect(MarkdownViewerCopyBlockButton.tintAlpha(isHoveredOrCopied: false, isDark: true) == 0.5)
        #expect(MarkdownViewerCopyBlockButton.tintAlpha(isHoveredOrCopied: true, isDark: false) == 0.8)
        #expect(MarkdownViewerCopyBlockButton.tintAlpha(isHoveredOrCopied: true, isDark: true) == 0.95)
        #expect(MarkdownViewerCopyBlockButton.backgroundAlpha(isHovered: true, isDark: false) == 0.07)
        #expect(MarkdownViewerCopyBlockButton.backgroundAlpha(isHovered: true, isDark: true) == 0.1)
        #expect(MarkdownViewerCopyBlockButton.backgroundAlpha(isHovered: false, isDark: true) == 0)
    }

    @Test func heightCacheClearsPastSixteen() {
        var cache = MarkdownViewerInlineHeightCache()
        cache.store(10, forWidth: 100.4)
        #expect(cache.height(forWidth: 100) == 10)
        for width in 0..<16 { cache.store(1, forWidth: CGFloat(200 + width)) }
        #expect(cache.count == 17)
        cache.store(2, forWidth: 500)
        #expect(cache.count == 1)
    }

    @Test func renderCacheKeyUsesUnitSeparator() {
        #expect(MarkdownViewerInlineRenderCache.key(markdown: "m", baseDirectory: URL(fileURLWithPath: "/b")) == "m\u{1F}/b")
    }
}

@Suite @MainActor struct MarkdownViewTests {
    @Test func offscreenPageLaysOutEmbeddedViews() {
        let view = MarkdownViewerSelectableTextView()
        view.configureForPage()
        view.frame = NSRect(x: 0, y: 0, width: 1000, height: 800)
        view.setDocument(render("intro\n\n```\ncode\n```\n\n| a | b |\n|--|--|\n| 1 | 2 |\n\n> q"))
        #expect(view.textContainerInset.width == 170)
        #expect(view.textContainerInset.height == 52)
        let buttons = view.subviews.compactMap { $0 as? MarkdownViewerCopyBlockButton }
        #expect(buttons.map(\.copyText).sorted() == ["code", "q"])
        #expect(buttons.allSatisfy { $0.frame.size == CGSize(width: 22, height: 22) && $0.frame.minY > 0 })
        let tables = view.subviews.compactMap { $0 as? MarkdownViewerTableScrollView }
        #expect(tables.count == 1)
        #expect(tables[0].frame.width > 0 && tables[0].frame.height > 2)
    }

    @Test func rebuildingRemovesOldEmbeddedViews() {
        let view = MarkdownViewerSelectableTextView()
        view.configureForPage()
        view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        view.setDocument(render("```\na\n```"))
        view.setDocument(render("plain"))
        #expect(view.subviews.compactMap { $0 as? MarkdownViewerCopyBlockButton }.isEmpty)
    }

    @Test func emptySelectionCopyCallsWholeDocumentHandler() {
        let view = MarkdownViewerSelectableTextView()
        var calls = 0
        view.onCopyWholeDocumentWhenNothingSelected = { calls += 1 }
        view.setDocument(render("abc"))
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.copy(nil)
        #expect(calls == 1)
    }

    @Test func copyButtonWritesAndResetsLater() {
        let button = MarkdownViewerCopyBlockButton(copyText: "hello")
        let board = NSPasteboard(name: NSPasteboard.Name("ViewersKitTests-\(UUID())"))
        var copied = 0
        button.onCopied = { copied += 1 }
        button.performCopy(pasteboard: board)
        #expect(board.string(forType: .string) == "hello")
        #expect(button.didCopy)
        #expect(copied == 1)
        board.releaseGlobally()
    }

    @Test func inlineMeasureIsPositiveAndGrowsWhenNarrower() {
        let view = MarkdownViewerSelectableTextView()
        view.configureForInline()
        view.setDocument(MarkdownViewerTextRenderer.scaled(render(String(repeating: "word ", count: 80)), by: 0.875))
        let wide = MarkdownViewerInlineMeasure.height(of: view, width: 800)
        let narrow = MarkdownViewerInlineMeasure.height(of: view, width: 200)
        #expect(wide > 0)
        #expect(narrow > wide)
    }

    @Test func viewCacheEvictsOldestAboveThree() {
        let cache = HomeSpaceNativeDocumentViewCache()
        for key in ["a", "b", "c", "d"] { cache.store(NSView(), forKey: key, revision: nil) }
        #expect(cache.keysOldestFirst == ["b", "c", "d"])
        #expect(cache.view(forKey: "a", revision: nil) == nil)
        _ = cache.view(forKey: "b", revision: nil)
        cache.store(NSView(), forKey: "e", revision: nil)
        #expect(cache.keysOldestFirst == ["d", "b", "e"])
    }

    @Test func viewCacheChecksRevision() {
        let cache = HomeSpaceNativeDocumentViewCache()
        cache.store(NSView(), forKey: "k", revision: "1")
        #expect(cache.view(forKey: "k", revision: "2") == nil)
        #expect(cache.view(forKey: "k", revision: "1") != nil)
    }
}

@Suite struct TableLayoutTests {
    @Test func naturalWidthsClampAndAddPadding() {
        #expect(HomeSpaceCoworkTableLayout.columnWidths(measuredWidths: [10, 200, 500], availableWidth: 0) == [120, 224, 360])
    }

    @Test func fitsWithoutShrinking() {
        #expect(HomeSpaceCoworkTableLayout.columnWidths(measuredWidths: [10, 10], availableWidth: 1000) == [120, 120])
    }

    @Test func scrollsWhenEvenTheMinimumDoesNotFit() {
        #expect(HomeSpaceCoworkTableLayout.columnWidths(measuredWidths: [300, 300], availableWidth: 200) == [324, 324])
    }

    @Test func shrinkingFillsTheAvailableWidth() {
        let widths = HomeSpaceCoworkTableLayout.columnWidths(measuredWidths: [10, 300, 300], availableWidth: 500)
        #expect(widths[0] == 120)
        #expect(abs(widths[1] - 190) < 0.01)
        #expect(abs(widths.reduce(0, +) - 500) < 0.01)
    }

    @Test func measureTextDropsMarkers() {
        #expect(HomeSpaceCoworkTableLayout.measurableText("**a** `b` _c_") == "a b c")
    }

    @Test func litRows() {
        #expect(HomeSpaceCoworkTableLayout.isLitRow([" ✓ done", "x"]))
        #expect(!HomeSpaceCoworkTableLayout.isLitRow(["done ✓"]))
    }

    @Test func axisLock() {
        var gesture = MarkdownViewerTableScrollGesture()
        #expect(gesture.update(phase: .began, deltaX: 0, deltaY: 0) == nil)
        #expect(gesture.update(phase: .changed, deltaX: 2, deltaY: 2) == .horizontal)
        #expect(gesture.update(phase: .changed, deltaX: 0, deltaY: 9) == .horizontal)
        #expect(gesture.update(phase: .ended, deltaX: 0, deltaY: 0) == .horizontal)
        #expect(gesture.gestureAxis == nil)
        #expect(gesture.update(phase: .changed, deltaX: 1, deltaY: 3) == .vertical)
    }
}
