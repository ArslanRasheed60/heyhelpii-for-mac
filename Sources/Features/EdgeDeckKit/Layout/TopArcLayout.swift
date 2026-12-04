import CoreGraphics
import Foundation

public struct TopArcScreenMetrics: Equatable, Sendable {
    public var panelSize: CGSize
    public var menuBarHeight: CGFloat
    public var hardwareNotch: CGRect?
    public var notchSurface: CGRect?

    public init(panelSize: CGSize, menuBarHeight: CGFloat, hardwareNotch: CGRect? = nil, notchSurface: CGRect? = nil) {
        self.panelSize = panelSize
        self.menuBarHeight = menuBarHeight
        self.hardwareNotch = hardwareNotch
        self.notchSurface = notchSurface
    }

    public static let fallback = TopArcScreenMetrics(panelSize: CGSize(width: 1512, height: 982), menuBarHeight: 32)

    /// What `NSScreen` reports, so this stays free of AppKit.
    public struct ScreenInputs: Equatable, Sendable {
        public var frame: CGRect
        public var visibleFrame: CGRect
        public var safeAreaTop: CGFloat
        public var auxiliaryTopLeftArea: CGRect?
        public var auxiliaryTopRightArea: CGRect?
        public var statusBarThickness: CGFloat

        public init(frame: CGRect, visibleFrame: CGRect, safeAreaTop: CGFloat, auxiliaryTopLeftArea: CGRect?, auxiliaryTopRightArea: CGRect?, statusBarThickness: CGFloat) {
            self.frame = frame
            self.visibleFrame = visibleFrame
            self.safeAreaTop = safeAreaTop
            self.auxiliaryTopLeftArea = auxiliaryTopLeftArea
            self.auxiliaryTopRightArea = auxiliaryTopRightArea
            self.statusBarThickness = statusBarThickness
        }
    }

    /// Read in part.
    public init(screen: ScreenInputs, notchSurface: CGRect? = nil) {
        panelSize = screen.frame.size
        menuBarHeight = max(screen.safeAreaTop, screen.frame.maxY - screen.visibleFrame.maxY, screen.statusBarThickness)
        hardwareNotch = Self.hardwareNotch(screen: screen)
        self.notchSurface = notchSurface
    }

    public static func hardwareNotch(screen: ScreenInputs) -> CGRect? {
        guard screen.safeAreaTop > 1, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return nil }
        let gap = right.minX - left.maxX
        guard gap > 80 else { return nil }
        return CGRect(x: left.maxX - screen.frame.minX, y: 0, width: gap, height: screen.safeAreaTop).integral
    }

    public var notchRect: CGRect? { notchSurface ?? hardwareNotch }

    public static func isNotchExpanded(notchSize: CGSize, compactSize: CGSize) -> Bool {
        notchSize.width > compactSize.width + 6 || notchSize.height > compactSize.height + 4
    }
}

public struct DeckPlacement: Equatable, Sendable {
    public var center: CGPoint
    public var scale: CGFloat
    public var degrees: Double
    public var opacity: Double
    public var z: Double

    public init(center: CGPoint, scale: CGFloat, degrees: Double, opacity: Double, z: Double) {
        self.center = center
        self.scale = scale
        self.degrees = degrees
        self.opacity = opacity
        self.z = z
    }

    /// Unrotated frame of the scaled design card.
    public var frame: CGRect {
        let width = TopArcLayout.cardSize.width * scale
        let height = TopArcLayout.cardSize.height * scale
        return CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    }
}

public enum TopArcLayout {
    public static let cardSize = CGSize(width: 494, height: 314)
    public static let referenceWidth: CGFloat = 1512
    public static let widths: [CGFloat] = [0.70, 0.27, 0.20, 0.16]
    public static let offsets: [CGFloat] = [0, 275, 400, 510]
    public static let lifts: [CGFloat] = [0, 8, 15, 22]
    public static let opacities: [Double] = [1, 1, 1, 0]
    public static let maxRank = 3

    public static func k(_ metrics: TopArcScreenMetrics) -> CGFloat {
        min(1, metrics.panelSize.width / referenceWidth, (metrics.panelSize.height - 120) / 760)
    }

    public static func fit(_ metrics: TopArcScreenMetrics) -> CGFloat { 0.15 * k(metrics) + 0.85 }

    public static func topY(_ metrics: TopArcScreenMetrics) -> CGFloat {
        let frontHeight = cardSize.height * (widths[0] * fit(metrics))
        return max(metrics.menuBarHeight + 6, (metrics.notchSurface?.maxY ?? 0) - 22 - 44 - frontHeight)
    }

    /// Screen-space collapse point.
    public static func anchor(_ metrics: TopArcScreenMetrics) -> CGPoint {
        let notch = metrics.notchRect
        return CGPoint(
            x: notch?.midX ?? metrics.panelSize.width / 2,
            y: max(notch?.maxY ?? metrics.menuBarHeight, metrics.menuBarHeight) - 8
        )
    }

    public static func placement(index: Int, front: Int, hovered: Int?, metrics: TopArcScreenMetrics, isOpen: Bool) -> DeckPlacement {
        let width = metrics.panelSize.width
        let kValue = k(metrics)
        let fitValue = fit(metrics)
        let xScale = min(1.3, max(0.7, width / referenceWidth))
        let delta = index - front
        let rank = min(abs(delta), maxRank)
        let base = widths[rank] * fitValue
        let isPeek = hovered == index && delta != 0 && opacities[rank] > 0
        let scale = isPeek ? max(base, 0.44 * fitValue) : base
        let anchorPoint = anchor(metrics)
        let z = 10 - Double(rank)

        guard isOpen else {
            return DeckPlacement(center: anchorPoint, scale: scale * 0.2, degrees: 0, opacity: 0, z: z)
        }

        let room = delta < 0 ? anchorPoint.x - 16 : (width - 16) - anchorPoint.x
        let needed = 400 * xScale + cardSize.width * (0.20 * fitValue) / 2
        let squeeze = min(1, max(0.55, room / needed))
        let extra = isPeek ? cardSize.width * (scale - base) / 2 : 0
        let dx = offsets[rank] * xScale * squeeze + extra
        let y0 = topY(metrics) - lifts[rank] * kValue + (isPeek ? 10 * kValue : 0)
        let clamped = Double(max(-3, min(3, delta)))
        let degrees = -clamped * 4.5 * (isPeek ? 0.35 : 1)
        let x = delta < 0 ? anchorPoint.x - dx : anchorPoint.x + dx
        return DeckPlacement(
            center: CGPoint(x: x, y: y0 + cardSize.height * scale / 2),
            scale: scale,
            degrees: degrees,
            opacity: opacities[rank],
            z: z
        )
    }

    /// The part of a fanned card the pointer can reach, at least 6 pt wide.
    public static func exposedFace(index: Int, front: Int, hovered: Int?, metrics: TopArcScreenMetrics) -> CGRect {
        let frame = placement(index: index, front: front, hovered: hovered, metrics: metrics, isOpen: true).frame
        let delta = index - front
        guard delta != 0 else { return frame }
        let neighbor = placement(index: delta < 0 ? index + 1 : index - 1, front: front, hovered: hovered, metrics: metrics, isOpen: true).frame
        if delta < 0 {
            return CGRect(x: frame.minX, y: frame.minY, width: max(6, neighbor.minX - frame.minX), height: frame.height)
        }
        let width = max(6, frame.maxX - neighbor.maxX)
        return CGRect(x: frame.maxX - width, y: frame.minY, width: width, height: frame.height)
    }

    public static func isRendered(index: Int, front: Int, hovered: Int?) -> Bool {
        abs(index - front) <= maxRank || index == hovered
    }

    public static func frontIndex(focus: Int?, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return max(0, min(count - 1, focus ?? (count - 1) / 2))
    }

    public static func railFrame(count: Int, front: Int, hovered: Int?, metrics: TopArcScreenMetrics) -> CGRect {
        var union = CGRect.null
        for index in 0..<max(count, 0) where isRendered(index: index, front: front, hovered: hovered) {
            let placement = placement(index: index, front: front, hovered: hovered, metrics: metrics, isOpen: true)
            if placement.opacity > 0 { union = union.union(placement.frame) }
        }
        return union.isNull ? .zero : union
    }

    public static func topStrip(_ metrics: TopArcScreenMetrics) -> CGRect {
        CGRect(x: 0, y: 0, width: metrics.panelSize.width, height: topY(metrics))
    }

    public static func fallbackNotchRect(_ metrics: TopArcScreenMetrics) -> CGRect {
        CGRect(x: metrics.panelSize.width / 2 - 110, y: 0, width: 220, height: max(8, 0.6 * metrics.menuBarHeight))
    }

    public static func notchHitRect(_ metrics: TopArcScreenMetrics) -> CGRect {
        (metrics.notchSurface ?? fallbackNotchRect(metrics)).insetBy(dx: -6, dy: -6)
    }

    /// Front card bottom + 90.
    public static func backgroundHeight(_ metrics: TopArcScreenMetrics) -> CGFloat {
        topY(metrics) + cardSize.height * (widths[0] * fit(metrics)) + 90
    }

    public struct OverflowPill: Equatable, Sendable {
        public enum Side: String, Sendable { case left, right }
        public var side: Side
        public var count: Int
        public var center: CGPoint
        public var targetIndex: Int
        /// Preference name: `more:up` for left, `more:down` for right.
        public var frameName: String { side == .left ? "more:up" : "more:down" }
    }

    public static func overflowPills(count: Int, front: Int, hovered: Int?, metrics: TopArcScreenMetrics) -> [OverflowPill] {
        var pills: [OverflowPill] = []
        let left = max(0, front - 2)
        if left > 0 {
            let card = placement(index: front - 2, front: front, hovered: hovered, metrics: metrics, isOpen: true).frame
            pills.append(OverflowPill(side: .left, count: left, center: CGPoint(x: max(52, card.minX - 46), y: card.midY), targetIndex: front - 3))
        }
        let right = max(0, (count - 1) - (front + 2))
        if right > 0 {
            let card = placement(index: front + 2, front: front, hovered: hovered, metrics: metrics, isOpen: true).frame
            pills.append(OverflowPill(side: .right, count: right, center: CGPoint(x: min(metrics.panelSize.width - 52, card.maxX + 46), y: card.midY), targetIndex: front + 3))
        }
        return pills
    }
}
