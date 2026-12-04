import Foundation
import CoreGraphics
import Testing
@testable import SystemContext

@Suite struct GuideGeometryTests {
    let w: CGFloat = 900, h: CGFloat = 800
    func button(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(x: x, y: y, width: 20, height: 20) }

    @Test func labelPicksLastRowAboveIt() {
        let buttons = [button(200, 200), button(225, 200), button(200, 400), button(225, 400)]
        let label = CGRect(x: 200, y: 450, width: 200, height: 20)
        let result = ScreenRecordingGuideGeometry.boundary(width: w, height: h, buttons: buttons, checkboxes: [], labels: [label])
        #expect(result == .init(topOffset: 428, dropTargetOffset: 376))
    }

    @Test func labelTooFarFallsBackToLabelOffset() {
        let buttons = [button(200, 200), button(225, 200)]
        let label = CGRect(x: 200, y: 500, width: 200, height: 20)
        let result = ScreenRecordingGuideGeometry.boundary(width: w, height: h, buttons: buttons, checkboxes: [], labels: [label])
        #expect(result == .init(topOffset: 488, dropTargetOffset: 440))
    }

    @Test func twoRowRuleNeedsCheckboxes() {
        let buttons = [button(200, 300), button(225, 300), button(205, 500), button(230, 500)]
        let boxes = [CGRect(x: 200, y: 200, width: 10, height: 10), CGRect(x: 200, y: 400, width: 10, height: 10)]
        let ok = ScreenRecordingGuideGeometry.boundary(width: w, height: h, buttons: buttons, checkboxes: boxes, labels: [])
        #expect(ok == .init(topOffset: 328, dropTargetOffset: 276))
        #expect(ScreenRecordingGuideGeometry.boundary(width: w, height: h, buttons: buttons, checkboxes: [boxes[0]], labels: []) == nil)
        let misaligned = [button(200, 300), button(225, 300), button(300, 500), button(325, 500)]
        #expect(ScreenRecordingGuideGeometry.boundary(width: w, height: h, buttons: misaligned, checkboxes: boxes, labels: []) == nil)
    }

    @Test func candidateFilters() {
        // Too large, outside content, or too far apart never form rows.
        let tooBig = [CGRect(x: 200, y: 300, width: 46, height: 20), CGRect(x: 250, y: 300, width: 46, height: 20)]
        let sidebar = [button(100, 300), button(125, 300)]
        let farApart = [button(200, 300), button(260, 300)]
        let tooClose = [button(200, 300), button(211, 300)]
        for set in [tooBig, sidebar, farApart, tooClose] {
            #expect(ScreenRecordingGuideGeometry.boundary(width: w, height: h, buttons: set + [button(200, 500), button(225, 500)], checkboxes: [], labels: []) == nil)
        }
    }

    @Test func duplicateRowsCollapse() {
        // Three buttons in a row make overlapping pairs: still one row by the 5 pt rule.
        let buttons = [button(200, 300), button(225, 300), button(250, 300)]
        let label = CGRect(x: 200, y: 350, width: 100, height: 10)
        let result = ScreenRecordingGuideGeometry.boundary(width: w, height: h, buttons: buttons, checkboxes: [], labels: [label])
        #expect(result?.topOffset == 328)
    }

    @Test func verticalBounds() {
        let highLabel = CGRect(x: 200, y: 131, width: 100, height: 10)
        #expect(ScreenRecordingGuideGeometry.boundary(width: w, height: h, buttons: [], checkboxes: [], labels: [highLabel]) == nil, "top 119 under 120")
        let okLabel = CGRect(x: 200, y: 132, width: 100, height: 10)
        #expect(ScreenRecordingGuideGeometry.boundary(width: w, height: h, buttons: [], checkboxes: [], labels: [okLabel])?.topOffset == 120)
        let lowLabel = CGRect(x: 200, y: 689, width: 100, height: 10)
        #expect(ScreenRecordingGuideGeometry.boundary(width: w, height: h, buttons: [], checkboxes: [], labels: [lowLabel]) == nil, "677 + 112 > 788")
        let lastLabel = CGRect(x: 200, y: 688, width: 100, height: 10)
        #expect(ScreenRecordingGuideGeometry.boundary(width: w, height: h, buttons: [], checkboxes: [], labels: [lastLabel])?.topOffset == 676)
    }

    @Test func panelOrigin() {
        let f = CGRect(x: 100, y: 100, width: 900, height: 700)
        let v = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        let size = CGSize(width: 400, height: 112)
        let noBoundary = ScreenRecordingGuideGeometry.panelOrigin(windowFrame: f, visibleFrame: v, panelSize: size, boundary: nil)
        #expect(noBoundary == CGPoint(x: 100 + 170 + 165 - 8, y: 114))
        let bounded = ScreenRecordingGuideGeometry.panelOrigin(windowFrame: f, visibleFrame: v, panelSize: size, boundary: .init(topOffset: 300, dropTargetOffset: 250))
        #expect(bounded.y == CGFloat(388))
        let clamp = ScreenRecordingGuideGeometry.panelOrigin(windowFrame: CGRect(x: 1400, y: -50, width: 300, height: 100), visibleFrame: v, panelSize: size, boundary: nil)
        #expect(clamp == CGPoint(x: 1600 - 400 - 12, y: 12))
    }

    @Test func dragTargets() {
        let p = CGRect(x: 300, y: 200, width: 400, height: 100)
        let f = CGRect(x: 100, y: 100, width: 900, height: 700)
        #expect(ScreenRecordingGuideGeometry.dragTarget(panel: p, windowFrame: f, style: .dragToAllow, boundary: .init(topOffset: 1, dropTargetOffset: 250)) == CGPoint(x: 500, y: 550))
        #expect(ScreenRecordingGuideGeometry.dragTarget(panel: p, windowFrame: f, style: .callout, boundary: nil) == CGPoint(x: 418, y: 470))
        #expect(ScreenRecordingGuideGeometry.dragTarget(panel: p, windowFrame: f, style: .dragToAllow, boundary: nil) == CGPoint(x: 500, y: 508))
    }
}

private struct GNode: GuideAXNode {
    var role: String?
    var frame: CGRect?
    var textValue: String?
    var textTitle: String?
    var children: [GuideAXNode] = []
}

@Suite struct GuideProberTests {
    let frame = CGRect(x: 100, y: 100, width: 900, height: 800)

    @Test func windowMatchToleranceIsUnderFour() {
        let close = GNode(frame: CGRect(x: 103, y: 100, width: 900, height: 800))
        let off = GNode(frame: CGRect(x: 104, y: 100, width: 900, height: 800))
        #expect(ScreenRecordingGuideProber.matchingWindow([off, close], frame: frame)?.frame == close.frame)
        #expect(ScreenRecordingGuideProber.matchingWindow([off], frame: frame) == nil)
    }

    @Test func walkOffsetsByWindowAndReadsLabel() {
        let label = GNode(role: "AXStaticText", frame: CGRect(x: 300, y: 550, width: 200, height: 20), textValue: nil, textTitle: "  System Audio Recording Only\n")
        let plus = GNode(role: "AXButton", frame: CGRect(x: 300, y: 500, width: 20, height: 20))
        let minus = GNode(role: "AXButton", frame: CGRect(x: 325, y: 500, width: 20, height: 20))
        let window = GNode(frame: frame, children: [GNode(role: "AXGroup", children: [plus, minus]), label])
        // Window-local: row maxY 420, label minY 450.
        let result = ScreenRecordingGuideProber.walk(window: window, uptime: { 0 })
        #expect(result == .init(topOffset: 428, dropTargetOffset: 376))
    }

    @Test func budgetDeadlineAndCancelReturnNil() {
        let label = GNode(role: "AXStaticText", frame: CGRect(x: 300, y: 550, width: 200, height: 20), textValue: "system audio recording only")
        func wide(_ count: Int) -> GNode { GNode(frame: frame, children: Array(repeating: GNode(role: "AXGroup") as GuideAXNode, count: count) + [label]) }
        #expect(ScreenRecordingGuideProber.walk(window: wide(898), uptime: { 0 }) != nil, "900 nodes in all are allowed")
        #expect(ScreenRecordingGuideProber.walk(window: wide(899), uptime: { 0 }) == nil)
        var t = 0.0
        #expect(ScreenRecordingGuideProber.walk(window: wide(3), uptime: { t += 0.5; return t }) == nil)
        #expect(ScreenRecordingGuideProber.walk(window: wide(3), isCancelled: { true }, uptime: { 0 }) == nil)
    }

    @Test func depthLimitSkips() {
        func nested(_ depth: Int, leaf: GNode) -> GNode { depth == 0 ? leaf : GNode(role: "AXGroup", children: [nested(depth - 1, leaf: leaf)]) }
        let label = GNode(role: "AXStaticText", frame: CGRect(x: 300, y: 550, width: 200, height: 20), textValue: "system audio recording only")
        #expect(ScreenRecordingGuideProber.walk(window: GNode(frame: frame, children: [nested(24, leaf: label)]), uptime: { 0 }) != nil, "leaf at depth 25")
        #expect(ScreenRecordingGuideProber.walk(window: GNode(frame: frame, children: [nested(25, leaf: label)]), uptime: { 0 }) == nil, "leaf at depth 26")
    }
}

final class CountingProber: GuideProbing, @unchecked Sendable {
    var result: ScreenRecordingGuideBoundary?
    var calls = 0
    init(_ result: ScreenRecordingGuideBoundary?) { self.result = result }
    func probe(windowFrame: CGRect, pid: Int32) async -> ScreenRecordingGuideBoundary? {
        calls += 1
        return result
    }
}

@MainActor
@Suite struct GuideTrackerTests {
    let key = ScreenRecordingGuideBoundaryTracker.Key(pid: 1, windowID: 2, size: CGSize(width: 900, height: 700))
    let boundary = ScreenRecordingGuideBoundary(topOffset: 200, dropTargetOffset: 150)

    @Test func probeFreshnessAndInterval() async {
        let clock = ManualClock(auto: true)
        let prober = CountingProber(boundary)
        let tracker = ScreenRecordingGuideBoundaryTracker(prober: prober, clock: clock)
        #expect(!tracker.isAwaitingFirstProbe(key: key))
        tracker.update(key: key, frame: .zero)
        #expect(tracker.isAwaitingFirstProbe(key: key))
        await eventually { tracker.task == nil }
        #expect(!tracker.isAwaitingFirstProbe(key: key))
        #expect(tracker.boundary(for: key) == boundary)

        clock.setUptime(1000.74)
        tracker.update(key: key, frame: .zero)
        #expect(tracker.task == nil, "under 0.75 s: no probe")
        clock.setUptime(1000.75)
        tracker.update(key: key, frame: .zero)
        await eventually { tracker.task == nil }
        #expect(prober.calls == 2)

        clock.setUptime(1000.75 + 2.99)
        #expect(tracker.boundary(for: key) == boundary)
        clock.setUptime(1000.75 + 3.0)
        #expect(tracker.boundary(for: key) == nil, "stale at 3.0 s")
    }

    @Test func keyChangeResets() async {
        let clock = ManualClock(auto: true)
        let tracker = ScreenRecordingGuideBoundaryTracker(prober: CountingProber(boundary), clock: clock)
        tracker.update(key: key, frame: .zero)
        await eventually { tracker.task == nil }
        var other = key
        other.size.width = 901
        #expect(tracker.boundary(for: other) == nil)
        tracker.reset()
        #expect(tracker.boundary(for: key) == nil)
    }
}

class FakeAudio: AudioOutputHardware {
    var device: UInt32 = 3
    var mute: [UInt32: Bool] = [0: false]
    var volume: [UInt32: Float] = [0: 0.5]
    var muteWritable = true
    var unsettableVolume: Set<UInt32> = []
    var volumeWriteFails: Set<UInt32> = []
    var keys: [MuteKeyEvent] = []
    var volumeWrites: [(UInt32, Float)] = []
    func defaultOutputDevice() -> UInt32 { device }
    func hasMute(device: UInt32, element: UInt32) -> Bool { mute[element] != nil }
    func readMute(device: UInt32, element: UInt32) -> Bool? { mute[element] }
    func writeMute(device: UInt32, element: UInt32, muted: Bool) -> Bool {
        guard muteWritable, mute[element] != nil else { return false }
        mute[element] = muted
        return true
    }
    func readVolume(device: UInt32, element: UInt32) -> Float? { volume[element] }
    func isVolumeSettable(device: UInt32, element: UInt32) -> Bool { !unsettableVolume.contains(element) }
    func writeVolume(device: UInt32, element: UInt32, value: Float) -> Bool {
        volumeWrites.append((element, value))
        if volumeWriteFails.contains(element) { return false }
        volume[element] = value
        return true
    }
    func postMuteKey(_ event: MuteKeyEvent) { keys.append(event) }
}

@Suite struct AudioVolumeTests {
    @Test func muteAndVolumeFallbackToChannels() {
        let hw = FakeAudio()
        let v = SystemAudioOutputVolume(hardware: hw)
        hw.mute = [1: true, 2: false]
        #expect(v.isMuted(device: 3) == false, "all channels must be muted")
        hw.mute = [1: true, 2: true]
        #expect(v.isMuted(device: 3) == true)
        hw.mute = [:]
        #expect(v.isMuted(device: 3) == nil)
        hw.volume = [1: 0.2, 2: 0.7]
        #expect(v.volume(device: 3) == 0.7)
    }

    @Test func silenceKinds() {
        let hw = FakeAudio()
        let v = SystemAudioOutputVolume(hardware: hw)
        #expect(v.silenceKind() == nil)
        hw.volume = [0: 0.0005]
        #expect(v.silenceKind() == .zeroVolume)
        hw.volume = [0: 0.0006]
        #expect(v.silenceKind() == nil)
        hw.mute = [0: true]
        #expect(v.silenceKind() == .muted)
        hw.mute = [0: false]
        hw.volume = [:]
        #expect(v.silenceKind() == nil)
        hw.device = 0
        hw.mute = [0: true]
        #expect(v.silenceKind() == nil, "no device")
        #expect(v.boundedSilenceKind() == nil)
    }

    @Test func boundedTimesOutToNil() {
        final class SlowAudio: FakeAudio {
            override func defaultOutputDevice() -> UInt32 { Thread.sleep(forTimeInterval: 0.4); return 3 }
        }
        let hw = SlowAudio()
        hw.mute = [0: true]
        #expect(SystemAudioOutputVolume(hardware: hw).boundedSilenceKind(timeout: 0.02) == nil)
    }

    @Test func muteKeyEvent() {
        let down = MuteKeyEvent(isDown: true), up = MuteKeyEvent(isDown: false)
        #expect(down.modifierFlags == 0xa00 && up.modifierFlags == 0xb00)
        #expect(down.data1 == (7 << 16 | 0xa << 8))
        #expect(up.data1 == (7 << 16 | 0xb << 8))
        #expect(down.data2 == -1)
    }

    @Test func unmuteLadder() {
        let hw = FakeAudio()
        let v = SystemAudioOutputVolume(hardware: hw)
        hw.mute = [0: true]
        v.unmute(device: 3)
        #expect(hw.mute[0] == false && hw.keys.isEmpty && hw.volumeWrites.isEmpty, "property write took")

        final class NudgeAudio: FakeAudio {
            override func writeVolume(device: UInt32, element: UInt32, value: Float) -> Bool {
                mute[0] = false
                return super.writeVolume(device: device, element: element, value: value)
            }
        }
        let nudge = NudgeAudio()
        nudge.muteWritable = false
        nudge.mute = [0: true]
        SystemAudioOutputVolume(hardware: nudge).unmute(device: 3)
        #expect(nudge.volumeWrites.first?.1 == 0.5, "same value rewritten")
        #expect(nudge.keys.isEmpty)

        let stuck = FakeAudio()
        stuck.muteWritable = false
        stuck.mute = [0: true]
        SystemAudioOutputVolume(hardware: stuck).unmute(device: 3)
        #expect(stuck.keys == [MuteKeyEvent(isDown: true), MuteKeyEvent(isDown: false)])
    }

    @Test func volumeWriteRule() {
        let hw = FakeAudio()
        let v = SystemAudioOutputVolume(hardware: hw)
        #expect(v.writeVolume(device: 3, value: 0.3))
        #expect(hw.volumeWrites.map(\.0) == [0], "element 0 success returns at once")
        hw.volumeWrites = []
        hw.unsettableVolume = [0]
        hw.volumeWriteFails = [1]
        #expect(v.writeVolume(device: 3, value: 0.3))
        #expect(hw.volumeWrites.map(\.0) == [1, 2])
        hw.volumeWriteFails = [1, 2]
        #expect(!v.writeVolume(device: 3, value: 0.3))
    }

    @Test func restoreAudible() {
        let hw = FakeAudio()
        let v = SystemAudioOutputVolume(hardware: hw)
        #expect(!v.restoreAudible(), "already audible")
        hw.volume = [0: 0]
        hw.volumeWrites = []
        #expect(v.restoreAudible())
        #expect(hw.volumeWrites.first?.1 == 0.5)
        hw.mute = [0: true]
        hw.volume = [0: 0.4]
        hw.volumeWrites = []
        #expect(v.restoreAudible())
        #expect(hw.volumeWrites.isEmpty && hw.mute[0] == false)
        hw.volume = [0: 0]
        hw.volumeWrites = []
        _ = v.restoreAudible(minVolume: 3)
        #expect(hw.volumeWrites.first?.1 == 1, "clamped")
        hw.device = 0
        #expect(!v.restoreAudible())
    }
}

final class FakeScheduler: MainScheduling {
    var works: [(Double, @MainActor () -> Void)] = []
    var cancelled = 0
    func schedule(after seconds: Double, _ work: @escaping @MainActor () -> Void) -> ScheduledWork {
        works.append((seconds, work))
        return ScheduledWork { [weak self] in self?.cancelled += 1 }
    }
}

final class FakeMicBackend: MicrophoneTestBackend {
    var authorization = MicrophoneAuthorization.authorized
    var grant: Bool?
    var started = 0, stopped = 0
    var failure: Error?
    func requestAccess(_ completion: @escaping @MainActor (Bool) -> Void) {
        if let grant { MainActor.assumeIsolated { completion(grant) } }
    }
    func startCapture(onLevel: @escaping @Sendable (CGFloat) -> Void, onFailure: @escaping @MainActor (Error) -> Void) {
        started += 1
        if let failure { MainActor.assumeIsolated { onFailure(failure) } }
    }
    func stopCapture() { stopped += 1 }
}

@MainActor
@Suite struct MicrophoneTests {
    func make(_ b: FakeMicBackend, clock: ManualClock = ManualClock(auto: true)) -> (MicrophoneTestController, FakeScheduler, ManualClock) {
        let s = FakeScheduler()
        return (MicrophoneTestController(backend: b, scheduler: s, clock: clock), s, clock)
    }

    @Test func meterLevel() {
        #expect(MicrophoneMeter.level(samples: []) == nil)
        #expect(abs(MicrophoneMeter.level(samples: [0.05, -0.05])! - 0.51) < 1e-6)
        #expect(MicrophoneMeter.level(samples: [1]) == 1)
    }

    @Test func idleCopy() {
        let (c, _, _) = make(FakeMicBackend())
        #expect(c.statusText == "Tap to test selected input" && c.statusColor == .secondary)
        #expect(MicrophoneTestStatusColor.secondary.rawValue == "#9093A0")
        #expect(MicrophoneTestStatusColor.accent.rawValue == "#2563eb")
        #expect(MicrophoneTestStatusColor.warning.rawValue == "#FFB224")
    }

    @Test func permissionPaths() {
        let denied = FakeMicBackend()
        denied.authorization = .other
        let (c, _, _) = make(denied)
        c.start()
        #expect(!c.isTesting && c.statusText == "Mic access is turned off" && c.statusColor == .warning)

        let asking = FakeMicBackend()
        asking.authorization = .notDetermined
        let (w, _, _) = make(asking)
        w.start()
        #expect(w.statusText == "Waiting for mic access" && !w.isTesting)

        asking.grant = true
        let (g, _, _) = make(asking)
        g.start()
        #expect(g.isTesting && g.statusText == "Listening..." && asking.started == 1)
    }

    @Test func noSignalAfterTwoPointTwoAndKeepsRunning() {
        let b = FakeMicBackend()
        let (c, s, _) = make(b)
        c.start()
        #expect(s.works.first?.0 == 2.2)
        s.works[0].1()
        #expect(c.statusText == "HeyHelpii can't hear you. Try different microphone." && c.statusColor == .warning)
        #expect(c.isTesting)
    }

    @Test func heardUsesDecayedValueAndBlocksNoSignal() {
        let clock = ManualClock(auto: false)
        let (c, s, _) = make(FakeMicBackend(), clock: clock)
        c.start()
        c.receive(level: 0.044)
        #expect(c.statusText == "Listening...")
        clock.advance(by: 0.07)
        c.receive(level: 0.2)
        #expect(c.statusText == "Receiving audio" && c.statusColor == .accent)
        clock.advance(by: 0.07)
        c.receive(level: 0)
        #expect(abs(c.inputLevel - 0.136) < 1e-9, "0.2 × 0.68")
        s.works[0].1()
        #expect(c.statusText == "Receiving audio")
    }

    @Test func underThresholdStaysListening() {
        let clock = ManualClock(auto: false)
        let (c, _, _) = make(FakeMicBackend(), clock: clock)
        c.start()
        c.receive(level: 0.044)
        clock.advance(by: 0.07)
        c.receive(level: 0.03) // max(0.03, 0.0299) under
        #expect(c.statusText == "Listening...")
    }

    @Test func throttleDrops() {
        let clock = ManualClock(auto: false)
        let (c, _, _) = make(FakeMicBackend(), clock: clock)
        c.start()
        c.receive(level: 0.5)
        clock.advance(by: 0.05)
        c.receive(level: 0.9)
        #expect(c.inputLevel == 0.5)
    }

    @Test func failureCopyAndStop() {
        let b = FakeMicBackend()
        b.failure = MicrophoneTestError.cannotAddAudioDataOutput
        let (c, s, _) = make(b)
        c.start()
        #expect(!c.isTesting && c.statusText == "The mic test didn't start" && c.statusColor == .warning)
        s.works[0].1()
        #expect(c.statusText == "The mic test didn't start", "guarded by isTesting")

        let ok = FakeMicBackend()
        let (d, ds, _) = make(ok)
        d.toggle()
        d.receive(level: 0.5)
        d.toggle()
        #expect(!d.isTesting && d.inputLevel == 0 && d.statusText == "Tap to test selected input")
        #expect(ok.stopped == 1 && ds.cancelled == 1)
    }
}
