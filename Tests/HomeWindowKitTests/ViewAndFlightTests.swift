import AppKit
import HelpiiDesign
import PDFKit
import SwiftUI
import Testing
@testable import HomeWindowKit

@MainActor
final class StubActions: HeyHelpiiWindowActions {
    var sent: [HeyHelpiiWindowSendPlan] = []
    func send(_ plan: HeyHelpiiWindowSendPlan, key: String) { sent.append(plan) }
    func openFile(path: String) {}
    func revealFile(path: String) {}
    func openExternalURL(_ url: URL) {}
    func moveToEarlier(key: String) {}
    func openAccount() {}
    func pickFiles(completion: @escaping ([String]) -> Void) {}
}

@MainActor
private func fitting<V: View>(_ view: V) -> CGSize {
    _ = NSApplication.shared
    return NSHostingView(rootView: view).fittingSize
}

@MainActor @Test func chromeSizes() {
    #expect(fitting(HeyHelpiiWindowHeaderButton(systemImageName: "sidebar.left", help: "x", action: {})) == CGSize(width: 26, height: 24))
    // Three 12 pt buttons, each with padding 4, spacing 0.
    #expect(fitting(HeyHelpiiWindowTrafficLights(isFullScreen: false, close: {}, miniaturize: {}, toggleFullScreen: {})) == CGSize(width: 60, height: 20))
    #expect(fitting(HeyHelpiiWindowBackChip(action: {})).height == 24)
    #expect(fitting(NotchExpandToWindowButton(diameter: 28, action: {})) == CGSize(width: 28, height: 28))
    #expect(fitting(HomeSpaceScrollToBottomButton(action: {})) == CGSize(width: 34, height: 34))
    #expect(fitting(HomeSpacePreviewHeaderButton(systemImageName: "folder", help: "x", action: {})) == CGSize(width: 28, height: 28))
}

@MainActor @Test func rowAndHeaderHeights() {
    let entry = HeyHelpiiWindowSidebarEntry.main()
    let row = HeyHelpiiWindowSidebarRow(entry: entry, isSelected: true, select: {}, moveToEarlier: nil).frame(width: 228)
    #expect(fitting(row).height == 38)
    let header = HeyHelpiiWindowColumnHeader(key: "heyhelpii:main", title: "HeyHelpii", subtitle: "Your chat", symbolName: "bubble.left", glyph: nil, sidebarShown: true).frame(width: 500)
    #expect(fitting(header).height == 38)
    #expect(fitting(HeyHelpiiWindowSettingsHeader(titleLeading: 16).frame(width: 500)).height == 38)
    #expect(fitting(HelpiiStickyFileCard(entry: "/tmp/nothing-here.txt", isHovered: false, open: {})) == CGSize(width: 138, height: 166))
}

@Test func mainRowEntryIsExact() {
    let main = HeyHelpiiWindowSidebarEntry.main(state: .working)
    #expect(main.stock == .sky && main.glyph == .heyHelpii && main.recency.isActive)
    #expect(main.state.sidebarTag == "working")
    #expect(HeyHelpiiWindowSidebarEntry.main().state == .idle)
}

/// Rows without a glyph wear a 24 pt note chip on their paper.
@MainActor @Test func noteChipMetricsAndInk() {
    #expect(HelpiiNoteChip.cornerRadius(size: 24) == 5)
    #expect(HelpiiNoteChip.symbolPointSize(size: 24) == 11)
    #expect(HelpiiNoteChip.strokeSeedOffset == 9 && HelpiiNoteChip.strokeJitter == 0.6)
    #expect(HelpiiNoteChip.strokeOpacity == 0.55 && HelpiiNoteChip.strokeWidth == 1.1)
    #expect(HelpiiPaperStock.sky.inkHex == "#1B3A8C" && HelpiiPaperStock.cream.inkHex == "#2D5BE3")
    #expect(fitting(HelpiiNoteChip(stock: .mint, symbolName: "checklist", seed: 7, size: 24)) == CGSize(width: 24, height: 24))
    let job = HeyHelpiiWindowSidebarEntry(key: "job:1", name: "J", state: .done, recency: HelpiiEdgeDockRecency(isActive: false, date: .distantPast), stock: .peach, symbolName: "checklist")
    let row = HeyHelpiiWindowSidebarRow(entry: job, isSelected: false, select: {}, moveToEarlier: {}).frame(width: 228)
    #expect(fitting(row).height == 38)
}

@MainActor @Test func usageRingAndSquiggleSizes() {
    let usage = HeyHelpiiWindowUsage(agentUsed: 1, agentLimit: 2, voiceUsed: 0, voiceLimit: 0, isVoiceUnlimited: true, resetsPhrase: "x")
    #expect(fitting(HeyHelpiiWindowUsageRing(usage: usage)) == CGSize(width: 19, height: 19))
    let header = fitting(SidebarSectionHeader(title: "Working", symbolName: "clock"))
    #expect(header.height >= 8 + 4 + 3 + 5)
}

@MainActor @Test func fullContentLaysOutOffscreen() {
    let defaults = MemoryDefaults()
    let model = HeyHelpiiWindowModel(defaults: defaults)
    let viewModel = HeyHelpiiWindowViewModel()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    viewModel.now = { now }
    viewModel.entries = [
        HeyHelpiiWindowSidebarEntry(key: "job:1", name: "Report", state: .working, recency: HelpiiEdgeDockRecency(isActive: true, date: now), symbolName: "checklist"),
        HeyHelpiiWindowSidebarEntry(key: "job:2", name: "Old", state: .done, recency: HelpiiEdgeDockRecency(isActive: false, date: now), symbolName: "checklist"),
    ]
    viewModel.threads[HeyHelpiiWindowKey.mainRaw] = .main(isBusy: false, turns: [
        HeyHelpiiWindowTurn(id: "a", date: now, prompt: "hello", replySegments: ["# Hi\n\nThere **friend**\n\n| a | b |\n| --- | --- |\n| 1 | 2 |"], duration: 4, finishedAt: now),
    ])
    let actions = StubActions()
    let hosting = NSHostingView(rootView: HeyHelpiiWindowContent(
        model: model,
        viewModel: viewModel,
        actions: actions,
        close: {},
        miniaturize: {},
        toggleFullScreen: {},
        settingsContent: { Text("settings") }
    ))
    hosting.frame = CGRect(x: 0, y: 0, width: 1120, height: 780)
    hosting.layoutSubtreeIfNeeded()
    #expect(hosting.frame.size == CGSize(width: 1120, height: 780))

    model.select(HeyHelpiiWindowKey.settingsRaw)
    _ = model.setDocument(path: "/tmp/does-not-exist.pdf", threadID: nil)
    hosting.layoutSubtreeIfNeeded()
    model.select("job:gone")
    hosting.layoutSubtreeIfNeeded()
    #expect(viewModel.thread(forKey: "job:gone") == nil)
    #expect(viewModel.thread(forKey: HeyHelpiiWindowKey.mainRaw)?.subtitle == "Your chat")
}

@Test func mainThreadSubtitle() {
    #expect(HeyHelpiiWindowThreadContent.main(isBusy: true).subtitle == "Answering…")
    #expect(HeyHelpiiWindowThreadContent.main(isBusy: false).subtitle == "Your chat")
    #expect(HeyHelpiiWindowThreadContent.main(isBusy: false).symbolName == "bubble.left.and.bubble.right.fill")
}

@MainActor @Test func windowConstructionValues() {
    _ = NSApplication.shared
    let frame = CGRect(x: 10, y: 20, width: 1120, height: 780)
    let window = HeyHelpiiWindow.make(frame: frame)
    defer { window.orderOut(nil) }
    #expect(!window.isVisible)
    #expect(window.styleMask == [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
    #expect(window.title == "HeyHelpii")
    #expect(window.titleVisibility == .hidden)
    #expect(window.titlebarAppearsTransparent)
    #expect(window.titlebarSeparatorStyle == .none)
    #expect(window.isOpaque)
    #expect(!window.isReleasedWhenClosed)
    #expect(window.animationBehavior == .none)
    #expect(window.collectionBehavior == [.fullScreenPrimary])
    #expect(window.minSize == CGSize(width: 640, height: 460))
    for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
        #expect(window.standardWindowButton(button)?.isHidden == true)
    }
}

@MainActor @Test func editableResponderDetection() {
    _ = NSApplication.shared
    let text = NSTextView()
    #expect(HeyHelpiiWindow.isEditableText(text))
    text.isEditable = false
    #expect(!HeyHelpiiWindow.isEditableText(text))
    #expect(!HeyHelpiiWindow.isEditableText(NSView()))
}

/// No fixed appearance on the window; its fill and the flight's final fill take the exact pair, the flight's under the
/// app's appearance.
@MainActor @Test func windowFollowsLightAndDarkMode() {
    _ = NSApplication.shared
    let window = HeyHelpiiWindow.make(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
    defer { window.orderOut(nil) }
    #expect(window.appearance == nil)
    func rgb(_ color: NSColor?) -> (CGFloat, CGFloat) {
        let srgb = color?.usingColorSpace(.sRGB)
        return (srgb?.redComponent ?? -1, srgb?.blueComponent ?? -1)
    }
    var light: (CGFloat, CGFloat) = (0, 0)
    var dark: (CGFloat, CGFloat) = (0, 0)
    NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance { light = rgb(window.backgroundColor) }
    NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance { dark = rgb(window.backgroundColor) }
    #expect(abs(light.0 - 0.905) < 0.002 && abs(light.1 - 0.912) < 0.002)
    #expect(abs(dark.0 - 0.075) < 0.002 && abs(dark.1 - 0.078) < 0.002)
    // A flight started inside the dark notch's drawing still warms to the light fill in light mode.
    var flight: CGColor?
    NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
        flight = HomeSpaceWindowColors.flightBackground(appearance: NSAppearance(named: .aqua)!)
    }
    #expect(abs(rgb(flight.flatMap(NSColor.init(cgColor:))).0 - 0.905) < 0.002)
    #expect(abs(rgb(NSColor(cgColor: HomeSpaceWindowColors.flightBackground(appearance: NSAppearance(named: .darkAqua)!))).0 - 0.075) < 0.002)
}

@Test func windowBackgroundColorTable() {
    let token = HomeSpaceWindowTheme.Token.windowBackground
    #expect(abs(token.light.red - 0.905) < 0.001 && abs(token.light.blue - 0.912) < 0.001)
    #expect(abs(token.dark.red - 0.075) < 0.001 && abs(token.dark.blue - 0.078) < 0.001)
}

@Test func proseMetrics() throws {
    let text = HeyHelpiiProseStyle.attributedText([
        .heading(level: 1, text: "Top"),
        .paragraph("a `code` [l](https://example.com)"),
        .numbered(Array(repeating: "x", count: 10)),
        .bullets(["y"]),
    ])
    let heading = try #require(text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
    #expect(heading.pointSize == 16)
    let headingStyle = try #require(text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
    #expect(headingStyle.lineSpacing == 6 && headingStyle.paragraphSpacing == 12)
    #expect(headingStyle.paragraphSpacingBefore == 0)

    let string = text.string as NSString
    let code = try #require(text.attribute(.font, at: string.range(of: "code").location, effectiveRange: nil) as? NSFont)
    #expect(code.pointSize == 12.5 && code.isFixedPitch)
    #expect(text.attribute(.link, at: string.range(of: "l", range: NSRange(location: string.range(of: "code").upperBound, length: string.length - string.range(of: "code").upperBound)).location, effectiveRange: nil) != nil)

    let ordered = try #require(text.attribute(.paragraphStyle, at: string.range(of: "1.\t").location, effectiveRange: nil) as? NSParagraphStyle)
    #expect(ordered.headIndent == 28 && ordered.paragraphSpacing == 4)
    let bullet = try #require(text.attribute(.paragraphStyle, at: string.range(of: "•\t").location, effectiveRange: nil) as? NSParagraphStyle)
    #expect(bullet.headIndent == 20 && bullet.paragraphSpacing == 12)

    let compact = HeyHelpiiProseStyle.attributedText([.heading(level: 1, text: "T"), .paragraph("p")], compact: true)
    #expect((compact.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == 14.5)
    #expect((compact.attribute(.font, at: 2, effectiveRange: nil) as? NSFont)?.pointSize == 13)
}

@Test func replySegmentsMergeProse() {
    let segments = HeyHelpiiReplyView.segments([.paragraph("a"), .bullets(["b"]), .rule, .quote("q")])
    #expect(segments.count == 3)
    if case .prose(let first) = segments[0] { #expect(first.count == 2) } else { Issue.record("expected prose") }
}

@Test func sentBubbleStopsExact() {
    #expect(HomeSpaceMessageBubble.sentStops.map(\.hex) == ["#EDF4FF", "#D6E7FF", "#A2C7FF", "#99CBF8", "#A2D2F7"])
    #expect(HomeSpaceMessageBubble.sentStops.map(\.location) == [0, 0.18, 0.5, 0.8, 1])
}

@MainActor @Test func typingDotsAnimationShape() throws {
    let group = TypingDotsLayerView.rippleAnimation(index: 0)
    #expect(group.repeatCount == .infinity)
    let animations = try #require(group.animations as? [CAKeyframeAnimation])
    #expect(animations.map(\.keyPath) == ["opacity", "transform.scale"])
    #expect(animations[0].keyTimes == [0, 0.5, 1])
    #expect((animations[0].values?.first as? Float) == 0.38)
    #expect(TypingDotsLayerView.animationKey == "ripple")
}

@Test func thumbnailLimits() {
    let loader = HeyHelpiiThumbnailLoader()
    #expect(loader.maxConcurrentOperationCount == 2)
    #expect(loader.cache.countLimit == 128)
    #expect(loader.cache.totalCostLimit == 32 * 1024 * 1024)
    #expect(HeyHelpiiThumbnailLimits.targetSize == CGSize(width: 158, height: 116))
}

@MainActor @Test func pdfConfiguration() {
    _ = NSApplication.shared
    let view = PDFView()
    HomeSpacePDFView.configure(view)
    #expect(view.displayMode == .singlePageContinuous)
    #expect(view.displayDirection == .vertical)
    #expect(view.autoScales)
    #expect(view.displaysPageBreaks)
}

// MARK: Flight

@Test func pillRectFormula() {
    let source = CGRect(x: 100, y: 500, width: 400, height: 300)
    let pill = HeyHelpiiOpeningFlightGeometry.pillRect(source: source, notchSize: CGSize(width: 200, height: 37))
    #expect(pill == CGRect(x: 183, y: 749, width: 234, height: 51))
    let narrow = HeyHelpiiOpeningFlightGeometry.pillRect(source: CGRect(x: 0, y: 0, width: 100, height: 200), notchSize: CGSize(width: 200, height: 37))
    #expect(narrow.width == 100)
}

@Test func notchSizeFormula() {
    #expect(HeyHelpiiOpeningFlightGeometry.notchSize(screenWidth: 1512, auxiliaryLeftWidth: nil, auxiliaryRightWidth: 600, safeAreaTop: 37) == CGSize(width: 190, height: 32))
    #expect(HeyHelpiiOpeningFlightGeometry.notchSize(screenWidth: 1512, auxiliaryLeftWidth: 650, auxiliaryRightWidth: 650, safeAreaTop: 37) == CGSize(width: 212, height: 37))
    #expect(HeyHelpiiOpeningFlightGeometry.notchSize(screenWidth: 1000, auxiliaryLeftWidth: 450, auxiliaryRightWidth: 450, safeAreaTop: 10) == CGSize(width: 120, height: 24))
}

@Test func flightPanelAndRadius() {
    let geometry = HeyHelpiiOpeningFlightGeometry(
        source: CGRect(x: 600, y: 900, width: 300, height: 100),
        target: CGRect(x: 200, y: 100, width: 1000, height: 700),
        notchSize: CGSize(width: 190, height: 32)
    )
    #expect(geometry.panelFrame == CGRect(x: 140, y: 40, width: 1120, height: 1020))
    #expect(HeyHelpiiOpeningFlightGeometry.targetCornerRadius(osMajorVersion: 25) == 10)
    #expect(HeyHelpiiOpeningFlightGeometry.targetCornerRadius(osMajorVersion: 26) == 16)
}

@Test func timelineTable() {
    let steps = HeyHelpiiOpeningFlightTimeline.steps
    let table: [(String, String, Double, Double?)] = [
        ("cover", "opacity", 0, 0.09),
        ("fold", "path", 0, 0.28),
        ("bloom", "path", 0.24, nil),
        ("shadowBloom", "shadowPath", 0.24, nil),
        ("shadowIn", "shadowOpacity", 0.24, 0.4),
        ("warm", "fillColor", 0.30, 0.36),
        ("bloom", "path", 0.24, nil),
        ("fadeIn", "opacity", 0.44, 0.3),
        ("settle", "sublayerTransform", 0.39, nil),
    ]
    #expect(steps.count == table.count)
    for (step, row) in zip(steps, table) {
        #expect(step.key == row.0 && step.keyPath == row.1 && step.begin == row.2 && step.duration == row.3)
    }
    #expect(abs(HeyHelpiiOpeningFlightTimeline.springADamping - 18.598) < 0.01)
}

@MainActor @Test func flightAnimationObjects() throws {
    let fold = HeyHelpiiOpeningFlightTimeline.steps[1]
    let foldAnimation = try #require(HeyHelpiiOpeningFlight.animation(for: fold, from: nil, to: nil, t0: 10) as? CABasicAnimation)
    #expect(foldAnimation.keyPath == "path" && foldAnimation.beginTime == 10 && foldAnimation.duration == 0.28)
    #expect(foldAnimation.fillMode == .forwards && !foldAnimation.isRemovedOnCompletion)
    let bloom = try #require(HeyHelpiiOpeningFlight.animation(for: HeyHelpiiOpeningFlightTimeline.steps[2], from: nil, to: nil, t0: 0) as? CASpringAnimation)
    #expect(bloom.stiffness == 157.91 && bloom.mass == 1 && bloom.duration <= 0.95 && bloom.beginTime == 0.24)
    #expect(abs(bloom.damping - 18.598) < 0.01)
    let settle = try #require(HeyHelpiiOpeningFlight.animation(for: HeyHelpiiOpeningFlightTimeline.steps[8], from: nil, to: nil, t0: 0) as? CASpringAnimation)
    #expect(settle.stiffness == 194.955 && settle.damping == 23.736 && settle.duration <= 0.7)
    #expect(settle.fillMode == .backwards)
    let shadow = HeyHelpiiOpeningFlight.animation(for: HeyHelpiiOpeningFlightTimeline.steps[4], from: nil, to: nil, t0: 0)
    #expect(shadow.timingFunction == nil && shadow.fillMode == .backwards)
}

@Test func flightPathClampsRadii() {
    let rect = CGRect(x: 10, y: 20, width: 100, height: 40)
    #expect(HeyHelpiiFlightPath.clampedRadius(99, rect: rect) == 20)
    #expect(HeyHelpiiFlightPath.clampedRadius(-1, rect: rect) == 0)
    let path = HeyHelpiiFlightPath.make(rect: rect, topRadius: 0, bottomRadius: 22)
    #expect(path.boundingBoxOfPath == rect)
    #expect(path.currentPoint == CGPoint(x: 10, y: 60))
}

@Test func settlePivotsAtCenter() {
    let offset = HeyHelpiiOpeningFlightTimeline.settleTranslation(bounds: CGRect(x: 0, y: 0, width: 1000, height: 700), position: .zero, scale: 0.955)
    #expect(abs(offset.x - 22.5) < 0.001 && abs(offset.y - 15.75) < 0.001)
    // A point at the center maps to itself under scale then translation.
    #expect(abs(500 * 0.955 + offset.x - 500) < 0.001)
}

@MainActor @Test func flightPanelValues() {
    _ = NSApplication.shared
    let panel = HeyHelpiiFlightPanel.make(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
    #expect(!panel.isVisible)
    #expect(panel.level.rawValue == 102)
    #expect(panel.ignoresMouseEvents && !panel.hasShadow && !panel.isOpaque && !panel.hidesOnDeactivate)
    #expect(panel.styleMask.contains(.nonactivatingPanel))
    #expect(panel.collectionBehavior == [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary])
}
