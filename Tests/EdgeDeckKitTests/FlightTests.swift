import AppKit
import QuartzCore
import Testing
@testable import EdgeDeckKit

@Suite struct LaunchTimelineTests {
    @Test func sampleCount() {
        #expect(LaunchFlightTimeline.sampleCount == 209)
        let samples = LaunchFlightTimeline.samples(start: .zero, end: CGPoint(x: 100, y: 200))
        #expect(samples.count == 210)
        #expect(near(samples[0].keyTime, 0) && near(samples[209].keyTime, 1))
    }

    @Test func bezierSolver() {
        let linear = UnitBezier(0, 0, 1, 1)
        #expect(near(linear.value(at: 0.3), 0.3, 1e-5))
        let ease = UnitBezier(0.42, 0, 0.58, 1)
        #expect(near(ease.value(at: 0.5), 0.5, 1e-5))
        #expect(ease.value(at: 0) == 0 && ease.value(at: 1) == 1)
        // Newton hits a flat slope here (x1 0, slope 0 at t 0); bisection must still solve near the edge.
        #expect(UnitBezier(0, 0, 0.58, 1).value(at: 1e-4) >= 0)
    }

    @Test func launchValues() {
        let first = LaunchFlightTimeline.sample(0, start: CGPoint(x: 10, y: 20), end: CGPoint(x: 110, y: 220))
        #expect(first.position == CGPoint(x: 10, y: 20))
        #expect(near(first.opacity, 0))
        #expect(near(first.scale, 1.0))
        #expect(near(first.rotationRadians * 180 / .pi, 32))
    }

    @Test func peakScaleAtPointTwelve() {
        let at = LaunchFlightTimeline.sample(0.12, start: .zero, end: .zero)
        #expect(near(at.opacity, 1))
        #expect(at.scale > 1.2 && at.scale <= 1.25)
    }

    @Test func endValues() {
        let last = LaunchFlightTimeline.sample(0.87, start: .zero, end: CGPoint(x: 100, y: 200))
        #expect(near(last.position.x, 100) && near(last.position.y, 200))
        #expect(near(last.opacity, 0))
        #expect(near(last.scale, 0.35))
        #expect(near(last.rotationRadians * 180 / .pi, 140))
    }

    @Test func defaultPoints() {
        #expect(LaunchFlight.defaultStart(mouse: CGPoint(x: 100, y: 100)) == CGPoint(x: 135, y: 75))
        #expect(LaunchFlight.defaultEnd(visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 800)) == CGPoint(x: 962, y: 762))
    }

    @Test func triangleFitsItsBox() {
        let box = LaunchFlightTimeline.trianglePath().boundingBoxOfPath
        #expect(box.minX >= -0.01 && box.maxX <= 26.01)
        #expect(box.width > 20)
        // Flipped: apex at larger y.
        #expect(LaunchFlightTimeline.trianglePath().contains(CGPoint(x: 13, y: 13)))
        #expect(!LaunchFlightTimeline.trianglePath().contains(CGPoint(x: 2, y: 26)))
    }

    @Test func layersAndAnimations() {
        let (root, shape) = LaunchFlightTimeline.makeLayers(color: NSColor.red.cgColor)
        #expect(root.bounds.width == 26 && root.shadowRadius == 3 && root.shadowOpacity == 0.4 && root.shadowOffset.height == -1)
        #expect(root.allowsGroupOpacity)
        #expect(shape.fillColor != nil && shape.frame.width == 26)
        let glow = root.sublayers?.first
        #expect(glow?.shadowRadius == 14 && glow?.shadowOpacity == 0.8)
        let flight = LaunchFlight(start: CGPoint(x: 110, y: 120), end: CGPoint(x: 210, y: 320), screenFrame: CGRect(x: 100, y: 100, width: 500, height: 500))
        let anims = LaunchFlightTimeline.makeAnimations(flight: flight)
        #expect(anims.map(\.key) == ["codexLaunchFlight.position", "codexLaunchFlight.opacity", "codexLaunchFlight.transform"])
        #expect(anims.map(\.onRoot) == [true, true, false])
        for entry in anims {
            #expect(entry.animation.duration == 0.87)
            #expect(entry.animation.calculationMode == .linear)
            #expect(entry.animation.fillMode == .both)
            #expect(!entry.animation.isRemovedOnCompletion)
            #expect(entry.animation.values?.count == 210)
        }
        #expect((anims[0].animation.values?.first as? NSValue)?.pointValue == CGPoint(x: 10, y: 20))
    }
}

@MainActor
private final class FakeFlightHost: LaunchFlightPanelHosting {
    let hostLayer = CALayer()
    var frames: [CGRect] = []
    var fronts = 0
    var outs = 0
    var isYieldingToSystemPicker = false
    func prepare(screenFrame: CGRect) { frames.append(screenFrame) }
    func orderFront() { fronts += 1 }
    func orderOut() { outs += 1 }
}

@MainActor
@Suite struct LaunchPlayerTests {
    private let flight = LaunchFlight(start: .zero, end: CGPoint(x: 50, y: 50), screenFrame: CGRect(x: 0, y: 0, width: 100, height: 100))

    @Test func playsAndTearsDownAfterDelay() async {
        let host = FakeFlightHost()
        let sound = FakeSound()
        let delays = DelayLog()
        let player = CodexLaunchFlightLayerPlayer(host: host, sound: sound, sleep: { await delays.add($0) })
        let task = player.play(flight, color: NSColor.blue.cgColor, playsSound: true)
        #expect(host.fronts == 1)
        #expect(sound.chimes.first?.0 == .agentLaunch && sound.chimes.first?.1 == 0.55)
        #expect(player.flightLayers.count == 1)
        await task.value
        #expect(await delays.values == [1.1])
        #expect(player.flightLayers.isEmpty && host.outs == 1)
        #expect(host.hostLayer.sublayers?.isEmpty ?? true)
    }

    @Test func yieldKeepsPanelBack() {
        let host = FakeFlightHost()
        host.isYieldingToSystemPicker = true
        let player = CodexLaunchFlightLayerPlayer(host: host, sleep: { _ in })
        player.play(flight, color: NSColor.blue.cgColor, playsSound: false)
        #expect(host.fronts == 0)
        host.isYieldingToSystemPicker = false
        player.systemPickerYieldChanged()
        #expect(host.fronts == 1)
    }

    @Test func cancelAllRemoves() {
        let host = FakeFlightHost()
        let player = CodexLaunchFlightLayerPlayer(host: host, sleep: { _ in try? await Task.sleep(nanoseconds: 50_000_000_000) })
        let task = player.play(flight, color: NSColor.blue.cgColor, playsSound: false)
        player.cancelAll()
        task.cancel()
        #expect(player.flightLayers.isEmpty && host.outs == 1)
    }
}

private actor DelayLog {
    var values: [TimeInterval] = []
    func add(_ value: TimeInterval) { values.append(value) }
}

@Suite struct LaunchEndpointTests {
    private let left = LaunchFlight.Screen(frame: CGRect(x: 0, y: 0, width: 1000, height: 800), visibleFrame: CGRect(x: 0, y: 40, width: 1000, height: 730))
    private let right = LaunchFlight.Screen(frame: CGRect(x: 1000, y: 0, width: 2000, height: 1000), visibleFrame: CGRect(x: 1000, y: 0, width: 2000, height: 970))

    @Test func flightGoesFromTheCursorToTheTopCenterWhileTheDockRuns() throws {
        let path = try #require(LaunchFlight.endpoints(mouse: CGPoint(x: 5, y: 5), cursor: CGPoint(x: 1500, y: 500), dockIsRunning: true, screens: [left, right], main: left))
        #expect(path.start == CGPoint(x: 1500, y: 500))
        #expect(path.screen == right)
        #expect(path.end == CGPoint(x: 2000, y: 970))
    }

    @Test func theDefaultsAreOnlyAFallback() throws {
        let path = try #require(LaunchFlight.endpoints(mouse: CGPoint(x: 100, y: 100), cursor: nil, dockIsRunning: false, screens: [left, right], main: right))
        #expect(path.start == CGPoint(x: 135, y: 75))
        #expect(path.screen == left)
        #expect(path.end == CGPoint(x: 962, y: 732))
    }

    @Test func noScreenNoFlight() {
        #expect(LaunchFlight.endpoints(mouse: .zero, cursor: nil, dockIsRunning: true, screens: [], main: nil) == nil)
    }
}
