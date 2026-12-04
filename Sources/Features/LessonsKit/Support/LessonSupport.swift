import CoreGraphics
import Foundation
import QuartzCore
import SwiftUI
import os

public typealias LessonLog = @Sendable (String) -> Void

public enum LessonLogging {
    private static let logger = Logger(subsystem: "com.devfamz.helpii", category: "Lessons")

    public static let system: LessonLog = { message in
        logger.info("\(message, privacy: .private)")
    }
}

/// Seconds on `CACurrentMediaTime`, or on a test's clock.
public typealias LessonNow = @Sendable () -> TimeInterval

public enum LessonTime {
    public static let host: LessonNow = { CACurrentMediaTime() }
}

/// Throws when the sleeping task is cancelled, as `Task.sleep` does.
public typealias LessonSleep = @Sendable (TimeInterval) async throws -> Void

public enum LessonSleeping {
    public static let real: LessonSleep = { seconds in
        try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }
}

public enum LessonAnalyticsAction: String, Sendable, CaseIterable {
    case drawingWindowOpened = "drawing_window_opened"
    case drawingDownloadStarted = "drawing_download_started"
    case drawingDownloaded = "drawing_downloaded"
    case drawingPlayed = "drawing_played"
    case chatDrawingRemoved = "chat_drawing_removed"
}

public typealias LessonAnalytics = @Sendable (LessonAnalyticsAction) -> Void

/// What the package needs to know about a display, in AppKit's bottom-left global coordinates.
public struct LessonScreen: Sendable, Equatable {
    public var frame: CGRect
    public var visibleFrame: CGRect
    public var backingScale: CGFloat
    public var safeAreaTop: CGFloat

    public init(frame: CGRect, visibleFrame: CGRect, backingScale: CGFloat = 2, safeAreaTop: CGFloat = 0) {
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.backingScale = backingScale
        self.safeAreaTop = safeAreaTop
    }
}

@MainActor
public protocol LessonScreenProviding: AnyObject {
    var screens: [LessonScreen] { get }
    var mouseLocation: CGPoint { get }
    var mainScreen: LessonScreen? { get }
}

extension LessonScreenProviding {
    public var screenContainingMouseOrMain: LessonScreen? {
        screens.first { $0.frame.contains(mouseLocation) } ?? mainScreen
    }

    public func screen(forDisplayFrame frame: CGRect) -> LessonScreen? {
        screens.first { $0.frame == frame } ?? mainScreen
    }
}

extension CATransaction {
    static func withoutActions(_ body: () -> Void) {
        begin()
        setDisableActions(true)
        body()
        commit()
    }
}

// The public property wrapper, picked explicitly: the Command Line Tools SDK also exports a same-named `State` macro
// whose plugin ships only with Xcode.
typealias ViewState<Value> = SwiftUI.State<Value>

func roundedAwayFromZero(_ value: Double) -> Double {
    value.rounded(.toNearestOrAwayFromZero)
}
