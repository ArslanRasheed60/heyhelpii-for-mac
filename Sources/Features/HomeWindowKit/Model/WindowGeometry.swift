import Foundation

public enum HeyHelpiiWindowMetrics {
    public static let sidebarWidth: CGFloat = 244
    public static let glassCardOpacity: Double = 0.42
    public static let mainMinimumWidth: CGFloat = 380
    public static let gutter: CGFloat = 24
    public static let documentMinimumWidth: CGFloat = 340
    public static let documentDefaultWidth: CGFloat = 540
    public static let windowMinimumSize = CGSize(width: 640, height: 460)
    public static let defaultMaxSize = CGSize(width: 1120, height: 780)
    public static let defaultScreenFraction: CGFloat = 0.86
    public static let savedFrameRejectThreshold: CGFloat = 100
    public static let frameSaveAlphaThreshold: CGFloat = 0.99
    public static let chromeBandHeight: CGFloat = 44
    public static let chromeLeading: CGFloat = 14
    public static let chromeSpacing: CGFloat = 8
    public static let cardCornerRadius: CGFloat = 12
    public static let cardStrokeOpacity: Double = 0.08
    public static let cardPaddingTop: CGFloat = 6
    public static let cardPaddingBottom: CGFloat = 8
    public static let cardPaddingTrailing: CGFloat = 8
    public static let columnHeaderHeight: CGFloat = 38
    public static let titleLeadingSidebarHidden: CGFloat = 116
    public static let titleLeadingSidebarShown: CGFloat = 16
    public static let transcriptMaxWidth: CGFloat = 680
    public static let settingsSurfaceSize = CGSize(width: 900, height: 640)
    public static let reshowSlide: CGFloat = 14
    public static let reshowDuration: Double = 0.24
    public static let reshowCurve: [Float] = [0.2, 0.9, 0.3, 1]
    public static let widenDuration: Double = 0.3
    public static let widenCurve: [Float] = [0.2, 0.9, 0.25, 1]
    public static let columnSpringResponse: Double = 0.32
    public static let columnSpringDamping: Double = 0.88
    public static let pendingSentExpiry: TimeInterval = 90
}

/// The two rectangles of a screen the frame math reads.
public struct HeyHelpiiWindowScreenInfo: Equatable, Sendable {
    public var frame: CGRect
    public var visibleFrame: CGRect

    public init(frame: CGRect, visibleFrame: CGRect) {
        self.frame = frame
        self.visibleFrame = visibleFrame
    }
}

/// Pure frame and column math.
public enum HeyHelpiiWindowGeometry {
    public static func defaultFrame(in visible: CGRect) -> CGRect {
        let width = min(HeyHelpiiWindowMetrics.defaultMaxSize.width, visible.width * HeyHelpiiWindowMetrics.defaultScreenFraction)
        let height = min(HeyHelpiiWindowMetrics.defaultMaxSize.height, visible.height * HeyHelpiiWindowMetrics.defaultScreenFraction)
        return CGRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height)
    }

    /// `NSStringFromRect` text to a saved frame; width or height at or under 100 is no saved frame.
    public static func parseSavedFrame(_ text: String?) -> CGRect? {
        guard let text else { return nil }
        let rect = NSRectFromString(text)
        guard rect.width > HeyHelpiiWindowMetrics.savedFrameRejectThreshold,
              rect.height > HeyHelpiiWindowMetrics.savedFrameRejectThreshold else { return nil }
        return rect
    }

    /// Steps 2 to 5 of.
    public static func restoredFrame(saved: CGRect, screens: [HeyHelpiiWindowScreenInfo], target: HeyHelpiiWindowScreenInfo) -> CGRect {
        let visible = target.visibleFrame
        let best = screens.max { intersectionArea(saved, $0.visibleFrame) < intersectionArea(saved, $1.visibleFrame) }
        let width = min(saved.width, visible.width)
        let height = min(saved.height, visible.height)

        if let best, saved.intersects(best.visibleFrame), best.visibleFrame != visible {
            let source = best.visibleFrame
            let fractionX = clamp01((saved.minX - source.minX) / max(1, source.width - saved.width))
            let fractionY = clamp01((source.maxY - saved.maxY) / max(1, source.height - saved.height))
            return CGRect(
                x: visible.minX + fractionX * (visible.width - width),
                y: visible.maxY - height - fractionY * (visible.height - height),
                width: width,
                height: height
            )
        }
        if saved.intersects(visible) {
            return CGRect(
                x: min(max(saved.minX, visible.minX), visible.maxX - width),
                y: min(max(saved.minY, visible.minY), visible.maxY - height),
                width: width,
                height: height
            )
        }
        return CGRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height)
    }

    public static func clampedDocumentWidth(proposed: CGFloat, windowWidth: CGFloat, sidebarShown: Bool) -> CGFloat {
        let sidebar = sidebarShown ? HeyHelpiiWindowMetrics.sidebarWidth : 0
        let available = windowWidth - sidebar - HeyHelpiiWindowMetrics.mainMinimumWidth - HeyHelpiiWindowMetrics.gutter
        return max(HeyHelpiiWindowMetrics.documentMinimumWidth, min(proposed, available))
    }

    /// `> 0`: `max(340, saved)`; else 540.
    public static func initialDocumentWidth(saved: Double?) -> CGFloat {
        guard let saved, saved > 0 else { return HeyHelpiiWindowMetrics.documentDefaultWidth }
        return max(HeyHelpiiWindowMetrics.documentMinimumWidth, CGFloat(saved))
    }

    public static func requiredWidth(documentWidth: CGFloat, sidebarShown: Bool) -> CGFloat {
        (sidebarShown ? HeyHelpiiWindowMetrics.sidebarWidth : 0)
            + HeyHelpiiWindowMetrics.mainMinimumWidth + documentWidth + HeyHelpiiWindowMetrics.gutter
    }

    /// Returns the frame unchanged when it is wide enough.
    public static func widenedFrame(_ frame: CGRect, documentWidth: CGFloat, sidebarShown: Bool, visible: CGRect) -> CGRect {
        let required = requiredWidth(documentWidth: documentWidth, sidebarShown: sidebarShown)
        guard frame.width < required else { return frame }
        var result = frame
        result.size.width = min(required, visible.width)
        if result.maxX > visible.maxX {
            result.origin.x = max(visible.minX, visible.maxX - result.width)
        }
        return result
    }

    /// The frame is left alone in these cases.
    public static func shouldWiden(documentWasOpen: Bool, isFullScreen: Bool, flightInProgress: Bool) -> Bool {
        !documentWasOpen && !isFullScreen && !flightInProgress
    }

    public static func shouldSaveFrame(alpha: CGFloat, isFullScreen: Bool, isMiniaturized: Bool) -> Bool {
        alpha > HeyHelpiiWindowMetrics.frameSaveAlphaThreshold && !isFullScreen && !isMiniaturized
    }

    /// Main card leading padding: `isSidebarShown ? 0 : 8`.
    public static func cardLeadingPadding(sidebarShown: Bool) -> CGFloat { sidebarShown ? 0 : 8 }

    /// Title rows reserve room for the chrome row.
    public static func titleLeading(sidebarShown: Bool) -> CGFloat {
        sidebarShown ? HeyHelpiiWindowMetrics.titleLeadingSidebarShown : HeyHelpiiWindowMetrics.titleLeadingSidebarHidden
    }

    /// Settings header leading: `max(140, titleLeading)`.
    public static func settingsHeaderLeading(titleLeading: CGFloat) -> CGFloat { max(140, titleLeading) }

    private static func clamp01(_ value: CGFloat) -> CGFloat { min(max(value, 0), 1) }

    private static func intersectionArea(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let overlap = a.intersection(b)
        return overlap.isNull ? 0 : overlap.width * overlap.height
    }
}

/// `AppleActionOnDoubleClick` on the drag area.
public enum HeyHelpiiWindowDoubleClickAction: Equatable, Sendable {
    case miniaturize, toggleFullScreen, zoom

    public init(defaultsValue: String?) {
        switch defaultsValue {
        case "Minimize": self = .miniaturize
        case "Fullscreen": self = .toggleFullScreen
        default: self = .zoom
        }
    }
}

public enum HeyHelpiiWindowKeyDecision: Equatable, Sendable {
    case closeWindow, resignEditing, closeDocument, pass

    public static let keyCodeW: UInt16 = 13
    public static let keyCodeEscape: UInt16 = 0x35

    public static func decide(keyCode: UInt16, hasCommand: Bool, isEditingText: Bool, hasDocument: Bool) -> Self {
        if keyCode == keyCodeW, hasCommand { return .closeWindow }
        if keyCode == keyCodeEscape {
            if isEditingText { return .resignEditing }
            if hasDocument { return .closeDocument }
        }
        return .pass
    }
}

/// Raw `NSEvent.EventType` values as read.
public enum HeyHelpiiWindowResponderGate {
    public static let tabKeyCode: UInt16 = 0x30

    public static func allowsEditableResponder(eventType: UInt?, keyCode: UInt16?, eventBelongsToWindow: Bool) -> Bool {
        guard let eventType, eventBelongsToWindow else { return false }
        switch eventType {
        case 1, 2, 3, 0x19: return true
        case 10: return keyCode == tabKeyCode
        default: return false
        }
    }
}
