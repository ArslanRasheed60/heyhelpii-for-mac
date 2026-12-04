import CoreGraphics
import Foundation

/// Why the screen may have changed under a drawing.
public enum StaleReason: String, Sendable, Equatable, CaseIterable {
    case click
    case scroll
    case appSwitch = "app switch"
    case spaceChange = "space change"
    case windowMoved = "window moved"
    case windowClosed = "window closed"
    case anotherWindowInFront = "another window in front"

    /// The `other` row: `the screen changed`, for reasons outside this list.
    public var modelText: String {
        switch self {
        case .click: "the user clicked"
        case .scroll: "the user scrolled"
        case .appSwitch: "the user switched apps"
        case .spaceChange: "the user switched Spaces"
        case .windowMoved: "the window under it moved"
        case .windowClosed: "the window under it closed"
        case .anotherWindowInFront: "a different window moved on top of it"
        }
    }

    public var isMoveAway: Bool { self == .click || self == .appSwitch || self == .spaceChange }
}

/// What the canvas does with a reason.
public enum StaleDecision {
    public struct Input: Sendable, Equatable {
        public var defersUntilFirstLine: Bool
        public var isStreamingNarration: Bool
        public var hasLiveDrawing: Bool
        public var isNotesOnly: Bool
        public var drawsPicture: Bool

        public init(defersUntilFirstLine: Bool, isStreamingNarration: Bool, hasLiveDrawing: Bool, isNotesOnly: Bool, drawsPicture: Bool) {
            self.defersUntilFirstLine = defersUntilFirstLine
            self.isStreamingNarration = isStreamingNarration
            self.hasLiveDrawing = hasLiveDrawing
            self.isNotesOnly = isNotesOnly
            self.drawsPicture = drawsPicture
        }

        var isBeingTold: Bool { defersUntilFirstLine || isStreamingNarration }
    }

    public enum Step: Sendable, Equatable {
        /// Clear at once and re-arm nothing.
        case clear
        /// `dropPointing`; the result then picks `clear` (nothing left) or stay as notes only.
        case dropPointing
        /// Log and build a new watch.
        case stayAndRearm
    }

    public static func step(for reason: StaleReason, _ input: Input) -> Step {
        if !input.isBeingTold, !reason.isMoveAway, input.hasLiveDrawing, !input.isNotesOnly {
            return input.drawsPicture ? .dropPointing : .clear
        }
        return !input.isBeingTold && reason.isMoveAway ? .clear : .stayAndRearm
    }

    /// `noteUserActed` runs first for these, when not being told.
    public static func notesUserActed(_ reason: StaleReason, _ input: Input) -> Bool {
        !input.isBeingTold && (reason == .click || reason == .scroll)
    }

    public static func staysText(_ reason: StaleReason, _ input: Input) -> String {
        "the screen may have changed (\(reason.rawValue)): \(input.isBeingTold ? "still being told" : "not a move away"), it stays"
    }
}

/// One entry of the window list, front to back. `bounds` in Quartz coordinates.
public struct WatchedWindowInfo: Sendable, Equatable {
    public var number: Int
    public var ownerPID: Int32
    public var layer: Int
    public var bounds: CGRect

    public init(number: Int, ownerPID: Int32, layer: Int, bounds: CGRect) {
        self.number = number
        self.ownerPID = ownerPID
        self.layer = layer
        self.bounds = bounds
    }
}

public enum StaleWindowRules {
    public static let pollInterval = 0.5
    public static let minimumWindowWidth: CGFloat = 160
    public static let minimumWindowHeight: CGFloat = 120
    public static let overlapFraction: CGFloat = 0.5
    public static let movedTolerance: CGFloat = 4
    public static let scrollDistance = 24.0
    public static let coarseScrollMultiplier = 12.0
    public static let screenshotShortcutGrace = 2.0
    public static let captureUICoverage = 0.9
    public static let ownEventTag: Int64 = 0x4F48_4344

    /// Quartz frame: y = first screen height − maxY.
    public static func quartzFrame(_ frame: CGRect, firstScreenHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: firstScreenHeight - frame.maxY, width: frame.width, height: frame.height)
    }

    /// First front-to-back window of the pid on layer 0, big enough, at least half on the display.
    public static func topWindow(in windows: [WatchedWindowInfo], pid: Int32, display: CGRect) -> WatchedWindowInfo? {
        windows.first { window in
            guard window.ownerPID == pid, window.layer == 0,
                window.bounds.width >= minimumWindowWidth, window.bounds.height >= minimumWindowHeight else { return false }
            let overlap = window.bounds.intersection(display)
            return !overlap.isNull && area(overlap) >= overlapFraction * area(window.bounds)
        }
    }

    /// An empty list says nothing.
    public static func pollResult(
        windows: [WatchedWindowInfo], watched: WatchedWindowInfo, pid: Int32, display: CGRect
    ) -> StaleReason? {
        guard !windows.isEmpty else { return nil }
        guard let current = windows.first(where: { $0.number == watched.number }) else { return .windowClosed }
        let a = current.bounds, b = watched.bounds
        if abs(a.minX - b.minX) > movedTolerance || abs(a.minY - b.minY) > movedTolerance
            || abs(a.width - b.width) > movedTolerance || abs(a.height - b.height) > movedTolerance {
            return .windowMoved
        }
        if let top = topWindow(in: windows, pid: pid, display: display), top.number != watched.number,
            area(top.bounds) >= overlapFraction * area(watched.bounds) {
            let overlap = top.bounds.intersection(watched.bounds)
            if !overlap.isNull, area(overlap) >= overlapFraction * area(watched.bounds) { return .anotherWindowInFront }
        }
        return nil
    }

    public static func scrollDelta(dx: Double, dy: Double, isPrecise: Bool) -> Double {
        (abs(dy) + abs(dx)) * (isPrecise ? 1 : coarseScrollMultiplier)
    }

    public static func isScreenshotUI(bundleID: String?, name: String?) -> Bool {
        if let bundleID, ["com.apple.screencaptureui", "com.apple.screenshot", "com.apple.screenshot.launcher"].contains(bundleID.lowercased()) { return true }
        if let name, ["screencapture", "screencaptureui", "screenshot"].contains(name.lowercased()) { return true }
        return false
    }

    private static func area(_ rect: CGRect) -> CGFloat { rect.width * rect.height }
}
