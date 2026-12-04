import AppKit
import CoreGraphics
import DrawingPacing
import DrawingRender
import Foundation
import ImageIO
import QuartzCore
@testable import DrawingHost

func analysis(lines: [String] = [], marks: Int = 1, picture: Bool = false, pointing: [Int] = [], actions: [ProgramAction] = [], error: String? = nil) -> DrawingPacing.ProgramAnalysis {
    var a = try! JSONDecoder().decode(DrawingPacing.ProgramAnalysis.self, from: Data(#"{"lines":[],"actions":[],"marks":0,"inked":0,"picture":false,"firstLine":0,"warnings":[],"pointingLines":[],"cardLines":[]}"#.utf8))
    a.lines = lines
    a.marks = marks
    a.inked = marks
    a.picture = picture
    a.pointingLines = pointing
    a.actions = actions
    a.error = error
    return a
}

@MainActor final class FakeEngine: CanvasEngine {
    var calls: [String] = []
    var fed: [(code: String, done: Bool)] = []
    var nextAnalysis: (String, Bool) -> DrawingPacing.ProgramAnalysis? = { _, _ in analysis() }
    var dropResult: DropPointingResult? = DropPointingResult(dropped: 1, left: 2)
    var continuation: ContinuationResult?
    var opens = true
    var onButtonReady: ((Double, Int) -> Void)?
    let stageLayer = CALayer()
    var stageHeight: CGFloat = 900
    var lastScale: Double?
    var lastHides: Bool?

    func beginStream(width: Double, scale: Double, w: Int, h: Int, imageData: Data?, hidesLoneSources: Bool) -> Bool {
        calls.append("begin")
        lastScale = scale
        lastHides = hidesLoneSources
        return opens
    }
    func feed(code: String, done: Bool) -> DrawingPacing.ProgramAnalysis? {
        fed.append((code, done))
        return nextAnalysis(code, done)
    }
    func line(_ k: Int) -> Bool { calls.append("line\(k)"); return true }
    func lineLength(_ k: Int, seconds: Double) { calls.append("length\(k)=\(String(format: "%.2f", seconds))") }
    func finish() { calls.append("finish") }
    func continueStream() -> ContinuationResult? { calls.append("continue"); return continuation }
    func dropPointing() -> DropPointingResult? { calls.append("dropPointing"); return dropResult }
    func clear() { calls.append("clear") }
    func fadeOut(duration: Double) { calls.append("fade\(duration)") }
    func playPageClear() { calls.append("pageClear") }
}

@MainActor final class FakePanel: CanvasPanelHosting {
    var exists = false
    var isVisible = false
    var frame: CGRect = .zero
    var levelIsTour = false
    var ensures = 0
    var destroys = 0
    var nsWindow: NSWindow? { nil }
    func ensure(frame: CGRect) { exists = true; ensures += 1; self.frame = frame }
    func orderFrontRegardless() { isVisible = true }
    func orderOut() { isVisible = false }
    func destroy() { exists = false; destroys += 1 }
    func setTourLevel(_ isTour: Bool) { levelIsTour = isTour }
}

final class ManualTimer: RenderTimer {
    var cancelled = false
    func cancel() { cancelled = true }
}

@MainActor final class ManualScheduler: RenderScheduler {
    var entries: [(delay: Double, work: () -> Void, timer: ManualTimer)] = []
    func schedule(after delay: Double, _ work: @escaping @MainActor () -> Void) -> RenderTimer {
        let timer = ManualTimer()
        entries.append((delay, { MainActor.assumeIsolated { work() } }, timer))
        return timer
    }
    func runAll() {
        let now = entries
        entries = []
        for entry in now where !entry.timer.cancelled { entry.work() }
    }
}

@MainActor final class FakeWatch: StaleWatching {
    var stopped = false
    func stop() { stopped = true }
}

@MainActor final class Rig {
    let engine = FakeEngine()
    let panel = FakePanel()
    let scheduler = ManualScheduler()
    var watches: [(frame: CGRect, fire: (StaleReason) -> Void, watch: FakeWatch)] = []
    var logs: [String] = []
    lazy var canvas: DrawingCanvas = DrawingCanvas(services: .init(
        makeEngine: { [engine] in engine }, panel: panel, scheduler: scheduler,
        makeStaleWatch: { [unowned self] frame, fire in
            let watch = FakeWatch()
            self.watches.append((frame, { reason in MainActor.assumeIsolated { fire(reason) } }, watch))
            return watch
        },
        backingScale: { _ in nil }, log: { [unowned self] in self.logs.append($0) }))
    let capture = DrawingCapture(displayFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), screenshotWidthInPixels: 1280, screenshotHeightInPixels: 800)

    func open(picture: Bool = false, marks: Int = 3) {
        engine.nextAnalysis = { _, _ in analysis(marks: marks, picture: picture) }
        canvas.beginStream(capture)
        _ = canvas.feed(code: "line(0,0,1,1);", done: true)
    }
}

/// Time moves only when something sleeps, and scripted events run as it passes them.
final class ManualTime: DriverTime, @unchecked Sendable {
    var time = 0.0
    var sleeps: [Double] = []
    var events: [(at: Double, run: @MainActor () -> Void)] = []
    func now() -> Double { time }
    func at(_ t: Double, _ run: @escaping @MainActor () -> Void) { events.append((t, run)) }
    func sleep(_ seconds: Double) async {
        sleeps.append(seconds)
        time += seconds
        let due = events.filter { $0.at <= time }
        events.removeAll { $0.at <= time }
        for event in due { await event.run() }
        await Task.yield()
    }
}

@MainActor final class FakeVoice: NarrationVoice {
    var arrivedCount = 0
    var beganCount = 0
    var completedResponseCount = 0
    var pendingCount = 0
    var lastCompletedAudioSeconds: Double?
    var spoken: [String] = []
    var cuts = 0
    var lengths: [Int: Double] = [:]
    /// Nil follows `pendingCount`.
    var draining: Int?
    var drainingCount: Int { draining ?? pendingCount }
    var clientID: Int?
    var activityMark: Double?
    var reopens = 0
    var onReopen: ((FakeVoice) -> Void)?
    func reopenMouth() {
        reopens += 1
        onReopen?(self)
    }
    /// Called on speak, to script when audio arrives and begins.
    var onSpeak: ((String, FakeVoice) -> Void)?
    func completedAudioSeconds(response: Int) -> Double? { lengths[response] }
    func speak(_ text: String) {
        spoken.append(text)
        onSpeak?(text, self)
    }
    func cut() { cuts += 1 }
}

func jpeg(width: Int, height: Int, gray: CGFloat) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, context.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
    return data as Data
}
