import HelpiiModel
import Foundation
import AppCore
import SystemContext
import Testing
import VoiceKit
@testable import CompanionApp

@MainActor @Suite struct VoiceWarmTests {
    private let gemini = URL(string: "https://generativelanguage.googleapis.com")!
    private let openAI = URL(string: "https://api.openai.com")!
    private let anthropic = URL(string: "https://api.anthropic.com")!

    @Test func theHostsAreTheModelTheSpeakingVoiceAndDeepgramWhenItListens() {
        let speech: [CompanionVoiceWarmHosts.SpeechRoute] = [
            .init(isUsable: true, ownsSelectedVoice: false, host: gemini),
            .init(isUsable: true, ownsSelectedVoice: true, host: openAI),
        ]
        #expect(CompanionVoiceWarmHosts.hosts(model: anthropic, speech: speech, listensThroughDeepgram: true)
            == [anthropic, openAI, CompanionVoiceWarmHosts.deepgramHost])
        // No owner of the chosen voice: the first usable route speaks, as `RoutingLineSynthesizer` does.
        let unowned: [CompanionVoiceWarmHosts.SpeechRoute] = [
            .init(isUsable: false, ownsSelectedVoice: true, host: openAI), .init(isUsable: true, ownsSelectedVoice: false, host: gemini),
        ]
        #expect(CompanionVoiceWarmHosts.hosts(model: nil, speech: unowned, listensThroughDeepgram: false) == [gemini])
        // A host the model and the voice share is warmed once.
        #expect(CompanionVoiceWarmHosts.hosts(model: openAI, speech: speech, listensThroughDeepgram: false) == [openAI])
        #expect(CompanionVoiceWarmHosts.modelHost(.gemini) == gemini)
    }

    @Test func theSessionOpensWhenAHostAnswersAndPreparesTheOutput() async {
        let answered = LockedHosts()
        var prepared = 0
        let session = HostWarmVoiceSession(
            hosts: { [self] in [anthropic, openAI] },
            ping: { url in await answered.add(url); return url.host == "api.openai.com" },
            prepareOutput: { prepared += 1 })
        #expect(await session.open())
        #expect(session.isOpen)
        #expect(prepared == 1)
        #expect(await answered.all.count == 2)
        session.close()
        #expect(!session.isOpen)
        await session.keepAlive()
        #expect(await answered.all.count == 4)
        #expect(prepared == 1)

        let none = HostWarmVoiceSession(hosts: { [] }, ping: { _ in true }, prepareOutput: {})
        #expect(await none.open() == false)
    }
}

@MainActor @Suite(.serialized) struct VoiceWarmWiringTests {
    @Test func aPressAndATypedTurnStampTheDate() async {
        let rig = CompanionRig(replies: [FakeTransport.text("Hi."), FakeTransport.text("Hello.")])
        defer { rig.cleanUp() }
        #expect(rig.defaults.object(forKey: VoiceDefaultsKey.lastSessionOpenedAt) == nil)
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(rig.defaults.object(forKey: VoiceDefaultsKey.lastSessionOpenedAt) is Date)
        rig.defaults.removeObject(forKey: VoiceDefaultsKey.lastSessionOpenedAt)
        rig.composition.submitText("hello", attachments: [], threadKey: nil)
        #expect(rig.defaults.object(forKey: VoiceDefaultsKey.lastSessionOpenedAt) is Date)
        await rig.finishTurn()
        #expect(!rig.composition.voiceKeeper.isIdleTimerArmed)
    }

    @Test func aWorkingAgentIsPassedToTheKeeper() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        rig.composition.voiceAgentBusyChanged(true)
        #expect(rig.composition.isVoiceAgentBusy)
        rig.composition.voiceAgentBusyChanged(false)
        #expect(!rig.composition.isVoiceAgentBusy)
    }
}

@MainActor @Suite(.serialized) struct ProviderReasonTests {
    private func rig(probe: ProviderAvailabilityDiagnosis.ProbeOutcome) -> (CompanionRig, FakeSurfaces) {
        let rig = CompanionRig(replies: []) { system in
            system.providerDiagnosis = ProviderAvailabilityDiagnosis(probe: { probe })
        }
        let surfaces = FakeSurfaces()
        rig.environment.features.surfaces = surfaces
        return (rig, surfaces)
    }

    @Test func aBlockedNetworkIsToldInTheBubbleForSixSeconds() async {
        let (rig, surfaces) = rig(probe: .failed(code: -1004))
        defer { rig.cleanUp() }
        let generation = rig.composition.state.turnGeneration
        let typed = await rig.composition.reportTurnFailure(ModelError.network("x", code: -1004), provider: .openai, typed: false, generation: generation)
        #expect(!typed)
        #expect(surfaces.notices == [SurfaceNotice(text: ProviderUnavailableReason.networkBlocksProvider(provider: "OpenAI").line, duration: 6)])
    }

    @Test func aTypedTurnGetsTheReasonAsItsReply() async {
        let (rig, surfaces) = rig(probe: .answered(status: 403, body: "unsupported_country_region_territory"))
        defer { rig.cleanUp() }
        let generation = rig.composition.state.turnGeneration
        let typed = await rig.composition.reportTurnFailure(ModelError.network("x", code: -1004), provider: .openai, typed: true, generation: generation)
        #expect(typed)
        #expect(surfaces.notices.isEmpty)
        #expect(rig.composition.state.textResponseStreamingText.hasPrefix("HeyHelpii's voice uses OpenAI, which isn't offered in your region,"))
    }

    @Test func otherProvidersAndUnexplainedFailuresKeepTheUsualLine() async {
        let (rig, surfaces) = rig(probe: .failed(code: -1004))
        defer { rig.cleanUp() }
        let generation = rig.composition.state.turnGeneration
        _ = await rig.composition.reportTurnFailure(ModelError.network("x", code: -1004), provider: .anthropic, typed: false, generation: generation)
        #expect(surfaces.notices.map(\.text) == [ModelFailureCopy(kind: .network).line])
    }

    @Test func aFailureLineLeavesAfterItsHold() {
        let (rig, surfaces) = rig(probe: .failed(code: -1004))
        defer { rig.cleanUp() }
        let copy = ModelFailureCopy(kind: .modelUnavailable, provider: .custom)
        rig.composition.reportFailure(copy)
        #expect(surfaces.notices == [SurfaceNotice(text: copy.line, duration: 10)])
    }
}

@MainActor @Suite(.serialized) struct ConnectionDroppedTests {
    /// Text arrives, then the stream ends with no `message_stop`.
    private static let cutReply = FakeTransport.sse([
        FakeTransport.start,
        ["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]],
        ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": "The answer is"]],
    ])

    @Test func aVoiceTurnSaysPushToTalkToTryAgainForSixSeconds() async {
        let rig = CompanionRig(replies: [Self.cutReply])
        defer { rig.cleanUp() }
        let surfaces = FakeSurfaces()
        rig.environment.features.surfaces = surfaces
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(surfaces.notices.contains(SurfaceNotice(text: VoiceCopy.connectionDroppedPushToTalk, duration: 6)))
        #expect(rig.composition.state.voiceState == .idle)
    }

    @Test func aTypedTurnsCardSaysTryAgainAndTheHalfAnswerIsKept() async throws {
        let rig = CompanionRig(replies: [Self.cutReply])
        defer { rig.cleanUp() }
        let surfaces = FakeSurfaces()
        rig.environment.features.surfaces = surfaces
        rig.composition.submitText("hello", attachments: [], threadKey: nil)
        await rig.finishTurn()
        #expect(rig.composition.state.textResponseStreamingText == VoiceCopy.connectionDroppedTryAgain)
        #expect(rig.composition.state.textResponseHasFinishedStreaming)
        #expect(!surfaces.notices.contains { $0.text.contains("connection dropped") })
    }

    @Test func aDropBeforeAnyTextKeepsTheUsualLine() {
        #expect(CompanionFeature.isConnectionDrop(ModelError.streamEnded(partialText: "")))
        #expect(CompanionFeature.isConnectionDrop(ModelError.network("x", code: -1005)))
        #expect(!CompanionFeature.isConnectionDrop(ModelError.api(APIFailure(status: 500, message: "x"))))
        #expect(!CompanionFeature.isConnectionDrop(URLError(.cancelled)))
    }
}

@MainActor @Suite(.serialized) struct VoiceSessionFactsTests {
    @Test func theTurnCarriesTheVoiceGenderAndTheDictationKeys() async {
        let rig = CompanionRig(replies: [FakeTransport.text("Hi.")])
        defer { rig.cleanUp() }
        rig.defaults.set("marin", forKey: VoiceDefaultsKey.selectedVoice)
        rig.holdAndRelease()
        await rig.finishTurn()
        let sent = rig.transport.bodies.map(\.compactString).joined()
        #expect(sent.contains("[Your voice] You speak to them in a female voice."))
        #expect(sent.contains("[Dictation] They dictate into any app by holding"))
    }
}

@MainActor @Suite(.serialized) struct PreviewLoadingWiringTests {
    @Test func theSettingsServicesPassTheLoadingVoices() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        var heard: [Set<String>] = []
        rig.composition.voiceSettingsServices.observePreviewLoading { heard.append($0) }
        rig.composition.voiceSettingsServices.previewVoice(id: "v1", speed: 1)
        #expect(await waitUntil { rig.preview.played.count == 1 })
        #expect(heard == [["v1"], []])
    }
}

@MainActor @Suite(.serialized) struct DictationWarmupTests {
    @Test func warmsOnlyWithinSevenDaysOfUse() async {
        let suite = TestSuites.take()
        let defaults = UserDefaults(suiteName: suite)!
        defer { TestSuites.giveBack(suite) }
        let pinged = LockedHosts()
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let host = URL(string: "https://api.deepgram.com")!
        let warmup = DictationNetworkWarmup(defaults: defaults, hosts: { [host] }, ping: { await pinged.add($0); return true }, now: { now })
        #expect(await warmup.tick() == 0)
        defaults.set(now.addingTimeInterval(-6 * 86_400), forKey: "helpii.dictation.lastCompletedAt.v1")
        #expect(await warmup.tick() == 1)
        #expect(await pinged.all == [host])
        defaults.set(now.addingTimeInterval(-8 * 86_400), forKey: "helpii.dictation.lastCompletedAt.v1")
        #expect(await warmup.tick() == 0)
        // The voice's ears count too, stored as seconds by this build.
        defaults.set(now.timeIntervalSince1970 - 60, forKey: VoiceDefaultsKey.lastEarsUsedAt)
        #expect(await warmup.tick() == 1)
        #expect(DictationNetworkWarmup.interval == 55)
    }

    @Test func theMacsOwnRecognizerWarmsNothing() async {
        let suite = TestSuites.take()
        let defaults = UserDefaults(suiteName: suite)!
        defer { TestSuites.giveBack(suite) }
        defaults.set(Date(), forKey: "helpii.dictation.lastCompletedAt.v1")
        let warmup = DictationNetworkWarmup(defaults: defaults, hosts: { [] }, ping: { _ in true })
        #expect(await warmup.tick() == 0)
    }
}

@MainActor @Suite(.serialized) struct IdleHintTests {
    @Test func aShortTapShowsTheHintOnceAfterSetup() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let surfaces = FakeSurfaces()
        rig.environment.features.surfaces = surfaces
        rig.holdAndRelease(seconds: 0.1)
        #expect(surfaces.notices.isEmpty)  // setup not finished
        rig.defaults.set(true, forKey: SharedPreferenceKey.onboardingCompleted)
        rig.holdAndRelease(seconds: 0.1)
        #expect(surfaces.notices == [SurfaceNotice(
            text: "hold control + option to talk, or double-tap control to type instead.", duration: 5)])
        rig.holdAndRelease(seconds: 0.1)
        #expect(surfaces.notices.count == 1)
    }
}

/// A reply's closing `[POINT]` tag points the cursor and is not said.
@MainActor @Suite(.serialized) struct ElementPointingTests {
    @Test func aTypedReplyEndingInAPointTagPointsAndShowsTheWordsOnly() async {
        let rig = CompanionRig(replies: [FakeTransport.text("The save button is here. [POINT:100,50:Save]")])
        defer { rig.cleanUp() }
        let surfaces = FakeSurfaces()
        rig.environment.features.surfaces = surfaces
        rig.composition.submitText("where is save", attachments: [], threadKey: nil)
        await rig.finishTurn()
        let pointed = surfaces.detectedElements.compactMap(\.location)
        #expect(pointed.count == 1)
        #expect(surfaces.detectedElements.last?.text == nil)
        #expect(rig.composition.state.textResponseStreamingText == "The save button is here.")
    }

    @Test func aSpokenReplyEndingInAPointTagPoints() async {
        let rig = CompanionRig(replies: [FakeTransport.text("Right there. [POINT:40,30:Settings]")])
        defer { rig.cleanUp() }
        let surfaces = FakeSurfaces()
        rig.environment.features.surfaces = surfaces
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(surfaces.detectedElements.compactMap(\.location).count == 1)
        #expect(await waitUntil { rig.lines.said.last == "Right there." })
    }

    @Test func pointNoneClearsTheSpatialGuidance() async {
        let rig = CompanionRig(replies: [FakeTransport.text("Nothing to show. [POINT:none]")])
        defer { rig.cleanUp() }
        let surfaces = FakeSurfaces()
        rig.environment.features.surfaces = surfaces
        rig.composition.submitText("anything?", attachments: [], threadKey: nil)
        await rig.finishTurn()
        #expect(surfaces.detectedElements.allSatisfy { $0.location == nil })
        #expect(!surfaces.detectedElements.isEmpty)
        #expect(rig.composition.state.textResponseStreamingText == "Nothing to show.")
    }
}

@MainActor @Suite(.serialized) struct HighlightTagTests {
    @Test func theTagReadsAsItIsWritten() {
        let found = OnboardingDemoPointing.highlights(in: "Look here [HIGHLIGHT: 10, 20, 30.5, 40 : the menu : screen 2] and here [HIGHLIGHT:1,2,3,4:]")
        #expect(found == [
            .init(x: 10, y: 20, width: 30.5, height: 40, label: "the menu", screen: 2),
            .init(x: 1, y: 2, width: 3, height: 4, label: nil, screen: nil),
        ])
        #expect(OnboardingDemoPointing.removingHighlights("Look here [HIGHLIGHT:1,2,3,4:x] now.") == "Look here now.")
    }

    @Test func aTypedReplyHighlightsAndShowsTheWordsOnly() async {
        let rig = CompanionRig(replies: [FakeTransport.text("The menu is up here. [HIGHLIGHT:100,40,200,60:menu]")])
        defer { rig.cleanUp() }
        let surfaces = FakeSurfaces()
        rig.environment.features.surfaces = surfaces
        rig.composition.submitText("where is the menu", attachments: [], threadKey: nil)
        await rig.finishTurn()
        let shown = surfaces.highlights.compactMap { $0.rect == nil ? nil : $0 }
        #expect(shown.count == 1)
        #expect(shown.first?.label == "menu")
        #expect((shown.first?.rect?.width ?? 0) >= 1)
        #expect(rig.composition.state.textResponseStreamingText == "The menu is up here.")
    }
}

@MainActor @Suite(.serialized) struct ShapeTagTests {
    @Test func theTagReadsAsItIsWritten() {
        let found = OnboardingDemoPointing.shapes(in: "See [SHAPE: arrow : 10,20; 30.5 , 40 : this way : screen 2] and [SHAPE:circle:5,5;x,9;7,7:]")
        #expect(found == [
            .init(kind: "arrow", points: [CGPoint(x: 10, y: 20), CGPoint(x: 30.5, y: 40)], label: "this way", screen: 2),
        ])
        #expect(OnboardingDemoPointing.shapes(in: "[SHAPE:line:1,2:solo]").isEmpty)
        #expect(OnboardingDemoPointing.removingShapes("Look [SHAPE:line:1,2;3,4:x] here.") == "Look here.")
    }

    @Test func aTypedReplySketchesAndShowsTheWordsOnly() async {
        let rig = CompanionRig(replies: [FakeTransport.text("Follow this arrow. [SHAPE:arrow:100,100;300,200:here]")])
        defer { rig.cleanUp() }
        let surfaces = FakeSurfaces()
        rig.environment.features.surfaces = surfaces
        rig.composition.submitText("which way", attachments: [], threadKey: nil)
        await rig.finishTurn()
        let drawn = surfaces.shapes.filter { $0.kind != nil }
        #expect(drawn.count == 1)
        #expect(drawn.first?.kind == "arrow" && drawn.first?.points.count == 2 && drawn.first?.label == "here")
        #expect(rig.composition.state.textResponseStreamingText == "Follow this arrow.")
    }
}

@MainActor @Suite(.serialized) struct OpenDocumentReadingTests {
    @Test func theFileIsReadAfreshEachTime() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("doc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("notes.md")
        try "# Plan\nShip it.".write(to: file, atomically: true, encoding: .utf8)
        #expect(LiveActivePage.fileURL("file://" + file.path)?.path == file.path)
        #expect(LiveActivePage.fileURL(file.path)?.path == file.path)
        #expect(LiveActivePage.fileURL("relative/notes.md") == nil)
        let first = try #require(await LiveActivePage.documentText(file))
        #expect(first.text == "# Plan\nShip it.")
        try "changed".write(to: file, atomically: true, encoding: .utf8)
        #expect(await LiveActivePage.documentText(file)?.text == "changed")
    }

    /// Protected roots, the press gate and the remembered folders.
    @Test func protectedFoldersAreReadAtThePressOnlyOnceReadBefore() {
        let defaults = UserDefaults(suiteName: "guarded-\(UUID().uuidString)")!
        #expect(GuardedFolders.root(path: "/U/Documents/a.pdf", home: "/U") == "/U/Documents/")
        #expect(GuardedFolders.root(path: "/U/Library/Mobile Documents/x/y.md", home: "/U") == "/U/Library/Mobile Documents/")
        #expect(GuardedFolders.root(path: "/Volumes/Backup/work/a.pdf", home: "/U") == "/Volumes/Backup/")
        #expect(GuardedFolders.root(path: "/tmp/a.pdf", home: "/U") == nil)
        #expect(GuardedFolders.mayReadAtPress(filePath: "/tmp/a.pdf", defaults: defaults, home: "/U"))
        #expect(GuardedFolders.mayReadAtPress(filePath: nil, defaults: defaults, home: "/U"))
        #expect(!GuardedFolders.mayReadAtPress(filePath: "/U/Desktop/a.pdf", defaults: defaults, home: "/U"))
        GuardedFolders.recordRead(filePath: "/U/Desktop/a.pdf", defaults: defaults, home: "/U")
        GuardedFolders.recordRead(filePath: "/U/Desktop/b.pdf", defaults: defaults, home: "/U")
        #expect(defaults.stringArray(forKey: GuardedFolders.readBeforeKey) == ["/U/Desktop/"])
        #expect(GuardedFolders.mayReadAtPress(filePath: "/U/Desktop/c.pdf", defaults: defaults, home: "/U"))
    }

    /// A refusal shows the notice and keeps `access_denied`; suppressed, the refusal is left out.
    @Test func aRefusalShowsTheNoticeOrIsLeftOutWhenSuppressed() async throws {
        let refused = OpenPageContext(kind: .document, title: "a.pdf", location: "/tmp/refused/a.pdf", accessDenied: true)
        let rig = CompanionRig(replies: []) { system in system.readActivePage = { refused } }
        defer { rig.cleanUp() }
        let c = rig.composition!
        var shown: [String] = []
        c.shellHooks.presentDocumentAccessDenied = { shown.append($0); return true }
        c.startPageContextTask()
        let kept = await c.takePageContext()
        #expect(shown == ["/tmp/refused/a.pdf"])
        #expect(kept?.accessDenied == true)
        c.shellHooks.presentDocumentAccessDenied = { _ in false }
        c.startPageContextTask()
        let dropped = await c.takePageContext()
        #expect(dropped?.accessDenied == false)
        #expect(rig.defaults.stringArray(forKey: GuardedFolders.readBeforeKey) == nil)  // a refusal is never remembered
    }

    @Test func theTurnCarriesTheTextAsANote() throws {
        var input = VoiceTurnInput(words: "summarize this")
        input.isScreenless = true
        input.page = OpenPageContext(kind: .document, title: "notes.md", location: "/tmp/notes.md", text: "# Plan", documentKind: "text_file")
        let notes = try VoiceTurnAssembler.assemble(input).notes.map(\.text).joined(separator: "\n")
        #expect(notes.contains(##"[active_document] {"kind":"text_file","reference":"/tmp/notes.md","text":"# Plan","truncated":false}"##))
    }
}

private actor LockedHosts {
    private(set) var all: [URL] = []
    func add(_ url: URL) { all.append(url) }
}
