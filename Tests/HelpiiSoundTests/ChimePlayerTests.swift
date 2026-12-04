import AppKit
import Foundation
import Testing
@testable import HelpiiSound

@Suite("Chime player")
struct ChimePlayerTests {
    /// Leaves the rig with a warm-up old enough that a play needs no lead-in.
    private func warm(_ rig: ChimeRig) {
        rig.player.prepare(nil)
        rig.queue.advance(by: 1)
    }

    @Test("A cold entry A warms, primes, then plays after the 0.09 s base lead-in")
    func coldEntryA() throws {
        let rig = ChimeRig()
        rig.player.playThroughA(.textSend, volume: 0.35)
        rig.queue.drain()
        let warmup = try #require(rig.backend.warmupPlayers.first)
        #expect(warmup.volume == 0)
        #expect(warmup.isPlaying)
        let player = try #require(rig.chimePlayer(.textSend))
        #expect(player.playVolumes == [0])
        rig.queue.advance(by: 0.08)
        #expect(player.playVolumes == [0])
        rig.queue.advance(by: 0.02)
        #expect(player.playVolumes == [0, 0.35])
        #expect(player.isPlaying)
    }

    @Test("Bluetooth output waits 0.5 s")
    func bluetooth() throws {
        let rig = ChimeRig()
        rig.backend.isBluetooth = true
        rig.player.playThroughA(.textSend, volume: 0.5)
        rig.queue.advance(by: 0.49)
        let player = try #require(rig.chimePlayer(.textSend))
        #expect(player.playVolumes == [0])
        rig.queue.advance(by: 0.02)
        #expect(player.playVolumes == [0, 0.5])
    }

    @Test("A warm-up younger than the base waits only for the remainder")
    func youngWarmup() throws {
        let rig = ChimeRig()
        rig.backend.isBluetooth = true
        rig.player.prepare(nil)
        rig.queue.advance(by: 0.125)
        rig.player.playThroughA(.textSend, volume: 0.5)
        rig.queue.advance(by: 0.374)
        let player = try #require(rig.chimePlayer(.textSend))
        #expect(player.playVolumes == [0])
        rig.queue.advance(by: 0.002)
        #expect(player.playVolumes == [0, 0.5])
    }

    @Test("A warm entry A primes and plays now")
    func warmEntryA() throws {
        let rig = ChimeRig()
        warm(rig)
        rig.player.playThroughA(.textSend, volume: 0.2)
        rig.queue.drain()
        let player = try #require(rig.chimePlayer(.textSend))
        #expect(player.playVolumes == [0, 0.2])
        #expect(player.isPlaying)
    }

    @Test("A warm-up older than 3 s counts as cold again")
    func staleWarmup() throws {
        let rig = ChimeRig()
        rig.player.prepare(nil)
        rig.queue.advance(by: 3.01)
        rig.player.playThroughA(.textSend, volume: 0.2)
        rig.queue.drain()
        #expect(rig.chimePlayer(.textSend)?.playVolumes == [0])
        #expect(rig.backend.warmupPlayers.count == 2)
        #expect(!rig.backend.warmupPlayers[0].isPlaying)
        rig.queue.advance(by: 0.09)
        #expect(rig.chimePlayer(.textSend)?.playVolumes == [0, 0.2])
    }

    @Test("Entry B on a primed, warm chime plays now without priming again")
    func entryBWarmAndPrimed() throws {
        let rig = ChimeRig()
        rig.player.prepare(.textOpen)
        rig.queue.advance(by: 1)
        let player = try #require(rig.chimePlayer(.textOpen))
        player.calls = []
        rig.player.playThroughB(.textOpen, volume: 0.7)
        rig.queue.drain()
        #expect(player.calls == ["stop", "rewind", "volume 0.7", "prepare", "play"])
    }

    @Test("Entry B on an unprimed chime asks for the base lead-in even with a warm output")
    func entryBUnprimed() throws {
        let rig = ChimeRig()
        warm(rig)
        rig.player.playThroughB(.textOpen, volume: 0.7)
        rig.queue.drain()
        let player = try #require(rig.chimePlayer(.textOpen))
        #expect(player.playVolumes == [0])
        #expect(rig.backend.warmupPlayers.count == 2)
        rig.queue.advance(by: 0.09)
        #expect(player.playVolumes == [0, 0.7])
    }

    @Test("Entry A with the same warm output needs no lead-in, unlike B")
    func entryAIgnoresPriming() throws {
        let rig = ChimeRig()
        warm(rig)
        rig.player.playThroughA(.textOpen, volume: 0.7)
        rig.queue.drain()
        #expect(rig.chimePlayer(.textOpen)?.playVolumes == [0, 0.7])
    }

    @Test("Entry B's lead-in stops the active player first")
    func entryBStopsActive() throws {
        let rig = ChimeRig()
        warm(rig)
        rig.player.playThroughA(.textOpen, volume: 0.7)
        rig.queue.drain()
        rig.queue.advance(by: 5)
        let player = try #require(rig.chimePlayer(.textOpen))
        player.isPlaying = true
        player.calls = []
        // The warm-up is stale now, so B takes the lead-in path.
        rig.player.playThroughB(.textOpen, volume: 0.5)
        rig.queue.drain()
        #expect(player.calls.first == "stop")
        #expect(!player.isPlaying)
        #expect(rig.player.activeChimes.isEmpty)
        rig.queue.advance(by: 0.09)
        #expect(player.isPlaying)
        #expect(player.volume == 0.5)
    }

    @Test("A newer call cancels a play still in its lead-in")
    func generationCancels() throws {
        let rig = ChimeRig()
        rig.player.playThroughA(.textSend, volume: 0.2)
        rig.queue.advance(by: 0.05)
        rig.player.playThroughA(.textSend, volume: 0.6)
        rig.queue.advance(by: 1)
        let player = try #require(rig.chimePlayer(.textSend))
        #expect(player.playVolumes.filter { $0 != 0 } == [0.6])
    }

    @Test("Different chimes overlap")
    func overlap() throws {
        let rig = ChimeRig()
        warm(rig)
        rig.player.playThroughA(.textSend, volume: 0.2)
        rig.player.playThroughA(.textOpen, volume: 0.3)
        rig.queue.drain()
        #expect(rig.chimePlayer(.textSend)?.isPlaying == true)
        #expect(rig.chimePlayer(.textOpen)?.isPlaying == true)
        #expect(rig.player.activeChimes == [.textSend, .textOpen])
    }

    @Test("Re-triggering restarts the same player from the top at the new volume")
    func retrigger() throws {
        let rig = ChimeRig()
        warm(rig)
        rig.player.playThroughA(.textSend, volume: 0.2)
        rig.queue.drain()
        let player = try #require(rig.chimePlayer(.textSend))
        player.currentTime = 0.4
        player.calls = []
        rig.player.playThroughA(.textSend, volume: 0.9)
        rig.queue.drain()
        #expect(player.currentTime == 0)
        #expect(player.calls == ["stop", "rewind", "volume 0.9", "prepare", "stop", "play"])
        #expect(rig.backend.players.filter { $0.data == rig.backend.files["helpii-text-send.wav"] }.count == 1)
    }

    @Test("Volume is per call: the same chime takes each call's value")
    func perCallVolume() throws {
        let rig = ChimeRig()
        warm(rig)
        for volume: Float in [0.2, 0.35, 0.5, 0.7] {
            rig.player.playThroughA(.textSend, volume: volume)
            rig.queue.drain()
            #expect(rig.chimePlayer(.textSend)?.volume == volume)
        }
    }

    @Test("A trigger plays with its chime, volume and entry point")
    func playTrigger() throws {
        let rig = ChimeRig()
        warm(rig)
        rig.player.play(.dictationKeyPressed)
        rig.queue.drain()
        #expect(rig.chimePlayer(.textOpen)?.volume == 0.22)
        #expect(rig.chimePlayer(.textOpen)?.isPlaying == true)

        // Entry C holds its cue.
        rig.player.play(.pushToTalkStarted)
        rig.queue.drain()
        #expect(rig.chimePlayer(.textOpen)?.volume == 0.22)
        rig.player.microphoneDidStartRunning()
        rig.queue.drain()
        #expect(rig.chimePlayer(.textOpen)?.volume == 0.35)
    }

    @Test("Prime starts silent and stops 0.06 s later, rewound")
    func prime() throws {
        let rig = ChimeRig()
        rig.player.prepare(.hatching)
        rig.queue.drain()
        let player = try #require(rig.chimePlayer(.hatching))
        #expect(player.volume == 0)
        #expect(player.isPlaying)
        player.currentTime = 0.05
        rig.queue.advance(by: 0.059)
        #expect(player.isPlaying)
        rig.queue.advance(by: 0.002)
        #expect(!player.isPlaying)
        #expect(player.currentTime == 0)
    }

    @Test("Prime's order is stop, rewind, volume 0, prepare, play")
    func primeOrder() throws {
        let rig = ChimeRig()
        rig.player.prepare(.hatching)
        rig.queue.drain()
        let player = try #require(rig.chimePlayer(.hatching))
        // The first "prepare" belongs to making the prepared player.
        #expect(player.calls == ["prepare", "stop", "rewind", "volume 0.0", "prepare", "play"])
    }

    @Test("A prime that cannot play leaves the chime unprimed")
    func primeFailure() throws {
        let rig = ChimeRig()
        rig.backend.playSucceeds = false
        rig.player.prepare(.textOpen)
        rig.queue.drain()
        rig.backend.playSucceeds = true
        let player = try #require(rig.chimePlayer(.textOpen))
        player.playSucceeds = true
        warm(rig)
        rig.player.playThroughB(.textOpen, volume: 0.7)
        rig.queue.drain()
        // Unprimed, so B still asks for the lead-in despite the warm output.
        #expect(player.volume == 0)
        rig.queue.advance(by: 0.09)
        #expect(player.volume == 0.7)
    }

    @Test("A real play counts as primed")
    func playPrimes() throws {
        let rig = ChimeRig()
        rig.rendering.value = true
        rig.player.playThroughB(.textOpen, volume: 0.7)
        rig.queue.drain()
        rig.rendering.value = false
        warm(rig)
        rig.player.playThroughB(.textOpen, volume: 0.5)
        rig.queue.drain()
        #expect(rig.chimePlayer(.textOpen)?.playVolumes == [0.7, 0.5])
    }

    @Test("The prime's stop leaves a player that has since gone real alone")
    func primeStopSparesRealPlay() throws {
        let rig = ChimeRig()
        warm(rig)
        rig.player.playThroughA(.hatching, volume: 0.85)
        rig.queue.advance(by: 0.5)
        let player = try #require(rig.chimePlayer(.hatching))
        #expect(player.isPlaying)
        #expect(player.volume == 0.85)
    }

    @Test("A chime primes only once")
    func primeOnce() throws {
        let rig = ChimeRig()
        rig.player.prepare(.hatching)
        rig.queue.advance(by: 1)
        rig.player.prepare(.hatching)
        rig.queue.advance(by: 1)
        #expect(rig.chimePlayer(.hatching)?.playVolumes == [0])
    }

    @Test("A play that fails is not left active and is logged")
    func playFailure() throws {
        let rig = ChimeRig()
        rig.backend.playSucceeds = false
        // The warm-up fails too, so its time clears and every play takes the base lead-in.
        rig.player.playThroughB(.textSend, volume: 0.7)
        rig.queue.advance(by: 0.5)
        #expect(rig.player.activeChimes.isEmpty)
        #expect(rig.logs.lines.contains { $0.contains("helpii-text-send") && $0.contains("failed") })
    }

    @Test("Cleanup runs max(0.5, duration + 0.25) after a play and forgets a player that stopped")
    func cleanup() throws {
        let rig = ChimeRig()
        rig.backend.chimeDuration = 1
        warm(rig)
        rig.player.playThroughA(.textSend, volume: 0.2)
        rig.queue.drain()
        let player = try #require(rig.chimePlayer(.textSend))
        player.isPlaying = false
        #expect(rig.player.activeChimes == [.textSend])
        rig.queue.advance(by: 1.24)
        #expect(rig.player.activeChimes == [.textSend])
        rig.queue.advance(by: 0.02)
        #expect(rig.player.activeChimes.isEmpty)
    }

    @Test("Cleanup keeps a player that is still playing")
    func cleanupWhilePlaying() throws {
        let rig = ChimeRig()
        warm(rig)
        rig.player.playThroughA(.textSend, volume: 0.2)
        rig.queue.advance(by: 5)
        #expect(rig.player.activeChimes == [.textSend])
    }

    @Test("Cleanup delay has a floor of 0.5 s")
    func cleanupFloor() {
        #expect(ChimePlayer.cleanupDelay(duration: 0.1) == 0.5)
        #expect(ChimePlayer.cleanupDelay(duration: 0.25) == 0.5)
        #expect(ChimePlayer.cleanupDelay(duration: 1) == 1.25)
    }

    @Test("Missing files fall back along the map", arguments: [
        (Chime.integrationPop, "skill-up.wav"),
        (.helpiiReveal, "skill-up.wav"),
    ])
    func fallbackPlays(chime: Chime, fileName: String) throws {
        let rig = ChimeRig()
        warm(rig)
        rig.player.playThroughA(chime, volume: 0.3)
        rig.queue.drain()
        let player = try #require(rig.backend.players.first { $0.data == rig.backend.files[fileName] })
        #expect(player.volume == 0.3)
        #expect(rig.logs.lines.contains { $0.contains(chime.fileName) && $0.contains(fileName.dropLast(4)) })
    }

    @Test("homeReveal falls back to hatching only if its file is gone")
    func homeRevealFallback() throws {
        var files = allChimeFiles()
        let present = ChimeRig(files: files)
        warm(present)
        present.player.playThroughA(.homeReveal, volume: 0.7)
        present.queue.drain()
        #expect(present.chimePlayer(.homeReveal)?.volume == 0.7)

        files["home-reveal.wav"] = nil
        let absent = ChimeRig(files: files)
        warm(absent)
        absent.player.playThroughA(.homeReveal, volume: 0.7)
        absent.queue.drain()
        #expect(absent.chimePlayer(.hatching)?.volume == 0.7)
    }

    @Test("A missing file with no fallback logs and plays nothing")
    func notFound() {
        var files = allChimeFiles()
        files["agent-close.wav"] = nil
        let rig = ChimeRig(files: files)
        warm(rig)
        rig.player.playThroughA(.agentClose, volume: 0.35)
        rig.queue.drain()
        #expect(Set(rig.logs.lines) == ["agent-close.wav not found in bundle"])
        #expect(rig.player.activeChimes.isEmpty)
    }

    @Test("Mic cue plays through A when the microphone runs")
    func cueFlushedByMicrophone() throws {
        let rig = ChimeRig()
        warm(rig)
        rig.player.requestMicrophoneStartCue(.textOpen, volume: 0.35)
        rig.queue.drain()
        #expect(rig.chimePlayer(.textOpen) == nil)
        rig.clock.now += 0.125
        rig.player.microphoneDidStartRunning()
        rig.queue.drain()
        #expect(rig.chimePlayer(.textOpen)?.volume == 0.35)
        #expect(rig.logs.lines.first?.contains("after 125ms (mic running)") == true)
    }

    @Test("Mic cue flushes itself after 0.25 s")
    func cueFlushedByTimeout() throws {
        let rig = ChimeRig()
        warm(rig)
        rig.player.requestMicrophoneStartCue(.textOpen, volume: 0.35)
        rig.queue.advance(by: 0.249)
        #expect(rig.chimePlayer(.textOpen) == nil)
        rig.queue.advance(by: 0.002)
        #expect(rig.chimePlayer(.textOpen)?.volume == 0.35)
        #expect(rig.logs.lines.first?.contains("(mic not running yet)") == true)
    }

    @Test("A newer cue replaces an older one, and the older timer does nothing")
    func cueReplaced() {
        let rig = ChimeRig()
        warm(rig)
        rig.player.requestMicrophoneStartCue(.textOpen, volume: 0.35)
        rig.queue.advance(by: 0.2)
        rig.player.requestMicrophoneStartCue(.textSend, volume: 0.5)
        rig.queue.advance(by: 0.1)
        #expect(rig.chimePlayer(.textOpen) == nil)
        #expect(rig.chimePlayer(.textSend) == nil)
        rig.queue.advance(by: 0.2)
        #expect(rig.chimePlayer(.textOpen) == nil)
        #expect(rig.chimePlayer(.textSend)?.volume == 0.5)
    }

    @Test("A flushed cue's timer does nothing, and no cue means no sound")
    func cueOnce() {
        let rig = ChimeRig()
        warm(rig)
        rig.player.microphoneDidStartRunning()
        rig.queue.drain()
        #expect(rig.backend.players.count == 1)

        rig.player.requestMicrophoneStartCue(.textOpen, volume: 0.35)
        rig.player.microphoneDidStartRunning()
        rig.queue.advance(by: 1)
        #expect(rig.logs.lines.count == 1)
        #expect(rig.chimePlayer(.textOpen)?.playVolumes == [0, 0.35])
    }

    @Test("Entry D wakes a cold output and primes the chime, or just wakes")
    func entryDCold() throws {
        let rig = ChimeRig()
        rig.player.prepare(nil)
        rig.queue.drain()
        #expect(rig.backend.warmupPlayers.count == 1)
        #expect(rig.backend.players.count == 1)

        let primed = ChimeRig()
        primed.player.prepare(.skillUp)
        primed.queue.drain()
        #expect(primed.backend.warmupPlayers.count == 1)
        #expect(primed.chimePlayer(.skillUp)?.playVolumes == [0])
    }

    @Test("Entry D leaves a warm output alone")
    func entryDWarm() {
        let rig = ChimeRig()
        warm(rig)
        rig.player.prepare(nil)
        rig.queue.drain()
        #expect(rig.backend.warmupPlayers.count == 1)
    }

    @Test("Warm-up plays silently once, is skipped while young and playing, and clears itself when done")
    func warmup() throws {
        let rig = ChimeRig()
        rig.player.prepare(nil)
        rig.queue.drain()
        let first = try #require(rig.backend.warmupPlayers.first)
        #expect(first.calls == ["volume 0.0", "prepare", "play"])
        #expect(first.duration == 0.75)

        // Younger than the base and still playing: no second player.
        rig.queue.advance(by: 0.05)
        rig.player.playThroughA(.textSend, volume: 0.2)
        rig.queue.drain()
        #expect(rig.backend.warmupPlayers.count == 1)

        // One second after the start, a finished warm-up player is let go.
        first.isPlaying = false
        rig.queue.advance(by: 1)
        #expect(rig.player.hasWarmupPlayer == false)
    }

    @Test("A warm-up that cannot play leaves no record, so the next play stays cold")
    func warmupFailure() {
        let rig = ChimeRig()
        rig.backend.playSucceeds = false
        rig.player.prepare(nil)
        rig.queue.drain()
        #expect(rig.player.hasWarmupPlayer == false)
        // A second later a recorded warm-up would count as fresh and a play would be immediate.
        rig.queue.advance(by: 1)
        rig.backend.playSucceeds = true
        rig.player.playThroughA(.textSend, volume: 0.2)
        rig.queue.drain()
        #expect(rig.chimePlayer(.textSend)?.playVolumes == [0])
        rig.queue.advance(by: 0.09)
        #expect(rig.chimePlayer(.textSend)?.playVolumes == [0, 0.2])
    }

    @Test("Device already rendering: no warm-up, no lead-in")
    func alreadyRendering() {
        let rig = ChimeRig()
        rig.rendering.value = true
        rig.player.playThroughB(.textOpen, volume: 0.7)
        rig.queue.drain()
        #expect(rig.backend.warmupPlayers.isEmpty)
        #expect(rig.chimePlayer(.textOpen)?.playVolumes == [0.7])
    }

    @Test("By default the output never counts as already rendering")
    func renderingDefault() {
        let clock = ManualSoundClock()
        let queue = ManualSoundTaskQueue(clock: clock)
        let backend = FakeChimeBackend(files: allChimeFiles())
        let player = ChimePlayer(backend: backend, clock: clock, queue: queue, log: { _ in })
        player.playThroughA(.textOpen, volume: 0.7)
        queue.drain()
        #expect(backend.warmupPlayers.count == 1)
    }

    @Test("Launch prepares once: output first, then every chime that has data")
    func launch() {
        let rig = ChimeRig()
        rig.player.prepareAtLaunch()
        rig.queue.drain()
        #expect(rig.backend.players.first?.data == ChimeSilence.warmupWAV)
        #expect(rig.backend.players.count == 1 + Chime.allCases.count)
        #expect(rig.backend.players.dropFirst().allSatisfy { $0.playVolumes == [0] })
        // Once only, even when the output has gone cold and priming was forgotten.
        rig.queue.advance(by: 5)
        rig.player.reset()
        rig.player.prepareAtLaunch()
        rig.queue.drain()
        #expect(rig.backend.players.count == 1 + Chime.allCases.count)
    }

    @Test("Launch skips the warm-up on an output already rendering")
    func launchWhileRendering() {
        let rig = ChimeRig()
        rig.rendering.value = true
        rig.player.prepareAtLaunch()
        rig.queue.drain()
        #expect(rig.backend.warmupPlayers.isEmpty)
        #expect(rig.backend.players.count == Chime.allCases.count)
    }

    @Test("Stopping one chime cancels its pending play and silences it")
    func stopOne() throws {
        let rig = ChimeRig()
        rig.player.playThroughA(.hatching, volume: 0.85)
        rig.queue.advance(by: 0.01)
        let player = try #require(rig.chimePlayer(.hatching))
        player.currentTime = 0.3
        rig.player.stop(.hatching)
        rig.queue.advance(by: 1)
        #expect(player.playVolumes == [0])
        #expect(!player.isPlaying)
        #expect(player.currentTime == 0)
        #expect(rig.player.activeChimes.isEmpty)
    }

    @Test("Reset stops everything, forgets priming and warmth, and cancels pending plays")
    func reset() throws {
        let rig = ChimeRig()
        warm(rig)
        rig.player.playThroughA(.textSend, volume: 0.2)
        rig.player.prepare(.hatching)
        rig.queue.drain()
        let sendPlayer = try #require(rig.chimePlayer(.textSend))
        let warmupPlayer = try #require(rig.backend.warmupPlayers.first)
        rig.player.reset()
        rig.queue.drain()
        #expect(!sendPlayer.isPlaying)
        #expect(!warmupPlayer.isPlaying)
        #expect(rig.player.activeChimes.isEmpty)
        #expect(rig.player.hasWarmupPlayer == false)

        // Cold again: a new warm-up and a new player, primed from scratch.
        let warmups = rig.backend.warmupPlayers.count
        rig.player.playThroughA(.textSend, volume: 0.6)
        rig.player.reset()
        rig.queue.advance(by: 1)
        #expect(rig.backend.warmupPlayers.count == warmups + 1)
        let replacements = rig.backend.players.filter { $0.data == rig.backend.files["helpii-text-send.wav"] }
        #expect(replacements.count == 2)
        #expect(replacements[1].playVolumes == [0])
    }

    @Test("Will-sleep and did-wake both reset")
    func sleepWake() throws {
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification] {
            let rig = ChimeRig()
            warm(rig)
            rig.player.playThroughA(.textSend, volume: 0.2)
            rig.queue.drain()
            let center = NotificationCenter()
            let observer = ChimeSleepWakeObserver(player: rig.player, center: center)
            center.post(name: name, object: nil)
            rig.queue.drain()
            #expect(rig.player.activeChimes.isEmpty)
            withExtendedLifetime(observer) {}
        }
    }
}
