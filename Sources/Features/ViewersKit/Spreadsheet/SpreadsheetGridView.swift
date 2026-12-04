import AppKit
import Carbon.HIToolbox

final class SpreadsheetPaneView: NSView {
    weak var grid: SpreadsheetGridView?
    let pane: SpreadsheetPaneGeometry.Pane

    init(pane: SpreadsheetPaneGeometry.Pane) {
        self.pane = pane
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("not coded") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let grid, let renderer = grid.renderer, let geometry = grid.paneGeometry(pane) else { return }
        renderer.draw(pane: geometry, dirtyRect: dirtyRect)
    }
}

/// Excel-style read-only grid. Panes sit behind a transparent scroll view, which supplies scrollers and offset; the
/// view takes all input itself except on the scrollers.
public final class SpreadsheetGridView: NSView {
    public enum DragMode: Equatable {
        case columns(anchorColumn: Int)
        case rows(anchorRow: Int)
        case resizeColumn(column: Int, startX: CGFloat, startWidth: CGFloat)
        case resizeRow(row: Int, startY: CGFloat, startHeight: CGFloat)
        case cells
    }

    public var onSelectionChange: ((SpreadsheetSelectionSummary) -> Void)?
    public var onOpenHyperlink: ((String) -> Void)?

    public private(set) var sheet: SpreadsheetSheet?
    public private(set) var layoutModel: SpreadsheetGridLayout?
    var renderer: SpreadsheetGridRenderer?
    private let measure = AppKitSpreadsheetTextMeasure()
    private let scrollView = NSScrollView()
    private let scrollDocument = FlippedSpacerView()
    private let panes = SpreadsheetPaneGeometry.Pane.allCases.map(SpreadsheetPaneView.init(pane:))
    public private(set) var anchor = SpreadsheetCellAddress(row: 0, column: 0)
    public private(set) var extent = SpreadsheetCellAddress(row: 0, column: 0)
    private var lastSummary: SpreadsheetSelectionSummary?
    private var dragMode: DragMode?
    private var sheetIdentity: String?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        appearance = NSAppearance(named: .aqua)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.cgColor

        for pane in panes {
            pane.grid = self
            addSubview(pane)
        }
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.backgroundColor = .white
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.documentView = scrollDocument
        scrollView.contentView.drawsBackground = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        addSubview(scrollView)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(clipViewBoundsDidChange),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
    }

    required init?(coder: NSCoder) { fatalError("not coded") }

    deinit { NotificationCenter.default.removeObserver(self) }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public var scrollOffset: CGPoint { scrollView.contentView.bounds.origin }

    public var currentSelection: SpreadsheetSelection? { renderer?.selection }

    func paneGeometry(_ pane: SpreadsheetPaneGeometry.Pane) -> SpreadsheetPaneGeometry? {
        guard let layoutModel else { return nil }
        return .make(pane, layout: layoutModel, scroll: scrollOffset, viewSize: bounds.size)
    }

    // MARK: Loading

    /// Fresh layout when the sheet changes, selecting A1 or the first unfrozen cell.
    public func load(sheet: SpreadsheetSheet, identity: String) {
        guard identity != sheetIdentity else { return }
        sheetIdentity = identity
        self.sheet = sheet
        let model = SpreadsheetGridLayout(sheet: sheet, measure: measure)
        layoutModel = model
        renderer = SpreadsheetGridRenderer(layout: model)
        let start = SpreadsheetCellAddress(row: model.frozenRowCount, column: model.frozenColumnCount)
        anchor = start
        extent = start
        lastSummary = nil
        applySelection(reveal: false)
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        needsLayout = true
        updateDocumentSize()
        refreshPanes()
    }

    private func updateDocumentSize() {
        guard let layoutModel else { return }
        scrollDocument.frame.size = NSSize(
            width: layoutModel.totalWidth + layoutModel.rowHeaderWidth,
            height: layoutModel.totalHeight + layoutModel.columnHeaderHeight
        )
    }

    public override func layout() {
        super.layout()
        scrollView.frame = bounds
        updateDocumentSize()
        refreshPanes()
    }

    private func refreshPanes() {
        for pane in panes {
            pane.frame = paneGeometry(pane.pane)?.frame ?? .zero
            pane.needsDisplay = true
        }
    }

    @objc private func clipViewBoundsDidChange() {
        refreshPanes()
    }

    private func updateLayout(_ change: (inout SpreadsheetGridLayout) -> Void) {
        guard var model = layoutModel else { return }
        change(&model)
        layoutModel = model
        renderer?.layout = model
        updateDocumentSize()
        refreshPanes()
    }

    // MARK: Selection

    func applySelection(reveal: Bool) {
        guard let sheet, let layoutModel else { return }
        let selection = SpreadsheetNavigation.selection(anchor: anchor, extent: extent, sheet: sheet)
        renderer?.selection = selection
        panes.forEach { $0.needsDisplay = true }
        if reveal { scrollToExtent() }
        let summary = SpreadsheetNavigation.summary(selection: selection, layout: layoutModel)
        if summary != lastSummary {
            lastSummary = summary
            onSelectionChange?(summary)
        }
    }

    private func scrollToExtent() {
        guard let layoutModel else { return }
        let cell = layoutModel.cellRect(row: extent.row, column: extent.column)
        let frozenWidth = layoutModel.frozenWidth
        let frozenHeight = layoutModel.frozenHeight
        var offset = scrollOffset
        let visibleWidth = max(0, bounds.width - layoutModel.rowHeaderWidth - frozenWidth)
        let visibleHeight = max(0, bounds.height - layoutModel.columnHeaderHeight - frozenHeight)
        if extent.column >= layoutModel.frozenColumnCount {
            let x = cell.minX - frozenWidth
            if x < offset.x { offset.x = x } else if x + cell.width > offset.x + visibleWidth {
                offset.x = x + cell.width - visibleWidth
            }
        }
        if extent.row >= layoutModel.frozenRowCount {
            let y = cell.minY - frozenHeight
            if y < offset.y { offset.y = y } else if y + cell.height > offset.y + visibleHeight {
                offset.y = y + cell.height - visibleHeight
            }
        }
        if offset != scrollOffset {
            scrollView.contentView.scroll(to: offset)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    public func selectAll() {
        guard let layoutModel else { return }
        anchor = SpreadsheetCellAddress(row: 0, column: 0)
        extent = SpreadsheetCellAddress(row: layoutModel.rowCount - 1, column: layoutModel.columnCount - 1)
        applySelection(reveal: false)
    }

    // MARK: Mouse

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard let local = superview?.convert(point, to: self), bounds.contains(local) else { return nil }
        let inScroller = [scrollView.verticalScroller, scrollView.horizontalScroller].contains { scroller in
            guard let scroller, !scroller.isHidden else { return false }
            return scroller.convert(scroller.bounds, to: self).contains(local)
        }
        return inScroller ? super.hitTest(point) : self
    }

    public override func scrollWheel(with event: NSEvent) {
        scrollView.scrollWheel(with: event)
    }

    private func viewPoint(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let layoutModel, let sheet else { return }
        let extending = event.modifierFlags.contains(.shift)
        switch layoutModel.hit(viewPoint(event), scroll: scrollOffset) {
        case .corner:
            selectAll()
            dragMode = nil
        case .columnHeader(let column, let contentX):
            if let target = layoutModel.columnResizeTarget(column: column, contentX: contentX) {
                if event.clickCount == 2 {
                    let width = layoutModel.autoFitWidth(column: target, measure: measure)
                    updateLayout { $0.setColumnWidth(width, column: target) }
                    dragMode = nil
                } else {
                    dragMode = .resizeColumn(column: target, startX: viewPoint(event).x,
                                             startWidth: layoutModel.columnWidths[target])
                }
                return
            }
            if !extending { anchor = SpreadsheetCellAddress(row: 0, column: column) }
            extent = SpreadsheetCellAddress(row: layoutModel.rowCount - 1, column: column)
            dragMode = .columns(anchorColumn: anchor.column)
            applySelection(reveal: false)
        case .rowHeader(let row, let contentY):
            if let target = layoutModel.rowResizeTarget(row: row, contentY: contentY) {
                dragMode = .resizeRow(row: target, startY: viewPoint(event).y,
                                      startHeight: layoutModel.rowHeights[target])
                return
            }
            if !extending { anchor = SpreadsheetCellAddress(row: row, column: 0) }
            extent = SpreadsheetCellAddress(row: row, column: layoutModel.columnCount - 1)
            dragMode = .rows(anchorRow: anchor.row)
            applySelection(reveal: false)
        case .cell(let address):
            let normalized = SpreadsheetNavigation.normalized(address, sheet: sheet)
            if event.clickCount > 1, let link = sheet.hyperlinks[normalized], !link.hasPrefix("#") {
                onOpenHyperlink?(link)
                return
            }
            if !extending { anchor = normalized }
            extent = extending ? address : normalized
            dragMode = .cells
            applySelection(reveal: false)
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let layoutModel, let dragMode else { return }
        let point = viewPoint(event)
        switch dragMode {
        case .resizeColumn(let column, let startX, let startWidth):
            updateLayout { $0.setColumnWidth(startWidth + point.x - startX, column: column) }
            return
        case .resizeRow(let row, let startY, let startHeight):
            updateLayout { $0.setRowHeight(startHeight + point.y - startY, row: row) }
            return
        case .columns:
            if case .columnHeader(let column, _) = layoutModel.hit(CGPoint(x: point.x, y: 0), scroll: scrollOffset) {
                extent = SpreadsheetCellAddress(row: layoutModel.rowCount - 1, column: column)
            }
        case .rows:
            if case .rowHeader(let row, _) = layoutModel.hit(CGPoint(x: 0, y: point.y), scroll: scrollOffset) {
                extent = SpreadsheetCellAddress(row: row, column: layoutModel.columnCount - 1)
            }
        case .cells:
            let clamped = CGPoint(
                x: max(point.x, layoutModel.rowHeaderWidth),
                y: max(point.y, layoutModel.columnHeaderHeight)
            )
            if case .cell(let address) = layoutModel.hit(clamped, scroll: scrollOffset) { extent = address }
        }
        applySelection(reveal: false)
        scrollDocument.autoscroll(with: event)
    }

    public override func mouseUp(with event: NSEvent) {
        dragMode = nil
    }

    public override func mouseMoved(with event: NSEvent) {
        updateCursor(at: viewPoint(event))
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self
        ))
    }

    private func updateCursor(at point: CGPoint) {
        guard let layoutModel else { return }
        switch layoutModel.hit(point, scroll: scrollOffset) {
        case .columnHeader(let column, let contentX)
            where layoutModel.columnResizeTarget(column: column, contentX: contentX) != nil:
            NSCursor.resizeLeftRight.set()
        case .rowHeader(let row, let contentY) where layoutModel.rowResizeTarget(row: row, contentY: contentY) != nil:
            NSCursor.resizeUpDown.set()
        default:
            NSCursor.arrow.set()
        }
    }

    // MARK: Keyboard

    public override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if handleKey(
            code: Int(event.keyCode),
            characters: event.charactersIgnoringModifiers ?? "",
            shift: flags.contains(.shift),
            command: flags.contains(.command),
            clipHeight: scrollView.contentView.bounds.height
        ) { return }
        super.keyDown(with: event)
    }

    /// Returns false for keys left to `super`.
    public func handleKey(code: Int, characters: String, shift: Bool, command: Bool, clipHeight: CGFloat) -> Bool {
        guard let layoutModel, let sheet else { return false }
        if command, characters.lowercased() == "c" {
            copy(nil)
            return true
        }
        if command, characters.lowercased() == "a" {
            selectAll()
            return true
        }
        let origin = shift ? extent : anchor
        var target: SpreadsheetCellAddress
        var neverExtends = false
        switch code {
        case kVK_LeftArrow:
            target = SpreadsheetNavigation.move(from: origin, deltaRow: 0, deltaColumn: -1, jump: command, layout: layoutModel)
        case kVK_RightArrow:
            target = SpreadsheetNavigation.move(from: origin, deltaRow: 0, deltaColumn: 1, jump: command, layout: layoutModel)
        case kVK_DownArrow:
            target = SpreadsheetNavigation.move(from: origin, deltaRow: 1, deltaColumn: 0, jump: command, layout: layoutModel)
        case kVK_UpArrow:
            target = SpreadsheetNavigation.move(from: origin, deltaRow: -1, deltaColumn: 0, jump: command, layout: layoutModel)
        case kVK_Tab:
            target = SpreadsheetNavigation.move(from: origin, deltaRow: 0, deltaColumn: shift ? -1 : 1, jump: false, layout: layoutModel)
            neverExtends = true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            target = SpreadsheetNavigation.move(from: origin, deltaRow: shift ? -1 : 1, deltaColumn: 0, jump: false, layout: layoutModel)
            neverExtends = true
        case kVK_PageUp, kVK_PageDown:
            let rows = SpreadsheetNavigation.pageRows(clipHeight: clipHeight, defaultRowHeight: CGFloat(sheet.defaultRowHeight))
            target = SpreadsheetNavigation.move(
                from: origin, deltaRow: code == kVK_PageUp ? -rows : rows, deltaColumn: 0, jump: false, layout: layoutModel
            )
        case kVK_Home:
            target = SpreadsheetCellAddress(row: command ? 0 : origin.row, column: 0)
        case kVK_End:
            target = SpreadsheetCellAddress(
                row: command ? max(0, sheet.lastDataRow) : origin.row,
                column: max(0, sheet.lastDataColumn)
            )
        default:
            return false
        }
        if shift, !neverExtends {
            extent = target
        } else {
            target = SpreadsheetNavigation.normalized(target, sheet: sheet)
            anchor = target
            extent = target
        }
        applySelection(reveal: true)
        return true
    }

    @objc public func copy(_ sender: Any?) {
        guard let sheet, let range = renderer?.selection?.range,
              let text = SpreadsheetNavigation.copyText(range: range, sheet: sheet)
        else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private final class FlippedSpacerView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
