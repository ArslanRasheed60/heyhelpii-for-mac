import CoreGraphics
import Foundation

/// Where the companion goes relative to the pointer and to targets.
public enum CursorPlacement {
    /// The companion's centre while following. No edge flip or clamp applies.
    public static func followTarget(pointerLocal: CGPoint) -> CGPoint { pointerLocal + CursorConstants.followOffset }

    public static func parkPosition(_ point: CGPoint, in size: CGSize) -> CGPoint {
        let inset = CursorConstants.targetEdgeInset
        return CGPoint(
            x: max(inset, min(point.x + CursorConstants.targetOffset.dx, size.width - inset)),
            y: max(inset, min(point.y + CursorConstants.targetOffset.dy, size.height - inset)))
    }

    /// The permission coach's anchor rule: clamped to `[22, size − 22]`.
    public static func permissionCoachAnchor(_ point: CGPoint, in size: CGSize) -> CGPoint {
        let inset = CursorConstants.permissionCoachInset
        return CGPoint(x: max(inset, min(point.x, size.width - inset)), y: max(inset, min(point.y, size.height - inset)))
    }

    /// Extends the ray `from → toward` to the screen border 20 pt outside the view, stopping at `toward` when that is
    /// nearer.
    public static func exitPoint(from: CGPoint, toward: CGPoint, in size: CGSize) -> CGPoint {
        let vector = toward - from
        let band = CursorConstants.exitBand
        var reach = CGFloat.greatestFiniteMagnitude
        if vector.dx > 0 { reach = min(reach, (size.width + band - from.x) / vector.dx) }
        if vector.dx < 0 { reach = min(reach, (-band - from.x) / vector.dx) }
        if vector.dy > 0 { reach = min(reach, (size.height + band - from.y) / vector.dy) }
        if vector.dy < 0 { reach = min(reach, (-band - from.y) / vector.dy) }
        guard reach.isFinite, reach > 0 else { return from }
        return from + vector * min(reach, 1)
    }
}

/// Where one cursor-adjacent panel sits relative to the bubble mover's target.
public struct CursorAdjacentPanelPlacement: Sendable, Hashable {
    public var isFlippedLeft = false
    public var isFlippedAbove = false
    public var originOffsetFromAnchor = CGPoint.zero

    public init(
        isFlippedLeft: Bool = false, isFlippedAbove: Bool = false, originOffsetFromAnchor: CGPoint = .zero
    ) {
        self.isFlippedLeft = isFlippedLeft
        self.isFlippedAbove = isFlippedAbove
        self.originOffsetFromAnchor = originOffsetFromAnchor
    }

    /// The next placement given this one. `panelSize` positions the panel; `reserveSize` decides whether it fits. An
    /// axis already flipped needs 24 pt more room to flip back.
    public func updated(
        panelSize: CGSize, reserveSize: CGSize, anchor: CGPoint, visible: CGRect
    ) -> CursorAdjacentPanelPlacement {
        let margin = CursorConstants.panelMargin
        let gap = CursorConstants.panelGap
        let cursorX = anchor.x - CursorConstants.followOffset.dx
        let cursorY = anchor.y - CursorConstants.followOffset.dy
        var originX = anchor.x + CursorConstants.panelOriginOffset.dx
        var originY = anchor.y + CursorConstants.panelOriginOffset.dy

        let roomRight = visible.maxX - margin - originX
        let roomLeft = cursorX - gap - (visible.minX + margin)
        let roomDown = visible.maxY - margin - originY
        let roomUp = cursorY - gap - (visible.minY + margin)
        let extraWidth = isFlippedLeft ? CursorConstants.panelFlipHysteresis : 0
        let extraHeight = isFlippedAbove ? CursorConstants.panelFlipHysteresis : 0
        let flipLeft = reserveSize.width + extraWidth > roomRight && roomRight < roomLeft
        let flipAbove = reserveSize.height + extraHeight > roomDown && roomDown < roomUp

        if flipLeft { originX = cursorX - gap - panelSize.width }
        if flipAbove { originY = cursorY - gap - panelSize.height }
        let lowX = visible.minX + margin
        let lowY = visible.minY + margin
        originX = min(max(originX, lowX), max(lowX, visible.maxX - margin - panelSize.width))
        originY = min(max(originY, lowY), max(lowY, visible.maxY - margin - panelSize.height))

        return CursorAdjacentPanelPlacement(
            isFlippedLeft: flipLeft, isFlippedAbove: flipAbove,
            originOffsetFromAnchor: CGPoint(x: originX - anchor.x, y: originY - anchor.y))
    }
}

/// One placement per panel beside the cursor.
public struct CursorAdjacentPanelPlacements: Sendable, Hashable {
    public var onboardingVideo = CursorAdjacentPanelPlacement()
    public var onboardingPrompt = CursorAdjacentPanelPlacement()
    public var streamedCursorBubble = CursorAdjacentPanelPlacement()

    public init() {}

    /// The video panel fits against its own size. Both bubbles fit against width 316 with their measured height.
    public func updated(
        promptSize: CGSize, streamedBubbleSize: CGSize, anchor: CGPoint, visible: CGRect
    ) -> CursorAdjacentPanelPlacements {
        var next = self
        next.onboardingVideo = onboardingVideo.updated(
            panelSize: CursorConstants.videoPanelSize, reserveSize: CursorConstants.videoPanelSize, anchor: anchor,
            visible: visible)
        next.onboardingPrompt = onboardingPrompt.updated(
            panelSize: promptSize,
            reserveSize: CGSize(width: CursorConstants.bubblePanelReserveWidth, height: promptSize.height),
            anchor: anchor, visible: visible)
        next.streamedCursorBubble = streamedCursorBubble.updated(
            panelSize: streamedBubbleSize,
            reserveSize: CGSize(width: CursorConstants.bubblePanelReserveWidth, height: streamedBubbleSize.height),
            anchor: anchor, visible: visible)
        return next
    }
}
