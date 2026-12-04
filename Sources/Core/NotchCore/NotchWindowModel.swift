import CoreGraphics
import Foundation

/// `NotchPanelViewState`, published per display.
public struct NotchPanelViewState: Equatable, Sendable {
    public var visibleSize: CGSize
    /// Origin of the visible frame. The root view has no reader.
    public var notchScreenOrigin: CGPoint
    /// Nil when equal to the global presentation.
    public var presentationOverride: NotchPresentation?
    public var isFloatingSliver: Bool
    public var isSuppressedForFullscreen: Bool
    public var contentScale: CGFloat

    public init(
        visibleSize: CGSize = .zero,
        notchScreenOrigin: CGPoint = .zero,
        presentationOverride: NotchPresentation? = nil,
        isFloatingSliver: Bool = false,
        isSuppressedForFullscreen: Bool = false,
        contentScale: CGFloat = 1
    ) {
        self.visibleSize = visibleSize
        self.notchScreenOrigin = notchScreenOrigin
        self.presentationOverride = presentationOverride
        self.isFloatingSliver = isFloatingSliver
        self.isSuppressedForFullscreen = isSuppressedForFullscreen
        self.contentScale = contentScale
    }
}

/// `NotchScreenInstance` minus its AppKit members.
public struct NotchScreenInstance: Equatable, Sendable {
    public var envelopeFrame: CGRect
    public var lastAppliedFrame: CGRect
    public var panelState: NotchPanelViewState
    /// `visibleSilhouetteRectInHostBounds` for the hit tests.
    public var visibleSilhouetteRectInHostBounds: CGRect

    public init(envelopeFrame: CGRect, lastAppliedFrame: CGRect = .null) {
        self.envelopeFrame = envelopeFrame
        self.lastAppliedFrame = lastAppliedFrame
        panelState = NotchPanelViewState()
        visibleSilhouetteRectInHostBounds = .zero
    }
}

/// What the window manager's AppKit half must do.
public enum NotchWindowCommand: Equatable, Sendable {
    case createPanel(NotchDisplayIdentifier, envelope: CGRect)
    /// `panel.setFrame(_, display: true)`, `hostingView.setFrame(0, 0, w, h)`.
    case setPanelFrame(NotchDisplayIdentifier, envelope: CGRect)
    /// `orderOut`, then drop the panel.
    case removePanel(NotchDisplayIdentifier)
    case makeKeyAndOrderFront(NotchDisplayIdentifier)
    case releaseKeyboardFocusOnKeyPanels
    /// During tutorial step `textMode`.
    case handFocusToTutorialWindow
    case publishPanelState(NotchDisplayIdentifier, NotchPanelViewState)
    case setVisibleSilhouetteRect(NotchDisplayIdentifier, CGRect)
    case setPanelLevel(NotchDisplayIdentifier, level: Int)
    /// Post `helpiiNotchVisibleSurfacesDidChange` with `NotchVisibleSurfaces`.
    case postVisibleSurfaces([NotchDisplayIdentifier: CGRect])
    /// `requestTick` of the scheduler: coalesced to the next main queue turn.
    case requestCoalescedHoverTick
    /// `collectionBehavior` for all panels, as `NSWindow.CollectionBehavior` raw value.
    case setCollectionBehavior(rawValue: UInt)
    /// Post `helpiiFullscreenHostDisplayChanged`.
    case postFullscreenHostDisplayChanged
    /// Start a `CGWindowListCopyWindowInfo` overlay probe; deliver its result to `overlayProbeFinished`.
    case probeOverlayWindows
    /// Step 12: warm `helpii-text-open`, run the prewarm.
    case warmHoverOpen
    /// Publish `NotchHoverDwellState(startedAt, duration)` to `companion.notchHoverDwell`.
    case publishHoverDwell(startedAt: Date, duration: TimeInterval)
    case clearHoverDwell
    /// Picker yield turned on or off.
    case orderOutAllPanels
    case orderFrontHiddenPanels
}

public enum NotchApplyTrigger: Hashable, Sendable {
    case dockedStripCoverageChanged
    case textInputMetricsChanged
    case responseStreamingTextChanged
    case responseGalleryChanged
    case responseFinishedOrFollowUpMetricsChanged
    case cursorDockedChanged
    case integrationUsageChanged
    /// `HelpiiNotchTabs` expanded reply id and full reply height, on the chat tab.
    case expandedReplyHeightChanged
    case topArcFrontCardSizeChanged
    case introSkillPingScaleBiasChanged

    /// True when the sink would call apply with the current presentation.
    public func appliesCurrent(_ current: NotchPresentation, selectedTab: HelpiiNotchTab) -> Bool {
        switch self {
        case .dockedStripCoverageChanged:
            return true
        case .textInputMetricsChanged:
            return current == .textInput
        case .responseStreamingTextChanged, .responseGalleryChanged, .responseFinishedOrFollowUpMetricsChanged:
            return current == .textResponse
        case .cursorDockedChanged:
            return current == .onboardingPinned || current == .textInput || current == .textResponse
        case .integrationUsageChanged:
            return current.liveEvent != nil
        case .expandedReplyHeightChanged:
            return selectedTab == .chat && current.isAgentPeek
        case .topArcFrontCardSizeChanged:
            return current.isAgentPeek
        case .introSkillPingScaleBiasChanged:
            return current == .liveEvent(.introSkillPing)
        }
    }
}

/// Per-display routing and the panel state it produces.
public struct NotchWindowModel: Equatable, Sendable {
    public static let pinnedCollapseSuppression: TimeInterval = 0.32
    public static let textInputCollapseSuppression: TimeInterval = 0.45
    public static let showPanelCollapseSuppression: TimeInterval = 1.6
    public static let outsideClickGrace: CGFloat = 3

    public var instances: [NotchDisplayIdentifier: NotchScreenInstance] = [:]
    public var activeExpansionDisplayIdentifier: NotchDisplayIdentifier?
    public var lastAppliedPresentation: NotchPresentation?
    public var keepsNotchVisibleThroughMissionControl = false
    public var cachedFullscreenHostDisplayIdentifier: NotchDisplayIdentifier?
    public var collapseSuppressedUntil = Date.distantPast
    public private(set) var lastVisibleSurfaces: [NotchDisplayIdentifier: CGRect]?

    public init() {}

    /// `.canJoinAllSpaces`, then `.stationary` when a file drag holds the notch through Mission Control or else
    /// `.transient`, `.fullScreenAuxiliary`, `.ignoresCycle`.
    public static func collectionBehaviorRawValue(keepsVisibleThroughMissionControl: Bool) -> UInt {
        1 | (keepsVisibleThroughMissionControl ? 0x10 : 0x8) | 0x100 | 0x40
    }

    /// The presenter holds one global presentation; each display gets a possibly different one.
    public static func displayPresentation(
        global: NotchPresentation,
        display: NotchScreenDescription,
        primaryDisplay: NotchDisplayIdentifier?,
        activeExpansionDisplay: NotchDisplayIdentifier?,
        isCursorDocked: Bool,
        dockedStripCoversMenuItems covered: Bool
    ) -> NotchPresentation {
        let id = display.displayIdentifier
        let isPrimary = id == primaryDisplay
        let routedDockedIdle: NotchPresentation =
            !display.hasHardwareNotch || (isPrimary && covered) ? .idle : .liveEvent(.dockedIdle)

        switch global {
        case .idle:
            return .idle
        case .liveEvent(.skillPinned):
            return isPrimary ? global : .idle
        case .liveEvent(.restingMark(let docked)):
            if isPrimary, !covered { return global }
            return docked ? routedDockedIdle : .idle
        case .liveEvent(.agentPeek):
            if id == activeExpansionDisplay { return global }
            return isCursorDocked ? routedDockedIdle : .idle
        case .liveEvent(.dockedIdle):
            return routedDockedIdle
        case .liveEvent:
            return global
        case .onboardingPinned, .textInput, .textResponse:
            if id == activeExpansionDisplay { return global }
            return isCursorDocked ? routedDockedIdle : .idle
        }
    }

    /// The first step of every apply.
    public mutating func updateActiveExpansionDisplay(
        for presentation: NotchPresentation,
        hovered: Bool,
        responseInProgress: Bool,
        screens: NotchScreenSet,
        mouseLocation: CGPoint
    ) {
        switch presentation {
        case .liveEvent(.agentPeek), .onboardingPinned, .textInput, .textResponse:
            guard activeExpansionDisplayIdentifier == nil else { return }
            activeExpansionDisplayIdentifier =
                screens.expansionScreen(containing: mouseLocation)?.displayIdentifier
                ?? instances.keys.min()
        case .liveEvent:
            if !responseInProgress, !hovered { activeExpansionDisplayIdentifier = nil }
        case .idle:
            if !hovered { activeExpansionDisplayIdentifier = nil }
        }
    }

    /// Every display keeps one panel; a presentation change never resizes it. The caller re-applies the current
    /// presentation afterwards.
    public mutating func reconcile(
        screens: [NotchScreenDescription],
        currentPanelFrames: [NotchDisplayIdentifier: CGRect],
        streamMode: Bool
    ) -> [NotchWindowCommand] {
        var commands: [NotchWindowCommand] = []
        for screen in screens {
            let id = screen.displayIdentifier
            let scale = NotchGeometry.contentScale(for: screen, streamMode: streamMode)
            let envelope = NotchGeometry.envelopeFrame(for: screen, contentScale: scale)
            if var instance = instances[id] {
                let current = currentPanelFrames[id] ?? instance.envelopeFrame
                if NotchGeometry.envelopeNeedsUpdate(newEnvelope: envelope, storedEnvelope: instance.envelopeFrame, currentPanelFrame: current) {
                    instance.envelopeFrame = envelope
                    instances[id] = instance
                    commands.append(.setPanelFrame(id, envelope: envelope))
                }
            } else {
                instances[id] = NotchScreenInstance(envelopeFrame: envelope)
                commands.append(.createPanel(id, envelope: envelope))
            }
        }
        let live = Set(screens.map(\.displayIdentifier))
        for id in instances.keys.sorted() where !live.contains(id) {
            instances[id] = nil
            commands.append(.removePanel(id))
        }
        return commands
    }

    /// The drift probe's test: any panel more than 0.5 pt off its stored envelope.
    public func hasEnvelopeDrift(currentPanelFrames: [NotchDisplayIdentifier: CGRect]) -> Bool {
        instances.contains { id, instance in
            guard let frame = currentPanelFrames[id] else { return false }
            return !NotchGeometry.framesMatch(frame, instance.envelopeFrame)
        }
    }

    /// Inside any `lastAppliedFrame` grown by 3 pt.
    public func isInsideSurface(_ point: CGPoint) -> Bool {
        instances.values.contains { instance in
            guard !instance.lastAppliedFrame.isNull else { return false }
            return instance.lastAppliedFrame
                .insetBy(dx: -Self.outsideClickGrace, dy: -Self.outsideClickGrace)
                .contains(point)
        }
    }

    /// Step 10 of the pipeline: post only when the rectangles changed.
    mutating func noteVisibleSurfaces(_ surfaces: [NotchDisplayIdentifier: CGRect]) -> Bool {
        guard surfaces != lastVisibleSurfaces else { return false }
        lastVisibleSurfaces = surfaces
        return true
    }
}
