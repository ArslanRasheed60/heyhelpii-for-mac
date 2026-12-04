import Combine
import Foundation
import NotchCore
import SwiftUI

/// `NotchPanelViewState` as an observable object, one per display.
@MainActor
public final class NotchPanelViewStore: ObservableObject {
    @Published public var state: NotchPanelViewState
    public init(state: NotchPanelViewState = NotchPanelViewState()) { self.state = state }
}

/// What the root reads besides panel state.
@MainActor
public final class NotchRootModel: ObservableObject {
    @Published public var presentation: NotchPresentation = .idle
    @Published public var isChatBeingResized = false
    @Published public var isOnboardingIntroSequenceActive = false
    /// The onboarding chrome row is empty while this is on.
    @Published public var introHomeWelcomeActive = false
    @Published public var isSignedIn = false
    /// Tutorial step is `textMode`: the composer swaps in the ring close button.
    @Published public var isTutorialTextModeStep = false
    @Published public var tutorialComposerCountdownArmedAt: Date?
    /// Colour of the leading running task, the glow's tint and the thinking dots' tint.
    @Published public var leadingTaskTint: NotchRGBA?

    public init() {}

    /// Custom status and thinking do read it.
    public func glowTint(for presentation: NotchPresentation) -> NotchRGBA? {
        switch presentation {
        case .liveEvent(.activityCustomStatus), .liveEvent(.activityThinking), .liveEvent(.agentMultiActivity), .liveEvent(.agentTask):
            leadingTaskTint
        default:
            nil
        }
    }
}

/// Feeds the listening bars.
public protocol NotchAudioLevelSource: AnyObject {
    var currentAudioPowerLevel: Double { get }
    var audioPowerLevelPublisher: AnyPublisher<Double, Never> { get }
}

public struct NotchLeadingTask: Hashable, Sendable {
    public var seed: String
    public var title: String
    public init(seed: String, title: String) {
        self.seed = seed
        self.title = title
    }
}

/// Rotation lives here because the layer path's loop drives it.
@MainActor
public final class NotchActivityModel: ObservableObject {
    @Published public var isAlwaysOnVoiceModeEnabled = false
    @Published public var overlayCursorColorChoice = 0
    @Published public var runningTasks: [NotchLeadingTask] = []
    @Published public var runningTaskPredicateMatches = false
    @Published public private(set) var rotation = NotchMultiAgentRotation()
    public var audioLevel: (any NotchAudioLevelSource)?
    @Published public var workingCount = 0
    @Published public var alertPhase = NotchRestingMark.AlertPhase.idle
    // Agent activity is only reachable through a preview; the resolver never emits it.

    public init() {}

    public var runningCount: Int { runningTasks.count }
    public var leadingTaskIndex: Int { runningCount > 0 ? rotation.cursorIndex % runningCount : 0 }

    /// Called from the strip's `.task` loop.
    public func advanceRotationIfDue(elapsed: TimeInterval) -> Bool {
        var next = rotation
        guard next.advanceIfDue(elapsed: elapsed, count: runningCount) else { return false }
        withAnimation(CoreCurves.emphasized(duration: 0.34).animation) { rotation = next }
        return true
    }

    public func rotationSleep(elapsed: TimeInterval) -> TimeInterval { rotation.sleepInterval(elapsed: elapsed) }

    public func runningCountChanged() {
        rotation.reindex(count: runningCount)
    }
}

/// Notice inputs that the live event payload does not carry.
@MainActor
public final class NotchNoticeModel: ObservableObject {
    @Published public var clipboardSubtitle = NotchNotices.clipboardSubtitle
    /// `mutedSpeakerVoiceReplyNoticeRemainingSeconds`, from `NotchMutedReplyCountdown`.
    @Published public var mutedReplyRemainingSeconds: Double?
    /// The meeting's action and link: the button's title, and the site whose icon it shows otherwise.
    @Published public var meetingActionKind: NotchMeetingActionKind?
    @Published public var meetingURLString: String?
    public init() {}
}

/// Every button and hover callback of the surfaces here. All default to no-ops so previews and tests run alone.
public struct NotchSurfaceActions {
    public var dismissClipboardNotice: () -> Void = {}
    public var dismissLearnedWord: () -> Void = {}
    public var removeLearnedWord: () -> Void = {}
    public var dismissMicrophoneNotice: () -> Void = {}
    public var openMicrophoneSettings: () -> Void = {}
    public var dismissMeeting: () -> Void = {}
    public var joinMeeting: () -> Void = {}
    public var closeComposer: () -> Void = {}
    public var closeTutorialComposer: () -> Void = {}
    public var readAloudToggled: (Bool) -> Void = { _ in }
    public var checkForUpdates: () -> Void = {}
    public var logOut: () -> Void = {}
    public var quit: () -> Void = {}
    /// `userManuallyDismissedOnboardingPin = true`, hover setter `(false, nil)`.
    public var closeOnboardingPin: () -> Void = {}
    public init() {}
}

/// The root hosts them and applies its own frame.
public struct NotchExternalSurfaces {
    public struct Context {
        public var availableWidth: CGFloat
        public var hardwareNotchTopInset: CGFloat
        public var presentation: NotchPresentation
    }

    public var textInput: (Context) -> AnyView = { _ in AnyView(EmptyView()) }
    public var textResponse: (Context) -> AnyView = { _ in AnyView(EmptyView()) }
    public var agentPeek: (Context) -> AnyView = { _ in AnyView(EmptyView()) }
    /// `NotchVoicePill` over the peek, placed by the root. Host `NotchActivitySurface` with `compactGap: 12`.
    public var voicePill: (Context) -> AnyView = { _ in AnyView(EmptyView()) }
    public var onboardingCard: (Context) -> AnyView = { _ in AnyView(EmptyView()) }
    /// `IntroSkillPingSurface` content; wrap it in `RenderServerLoop` with `NotchMotionConsumers.introSkillPing`.
    public var introSkillPing: (Context) -> AnyView = { _ in AnyView(EmptyView()) }
    /// Skill pinned, sidecar, muted voice, document access, update card, drive, morning, tutorial invite.
    public var other: (NotchSurfaceKind, Context) -> AnyView = { _, _ in AnyView(Color.clear) }
    /// `NotchAgentStaticFaceBadge`; 26 pt.
    public var agentFace: (NotchLeadingTask) -> AnyView = { _ in AnyView(EmptyView()) }
    public init() {}
}
