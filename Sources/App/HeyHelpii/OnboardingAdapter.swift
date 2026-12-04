import HelpiiModel
import CompanionApp
import SurfacesApp
import WorkApp
import Foundation
import JobsKit
import OnboardingKit
import ProactiveKit
import AppCore

/// The drawn tour note is written for this app. Reveal beats come from one model turn, with
/// OnboardingKit's fallback lines where it wrote none.
@MainActor
final class ShellOnboardingBackend: OnboardingBackend {
    private let companion: CompanionFeature
    private let work: WorkFeature
    private let access: ModelAccess
    private var interviewThread = ConversationThread()
    private var interviewBusy = false
    private var appliedSlugs: [String] = []
    private var slugsByKey: [String: String] = [:]
    private var revealLines: [String: String] = [:]
    private var plannedCards: [DrawnTourNote.PlannedCard] = []
    private var mouthQuietSince: Date?
    private var homeTourLines: [String: String] = [:]
    private var homeTourBookDone = true
    /// The finale's held first answer.
    private var finalePrefetch: CompanionTurnPrefetch?
    private var speakingWatch: Task<Void, Never>?
    /// Seconds of quiet are counted on this clock.
    var now: () -> Date = { Date() }
    /// The shell connects the tour.
    var skipInterviewTool: () -> Bool = { false }
    /// The interview page's bubble text.
    var interviewSpoken: (String) -> Void = { _ in }
    var drawnTourRunning: (Bool) -> Void = { _ in }

    init(companion: CompanionFeature, work: WorkFeature, access: ModelAccess) {
        self.companion = companion
        self.work = work
        self.access = access
    }

    func startInterviewSession(opener: String) {
        interviewThread = ConversationThread()
        speakInterviewLine(opener)
    }

    /// `responding` until the mouth is quiet: the page's status, field lock and greeting read the voice state.
    private func speakInterviewLine(_ text: String) {
        companion.speak(text)
        interviewSpoken(text)
        let state = companion.environment.companionState
        state.voiceState = .responding
        speakingWatch?.cancel()
        speakingWatch = Task { [weak self] in
            while let self, !Task.isCancelled, state.voiceState == .responding {
                if self.companion.isMouthQuiet {
                    state.voiceState = .idle
                    return
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }

    func sendInterviewAnswer(_ text: String, note: String) {
        interviewThread.appendUser(text: note.isEmpty ? text : "\(note)\n\n\(text)")
        interviewBusy = true
        let access = access
        let configuration = LaneBuilder.configuration(for: .interview)
        let thread = interviewThread
        let state = companion.environment.companionState
        let skip = skipInterviewTool
        Task { [weak self] in
            defer { self?.interviewBusy = false }
            // After the press path's own `setIdle`: the page shows Thinking and locks the field while the reply is made.
            if self != nil { state.voiceState = .processing }
            do {
                let key = try access.key()
                let model = try await access.model(for: configuration, key: key)
                var next = thread
                let hooks = TurnHooks(execute: { call in
                    guard call.name == "skip_onboarding_interview" else { return ToolRunResult(content: ToolResults.status("skipped")) }
                    let accepted = await MainActor.run { skip() }
                    return ToolRunResult(content: ToolResults.status(accepted ? "skipped" : "not_available"))
                })
                let result = try await access.runner.run(configuration: configuration, model: model, key: key, thread: &next, hooks: hooks)
                self?.interviewThread = next
                if !result.text.isEmpty {
                    self?.speakInterviewLine(result.text)
                } else if state.voiceState == .processing {
                    state.voiceState = .idle
                }
            } catch {
                self?.speakInterviewLine(ModelFailureCopy(error: error).line)
            }
        }
    }

    func endInterviewSession() {
        interviewBusy = false
        speakingWatch?.cancel()
        companion.interrupt()
    }

    func interviewReplyState() -> (replyDone: Bool, quiet: Double) {
        let quiet: Double
        if companion.isMouthQuiet {
            let since = mouthQuietSince ?? now()
            mouthQuietSince = since
            quiet = now().timeIntervalSince(since)
        } else {
            mouthQuietSince = nil
            quiet = 0
        }
        return (!interviewBusy && companion.isMouthQuiet, quiet)
    }

    nonisolated func buildStarterPlan(_ request: OnboardingStarterPlanRequest) async throws -> OnboardingStarterPlanResponse {
        let access = await access
        let json = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        let text = try await access.oneShot(LaneBuilder.configuration(for: .starterPlan), user: json)
        return try JSONDecoder().decode(OnboardingStarterPlanResponse.self, from: Data(text.utf8))
    }

    func starterPlanRequest(transcript: [OnboardingInterviewTranscriptLine]) -> OnboardingStarterPlanRequest {
        let identities = work.jobs.roster.identities
        return OnboardingStarterPlanRequest(
            interview: transcript,
            helpiis: identities.map(\.name), firstAsksForHelpii: Dictionary(identities.filter { !$0.suggestedAsks.isEmpty }.map { ($0.slug, $0.suggestedAsks) }, uniquingKeysWith: { first, _ in first }),
            interviewSaved: true, jobs: work.jobs.store.visibleJobs.map(\.displayName))
    }

    /// Step 5: found the Helpiis with their first asks and intros, store `suggested_agents`, keep reveal lines per
    /// slug. Returns the founded slugs.
    func applyStarterPlan(_ plan: OnboardingStarterPlanResponse) -> [String] {
        let existing = Dictionary(work.jobs.roster.identities.map { ($0.name, $0.slug) }, uniquingKeysWith: { first, _ in first })
        var founded: [String] = []
        var offers: [ProactiveSuggestedAgentCard] = []
        for helpii in plan.helpiis {
            let slug: String
            if let known = existing[helpii.name] {
                slug = known
            } else {
                slug = work.jobs.roster.createHelpii(
                    name: helpii.name, role: helpii.role ?? "", oneLiner: helpii.description ?? "", suggestedAsks: helpii.firstAsks, introMessages: helpii.introMessages).slug
                founded.append(slug)
            }
            slugsByKey[helpii.key] = slug
            if let line = helpii.revealLine { revealLines[slug] = line }
            if let routine = helpii.routine {
                offers.append(card(title: routine.title, description: helpii.description ?? routine.title, prompt: routine.taskPrompt ?? routine.title, slug: slug, routine: routine))
            }
        }
        for agent in plan.suggestedAgents {
            let slug = agent.helpiiSlug ?? agent.helpiiKey.flatMap { slugsByKey[$0] }
            offers.append(card(title: agent.title, description: agent.description ?? agent.title, prompt: agent.agentPrompt ?? agent.title, slug: slug, routine: agent.routine))
        }
        plannedCards = offers.map { offer in
            DrawnTourNote.PlannedCard(
                id: offer.id.uuidString, title: offer.title, description: offer.description,
                routine: offer.routine.map { .init(title: $0.title, every_minutes: $0.everyMinutes) })
        }
        for offer in offers { _ = work.proactive.coordinator.suggestions.addOffer(offer) }
        appliedSlugs = founded
        return founded
    }

    private func card(title: String, description: String, prompt: String, slug: String?, routine: OnboardingStarterRoutine?) -> ProactiveSuggestedAgentCard {
        ProactiveSuggestedAgentCard(
            title: title, description: description, agentPrompt: prompt, checkReason: .onboarding, helpiiSlug: slug,
            routine: routine.flatMap { routine in routine.intervalMinutes.map { ProactiveSuggestedRoutine(everyMinutes: $0, title: routine.title) } }, createdAt: now())
    }

    func starterSlug(for helpii: OnboardingStarterHelpii) -> String { slugsByKey[helpii.key] ?? helpii.key }
    func plannedTourCards() -> [DrawnTourNote.PlannedCard] { plannedCards }
    func revealSpeechQuiet() -> Bool? { companion.isMouthQuiet }
    func speechAudioCounts() -> (arrived: Int, began: Int)? { companion.speechAudioCounts }

    /// Failure leaves the fallbacks.
    func beginHomeTourBook(beats: [RevealBeat], holdShortcut: String, interview: [String]) {
        let identities = work.jobs.roster.identities
        let book: [TourPrompt.HomeTourBeat] = beats.compactMap { beat in
            if beat.key == "intro" {
                return TourPrompt.homeTourIntro(starters: identities.filter { !appliedSlugs.contains($0.slug) }.map(\.name), madeForThem: appliedSlugs.count)
            }
            if beat.key == "ending" { return TourPrompt.homeTourEnding(holdShortcut: holdShortcut) }
            guard beat.key.hasPrefix("helpii:") else { return nil }
            let slug = String(beat.key.dropFirst(7))
            guard let identity = identities.first(where: { $0.slug == slug }) else { return nil }
            return TourPrompt.homeTourHelpii(slug: slug, name: identity.name, fact: revealLines[slug] ?? identity.roleText)
        }
        let opener = beats.first { $0.key == "opener" }?.fallback ?? ""
        homeTourLines = [:]
        homeTourBookDone = book.isEmpty
        guard !book.isEmpty else { return }
        var configuration = LaneBuilder.configuration(for: .relay)
        configuration.system = TourPrompt.homeTourSystem
        let access = access
        Task { [weak self] in
            defer { self?.homeTourBookDone = true }
            guard let key = try? access.key(), let model = try? await access.model(for: configuration, key: key) else { return }
            var thread = ConversationThread()
            thread.appendUser(text: TourPrompt.homeTourBook(opener: opener, interview: interview, beats: book))
            guard let result = try? await access.runner.run(configuration: configuration, model: model, key: key, thread: &thread, hooks: TurnHooks(execute: { _ in ToolRunResult(content: ToolResults.cancelled, isError: true) })) else { return }
            self?.homeTourLines = TourPrompt.homeTourLines(reply: result.text, beats: book)
        }
    }

    func homeTourLine(key: String) -> (done: Bool, line: String?) { (homeTourBookDone, homeTourLines[key]) }

    func interviewLeft() { companion.addNote(AppMomentNotes.newHelpiiInterviewEnded) }

    func hasStarterCast() -> Bool { !work.jobs.roster.identities.isEmpty }

    /// The note runs as a voice turn on the person's own key, which draws the tour and places its marks. Without a key
    /// the turn reports that and the wait loop ends.
    func beginDrawnTour(noteJSON: String) {
        discardDrawnTourPrefetch(reason: "fresh turn")
        drawnTourRunning(true)
        // Tour-only program pieces go in the flow note, never the general prompt.
        companion.addNote(TourPrompt.welcomeTour(brief: TourPrompt.drawnFinaleBrief))
        companion.runAppTurn(
            words: "\(TourPrompt.drawnFinaleMessage)\n\(noteJSON)", isOnboarding: true, carriesStandingNotes: false)
    }

    func startDrawnTourPrefetch(noteJSON: String) -> Bool {
        finalePrefetch?.discard()
        finalePrefetch = companion.prefetchAppTurn(
            words: "\(TourPrompt.drawnFinaleMessage)\n\(noteJSON)", notes: [TourPrompt.welcomeTour(brief: TourPrompt.drawnFinaleBrief)])
        return true
    }

    /// Show me plays the held answer; nothing held, and the composition starts a fresh turn.
    func adoptDrawnTourPrefetch() -> Bool {
        guard let prefetch = finalePrefetch, !prefetch.isDiscarded else { return false }
        finalePrefetch = nil
        drawnTourRunning(true)
        companion.addNote(TourPrompt.welcomeTour(brief: TourPrompt.drawnFinaleBrief))
        companion.runAppTurn(words: prefetch.words, isOnboarding: true, carriesStandingNotes: false, prefetch: prefetch)
        return true
    }

    func discardDrawnTourPrefetch(reason: String) {
        finalePrefetch?.discard()
        finalePrefetch = nil
    }
    func drawnTourSnapshot() -> (liveDrawing: Bool, streaming: Bool, voiceIdle: Bool) {
        // Idle only once the voice state is idle too: `runAppTurn` holds it from the start, so thinking keeps the wait
        // loop waiting.
        (companion.canvas.isDrawingOnScreen, companion.canvas.isStreamingNarration, companion.environment.companionState.voiceState == .idle && companion.isMouthQuiet)
    }
    func endDrawnTour(outcome: DrawnTourWaitLoop.Outcome) {
        drawnTourRunning(false)
        companion.canvas.clear(fade: true)
    }

    /// `helpii:<slug>` falls back to `Name. reveal_line`.
    func revealBeats() -> [RevealBeat] {
        let identities = work.jobs.roster.identities
        return RevealBeat.plan(
            starterNames: identities.filter { !appliedSlugs.contains($0.slug) }.map(\.name), extraCount: appliedSlugs.count,
            helpiis: identities.map { (slug: $0.slug, name: $0.name, revealLine: revealLines[$0.slug] ?? $0.roleText) })
    }

    func drawSnapshot() -> DrawStageSnapshot {
        var snapshot = DrawStageSnapshot()
        snapshot.liveDrawingVisible = companion.canvas.isDrawingOnScreen
        snapshot.streamingNarration = companion.canvas.isStreamingNarration
        snapshot.voiceIdle = companion.environment.companionState.voiceState == .idle
        // The stage loop presents from these two. The canvas holds them on its own clock.
        snapshot.narrationAudioEndsAt = companion.canvas.narrationAudioEndsAt.map(companion.canvasDate)
        snapshot.latestLineReleasedAt = companion.canvas.latestLineReleasedAt.map(companion.canvasDate)
        return snapshot
    }

    func clearAnnotations() { companion.annotation.cancel() }
    func clearCanvasIfDrawingVisible() { if companion.canvas.isDrawingOnScreen { companion.canvas.clear(fade: true) } }

    func voiceEffect(_ effect: TutorialEffect) {
        if effect == .voiceTeardown { companion.interrupt() }
    }

    /// Nil: `OnboardingCoordinator` uses its own `SurfacesDriveHost`.
    var driveHost: (any OnboardingDriveHost)? { nil }

    var firstName: String? {
        NSFullUserName().split(separator: " ").first.map(String.init)
    }
}
