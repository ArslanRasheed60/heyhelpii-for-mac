import AppKit
import HelpiiDesign

final class HeyHelpiiWindowContentContainerView: NSView {
    var canAcceptDrop: () -> Bool
    var onDragOverChanged: (Bool) -> Void
    var onFilesDropped: ([URL]) -> Void

    static let readingOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]

    init(content: NSView, canAcceptDrop: @escaping () -> Bool, onDragOverChanged: @escaping (Bool) -> Void, onFilesDropped: @escaping ([URL]) -> Void) {
        self.canAcceptDrop = canAcceptDrop
        self.onDragOverChanged = onDragOverChanged
        self.onFilesDropped = onFilesDropped
        super.init(frame: content.frame)
        wantsLayer = true
        content.autoresizingMask = [.width, .height]
        content.frame = bounds
        addSubview(content)
        registerForDraggedTypes([.fileURL])
    }

    /// The sheet of system glass behind the content, there only while glass is on.
    private(set) var glassSheet: NSView?

    func setGlass(_ on: Bool) {
        if on, glassSheet == nil {
            let sheet = HelpiiGlassSheet.makeView(tint: HeyHelpiiWindowGlass.tint)
            sheet.frame = bounds
            sheet.autoresizingMask = [.width, .height]
            addSubview(sheet, positioned: .below, relativeTo: subviews.first)
            glassSheet = sheet
        } else if !on, let sheet = glassSheet {
            sheet.removeFromSuperview()
            glassSheet = nil
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The pasteboard's file urls.
    static func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
        pasteboard.readObjects(forClasses: [NSURL.self], options: readingOptions) as? [URL] ?? []
    }

    /// The window takes drops now, and the pasteboard holds a file.
    func canAccept(_ pasteboard: NSPasteboard) -> Bool {
        canAcceptDrop() && pasteboard.canReadObject(forClasses: [NSURL.self], options: Self.readingOptions)
    }

    /// The model hears whether a usable drag is over the window; the cursor shows a copy when it is.
    func entered(_ pasteboard: NSPasteboard) -> NSDragOperation {
        let accepts = canAccept(pasteboard)
        onDragOverChanged(accepts)
        return accepts ? .copy : []
    }

    func updated(_ pasteboard: NSPasteboard) -> NSDragOperation {
        canAccept(pasteboard) ? .copy : []
    }

    /// For both exited and ended.
    func left() {
        onDragOverChanged(false)
    }

    /// The drag is over first; then the files are handed on, if the window still takes them and there are any.
    func perform(_ pasteboard: NSPasteboard) -> Bool {
        onDragOverChanged(false)
        guard canAccept(pasteboard) else { return false }
        let urls = Self.fileURLs(from: pasteboard)
        guard !urls.isEmpty else { return false }
        onFilesDropped(urls)
        return true
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { entered(sender.draggingPasteboard) }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { updated(sender.draggingPasteboard) }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { left() }
    override func draggingEnded(_ sender: any NSDraggingInfo) { left() }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { canAccept(sender.draggingPasteboard) }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool { perform(sender.draggingPasteboard) }
}
