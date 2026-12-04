import CoreGraphics
import Foundation

/// A path as plain data, so outlines can be tested without drawing. `cgPath` hands it to a view.
public enum NotchPathElement: Equatable, Sendable {
    case move(CGPoint)
    case line(CGPoint)
    case quad(to: CGPoint, control: CGPoint)
    case close
}

public extension Array where Element == NotchPathElement {
    var cgPath: CGPath {
        let path = CGMutablePath()
        for element in self {
            switch element {
            case .move(let p): path.move(to: p)
            case .line(let p): path.addLine(to: p)
            case .quad(let to, let control): path.addQuadCurve(to: to, control: control)
            case .close: path.closeSubpath()
            }
        }
        return path
    }
}

public enum NotchShapeChoice: Equatable, Sendable {
    case silhouette(top: CGFloat, bottom: CGFloat)
    case pill(top: CGFloat, bottom: CGFloat, topConcavity: CGFloat)

    public func path(in rect: CGRect) -> [NotchPathElement] {
        switch self {
        case .silhouette(let top, let bottom): NotchSilhouette.silhouettePath(in: rect, top: top, bottom: bottom)
        case .pill(let top, let bottom, let c): NotchSilhouette.pillPath(in: rect, top: top, bottom: bottom, topConcavity: c)
        }
    }
}

public enum NotchSilhouette {
    public static let topCornerRadius: CGFloat = 10
    public static let horizontalInset: CGFloat = 18

    public static func bottomCornerRadius(for presentation: NotchPresentation) -> CGFloat {
        switch presentation {
        case .liveEvent: 18
        case .idle: 14
        case .onboardingPinned: 16
        case .textInput, .textResponse: 22
        }
    }

    /// `hw` is the display's top safe-area inset.
    public static func shape(hw: CGFloat, isFloatingSliver: Bool, presentation: NotchPresentation) -> NotchShapeChoice {
        let bottom = bottomCornerRadius(for: presentation)
        if hw > 1 { return .silhouette(top: topCornerRadius, bottom: bottom) }
        if isFloatingSliver { return .pill(top: bottom, bottom: bottom, topConcavity: 0) }
        return .pill(top: topCornerRadius, bottom: bottom, topConcavity: 1)
    }

    /// The frame includes a concave shoulder of `t` on each side.
    public static func silhouettePath(in r: CGRect, top: CGFloat, bottom: CGFloat) -> [NotchPathElement] {
        let limit = min(r.width, r.height) / 2
        let t = min(max(top, 0), limit)
        let b = min(max(bottom, 0), limit)
        return [
            .move(CGPoint(x: r.minX, y: r.minY)),
            .quad(to: CGPoint(x: r.minX + t, y: r.minY + t), control: CGPoint(x: r.minX + t, y: r.minY)),
            .line(CGPoint(x: r.minX + t, y: r.maxY - b)),
            .quad(to: CGPoint(x: r.minX + t + b, y: r.maxY), control: CGPoint(x: r.minX + t, y: r.maxY)),
            .line(CGPoint(x: r.maxX - t - b, y: r.maxY)),
            .quad(to: CGPoint(x: r.maxX - t, y: r.maxY - b), control: CGPoint(x: r.maxX - t, y: r.maxY)),
            .line(CGPoint(x: r.maxX - t, y: r.minY + t)),
            .quad(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - t, y: r.minY)),
            .line(CGPoint(x: r.minX, y: r.minY)),
            .close,
        ]
    }

    /// `topConcavity` animates, which morphs corners when docking.
    public static func pillPath(in r: CGRect, top: CGFloat, bottom: CGFloat, topConcavity: CGFloat) -> [NotchPathElement] {
        let limit = min(r.width, r.height) / 2
        let t = min(max(top, 0), limit)
        let b = min(max(bottom, 0), limit)
        let c = min(max(topConcavity, 0), 1)
        let bodyLeft = r.minX + t * c
        let bodyRight = r.maxX - t * c
        let capLeft = r.minX + t * (1 - c)
        let capRight = r.maxX - t * (1 - c)
        return [
            .move(CGPoint(x: capLeft, y: r.minY)),
            .line(CGPoint(x: capRight, y: r.minY)),
            .quad(to: CGPoint(x: bodyRight, y: r.minY + t), control: CGPoint(x: bodyRight, y: r.minY)),
            .line(CGPoint(x: bodyRight, y: r.maxY - b)),
            .quad(to: CGPoint(x: bodyRight - b, y: r.maxY), control: CGPoint(x: bodyRight, y: r.maxY)),
            .line(CGPoint(x: bodyLeft + b, y: r.maxY)),
            .quad(to: CGPoint(x: bodyLeft, y: r.maxY - b), control: CGPoint(x: bodyLeft, y: r.maxY)),
            .line(CGPoint(x: bodyLeft, y: r.minY + t)),
            .quad(to: CGPoint(x: capLeft, y: r.minY), control: CGPoint(x: bodyLeft, y: r.minY)),
            .close,
        ]
    }
}

public enum NotchContentAlignment: Hashable, Sendable {
    case top, center
}

/// Content paddings and chrome placement.
public enum NotchRootLayout {
    public static func topPadding(hw: CGFloat, presentation: NotchPresentation) -> CGFloat {
        if hw <= 1 {
            return presentation == .textInput ? 34 : 6
        }
        switch presentation {
        case .textInput, .textResponse: return hw + 6
        default: return 6
        }
    }

    public static func bottomPadding(hw: CGFloat, presentation: NotchPresentation) -> CGFloat {
        if case .liveEvent = presentation {
            return topPadding(hw: hw, presentation: presentation)
        }
        return NotchSilhouette.bottomCornerRadius(for: presentation) / 2 + 4
    }

    public static func contentAlignment(hw: CGFloat, presentation: NotchPresentation) -> NotchContentAlignment {
        if case .liveEvent = presentation { return .center }
        return .top
    }

    /// Surfaces receive `W − 2·inset`.
    public static func availableWidth(frameWidth: CGFloat) -> CGFloat {
        frameWidth - 2 * NotchSilhouette.horizontalInset
    }

    /// The peek's voice pill.
    public static func voicePillTopPadding(hw: CGFloat) -> CGFloat {
        hw > 1 ? max(0, hw - 6) + 2 : 4
    }

    public static let composerTrailingPadding: CGFloat = 26 // inset + 8

    public static func composerTopPadding(hw: CGFloat) -> CGFloat {
        let head = hw <= 1 ? 30 : hw
        return max(3, (head - 20) / 2)
    }

    /// Top seam when not floating, capsule outline when floating.
    public static func showsTopSeam(isFloatingSliver: Bool) -> Bool { !isFloatingSliver }
    public static func showsSliverOutline(isFloatingSliver: Bool) -> Bool { isFloatingSliver }

    /// Composer row selection: `textMode` tutorial step shows the 3 s ring close button.
    public static let tutorialComposerCountdownSeconds: Double = 3
}

/// `visibleSilhouetteRect` uses host coordinates with no y flip.
public enum NotchHitTesting {
    /// True when the view should defer to `super`; false means return nil.
    public static func acceptsPoint(_ point: CGPoint, visibleSilhouetteRect rect: CGRect) -> Bool {
        rect.isEmpty || rect.contains(point)
    }

    public static func acceptsFileDrag(
        sourceIsOwnNotchView: Bool, shouldAcceptFileDrops: Bool, location: CGPoint,
        visibleSilhouetteRect rect: CGRect, pasteboardHasFileURLs: Bool
    ) -> Bool {
        !sourceIsOwnNotchView && shouldAcceptFileDrops && rect.contains(location) && pasteboardHasFileURLs
    }
}

/// `NotchLibraryModeSwitch`, visibly "Read aloud". Persisted as `HelpiiLibraryModeEnabled`.
public struct NotchLibraryModeSwitch: Equatable, Sendable {
    public static let tooltipDelay: TimeInterval = 0.25
    public static let accessibilityLabel = "Read answers aloud"
    public static let accessibilityHint = "When on, HeyHelpii reads its answers aloud too."
    public static let tooltipTitle = "Read aloud"

    public var isOn: Bool
    public private(set) var isHovered = false
    public private(set) var isShowingTooltip = false
    public private(set) var tooltipDeadline: Date?

    public init(isOn: Bool = false) {
        self.isOn = isOn
    }

    public mutating func click() {
        isOn.toggle()
        tooltipDeadline = nil
        isShowingTooltip = false
    }

    public mutating func setHovering(_ hovering: Bool, now: Date) {
        isHovered = hovering
        if hovering {
            tooltipDeadline = now.addingTimeInterval(Self.tooltipDelay)
        } else {
            tooltipDeadline = nil
            isShowingTooltip = false
        }
    }

    public mutating func tick(now: Date) {
        guard let tooltipDeadline, now >= tooltipDeadline else { return }
        self.tooltipDeadline = nil
        isShowingTooltip = true
    }

    public mutating func disappeared() {
        tooltipDeadline = nil
    }

    public var accessibilityValue: String { isOn ? "On" : "Off" }
    public static func glyphSize(buttonDiameter: CGFloat) -> CGFloat { buttonDiameter < 26 ? 10 : 12 }
    /// Glyph color as `(white, opacity)`: on black 0.82; off white 0.75 hovered, 0.5 otherwise.
    public var glyphColor: (white: Double, opacity: Double) {
        if isOn { return (0, 0.82) }
        return (1, isHovered ? 0.75 : 0.5)
    }
    public var gelAppearance: HelpiiGelAppearance { isOn ? .secondaryWhite : .secondaryOutline }
    public static func tooltipOffsetY(tooltipAbove: Bool, diameter: CGFloat) -> CGFloat {
        tooltipAbove ? -(diameter + 8) : diameter + 8
    }
}
