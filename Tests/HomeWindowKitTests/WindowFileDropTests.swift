import AppKit
import SwiftUI
import Testing
@testable import HomeWindowKit

@MainActor
@Suite struct WindowFileDropTests {
    final class Log {
        var over: [Bool] = []
        var dropped: [[URL]] = []
        var accepts = true
    }

    private func container(_ log: Log) -> HeyHelpiiWindowContentContainerView {
        HeyHelpiiWindowContentContainerView(
            content: NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200)),
            canAcceptDrop: { log.accepts }, onDragOverChanged: { log.over.append($0) }, onFilesDropped: { log.dropped.append($0) })
    }

    private func pasteboard(files: [String] = [], text: String? = nil, webLink: String? = nil) -> NSPasteboard {
        let board = NSPasteboard(name: NSPasteboard.Name("heyhelpii-test-\(UUID().uuidString)"))
        board.clearContents()
        var objects: [NSPasteboardWriting] = files.map { NSURL(fileURLWithPath: $0) }
        if let text { objects.append(text as NSString) }
        if let webLink, let url = NSURL(string: webLink) { objects.append(url) }
        board.writeObjects(objects)
        return board
    }

    @Test func theContainerHoldsTheContentAndRegistersForFiles() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let view = HeyHelpiiWindowContentContainerView(content: content, canAcceptDrop: { true }, onDragOverChanged: { _ in }, onFilesDropped: { _ in })
        #expect(view.subviews == [content])
        #expect(view.frame.size == CGSize(width: 300, height: 200))
        #expect(content.autoresizingMask == [.width, .height])
        #expect(view.registeredDraggedTypes == [.fileURL])
        #expect(view.wantsLayer)
    }

    @Test func aFileDragIsShownAsACopyAndToldToTheModel() {
        let log = Log(), view = container(log)
        let board = pasteboard(files: ["/tmp/a.pdf"]); defer { board.releaseGlobally() }
        #expect(view.entered(board) == .copy)
        #expect(view.updated(board) == .copy)
        #expect(log.over == [true])
        view.left()
        #expect(log.over == [true, false])
    }

    @Test func textOrAWebLinkIsNotTaken() {
        let log = Log(), view = container(log)
        for board in [pasteboard(text: "hello"), pasteboard(webLink: "https://example.com")] {
            defer { board.releaseGlobally() }
            #expect(view.entered(board) == [])
            #expect(view.updated(board) == [])
            #expect(!view.perform(board))
        }
        #expect(log.over == [false, false, false, false])
        #expect(log.dropped.isEmpty)
    }

    @Test func whenTheWindowTakesNoDropsNothingIsTaken() {
        let log = Log(), view = container(log)
        log.accepts = false
        let board = pasteboard(files: ["/tmp/a.pdf"]); defer { board.releaseGlobally() }
        #expect(view.entered(board) == [])
        #expect(!view.perform(board))
        #expect(log.dropped.isEmpty)
    }

    @Test func aDropEndsTheDragThenHandsOverTheFiles() {
        let log = Log(), view = container(log)
        let board = pasteboard(files: ["/tmp/a.pdf", "/tmp/b c.png"], text: "ignored"); defer { board.releaseGlobally() }
        _ = view.entered(board)
        #expect(view.perform(board))
        #expect(log.over == [true, false])
        #expect(log.dropped.map { $0.map(\.path) } == [["/tmp/a.pdf", "/tmp/b c.png"]])
    }

    @Test func theModelTakesDropsOnlyWithAChatAndOutOfFullScreen() {
        let model = HeyHelpiiWindowModel(defaults: MemoryDefaults(), selectedKey: "job:1")
        #expect(model.canAcceptFileDrop)
        model.isFullScreen = true
        #expect(!model.canAcceptFileDrop)
        model.isFullScreen = false
        model.setFileDragOverWindow(true)
        #expect(model.isFileDragOverWindow)
        model.setFileDragOverWindow(false)
        #expect(!model.isFileDragOverWindow)
    }
}

/// Which chats a voice press can speak to.
@Suite struct DirectVoiceKeyTests {
    @Test func onlyAnAgentsChatTakesVoiceDirectly() {
        #expect(HeyHelpiiWindowController.isDirectVoiceKey("job:7"))
        #expect(HeyHelpiiWindowController.isDirectVoiceKey("helpii:pat"))
        #expect(!HeyHelpiiWindowController.isDirectVoiceKey(HeyHelpiiWindowKey.mainRaw))
        #expect(!HeyHelpiiWindowController.isDirectVoiceKey(HeyHelpiiWindowKey.settingsRaw))
        #expect(!HeyHelpiiWindowController.isDirectVoiceKey(nil))
    }

    @MainActor @Test func withNoWindowShownNothingIsSpokenTo() {
        let controller = HeyHelpiiWindowController(model: HeyHelpiiWindowModel(defaults: MemoryDefaults(), selectedKey: "job:7"), defaults: MemoryDefaults(), makeRootView: { _ in AnyView(EmptyView()) })
        #expect(controller.directVoiceKey(pointer: .zero) == nil)
    }
}

/// `HomeSpacePreviewHeaderButton`'s own tooltip.
@MainActor @Suite struct HeaderTooltipTests {
    @Test func theNumbersAreFixed() {
        typealias B = HomeSpacePreviewHeaderButton
        typealias T = HomeSpacePreviewHeaderTooltip
        #expect(B.tooltipDelayMilliseconds == 450 && B.tooltipOffsetY == 34 && B.size == 28 && B.cornerRadius == 7 && B.hoverFillOpacity == 0.08)
        #expect(T.textSize == 11 && T.textOpacity == 0.92 && T.horizontalPadding == 8 && T.verticalPadding == 4 && T.cornerRadius == 6)
        #expect(T.plateWhite == 0.17 && T.shadowOpacity == 0.35 && T.shadowY == 2 && T.rimOpacity == 0.12 && T.rimWidth == 1 && T.enterScale == 0.96)
    }

    @Test func theTooltipIsOneLineSizedToItsText() {
        func size(_ text: String) -> CGSize {
            let host = NSHostingView(rootView: HomeSpacePreviewHeaderTooltip(text: text))
            host.layoutSubtreeIfNeeded()
            return host.fittingSize
        }
        let short = size("Close (esc)"), long = size("Open in its app, a much longer label")
        #expect(abs(short.height - long.height) < 0.5)
        #expect(long.width > short.width)
        #expect(short.height < 26)
    }

    @Test func theButtonKeepsItsSize() {
        let host = NSHostingView(rootView: HomeSpacePreviewHeaderButton(systemImageName: "xmark", help: "Close (esc)", action: {}))
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize == CGSize(width: 28, height: 28))
    }
}
