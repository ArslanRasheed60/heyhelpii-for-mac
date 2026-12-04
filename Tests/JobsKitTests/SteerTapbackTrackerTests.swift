import Foundation
import Testing

@testable import JobsKit

@MainActor
private final class Gate {
    var waiting: [CheckedContinuation<Void, Never>] = []
    var delays: [TimeInterval] = []

    func wait(_ seconds: TimeInterval) async {
        delays.append(seconds)
        await withCheckedContinuation { waiting.append($0) }
    }

    func releaseAll() {
        let all = waiting
        waiting = []
        all.forEach { $0.resume() }
    }
}

@MainActor @Suite struct SteerTapbackTrackerTests {
    @MainActor private final class Rig {
        let gate = Gate()
        var rolls: [Double] = []
        var running: Set<String> = ["t"]
        var heard: [(String, Int)] = []
        lazy var tracker: SteerTapbackTracker = {
            let tracker = SteerTapbackTracker(
                roll: { [unowned self] in rolls.isEmpty ? 0.1 : rolls.removeFirst() }, delay: { 2.5 },
                sleep: { [gate] seconds in await gate.wait(seconds) }, isRunning: { [unowned self] in running.contains($0) })
            tracker.onAcknowledged = { [unowned self] in heard.append(($0, $1)) }
            return tracker
        }()
    }

    private func settle() async {
        for _ in 0..<10 { await Task.yield() }
    }

    @Test func aSteerEarnsAThumbsUpAfterTheDelayAndTheChimeOnce() async {
        let rig = Rig()
        rig.tracker.beginTurn(threadKey: "t", prompt: "make a deck")
        rig.tracker.steered(threadKey: "t", text: "  use blue please \n")
        await settle()
        #expect(rig.gate.delays == [2.5])
        #expect(rig.heard.isEmpty)
        rig.gate.releaseAll()
        await settle()
        #expect(rig.heard.count == 1 && rig.heard.first?.1 == 1)
        #expect(rig.tracker.acknowledged(threadKey: "t") == [1: .thumbsUp])
        // The acknowledged steer as the Home window matches it, trimmed.
        #expect(rig.tracker.acknowledgedSteers(threadKey: "t") == ["use blue please"])
        #expect(rig.tracker.acknowledgedSteers(threadKey: "other").isEmpty)
        #expect(SteerTapbackTracker.Tapback.thumbsUp.rawValue == "thumbs_up")
    }

    @Test func questionsStopsAndAFailedRollGetNothing() async {
        let rig = Rig()
        rig.tracker.beginTurn(threadKey: "t", prompt: "go")
        for text in ["is it done?", "stop", "Never mind, thanks", "   "] { rig.tracker.steered(threadKey: "t", text: text) }
        rig.rolls = [0.6]
        rig.tracker.steered(threadKey: "t", text: "make it shorter")
        await settle()
        #expect(rig.gate.delays.isEmpty)
    }

    @Test func aNewerSteerCancelsThePendingOneEvenWhenItEarnsNone() async {
        let rig = Rig()
        rig.tracker.beginTurn(threadKey: "t", prompt: "go")
        rig.tracker.steered(threadKey: "t", text: "use blue")
        await settle()
        rig.tracker.steered(threadKey: "t", text: "what now?")
        rig.gate.releaseAll()
        await settle()
        #expect(rig.heard.isEmpty)
    }

    @Test func nothingLandsOnceTheTurnHasEnded() async {
        let rig = Rig()
        rig.tracker.beginTurn(threadKey: "t", prompt: "go")
        rig.tracker.steered(threadKey: "t", text: "use blue")
        await settle()
        rig.running = []
        rig.gate.releaseAll()
        await settle()
        #expect(rig.heard.isEmpty)

        rig.running = ["t"]
        rig.tracker.beginTurn(threadKey: "t", prompt: "again")
        rig.tracker.steered(threadKey: "t", text: "use red")
        await settle()
        rig.tracker.endTurn(threadKey: "t")
        rig.gate.releaseAll()
        await settle()
        #expect(rig.heard.isEmpty)
    }

    @Test func aSteerWithNoRunningTurnRecordIsIgnored() async {
        let rig = Rig()
        rig.tracker.steered(threadKey: "other", text: "use blue")
        await settle()
        #expect(rig.gate.delays.isEmpty)
    }
}
