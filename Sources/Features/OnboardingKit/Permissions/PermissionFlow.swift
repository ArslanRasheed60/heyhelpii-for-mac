import Foundation

public enum PermissionKind: Int, CaseIterable, Sendable, Hashable {
    case microphone, accessibility, screenRecording, screenContent

    public var name: String {
        switch self {
        case .microphone: return "Microphone"
        case .accessibility: return "Accessibility"
        case .screenRecording: return "Screen Recording"
        case .screenContent: return "Screen Content"
        }
    }

    public var chipLabel: String {
        switch self {
        case .microphone: return "Mic"
        case .accessibility: return "Access"
        case .screenRecording: return "Screen"
        case .screenContent: return "Capture"
        }
    }

    public var cardLine: String {
        switch self {
        case .microphone: return "Allow the microphone"
        case .accessibility: return "Allow Accessibility"
        case .screenRecording: return "Allow screen recording"
        case .screenContent: return "Confirm screen access"
        }
    }

    public var symbol: String {
        switch self {
        case .microphone: return "mic.fill"
        case .accessibility: return "hand.raised.fill"
        case .screenRecording: return "rectangle.dashed.badge.record"
        case .screenContent: return "sparkles.tv.fill"
        }
    }

    public var heroAssetName: String {
        switch self {
        case .microphone: return "permission-microphone-hero"
        case .accessibility: return "permission-accessibility-hero"
        case .screenRecording: return "permission-screen-recording-hero"
        case .screenContent: return "permission-screen-content-hero"
        }
    }

    /// Screen content has no pane.
    public var settingsURL: String? {
        switch self {
        case .microphone: return "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .accessibility: return "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
        case .screenRecording: return "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture"
        case .screenContent: return nil
        }
    }

    public var coachLine: String {
        switch self {
        case .microphone: return "Turn HeyHelpii on."
        case .accessibility: return "Add me under Accessibility."
        case .screenRecording: return "Add me under Screen Recording."
        case .screenContent: return "Pick a display to finish."
        }
    }

    public var usesFloatingGuide: Bool { self == .accessibility || self == .screenRecording }
}

public enum PermissionStatus: Int, CaseIterable, Sendable, Hashable {
    case notDetermined, prompting, waitingInSettings, waitingForPicker, restartRequired, granted, denied
}

public enum PermissionRequestTransition: Sendable, Hashable {
    case alreadyGranted, promptedBySystem, openedSystemSettings, waitingForPicker, denied
}

public enum PermissionFlowEntryContext: Sendable { case firstRun, recovery }

public enum PermissionCopy {
    /// `waitingInSettings` and `denied` read "Open"; `denied` on screen content reads "Try Again".
    public static func primaryTitle(_ kind: PermissionKind, _ status: PermissionStatus) -> String {
        switch status {
        case .notDetermined:
            switch kind {
            case .microphone: return "Grant Microphone"
            case .accessibility: return "Grant Accessibility"
            case .screenRecording: return "Grant Screen Recording"
            case .screenContent: return "Grant Access"
            }
        case .prompting: return kind == .microphone ? "Granting…" : "Waiting…"
        case .waitingForPicker: return kind == .screenContent ? "Granting…" : "Waiting…"
        case .restartRequired:
            return kind == .microphone || kind == .screenRecording ? "Quit & Reopen HeyHelpii" : "Open"
        case .granted: return "Granted"
        case .waitingInSettings: return "Open"
        case .denied: return kind == .screenContent ? "Try Again" : "Open"
        }
    }

    public static func isPrimaryEnabled(_ status: PermissionStatus) -> Bool {
        switch status {
        case .prompting, .waitingForPicker, .granted: return false
        default: return true
        }
    }

    public static func privacyLine(_ kind: PermissionKind, _ status: PermissionStatus) -> String {
        switch (status, kind) {
        case (.notDetermined, .microphone): return "Used only while you hold the shortcut."
        case (.notDetermined, .accessibility): return "So HeyHelpii can help in any app."
        case (.notDetermined, .screenRecording): return "Used only when you press the shortcut."
        case (.notDetermined, .screenContent): return "Takes one test screenshot."
        case (.prompting, .microphone): return "Choose Allow when your Mac asks."
        case (.prompting, .screenContent): return "Checking that HeyHelpii can see your screen…"
        case (.prompting, _): return "When asked, pick Open System Settings."
        case (.waitingInSettings, .microphone): return "Switch HeyHelpii on; pick Quit & Reopen if offered."
        case (.waitingInSettings, .accessibility): return "Add me under Accessibility."
        case (.waitingInSettings, _): return "Add me under Screen Recording."
        case (.restartRequired, .accessibility): return "Allow me in Settings to wrap up."
        case (.restartRequired, _): return "On in Settings already? Reopen so it takes effect."
        case (.granted, _): return "All set."
        case (.denied, .screenContent): return "The test screenshot didn’t work. Try again."
        case (.waitingForPicker, _): return "Pick a display to finish."
        case (.denied, _): return "Complete the step above to go on."
        }
    }

    public static func eyebrow(index: Int, total: Int, name: String) -> String { "\(index) of \(total) · \(name)" }
    public static func readyTitle(_ kind: PermissionKind) -> String { "\(kind.name) is ready." }
    public static let celebrationHeading = "Got it"
    public static let celebrationHold = 1.2

    public struct StepCopy: Equatable, Sendable {
        public var headline: String
        public var body: String
        public var footnote: String?
        public var action: String?
    }

    /// Step copy per status.
    public static func stepCopy(_ kind: PermissionKind, _ status: PermissionStatus) -> StepCopy {
        switch (kind, status) {
        case (.accessibility, .notDetermined):
            return .init(headline: "Let HeyHelpii work with the app in front of you.", body: "With Accessibility, HeyHelpii tracks the app in focus, works with text fields, and stays right beside what you’re doing.", footnote: "If your Mac already showed its one-time alert, we take you straight to the Accessibility pane.", action: "Ask for Accessibility")
        case (.accessibility, .prompting):
            return .init(headline: "Waiting on your Mac.", body: "If the Mac alert is still showing, pick Open System Settings in it. The guide joins Settings the moment it opens.", footnote: "Closed the alert? This row turns into Open so you can try again yourself.", action: "Waiting for Mac")
        case (.accessibility, .granted):
            return .init(headline: "Accessibility is ready.", body: "HeyHelpii can now keep up with whichever app you’re using.")
        case (.accessibility, .restartRequired):
            return .init(headline: "Wrap up Accessibility in System Settings.", body: "No relaunch is needed for Accessibility. Still stuck? Open the pane again and check HeyHelpii is switched on.", action: "Go to Accessibility")
        case (.accessibility, _):
            return .init(headline: "Add HeyHelpii to the Accessibility list.", body: "The guide stays next to System Settings while you drop HeyHelpii into the list. Not there? Show it in Finder and drag it in from there.", action: "Go to Accessibility")
        case (.screenRecording, .notDetermined):
            return .init(headline: "HeyHelpii looks at your screen only when you ask.", body: "Screenshots happen only while you ask for help. In Settings, put HeyHelpii in the Screen & System Audio Recording list.", footnote: "Your Mac may want a relaunch once Screen Recording is on.")
        case (.screenRecording, .prompting):
            return .init(headline: "Waiting on your Mac.", body: "Just like Accessibility: if the Mac alert is still showing, pick Open System Settings in it. The guide joins the Screen Recording pane once it appears.", footnote: "Closed the alert? This row turns into Open so you can go to Settings yourself.", action: "Waiting for Mac")
        case (.screenRecording, .granted):
            return .init(headline: "Screen Recording is ready.", body: "HeyHelpii can now look at your displays when you ask for help or send an image follow-up.")
        case (.screenRecording, .restartRequired):
            return .init(headline: "Choose Quit & Reopen to complete Screen Recording.", body: "Your Mac asks for this once Screen Recording is switched on. HeyHelpii comes back by itself and picks up where it left off.", footnote: "Dialog gone? The button below relaunches HeyHelpii for you.")
        case (.screenRecording, _):
            return .init(headline: "Switch HeyHelpii on under Screen Recording.", body: "HeyHelpii belongs in Screen & System Audio Recording, switched on (not System Audio Recording Only). Added it to the audio-only list? Put it in the screen list as well.", footnote: "If macOS then offers Quit & Reopen, go ahead.", action: "Go to Screen Recording")
        case (.microphone, .notDetermined):
            return .init(headline: "HeyHelpii hears you only while the shortcut is held.", body: "Push-to-talk, spoken follow-ups and hand-off recording all use the mic. It never runs in the background unless you turn it on.", footnote: "For now, speech recognition uses the built-in fallback.", action: "Allow Microphone")
        case (.microphone, .prompting):
            return .init(headline: "Waiting on the mic prompt.", body: "Allow HeyHelpii in the Mac dialog. If you close it or say no, this row turns into Open so you can finish in System Settings.")
        case (.microphone, .granted):
            return .init(headline: "Microphone is ready.", body: "Push-to-talk and spoken follow-ups are ready any time.")
        case (.microphone, .restartRequired):
            return .init(headline: "Reopen HeyHelpii to check the mic.", body: "Already on in Settings? Reopen to apply it. If not, switch it on there first.")
        case (.microphone, _):
            return .init(headline: "Switch HeyHelpii on under Microphone.", body: "Switch HeyHelpii on in System Settings, then pick Quit & Reopen if macOS offers it.", action: "Go to Microphone")
        case (.screenContent, .granted):
            return .init(headline: "Screen content is ready.", body: "When a help request needs your screen, HeyHelpii can look at the displays you allowed.")
        case (.screenContent, .denied):
            return .init(headline: "The test screenshot didn't work.", body: "Try again. Still failing? Quit & Reopen HeyHelpii, then make sure it’s on under Screen & System Audio Recording in System Settings.", action: "Try Again")
        case (.screenContent, .prompting):
            return .init(headline: "Checking that HeyHelpii can see your screen…", body: "Allow HeyHelpii if your Mac asks. Once the test screenshot works, you’ll move on automatically.")
        case (.screenContent, _):
            return .init(headline: "Allow one test screenshot.", body: "It confirms HeyHelpii can see your screen. Your Mac might ask for permission once.", action: "Grant Access")
        }
    }

    /// Fixed relaunch helper. Arguments: old pid, then app path; `arg0` is the name below.
    public static let relaunchScript = #"attempt=0; while kill -0 "$1" 2>/dev/null; do attempt=$((attempt + 1)); [ "$attempt" -lt 300 ] || exit 1; sleep 0.1; done; exec /usr/bin/open "$2""#
    public static let relaunchArgumentZero = "heyhelpii-relaunch"

    public static func relaunchArguments(pid: Int32, appPath: String) -> [String] {
        ["-c", relaunchScript, relaunchArgumentZero, String(pid), appPath]
    }
}

public struct PermissionPanelCardState: Equatable, Sendable {
    public var kind: PermissionKind
    public var progressIndex: Int
    public var totalSteps: Int
    public var eyebrowText: String
    public var title: String
    public var explanation: String
    public var privacyLine: String
    public var status: PermissionStatus
    public var primaryActionTitle: String
    public var isPrimaryActionEnabled: Bool
    public var showsSuccessTreatment: Bool
}

/// Coordinator state machine.
public struct PermissionFlowMachine: Sendable, Equatable {
    public let order: [PermissionKind] = PermissionKind.allCases
    public private(set) var statuses: [PermissionKind: PermissionStatus]
    /// Transient card between steps, held 1.2 s.
    public private(set) var celebrating: PermissionKind?
    public var entryContext: PermissionFlowEntryContext

    public init(entryContext: PermissionFlowEntryContext = .firstRun, statuses: [PermissionKind: PermissionStatus] = [:]) {
        self.entryContext = entryContext
        self.statuses = statuses
    }

    public func status(_ kind: PermissionKind) -> PermissionStatus { statuses[kind] ?? .notDetermined }

    public var active: PermissionKind? { order.first { status($0) != .granted } }
    public var allGranted: Bool { active == nil }
    public var completedSteps: [PermissionKind] { order.filter { status($0) == .granted } }

    public mutating func apply(_ transition: PermissionRequestTransition, to kind: PermissionKind) {
        switch transition {
        case .alreadyGranted: grant(kind)
        case .promptedBySystem: statuses[kind] = .prompting
        case .openedSystemSettings: statuses[kind] = .waitingInSettings
        case .waitingForPicker: statuses[kind] = .waitingForPicker
        case .denied: statuses[kind] = .denied
        }
    }

    /// Dialog closed or test screenshot failed.
    public mutating func promptEnded(_ kind: PermissionKind) {
        if status(kind) == .prompting { statuses[kind] = .denied }
    }

    /// Live poll result from the permission service.
    public mutating func observed(_ kind: PermissionKind, granted: Bool, needsRestart: Bool) {
        if needsRestart {
            statuses[kind] = .restartRequired
        } else if granted {
            grant(kind)
        }
    }

    private mutating func grant(_ kind: PermissionKind) {
        guard status(kind) != .granted else { return }
        statuses[kind] = .granted
        celebrating = kind
    }

    public mutating func celebrationFinished() { celebrating = nil }

    public var card: PermissionPanelCardState? {
        if let kind = celebrating { return card(kind, celebration: true) }
        return active.map { card($0, celebration: false) }
    }

    private func card(_ kind: PermissionKind, celebration: Bool) -> PermissionPanelCardState {
        let index = order.firstIndex(of: kind)! + 1
        let current = status(kind)
        return PermissionPanelCardState(
            kind: kind,
            progressIndex: index,
            totalSteps: order.count,
            eyebrowText: PermissionCopy.eyebrow(index: index, total: order.count, name: kind.name),
            title: celebration ? PermissionCopy.celebrationHeading : kind.cardLine,
            explanation: celebration ? PermissionCopy.readyTitle(kind) : PermissionCopy.privacyLine(kind, current),
            privacyLine: PermissionCopy.privacyLine(kind, current),
            status: current,
            primaryActionTitle: PermissionCopy.primaryTitle(kind, current),
            isPrimaryActionEnabled: PermissionCopy.isPrimaryEnabled(current),
            showsSuccessTreatment: celebration
        )
    }
}

public enum PermissionGuideTiming {
    public static let trackingInterval = 0.15
    public static let revealDelay = 0.18
    public static let suppressAfterDrag = 3.0
    public static let suppressLong = 4.0
    public static let settle = 0.32
    public static let settleExtra = 0.04
    public static let hide = 0.28
    public static let panelLevel = 3
    public static let systemSettingsBundleID = "com.apple.systempreferences"
}
