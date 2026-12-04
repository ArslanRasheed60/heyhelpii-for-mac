import CoreGraphics
import DrawingMarks
import Foundation

/// `ScreenDrawingWindowChrome` as numbers.
public struct WindowChromeLayout: Sendable, Equatable {
    public enum Board: String, Sendable, Hashable { case plain, dots, grid }
    public enum Button: Sendable, Hashable, CaseIterable {
        case close, pin, fullScreen

        public var isShownOnCards: Bool { true }

        /// No tooltip is set on a card handle.
        public var helpText: String {
            switch self {
            case .close: return "Close"
            case .pin: return "Pin to the side of the screen"
            case .fullScreen: return "Full screen"
            }
        }
    }

    public static let minimumSide = 16.0
    public static let defaultHeaderPoints = 28.0
    public static let defaultTintAlpha = 0.15
    public static let backgroundFallback = CSSColor(red: 0.97, green: 0.97, blue: 0.97)
    public static let tintFallback = CSSColor(red: 0.5, green: 0.5, blue: 0.5)
    public static let gradientColours = [0xD6D5D7, 0xF0F0F0, 0xD6D5D7]  // Read from assembly
    public static let shadowOpacity = 0.08
    public static let baseLineAlpha = 0.09
    public static let highlightAlpha = 0.7
    public static let dotAlpha = 0.2
    public static let gridAlpha = 0.055
    public static let titleAlpha = 0.4
    public static let titleWeight = 600
    public static let titleFamily = "system-ui"
    public static let borderStrips = 24
    public static let growthSpecCurve = CubicBezier.grow

    public var frame: CGRect
    public var u: Double
    public var titleBarHeight: Double
    public var board: Board

    /// Width and height floored at 16; `header` 0 or absent takes `28u`.
    public init(box: Box, header: Double?, board: String?, u: Double) {
        frame = CGRect(x: box.x, y: box.y, width: Swift.max(WindowChromeLayout.minimumSide, box.w), height: Swift.max(WindowChromeLayout.minimumSide, box.h))
        self.u = u
        titleBarHeight = header.flatMap { $0 > 0 ? $0 : nil } ?? WindowChromeLayout.defaultHeaderPoints * u
        self.board = Board(rawValue: board ?? "") ?? .plain
    }

    public var cornerRadius: Double { Swift.min(10 * u, Swift.min(frame.width / 2, frame.height / 2)) }
    public var head: Double { Swift.min(Swift.max(titleBarHeight, 0), frame.height) }
    public var titleBarRect: CGRect { CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: head) }
    public var bodyRect: CGRect { CGRect(x: frame.minX, y: frame.minY + head, width: frame.width, height: frame.height - head) }
    public var baseLineRect: CGRect { CGRect(x: frame.minX, y: frame.minY + head - 0.5 * u, width: frame.width, height: 0.5 * u) }
    public var topHighlightRect: CGRect { CGRect(x: frame.minX, y: frame.minY + u, width: frame.width, height: u) }
    public var shadowRadius: Double { 6 * u }
    public var shadowOffsetY: Double { 3 * u }

    public var boardStep: Double { board == .grid ? 20 * u : 16 * u }

    /// Lattice aligned to the canvas origin: `ceil(min/step)·step`, counts `floor((max−start)/step)` floored at 0.
    public var lattice: (xs: [Double], ys: [Double]) {
        guard board != .plain, bodyRect.width > 0, bodyRect.height > 0 else { return ([], []) }
        let step = boardStep
        func axis(_ lo: Double, _ hi: Double) -> [Double] {
            let start = (lo / step).rounded(.up) * step
            let count = Swift.max(0, Int(((hi - start) / step).rounded(.down)))
            return (0...count).map { start + Double($0) * step }.filter { $0 <= hi }
        }
        return (axis(bodyRect.minX, bodyRect.maxX), axis(bodyRect.minY, bodyRect.maxY))
    }

    /// Centres of the dots: lattice points inside the body inset `0.4·step`. Radius `1.1u`.
    public var dotCentres: [CGPoint] {
        guard board == .dots else { return [] }
        let inner = bodyRect.insetBy(dx: 0.4 * boardStep, dy: 0.4 * boardStep)
        let l = lattice
        var out: [CGPoint] = []
        for y in l.ys where y >= inner.minY && y <= inner.maxY {
            for x in l.xs where x >= inner.minX && x <= inner.maxX { out.append(CGPoint(x: x, y: y)) }
        }
        return out
    }

    public var dotRadius: Double { 1.1 * u }
    public var gridLineWidth: Double { 0.6 * u }

    /// Lines strictly inside the body.
    public var gridLines: (verticalXs: [Double], horizontalYs: [Double]) {
        guard board == .grid else { return ([], []) }
        let l = lattice
        return (l.xs.filter { $0 > bodyRect.minX && $0 < bodyRect.maxX }, l.ys.filter { $0 > bodyRect.minY && $0 < bodyRect.maxY })
    }

    // MARK: Title

    public var titleFontSize: Double { 13 * u }
    public var titleMaxWidth: Double { frame.width - 136 * u }

    /// Trimmed, lowercased; dropped when empty or `maxWidth ≤ 2·fs`; else cut a character at a time, trimmed, with `…`.
    public func fittedTitle(_ raw: String?, width measure: (String) -> Double) -> String? {
        let title = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if title.isEmpty || titleMaxWidth <= 2 * titleFontSize { return nil }
        var shown = title
        var kept = title
        while measure(shown) > titleMaxWidth, kept.count > 1 {
            kept.removeLast()
            kept = kept.trimmingCharacters(in: .whitespacesAndNewlines)
            shown = kept + "…"
        }
        return shown
    }

    /// `x = midX − advance/2`, baseline `y = midY + (ascent−descent)/2`, in the title bar.
    public func titleOrigin(advance: Double, ascent: Double, descent: Double) -> CGPoint {
        CGPoint(x: frame.midX - advance / 2, y: titleBarRect.midY + (ascent - descent) / 2)
    }

    // MARK: Border

    public var borderRect: CGRect { frame.insetBy(dx: u / 2, dy: u / 2) }
    public var borderRadius: Double { Swift.max(0, cornerRadius - u / 2) }

    /// Strip `i`'s alpha: `1 − 0.9·(i+0.5)/24`. Opaque at the top, 0.1 at the bottom.
    public static func borderStripAlpha(_ i: Int) -> Double {
        1 - 0.9 * (Double(i) + 0.5) / Double(borderStrips)
    }

    // MARK: Buttons

    /// `x = box.minX + (index·20 + 16)·u`, `y = box.minY + titleBarHeight/2`.
    public static func buttonCentre(_ button: Button, box: CGRect, titleBarHeight: Double, u: Double) -> CGPoint {
        let shown = Button.allCases.filter(\.isShownOnCards)
        let index = shown.firstIndex(of: button) ?? Button.allCases.firstIndex(of: button) ?? 0
        return CGPoint(x: box.minX + (Double(index) * 20 + 16) * u, y: box.minY + titleBarHeight / 2)
    }

    /// `x = box.maxX − 18u`, same y.
    public static func downloadCentre(box: CGRect, titleBarHeight: Double, u: Double) -> CGPoint {
        CGPoint(x: box.maxX - 18 * u, y: box.minY + titleBarHeight / 2)
    }
}

/// The morph's numbers: animate each tagged part from where the old rect left it.
public struct WindowGrowth: Sendable, Equatable {
    public static let duration = PainterConstants.windowGrowthDuration
    public static let curve = CubicBezier.grow

    public var old: CGRect
    public var new: CGRect

    public init(old: CGRect, new: CGRect) {
        self.old = old
        self.new = new
    }

    public var isNeeded: Bool { old != new }
    public var deltaY: Double { old.minY - new.minY }
    public var deltaMidX: Double { old.midX - new.midX }
}
