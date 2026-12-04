import Foundation
import SwiftUI

/// Injected time so every timeline runs deterministically in tests.
public protocol OnboardingClock: Sendable {
    func now() -> Date
    /// Throws on task cancellation.
    func sleep(seconds: Double) async throws
}

public struct SystemOnboardingClock: OnboardingClock {
    public init() {}
    public func now() -> Date { Date() }
    public func sleep(seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }
}

/// Supplies media files by name. The package ships none.
public protocol OnboardingMediaLoading: Sendable {
    func url(forMediaNamed name: String) -> URL?
}

public enum OnboardingMediaName {
    /// The intro video's file name, without its extension.
    public static let introVideo = "onboarding-intro-v2"
}

public enum OnboardingChime: Int, CaseIterable, Sendable, Hashable {
    case textOpen, textSend, textReceive, textClose, agentDone, agentClose, agentLaunch, hatching, helpiiQuestion
    case agentNeedsYou, helpiiSurprised, connectionQuestion, skillUp, skillDown, steerTapback, homeReveal
    case helpiiReveal, integrationPop, revealBoot
}

/// One animation as data, so timelines can be asserted without running SwiftUI.
public enum OnboardingAnimationSpec: Hashable, Sendable {
    case easeOut(Double)
    case easeIn(Double)
    case easeInOut(Double)
    case spring(response: Double, damping: Double)
    case timingCurve(Double, Double, Double, Double, duration: Double)

    public var animation: Animation {
        switch self {
        case .easeOut(let d): return .easeOut(duration: d)
        case .easeIn(let d): return .easeIn(duration: d)
        case .easeInOut(let d): return .easeInOut(duration: d)
        case .spring(let r, let f): return .spring(response: r, dampingFraction: f)
        case .timingCurve(let a, let b, let c, let d, let duration):
            return .timingCurve(a, b, c, d, duration: duration)
        }
    }

    /// Step change spring shared by the intro and the tour.
    public static func stepChange(reduceMotion: Bool) -> OnboardingAnimationSpec {
        reduceMotion ? .easeOut(0.12) : .spring(response: 0.38, damping: 0.86)
    }

    /// The second control value of the quick ease the onboarding uses for small reveals and hover growth. At 1 the
    /// curve settles without overshoot.
    public static let settleCurveControlY: Double = 1
}

/// Local-only event log.
public struct OnboardingEvent: Hashable, Sendable {
    public var name: String
    public var properties: [String: String]

    public init(_ name: String, _ properties: [String: String] = [:]) {
        self.name = name
        self.properties = properties
    }
}

/// Key/value store for the persistent flags. `UserDefaults` conforms.
public protocol OnboardingDefaults: AnyObject {
    func object(forKey key: String) -> Any?
    func bool(forKey key: String) -> Bool
    func set(_ value: Any?, forKey key: String)
    func removeObject(forKey key: String)
}

extension UserDefaults: OnboardingDefaults {}

/// The defaults keys the onboarding reads and writes.
public enum OnboardingDefaultsKey {
    public static let introDismissed = "helpii.preSignInIntro.dismissed.v2"
    public static let onboardingCompleted = "helpii.onboarding.completed.v2"
    public static let permissionIntroAcknowledged = "helpii.permissionIntro.acknowledged.v2"
    public static let skipOnboardingVideo = "helpii.upgrade.skipOnboardingVideo.v1"
    public static let tutorialCompletedAt = "helpii.onboarding.tutorialCompletedAt.v1"
    public static let languageStepEnabled = "HelpiiOnboardingLanguageStepEnabled"
    public static let discoveryChannel = "HelpiiOnboardingDiscoveryChannel"
    public static let discoveryChannelOther = "HelpiiOnboardingDiscoveryChannelOther"
    public static let selectedMicrophone = "selectedMicrophoneCaptureDeviceID"
    public static let loginItemSettled = "helpii.loginItem.registrationSettled.v1"
}

/// The onboarding's notification names. The app posts and observes them.
public enum OnboardingNotification {
    public static let dismissPanel = Notification.Name("helpiiDismissPanel")
    public static let showPanel = Notification.Name("helpiiShowPanel")
    public static let bringNotchToFront = Notification.Name("helpiiBringNotchToFront")
    public static let requestIntroAttention = Notification.Name("helpiiRequestPreSignInIntroAttention")
    public static let introReset = Notification.Name("helpiiPreSignInIntroReset")
}

/// The two text colours of the onboarding screens, and colours written as hex numbers.
enum TourPalette {
    static let primaryText = Color(red: 0xEC / 255, green: 0xEC / 255, blue: 0xEF / 255)
    static let secondaryText = Color(red: 0x90 / 255, green: 0x93 / 255, blue: 0xA0 / 255)

    static func hex(_ value: UInt32) -> Color {
        Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
