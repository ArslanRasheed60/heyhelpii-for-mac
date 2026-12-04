import CoreGraphics
import Foundation

/// The controller's phase.
public enum TakeOverPhase: Sendable, Equatable {
    case offered(goal: String)
    case driving(goal: String, step: Int)
    case idle
}

/// How a drive ended.
public enum TakeOverEnding: Int, Sendable, Equatable, CaseIterable {
    case finished
    case userTookOver
    case safetyStop
    case couldNotSee
    /// Kept so job results and copy stay parallel.
    case outOfAgentMessages
    case failed

    public var analyticsName: String {
        switch self {
        case .finished: "finished"
        case .userTookOver: "user_took_over"
        case .safetyStop: "safety_check"
        case .couldNotSee: "could_not_see"
        case .outOfAgentMessages: "out_of_agent_messages"
        case .failed: "failed"
        }
    }
}

/// What a job step hears back when its drive ends.
public struct AgentDriveOutcome: Sendable, Equatable {
    public var ending: TakeOverEnding
    public var summary: String?
    public var actions: [String]

    public init(ending: TakeOverEnding, summary: String?, actions: [String]) {
        self.ending = ending
        self.summary = summary
        self.actions = actions
    }
}

/// What kind of drive runs. The analytics names and the job and setup branches stay.
public enum TakeOverDriveKind: String, Sendable, Equatable {
    case user
    case setup
    case job
}

/// A local analytics record. Nothing leaves the machine unless the app sends it somewhere.
public struct TakeOverAnalyticsEvent: Sendable, Equatable {
    public var action: String
    public var properties: TakeoverJSONObject

    public init(action: String, properties: TakeoverJSONObject = [:]) {
        self.action = action
        self.properties = properties
    }
}

@MainActor
public protocol TakeOverAnalyticsRecording: AnyObject {
    func record(_ event: TakeOverAnalyticsEvent)
}

public struct JobDriveAdoption {
    public var jobName: String?
    public var threadID: String?
    public var onEnded: @MainActor (AgentDriveOutcome) -> Void

    public init(jobName: String?, threadID: String?, onEnded: @escaping @MainActor (AgentDriveOutcome) -> Void) {
        self.jobName = jobName
        self.threadID = threadID
        self.onEnded = onEnded
    }
}

/// A screen the overlay can cover. `safeAreaTopInset` is the notch height, which sets the glow's corner radius.
public struct DriveScreen: Sendable, Equatable {
    public var frame: CGRect
    public var safeAreaTopInset: CGFloat

    public init(frame: CGRect, safeAreaTopInset: CGFloat = 0) {
        self.frame = frame
        self.safeAreaTopInset = safeAreaTopInset
    }
}

/// What the app supplies to a drive. The voice, drawing and brain behind these belong to other subsystems.
@MainActor
public protocol TakeOverHost: AnyObject {
    func speak(_ line: String)
    /// Cancels voice output in flight and supersedes running tool calls.
    func stopVoiceOutput()
    /// Stops current speech.
    func stopSpeech()
    /// `realtimeResponseAudioPlaybackBeganCount`: how many voice replies have begun playing.
    var audioPlaybackBeganCount: Int { get }

    func clearScreenDrawingForDrive()
    func cancelDrawingAndPointing()

    func sendBrainAppMessage(_ text: String)
    /// Runs the first brain turn of a drive with `capture` attached and returns when the turn ends.
    func runDriveTurn(instruction: String, capture: DriveScreenCapture) async

    func restoreCompanionAfterDrive()

    func approvedJobStep(matching goal: String) -> JobDriveAdoption?
    /// Off, an offer or a start with no yes drives at once, with no card.
    var asksBeforeDriving: Bool { get }
}

extension TakeOverHost {
    public var asksBeforeDriving: Bool { true }
}

/// The screens as the drive sees them. The real implementation sits on the app's capture service and NSScreen.
@MainActor
public protocol DriveScreenProviding: AnyObject {
    func captureAllScreens() async -> [DriveScreenCapture]
    /// JPEG of a region (AppKit global coordinates) at display resolution.
    func captureZoom(region: CGRect, of capture: DriveScreenCapture) async throws -> Data
    var mouseLocation: CGPoint { get }
    /// Height of the screen with origin zero, nil when none is.
    var primaryScreenHeight: CGFloat? { get }
    /// The target app's window screen when a bundle is given, else the frontmost app window's.
    func workScreen(targetBundleID: String?) -> DriveScreen?
    var fallbackScreen: DriveScreen? { get }
}

/// The overlay as the controller drives it. `TakeOverOverlay` is the real one.
@MainActor
public protocol TakeOverOverlaying: AnyObject {
    func show(on screen: DriveScreen?, accent: DriveColor, status: String)
    func updateStatus(_ status: String)
    func setActing(_ acting: Bool)
    func setWaitingForUserMouse(_ waiting: Bool)
    func hide(animated: Bool)
}

public func selectDriveCapture(
    from captures: [DriveScreenCapture], workScreenFrame: CGRect?, previous: DriveScreenCapture?, mouseLocation: CGPoint
) -> DriveScreenCapture? {
    if let workScreenFrame, let match = captures.first(where: { $0.frame == workScreenFrame }) { return match }
    if let previous, let match = captures.first(where: { $0.frame == previous.frame }) { return match }
    if let match = captures.first(where: { $0.frame.contains(mouseLocation) }) { return match }
    if let match = captures.first(where: { $0.isPrimary }) { return match }
    return captures.first
}
