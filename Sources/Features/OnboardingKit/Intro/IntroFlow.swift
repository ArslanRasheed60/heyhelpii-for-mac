import CoreGraphics
import Foundation

public enum PreSignInIntroStep: Int, CaseIterable, Sendable, Hashable {
    case whatIsHelpii, whereHelpiiLives, helpiiGetsLost, whereHeardAbout, pickLanguage, openHelpii, hatched
    case skillSelection, readyToStart
    /// The first-run setup: who answers (provider, key, model), then who speaks (provider, key, voice).
    case modelSetup, voiceSetup

    public var analyticsName: String {
        switch self {
        case .whatIsHelpii: return "what_is_helpii"
        case .whereHelpiiLives: return "where_helpii_lives"
        case .helpiiGetsLost: return "helpii_gets_lost"
        case .whereHeardAbout: return "where_heard_about"
        case .pickLanguage: return "pick_language"
        case .openHelpii: return "open_helpii"
        case .hatched: return "hatched"
        case .skillSelection: return "skill_selection"
        case .readyToStart: return "ready_to_start"
        case .modelSetup: return "model_setup"
        case .voiceSetup: return "voice_setup"
        }
    }

    /// Four steps are kept for their numbers and analytics names only: nothing leads to them and they have no pages.
    public var isReachable: Bool {
        switch self {
        case .whereHelpiiLives, .helpiiGetsLost, .skillSelection, .readyToStart: return false
        default: return true
        }
    }
}

public enum DiscoveryChannel: String, CaseIterable, Sendable, Hashable {
    case instagramAd = "Instagram Ad", instagram = "Instagram", youtubeAd = "YouTube Ad", youtube = "YouTube"
    case tiktok = "TikTok", x = "X/Twitter", linkedIn = "LinkedIn", reddit = "Reddit", chatGPT = "ChatGPT"
    case claude = "Claude", google = "Google", friend = "A friend", other = "Other"

    public var title: String { rawValue }
}

/// Pure intro graph: welcome, model setup, voice setup, then the rest. There is no account; the person's own provider
/// keys are what connect the app.
public struct PreSignInIntroFlow: Sendable, Equatable {
    public private(set) var step: PreSignInIntroStep = .whatIsHelpii
    public var languageStepEnabled: Bool
    public var pickedChannel: DiscoveryChannel?
    public var otherDetail = ""

    public static let otherDetailLimit = 280
    public static let languageLimit = 6
    public static let suggestedLanguageLimit = 18
    /// Auto advance after a chip.
    public static let channelAdvanceDelay = 0.14
    public static let defaultVoice = "cedar"

    public init(languageStepEnabled: Bool = false) {
        self.languageStepEnabled = languageStepEnabled
    }

    public var backTarget: PreSignInIntroStep? {
        switch step {
        case .modelSetup: return .whatIsHelpii
        case .voiceSetup: return .modelSetup
        case .whereHeardAbout: return .voiceSetup
        case .pickLanguage: return .whereHeardAbout
        case .openHelpii: return languageStepEnabled ? .pickLanguage : .whereHeardAbout
        case .skillSelection, .readyToStart: return .openHelpii
        default: return nil
        }
    }

    public var hasFooter: Bool {
        switch step {
        case .whereHeardAbout: return pickedChannel == .other
        case .openHelpii: return false
        default: return true
        }
    }

    public mutating func goBack() { if let target = backTarget { step = target } }

    /// The pages in the order they are walked, for the side rail.
    public var railSteps: [PreSignInIntroStep] {
        [.whatIsHelpii, .modelSetup, .voiceSetup, .whereHeardAbout] + (languageStepEnabled ? [.pickLanguage] : []) + [.openHelpii, .hatched]
    }

    /// "Get started" on the welcome page.
    public mutating func begin() {
        guard step == .whatIsHelpii else { return }
        step = .modelSetup
    }

    /// The model page's Continue. The page only offers it once a provider is connected.
    public mutating func continueFromModel() {
        guard step == .modelSetup else { return }
        step = .voiceSetup
    }

    /// The voice page's Continue, or its "use my Mac's voice" skip.
    public mutating func continueFromVoice() {
        guard step == .voiceSetup else { return }
        step = .whereHeardAbout
    }

    private var afterDiscovery: PreSignInIntroStep { languageStepEnabled ? .pickLanguage : .openHelpii }

    /// Returns true when the 0.14 s auto advance should be scheduled; Other focuses the field instead.
    public mutating func pick(_ channel: DiscoveryChannel) -> Bool {
        pickedChannel = channel
        return channel != .other
    }

    /// The delayed task only fires if still on step 3.
    public mutating func channelAdvanceFired() {
        guard step == .whereHeardAbout else { return }
        step = afterDiscovery
    }

    /// Returns `skipped` or `filled`.
    @discardableResult
    public mutating func submitOther() -> String {
        guard step == .whereHeardAbout else { return "skipped" }
        step = afterDiscovery
        return otherDetail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "skipped" : "filled"
    }

    public mutating func setOtherDetail(_ text: String) { otherDetail = String(text.prefix(Self.otherDetailLimit)) }

    public mutating func continueFromLanguage() {
        guard step == .pickLanguage else { return }
        step = .openHelpii
    }

    /// Colour picked, task sets the step only when still 5.
    public mutating func colorPicked() {
        guard step == .openHelpii else { return }
        step = .hatched
    }

    /// Otherwise "Suggested for you" when there are suggestions, then "More languages", which has no heading without
    /// them. The rest are cut to 18. The suggestions are the Mac's preferred languages.
    public static func languageSections(
        _ languages: [(code: String, name: String)], preferredCodes: [String], query: String
    ) -> [(title: String?, languages: [(code: String, name: String)])] {
        let query = query.trimmingCharacters(in: .whitespaces).lowercased()
        if !query.isEmpty { return [(nil, languages.filter { $0.name.lowercased().contains(query) })] }
        func base(_ code: String) -> String { code.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { $0.lowercased() } ?? code.lowercased() }
        let wanted = Set(preferredCodes.map(base))
        let suggested = languages.filter { wanted.contains(base($0.code)) }
        let chosen = Set(suggested.map(\.code))
        let rest = Array(languages.filter { !chosen.contains($0.code) }.prefix(suggestedLanguageLimit))
        if suggested.isEmpty { return [(nil, rest)] }
        return [("Suggested for you", suggested), ("More languages", rest)]
    }

    /// Up to six languages; `limitReached` drives the "Up to <n> languages" line.
    public static func toggleLanguage(_ code: String, in picked: [String]) -> (picked: [String], limitReached: Bool) {
        if picked.contains(code) { return (picked.filter { $0 != code }, false) }
        if picked.count >= languageLimit { return (picked, true) }
        return (picked + [code], false)
    }

    /// What the language event carries: the picked codes, or `automatic` when none is picked.
    public static func languageAnalyticsValue(_ picked: [String]) -> String {
        picked.isEmpty ? "automatic" : picked.joined(separator: ",")
    }
}

/// Fixed intro copy.
public enum IntroCopy {
    public static func title(_ step: PreSignInIntroStep, name: String?) -> String {
        switch step {
        case .whatIsHelpii: return "Welcome to HeyHelpii"
        case .modelSetup: return "Choose your model"
        case .voiceSetup: return "Choose a voice"
        case .whereHeardAbout: return "How did you hear about us?"
        case .pickLanguage: return "Choose languages"
        case .openHelpii: return "Choose a color"
        case .hatched: return name.map { "Hi, \($0)" } ?? "Hello"
        default: return ""
        }
    }

    /// One short line under the title.
    public static func subtitle(_ step: PreSignInIntroStep) -> String {
        switch step {
        case .whatIsHelpii: return "An AI assistant that lives on your Mac."
        case .modelSetup: return "Use your own API key."
        case .voiceSetup: return "Optional."
        case .whereHeardAbout: return "Optional."
        case .pickLanguage: return "Optional."
        case .openHelpii: return "For your cursor."
        case .hatched: return "I'm HeyHelpii."
        default: return ""
        }
    }

    /// The details behind a page's info button. Nil for a page that needs none.
    public static func info(_ step: PreSignInIntroStep) -> String? {
        switch step {
        case .modelSetup: return "Requests go to the provider on your account. The key stays in your Mac's Keychain."
        case .voiceSetup: return "Without a voice key, HeyHelpii uses your Mac's built-in voice."
        case .pickLanguage: return "With none picked, HeyHelpii answers in the language you speak."
        default: return nil
        }
    }

    public static let giveHome = "Give me a home"
    public static let continueTitle = "Continue"
    public static let otherPrompt = "Where did you hear about us?"
    public static let startTitle = "Get started"
    /// The notch card of someone who closed the setup without a key.
    public static let addKeyTitle = "Add your API key"
    /// The voice page's skip while no saved key can speak.
    public static let skipVoice = "Use my Mac's voice"
    /// The same skip when another saved key already gives the app a voice: nothing changes by skipping.
    public static let skipVoiceForNow = "Skip for now"
    public static let railTitles: [PreSignInIntroStep: String] = [
        .whatIsHelpii: "Welcome", .modelSetup: "Model", .voiceSetup: "Voice", .whereHeardAbout: "About you",
        .pickLanguage: "Language", .openHelpii: "Color", .hatched: "Hello",
    ]

    public static func searchPrompt(count: Int) -> String { "Search \(count) languages" }
    public static func noMatch(_ query: String) -> String { "No languages match \"\(query)\"." }
    public static func limitReached(_ limit: Int) -> String { "Up to \(limit) languages." }

    public static func displayName(fullName: String?, email: String?) -> String? {
        if let first = fullName?.split(whereSeparator: \.isWhitespace).first { return String(first) }
        guard let local = email?.split(separator: "@", omittingEmptySubsequences: false).first else { return nil }
        guard let part = local.split(whereSeparator: { ".+_".contains($0) }).first, part.count > 1 else { return nil }
        return part.capitalized
    }
}

/// One stage of the hatch timeline. `sleep` follows the animation.
public struct HatchStage: Equatable, Sendable {
    public var animation: OnboardingAnimationSpec?
    public var progress: Double?
    public var rotation: Double?
    public var glyph: Double?
    public var glow: Double?
    public var sleep: Double

    public init(
        _ animation: OnboardingAnimationSpec?, progress: Double? = nil, rotation: Double? = nil,
        glyph: Double? = nil, glow: Double? = nil, sleep: Double = 0
    ) {
        self.animation = animation
        self.progress = progress
        self.rotation = rotation
        self.glyph = glyph
        self.glow = glow
        self.sleep = sleep
    }
}

/// The hatch animation, stage by stage: the glow, the mark fading in, four wiggles, a squeeze, then the spring to full
/// size.
public enum HatchTimeline {
    public static let initialProgress = 0.3

    public static func stages(reduceMotion: Bool) -> [HatchStage] {
        if reduceMotion {
            return [HatchStage(.easeOut(0.6), progress: 1, glyph: 1, glow: 1, sleep: 0.7)]
        }
        var stages = [
            HatchStage(.easeOut(0.55), glow: 1, sleep: 0.6),
            // The first wiggle starts as the mark fades in: there is no pause between them.
            HatchStage(.easeOut(0.3), glyph: 1),
        ]
        for (progress, rotation) in [(0.5, 14.0), (0.34, -12.0), (0.55, 16.0), (0.32, -10.0)] {
            stages.append(HatchStage(.easeInOut(0.35), progress: progress, rotation: rotation, sleep: 0.35))
        }
        stages.append(HatchStage(.easeIn(0.4), progress: 0.22, rotation: -6, sleep: 0.4))
        stages.append(HatchStage(.spring(response: 0.5, damping: 0.55), progress: 1, rotation: 0, sleep: 0.7))
        return stages
    }

    /// How the title, the message and the button each come in: a quick ease that settles without overshoot.
    public static func revealAnimation(reduceMotion: Bool) -> OnboardingAnimationSpec {
        reduceMotion ? .easeOut(0.18)
            : .timingCurve(0.23, OnboardingAnimationSpec.settleCurveControlY, 0.32, 1, duration: 0.4)
    }

    /// The pause between the title, the message and the button: 60 ms, or 30 with Reduce Motion.
    public static func revealGap(reduceMotion: Bool) -> Double { reduceMotion ? 0.03 : 0.06 }

    /// How far colour swatch `index` has come in when the row's reveal is at `amount`. Each starts a little after the
    /// one before it.
    public static func swatchReveal(amount: Double, index: Int) -> Double {
        min(1, max(0, (amount - Double(index) * 0.11) / 0.56))
    }

    public static func colorRevealAnimation(reduceMotion: Bool) -> OnboardingAnimationSpec {
        reduceMotion ? .easeOut(0.12)
            : .timingCurve(0.23, OnboardingAnimationSpec.settleCurveControlY, 0.32, 1, duration: 0.58)
    }

    public static let powerUpLeadIn = 0.25
    public static let powerUpHold = 0.32
    public static let postLandingWait = 0.75

    /// (scale, time) and (angle, time) power-up keyframes.
    public static let powerUpScale: [(value: Double, duration: Double)] = [(1, 0.04), (1.18, 0.1), (0.94, 0.08), (1, 0.08)]
    public static let powerUpAngle: [(value: Double, duration: Double)] = [(0, 0.04), (10, 0.08), (-7, 0.08), (0, 0.1)]
    public static let enterShakeAngles: [Double] = [-12, 10, -7, 4, 0]
    public static let enterShakeDurations: [Double] = [0.04, 0.07, 0.07, 0.07, 0.07]
}

/// Hatch flight overlay timeline and geometry.
public enum HatchFlight {
    public static let windowLevel = 102

    /// Where the mark takes off, in screen points: the middle of the intro panel's page. The page begins after the step
    /// list, so that is half the list's width right of the panel's own middle.
    public static func startPoint(panelFrame: CGRect, railWidth: CGFloat) -> CGPoint {
        CGPoint(x: panelFrame.midX + railWidth / 2, y: panelFrame.midY)
    }

    /// Where the mark lands: beside the notch and half the notch's height below the top of the screen. The notch
    /// counts as 32 points high where the screen has one, and 20 where it has none.
    public static func landingPoint(screen: CGRect, hardwareNotchWidth: CGFloat, hasHardwareNotch: Bool) -> CGPoint {
        let x = screen.midX + max(240, hardwareNotchWidth + 70) / 2 - 26
        let h: CGFloat = hasHardwareNotch ? 32 : 20
        return CGPoint(x: x, y: screen.maxY - h / 2)
    }

    public struct Pose: Equatable, Sendable {
        public var position: CGPoint
        public var scale: Double
        public var opacity: Double
        public var rotation: Double
        public var glow: Double
    }

    /// Points are in the overlay's top-left view coordinates.
    public static func start(_ point: CGPoint) -> Pose {
        Pose(position: point, scale: 1, opacity: 1, rotation: 0, glow: 0.9)
    }

    public static func land(start: CGPoint, landing: CGPoint) -> CGPoint { CGPoint(x: landing.x - 44, y: landing.y) }

    public static func mid(start: CGPoint, landing: CGPoint) -> Pose {
        let l = land(start: start, landing: landing)
        return Pose(
            position: CGPoint(x: (start.x + l.x) / 2, y: min(start.y, l.y) - 80),
            scale: 0.78, opacity: 1, rotation: -14, glow: 0.78
        )
    }

    public static func end(start: CGPoint, landing: CGPoint) -> Pose {
        Pose(position: land(start: start, landing: landing), scale: 0.26, opacity: 0, rotation: -32, glow: 0.2)
    }

    public enum Event: Equatable, Sendable { case notchShouldExpand, landed, peekFinishing, completed }

    /// Absolute times from the start: 0.72, 0.96, 3.46, 3.68.
    public static let events: [(time: Double, event: Event)] = [
        (0.72, .notchShouldExpand), (0.96, .landed), (3.46, .peekFinishing), (3.68, .completed),
    ]
    public static let firstLeg = OnboardingAnimationSpec.easeOut(0.42)
    public static let secondLeg = OnboardingAnimationSpec.easeIn(0.3)
    public static let firstLegDuration = 0.42
}

/// Window flags as data, tested without opening a window.
public struct OnboardingPanelSpec: Equatable, Sendable {
    public var contentSize: CGSize
    public var nonactivating: Bool
    public var level: Int
    public var isFloating: Bool
    public var hasShadow: Bool
    public var ignoresMouse: Bool
    public var movableByBackground: Bool
    public var collectionBehaviorRaw: UInt
    /// `HelpiiWindowCapturePolicy` role argument.
    public var captureRole: Int
    /// True for a panel whose content is drawn dark whatever the Mac's appearance. The panel is then dark as well, so
    /// what the system draws inside it (spinners, selected text, the caret, scroll bars) is made for a dark window.
    public var isDark: Bool

    public static let intro = OnboardingPanelSpec(
        contentSize: CGSize(width: 600, height: 320), nonactivating: false, level: 0, isFloating: false,
        hasShadow: true, ignoresMouse: false, movableByBackground: true, collectionBehaviorRaw: 0x100, captureRole: 2, isDark: true
    )
    public static let tutorial = OnboardingPanelSpec(
        contentSize: CGSize(width: 650, height: 420), nonactivating: false, level: 0, isFloating: false,
        hasShadow: true, ignoresMouse: false, movableByBackground: true, collectionBehaviorRaw: 0x100, captureRole: 2, isDark: true
    )
    /// CanJoinAllSpaces | fullScreenAuxiliary | ignoresCycle.
    public static func hatchFlight(screenSize: CGSize) -> OnboardingPanelSpec {
        OnboardingPanelSpec(
            contentSize: screenSize, nonactivating: true, level: HatchFlight.windowLevel, isFloating: true,
            hasShadow: false, ignoresMouse: true, movableByBackground: false,
            collectionBehaviorRaw: (1 << 0) | 0x100 | (1 << 6), captureRole: 1, isDark: false
        )
    }
}
