import Foundation

public struct ActiveSidecarLearningSuggestion: Identifiable, Equatable, Sendable {
    public var skillID: String
    public var displayName: String
    public var bundleIdentifier: String
    public var sourceApplicationName: String?

    public var id: String { skillID }

    public init(skillID: String, displayName: String, bundleIdentifier: String, sourceApplicationName: String? = nil) {
        self.skillID = skillID
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
        self.sourceApplicationName = sourceApplicationName
    }
}

public enum AppTipHoldReason: String, CaseIterable, Sendable {
    case signedOut
    case accessibilityMissing
    case permissionsIncomplete
    case onboardingIncomplete
    case compatibilityMode
    case quietContext
    case notchExpanded
    case spotifyVoiceTipAlreadyActive
    case sidecarLearningSuggestionAlreadyActive
    case voiceBusy
    case textInputActive
    case responseInProgress
    case onboardingVideoActive
    case onboardingIntroActive
    case onboardingTutorialEngaged
    case postOnboardingQuietPeriod
    case screenContentProbeActive
}

public struct LearningSkillEntry: Equatable, Sendable {
    public var skillID: String
    public var displayName: String
    public var bundleIdentifiers: [String]

    public init(_ skillID: String, _ displayName: String, bundles: [String]) {
        self.skillID = skillID
        self.displayName = displayName
        bundleIdentifiers = bundles
    }
}

/// What the sampled frontmost app looks like. The platform adapter fills this from NSWorkspace and Accessibility.
public struct FrontmostAppContext: Equatable, Sendable {
    public var bundleIdentifier: String?
    public var localizedName: String?
    /// Lazily provided for known browsers only; reading it walks the AX tree.
    public var browserPage: BrowserPageContext?

    public init(bundleIdentifier: String?, localizedName: String? = nil, browserPage: BrowserPageContext? = nil) {
        self.bundleIdentifier = bundleIdentifier
        self.localizedName = localizedName
        self.browserPage = browserPage
    }
}

public struct BrowserPageContext: Equatable, Sendable {
    public var host: String?
    public var path: String?
    public var title: String?

    public init(host: String?, path: String? = nil, title: String? = nil) {
        self.host = host
        self.path = path
        self.title = title
    }
}

/// How the frontmost browser's page is recognised.
public enum FrontmostBrowserMatcher {
    /// `com.apple.safari`, `com.google.chrome`, `company.thebrowser.browser`.
    public static let browserBundleIdentifiers: Set<String> = ["com.apple.safari", "com.google.chrome", "company.thebrowser.browser"]

    /// Host and path from an address bar value. `https://` is assumed when the bar omits a scheme.
    public static func hostAndPath(fromAddressBarValue value: String) -> (host: String, path: String)? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        let text = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let components = URLComponents(string: text), let host = components.host?.lowercased(), host.contains(".") else {
            return nil
        }
        return (host, components.path)
    }

    /// Whether an AX element is the browser's address field, by identifier, description or title.
    public static func isAddressField(identifier: String?, description: String?, title: String?) -> Bool {
        let id = identifier?.lowercased() ?? ""
        if ["web_browser_address_and_search_field", "urlandsearch", "location_bar", "address"].contains(where: id.contains) { return true }
        let desc = description?.lowercased() ?? ""
        if ["address and search", "url field", "smart search field"].contains(where: desc.contains) { return true }
        let name = title?.lowercased() ?? ""
        return ["address and search", "search or enter website", "smart search field"].contains(where: name.contains)
    }
}

/// When the frontmost-app monitor holds its prompts back.
public enum AppTipPolicy {
    /// Within 300 s of first onboarding completion (a Date) or tutorial completion (seconds since 1970).
    public static func isInPostOnboardingQuiet(firstCompletedAt: Date?, tutorialCompletedAt: Double, now: Date) -> Bool {
        if let firstCompletedAt, now.timeIntervalSince(firstCompletedAt) < ProactiveConstants.appTipQuietAfterOnboarding {
            return true
        }
        return tutorialCompletedAt > 0
            && now.timeIntervalSince1970 - tutorialCompletedAt < ProactiveConstants.appTipQuietAfterOnboarding
    }

    public static func suppressionReason(
        _ app: ProactiveAppSnapshot,
        spotifyTipActive: Bool,
        learningSuggestionActive: Bool,
        postOnboardingQuiet: Bool
    ) -> AppTipHoldReason? {
        if !app.isSignedIn { return .signedOut }
        if !app.accessibilityGranted { return .accessibilityMissing }
        if !app.corePermissionsGranted { return .permissionsIncomplete }
        if !app.onboardingComplete { return .onboardingIncomplete }
        if app.compatibilityMode { return .compatibilityMode }
        if app.quietContext { return .quietContext }
        if app.notchExpanded { return .notchExpanded }
        if spotifyTipActive { return .spotifyVoiceTipAlreadyActive }
        if learningSuggestionActive { return .sidecarLearningSuggestionAlreadyActive }
        if !app.voiceIdle { return .voiceBusy }
        if app.textInputActive { return .textInputActive }
        if app.textResponseInProgress { return .responseInProgress }
        if app.onboardingVideoActive { return .onboardingVideoActive }
        if app.onboardingIntroActive { return .onboardingIntroActive }
        if app.onboardingTutorialEngaged { return .onboardingTutorialEngaged }
        if postOnboardingQuiet { return .postOnboardingQuietPeriod }
        if app.screenContentProbeActive { return .screenContentProbeActive }
        return nil
    }
}

/// How the Spotify voice tip recognises Spotify: the app, or its site in a known browser.
public enum SpotifyTipSource {
    public static let bundleIdentifier = "com.spotify.client"
    public static let host = "spotify.com"
}
