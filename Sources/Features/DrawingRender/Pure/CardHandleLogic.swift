import CoreGraphics
import DrawingMarks
import Foundation

/// A card as the handles read it.
public struct DraggableCard: Sendable, Hashable {
    public struct Window: Sendable, Hashable {
        public var box: Box
        public var titleBarHeight: Double
        public var scale: Double
        public var isFullScreen: Bool
        public var title: String
        public var holds3DFigure: Bool

        public init(box: Box, titleBarHeight: Double, scale: Double, isFullScreen: Bool, title: String, holds3DFigure: Bool) {
            self.box = box
            self.titleBarHeight = titleBarHeight
            self.scale = scale
            self.isFullScreen = isFullScreen
            self.title = title
            self.holds3DFigure = holds3DFigure
        }
    }

    public var box: Box
    public var marks: [Int]
    public var units: [Int]
    public var window: Window?

    public init(box: Box, marks: [Int], units: [Int], window: Window?) {
        self.box = box
        self.marks = marks
        self.units = units
        self.window = window
    }

    public init(_ card: DrawingCard) {
        self.init(
            box: card.box, marks: card.marks, units: card.nodes,
            window: card.window.map { Window(box: $0.box, titleBarHeight: $0.header, scale: $0.scale, isFullScreen: $0.isZoomed, title: $0.title, holds3DFigure: $0.has3D) })
    }

    /// Box w≥8, h≥8, non-empty marks.
    public var isDraggable: Bool { box.w >= 8 && box.h >= 8 && !marks.isEmpty }
}

public enum CardPress: Sendable, Hashable {
    case none
    case button(WindowChromeLayout.Button)
    case download
    case drag
    case outsideFullScreenCard
    case titleBarDoubleClick
}

public enum CardCursor: Sendable, Hashable { case arrow, pointingHand, openHand, closedHand }

/// Screen rects of a card's handle, in AppKit screen coordinates.
public struct CardHandleLayout: Sendable, Equatable {
    public static let buttonSide = 12.0
    public static let downloadSide = 20.0
    public static let buttonHitGrowth = 2.5
    public static let downloadHitGrowth = 2.0
    public static let titleBarDragGrowth = 3.0
    public static let buttonGroupHoverGrowth = 3.0
    public static let revealGrowth = 2.0
    public static let revealDuration = 0.16
    public static let hideDuration = 0.26
    public static let doneDuration = 1.6
    /// Probe that finds the card under a point.
    public static let probeGrowth = 6.0
    public static let panelGrowth = 2.0

    public var panelFrame: CGRect
    public var cardRect: CGRect
    public var buttons: [(button: WindowChromeLayout.Button, rect: CGRect)]
    public var titleBarRect: CGRect?
    public var downloadRect: CGRect?
    public var isFullScreen: Bool
    public var canGoFullScreen: Bool

    public static func == (a: CardHandleLayout, b: CardHandleLayout) -> Bool {
        a.panelFrame == b.panelFrame && a.cardRect == b.cardRect && a.titleBarRect == b.titleBarRect && a.downloadRect == b.downloadRect
            && a.isFullScreen == b.isFullScreen && a.canGoFullScreen == b.canGoFullScreen && a.buttons.map(\.button) == b.buttons.map(\.button) && a.buttons.map(\.rect) == b.buttons.map(\.rect)
    }

    public init(card: DraggableCard, mapping: CanvasScreenMapping) {
        let s = mapping.scale
        let cardRect = mapping.screenRect(card.box.cgRect)
        self.cardRect = cardRect
        guard let window = card.window else {
            panelFrame = cardRect.insetBy(dx: -CardHandleLayout.panelGrowth, dy: -CardHandleLayout.panelGrowth)
            buttons = []
            titleBarRect = nil
            downloadRect = nil
            isFullScreen = false
            canGoFullScreen = false
            return
        }
        // Full screen: the panel is the display, so a click outside the card reaches it.
        panelFrame = window.isFullScreen ? mapping.displayFrame : cardRect.insetBy(dx: -CardHandleLayout.panelGrowth, dy: -CardHandleLayout.panelGrowth)
        isFullScreen = window.isFullScreen
        canGoFullScreen = !window.holds3DFigure || window.isFullScreen
        let scale = window.scale
        let chromeU = scale / Swift.max(s, 0.0001)
        let box = window.box.cgRect
        func square(_ centre: CGPoint, _ side: Double) -> CGRect {
            let c = mapping.screenPoint(centre)
            return CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side)
        }
        var shown: [(WindowChromeLayout.Button, CGRect)] = []
        for button in WindowChromeLayout.Button.allCases where button.isShownOnCards {
            if button == .fullScreen, !canGoFullScreen { continue }
            let centre = WindowChromeLayout.buttonCentre(button, box: box, titleBarHeight: window.titleBarHeight, u: chromeU)
            shown.append((button, square(centre, CardHandleLayout.buttonSide * scale)))
        }
        buttons = shown.map { (button: $0.0, rect: $0.1) }
        downloadRect = square(WindowChromeLayout.downloadCentre(box: box, titleBarHeight: window.titleBarHeight, u: chromeU), CardHandleLayout.downloadSide * scale)
        titleBarRect = mapping.screenRect(CGRect(x: box.minX, y: box.minY, width: box.width, height: window.titleBarHeight))
    }

    /// In order: button, download, then double click, drag region, or full-screen outside.
    public func press(at p: CGPoint, clickCount: Int) -> CardPress {
        for item in buttons where item.rect.insetBy(dx: -CardHandleLayout.buttonHitGrowth, dy: -CardHandleLayout.buttonHitGrowth).contains(p) {
            return .button(item.button)
        }
        if let d = downloadRect, d.insetBy(dx: -CardHandleLayout.downloadHitGrowth, dy: -CardHandleLayout.downloadHitGrowth).contains(p) { return .download }
        let doubleOnBar = clickCount == 2 && (titleBarRect?.contains(p) ?? false)
        if !isFullScreen {
            if doubleOnBar, canGoFullScreen { return .titleBarDoubleClick }
            if isInDragRegion(p) { return .drag }
            return .none
        }
        if !cardRect.contains(p) { return .outsideFullScreenCard }
        return doubleOnBar ? .titleBarDoubleClick : .none
    }

    /// The title bar grown 3 vertically, or anywhere for a card with no title bar.
    public func isInDragRegion(_ p: CGPoint) -> Bool {
        guard let bar = titleBarRect else { return true }
        return bar.insetBy(dx: 0, dy: -CardHandleLayout.titleBarDragGrowth).contains(p)
    }

    public func cursor(at p: CGPoint) -> CardCursor {
        if buttons.contains(where: { $0.rect.contains(p) }) || (downloadRect?.contains(p) ?? false) { return .pointingHand }
        if !isFullScreen, isInDragRegion(p) { return .openHand }
        return .arrow
    }

    /// Disks show while the pointer is on the card rect grown 2, or a button or drag press is active.
    public func revealsButtons(pointer p: CGPoint?, press: CardPress) -> Bool {
        switch press {
        case .button, .drag: return true
        default: break
        }
        guard let p else { return false }
        return cardRect.insetBy(dx: -CardHandleLayout.revealGrowth, dy: -CardHandleLayout.revealGrowth).contains(p)
    }

    /// Glyphs: all button rects grown 3.
    public func showsGlyphs(pointer p: CGPoint?) -> Bool {
        guard let p else { return false }
        return buttons.contains { $0.rect.insetBy(dx: -CardHandleLayout.buttonGroupHoverGrowth, dy: -CardHandleLayout.buttonGroupHoverGrowth).contains(p) }
    }
}

/// A drag in progress. Offsets in canvas units; the panels move by points.
public struct CardDragMath: Sendable, Equatable {
    public static let keepOnCanvas = 40.0
    public static let minimumMove = 0.5

    public var box: Box
    public var canvasSize: CGSize
    public var scale: Double
    public var startPointer: CGPoint

    public init(box: Box, canvasSize: CGSize, scale: Double, startPointer: CGPoint) {
        self.box = box
        self.canvasSize = canvasSize
        self.scale = scale
        self.startPointer = startPointer
    }

    /// `dx = (mouse.x−start.x)/s`, `dy = −(mouse.y−start.y)/s`, clamped so 40 units of the card stay on the canvas.
    public func offset(pointer: CGPoint) -> CGVector {
        let k = CardDragMath.keepOnCanvas
        let dx = (pointer.x - startPointer.x) / scale
        let dy = -(pointer.y - startPointer.y) / scale
        return CGVector(
            dx: clamp(dx, k - (box.x + box.w), canvasSize.width - k - box.x),
            dy: clamp(dy, k - (box.y + box.h), canvasSize.height - k - box.y))
    }

    private func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { Swift.max(lo, Swift.min(hi, v)) }

    public func panelOrigin(start: CGPoint, offset: CGVector) -> CGPoint {
        CGPoint(x: start.x + offset.dx * scale, y: start.y - offset.dy * scale)
    }

    public static func moved(_ offset: CGVector) -> Bool { abs(offset.dx) >= minimumMove || abs(offset.dy) >= minimumMove }
}

/// Window button disk colours and geometry. Rects are y-up view rects.
public enum CardDiskArt {
    public struct Colours: Sendable, Hashable {
        public var fill: CSSColor
        public var stroke: CSSColor
        public var glyph: CSSColor
    }

    public static let shineAlpha = 0.32
    public static let pressedAlpha = 0.18
    public static let glyphAlpha = 0.8

    private static func hex(_ s: String) -> CSSColor {
        if case .colour(let c) = CSSColor.parse(s) { return c }
        return CSSColor(red: 0, green: 0, blue: 0)
    }

    public static func colours(_ b: WindowChromeLayout.Button) -> Colours {
        switch b {
        case .close: return Colours(fill: hex("#FF736A"), stroke: hex("#C15852"), glyph: hex("#4D0000"))
        case .pin: return Colours(fill: hex("#FEBC2E"), stroke: hex("#D19B26"), glyph: hex("#6B4500"))
        case .fullScreen: return Colours(fill: hex("#19C332"), stroke: hex("#14A02A"), glyph: hex("#004D00"))
        }
    }

    /// The pin is the SF Symbol `pin.fill`, or `pin.slash.fill` where the card is already pinned (its edge view and the
    /// Show Big viewer pass that flag), weight heavy, palette glyph colour.
    public static func pinSymbolName(isPinned: Bool) -> String { isPinned ? "pin.slash.fill" : "pin.fill" }

    public static func pinPointSize(side w: Double) -> Double { Swift.max(5, 0.48 * w) }

    public static func strokeWidth(side w: Double) -> Double { w / 24 }

    /// `(minX+0.2w, top+0.08h, 0.6w, 0.42h)`, with `top` the visual top.
    public static func shineRect(_ r: CGRect, flipped: Bool) -> CGRect {
        let h = 0.42 * r.height
        let y = flipped ? r.minY + 0.08 * r.height : r.maxY - 0.08 * r.height - h
        return CGRect(x: r.minX + 0.2 * r.width, y: y, width: 0.6 * r.width, height: h)
    }

    public static func closeGlyph(centre c: CGPoint, side w: Double) -> (segments: [(CGPoint, CGPoint)], lineWidth: Double) {
        let a = 0.2 * w
        return ([(CGPoint(x: c.x - a, y: c.y - a), CGPoint(x: c.x + a, y: c.y + a)), (CGPoint(x: c.x - a, y: c.y + a), CGPoint(x: c.x + a, y: c.y - a))], Swift.max(1, 0.11 * w))
    }

    /// Two filled right triangles, for `s = −1, 1`: corner at `(cx+s·o, cy+s·o)`, legs `0.3w`. Windowed `o = 0.27w`, legs inward; full screen `o = 0.06w`, legs outward.
    public static func fullScreenTriangles(centre c: CGPoint, side w: Double, isFullScreen: Bool) -> [[CGPoint]] {
        let o = (isFullScreen ? 0.06 : 0.27) * w
        let leg = 0.3 * w
        return [-1.0, 1.0].map { s in
            let corner = CGPoint(x: c.x + s * o, y: c.y + s * o)
            let dir = isFullScreen ? s : -s
            return [corner, CGPoint(x: corner.x + dir * leg, y: corner.y), CGPoint(x: corner.x, y: corner.y + dir * leg)]
        }
    }

    /// `k = w/20`, `max(1, 1.5k)`, y-down about the centre.
    public static func downloadArrow(centre c: CGPoint, side w: Double) -> (polylines: [[CGPoint]], lineWidth: Double) {
        let k = w / 20
        let p = { (x: Double, y: Double) in CGPoint(x: c.x + x * k, y: c.y + y * k) }
        return ([
            [p(0, -5.5), p(0, 1.8)],
            [p(-3.2, -1.4), p(0, 1.8), p(3.2, -1.4)],
            [p(-5.5, 1.5), p(-5.5, 5.2), p(5.5, 5.2), p(5.5, 1.5)],
        ], Swift.max(1, 1.5 * k))
    }

    public static func downloadDone(centre c: CGPoint, side w: Double) -> [CGPoint] {
        let k = w / 20
        return [CGPoint(x: c.x - 4.5 * k, y: c.y + 0.2 * k), CGPoint(x: c.x - 1.4 * k, y: c.y + 3.3 * k), CGPoint(x: c.x + 4.8 * k, y: c.y - 3.4 * k)]
    }

    /// Hover or press background: rounded `0.3h`, black α0.06 / 0.12. Stroke gray 0.2, α0.5 idle, α0.85 active.
    public static func downloadBackgroundAlpha(pressed: Bool, hovering: Bool) -> Double { pressed ? 0.12 : hovering ? 0.06 : 0 }
    public static func downloadStrokeAlpha(active: Bool) -> Double { active ? 0.85 : 0.5 }
}

/// The box comes back in points, y down, and is cached per `"name size"`. With no ink, the caller uses the image's own
/// box.
public enum SymbolInk {
    public static let scanScale = 4.0
    public static let alphaThreshold: UInt8 = 25

    /// The ink box in points, y down, from a scan `width × height` pixels at `scanScale`. Nil when nothing reaches the threshold.
    public static func inkBounds(width: Int, height: Int, alphaAt: (Int, Int) -> UInt8) -> CGRect? {
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0..<Swift.max(height, 0) {
            for x in 0..<Swift.max(width, 0) where alphaAt(x, y) >= alphaThreshold {
                minX = Swift.min(minX, x); maxX = Swift.max(maxX, x)
                minY = Swift.min(minY, y); maxY = Swift.max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return CGRect(x: Double(minX) / scanScale, y: Double(minY) / scanScale, width: Double(maxX - minX + 1) / scanScale, height: Double(maxY - minY + 1) / scanScale)
    }

    /// Where the image goes so its ink's centre sits on `centre`. `ink` is y down; `flipped` says whether the drawing
    /// context is y down.
    public static func drawOrigin(centre: CGPoint, ink: CGRect?, imageSize: CGSize) -> (flipped: CGPoint, unflipped: CGPoint) {
        let box = ink ?? CGRect(origin: .zero, size: imageSize)
        let x = centre.x - box.midX
        return (CGPoint(x: x, y: centre.y - box.midY), CGPoint(x: x, y: centre.y - (imageSize.height - box.midY)))
    }
}
