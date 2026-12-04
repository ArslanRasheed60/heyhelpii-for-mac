import CoreGraphics
import Foundation
@testable import OnboardingKit

/// Sleeping advances time at once, so timelines run instantly and deterministically.
final class TestClock: OnboardingClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1000)
    private(set) var sleeps: [Double] = []

    func now() -> Date { lock.withLock { current } }

    func sleep(seconds: Double) async throws {
        try Task.checkCancellation()
        lock.withLock {
            sleeps.append(seconds)
            current = current.addingTimeInterval(seconds)
        }
        await Task.yield()
        try Task.checkCancellation()
    }
}

final class MemoryDefaults: OnboardingDefaults {
    var store: [String: Any] = [:]
    func object(forKey key: String) -> Any? { store[key] }
    func bool(forKey key: String) -> Bool { store[key] as? Bool ?? false }
    func set(_ value: Any?, forKey key: String) { store[key] = value }
    func removeObject(forKey key: String) { store[key] = nil }
}

struct StubPlanBuilder: OnboardingStarterPlanBuilding {
    var failures = 0
    let counter = Counter()
    var plan = OnboardingStarterPlanResponse(
        helpiis: [.init(key: "maker", name: "Maker", revealLine: "I build things.")], agentFamiliarity: "familiar", goalLine: "Ship it"
    )
    final class Counter: @unchecked Sendable { var calls = 0 }
    struct Failure: Error {}

    func buildPlan(_ request: OnboardingStarterPlanRequest) async throws -> OnboardingStarterPlanResponse {
        counter.calls += 1
        if counter.calls <= failures { throw Failure() }
        return plan
    }
}

@MainActor final class TourHost: OnboardingTourHost {
    var effects: [TutorialEffect] = []
    var volume: Float? = 0.5
    var windowOK = true
    var snapshot = DrawStageSnapshot()
    var drawSnapshots: [DrawStageSnapshot] = []
    var voiceIdle = true
    var textBusy = false
    var opener: String?
    var answers: [(String, String)] = []
    var replyState: (Bool, Double) = (true, 5)
    var appliedPlan: OnboardingStarterPlanResponse?
    var cast = false
    var drawnNote: String?
    var tourSnapshots: [(Bool, Bool, Bool)] = [(true, false, false)]
    var tourOutcome: DrawnTourWaitLoop.Outcome?
    var fades: [(Bool, Double)] = []
    var spokenBeats: [String] = []
    var foldCount = 0
    var openCount = 0
    var prefetchSignedIn = false
    var prefetchActiveTurn = false
    var prefetchAccepts = true
    var prefetchNotes: [String] = []
    var discardedPrefetches: [String] = []
    var drawnBegins: [Bool] = []

    func perform(_ effect: TutorialEffect) { effects.append(effect) }
    func outputVolume() -> Float? { volume }
    func setOutputVolume(_ v: Float) { volume = v }
    func tourWindowPresented() -> Bool { windowOK }
    func setTourWindowHidden(_ hidden: Bool, fade: Double) { fades.append((hidden, fade)) }
    func drawSnapshot() -> DrawStageSnapshot { drawSnapshots.isEmpty ? snapshot : drawSnapshots.removeFirst() }
    func setCapturePolicyForDrawStage(_ active: Bool) {}
    func isVoiceIdle() -> Bool { voiceIdle }
    func isNotchTextBusy() -> Bool { textBusy }
    func startInterviewSession(opener: String) { self.opener = opener }
    func sendInterviewAnswer(_ text: String, note: String) { answers.append((text, note)) }
    func endInterviewSession() {}
    func interviewReplyState() -> (replyDone: Bool, quiet: Double) { replyState }
    func starterPlanRequest(transcript: [OnboardingInterviewTranscriptLine]) -> OnboardingStarterPlanRequest { .init(interview: transcript) }
    func applyStarterPlan(_ plan: OnboardingStarterPlanResponse) -> [String] {
        appliedPlan = plan
        return plan.helpiis.map(\.key)
    }
    func hasStarterCast() -> Bool { cast }
    func beginDrawnTour(noteJSON: String) { drawnNote = noteJSON }
    func beginDrawnTour(noteJSON: String, prefetched: Bool) {
        drawnBegins.append(prefetched)
        drawnNote = noteJSON
    }
    func startDrawnTourPrefetch(noteJSON: String) -> Bool {
        prefetchNotes.append(noteJSON)
        return prefetchAccepts
    }
    func discardDrawnTourPrefetch(reason: String) { discardedPrefetches.append(reason) }
    func drawnTourPrefetchContext() -> (signedIn: Bool, activeVoiceTurn: Bool) { (prefetchSignedIn, prefetchActiveTurn) }
    func drawnTourSnapshot() -> (liveDrawing: Bool, streaming: Bool, voiceIdle: Bool) {
        let s = tourSnapshots.count > 1 ? tourSnapshots.removeFirst() : (false, false, true)
        return s
    }
    func endDrawnTour(outcome: DrawnTourWaitLoop.Outcome) { tourOutcome = outcome }
    func revealBeats() -> [RevealBeat] { RevealBeat.plan(starterNames: [], extraCount: 0, helpiis: []) }
    func speakReveal(_ beat: RevealBeat, line: String?, onAudioBegins: @escaping @MainActor () -> Void) async -> Bool {
        spokenBeats.append(beat.key)
        onAudioBegins()
        return true
    }
    func revealOpenNotchOnHome() { openCount += 1 }
    func revealFoldNotch() { foldCount += 1 }
}
