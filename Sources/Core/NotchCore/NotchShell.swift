import CoreGraphics
import Foundation

/// One instruction for the app's AppKit half.
public enum NotchShellCommand: Equatable, Sendable {
    case presenter(NotchPresenterEffect)
    case window(NotchWindowCommand)
}

/// What the shell needs from AppKit between calls. The host refreshes it before calling in.
public struct NotchShellEnvironment: Equatable, Sendable {
    public var screens: NotchScreenSet
    public var mouseLocation: CGPoint
    public var streamMode: Bool
    /// Inputs the presenter does not own; `NotchPresenter.sizingInputs(base:)` fills in the rest.
    public var sizingInputs: NotchSizingInputs
    /// Measurement and the screen of the controller that made it.
    public var homePanelMeasurement: NotchHomePanelMeasurement?
    /// Any notch panel is key, for tutorial step `textMode`.
    public var anyNotchPanelIsKey: Bool

    public init(
        screens: NotchScreenSet = NotchScreenSet(screens: []),
        mouseLocation: CGPoint = .zero,
        streamMode: Bool = false,
        sizingInputs: NotchSizingInputs = NotchSizingInputs(),
        homePanelMeasurement: NotchHomePanelMeasurement? = nil,
        anyNotchPanelIsKey: Bool = false
    ) {
        self.screens = screens
        self.mouseLocation = mouseLocation
        self.streamMode = streamMode
        self.sizingInputs = sizingInputs
        self.homePanelMeasurement = homePanelMeasurement
        self.anyNotchPanelIsKey = anyNotchPanelIsKey
    }
}

public struct NotchHomePanelMeasurement: Equatable, Sendable {
    public var display: NotchDisplayIdentifier
    public var size: CGSize

    public init(display: NotchDisplayIdentifier, size: CGSize) {
        self.display = display
        self.size = size
    }
}

public extension NotchPresenter {
    /// The size function's inputs that this presenter owns.
    func sizingInputs(base: NotchSizingInputs) -> NotchSizingInputs {
        var inputs = base
        inputs.isTextInputAgentFollowUp = isTextInputAgentFollowUp
        inputs.textInputExtraLineCount = textInputExtraLineCount
        inputs.textInputAttachmentCount = textInputAttachmentCount
        inputs.responseText = world.notchTextResponseStreamingText
        inputs.responseHasFinishedStreaming = world.notchTextResponseHasFinishedStreaming
        inputs.tutorialStepLocked = world.isTutorialStepLocked
        inputs.responseFollowUpExtraLineCount = textResponseFollowUpExtraLineCount
        inputs.responseFollowUpAttachmentCount = textResponseFollowUpAttachmentCount
        inputs.introSkillPingScaleBias = introSkillPingScaleBias
        inputs.peek.tab = tabs.selected
        return inputs
    }
}

/// The window manager's logic in one value: presenter, routing, hover, overlay and scheduler wired as in
/// `NotchWindowManager`. Host calls a method, then executes `takeCommands()` in order.
public struct NotchShell: Sendable {
    public static let tabChangeReapplyDelay: TimeInterval = 0.2

    public var presenter: NotchPresenter
    public var windows = NotchWindowModel()
    public var hover = NotchHoverTracker()
    public var overlay = NotchSystemOverlayCoordinator()
    public var scheduler = NotchHoverTickScheduler()
    public var pickerYield = HelpiiSystemWindowPickerYield()
    public var environment = NotchShellEnvironment()
    public var measuring: any NotchTextMeasuring
    public private(set) var tabChangeReapplyDeadline: Date?
    public let ownPID: Int32
    var lastFrontmostPID: Int32?
    var observedSelectedTab: HelpiiNotchTab
    var commands: [NotchShellCommand] = []

    public init(presenter: NotchPresenter, measuring: any NotchTextMeasuring, ownPID: Int32) {
        self.presenter = presenter
        self.measuring = measuring
        self.ownPID = ownPID
        observedSelectedTab = presenter.tabs.selected
    }

    /// Everything to do since the last call. Runs the sinks for direct `presenter` calls first, so call this
    /// after every operation with the same `now`.
    public mutating func takeCommands(now: Date) -> [NotchShellCommand] {
        flushPresenter(now: now)
        defer { commands = [] }
        return commands
    }

    private mutating func window(_ command: NotchWindowCommand) {
        commands.append(.window(command))
    }

    private mutating func flushPresenter(now: Date) {
        for effect in presenter.takeEffects() {
            commands.append(.presenter(effect))
            if case .presentationChanged(_, let new) = effect {
                apply(new, now: now)
            }
        }
        if presenter.tabs.selected != observedSelectedTab {
            observedSelectedTab = presenter.tabs.selected
            selectedTabChanged(to: observedSelectedTab, now: now)
            // The presenter's own sink on the selected tab: leaving Chat (not for Document) ends the chat session.
            presenter.selectedTabChangedEndChatIfNeeded(isHistoryBusy: presenter.world.isChatHistoryBusy, now: now)
            for effect in presenter.takeEffects() {
                commands.append(.presenter(effect))
                if case .presentationChanged(_, let new) = effect { apply(new, now: now) }
            }
        }
        fileDragVisibilityChanged()
    }
}

// MARK: - Apply pipeline

public extension NotchShell {
    /// The 12 step apply pipeline.
    mutating func apply(_ new: NotchPresentation, now: Date) {
        let screens = environment.screens
        let previous = windows.lastAppliedPresentation

        // Step 1.
        windows.updateActiveExpansionDisplay(
            for: new,
            hovered: presenter.hoveredOverNotch,
            responseInProgress: presenter.world.notchTextResponseInProgress,
            screens: screens,
            mouseLocation: environment.mouseLocation
        )

        // Step 3. Step 2 is analytics.
        if new == .textInput, !overlay.isEngaged(now: now) {
            let target = windows.activeExpansionDisplayIdentifier ?? screens.primaryNotchScreen?.displayIdentifier
            if let target, windows.instances[target] != nil { window(.makeKeyAndOrderFront(target)) }
        }

        // Steps 4 and 5.
        let leftText = (previous == .textInput && new != .textInput) || (previous == .textResponse && new != .textResponse)
        if leftText {
            if presenter.world.tutorialPhase == .running(.textMode), environment.anyNotchPanelIsKey {
                window(.handFocusToTutorialWindow)
            } else {
                window(.releaseKeyboardFocusOnKeyPanels)
            }
        }
        if previous?.isAgentPeek == true, !new.isAgentPeek, new != .textInput {
            window(.releaseKeyboardFocusOnKeyPanels)
        }

        // Steps 6 to 9.
        let primary = screens.primaryNotchScreen
        let inputs = presenter.sizingInputs(base: environment.sizingInputs)
        var surfaces: [NotchDisplayIdentifier: CGRect] = [:]
        for screen in screens.screens {
            let id = screen.displayIdentifier
            guard var instance = windows.instances[id] else { continue }
            let display = NotchWindowModel.displayPresentation(
                global: new,
                display: screen,
                primaryDisplay: primary?.displayIdentifier,
                activeExpansionDisplay: windows.activeExpansionDisplayIdentifier,
                isCursorDocked: presenter.world.isHelpiiCursorDocked,
                dockedStripCoversMenuItems: presenter.dockedStripWouldCoverFrontmostAppMenuItems
            )
            let scale = NotchGeometry.contentScale(for: screen, streamMode: environment.streamMode)
            let sizing = NotchSizingDisplay(screen: screen, primary: primary)
            var displayInputs = inputs
            if let measurement = environment.homePanelMeasurement, measurement.display == id, inputs.peek.tab == .home {
                displayInputs.peek.homePanelSize = measurement.size
            } else {
                displayInputs.peek.homePanelSize = nil
            }
            let visibleSize = NotchVisibleSize.size(for: display, display: sizing, inputs: displayInputs, measuring: measuring)
            let visibleFrame = NotchGeometry.visibleFrame(visibleSize: visibleSize, presentation: display, screen: screen, contentScale: scale)
            let suppressed = windows.cachedFullscreenHostDisplayIdentifier == id && display.isAmbient

            instance.panelState = NotchPanelViewState(
                visibleSize: visibleSize,
                notchScreenOrigin: visibleFrame.origin,
                presentationOverride: display == new ? nil : display,
                isFloatingSliver: NotchGeometry.isFloatingSliver(presentation: display, screen: screen),
                isSuppressedForFullscreen: suppressed,
                contentScale: scale
            )
            let hitFrame: CGRect
            if suppressed {
                let closed = NotchGeometry.closedSize(for: screen)
                hitFrame = NotchGeometry.visibleFrame(visibleSize: closed, presentation: .idle, screen: screen, contentScale: scale)
            } else {
                hitFrame = visibleFrame
            }
            instance.visibleSilhouetteRectInHostBounds = NotchGeometry.silhouetteRectInHostBounds(hitFrame: hitFrame, envelope: instance.envelopeFrame)
            instance.lastAppliedFrame = hitFrame
            windows.instances[id] = instance
            surfaces[id] = hitFrame

            window(.publishPanelState(id, instance.panelState))
            window(.setVisibleSilhouetteRect(id, instance.visibleSilhouetteRectInHostBounds))
            let keepsAbove = NotchSystemOverlayCoordinator.keepsAboveMenuBar(
                visibleHeight: visibleSize.height,
                closedHeight: sizing.closedSize.height
            )
            if let level = overlay.updateSurface(id, visibleFrame: hitFrame, keepsAboveMenuBar: keepsAbove) {
                window(.setPanelLevel(id, level: level))
            }
        }

        // Step 10.
        windows.lastAppliedPresentation = new
        if windows.noteVisibleSurfaces(surfaces) {
            window(.postVisibleSurfaces(surfaces))
        }

        // Step 11.
        if new == .onboardingPinned {
            windows.collapseSuppressedUntil = now.addingTimeInterval(NotchWindowModel.pinnedCollapseSuppression)
        } else if new == .textInput {
            windows.collapseSuppressedUntil = now.addingTimeInterval(NotchWindowModel.textInputCollapseSuppression)
        }

        // Step 12.
        window(.requestCoalescedHoverTick)
    }

    mutating func applyCurrent(now: Date) {
        apply(presenter.presentation, now: now)
    }

    /// The conditional sinks.
    mutating func observed(_ trigger: NotchApplyTrigger, now: Date) {
        if trigger.appliesCurrent(presenter.presentation, selectedTab: presenter.tabs.selected) {
            applyCurrent(now: now)
        }
    }

    /// With its trailing re-apply.
    mutating func reconcile(currentPanelFrames: [NotchDisplayIdentifier: CGRect], now: Date) {
        let reconciled = windows.reconcile(
            screens: environment.screens.screens,
            currentPanelFrames: currentPanelFrames,
            streamMode: environment.streamMode
        )
        commands.append(contentsOf: reconciled.map { .window($0) })
        for case .removePanel(let id) in reconciled { overlay.removeSurface(id) }
        for case .createPanel(let id, _) in reconciled {
            if let level = overlay.updateSurface(id, visibleFrame: nil, keepsAboveMenuBar: true) {
                window(.setPanelLevel(id, level: level))
            }
        }
        applyCurrent(now: now)
    }

    /// A file drag targeting the notch holds it through Mission Control.
    private mutating func fileDragVisibilityChanged() {
        let keeps = presenter.isFileDropTargetingNotch || presenter.textInputOpenedByFileDrag
        guard keeps != windows.keepsNotchVisibleThroughMissionControl else { return }
        windows.keepsNotchVisibleThroughMissionControl = keeps
        window(.setCollectionBehavior(rawValue: NotchWindowModel.collectionBehaviorRawValue(keepsVisibleThroughMissionControl: keeps)))
    }
}

// MARK: - Hover tick

public extension NotchShell {
    /// `probeFullscreenHost` runs only when the 0.75 s probe is due: the host display id from AXFullScreen on the
    /// frontmost app's focused window. Coordinates are global AppKit.
    mutating func hoverTick(
        now: Date,
        pressedMouseButtons: Int,
        currentPanelFrames: [NotchDisplayIdentifier: CGRect],
        probeFullscreenHost: () -> NotchDisplayIdentifier?
    ) {
        guard !windows.instances.isEmpty else { return }
        let mouse = environment.mouseLocation
        let screens = environment.screens

        // Step 2.
        let surfaceOpen = presenter.hoveredOverNotch || presenter.isTextInputActive || presenter.world.notchTextResponseInProgress
        if overlay.tick(now: now, surfaceOpen: surfaceOpen, force: false, mouseLocation: mouse, screens: screens.screens) {
            window(.probeOverlayWindows)
        }

        // Step 3.
        if hover.nextFullscreenHostProbeDeadline <= now {
            hover.nextFullscreenHostProbeDeadline = now.addingTimeInterval(NotchHoverTracker.fullscreenHostProbeInterval)
            let sample = probeFullscreenHost()
            if hover.lastObservedFullscreenHostProbeSample != .some(sample) {
                hover.lastObservedFullscreenHostProbeSample = .some(sample)
                refreshFullscreenHost(sample)
                applyCurrent(now: now)
            }
        }

        // Step 4.
        if hover.nextEnvelopeDriftProbeDeadline <= now {
            hover.nextEnvelopeDriftProbeDeadline = now.addingTimeInterval(NotchHoverTracker.envelopeDriftProbeInterval)
            if windows.hasEnvelopeDrift(currentPanelFrames: currentPanelFrames) {
                reconcile(currentPanelFrames: currentPanelFrames, now: now)
            }
        }

        // Step 5. Hover state never changes while a button is held.
        if presenter.textInputOpenedByFileDrag || presenter.isFileDropTargetingNotch {
            if pressedMouseButtons == 0 {
                presenter.fileDragEnded(now: now)
                flushPresenter(now: now)
            }
            return
        }
        if pressedMouseButtons != 0 { return }

        // Steps 6 and 7.
        let suppress = presenter.suppressHoverExpandUntilNotchReentry
        if suppress { hover.stickyHoverHitRect = nil }
        var hit: NotchDisplayIdentifier?
        for screen in screens.screens {
            let id = screen.displayIdentifier
            guard let instance = windows.instances[id] else { continue }
            let hoverHere = presenter.hoveredOverNotch && windows.activeExpansionDisplayIdentifier == id
            let stickyAllowed = hoverHere || hover.hoverDwellPendingDisplayIdentifier == id
            let rect = NotchHoverGeometry.hitRect(
                lastAppliedFrame: instance.lastAppliedFrame,
                sticky: stickyAllowed ? hover.stickyHoverHitRect : nil,
                suppress: suppress,
                hoverHere: hoverHere,
                screenFrame: screen.frame
            )
            if NotchHoverGeometry.hitRectContains(rect, point: mouse) {
                hover.stickyHoverHitRect = hover.stickyHoverHitRect.map { $0.union(rect) } ?? rect
                hit = id
                break
            }
        }

        // Step 8.
        hover.lastHoverTickFoundPointerOverNotch = hit != nil
        if hit == nil, suppress {
            presenter.rearmHoverIfDue(now: now)
            flushPresenter(now: now)
            hover.stickyHoverHitRect = nil
        }

        // Step 9.
        let level = hit.flatMap { overlay.level(for: $0) } ?? NotchSystemOverlayCoordinator.defaultLevel
        if overlay.pointerGate(hoverFound: hit != nil, point: mouse, now: now, level: level) {
            clearDwell()
            return
        }

        // Steps 10 to 12.
        if let hit {
            hover.hoverExitStartedAt = nil
            hover.pointerAwayFromOpenNotchSince = nil
            pointerOverNotch(hit, now: now)
            hover.pointerWasOnOpenNotch = presenter.presentation.isAgentPeek
        } else {
            pointerAwayFromNotch(now: now)
            closeOpenNotchLeftAlone(now: now)
        }
    }

    /// An open notch the pointer was on closes once the pointer has stayed off it for `awayClose` (3 s), as an outside
    /// click closes it. While something still needs it open (`keepsOpenWithPointerAway`) the wait starts again.
    private mutating func closeOpenNotchLeftAlone(now: Date) {
        guard presenter.presentation.isAgentPeek, presenter.isHeldOpen else {
            hover.pointerAwayFromOpenNotchSince = nil
            hover.pointerWasOnOpenNotch = false
            return
        }
        guard hover.pointerWasOnOpenNotch else { return }
        guard let since = hover.pointerAwayFromOpenNotchSince else {
            hover.pointerAwayFromOpenNotchSince = now
            return
        }
        guard now.timeIntervalSince(since) >= NotchHoverGeometry.awayClose else { return }
        if now < windows.collapseSuppressedUntil || presenter.keepsOpenWithPointerAway {
            hover.pointerAwayFromOpenNotchSince = now
            return
        }
        hover.pointerAwayFromOpenNotchSince = nil
        presenter.collapse(now: now)
        flushPresenter(now: now)
    }

    private mutating func clearDwell() {
        hover.hoverDwellPendingDisplayIdentifier = nil
        hover.hoverDwellStartedAt = nil
        if hover.isHoverDwellPublished {
            hover.isHoverDwellPublished = false
            window(.clearHoverDwell)
        }
    }

    /// Step 11.
    private mutating func pointerAwayFromNotch(now: Date) {
        clearDwell()
        if now < windows.collapseSuppressedUntil { return }
        guard presenter.hoveredOverNotch else {
            hover.hoverExitStartedAt = nil
            hover.stickyHoverHitRect = nil
            return
        }
        guard let started = hover.hoverExitStartedAt else {
            hover.hoverExitStartedAt = now
            return
        }
        if now.timeIntervalSince(started) < NotchHoverGeometry.exitGrace { return }
        hover.hoverExitStartedAt = nil
        presenter.setHover(false, screen: nil, now: now)
        flushPresenter(now: now)
        hover.stickyHoverHitRect = nil
    }

    /// Step 12.
    private mutating func pointerOverNotch(_ hit: NotchDisplayIdentifier, now: Date) {
        let isTextSurface = presenter.presentation.isTextSurface
        let same = windows.activeExpansionDisplayIdentifier == hit
        let hovered = presenter.hoveredOverNotch
        let switching = !same && hovered && !isTextSurface
        let peekHere = presenter.presentation.isAgentPeek && same
        let needsDwell = (!hovered && !peekHere) || switching

        if needsDwell {
            if hover.hoverDwellPendingDisplayIdentifier != hit {
                hover.hoverDwellPendingDisplayIdentifier = hit
                hover.hoverDwellStartedAt = now
                if !hovered, presenter.isHoverExpansionAllowed {
                    hover.isHoverDwellPublished = true
                    window(.warmHoverOpen)
                    window(.publishHoverDwell(startedAt: now, duration: NotchHoverGeometry.dwell))
                }
                return
            }
            guard let started = hover.hoverDwellStartedAt else { return }
            if now.timeIntervalSince(started) < NotchHoverGeometry.dwell { return }
        }
        clearDwell()

        if !isTextSurface { windows.activeExpansionDisplayIdentifier = hit }
        if !hovered {
            presenter.setHover(true, screen: hit, now: now)
            flushPresenter(now: now)
        } else if switching {
            presenter.setHover(true, screen: hit, now: now)
            flushPresenter(now: now)
            applyCurrent(now: now)
        }
    }

    /// Cache the sample and post when it differs.
    private mutating func refreshFullscreenHost(_ sample: NotchDisplayIdentifier?) {
        guard windows.cachedFullscreenHostDisplayIdentifier != sample else { return }
        windows.cachedFullscreenHostDisplayIdentifier = sample
        window(.postFullscreenHostDisplayChanged)
    }

    /// Call after every tick.
    mutating func rescheduleHoverTicks(pressedMouseButtons: Int, now: Date) -> NotchHoverTickScheduler.Plan {
        let interval = hover.housekeepingInterval(
            pressedMouseButtons: pressedMouseButtons,
            textInputOpenedByFileDrag: presenter.textInputOpenedByFileDrag,
            isFileDropTargetingNotch: presenter.isFileDropTargetingNotch,
            suppress: presenter.suppressHoverExpandUntilNotchReentry,
            hovered: presenter.hoveredOverNotch,
            isTextInputActive: presenter.isTextInputActive,
            responseInProgress: presenter.world.notchTextResponseInProgress,
            overlayEngaged: overlay.isEngaged(now: now)
        )
        let deadline = hover.nextDeadline(
            hovered: presenter.hoveredOverNotch,
            collapseSuppressedUntil: windows.collapseSuppressedUntil,
            now: now
        )
        return scheduler.reschedule(housekeepingInterval: interval, nextDeadline: deadline, now: now)
    }
}

// MARK: - Event handlers

public extension NotchShell {
    /// For global left and right mouse down.
    mutating func outsideMouseDown(at point: CGPoint, now: Date) {
        guard !presenter.isTextInputActive else { return }
        guard !presenter.world.notchTextResponseInProgress || presenter.isNotchChatSessionOpen else { return }
        guard presenter.isHeldOpen || presenter.isNotchDocumentOpen || presenter.isNotchChatSessionOpen else { return }
        let inOverlay = overlay.globalClick(at: point, now: now, screens: environment.screens.screens)
        if inOverlay {
            forceOverlayProbe(now: now)
            return
        }
        if windows.isInsideSurface(point) { return }
        presenter.collapse(now: now)
        flushPresenter(now: now)
    }

    mutating func applicationActivated(
        pid: Int32?,
        bundleID: String?,
        now: Date,
        probeFullscreenHost: () -> NotchDisplayIdentifier?
    ) {
        let isOtherApp = pid != ownPID
        let previousWasSelf = lastFrontmostPID == ownPID
        lastFrontmostPID = pid
        if let pid, overlay.noteActivation(pid: pid, bundleID: bundleID, now: now) {
            forceOverlayProbe(now: now)
            return
        }
        refreshFullscreenHost(probeFullscreenHost())
        applyCurrent(now: now)
        if isOtherApp, !previousWasSelf {
            presenter.collapse(now: now)
            flushPresenter(now: now)
        }
        // Other app and previous self while hovered: an activation handed back from this app keeps the surface.
    }

    mutating func activeSpaceChanged(now: Date, probeFullscreenHost: () -> NotchDisplayIdentifier?) {
        refreshFullscreenHost(probeFullscreenHost())
        applyCurrent(now: now)
    }

    /// The host also orders all panels front.
    mutating func showPanelNotification(now: Date) {
        if presenter.showPanelForOnboarding(now: now) {
            flushPresenter(now: now)
            windows.collapseSuppressedUntil = now.addingTimeInterval(NotchWindowModel.showPanelCollapseSuppression)
            window(.requestCoalescedHoverTick)
        }
    }

    /// `HelpiiNotchTabs.$selected`, deduped and without the first value.
    private mutating func selectedTabChanged(to tab: HelpiiNotchTab, now: Date) {
        let waitForHeight = tab == .chat
            && presenter.tabs.expandedReplyEntryID != nil
            && presenter.tabs.fullReplyContentHeight == nil
        if presenter.presentation.isAgentPeek, !waitForHeight {
            applyCurrent(now: now)
        }
        tabChangeReapplyDeadline = waitForHeight ? now.addingTimeInterval(Self.tabChangeReapplyDelay) : nil
        if tab != .settings, !(tab == .chat && presenter.isNotchChatSessionOpen) {
            window(.releaseKeyboardFocusOnKeyPanels)
        }
    }

    /// Picker active orders panels out; Mission Control alone does not, since panels are `.transient`.
    mutating func pickerYieldChanged() {
        window(pickerYield.isWindowPicker ? .orderOutAllPanels : .orderFrontHiddenPanels)
    }

    /// Fires presenter timers and the delayed tab re-apply. Arm one timer for `nextTimerDeadline`.
    mutating func fireDueTimers(now: Date) {
        presenter.fireDueTimers(now: now)
        flushPresenter(now: now)
        if let deadline = tabChangeReapplyDeadline, deadline <= now {
            tabChangeReapplyDeadline = nil
            if presenter.presentation.isAgentPeek { applyCurrent(now: now) }
        }
    }

    var nextTimerDeadline: Date? {
        [presenter.nextTimerDeadline, tabChangeReapplyDeadline].compactMap { $0 }.min()
    }

    private mutating func forceOverlayProbe(now: Date) {
        if overlay.tick(now: now, surfaceOpen: true, force: true, mouseLocation: environment.mouseLocation, screens: environment.screens.screens) {
            window(.probeOverlayWindows)
        }
    }

    /// Deliver the windows from a `probeOverlayWindows` command, already through `NotchSystemOverlayFilter`.
    mutating func overlayProbeFinished(windows found: [NotchSystemOverlayWindow]) {
        for change in overlay.probeFinished(windows: found) {
            window(.setPanelLevel(change.display, level: change.level))
        }
    }
}
