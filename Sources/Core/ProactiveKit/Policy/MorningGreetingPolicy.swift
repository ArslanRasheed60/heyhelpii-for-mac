import Foundation

public enum MorningGreetingPolicy {
    public static let faces: [String] = [
        "＼(^_^ )", "( ^_^)／", "(^o^)", "(^‿^)", "(・∀・)", "(￣▽￣)", "( ˘▽˘)", "(=^･^=)", "(^_^)v",
        "＼(^o^)／", "( ´▽`)", "(⌒‿⌒)", "(＾▽＾)", "(・ω・)ノ", "(^-^)ノ", "( ˙▿˙ )", "☀(^_^)☀",
    ]

    public static let phrases: [String] = [
        "good morning sunshine. today's looking good.",
        "morning! water first, then everything else.",
        "good morning. hope you got some real sleep.",
        "hey, good morning. nice to see you.",
        "morning! let's take it slow today.",
        "morning. step by step today. we've got it.",
        "good morning. holler if you need me.",
        "morning! coffee time, i'll wait.",
        "morning. new day, blank page.",
        "morning! eat something, then we conquer.",
        "hey, you're up. let's get going.",
        "morning! sun's up. let's go.",
        "hey you. good to have you back.",
        "good morning! that to-do list is in trouble.",
        "hi, morning. glad to see you.",
        "morning! whatever comes today, we'll handle it.",
        "good morning. perfect day to build something fun.",
        "morning! little wins today. they stack up.",
    ]

    public static let fallbackPhrase = "good morning"
    public static let fallbackFace = "＼(^_^ )"

    /// `6 < hour < 12`, so 07:00 through 11:59 local time.
    public static func isInWindow(_ date: Date, calendar: Calendar) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return 6 < hour && hour < 12
    }

    /// In window and not greeted → 15 s; otherwise seconds until 07:00 today or tomorrow, at least 15 s. Fallbacks
    /// `+15` and `+86400` when the calendar math fails.
    public static func nextDelay(now: Date, greetedToday: Bool, calendar: Calendar) -> TimeInterval {
        if isInWindow(now, calendar: calendar), !greetedToday { return ProactiveConstants.greetingPollFloor }
        guard let sevenToday = calendar.date(bySettingHour: 7, minute: 0, second: 0, of: now) else {
            return ProactiveConstants.greetingPollFloor
        }
        if now < sevenToday {
            return max(ProactiveConstants.greetingPollFloor, sevenToday.timeIntervalSince(now))
        }
        guard let sevenTomorrow = calendar.date(byAdding: .day, value: 1, to: sevenToday) else {
            return ProactiveConstants.greetingFallbackDayDelay
        }
        return max(ProactiveConstants.greetingPollFloor, sevenTomorrow.timeIntervalSince(now))
    }

    /// Random face, space, random phrase.
    public static func greetingText(random: ProactiveRandomSource) -> String {
        let face = faces.isEmpty ? fallbackFace : faces[random.index(below: faces.count)]
        let phrase = phrases.isEmpty ? fallbackPhrase : phrases[random.index(below: phrases.count)]
        return "\(face) \(phrase)"
    }

    /// Why a trigger or fire stopped.
    public enum Bail: String, Equatable, Sendable {
        case onboardingOrPermissions
        case visualSurfacesSuppressed
        case alreadyArmed
        case outsideWindow
        case alreadyGreeted
        case noRecentInput
        case busy
        case alreadyFiring
        case dayRolledOver
        case quietContext
    }

    public struct TriggerState: Sendable {
        public var snapshot: ProactiveAppSnapshot
        public var isArmed: Bool
        public var isFiring: Bool
        public var greetedToday: Bool
        public var idleSeconds: TimeInterval
        public var now: Date

        public init(snapshot: ProactiveAppSnapshot, isArmed: Bool, isFiring: Bool, greetedToday: Bool, idleSeconds: TimeInterval, now: Date) {
            self.snapshot = snapshot
            self.isArmed = isArmed
            self.isFiring = isFiring
            self.greetedToday = greetedToday
            self.idleSeconds = idleSeconds
            self.now = now
        }
    }

    /// Guards in order. Nil means arm the 10 s task.
    public static func triggerBail(_ state: TriggerState, calendar: Calendar) -> Bail? {
        let app = state.snapshot
        if !app.onboardingComplete || !app.corePermissionsGranted { return .onboardingOrPermissions }
        if app.compatibilityMode { return .visualSurfacesSuppressed }
        if state.isArmed { return .alreadyArmed }
        if !isInWindow(state.now, calendar: calendar) { return .outsideWindow }
        if state.greetedToday { return .alreadyGreeted }
        if state.idleSeconds > ProactiveConstants.idleLimit { return .noRecentInput }
        if !app.voiceIdle || app.voiceBubbleShowing { return .busy }
        if state.isFiring { return .alreadyFiring }
        return nil
    }

    /// Rechecks after the 10 s arm delay. Nil means write both keys and stream.
    public static func fireBail(_ state: TriggerState, armedDayKey: String, calendar: Calendar) -> Bail? {
        let app = state.snapshot
        if !isInWindow(state.now, calendar: calendar) { return .outsideWindow }
        if app.compatibilityMode { return .visualSurfacesSuppressed }
        if state.greetedToday { return .alreadyGreeted }
        if SuggestionPolicy.dayKey(for: state.now, calendar: calendar) != armedDayKey { return .dayRolledOver }
        if !app.voiceIdle || app.voiceBubbleShowing { return .busy }
        if app.quietContext { return .quietContext }
        return nil
    }
}
