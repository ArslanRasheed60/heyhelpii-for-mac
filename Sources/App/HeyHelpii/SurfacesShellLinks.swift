import HelpiiModel
import AppKit
import HelpiiSound
import Combine
import CompanionApp
import SurfacesApp
import WorkApp
import EdgeDeckKit
import Foundation
import JobsKit
import NotchCore
import OnboardingKit
import AppCore
import ProactiveKit
import ShortcutsKit
import SwiftUI
import SystemContext

/// Feeds Surfaces from Companion and Work: everything `NotchOwnInputs`, the edge deck's cards and the tour read that lives elsewhere. Built by the
/// shell's `connect()`, starts no timer of its own, and owns its subscriptions.
@MainActor
final class SurfacesShellLinks {
    private let surfaces: SurfacesFeature
    private let companion: CompanionFeature
    private let work: WorkFeature
    private var subscriptions: Set<AnyCancellable> = []
    private var lastPhases: [String: HelpiiJobRailPhase] = [:]
    private var knownJobs: Set<String> = []

    init(surfaces: SurfacesFeature, companion: CompanionFeature, work: WorkFeature) {
        self.surfaces = surfaces
        self.companion = companion
        self.work = work
        connectEdge()
        connectProactive()
        connectShortcuts()
        connectDictation()
        connectJobs()
        connectVolume()
        connectPermissionGuide()
    }

    private func connectPermissionGuide() {
        surfaces.onboarding.guide.boundaryTracker = GuideBoundaryTracker()
    }

    private func connectEdge() {
        // Work's cards carry the answer face, plan, live line and requests.
        surfaces.edge.cardProvider = work.shelf
        var late = EdgeDeckLateActions()
        let work = work
        late.startOffered = { [weak work] id in work?.proactive.startOffered(jobID: id, adjustedWords: nil) }
        late.holdKeysLabel = { [weak companion] in companion?.hotkeyConfiguration.bindings.voice.displayString ?? "" }
        late.beginTextEntry = { [weak surfaces] key in surfaces?.edge.controller.beginTextEntry(key: key) }
        surfaces.edge.lateActions = late
        let director = surfaces.onboarding.tourDirector
        director.edgeShowcase = { [weak surfaces] on in surfaces?.edge.setTourShowcase(on) }
        director.openNotchHome = { [weak surfaces] open in
            guard let onboarding = surfaces?.onboarding else { return }
            open ? onboarding.revealOpenNotchOnHome() : onboarding.revealFoldNotch()
        }
        director.startJob = { [weak work] job in
            // `spawnArguments`: a `new_helpii` is founded first, and the job runs as that Helpii.
            var slug = job.helpiiSlug
            if slug == nil, let new = job.newHelpii {
                slug = work?.jobs.roster.createHelpii(name: new.name, role: new.role ?? "", oneLiner: new.description ?? "").slug
            }
            let request = JobStartRequest(title: job.title, prompt: job.task ?? job.pitch ?? job.title, agentSlug: slug)
            Task { _ = await work?.startJob(request) }
        }
        director.sendPillText = { [weak companion] pill in
            // The text goes as the turn, and a plan as `[Pill]`. The plan is never shown.
            if let plan = pill.plan?.trimmingCharacters(in: .whitespacesAndNewlines), !plan.isEmpty { companion?.addNote(AppMomentNotes.pill(pill.text, plan: plan)) }
            companion?.submitText(pill.ask ?? pill.text, attachments: [], threadKey: nil)
        }
        director.fadeDrawing = { [weak companion] in companion?.canvas.clear(fade: true) }
    }

    private func connectProactive() {
        let coordinator = work.proactive.coordinator
        let notch = surfaces.notch
        coordinator.appTips.$activeLearning
            .sink { [weak notch] active in
                notch?.ownInputs.learningPrompt = active.map { NotchLearningPrompt(skillID: $0.skillID, displayName: $0.displayName, bundleIdentifier: $0.bundleIdentifier) }
                notch?.ownInputs.hasSidecarLearningSuggestion = active != nil
            }
            .store(in: &subscriptions)
        coordinator.appTips.$spotifyTipActive
            .sink { [weak notch] in notch?.ownInputs.isSpotifyVoiceTipActive = $0 }
            .store(in: &subscriptions)
        coordinator.meetings.$activeEvent
            .sink { [weak notch] event in
                guard let notch else { return }
                guard let event else {
                    notch.ownInputs.meetingCountdown = nil
                    notch.ownInputs.meetingPrimaryURL = nil
                    notch.ownInputs.meetingActionKind = nil
                    notch.ownInputs.meetingURLString = nil
                    return
                }
                let model = MeetingCountdownViewModel(event: event)
                notch.ownInputs.meetingCountdown = NotchMeetingCountdown(title: model.title, startsAt: event.startsAt, hasJoinAction: model.primaryURL != nil)
                notch.ownInputs.meetingPrimaryURL = model.primaryURL
                notch.ownInputs.meetingActionKind = model.primaryAction.flatMap { NotchMeetingActionKind(rawValue: $0.rawValue) }
                notch.ownInputs.meetingURLString = event.meetingURL?.absoluteString
            }
            .store(in: &subscriptions)
        coordinator.invitation.$notice
            .combineLatest(coordinator.invitation.$isPresented)
            .sink { [weak self] notice, presented in self?.updateMorning(notice: notice, presented: presented) }
            .store(in: &subscriptions)

        var actions = notch.noticeActions
        actions.dismissMeeting = { [weak coordinator] in coordinator?.meetings.dismiss() }
        actions.joinMeeting = { [weak coordinator] in coordinator?.meetings.tapPrimaryAction() }
        actions.dismissSpotifyTip = { [weak coordinator] in coordinator?.appTips.dismissSpotifyTip() }
        actions.activateLearning = { [weak coordinator] in coordinator?.appTips.activateLearningSkill() }
        actions.dismissLearning = { [weak coordinator] in coordinator?.appTips.dismissLearning() }
        actions.morningPrimary = { [weak coordinator] in
            guard let invitation = coordinator?.invitation else { return }
            invitation.hasPaperToday() ? invitation.readPaper() : invitation.showMe()
        }
        actions.morningSecondary = { [weak coordinator] in coordinator?.invitation.dismiss() }
        // The whole invitation is gated off.
        actions.firstName = { SurfacesHomeGreeting.firstName(displayName: NSFullUserName(), email: nil) }
        actions.holdKeysLabel = { [weak companion] in companion?.hotkeyConfiguration.bindings.voice.displayString ?? "" }
        actions.thumbnail = { [weak surfaces] in surfaces?.edge.thumbnails.cached(path: $0) }
        // The notch update card's open shows the job's report in the notch when it has one.
        actions.openUpdate = { [weak work, weak notch = surfaces.notch] key in
            // The job is marked seen, then its report opens in the notch.
            if key.hasPrefix("job:") { work?.markSeen(jobID: String(key.dropFirst(4))) }
            if key.hasPrefix("job:"), notch?.showJobReport(jobID: String(key.dropFirst(4)), source: .notchCard) == true { return }
            work?.openHomeWindow(key: key)
        }
        actions.updateButton = { [weak work] key in work?.openHomeWindow(key: key) }
        actions.updateOpenPreview = { [weak self] key, path in self?.openUpdateFile(railKey: key, path: path) }
        actions.updateOpenReady = { [weak self] key in self?.openUpdateOutput(railKey: key) }
        actions.updateRequest = { [weak surfaces] key, request, title in surfaces?.performUpdateRequest(railKey: key, request: request, title: title) }
        notch.noticeActions = actions
    }

    private func updateMorning(notice: MorningSuggestionsNotice?, presented: Bool) {
        let notch = surfaces.notch
        let invitation = work.proactive.coordinator.invitation
        notch.ownInputs.hasMorningSuggestionsNotice = notice != nil
        notch.ownInputs.hasActiveMorningNotice = notice != nil && presented
        guard let notice else {
            notch.ownInputs.morningCard = nil
            return
        }
        let headline = invitation.headlineProvider()
        let model = MorningNoticeViewModel(
            noticeID: notice.id, taskCount: notice.cardIDs.count, hasPaperToday: invitation.hasPaperToday(), headline: headline.headline, headlineLine: headline.line,
            remainingSeconds: invitation.remainingSeconds)
        notch.ownInputs.morningCard = NotchMorningCard(
            title: model.title, subtitle: model.subtitle, headline: model.headline, headlineLine: model.headlineLine,
            primary: .init(title: model.primaryAction.title, symbol: model.primaryAction.symbol, help: model.primaryAction.help),
            secondary: .init(title: model.secondaryAction.title, symbol: nil, help: model.secondaryAction.help), hasPaperToday: model.hasPaperToday,
            // The faces take the looks of the notice's cards' senders.
            faces: invitation.cardsProvider().filter { notice.cardIDs.contains($0.id) }.compactMap(\.helpiiSlug))
    }

    /// TourShortcuts from the user's real bindings.
    private func connectShortcuts() {
        companion.hotkeyConfiguration.bindingsPublisher
            .sink { [weak self] _ in
                guard let self else { return }
                self.surfaces.onboarding.tour.shortcuts = self.tourShortcuts()
            }
            .store(in: &subscriptions)
        surfaces.onboarding.tour.shortcuts = tourShortcuts()
    }

    private func tourShortcuts() -> TourShortcuts {
        let bindings = companion.hotkeyConfiguration.bindings
        return Self.shortcuts(voice: bindings.voice, text: bindings.text, dictation: bindings.dictation)
    }

    static func shortcuts(voice: VoiceHoldShortcut, text: VoiceHoldShortcut, dictation: VoiceHoldShortcut) -> TourShortcuts {
        TourShortcuts(
            voiceKeys: keys(voice), voiceDisplay: voice.displayString, textKeys: keys(text), textDisplay: text.displayString, textIsDoubleTap: text.triggerKind == .doubleTapModifier,
            dictationKeys: keys(dictation), dictationDisplay: dictation.displayString)
    }

    private static func keys(_ shortcut: VoiceHoldShortcut) -> Set<TutorialModifierKey> {
        var keys = Set<TutorialModifierKey>()
        if shortcut.modifierMask.contains(.control) { keys.insert(.control) }
        if shortcut.modifierMask.contains(.option) { keys.insert(.option) }
        if shortcut.modifierMask.contains(.command) { keys.insert(.command) }
        if shortcut.modifierMask.contains(.shift) { keys.insert(.shift) }
        if shortcut.modifierMask.contains(.function) { keys.insert(.fn) }
        return keys
    }

    private func connectDictation() {
        let notch = surfaces.notch
        companion.dictationStatusSink = { [weak notch, weak companion] status in
            notch?.mutatePresenter { presenter, now in presenter.setDictationStatus(label: status.label, isRecording: status.isRecording, now: now) }
            notch?.ownInputs.learnedDictationWord = status.learnedWord
            let wasShowing = notch?.ownInputs.clipboardNoticeTitle != nil
            notch?.ownInputs.clipboardNoticeTitle = status.clipboardTitle
            if !wasShowing, status.clipboardTitle != nil { companion?.dictationClipboardNoticeDisplayed() }
        }
        var actions = notch.noticeActions
        actions.removeLearnedWord = { [weak companion] _ in companion?.undoLearnedDictationWord() }
        notch.noticeActions = actions
        companion.shellHooks.microphoneNoticeChanged = { [weak notch] notice in
            notch?.ownInputs.microphoneNotice = notice.map { NotchCore.MicrophoneTroubleNotice(title: $0.title, subtitle: $0.subtitle, showsMicrophoneSettingsAction: $0.showsMicrophoneSettingsAction) }
        }
        companion.shellHooks.silentNoticeChanged = { [weak notch] notice in
            guard let notch else { return }
            var inputs = notch.ownInputs
            if let notice {
                inputs.mutedVoiceReplyNoticeSubtitle = notice.subtitle
                inputs.mutedVoiceReplyNoticeActionTitle = notice.actionTitle ?? ""
                inputs.mutedVoiceReplyNoticeSerial += 1
            }
            inputs.mutedVoiceReplyNoticeTitle = notice?.title
            notch.ownInputs = inputs
        }
    }

    /// Rail transitions become cards; a job created here plays the launch flight.
    private func connectJobs() {
        work.jobs.$tasks
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.jobsChanged() } }
            .store(in: &subscriptions)
        work.jobs.$helpiiTasks
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.jobsChanged() } }
            .store(in: &subscriptions)
        if let shelf = work.edgeShelfWork as? ShelfWork {
            shelf.pins = surfaces.edge.pins
            // The pins are one of the four publishers the dock refreshes from.
            surfaces.edge.pins.objectWillChange
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.jobsChanged() } }
                .store(in: &subscriptions)
            shelf.closedFromDockAt = { [weak engine = surfaces.edge.engine] in engine?.model.closedFromDockAt ?? [:] }
        }
        surfaces.edge.onCardStopped = { [weak notch = surfaces.notch] in notch?.dismissUpdate(railKey: $0) }
    }

    private static func isRegularFile(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    private func jobsChanged() {
        let notch = surfaces.notch
        for job in work.jobs.store.visibleJobs {
            let task = work.jobs.tasks[job.id]
            let phase = JobRail.phase(job: job, task: task)
            let previous = lastPhases[job.id]
            lastPhases[job.id] = phase
            if !knownJobs.contains(job.id) {
                knownJobs.insert(job.id)
                if previous == nil, phase == .queued || phase == .working {
                    let mouse = NSEvent.mouseLocation
                    surfaces.edge.playLaunchFlightForNewJob(
                        screens: NSScreen.screens.map { LaunchFlight.Screen(frame: $0.frame, visibleFrame: $0.visibleFrame) },
                        main: NSScreen.main.map { LaunchFlight.Screen(frame: $0.frame, visibleFrame: $0.visibleFrame) },
                        mouse: mouse, cursor: surfaces.cursor.lifecycle.renderedPosition(mouse: mouse), colorHex: surfaces.cursor.model.state.cursorColor.hex)
                }
            }
            guard let previous, previous != phase else { continue }
            guard let kind = Self.updateKind(phase, stoppedByUser: job.summary == JobCopy.stoppedByYou) else {
                // A card whose request is answered (the job runs again) puts itself away.
                if previous == .needsYou || previous == .failed || previous == .stopped { notch.dismissUpdate(railKey: "job:\(job.id)") }
                continue
            }
            let content = HelpiiArcCardContent(job: job, task: task)
            let routine = kind == .done && work.jobs.routineResultJobs.contains(job.id) ? routineInfo(jobID: job.id, helpiiSlug: nil) : nil
            var card = NotchUpdateCard(
                railKey: content.railKey, kind: kind, seed: job.id,
                title: kind == .done ? NotchUpdateCard.doneTitle(jobName: content.title, routineTitle: routine?.title, readyOutput: content.readyOutput) : content.title,
                body: NotchUpdateCard.doneBody(summary: content.summary),
                previewPaths: NotchUpdateCard.previewPaths(content.files.map(\.path)) { Self.isRegularFile($0) })
            card.isStopped = content.state == .stopped
            card.request = content.request
            card.contentTitle = content.title
            card.readyOutput = content.readyOutput
            card.hasReply = notch.hasJobReport(jobID: job.id)
            card.routine = routine
            card.chip = work.noteChip(forRailKey: content.railKey, size: 32)
            notch.presentUpdate(card)
        }
        helpiisChanged()
    }

    private func helpiisChanged() {
        let notch = surfaces.notch
        for identity in work.jobs.roster.identities {
            guard let task = work.jobs.helpiiTasks[identity.slug] else { continue }
            let key = "helpii:\(identity.slug)"
            let phase = JobRail.phase(task: task)
            let previous = lastPhases[key]
            lastPhases[key] = phase
            guard previous != phase else { continue }
            if phase == .working || phase == .queued {
                guard previous != .working, previous != .queued else { continue }
                let mouse = NSEvent.mouseLocation
                surfaces.edge.playLaunchFlightForNewJob(
                    screens: NSScreen.screens.map { LaunchFlight.Screen(frame: $0.frame, visibleFrame: $0.visibleFrame) },
                    main: NSScreen.main.map { LaunchFlight.Screen(frame: $0.frame, visibleFrame: $0.visibleFrame) },
                    mouse: mouse, cursor: surfaces.cursor.lifecycle.renderedPosition(mouse: mouse), colorHex: surfaces.cursor.model.state.cursorColor.hex)
            }
            guard previous != nil, let kind = Self.updateKind(phase) else { continue }
            var card = NotchUpdateCard(
                railKey: key, kind: kind, seed: identity.slug,
                title: kind == .done ? NotchUpdateCard.doneTitle(jobName: identity.name, routineTitle: nil, readyOutput: nil) : identity.name,
                body: NotchUpdateCard.doneBody(summary: kind == .done ? task.finalSummary : task.failureSummary),
                previewPaths: NotchUpdateCard.previewPaths(task.userFacingArtifactPaths) { Self.isRegularFile($0) })
            card.isStopped = phase == .stopped
            card.contentTitle = identity.name
            card.chip = work.noteChip(forRailKey: key, size: 32)
            notch.presentUpdate(card)
        }
    }

    /// The outcome decides the card's kind. One they stopped themselves gets none.
    static func updateKind(_ phase: HelpiiJobRailPhase, stoppedByUser: Bool = true) -> HelpiiNotchUpdateKind? {
        switch phase {
        case .needsYou: .needsYou
        case .failed: .failed
        case .stopped: stoppedByUser ? nil : .failed
        case .done: .done
        default: nil
        }
    }

    /// The routine a done run belongs to (the job's, else its Helpii's; the newest when several), with the short
    /// cadence the chip shows.
    private func routineInfo(jobID: String?, helpiiSlug: String?) -> NotchUpdateCard.Routine? {
        let routines = work.proactive.coordinator.routines.routines
        let match = routines.last { jobID != nil && $0.jobID == jobID } ?? routines.last { helpiiSlug != nil && $0.helpiiSlug == helpiiSlug }
        guard let routine = match else { return nil }
        return NotchUpdateCard.Routine(title: routine.title, cadence: RoutineCadence.intervalLabel(minutes: routine.intervalMinutes), runCount: routine.runCount)
    }

    /// The update card opens a file or what the job made, marking the job seen.
    private func openUpdateFile(railKey: String, path: String) {
        if railKey.hasPrefix("job:") { work.markSeen(jobID: String(railKey.dropFirst(4))) }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    private func openUpdateOutput(railKey: String) {
        guard railKey.hasPrefix("job:"), let job = work.jobs.store.book.job(id: String(railKey.dropFirst(4))) else {
            work.openHomeWindow(key: railKey)
            return
        }
        work.markSeen(jobID: job.id)
        switch HelpiiArcCardContent(job: job, task: work.jobs.tasks[job.id]).readyOutput {
        case .file(let path, _)?:
            NSWorkspace.shared.open(URL(fileURLWithPath: NotchUpdateCard.resolvedPath(path)))
        case .link(let url)?:
            if let url = URL(string: url) { NSWorkspace.shared.open(url) } else { work.openHomeWindow(key: railKey) }
        default:
            work.openHomeWindow(key: railKey)
        }
    }

    private func connectVolume() {
        var actions = surfaces.notch.noticeActions
        actions.restoreOutputVolume = { [weak companion] in companion?.restoreAudibleOutput() }
        // `NotchSkillPinnedSurface` draws `PowerUpAvatarView` for each active power-up.
        actions.pinnedSkillFace = { [weak work] index in
            guard let skills = work?.skillsBridge.skills, skills.activePowerUpIDs.indices.contains(index) else { return nil }
            let id = skills.activePowerUpIDs[index]
            return AnyView(SurfacesPowerUpFace(name: skills.powerUps.first { $0.id == id }?.displayName ?? id))
        }
        surfaces.notch.noticeActions = actions
    }
}

/// Probing runs only while the guide tracks the Screen Recording pane, and reads the Accessibility tree only when
/// already trusted.
@MainActor
final class GuideBoundaryTracker: PermissionGuideBoundaryTracking {
    private let tracker = ScreenRecordingGuideBoundaryTracker(prober: LiveGuideProber(), clock: LiveSystemClock())

    private func key(_ window: PermissionGuideTracker.Window) -> ScreenRecordingGuideBoundaryTracker.Key {
        .init(pid: window.pid, windowID: window.windowID, size: window.frame.size)
    }

    func update(window: PermissionGuideTracker.Window) { tracker.update(key: key(window), frame: window.frame) }
    func isAwaitingFirstProbe(window: PermissionGuideTracker.Window) -> Bool { tracker.isAwaitingFirstProbe(key: key(window)) }
    func boundary(window: PermissionGuideTracker.Window) -> PermissionGuideBoundary? {
        tracker.boundary(for: key(window)).map { PermissionGuideBoundary(topOffset: $0.topOffset, dropTargetOffset: $0.dropTargetOffset) }
    }
    func reset() { tracker.reset() }
}
