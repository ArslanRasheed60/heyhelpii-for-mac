import CoreGraphics
import Foundation

public enum PinnedCardLayout {
    // MARK: Stack

    public static let defaultSize = CGSize(width: 150, height: 110)
    /// The stack panel's width, a computed property returning 444. Its right edge is the visible frame's right edge.
    public static let stackWidth = 444.0
    /// A resting card's left edge is `444 − 30`, so 30 points of it show at the side of the screen. Hovering brings it
    /// out.
    public static let peek = 30.0
    public static let firstRowTop = 56.0
    public static let rowGap = 10.0
    /// No screen: a 1440×900 visible frame at the origin.
    public static let fallbackVisibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
    /// Stack panel level, `setLevel:` 3 (`.floating`).
    public static let stackLevel = 3
    /// Newest first, eight at most (`while count ≥ 9 removeLast`), nothing 4 points or smaller either way.
    public static let limit = 8
    public static let minimumSide = 4.0

    // MARK: Card view

    /// Layer shadow of a card at the edge: black α0.2, radius 10, offset (0, −6); the shadow path is the bounds rounded
    /// `10·s`.
    public static let viewShadow = (opacity: 0.2, radius: 10.0, offsetY: -6.0)
    public static let cornerRadius = 10.0
    public static let buttonSide = 12.0
    public static let buttonInset = 1.0
    public static let titleBarHeight = 28.0
    /// A press hits a glyph within 5 of its rect. Glyphs show while the pointer is on all of them grown 4 or 6.
    public static let buttonHitGrowth = 5.0
    public static let buttonGroupGrowth = 4.0
    public static let viewerButtonGroupGrowth = 6.0
    /// Black α0.18 oval under a pressed glyph.
    public static let pressedAlpha = 0.18

    // MARK: Hover

    /// The relayout: 0.32 s, or 0 under reduce motion or when not animated, curve `(0.2, 0.9, 0.25, 1)`, implicit
    /// animation allowed.
    public static let hoverDuration = 0.32
    public static let hoverCurve = (0.2, 0.9, 0.25, 1.0)
    /// The pointer watch runs every 0.08 s; outside the expanded card grown 24 for more than 0.35 s it folds back.
    public static let pointerWatchInterval = 0.08
    public static let leaveGrace = 0.35
    public static let pointerWatchGrowth = 24.0
    public static let expandedMaxWidth = 400.0
    public static let expandedMaxHeightShare = 0.7
    public static let expandedRightMargin = 18.0
    public static let expandedEdgeMargin = 8.0

    // MARK: Removal

    /// Unpin: 0.22 s (0 under reduce motion) to alpha 0 and the frame moved 444 right, then removed; with nothing left
    /// the panel goes 0.3 s later.
    public static let removeDuration = 0.22
    public static let emptyOrderOutDelay = 0.3

    // MARK: Flight and settle

    /// The flight's default duration argument.
    public static let flightDuration = 0.55
    public static let flightCurve = (0.3, 0.0, 0.2, 1.0)
    public static let flightLevel = 999
    public static let flightShadow = (opacity: 0.25, radius: 14.0, offsetY: -8.0)
    /// Used only when the flight fades out; the pin's call passes `false`, so the pin flight keeps full opacity.
    public static let flightFadeOpacities = [1.0, 1.0, 0.0]
    public static let flightFadeKeyTimes = [0.0, 0.7, 1.0]
    /// `transform.translation.x` `0, −9, 0` at `0, 0.4, 1`, 0.4 s, ease out then ease in, key `settle`; skipped under
    /// reduce motion.
    public static let settleValues = [0.0, -9.0, 0.0]
    public static let settleKeyTimes = [0.0, 0.4, 1.0]
    public static let settleDuration = 0.4

    // MARK: Viewer

    /// Show Big: a screen-sized panel at level 4 over a black α0.42 backdrop; fade in 0.22 s (0 under reduce motion),
    /// out 0.18 s.
    public static let viewerLevel = 4
    public static let viewerBackdropAlpha = 0.42
    public static let viewerFade = 0.22
    public static let viewerFadeOut = 0.18
    public static let viewerInset = CGSize(width: 64, height: 56)
    public static let viewerShadow = (opacity: 0.3, radius: 24.0, offsetY: -12.0)

    // MARK: Geometry

    public static func thumbnailScale(_ size: CGSize) -> Double {
        Swift.min(150 / size.width, Swift.min(110 / size.height, 1))
    }

    /// Row tops for scaled heights: first 56, next `+scaledH + 10`.
    public static func rowTops(heights: [Double]) -> [Double] {
        var top = firstRowTop
        return heights.map { h in
            defer { top += h + rowGap }
            return top
        }
    }

    /// The stack panel: the visible frame's right 444 points, full height.
    public static func panelFrame(visibleFrame: CGRect?) -> CGRect {
        let visible = visibleFrame ?? fallbackVisibleFrame
        return CGRect(x: visible.maxX - stackWidth, y: visible.minY, width: stackWidth, height: visible.height)
    }

    /// A card at rest, in the flipped stack view: `x = 444 − 30`, `y = 56 + Σ(earlier scaled heights + 10)`, its
    /// thumbnail size.
    public static func slotFrame(sizes: [CGSize], index: Int) -> CGRect {
        guard sizes.indices.contains(index) else { return .zero }
        let heights = sizes.map { $0.height * thumbnailScale($0) }
        let top = rowTops(heights: Array(heights.prefix(index + 1))).last ?? firstRowTop
        let s = thumbnailScale(sizes[index])
        return CGRect(x: stackWidth - peek, y: top, width: sizes[index].width * s, height: sizes[index].height * s)
    }

    public static func hoverScale(_ size: CGSize, panelHeight H: Double) -> Double {
        Swift.min(1, Swift.min(expandedMaxWidth / size.width, expandedMaxHeightShare * H / size.height))
    }

    /// `x = anchorMaxX − 18 − scaledW`, `y = min(max(rowMidY − scaledH/2, 8), max(8, H − scaledH − 8))`.
    public static func hoverOrigin(anchorMaxX: Double, rowMidY: Double, scaled: CGSize, panelHeight H: Double) -> CGPoint {
        let low = Swift.max(rowMidY - scaled.height / 2, expandedEdgeMargin)
        let high = Swift.max(expandedEdgeMargin, H - scaled.height - expandedEdgeMargin)
        return CGPoint(x: anchorMaxX - expandedRightMargin - scaled.width, y: Swift.min(low, high))
    }

    /// The hovered card, out from the edge: scaled by `hoverScale`, 18 from the stack's right, centred on its row and
    /// kept 8 inside.
    public static func expandedFrame(sizes: [CGSize], index: Int, stackHeight H: Double) -> CGRect {
        guard sizes.indices.contains(index) else { return .zero }
        let k = hoverScale(sizes[index], panelHeight: H)
        let scaled = CGSize(width: sizes[index].width * k, height: sizes[index].height * k)
        let origin = hoverOrigin(anchorMaxX: stackWidth, rowMidY: slotFrame(sizes: sizes, index: index).midY, scaled: scaled, panelHeight: H)
        return CGRect(origin: origin, size: scaled)
    }

    /// A rect of the flipped stack view on screen (y up).
    public static func screenRect(ofStackRect r: CGRect, panelFrame: CGRect) -> CGRect {
        CGRect(x: panelFrame.minX + r.minX, y: panelFrame.maxY - r.maxY, width: r.width, height: r.height)
    }

    /// Where an unpinned card slides to.
    public static func removalFrame(_ frame: CGRect) -> CGRect { frame.offsetBy(dx: stackWidth, dy: 0) }

    public static func flightArc(from a: CGPoint, to b: CGPoint) -> Double {
        Swift.min(80, Swift.max(30, 0.12 * hypot(b.x - a.x, b.y - a.y)))
    }

    /// The flight's path, y up: from the source rect's centre, a quadratic curve to the target's centre with its
    /// control point at the centres' midpoint in x and `max(y₀, y₁) + arc` in y.
    public static func flightPath(from source: CGRect, to target: CGRect) -> (start: CGPoint, control: CGPoint, end: CGPoint) {
        let a = CGPoint(x: source.midX, y: source.midY)
        let b = CGPoint(x: target.midX, y: target.midY)
        return (a, CGPoint(x: (a.x + b.x) / 2, y: Swift.max(a.y, b.y) + flightArc(from: a, to: b)), b)
    }

    /// Fit box is the visible frame inset (64, 56); `min(boxW/w, boxH/h, max(native/w, 1))`.
    public static func viewerScale(_ size: CGSize, nativeWidth: Double, visibleFrame: CGRect) -> Double {
        let box = visibleFrame.insetBy(dx: viewerInset.width, dy: viewerInset.height)
        return Swift.min(box.width / size.width, Swift.min(box.height / size.height, Swift.max(nativeWidth / size.width, 1)))
    }

    /// The viewer card's frame, centred in the fit box. `visibleFrame` is in the viewer panel's coordinates.
    public static func viewerFrame(_ size: CGSize, nativeWidth: Double, visibleFrame: CGRect) -> CGRect {
        let k = viewerScale(size, nativeWidth: nativeWidth, visibleFrame: visibleFrame)
        let box = visibleFrame.insetBy(dx: viewerInset.width, dy: viewerInset.height)
        let w = size.width * k, h = size.height * k
        return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
    }

    /// Image pixels per point at the screen's scale: `width ÷ max(1, backingScale)`.
    public static func nativeWidth(pixelWidth: Int, backingScale: Double) -> Double { Double(pixelWidth) / Swift.max(1, backingScale) }

    /// `s` for a view showing a card of width `cardWidth`: `bounds.width / max(cardWidth, 1)`.
    public static func viewScale(bounds: CGRect, cardWidth: Double) -> Double { bounds.width / Swift.max(cardWidth, 1) }

    /// The three glyph rects of a card view, y down.
    public static func buttonRects(bounds: CGRect, cardWidth: Double) -> [(button: WindowChromeLayout.Button, rect: CGRect)] {
        let s = viewScale(bounds: bounds, cardWidth: cardWidth)
        let box = bounds.insetBy(dx: buttonInset * s, dy: buttonInset * s)
        let side = buttonSide * s
        return WindowChromeLayout.Button.allCases.map { button in
            let c = WindowChromeLayout.buttonCentre(button, box: box, titleBarHeight: titleBarHeight * s, u: s)
            return (button, CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side))
        }
    }

    /// The glyph under `p`, rects grown 5.
    public static func button(at p: CGPoint, in rects: [(button: WindowChromeLayout.Button, rect: CGRect)]) -> WindowChromeLayout.Button? {
        rects.first { $0.rect.insetBy(dx: -buttonHitGrowth, dy: -buttonHitGrowth).contains(p) }?.button
    }

    /// All glyph rects together, grown `growth`.
    public static func buttonGroupRect(_ rects: [(button: WindowChromeLayout.Button, rect: CGRect)], growth: Double) -> CGRect {
        rects.map(\.rect).reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -growth, dy: -growth)
    }
}

/// What a press on a card at the edge asks the stack for.
public enum PinnedCardAction: Sendable, Equatable {
    case none
    /// Bring the card out.
    case expand
    case unpin
    case showBig
}

/// `PinnedCardView`'s press, free of AppKit. Glyphs answer only while the card is out.
public struct PinnedCardViewPress: Sendable, Equatable {
    public private(set) var pressedButton: WindowChromeLayout.Button?
    public private(set) var pressStartedOnBody = false

    public init() {}

    /// On a glyph, remember it; on the body, a double click on a card that is out shows it big.
    public mutating func mouseDown(at p: CGPoint, clickCount: Int, isExpanded: Bool, bounds: CGRect, button hit: WindowChromeLayout.Button?) -> PinnedCardAction {
        guard isExpanded, let hit else {
            pressStartedOnBody = true
            if clickCount == 2, isExpanded, bounds.contains(p) {
                pressStartedOnBody = false
                return .showBig
            }
            return .none
        }
        pressedButton = hit
        pressStartedOnBody = false
        return .none
    }

    /// A body click released on a card at rest brings it out; a glyph released over itself acts, close and pin unpin
    /// and the full-screen glyph shows it big.
    public mutating func mouseUp(at p: CGPoint, isExpanded: Bool, bounds: CGRect, button hit: WindowChromeLayout.Button?) -> PinnedCardAction {
        guard let pressed = pressedButton else {
            defer { pressStartedOnBody = false }
            return pressStartedOnBody && bounds.contains(p) && !isExpanded ? .expand : .none
        }
        pressedButton = nil
        guard isExpanded, hit == pressed else { return .none }
        return Self.action(for: pressed)
    }

    /// The card folds back: hover and press go.
    public mutating func cancel() { pressedButton = nil }

    public static func action(for button: WindowChromeLayout.Button) -> PinnedCardAction {
        switch button {
        case .close, .pin: return .unpin
        case .fullScreen: return .showBig
        }
    }
}

/// What a viewer glyph does: close and pin dismiss the viewer and unpin the card, full screen only dismisses.
public enum PinnedCardViewerAction: Sendable, Equatable {
    case dismiss
    case dismissAndUnpin

    public init(_ button: WindowChromeLayout.Button) {
        switch button {
        case .close, .pin: self = .dismissAndUnpin
        case .fullScreen: self = .dismiss
        }
    }
}
