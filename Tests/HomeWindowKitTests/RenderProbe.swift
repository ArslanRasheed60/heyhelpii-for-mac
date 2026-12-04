import AppKit
import HelpiiDesign
import SwiftUI
import Testing
@testable import HomeWindowKit
import ViewersKit

/// Writes pictures of views for a look by eye. Runs only when `HEYHELPII_RENDER_DIR` names a folder; no window is shown.
@MainActor
enum RenderProbe {
    nonisolated static var folder: URL? {
        ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func write(_ name: String, width: CGFloat, dark: Bool, @ViewBuilder _ content: () -> some View) {
        guard let folder else { return }
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        let background = HomeSpaceWindowTheme.Token.mainCardSurface.color
        let host = NSHostingView(rootView: content().padding(16).frame(width: width).background(background).environment(\.colorScheme, dark ? .dark : .light))
        host.appearance = appearance
        host.frame = NSRect(origin: .zero, size: NSSize(width: width, height: host.fittingSize.height))
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }
}

@MainActor
@Suite struct RenderProbeTests {
    /// A Helpii's suggested first requests over the composer.
    @Test(.enabled(if: RenderProbe.folder != nil)) func helpiiFirstAsks() {
        let asks = HeyHelpiiWindowFirstAsks.visible(["Compare the prices of my three biggest rivals", "Tell me who leads my market and how",
                                                     "Write a one-page summary of this company"])
        for dark in [true, false] {
            RenderProbe.write("helpii-first-asks", width: 520, dark: dark) { HeyHelpiiWindowFirstAsksList(asks: asks) { _ in }.padding(.vertical, 16) }
        }
    }

    /// A Helpii's header with the apps it has used.
    @Test(.enabled(if: RenderProbe.folder != nil)) func helpiiHeaderApps() {
        for dark in [true, false] {
            RenderProbe.write("helpii-header-apps", width: 420, dark: dark) {
                HeyHelpiiWindowColumnHeader(key: "helpii:ada", title: "Ada", subtitle: "Assistant", symbolName: "sparkles",
                                            dataSourceNames: ["Gmail", "Slack"], sidebarShown: true)
            }
        }
    }

    /// The latest turn's file changes.
    @Test(.enabled(if: RenderProbe.folder != nil)) func fileChanges() {
        let changes = [
            HeyHelpiiWindowFileChange(path: "/w/report.md", label: "Created", isDeleted: false),
            HeyHelpiiWindowFileChange(path: "/w/data.csv", label: "Changed", isDeleted: false),
            HeyHelpiiWindowFileChange(path: "/w/draft-old.txt", label: "Deleted", isDeleted: true),
        ]
        for dark in [true, false] {
            RenderProbe.write("file-changes", width: 420, dark: dark) { HeyHelpiiWindowFileChangeList(changes: changes) { _ in } }
        }
    }

    /// The thumbs-up under an acknowledged message.
    @Test(.enabled(if: RenderProbe.folder != nil)) func steerTapback() {
        for dark in [true, false] {
            RenderProbe.write("steer-tapback", width: 420, dark: dark) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) { Spacer(minLength: 60); HomeSpaceMessageBubble(text: "Use blue for the charts please", isOutgoing: true) }.padding(.vertical, 6)
                    HeyHelpiiWindowTapbackBadge()
                }
            }
        }
    }

    /// A job's header with its kind before the subtitle.
    @Test(.enabled(if: RenderProbe.folder != nil)) func jobHeaderKind() {
        for dark in [true, false] {
            RenderProbe.write("job-header-kind", width: 420, dark: dark) {
                VStack(spacing: 0) {
                    HeyHelpiiWindowColumnHeader(key: "job:1", title: "Quarterly review", subtitle: "Done 2 min ago", symbolName: "checklist",
                                                kindSymbolName: "rectangle.on.rectangle.angled.fill", sidebarShown: true)
                    HeyHelpiiWindowColumnHeader(key: "job:2", title: "Reply to Sam", subtitle: "Working on it", symbolName: "checklist",
                                                kindSymbolName: "paperplane.fill", sidebarShown: true)
                }
            }
        }
    }

    @Test(.enabled(if: RenderProbe.folder != nil)) func replyBlocks() {
        let text = """
        Here is the plan.

        > [!NOTE] This keeps your **old files**; see [the guide](https://example.com).

        > [!TIP] Hold Control and Option to talk.

        > [!IMPORTANT] Restart the app afterwards.

        > [!WARNING] Back up first. It can take a few minutes on a slow disk, and the Mac may feel sluggish meanwhile.

        > [!CAUTION] This cannot be undone.

        > an ordinary quote

        - [x] Renew the passport
        - [ ] Book the flights to **Lahore**, the early one if it is under budget, otherwise the evening one
        - [X] Pack light
        """
        for dark in [true, false] {
            RenderProbe.write("reply-blocks", width: 520, dark: dark) { HeyHelpiiReplyView(text: text, openURL: { _ in }) }
        }
    }

    @Test(.enabled(if: RenderProbe.folder != nil)) func replyCharts() {
        let text = """
        Here are the numbers.

        ```chart
        title: Monthly sales
        unit: thousands of rupees
        Jan: 120
        Feb: 180
        March (launch): 310 *
        Apr: 95
        ```

        ```chart
        title: Visitors per day
        caption: last week
        type: line
        Mon: 1.2k
        Tue: 1.5k
        Wed: 2.9k *
        Thu: 2.1k
        Fri: 2.4k
        ```

        ```chart
        Plain: 4
        Bars: 9
        Here: 6
        ```
        """
        for dark in [true, false] {
            RenderProbe.write("reply-charts", width: 520, dark: dark) { HeyHelpiiReplyView(text: text, openURL: { _ in }) }
        }
    }

    @Test(.enabled(if: RenderProbe.folder != nil)) func replySources() {
        let store = HelpiiSiteIconStore()
        let icon = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            NSColor.systemOrange.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        store.setIcon(icon, forHost: "support.apple.com")
        let sources: [HeyHelpiiMarkdownBlock.Source] = [
            .init(title: "Apple Support", url: "https://support.apple.com/guide"), .init(title: "", url: "https://www.example.org/page"),
            .init(title: "A title that is far too long to show on a small chip", url: "https://www.wikipedia.org/wiki/Mac"),
            .init(title: "The Verge", url: "https://www.theverge.com/x"), .init(title: "MDN", url: "https://developer.mozilla.org"),
            .init(title: "Stack Overflow", url: "https://stackoverflow.com/q/1"),
        ]
        for dark in [true, false] {
            RenderProbe.write("reply-sources", width: 520, dark: dark) { HomeSpaceReplySourcesView(sources: sources, iconStore: store) }
        }
    }

    @Test(.enabled(if: RenderProbe.folder != nil)) func messageBubbles() {
        for dark in [true, false] {
            RenderProbe.write("bubbles", width: 420, dark: dark) {
                VStack(alignment: .trailing, spacing: 10) {
                    HomeSpaceMessageBubble(text: "Hi", isOutgoing: true)
                    HomeSpaceMessageBubble(text: "Can you find me the best budget microphone for recording videos at home, under 15,000 rupees?", isOutgoing: true)
                    HomeSpaceMessageBubble(text: "No tail on this one", isOutgoing: true, showsTail: false)
                    HStack { HomeSpaceMessageBubble(text: "An incoming bubble with a tail", isOutgoing: false); Spacer() }
                }
            }
        }
    }

    @Test(.enabled(if: RenderProbe.folder != nil)) func headerTooltip() {
        for dark in [true, false] {
            RenderProbe.write("header-tooltip", width: 240, dark: dark) {
                HStack { Spacer(); HomeSpacePreviewHeaderTooltip(text: "Close (esc)") }.frame(height: 40)
            }
        }
    }

    @Test(.enabled(if: RenderProbe.folder != nil)) func sidebarRows() {
        func entry(_ name: String, _ state: HelpiiStickyHeaderState, routine: Bool = false) -> HeyHelpiiWindowSidebarEntry {
            HeyHelpiiWindowSidebarEntry(key: "job:\(name)", name: name, state: state, recency: .init(isActive: false, date: .distantPast), stock: .mint, symbolName: "checklist", isRoutineMessage: routine)
        }
        for dark in [true, false] {
            RenderProbe.write("sidebar-rows", width: 244, dark: dark) {
                VStack(spacing: 2) {
                    ForEach([entry("Research mics", .working), entry("Book flights", .needsYou), entry("Fix the build", .failed), entry("Morning digest", .new, routine: true), entry("Old job", .done)]) { item in
                        HeyHelpiiWindowSidebarRow(entry: item, isSelected: item.name == "Book flights", select: {})
                    }
                }
            }
        }
    }
}

/// The window's reply row is the inline markdown document, in its 0.9 leading column.
@MainActor
@Suite struct InlineReplyRowTests {
    @Test func aReplyRowDrawsTheInlineDocument() {
        let text = """
        ## The plan

        1. Renew the **passport**
        2. Book the flights, see [the guide](https://example.com)

        ```swift
        let trip = Trip(to: "Lahore")
        ```

        | Day | Task |
        | --- | --- |
        | Mon | Pack |
        """
        let row = HeyHelpiiWindowLeadingFractionLayout(fraction: 0.9) {
            ViewersKit.MarkdownViewerInlineDocument(markdown: text, baseDirectoryURL: nil, remoteImageLoader: nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        let host = NSHostingView(rootView: row.frame(width: 520))
        host.frame = NSRect(x: 0, y: 0, width: 520, height: 600)
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.height > 60)
        for dark in [true, false] {
            RenderProbe.write("inline-reply-row", width: 560, dark: dark) { row }
        }
    }
}

/// The cowork markdown parser drops citation markers before it reads lines.
@Suite struct CoworkParserCitationTests {
    @Test func citationMarkersAreGoneBeforeParsing() {
        let blocks = HeyHelpiiMarkdownParser.parse("Rates fell \u{E200}cite\u{E202}turn0search0\u{E201}.")
        #expect(blocks == [.paragraph("Rates fell.")])
    }
}
