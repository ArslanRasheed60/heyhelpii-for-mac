import Foundation
import Testing

@testable import VoiceKit

/// Holds each sleep until the test lets it end.
@MainActor
private final class HeldSleeper: VoiceSleeper {
    private(set) var waiting: [(seconds: TimeInterval, resume: CheckedContinuation<Void, Never>)] = []
    var pending: [TimeInterval] { waiting.map(\.seconds) }

    nonisolated init() {}

    func sleep(seconds: TimeInterval) async {
        await withCheckedContinuation { waiting.append((seconds, $0)) }
    }

    /// Ends the first sleep of that length. False when none waits.
    @discardableResult func release(_ seconds: TimeInterval) -> Bool {
        guard let index = waiting.firstIndex(where: { $0.seconds == seconds }) else { return false }
        waiting.remove(at: index).resume.resume()
        return true
    }
}

@MainActor
private final class FakeWarmSession: VoiceWarmSession {
    var isOpen = false
    var isMouthSession = false
    var opens = 0
    var closes = 0
    var keepAlives = 0
    var answers: [Bool] = []

    func open() async -> Bool {
        opens += 1
        let ready = answers.isEmpty ? true : answers.removeFirst()
        isOpen = ready
        return ready
    }

    func close() {
        closes += 1
        isOpen = false
    }

    func keepAlive() async { keepAlives += 1 }
}

/// Serialized, with four suite names reused: a fresh suite per test would hold one of the preferences agent's files
/// each.
@MainActor @Suite(.serialized) struct SessionKeeperTests {
    private static var nextSuite = 0
    @MainActor private final class Rig {
        let session = FakeWarmSession()
        let sleeper = HeldSleeper()
        let defaults: UserDefaults
        let suite: String
        var signedIn = true
        var onboarded = true
        var tour = false
        var alwaysOn = false
        var busy = false
        var idle = true
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var lines: [String] = []
        lazy var preferences = VoicePreferences(defaults: defaults)
        lazy var keeper = VoiceSessionKeeper(
            session: session, preferences: preferences, sleeper: sleeper,
            conditions: .init(
                isSignedIn: { [unowned self] in signedIn }, isOnboardingDone: { [unowned self] in onboarded },
                isTourActive: { [unowned self] in tour }, isAlwaysOn: { [unowned self] in alwaysOn },
                isAgentBusy: { [unowned self] in busy }, isVoiceIdle: { [unowned self] in idle }, now: { [unowned self] in now }),
            log: { [unowned self] in lines.append($0) })

        init() {
            suite = "voicekit.tests.keeper.\(SessionKeeperTests.nextSuite % 4)"
            SessionKeeperTests.nextSuite += 1
            defaults = UserDefaults(suiteName: suite)!
            defaults.removePersistentDomain(forName: suite)
        }

        func usedVoice(daysAgo: Double) {
            preferences.noteSessionOpened(at: now.addingTimeInterval(-daysAgo * 86_400))
        }

        func cleanUp() {
            keeper.stop()
            defaults.removePersistentDomain(forName: suite)
        }
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }

    @Test func launchOpensTheSessionOnlyWithinSevenDaysOfUse() async {
        let fresh = Rig()
        defer { fresh.cleanUp() }
        fresh.keeper.launch()
        await settle()
        #expect(fresh.session.opens == 0)

        let old = Rig()
        defer { old.cleanUp() }
        old.usedVoice(daysAgo: 7.01)
        old.keeper.launch()
        await settle()
        #expect(old.session.opens == 0)

        let recent = Rig()
        defer { recent.cleanUp() }
        recent.usedVoice(daysAgo: 6.9)
        recent.keeper.launch()
        await settle()
        #expect(recent.session.opens == 1)
        #expect(recent.session.isOpen)
        #expect(recent.lines.contains("launch prewarm: warming a session before the first press"))
        #expect(recent.lines.contains("launch prewarm: session ready"))
        // Ready arms the five-minute idle timer, beside the 55 s keep-alive.
        #expect(recent.sleeper.pending.sorted() == [55, 300])
    }

    @Test func theGateNeedsSignInOnboardingNoTourAndNoAlwaysOn() async {
        for block in [\Rig.signedIn, \Rig.onboarded] {
            let rig = Rig()
            defer { rig.cleanUp() }
            rig.usedVoice(daysAgo: 1)
            rig[keyPath: block] = false
            rig.keeper.systemDidWake()
            await settle()
            #expect(rig.session.opens == 0)
        }
        for open in [\Rig.tour, \Rig.alwaysOn] {
            let rig = Rig()
            defer { rig.cleanUp() }
            rig.usedVoice(daysAgo: 1)
            rig[keyPath: open] = true
            rig.keeper.systemDidWake()
            await settle()
            #expect(rig.session.opens == 0)
        }
    }

    @Test func theTourOpensItWithoutTheGate() async {
        let rig = Rig()
        defer { rig.cleanUp() }
        rig.tour = true
        rig.keeper.tourPrewarm()
        await settle()
        #expect(rig.session.opens == 1)
    }

    @Test func aPressStampsTheDateAndOpensWhenNoneIsUp() async {
        let rig = Rig()
        defer { rig.cleanUp() }
        rig.keeper.pressBegan()
        await settle()
        #expect(rig.defaults.object(forKey: VoiceDefaultsKey.lastSessionOpenedAt) as? Date == rig.now)
        #expect(rig.session.opens == 1)
        rig.keeper.pressBegan()
        await settle()
        #expect(rig.session.opens == 1)
        // A typed turn moves the stamp too, and opens nothing.
        rig.now = rig.now.addingTimeInterval(60)
        rig.keeper.typedTurnStarted()
        #expect(rig.preferences.lastSessionOpenedAt == rig.now)
    }

    @Test func aDropRetriesAfter10_30_90And240SecondsThenStops() async {
        let rig = Rig()
        defer { rig.cleanUp() }
        rig.usedVoice(daysAgo: 1)
        rig.session.answers = [false, false, false, false]
        rig.keeper.transportDropped(reason: "connection lost")
        #expect(rig.lines.first == "transportDidFail: connection lost — tearing down")
        await settle()
        for delay in VoiceSessionKeeper.retryDelays {
            #expect(rig.sleeper.release(delay))
            await settle()
        }
        #expect(rig.session.opens == 4)
        #expect(!rig.keeper.isRetrying)
        #expect(rig.sleeper.pending.isEmpty)
        #expect(rig.lines.contains("retrying the warm session after the connection died, after waiting 240s)"))
    }

    @Test func aRetryStopsOnceTheSessionIsBack() async {
        let rig = Rig()
        defer { rig.cleanUp() }
        rig.usedVoice(daysAgo: 1)
        rig.session.answers = [false, true]
        rig.keeper.transportDropped(reason: "x")
        await settle()
        rig.sleeper.release(10)
        await settle()
        rig.sleeper.release(30)
        await settle()
        #expect(rig.session.opens == 2)
        #expect(rig.session.isOpen)
        #expect(!rig.keeper.isRetrying)
        #expect(rig.sleeper.pending == [300])
    }

    @Test func idleClosesAfterFiveMinutesOnlyWhenVoiceIsIdleAndNoAgentWorks() async {
        let rig = Rig()
        defer { rig.cleanUp() }
        rig.keeper.tourPrewarm()
        await settle()
        #expect(rig.sleeper.pending == [300])
        rig.busy = true
        rig.sleeper.release(300)
        await settle()
        #expect(rig.session.isOpen)
        #expect(rig.lines.contains("idle deadline hit but agent is busy — staying warm"))
        // The agent finishing while voice is idle starts the timer again.
        rig.keeper.agentBusyChanged(true)
        rig.busy = false
        rig.keeper.agentBusyChanged(false)
        await settle()
        #expect(rig.sleeper.pending == [300])
        rig.sleeper.release(300)
        await settle()
        #expect(!rig.session.isOpen)
        #expect(rig.lines.contains("idle for 300s — tearing down session to release mic"))
    }

    @Test func theMouthSessionWaitsTwentyMinutesAndAlwaysOnSkipsTheTimer() async {
        let mouth = Rig()
        defer { mouth.cleanUp() }
        mouth.session.isMouthSession = true
        mouth.keeper.tourPrewarm()
        await settle()
        #expect(mouth.sleeper.pending == [1200])

        let alwaysOn = Rig()
        defer { alwaysOn.cleanUp() }
        alwaysOn.keeper.tourPrewarm()
        alwaysOn.alwaysOn = true
        await settle()
        #expect(alwaysOn.sleeper.pending.isEmpty)
        #expect(alwaysOn.lines.contains("idle teardown skipped — always-on mode active"))
    }

    @Test func aPressHoldsTheTimerAndVoiceGoingIdleRestartsIt() async {
        let rig = Rig()
        defer { rig.cleanUp() }
        rig.keeper.tourPrewarm()
        await settle()
        rig.keeper.pressBegan()
        rig.idle = false
        #expect(!rig.keeper.isIdleTimerArmed)
        rig.idle = true
        rig.keeper.voiceBecameIdle()
        #expect(rig.keeper.isIdleTimerArmed)
    }

    @Test func theKeepAliveTicksEvery55SecondsWithinSevenDays() async {
        let rig = Rig()
        defer { rig.cleanUp() }
        rig.usedVoice(daysAgo: 1)
        rig.keeper.launch()
        await settle()
        rig.sleeper.release(55)
        await settle()
        #expect(rig.session.keepAlives == 1)
        rig.usedVoice(daysAgo: 8)
        rig.sleeper.release(55)
        await settle()
        #expect(rig.session.keepAlives == 1)
        #expect(VoiceSessionKeeper.keepAliveInterval == 55)
    }
}
