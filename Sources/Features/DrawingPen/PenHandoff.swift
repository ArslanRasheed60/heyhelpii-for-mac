import CoreGraphics
import CursorMotionKit
import Foundation

/// What a borrow gives the pen. `center` is global; a positive `arrivesAfter` means it stays hidden that long.
public struct PenBorrowed: Sendable, Hashable {
    public var center: CGPoint
    public var tint: OverlayCursorColorChoice
    public var arrivesAfter: Double

    public init(center: CGPoint, tint: OverlayCursorColorChoice, arrivesAfter: Double) {
        self.center = center
        self.tint = tint
        self.arrivesAfter = arrivesAfter
    }
}

/// `ScreenDrawingPenHandoff`: who has the cursor when drawing happens on several displays. One per app, confined to the
/// main thread.
public final class PenHandoff: CursorPenHandoffClient {
    public private(set) var departedScreenKey: ScreenFrameKey?
    public private(set) var awayScreenKey: ScreenFrameKey?

    private var overlaysByScreen: [ScreenFrameKey: CursorPenOverlay] = [:]
    private var screenFramesByKey: [ScreenFrameKey: CGRect] = [:]
    private var reclaimHandlersByScreen: [ScreenFrameKey: () -> CGPoint?] = [:]
    private let mouseLocation: () -> CGPoint

    /// `mouseLocation` is `NSEvent.mouseLocation`, global.
    public init(mouseLocation: @escaping () -> CGPoint) {
        self.mouseLocation = mouseLocation
    }

    /// Once per overlay on appear. Overlays are never removed.
    public func register(frame: CGRect, overlay: CursorPenOverlay) {
        let key = ScreenFrameKey(frame)
        overlaysByScreen[key] = overlay
        screenFramesByKey[key] = frame
    }

    public func borrow(frame: CGRect, hint: CGPoint?) -> PenBorrowed? {
        let key = ScreenFrameKey(frame)
        guard let overlay = overlaysByScreen[key] else { return nil }
        let mouse = mouseLocation()

        if departedScreenKey == key {
            departedScreenKey = nil
            if let away = awayScreenKey, away != key { overlaysByScreen[away]?.returnNow() }
            awayScreenKey = nil
        }

        if departedScreenKey == nil, !frame.contains(mouse), let cursorKey = screen(containing: mouse, excluding: key),
            let cursorOverlay = overlaysByScreen[cursorKey]
        {
            guard let taken = overlay.takeOver() else { return nil }
            let aim = hint ?? CGPoint(x: frame.midX, y: frame.midY)
            guard let departure = cursorOverlay.depart(aim) else {
                return PenBorrowed(center: taken.center, tint: taken.tint, arrivesAfter: 0)
            }
            departedScreenKey = cursorKey
            awayScreenKey = key
            return PenBorrowed(
                center: Self.clamp(departure.exit, into: frame, inset: PenConstants.flyInInset), tint: taken.tint,
                arrivesAfter: departure.seconds)
        }

        guard let taken = overlay.takeOver() else { return nil }
        return PenBorrowed(center: taken.center, tint: taken.tint, arrivesAfter: 0)
    }

    /// Reduce Motion's counterpart of a departure: the cursor on the other screen just hides.
    public func hideElsewhere(frame: CGRect) {
        let key = ScreenFrameKey(frame)
        let mouse = mouseLocation()
        guard departedScreenKey == nil, !frame.contains(mouse), let cursorKey = screen(containing: mouse, excluding: key),
            let cursorOverlay = overlaysByScreen[cursorKey]
        else { return }
        cursorOverlay.hideHere()
        departedScreenKey = cursorKey
        awayScreenKey = key
    }

    /// End of the answer.
    public func flyHome() {
        guard departedScreenKey != nil, let away = awayScreenKey else { return }
        overlaysByScreen[away]?.flyHome()
    }

    /// A flight has ended on `frame`. If that closes a trip, the home cursor takes over.
    public func arrivedHome(frame: CGRect, globalPosition: CGPoint) {
        guard let home = departedScreenKey, home != ScreenFrameKey(frame), let overlay = overlaysByScreen[home],
            let homeFrame = screenFramesByKey[home]
        else { return }
        departedScreenKey = nil
        awayScreenKey = nil
        if homeFrame.contains(mouseLocation()) {
            overlay.arrive(Self.clamp(globalPosition, into: homeFrame, inset: PenConstants.arriveHomeInset))
        } else {
            overlay.returnNow()
        }
    }

    public func clearIfDeparted(frame: CGRect) {
        guard departedScreenKey == ScreenFrameKey(frame) else { return }
        departedScreenKey = nil
        awayScreenKey = nil
    }

    public func setReclaim(frame: CGRect, handler: (() -> CGPoint?)?) {
        reclaimHandlersByScreen[ScreenFrameKey(frame)] = handler
    }

    public func reclaim(frame: CGRect) -> CGPoint? { reclaimHandlersByScreen[ScreenFrameKey(frame)]?() }

    public func handBack(frame: CGRect, global: CGPoint) { overlaysByScreen[ScreenFrameKey(frame)]?.handBack(global) }

    private func screen(containing point: CGPoint, excluding key: ScreenFrameKey) -> ScreenFrameKey? {
        screenFramesByKey.first { $0.key != key && $0.value.contains(point) }?.key
    }

    private static func clamp(_ point: CGPoint, into frame: CGRect, inset: CGFloat) -> CGPoint {
        CGPoint(
            x: min(max(point.x, frame.minX + inset), frame.maxX - inset),
            y: min(max(point.y, frame.minY + inset), frame.maxY - inset))
    }
}
