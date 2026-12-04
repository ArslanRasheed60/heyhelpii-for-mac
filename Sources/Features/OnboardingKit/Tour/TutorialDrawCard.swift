import CoreGraphics
import Foundation

/// Where the tour card sits for the draw steps' model notes.
public enum TutorialDrawCard {
    /// Exact in shape: nil without a panel, when the visibility heuristic says covered, when the panel misses the
    /// captured display, or when a size is not positive. Otherwise the panel in screenshot coordinates, origin top
    /// left: x from the display's left edge, y from its top edge, both scaled to the image. Frames are AppKit
    /// (bottom-left origin).
    public static func rectInScreenshot(panelFrame: CGRect?, panelVisible: Bool, displayFrame: CGRect, imagePixelSize: CGSize) -> CGRect? {
        guard let panel = panelFrame, panelVisible, panel.intersects(displayFrame) else { return nil }
        guard displayFrame.width > 0, displayFrame.height > 0, imagePixelSize.width > 0, imagePixelSize.height > 0 else { return nil }
        let sx = imagePixelSize.width / displayFrame.width
        let sy = imagePixelSize.height / displayFrame.height
        return CGRect(
            x: (panel.minX - displayFrame.minX) * sx, y: (displayFrame.maxY - panel.maxY) * sy,
            width: panel.width * sx, height: panel.height * sy)
    }

    public static func cardRectNote(_ rect: CGRect) -> String {
        " note: the onboarding tour card sits at roughly x=\(Int(rect.minX))-\(Int(rect.maxX)), y=\(Int(rect.minY))-\(Int(rect.maxY))"
            + " in this screenshot — both your pick AND your ring have to fall completely outside that area."
    }

    /// Step 5 note test: only with the panel visible and both rects present; the highlight's centre (`CGRectGetMidX`,
    /// `CGRectGetMidY`) inside the panel's frame. Nil means the note is left out.
    public static func highlightIsOnCard(highlight: CGRect?, panelFrame: CGRect?, panelVisible: Bool) -> Bool? {
        guard panelVisible, let highlight, let panel = panelFrame else { return nil }
        return panel.contains(CGPoint(x: highlight.midX, y: highlight.midY))
    }
}
