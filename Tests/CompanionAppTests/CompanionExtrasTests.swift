import AppKit
import HelpiiModel
import HelpiiSound
import Combine
import CoreGraphics
import DictationKit
import DrawingHost
import Drawing3DStage
import DrawingMarks
import DrawingRender
import Foundation
import GuidanceKit
import AppCore
import ShortcutsKit
import SystemContext
import TakeoverKit
import Testing
import VoiceKit

@testable import CompanionApp

// MARK: Fakes

final class FakeVolume: OutputVolumeDevice, @unchecked Sendable {
    var muted: Bool?
    var volume: Float?
    var hasDefaultOutput = true
    var writes: [String] = []
    init(muted: Bool? = false, volume: Float? = 0.5) {
        self.muted = muted
        self.volume = volume
    }
    func readMuted() -> Bool? { muted }
    func readVolume() -> Float? { volume }
    func writeMuted(_ value: Bool) {
        muted = value
        writes.append("muted \(value)")
    }
    func writeVolume(_ value: Float) {
        volume = value
        writes.append("volume \(value)")
    }
    func sendSystemMuteKeyToggle() { writes.append("key") }
}

@MainActor final class FakeButton: CompanionButtonPanel {
    var isRetired: Bool { false }
    let button: ActionButton
    let markIndex: Int?
    let box: CGRect
    var isCoveredByNotch = false
    var isHiddenForFullScreenCard = false
    var shown = 0
    var tornDown = 0
    var frame = CGRect.zero
    var isAsk: Bool { button.action.isAsk }
    var isLink: Bool { button.action.isLink }
    let services: any ActionButtonServices
    init(button: ActionButton, mark: Int?, box: CGRect, services: any ActionButtonServices) {
        self.button = button
        self.markIndex = mark
        self.box = box
        self.services = services
    }
    func show(above canvas: NSWindow?) { shown += 1 }
    func tearDown() { tornDown += 1 }
    var rideOrigin: CGPoint { .zero }
    func setRideOrigin(_ origin: CGPoint) {}
    var passThroughRect: CGRect { frame }
}

@MainActor final class FakeHandles: CompanionCardHandles {
    var buttonsRidingCard: (DraggableCard) -> [any RidingPanel] = { _ in [] }
    var cards: [[DraggableCard]] = []
    var tornDown = 0
    func update(cards: [DraggableCard], mapping: CanvasScreenMapping) { self.cards.append(cards) }
    func tearDown() { tornDown += 1 }
}

@MainActor final class SurfaceRecorder {
    var buttons: [FakeButton] = []
    var handles: [FakeHandles] = []
    var services: CardHandleServices?
    var factory: CompanionCanvasSurfaceFactory {
        CompanionCanvasSurfaceFactory(
            makeButton: { button, mark, box, _, _, _, services, _ in
                let made = FakeButton(button: button, mark: mark, box: box, services: services)
                self.buttons.append(made)
                return made
            },
            makeHandles: { services, _, _, _ in
                self.services = services
                let made = FakeHandles()
                self.handles.append(made)
                return made
            },
            makeFigureHandle: { _, _, _, _ in nil })
    }
}

final class FakeTopology: CompanionTopologySource, @unchecked Sendable {
    var reading: AudioTopologySnapshot
    var onChange: (@Sendable (AudioTopologySnapshot) -> Void)?
    var stops = 0
    init(headphones: Bool, input: String = "in", output: String = "out") {
        reading = AudioTopologySnapshot(
            defaultOutputDeviceName: "x", defaultOutputTransportCategory: AudioTopologyRules.bluetooth, defaultInputTransportCategory: AudioTopologyRules.builtIn,
            outputIsHeadphones: headphones, isLaptopLidClosed: false, defaultInputUID: input, defaultOutputUID: output)
    }
    func snapshot() -> AudioTopologySnapshot { reading }
    func start(onChange: @escaping @Sendable (AudioTopologySnapshot) -> Void) { self.onChange = onChange }
    func stop() { stops += 1 }
}

@MainActor final class FakeEngine: CompanionDuplexEngine {
    var onChunk: (@Sendable (Data) -> Void)?
    var onConfigurationChange: (@Sendable () -> Void)?
    var bringUps = 0
    var tearDowns = 0
    var chunkOnBringUp: Data?
    func bringUp() throws {
        bringUps += 1
        if let chunkOnBringUp { onChunk?(chunkOnBringUp) }
    }
    func tearDown() { tearDowns += 1 }
}

/// Instant, except the 5 s engine watch: with an instant watch a healthy engine reads as stalled.
struct WatchHoldingSleeper: VoiceSleeper {
    func sleep(seconds: TimeInterval) async {
        if seconds == DuplexUpgradeMachine.watchSeconds { try? await Task.sleep(nanoseconds: 60_000_000_000) } else { await Task.yield() }
    }
}

struct FakeEarsFallback: EarsFallback {
    let words: String
    func transcribe(wav: Data, language: String?) async throws -> String { words }
}

final class RecordingLookup: CompanionControlLookup, @unchecked Sendable {
    let rect: CGRect?
    var asked: CGRect?
    init(rect: CGRect?) { self.rect = rect }
    func control(label: String?, near box: CGRect) async -> CGRect? {
        asked = box
        return rect
    }
}

struct FakeLookup: CompanionControlLookup {
    let rect: CGRect?
    func control(label: String?, near box: CGRect) async -> CGRect? { rect }
}

@MainActor final class FakeMacHost: MacStepHost {
    var surfaced: [MacStepRequest] = []
    var available = true
    func isDriveAvailable(jobID: UUID) -> Bool { available }
    func isJobRunning(jobID: UUID) -> Bool { true }
    func surfaceRequest(_ request: MacStepRequest, notchLine: String, voiceRelayUpdate: String, voiceRelayInstruction: String) { surfaced.append(request) }
}

final class FakeLogin: CompanionLoginItem, @unchecked Sendable {
    var isEnabled = false
    var registers = 0
    var unregisters = 0
    func register() throws {
        registers += 1
        isEnabled = true
    }
    func unregister() throws {
        unregisters += 1
        isEnabled = false
    }
}

struct FakePermissions: PermissionReading {
    let status: PermissionStatus
    func currentStatus() -> PermissionStatus { status }
}

struct FakePhotoSearch: CompanionPhotoSearching {
    let urls: [URL]
    func search(query: String) async throws -> [URL] { urls }
}

final class FakePhotoLoader: CompanionPhotoLoading, @unchecked Sendable {
    var asked: [URL] = []
    let data: Data
    init(data: Data) { self.data = data }
    func data(from url: URL) async throws -> Data {
        asked.append(url)
        return data
    }
}

/// Half a second of a loud tone at 24 kHz, PCM16.
func loudPCM(seconds: Double = 0.1) -> Data {
    let count = Int(24_000 * seconds)
    var data = Data(capacity: count * 2)
    for index in 0..<count {
        let value = Int16(index % 2 == 0 ? 20_000 : -20_000)
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    return data
}

// MARK: Voice

@MainActor @Suite(.serialized) struct CompanionVoiceExtrasTests {
    @Test func mutedMacSilencesTheAnswerAndPutsItOnTheClipboard() async throws {
        let volume = FakeVolume(muted: true)
        let rig = CompanionRig(replies: []) { $0.outputVolume = volume }
        defer { rig.cleanUp() }
        let surfaces = FakeSurfaces()
        rig.environment.features.surfaces = surfaces
        let c = rig.composition!

        c.speak("The answer is forty two.")
        #expect(await waitUntil { c.activeSilentNotice != nil })
        let notice = try #require(c.activeSilentNotice)
        #expect(notice.title == VoiceCopy.silentMutedTitle)
        #expect(notice.action == .unmute)
        #expect(notice.seconds == 10)
        #expect(rig.clipboard == ["The answer is forty two."])
        #expect(rig.sink.totalScheduledFrames == 0)  // Suppressed: nothing was played.
        #expect(surfaces.notices.last?.duration == 10)

        c.restoreAudibleOutput()
        #expect(volume.muted == false)
        #expect(c.activeSilentNotice == nil)
    }

    @Test func audibleOutputLeavesTheAnswerAlone() async {
        let rig = CompanionRig(replies: []) { $0.outputVolume = FakeVolume() }
        defer { rig.cleanUp() }
        rig.composition.speak("Hello there.")
        #expect(await waitUntil { rig.sink.totalScheduledFrames > 0 })
        #expect(rig.clipboard.isEmpty)
        #expect(rig.composition.activeSilentNotice == nil)
    }

    @Test func zeroVolumeOffersFiftyPercentAndAPressClearsTheNotice() async throws {
        let volume = FakeVolume(muted: false, volume: 0)
        let rig = CompanionRig(replies: [FakeTransport.text("words")]) { $0.outputVolume = volume }
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.speak("Quiet words.")
        #expect(await waitUntil { c.activeSilentNotice != nil })
        #expect(c.activeSilentNotice?.action == .setVolumeToHalf)
        rig.shortcuts.subject.send(.voice(.pressed))
        #expect(c.activeSilentNotice == nil)
        c.restoreAudibleOutput()
        #expect(volume.volume == SilentSpeakerPolicy.restoredVolume)
    }

    @Test func jobFollowUpPressSendsTheWordsToTheJob() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let work = FakeWork()
        rig.environment.features.work = work
        rig.earsTranscript = "also check the second file"
        rig.composition.armJobFollowUpPress(jobID: "job-7")
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(work.followUps.first?.0 == "job-7")
        #expect(work.followUps.first?.1 == "also check the second file")
        #expect(rig.transport.bodies.isEmpty)  // Not the main brain.
        #expect(!rig.composition.isJobFollowUpPressArmed)
    }

    @Test func aPressWritesNilToTheStatusLabel() async {
        let rig = CompanionRig(replies: []) { _ in }
        defer { rig.cleanUp() }
        let c = rig.composition!
        var seen: [String?] = ["unset"]
        c.shellHooks.voiceToolStatusChanged = { tool, _ in seen.append(tool) }
        c.perform(.cancelPendingStatusLabel)
        #expect(seen.last! == nil)
    }

    @Test func aVoiceToolNamesItselfForTheStatusLabelThenClears() async throws {
        let rig = CompanionRig(replies: [
            FakeTransport.tool(id: "t1", name: "copy_to_clipboard", input: #"{"text":"x"}"#), FakeTransport.text("Done."),
        ])
        defer { rig.cleanUp() }
        var seen: [String?] = []
        rig.composition.shellHooks.voiceToolStatusChanged = { tool, _ in seen.append(tool) }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(await waitUntil { seen.contains("copy_to_clipboard") })
        #expect(await waitUntil { seen.last! == nil })
    }

    @Test func pageContextReadAtPressReachesTheTurn() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text("ok")]) { system in
            system.readActivePage = { OpenPageContext(kind: .document, title: "Plan.pages", location: "/Plan.pages", accessDenied: false, fullTextCaptured: false) }
        }
        defer { rig.cleanUp() }
        rig.holdAndRelease()
        await rig.finishTurn()
        let body = try #require(rig.transport.bodies.first)
        #expect((body["messages"]?.compactString ?? "").contains("Plan.pages"))
    }

    /// A photo starts loading as soon as the streaming program asks for it, before any line is heard.
    @Test func aPhotoStartsLoadingAsTheProgramArrives() async {
        final class RecordingSearch: CompanionPhotoSearching, @unchecked Sendable {
            var queries: [String] = []
            func search(query: String) async throws -> [URL] {
                queries.append(query)
                return []
            }
        }
        let search = RecordingSearch()
        let rig = CompanionRig(replies: []) { system in
            system.makePhotoProvider = { CompanionPhotoProvider(search: search, loader: FakePhotoLoader(data: Data())) }
        }
        defer { rig.cleanUp() }
        let c = rig.composition!
        let capture = DrawingCapture(displayFrame: CGRect(x: 0, y: 0, width: 1280, height: 800), screenshotWidthInPixels: 1280, screenshotHeightInPixels: 800)
        let opening = await c.driver.begin(DrawingTurnRequest(captures: [capture]))
        #expect(opening.opened)
        await c.driver.handleChunk("say('Here is one.'); photo(100, 100, 300, 200, 'red fox');\n", done: false)
        #expect(await waitUntil { search.queries.contains { $0.contains("red fox") } })
    }

    /// A canvas that didn't open tells the model to apologise in one line; other outcomes add nothing.
    @Test func aCanvasThatDidNotOpenAsksForAnApology() {
        let failed = DrawingToolResult(status: "error", appSpokenGuidance: false, visualGuidanceShown: false, message: DrawingStreamDriver.canvasCouldNotOpen, opened: false)
        let note = CompanionFeature.drawingOpenNote(failed)
        #expect(note?.text.contains(DrawingStreamDriver.canvasCouldNotOpen) == true)
        #expect(CompanionFeature.drawingOpenNote(DrawingToolResult(status: "ok", message: "", opened: true)) == nil)
        #expect(CompanionFeature.drawingOpenNote(DrawingToolResult(status: "error", message: "no screen capture", opened: false)) == nil)
    }

    /// A turn that has to wait for the open document says so in the notch, then lets the label go; a read already
    /// finished shows nothing.
    @Test func waitingForTheOpenDocumentShowsReadingYourDocument() async throws {
        let rig = CompanionRig(replies: []) { system in
            system.readActivePage = {
                try? await Task.sleep(for: .milliseconds(200))
                return OpenPageContext(kind: .document, title: "Plan.pdf", location: "/Plan.pdf", text: "x")
            }
        }
        defer { rig.cleanUp() }
        let c = rig.composition!
        var seen: [Bool] = []
        c.shellHooks.readingDocumentStatus = { seen.append($0) }
        c.startPageContextTask()
        let slow = await c.takePageContext()
        #expect(slow?.title == "Plan.pdf")
        #expect(seen == [true, false])

        seen = []
        c.startPageContextTask()
        #expect(await waitUntil { c.voiceExtras.pageTaskFinished })
        _ = await c.takePageContext()
        #expect(seen.isEmpty)
    }

    @Test func finishedCueDecisionFollowsTheSetOrder() {
        let base = CompanionAgentFinishedCue(jobID: "j", name: "Job", finalReplyText: "All done.")
        typealias P = CompanionFinishedCuePolicy
        #expect(P.decide(base, quiet: nil, voiceAnnouncements: true, textAnnouncements: true) == .speak("Completed task result: All done."))

        var opened = base
        opened.didOpenArtifact = true
        opened.hasMoreQueuedWork = true
        #expect(P.decide(opened, quiet: nil, voiceAnnouncements: true, textAnnouncements: true) == .speak(P.openedPrefix + P.moreWorkPrefix + "Completed task result: All done."))

        var shown = base
        shown.isAlreadyVisiblyDelivered = true
        #expect(P.decide(shown, quiet: nil, voiceAnnouncements: true, textAnnouncements: true) == .bubble("All done."))
        #expect(P.decide(shown, quiet: nil, voiceAnnouncements: true, textAnnouncements: false) == .nothing)

        var demo = base
        demo.isDemo = true
        #expect(P.decide(demo, quiet: nil, voiceAnnouncements: true, textAnnouncements: true) == .nothing)
        #expect(!P.presents(demo, compatibilityActive: false))
        #expect(!P.presents(base, compatibilityActive: true))

        // Any call silences a cue; Do Not Disturb only silences a scheduled routine run.
        let call = QuietContextReason.onCall(.cameraInUse)
        #expect(P.decide(base, quiet: call, voiceAnnouncements: true, textAnnouncements: true) == .nothing)
        let focus = QuietContextReason.doNotDisturb
        #expect(P.decide(base, quiet: focus, voiceAnnouncements: true, textAnnouncements: true) == .speak("Completed task result: All done."))
        var routine = base
        routine.isScheduledRoutineRun = true
        #expect(P.decide(routine, quiet: focus, voiceAnnouncements: true, textAnnouncements: true) == .nothing)
    }

    @Test func finishedCueGoesThroughTheRelayLaneOnceTheVoiceIsFree() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text("Your report is ready.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.agentFinished(CompanionAgentFinishedCue(jobID: "j", name: "Report", finalReplyText: "Report finished."))
        #expect(await waitUntil { rig.lines.said.contains("Your report is ready.") })
        let body = try #require(rig.transport.bodies.first)
        #expect((body["messages"]?.compactString ?? "").contains("[helpii update]"))
        #expect((body["messages"]?.compactString ?? "").contains("Completed task result: Report finished."))
    }

    @Test func aPressCancelsWaitingCues() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.state.voiceState = .responding  // Busy, so the cue waits.
        c.agentFinished(CompanionAgentFinishedCue(jobID: "j", name: "Report", finalReplyText: "Done."))
        #expect(c.pendingFinishedCueCount == 1)
        c.perform(.cancelFinishedCues)
        #expect(c.pendingFinishedCueCount == 0)
    }
}

// MARK: Hands-free

@MainActor @Suite(.serialized) struct CompanionHandsFreeTests {
    func rig(headphones: Bool = true, experiment: Bool = true, engine: FakeEngine? = nil, topology: FakeTopology? = nil, words: String = "hello") -> (CompanionRig, FakeTopology) {
        let source = topology ?? FakeTopology(headphones: headphones)
        let rig = CompanionRig(replies: [FakeTransport.text("Heard you.")]) { system in
            system.audioTopology = source
            system.makeDuplexEngine = { engine }
            system.earsFallback = FakeEarsFallback(words: words)
            system.voiceSleeper = WatchHoldingSleeper()
        }
        rig.defaults.set(experiment, forKey: VoiceDefaultsKey.handsFreeExperiment)
        return (rig, source)
    }

    @Test func aTripleTapDoesNothingUnlessTheExperimentIsSet() {
        let (rig, _) = rig(experiment: false)
        defer { rig.cleanUp() }
        rig.shortcuts.subject.send(.alwaysOnVoiceModeToggle)
        #expect(rig.composition.handsFree.isOn == false)
        #expect(rig.mic.starts == 0)
    }

    @Test func speakersRefuseWithTheHeadphonesLine() {
        let (rig, _) = rig(headphones: false)
        defer { rig.cleanUp() }
        let surfaces = FakeSurfaces()
        rig.environment.features.surfaces = surfaces
        rig.shortcuts.subject.send(.alwaysOnVoiceModeToggle)
        #expect(rig.composition.handsFree.isOn == false)
        #expect(surfaces.notices.last?.text.contains("always-on only works with headphones") == true)
        #expect(rig.mic.starts == 0)
    }

    @Test func headphonesStartListeningAndLosingThemEndsIt() async {
        let (rig, topology) = rig()
        defer { rig.cleanUp() }
        let surfaces = FakeSurfaces()
        rig.environment.features.surfaces = surfaces
        rig.shortcuts.subject.send(.alwaysOnVoiceModeToggle)
        let free = rig.composition.handsFree
        #expect(free.phase == .listening)
        #expect(rig.mic.starts == 1)
        var speakers = topology.reading
        speakers.outputIsHeadphones = false
        free.topologyChanged(speakers)
        #expect(free.isOn == false)
        #expect(topology.stops == 1)
        #expect(surfaces.notices.last?.text.contains("always-on stopped") == true)
    }

    @Test func aCommittedUtteranceBecomesAVoiceTurn() async throws {
        let (rig, _) = rig(words: "what time is it")
        defer { rig.cleanUp() }
        let free = rig.composition.handsFree
        free.start()
        // Enough loud audio for the local detector and the turn gate, then silence for the commit.
        for _ in 0..<8 { free.chunk(loudPCM()) }
        free.confirm(1)
        #expect(free.phase == .hearing)
        for _ in 0..<8 { free.chunk(Data(count: 4_800)) }
        #expect(await waitUntil { !rig.transport.bodies.isEmpty })
        #expect((rig.transport.bodies[0]["messages"]?.compactString ?? "").contains("what time is it"))
    }

    @Test func silentCommitsAreDiscarded() async {
        let (rig, _) = rig()
        defer { rig.cleanUp() }
        let free = rig.composition.handsFree
        free.start()
        for _ in 0..<20 { free.chunk(Data(count: 4_800)) }
        #expect(rig.transport.bodies.isEmpty)
        #expect(free.phase == .listening)
    }

    @Test func aDeafEngineIsRecordedAsZombieAndCaptureReturns() async {
        let engine = FakeEngine()
        let (rig, topology) = rig(engine: engine)
        defer { rig.cleanUp() }
        let free = rig.composition.handsFree
        free.start()
        let starts = rig.mic.starts
        // The probe `start` scheduled. Fake clock: advance past the proof while it polls.
        #expect(await waitUntil { engine.bringUps == 1 })
        rig.voiceClock.advance(DuplexUpgradeMachine.proofSeconds + 1)
        #expect(await waitUntil { engine.tearDowns == 1 })
        #expect(rig.mic.starts == starts + 1)
        #expect(free.isEchoCancellationActive == false)
        let verdicts = VoicePreferences(defaults: rig.defaults).duplexVerdicts
        #expect(verdicts.verdict(for: topology.reading.duplexFingerprint, now: rig.voiceClock.now()) == .zombie)
    }

    @Test func aHearingEngineIsPromotedAndADeviceChangeDemotesIt() async {
        let engine = FakeEngine()
        engine.chunkOnBringUp = loudPCM()
        let (rig, topology) = rig(engine: engine)
        defer { rig.cleanUp() }
        let free = rig.composition.handsFree
        free.start()
        #expect(await waitUntil { free.isEchoCancellationActive })
        #expect(engine.bringUps == 1)
        let verdicts = VoicePreferences(defaults: rig.defaults).duplexVerdicts
        #expect(verdicts.verdict(for: topology.reading.duplexFingerprint, now: rig.voiceClock.now()) == .promoted)
        var moved = topology.reading
        moved.defaultOutputUID = "other"
        free.topologyChanged(moved)
        #expect(free.isEchoCancellationActive == false)
        #expect(engine.tearDowns == 1)
        free.stop()
    }
}

// MARK: Surfaces beside the drawing

@MainActor @Suite(.serialized) struct CompanionCanvasSurfaceTests {
    static let buttonProgram = "```js\nsay('Pick one.');\nbutton(100,100,'Copy it', {copy:'hello there'});\nbutton(100,200,'Tell me more', {ask:'Tell me more'});\nsay('Done.');\n```"

    @Test func aButtonMarkBecomesAPanelAndItsPressRuns() async throws {
        let recorder = SurfaceRecorder()
        let rig = CompanionRig(replies: [FakeTransport.text(Self.buttonProgram), FakeTransport.text("More.")]) { $0.canvasSurfaceFactory = recorder.factory }
        defer { rig.cleanUp() }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(await waitUntil { recorder.buttons.count == 2 })
        let copy = try #require(recorder.buttons.first { $0.button.title == "Copy it" })
        #expect(copy.shown == 1)
        #expect(copy.markIndex != nil)
        #expect(copy.box.width > 0)
        copy.services.perform(copy.button.action)
        #expect(rig.clipboard == ["hello there"])

        let ask = try #require(recorder.buttons.first { $0.button.title == "Tell me more" })
        ask.services.perform(ask.button.action)
        await rig.finishTurn()
        #expect(await waitUntil { rig.transport.bodies.count == 2 })
        #expect((rig.transport.bodies[1]["messages"]?.compactString ?? "").contains("Tell me more"))
    }

    /// A card button names a morning suggestion by c1…c4; pressing it starts that task and tells the model.
    @Test func aCardButtonStartsItsSuggestionAndTellsTheModel() async throws {
        let recorder = SurfaceRecorder()
        let program = "```js\nsay('Here are your picks.');\nbutton(100,100,'Draft the report', {card:'C2'});\nsay('Done.');\n```"
        let rig = CompanionRig(replies: [FakeTransport.text(program)]) { $0.canvasSurfaceFactory = recorder.factory }
        defer { rig.cleanUp() }
        let c = rig.composition!
        let second = UUID()
        c.suggestionCards = ["c1": UUID(), "c2": second]
        var started: [UUID] = []
        c.canvasSurfaces.startSuggestion = { started.append($0); return true }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(await waitUntil { recorder.buttons.count == 1 })
        let card = try #require(recorder.buttons.first)
        card.services.perform(card.button.action)
        #expect(started == [second])
        #expect(c.pendingNotes.contains { $0.text.contains("The user pressed \"Draft the report\" on the drawing, which started that suggested task in the background.") })

        c.canvasSurfaces.startSuggestion = { _ in false }
        let before = c.pendingNotes.count
        card.services.perform(card.button.action)
        #expect(c.pendingNotes.count == before)  // not started: nothing to tell
    }

    @Test func buttonsDieWithTheDrawing() async throws {
        let recorder = SurfaceRecorder()
        let rig = CompanionRig(replies: [FakeTransport.text(Self.buttonProgram)]) { $0.canvasSurfaceFactory = recorder.factory }
        defer { rig.cleanUp() }
        rig.holdAndRelease()
        await rig.finishTurn()
        #expect(await waitUntil { recorder.buttons.count == 2 })
        rig.composition.canvas.clear(fade: false)
        #expect(recorder.buttons.allSatisfy { $0.tornDown == 1 })
        #expect(rig.composition.canvasSurfaces.buttons.isEmpty)
    }

    @Test func linkAndHandOffGoThroughApprovalAndWork() async throws {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let work = FakeWork()
        rig.environment.features.work = work
        let surfaces = rig.composition.canvasSurfaces
        work.spawnResult = ToolRunResult(content: ToolResults.spawned(jobID: "j", who: "PDF Pal", sayLine: "On it."))
        let payload = try JSONSerialization.data(withJSONObject: ["task": "Book the flight", "label": "Flight", "helpii_slug": "pdf"])
        surfaces.perform(.handOff(payload))
        #expect(await waitUntil { work.executed == ["sessions_spawn"] })
        #expect(work.executedCalls[0].input["task"]?.stringValue == "Book the flight")
        #expect(work.executedCalls[0].input["helpii_slug"]?.stringValue == "pdf")
        #expect(await waitUntil { rig.composition.pendingNotes.contains { $0.text.contains("gave this work to PDF Pal, and it has begun: Flight.") } })
        // No approval surface answers here, so the request is declined and nothing opens.
        surfaces.perform(.link(URL(string: "https://example.com")!))
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(rig.opened.isEmpty)
    }

    @Test func fullScreenTransformUsesTheSetMargins() {
        let canvas = CGSize(width: 1000, height: 800)
        let t = try! #require(CompanionCanvasSurfaces.fullScreenTransform(card: CGRect(x: 100, y: 100, width: 400, height: 200), canvas: canvas, pointsPerUnit: 1))
        // Width binds: (1000 - 128) / 400.
        #expect(abs(t.k - 2.18) < 0.001)
        #expect(abs(100 * t.k + t.tx - 64) < 0.001)
        // Centred in the space under the 72 top margin.
        let top = 100 * t.k + t.ty
        #expect(abs(top - (72 + (800 - 72 - 64 - 200 * t.k) / 2)) < 0.001)
    }

    @Test func handlesOnlyWhileAllowedAndZoomStepsBackAtNarration() async throws {
        let recorder = SurfaceRecorder()
        let rig = CompanionRig(replies: [FakeTransport.text("```js\nsay('Look.');\nconst c = card(100,100,400,200,{title:'Notes'});\nnote('a',{in:c});\n```")]) {
            $0.canvasSurfaceFactory = recorder.factory
        }
        defer { rig.cleanUp() }
        let c = rig.composition!
        rig.holdAndRelease()
        await rig.finishTurn()
        let surfaces = c.canvasSurfaces
        surfaces.reevaluateCardHandles(allowed: true)
        let handles = try #require(recorder.handles.last)
        #expect(!handles.cards.isEmpty)

        let card = DraggableCard(box: Box(10, 10, 100, 100), marks: [0], units: [], window: nil)
        surfaces.zoomCard(card)
        #expect(surfaces.zoomedCardMarks == [0])
        #expect(surfaces.lastLog?.contains("the user expanded a card to full screen (x") == true)
        #expect(!c.pendingNotes.contains { $0.text.contains("full screen") })

        let id = c.canvas.beginNarration()
        #expect(surfaces.zoomedCardMarks == nil)
        #expect(surfaces.lastLog?.contains("returned a full-screen card to its place") != true)  // Silent at narration.
        #expect(handles.tornDown >= 1)
        c.canvas.endNarration(id: id)
    }

    @Test func partClickAsksWhatItIs() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text("It's the rotor.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.canvasSurfaces.partClicked(name: "Rotor", partID: "rotor", isLabelled: true)
        #expect(await waitUntil { !rig.transport.bodies.isEmpty })
        #expect((rig.transport.bodies[0]["messages"]?.compactString ?? "").contains(#"I just clicked the part labelled \"Rotor\" on the 3D model"#) || (rig.transport.bodies[0]["messages"]?.compactString ?? "").contains(#"I just clicked the part labelled "Rotor" on the 3D model"#))
    }

    @Test func anUnlabelledPartKeepsItsDescribedName() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text("It's the rotor.")])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.canvasSurfaces.partClicked(name: "the rotor", partID: "rotor", isLabelled: false)
        #expect(await waitUntil { !rig.transport.bodies.isEmpty })
        #expect((rig.transport.bodies[0]["messages"]?.compactString ?? "").contains("What's this? (I just clicked the rotor on the 3D model you drew.)"))
    }

    @Test func continuationPictureShowsTheScreenUnderTheDrawing() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text(CompanionFeatureTests.program)])
        defer { rig.cleanUp() }
        rig.holdAndRelease()
        await rig.finishTurn()
        let jpeg = try #require(await rig.composition.continuationPicture())
        #expect(jpeg.starts(with: [0xFF, 0xD8]))
    }
}

// MARK: Lanes and Mac steps

@MainActor @Suite(.serialized) struct CompanionLaneTests {
    func request(jobID: String?, record: ConversationRecord) -> CompanionJobLaneRequest {
        CompanionJobLaneRequest(
            kind: .job, jobID: jobID, jobName: "Fix it", threadKey: record.threadKey, turnID: "turn", prompt: "do it", attachmentBlocks: [], systemAdditions: ["Extra."])
    }

    @Test func aJobTurnOffersMacStepAndRunsItsToolsThroughTheShell() async throws {
        let rig = CompanionRig(replies: [
            FakeTransport.tool(id: "a", name: "read_file", input: #"{"path":"x"}"#), FakeTransport.text("Finished."),
        ])
        defer { rig.cleanUp() }
        let record = ConversationRecord(title: "t")
        try rig.environment.conversations.save(record)
        var ran: [String] = []
        var events: [String] = []
        let (result, _) = try await rig.composition.runJobLane(
            request(jobID: UUID().uuidString, record: record),
            executeTool: { call in
                ran.append(call.name)
                return ToolRunResult(content: ToolResults.status("ok"))
            },
            onEvent: { if case .tool(let name, _) = $0 { events.append(name) } }, drainSteers: { [] })
        #expect(result.text == "Finished.")
        #expect(ran == ["read_file"])
        #expect(events == ["read_file"])
        let body = try #require(rig.transport.bodies.first)
        let tools = (body["tools"]?.arrayValue ?? []).compactMap { $0["name"]?.stringValue }
        // On the Mac, mac_step is one of the tools an exec program calls.
        #expect(tools.contains("exec"))
        #expect(!tools.contains("mac_step"))
        let exec = (body["tools"]?.arrayValue ?? []).first { $0["name"]?.stringValue == "exec" }
        #expect(exec?["description"]?.stringValue?.contains("- tools.mac_step({") == true)
        #expect((body["system"]?.compactString ?? "").contains("Extra."))
        // The lane wrote the thread.
        let saved = try #require(try rig.environment.conversations.load(threadKey: record.threadKey))
        #expect(saved.thread != ConversationThread())
    }

    /// A program's tool calls run through the shell as direct calls do and show as steps; what it prints comes back as
    /// the exec result; its store is kept for the job's later programs.
    @Test func aJobProgramCallsItsToolsThroughTheShell() async throws {
        let code = #"const r = await tools.fetch_url({url: "https://a.example"}); text("got", r.status); store("seen", 1)"#
        let input = String(decoding: try JSONValue.object(["code": .string(code)]).encodedData(), as: UTF8.self)
        let rig = CompanionRig(replies: [FakeTransport.tool(id: "p", name: "exec", input: input), FakeTransport.text("Finished.")])
        defer { rig.cleanUp() }
        let record = ConversationRecord(title: "t")
        try rig.environment.conversations.save(record)
        var ran: [String] = []
        var events: [String] = []
        var batches: [HelpiiProgramBatch] = []
        let (result, _) = try await rig.composition.runJobLane(
            request(jobID: UUID().uuidString, record: record),
            executeTool: { call in
                ran.append("\(call.name) \(call.input["url"]?.stringValue ?? "")")
                return ToolRunResult(content: ToolResults.status("ok"))
            },
            onEvent: {
                if case .tool(let name, _) = $0 { events.append(name) }
                if case .programBatch(let batch) = $0 { batches.append(batch) }
            }, drainSteers: { [] })
        #expect(result.text == "Finished.")
        #expect(ran == ["fetch_url https://a.example"])
        // Inside a program a call is not its own step; the program's batch line stands for it, sent as it starts and
        // ends.
        #expect(events == ["exec"])
        #expect(batches.map(\.sitesDone) == [0, 1])
        #expect(batches.last?.sites == [HelpiiProgramBatch.Site(host: "a.example", done: true)])
        #expect(batches.last?.text == "a.example")
        let second = try #require(rig.transport.bodies.last)
        #expect(second.compactString.contains("got ok"))
        let stored = try Data(contentsOf: CompanionFeature.programStoreURL(support: rig.environment.paths.support, threadKey: record.threadKey))
        #expect(try JSONValue.parse(stored) == ["seen": 1])
    }

    /// A job keeps going in segments, so its lane never sends the 80% wrap-up note.
    @Test func aLongJobIsNeverToldToWrapUp() async throws {
        let replies = (0..<97).map { FakeTransport.tool(id: "t\($0)", name: "read_file", input: #"{"path":"x"}"#) } + [FakeTransport.text("Done.")]
        let rig = CompanionRig(replies: replies)
        defer { rig.cleanUp() }
        let record = ConversationRecord(title: "t")
        try rig.environment.conversations.save(record)
        let (result, _) = try await rig.composition.runJobLane(
            request(jobID: UUID().uuidString, record: record), executeTool: { _ in ToolRunResult(content: ToolResults.status("ok")) },
            onEvent: { _ in }, drainSteers: { [] })
        #expect(result.text == "Done.")
        #expect(rig.transport.bodies.count == 98)
        #expect(!rig.transport.bodies.contains { String(describing: $0).contains("Wrap up now") })
    }

    @Test func aJobShowsItsPlanAndAHelpiiWritesItsNote() async throws {
        let notes: Set<String> = ["note", "note_add", "note_replace", "note_remove", "note_tick", "note_answer"]
        for isJob in [true, false] {
            let rig = CompanionRig(replies: [FakeTransport.text("ok")])
            defer { rig.cleanUp() }
            let record = ConversationRecord(title: "t")
            try rig.environment.conversations.save(record)
            var lane = request(jobID: isJob ? UUID().uuidString : nil, record: record)
            if !isJob { lane.kind = .helpii }
            _ = try await rig.composition.runJobLane(lane, executeTool: { _ in ToolRunResult(content: .null) }, onEvent: { _ in }, drainSteers: { [] })
            let tools = Set((rig.transport.bodies.first?["tools"]?.arrayValue ?? []).compactMap { $0["name"]?.stringValue })
            #expect(!tools.contains("progress"))
            #expect(tools.contains("update_plan") == isJob)
            #expect(notes.isSubset(of: tools) == !isJob)
            #expect(tools.isDisjoint(with: notes) == isJob)
        }
        #expect(notes.isSubset(of: CompanionFeature.jobOnlyToolNames))
    }

    @Test func aHelpiiTurnWithoutAJobHasNoMacStep() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text("ok")])
        defer { rig.cleanUp() }
        let record = ConversationRecord(title: "t")
        try rig.environment.conversations.save(record)
        var lane = request(jobID: nil, record: record)
        lane.kind = .helpii
        _ = try await rig.composition.runJobLane(lane, executeTool: { _ in ToolRunResult(content: .null) }, onEvent: { _ in }, drainSteers: { [] })
        let tools = (rig.transport.bodies.first?["tools"]?.arrayValue ?? []).compactMap { $0["name"]?.stringValue }
        #expect(!tools.contains("mac_step"))
    }

    @Test func macStepWaitsForAYesAndTheAnswerToolStartsTheDrive() async throws {
        let jobID = UUID()
        let rig = CompanionRig(replies: [FakeTransport.tool(id: "s", name: "mac_step", input: #"{"step":"Open Keynote","label":"Open it","reason":"It needs a click"}"#), FakeTransport.text("Done")])
        defer { rig.cleanUp() }
        let host = FakeMacHost()
        let c = rig.composition!
        c.connectMacStepHost(host)
        let record = ConversationRecord(title: "t")
        try rig.environment.conversations.save(record)
        let turn = Task { try await c.runJobLane(self.request(jobID: jobID.uuidString, record: record), executeTool: { _ in ToolRunResult(content: .null) }, onEvent: { _ in }, drainSteers: { [] }) }
        #expect(await waitUntil { host.surfaced.count == 1 })
        #expect(host.surfaced[0].step == "Open Keynote")
        #expect(c.pendingMacStep(jobID: jobID) != nil)

        let declined = c.answerMacStep(StreamedToolCall(id: "x", name: "sessions_answer_request", input: .object(["job_id": .string(jobID.uuidString), "decision": .string("deny")])))
        #expect(declined != nil)
        _ = try await turn.value
        #expect(c.pendingMacStep(jobID: jobID) == nil)
        let second = rig.transport.bodies.last?["messages"]?.compactString ?? ""
        #expect(second.contains(MacStepCopy.declined.prefix(20)))
    }

    @Test func noWaitingStepLeavesTheAnswerForWork() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let call = StreamedToolCall(id: "x", name: "sessions_answer_request", input: .object(["job_id": .string(UUID().uuidString), "decision": .string("approve")]))
        #expect(rig.composition.answerMacStep(call) == nil)
    }

    @Test func everySmallLaneCanRunOnTheOwnKey() async throws {
        for lane in [Lane.relay, .labels, .interview, .starterPlan, .morningInvitation, .compaction, .sweep, .research, .dictationCleanup] {
            let rig = CompanionRig(replies: [FakeTransport.text("reply")])
            defer { rig.cleanUp() }
            let text = try await rig.composition.laneAccess.oneShot(lane, user: "hello")
            #expect(text == "reply", "\(lane)")
            #expect(rig.transport.bodies.count == 1)
        }
    }

    @Test func noKeyFailsTheLaneWithoutASend() async {
        let rig = CompanionRig(replies: [], key: nil)
        defer { rig.cleanUp() }
        await #expect(throws: CompanionLaneAccess.Failure.self) { try await rig.composition.laneAccess.oneShot(.relay, user: "x") }
        #expect(rig.transport.bodies.isEmpty)
    }

    @Test func theParserCutsAtTheEnginesStatementBoundaries() {
        var scanner = CompanionStatementScanner()
        var pacing = StatementScannerFixture.make()
        let code = "say('a');\nif (x) { y(); }\nsay('b');\n"
        #expect(scanner.statementEnds(in: code) == pacing.scan(code))
    }
}

// MARK: Guidance, dictation, system

@MainActor @Suite(.serialized) struct CompanionGuidanceExtraTests {
    @Test func beatWaitAsksOnlyWhetherMoreBeatsFollow() async {
        let rig = CompanionRig(replies: [FakeTransport.text(CompanionFeatureTests.program)])
        defer { rig.cleanUp() }
        let c = rig.composition!
        rig.holdAndRelease()
        await rig.finishTurn()
        // A finished program answers at once, heard or not.
        #expect(c.driver.state.finished)
        #expect(c.beatKnowsItsPlace(0))
        #expect(c.beatKnowsItsPlace(99))
    }

    private static let mapping = GuidedCoordinateMapping(imageSize: CGSize(width: 1280, height: 831), displayFrame: CGRect(x: 0, y: 0, width: 1512, height: 982))

    /// The lookup speaks global AppKit points and the target model units: a control found on screen comes back where it really is.
    @Test func aFoundControlReplacesTheModelsBoxInModelUnits() async {
        let onScreen = CGRect(x: 300, y: 800, width: 120, height: 30)  // AppKit, y up
        let lookup = RecordingLookup(rect: onScreen)
        let rig = CompanionRig(replies: []) { $0.controlLookup = lookup }
        defer { rig.cleanUp() }
        let modelBox = CGRect(x: 250, y: 140, width: 100, height: 30)
        let snapped = await rig.composition.snapped(box: modelBox, label: "Save", mapping: Self.mapping)
        // What was asked about is the model box on screen, not the raw model numbers.
        #expect(lookup.asked == Self.mapping.rect(modelBox))
        // And the answer, placed by the target's own mapping, lands on the control.
        let placed = Self.mapping.rect(snapped.box)
        #expect(abs(placed.minX - onScreen.minX) < 0.5 && abs(placed.minY - onScreen.minY) < 0.5)
        #expect(abs(placed.width - onScreen.width) < 0.5 && abs(placed.height - onScreen.height) < 0.5)
        #expect(snapped.log != nil)
    }

    @Test func noControlKeepsTheModelsBox() async {
        let box = CGRect(x: 0, y: 0, width: 200, height: 200)
        let rig = CompanionRig(replies: []) { $0.controlLookup = FakeLookup(rect: nil) }
        defer { rig.cleanUp() }
        #expect(await rig.composition.snapped(box: box, label: "Save", mapping: Self.mapping).box == box)
        // A box too small to outline is not looked up at all.
        #expect(await rig.composition.snapped(box: CGRect(x: 5, y: 5, width: 3, height: 3), label: "Save", mapping: Self.mapping).log == nil)
    }

    @Test func narrationBracketsReachGuidanceAndDisplayChangesClear() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        let surfaces = FakeSurfaces()
        rig.environment.features.surfaces = surfaces
        c.noteGuidedNarration(active: true)
        #expect(c.guidance.isNarrationActive)
        c.noteGuidedNarration(active: false)
        #expect(!c.guidance.isNarrationActive)
        c.displayConfigurationChanged()
        #expect(surfaces.targets.last?.0 == nil)
    }
}

@MainActor @Suite(.serialized) struct CompanionDictationWiringTests {
    @Test func cleanerUsesItsLaneAndFallsBackOnFailure() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text(#"{"text":"Clean words."}"#)])
        defer { rig.cleanUp() }
        let request = DictationCleanupRequest(transcript: "um clean words", audioSeconds: 1, context: DictationClientContext(appName: "Notes"), sttMilliseconds: 10, sttProvider: "apple_speech")
        let cleaned: String = try await withCheckedThrowingContinuation { continuation in
            rig.composition.dictationCleaner.clean(request) { continuation.resume(with: $0) }
        }
        #expect(cleaned == "Clean words.")
        #expect((rig.transport.bodies.first?["messages"]?.compactString ?? "").contains("um clean words"))
    }

    @Test func noticesAndStatusReachTheShell() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        let surfaces = FakeSurfaces()
        rig.environment.features.surfaces = surfaces
        var seen: [CompanionDictationStatus] = []
        c.dictationStatusSink = { seen.append($0) }
        let status = CompanionDictationStatus(label: "Listening", isRecording: true)
        rig.dictation.statusSubject.send(status)
        #expect(seen == [status])
        #expect(c.dictationStatus == status)
        rig.dictation.onUserVisibleError?("No microphone.")
        #expect(surfaces.notices.last?.text == "No microphone.")
        c.undoLearnedDictationWord()
        c.dictationClipboardNoticeDisplayed()
        #expect(rig.dictation.undos == 1)
        #expect(rig.dictation.clipboardDisplays == 1)
    }

    @Test func typedDeliveryPlacesTheInsertionFromTheLastCapture() async throws {
        let rig = CompanionRig(replies: [FakeTransport.text("ok")])
        defer { rig.cleanUp() }
        rig.holdAndRelease()
        await rig.finishTurn()
        let c = rig.composition!
        let place = c.typedDeliveryContext()
        let capture = try #require(place.capture)
        let frame = rig.capture.frame
        #expect(abs(capture.displayWidth - Double(frame.width)) < 0.001)
        // Mouse at (100,100) in AppKit points, flipped into image pixels.
        let last = try #require(c.latestCapture)
        let scale = Double(last.screenshotHeightInPixels) / frame.height
        #expect(abs(place.point.y - (frame.maxY - 100) * scale) < 0.001)
    }
}

@MainActor @Suite(.serialized) struct CompanionSystemContextTests {
    @Test func loginItemRegistersOnceAndRespectsTurningOff() throws {
        let login = FakeLogin()
        let rig = CompanionRig(replies: []) { $0.loginItem = login }
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.start()
        #expect(login.registers == 1)
        try c.setLoginItemEnabled(false)
        #expect(login.unregisters == 1)
        c.registerLoginItemIfFirstLaunch()
        #expect(login.registers == 1)
    }

    @Test func permissionPollDrivesTheTapsAndTheScreenGate() {
        let rig = CompanionRig(replies: []) { system in
            system.permissionReader = FakePermissions(status: PermissionStatus(accessibility: true, screenRecording: false, microphone: true, screenContent: false))
        }
        defer { rig.cleanUp() }
        let c = rig.composition!
        var seen: [PermissionStatus] = []
        c.permissionStatusSink = { seen.append($0) }
        c.permissionPollTick()
        #expect(c.permissionStatus?.accessibility == true)
        #expect(rig.shortcuts.refreshes.last?.0 == true)
        #expect(!seen.isEmpty)
        // A refused screen gate refuses the press, and the turn never starts.
        rig.holdAndRelease()
        #expect(rig.mic.starts == 0)
        #expect(c.state.voiceState == .idle)
    }

    @Test func aGuideStepSettlesTheVoiceState() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.state.voiceState = .responding
        c.followUpDidEnd(.finished)
        #expect(c.state.voiceState == .idle)
        c.state.voiceState = .listening
        c.followUpDidEnd(.quiet)
        #expect(c.state.voiceState == .listening)
        c.state.voiceState = .responding
        c.followUpDidEnd(.cancelled)
        #expect(c.state.voiceState == .responding)
    }

    /// The drain ends Speaking unless a drawing is still being told.
    @Test func theDrainEndsSpeakingOnlyWhenNothingIsStillTold() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.state.voiceState = .responding
        let id = c.canvas.beginNarration()
        c.settleVoiceStateAfterDrain()
        #expect(c.state.voiceState == .responding)
        c.canvas.endNarration(id: id)
        c.settleVoiceStateAfterDrain()
        #expect(c.state.voiceState == .idle)
    }

    @Test func photoGuardKeepsToPublicHttps() {
        #expect(CompanionPhotoGuard.isPublic(URL(string: "https://images.example.com/a.jpg")!))
        #expect(CompanionPhotoGuard.isPublic(URL(string: "http://images.example.com/a.jpg")!))  // http or https.
        for bad in ["https://localhost/a.jpg", "https://192.168.1.2/a.jpg", "https://10.0.0.1/a.jpg", "https://172.20.0.1/a", "https://printer.local/a", "https://nas/a"] {
            #expect(!CompanionPhotoGuard.isPublic(URL(string: bad)!), "\(bad)")
        }
    }

    @Test func providerTakesTheFirstPublicImageAndCaches() async {
        let loader = FakePhotoLoader(data: tinyJPEG())
        let provider = CompanionPhotoProvider(
            search: FakePhotoSearch(urls: [URL(string: "https://10.0.0.1/x.jpg")!, URL(string: "https://img.example.com/y.jpg")!]), loader: loader)
        var images: [CGImage?] = []
        provider.image(for: "cat") { images.append($0) }
        #expect(await waitUntil { images.count == 1 })
        #expect(images[0] != nil)
        #expect(loader.asked == [URL(string: "https://img.example.com/y.jpg")!])
        provider.image(for: "cat") { images.append($0) }
        #expect(images.count == 2)
        #expect(loader.asked.count == 1)
    }

    @Test func aWebPhotoLooksOnTheWebFirst() async {
        let web = URL(string: "https://upload.wikimedia.org/a.jpg")!, stock = URL(string: "https://images.pexels.com/b.jpg")!
        let loader = FakePhotoLoader(data: tinyJPEG())
        let provider = CompanionPhotoProvider(search: FakePhotoSearch(urls: [stock]), webSearch: FakePhotoSearch(urls: [web]), loader: loader)
        var images: [CGImage?] = []
        provider.image(for: "web: the new stadium") { images.append($0) }
        #expect(await waitUntil { images.count == 1 })
        #expect(loader.asked == [web])
        provider.image(for: "a quiet lake") { images.append($0) }
        #expect(await waitUntil { images.count == 2 })
        #expect(loader.asked.last == stock)

        let emptyWeb = FakePhotoLoader(data: tinyJPEG())
        let fallback = CompanionPhotoProvider(search: FakePhotoSearch(urls: [stock]), webSearch: FakePhotoSearch(urls: []), loader: emptyWeb)
        var got: CGImage?
        fallback.image(for: "web: nothing there") { got = $0 }
        #expect(await waitUntil { got != nil })
        #expect(emptyWeb.asked == [stock])
    }

    @Test func theWebSourceAsksCommonsAndReadsItsPagesInOrder() throws {
        let request = try #require(WebPhotoSearch.request(query: "Eiffel Tower"))
        #expect(request.url?.host == "commons.wikimedia.org")
        #expect(request.url?.query?.contains("gsrsearch=Eiffel%20Tower%20filetype:bitmap") == true)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "HeyHelpii/1.0 (macOS assistant)")
        let json = #"{"query":{"pages":{"9":{"index":2,"imageinfo":[{"mime":"image/png","url":"https://upload.wikimedia.org/b.png","thumburl":"https://upload.wikimedia.org/thumb/1280px-b.png"}]},"7":{"index":1,"imageinfo":[{"mime":"image/jpeg","url":"https://upload.wikimedia.org/a.jpg"}]},"5":{"index":3,"imageinfo":[{"mime":"image/svg+xml","url":"https://upload.wikimedia.org/c.svg"}]}}}}"#
        let hits = WebPhotoSearch.parse(Data(json.utf8))
        #expect(hits.map(\.full.absoluteString) == ["https://upload.wikimedia.org/a.jpg", "https://upload.wikimedia.org/thumb/1280px-b.png"])
        #expect(hits.last?.thumbnail?.absoluteString == "https://upload.wikimedia.org/thumb/320px-b.png")
        #expect(WebPhotoSearch.request(query: "  ") == nil)
    }

    @Test func theArticlesPictureIsReadFromItsTags() {
        let page = URL(string: "https://news.example.com/2026/story")!
        let html = #"<head><meta name="twitter:image" content="https://cdn.example.com/t.jpg"><meta property='og:image' content="/img/lead.jpg?w=1&amp;h=2"></head>"#
        #expect(CompanionArticleImage.imageURL(inHTML: html, page: page)?.absoluteString == "https://news.example.com/img/lead.jpg?w=1&h=2")
        #expect(CompanionArticleImage.imageURL(inHTML: #"<link rel="image_src" href="//cdn.example.com/s.png">"#, page: page)?.absoluteString == "https://cdn.example.com/s.png")
        #expect(CompanionArticleImage.imageURL(inHTML: "<p>no picture</p>", page: page) == nil)
        #expect(CompanionArticleImage.imageURL(inHTML: #"<meta property="og:image" content="javascript:x">"#, page: page) == nil)
    }

    @Test func aPagePhotoUsesTheArticlesPictureThenFallsBackToTheName() async {
        final class PageLoader: CompanionPhotoLoading, @unchecked Sendable {
            var asked: [URL] = []
            let pages: [String: Data]
            let image: Data
            init(pages: [String: Data], image: Data) { self.pages = pages; self.image = image }
            func data(from url: URL) async throws -> Data {
                asked.append(url)
                return pages[url.absoluteString] ?? image
            }
        }
        let stock = URL(string: "https://images.pexels.com/b.jpg")!
        let loader = PageLoader(
            pages: ["https://news.example.com/story": Data(#"<meta property="og:image" content="https://cdn.example.com/lead.jpg">"#.utf8)], image: tinyJPEG())
        let provider = CompanionPhotoProvider(search: FakePhotoSearch(urls: [stock]), loader: loader)
        var got: CGImage?
        provider.image(for: "page: https://news.example.com/story :: the stadium") { got = $0 }
        #expect(await waitUntil { got != nil })
        #expect(loader.asked.map(\.absoluteString) == ["https://news.example.com/story", "https://cdn.example.com/lead.jpg"])

        let bare = PageLoader(pages: ["https://news.example.com/plain": Data("<p>words</p>".utf8)], image: tinyJPEG())
        let fallback = CompanionPhotoProvider(search: FakePhotoSearch(urls: [stock]), loader: bare)
        var other: CGImage?
        fallback.image(for: "page: https://news.example.com/plain :: the stadium") { other = $0 }
        #expect(await waitUntil { other != nil })
        #expect(bare.asked.last == stock)
    }

    /// Pictures are offered whenever there is a photo provider, key or not (the keyless web source stands in); only no
    /// provider at all leaves them out.
    @Test func photoIsOfferedWithOrWithoutAKey() async throws {
        let none = CompanionRig(replies: [])
        defer { none.cleanUp() }
        #expect(none.composition.laneEnvironment().hasPhotoProvider == false)
        let keyless = CompanionRig(replies: []) { system in
            system.makePhotoProvider = { CompanionPhotoProvider(search: FakePhotoSearch(urls: []), loader: FakePhotoLoader(data: Data())) }
            system.hasPhotoKey = { false }
        }
        defer { keyless.cleanUp() }
        #expect(keyless.composition.laneEnvironment().hasPhotoProvider == true)
    }

    /// The keyed stock search only when the web finds nothing and a key is set.
    @Test func searchesGoToTheWebFirst() async throws {
        let keyed = FakePhotoSearch(urls: [URL(string: "https://img.example/keyed.jpg")!])
        let web = FakePhotoSearch(urls: [URL(string: "https://upload.wikimedia.org/web.jpg")!])
        let empty = FakePhotoSearch(urls: [])
        #expect(try await KeyOrWebPhotoSearch(hasKey: { true }, keyed: keyed, web: web).search(query: "tower") == web.urls)
        #expect(try await KeyOrWebPhotoSearch(hasKey: { true }, keyed: keyed, web: empty).search(query: "tower") == keyed.urls)
        #expect(try await KeyOrWebPhotoSearch(hasKey: { false }, keyed: keyed, web: empty).search(query: "tower").isEmpty)
    }

    @Test func escapeFlagsCompanionOwnsAreReported() {
        let (rig, _) = CompanionHandsFreeTests().rig()
        defer { rig.cleanUp() }
        let c = rig.composition!
        #expect(c.currentEscapeSurfaces().isAlwaysOnVoiceModeActive == false)
        c.handsFree.start()
        #expect(c.currentEscapeSurfaces().isAlwaysOnVoiceModeActive)
        c.perform(escape: .stopAlwaysOnOrFollowUp)
        #expect(!c.handsFree.isOn)
        c.state.isTextResponseInProgress = true
        #expect(c.currentEscapeSurfaces().isNotchTextResponseInProgress)
    }

    @Test func deckTakesArrowKeys() {
        final class Deck: DeckArrowKeyHandling {
            var steps: [Int] = []
            func handleArrowKey(direction: Int) -> Bool {
                steps.append(direction)
                return true
            }
        }
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let deck = Deck()
        rig.composition.connectDeck(deck)
        #expect(rig.composition.escape.deck === deck)
    }
}

import DrawingPacing

enum StatementScannerFixture {
    static func make() -> StatementScanner { StatementScanner() }
}

// MARK: Pass 3

@MainActor @Suite(.serialized) struct CompanionCardBehaviourTests {
    static let cardProgram = "```js\nsay('Look.');\nconst c = card(100,100,400,200,{title:'Notes'});\nnote('a',{in:c});\n```"

    private func drawn(_ recorder: SurfaceRecorder) async -> CompanionRig {
        let rig = CompanionRig(replies: [FakeTransport.text(Self.cardProgram)]) { $0.canvasSurfaceFactory = recorder.factory }
        rig.holdAndRelease()
        await rig.finishTurn()
        return rig
    }

    @Test func closingACardWithNothingLeftClearsTheDrawing() async throws {
        let recorder = SurfaceRecorder()
        let rig = await drawn(recorder)
        defer { rig.cleanUp() }
        let c = rig.composition!
        let surfaces = c.canvasSurfaces
        #expect(c.canvas.liveDrawing != nil)
        // Every mark the drawing has. The test scheduler runs the 0.55 s delay on the next main actor turn.
        let all = Array(0..<64)
        surfaces.windowButton(.close, card: DraggableCard(box: Box(10, 10, 100, 100), marks: all, units: [], window: nil))
        #expect(surfaces.lastLog?.hasPrefix("the user closed a card (") == true)
        #expect(surfaces.lastLog?.contains(", 0 left on the drawing)") == true)
        #expect(await waitUntil { c.canvas.liveDrawing == nil })
    }

    @Test func aCardLeavingClearsOnlyWithNoInkAndNoButtonUp() {
        #expect(CompanionCanvasSurfaces.clearsAfterCardLeaves(left: 0, buttonsRetired: []))
        #expect(CompanionCanvasSurfaces.clearsAfterCardLeaves(left: 0, buttonsRetired: [true]))
        #expect(!CompanionCanvasSurfaces.clearsAfterCardLeaves(left: 0, buttonsRetired: [false]))
        #expect(!CompanionCanvasSurfaces.clearsAfterCardLeaves(left: 3, buttonsRetired: []))
        #expect(!CompanionCanvasSurfaces.clearsAfterCardLeaves(left: nil, buttonsRetired: []))
    }

    @Test func aFullScreenCardGoesBackBeforeItCloses() async throws {
        let recorder = SurfaceRecorder()
        let rig = await drawn(recorder)
        defer { rig.cleanUp() }
        let surfaces = rig.composition.canvasSurfaces
        let card = DraggableCard(box: Box(10, 10, 100, 100), marks: [0], units: [], window: nil)
        surfaces.zoomCard(card)
        #expect(surfaces.zoomedCardMarks == [0])
        surfaces.windowButton(.close, card: card)
        #expect(surfaces.zoomedCardMarks == nil)
    }

    @Test func pinningSendsTheCardToTheEdgeStack() async throws {
        let recorder = SurfaceRecorder()
        let presenter = RecordingPinnedPresenter()
        let rig = await drawn(recorder)
        defer { rig.cleanUp() }
        let surfaces = rig.composition.canvasSurfaces
        surfaces.pinnedCardPresenter = presenter
        surfaces.pin(DraggableCard(box: Box(10, 10, 100, 100), marks: [0], units: [], window: nil))
        #expect(surfaces.pinnedCards.cards.count == 1)
        #expect(presenter.shown == 1)
        #expect(surfaces.lastLog?.contains("the user docked a card at the screen edge (") == true)
    }

    @Test func pinnedStackKeepsEightNewestFirstAndRefusesSlivers() throws {
        let context = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(context.makeImage())
        let stack = PinnedCardStack()
        let sliver = stack.add(picture: image, title: nil, size: CGSize(width: 4, height: 100))
        #expect(!sliver)
        var ids: [UUID] = []
        for _ in 0..<8 {
            let id = UUID()
            ids.append(id)
            let added = stack.add(picture: image, title: "  ", size: CGSize(width: 50, height: 50), id: id)
            #expect(added)
        }
        // The ninth pushes the oldest out; the presenter is told so it can drop that view.
        let ninth = try #require(stack.insert(picture: image, title: nil, size: CGSize(width: 50, height: 50)))
        #expect(ninth.dropped.map(\.id) == [ids[0]])
        #expect(stack.cards.count == 8)
        #expect(stack.cards.first?.id == ninth.card.id)
        #expect(stack.cards.first?.title == nil)
    }

    @Test func aHandOffWithoutATaskIsReportedAsUnreadable() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let work = FakeWork()
        rig.environment.features.work = work
        #expect(await rig.composition.canvasSurfaces.startHandOff(payloadText: "{}") == "unreadable payload")
        #expect(work.executed.isEmpty)
    }

    @Test func aFailedHandOffSaysSoAloud() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let work = FakeWork()
        work.spawnResult = ToolRunResult(content: ToolResults.status("error", message: "no"), isError: true)
        rig.environment.features.work = work
        let reason = await rig.composition.canvasSurfaces.startHandOff(payloadText: #"{"task":"x"}"#)
        #expect(reason == "error no")
        #expect(rig.composition.voiceExtras.silentTurnLines.last?.hasPrefix("No job got started for that") == true)
    }

    @Test func theInterviewSkipsTheSilentSpeakerCheck() {
        let rig = CompanionRig(replies: []) { $0.outputVolume = FakeVolume(muted: true) }
        defer { rig.cleanUp() }
        let c = rig.composition!
        #expect(c.silentSpeakerCheck() == true)
        c.shellHooks.isNewHelpiiInterviewActive = { true }
        #expect(c.silentSpeakerCheck() == false)
    }

    @Test func aJobTheCardAlreadyShowsSpeaksNothing() async {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let c = rig.composition!
        c.shellHooks.isJobVisiblyDelivered = { $0 == "j" }
        c.agentFinished(CompanionAgentFinishedCue(jobID: "j", name: "A", finalReplyText: "Done."))
        await Task.yield()
        #expect(!CompanionFinishedCuePolicy.decide(CompanionAgentFinishedCue(jobID: "j", name: "A", finalReplyText: "Done.", isAlreadyVisiblyDelivered: true), quiet: nil, voiceAnnouncements: true, textAnnouncements: false).isSpeak)
    }

    @Test func askPillPlaysThePressedButtonChime() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        rig.composition.canvasSurfaces.playAskChime(volume: 0.5)
        #expect(rig.chimes.played.contains(.drawingActionButtonPressed))
    }

    @Test func streamModeReachesTheDrawingHost() async {
        let rig = CompanionRig(replies: [FakeTransport.text(Self.cardProgram)])
        defer { rig.cleanUp() }
        rig.defaults.set(true, forKey: HostPreferences.streamModeKey)
        #expect(HostPreferences(defaults: rig.environment.defaults).figuresFloat)
    }

    @Test func photoKeyStaysOutOfDefaultsAndPromptsNeverReadIt() throws {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        let storage = MemorySecretStorage()
        let store = CompanionPhotoKeyStore(storage: storage, defaults: rig.defaults)
        #expect(!store.hasKey)
        try store.save("  secret ")
        #expect(store.hasKey)
        #expect(storage.reads.value == 0)
        #expect(rig.defaults.string(forKey: CompanionPhotoKeyStore.presenceKey) != "secret")
        #expect(store.keyReader()() == "secret")
        #expect(storage.reads.value == 1)
        try store.remove()
        #expect(!store.hasKey)
    }

    @Test func screenRecordingGuideProbesOnceAndAnswersWithTheBoundary() async throws {
        let boundary = ScreenRecordingGuideBoundary(topOffset: 40, dropTargetOffset: 80)
        let guide = CompanionScreenRecordingGuide(prober: FixedGuideProber(boundary: boundary), clock: FixedSystemClock())
        let window = CompanionScreenRecordingGuide.Window(pid: 7, windowID: 9, frame: CGRect(x: 100, y: 100, width: 600, height: 500))
        #expect(guide.boundary(window: window) == nil)
        guide.update(window: window)
        #expect(await waitUntil { guide.boundary(window: window) == boundary })
        #expect(!guide.isAwaitingFirstProbe(window: window))
        let unknown = ScreenRecordingGuideGeometry.panelOrigin(windowFrame: window.frame, visibleFrame: CGRect(x: 0, y: 0, width: 1400, height: 900), panelSize: CGSize(width: 100, height: 50), boundary: boundary)
        #expect(guide.panelOrigin(window: window, visibleFrame: CGRect(x: 0, y: 0, width: 1400, height: 900), panelSize: CGSize(width: 100, height: 50)) == unknown)
        guide.reset()
        #expect(guide.boundary(window: window) == nil)
    }

}

@MainActor final class RecordingPinnedPresenter: PinnedCardPresenting {
    var shown = 0
    var lastFrame: CGRect?
    weak var lastStack: PinnedCardStack?
    func pinned(_ insertion: PinnedCardStack.Insertion, in stack: PinnedCardStack, flyingFrom frame: CGRect) {
        shown += 1
        lastFrame = frame
        lastStack = stack
    }
}

final class MemorySecretStorage: APIKeySecretStorage, @unchecked Sendable {
    final class Counter: @unchecked Sendable { var value = 0 }
    let reads = Counter()
    private var value: String?
    func read() throws -> String? { reads.value += 1; return value }
    func write(_ value: String) throws { self.value = value }
    func remove() throws { value = nil }
}

struct FixedGuideProber: GuideProbing {
    let boundary: ScreenRecordingGuideBoundary?
    func probe(windowFrame: CGRect, pid: Int32) async -> ScreenRecordingGuideBoundary? { boundary }
}

struct FixedSystemClock: SystemClock {
    func now() -> Date { Date(timeIntervalSince1970: 1000) }
    func uptime() -> TimeInterval { 1000 }
    func sleep(seconds: Double) async throws {}
}

extension CompanionFinishedCuePolicy.Delivery {
    var isSpeak: Bool { if case .speak = self { return true } else { return false } }
}

@MainActor @Suite struct ReportTurnRefusalTests {
    @Test func aReportTurnRefusesToStartOrSendWork() async throws {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        rig.composition.voiceExtras.turnIsReport = true
        for name in ["sessions_spawn", "sessions_send", "sessions_answer_request"] {
            let result = await rig.composition.execute(StreamedToolCall(id: "c", name: name, input: ["message": "go", "task": "go"]), threadKey: "t", turnID: "u")
            #expect(result.content["status"]?.stringValue == "refused")
            #expect(result.content["message"]?.stringValue?.hasPrefix("Not in a report turn: the user hasn't spoken yet. Nothing was sent.") == true)
        }
        rig.composition.voiceExtras.turnIsReport = false
        #expect(CompanionFeature.appStarted(CompanionTurnRequest(words: "[App] x", threadKey: nil, isTyped: false)).isAppStarted)
    }
}
