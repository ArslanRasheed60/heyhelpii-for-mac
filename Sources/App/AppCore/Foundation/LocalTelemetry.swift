import OSLog
import EdgeDeckKit
import Foundation
import HomeWindowKit
import LessonsKit
import TakeoverKit
import VoiceKit

/// The one analytics sink: it drops everything. Packages name events so a local diagnostics view could read them later;
/// nothing here sends or stores them.
public final class LocalNoTelemetry: HeyHelpiiWindowAnalytics, @unchecked Sendable {
    public init() {}

    public func record(action: String, properties: [String: String]) {}

    /// Local only, and it carries no spoken text or keys. A silent line left no trace without it.
    public static let voice = VoiceTelemetry(log: { voiceLogger.notice("\($0, privacy: .public)") }, event: { _, _ in })
    private static let voiceLogger = Logger(subsystem: "com.devfamz.helpii", category: "voice")
    public static let lessons: LessonAnalytics = { _ in }
}

/// `EdgeDeckAnalytics` and `TakeOverAnalyticsRecording` are class-bound and one is main-actor bound, so they get their own type.
@MainActor
public final class LocalNoSurfaceTelemetry: EdgeDeckAnalytics, TakeOverAnalyticsRecording {
    public init() {}

    public func record(_ action: String, _ properties: [String: String]) {}
    public func record(_ event: TakeOverAnalyticsEvent) {}
}
