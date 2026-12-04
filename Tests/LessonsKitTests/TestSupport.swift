import AppKit
import HelpiiSound
import CoreGraphics
import Foundation
import QuartzCore
@testable import LessonsKit

/// A clock that only moves when told to.
final class ManualTime: @unchecked Sendable {
    private let lock = NSLock()
    private var time: TimeInterval

    init(_ start: TimeInterval = 1000) {
        time = start
    }

    var now: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return time
    }

    func set(_ value: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        time = value
    }

    func advance(_ delta: TimeInterval) {
        set(now + delta)
    }

    var closure: LessonNow {
        { [self] in now }
    }
}

/// Runs one-shots and repeats in time order as the test advances a `ManualTime`.
@MainActor
final class ManualTimers: LessonTimers {
    final class Entry: LessonCancellable {
        var fireAt: TimeInterval
        let interval: TimeInterval?
        let action: @MainActor () -> Void
        var isCancelled = false

        init(fireAt: TimeInterval, interval: TimeInterval?, action: @escaping @MainActor () -> Void) {
            self.fireAt = fireAt
            self.interval = interval
            self.action = action
        }

        func cancel() {
            isCancelled = true
        }
    }

    let time: ManualTime
    private(set) var entries: [Entry] = []

    init(time: ManualTime) {
        self.time = time
    }

    func after(_ delay: TimeInterval, _ fire: @escaping @MainActor () -> Void) -> any LessonCancellable {
        let entry = Entry(fireAt: time.now + delay, interval: nil, action: fire)
        entries.append(entry)
        return entry
    }

    func every(_ interval: TimeInterval, _ fire: @escaping @MainActor () -> Void) -> any LessonCancellable {
        let entry = Entry(fireAt: time.now + interval, interval: interval, action: fire)
        entries.append(entry)
        return entry
    }

    var pending: [Entry] { entries.filter { !$0.isCancelled } }

    func advance(by delta: TimeInterval) {
        advance(to: time.now + delta)
    }

    func advance(to target: TimeInterval) {
        while true {
            entries.removeAll(where: \.isCancelled)
            guard let next = entries.filter({ $0.fireAt <= target }).min(by: { $0.fireAt < $1.fireAt }) else { break }
            time.set(max(time.now, next.fireAt))
            if let interval = next.interval {
                next.fireAt += interval
            } else {
                entries.removeAll { $0 === next }
            }
            next.action()
        }
        time.set(max(time.now, target))
    }
}

/// A sleep that passes instantly on the manual clock and remembers every request.
final class ManualSleep: @unchecked Sendable {
    private let lock = NSLock()
    private let time: ManualTime
    private var requests: [TimeInterval] = []
    /// Runs on each request with the request's position, for hooks like "end the lesson now".
    var onSleep: (@Sendable (Int) async throws -> Void)?

    init(time: ManualTime) {
        self.time = time
    }

    var recorded: [TimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    private func record(_ seconds: TimeInterval) -> Int {
        lock.lock()
        defer { lock.unlock() }
        requests.append(seconds)
        return requests.count - 1
    }

    var closure: LessonSleep {
        { [self] seconds in
            let index = record(seconds)
            time.advance(seconds)
            try await onSleep?(index)
            await Task.yield()
        }
    }
}

final class LogRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    var messages: [String] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    var closure: LessonLog {
        { [self] message in
            lock.lock()
            defer { lock.unlock() }
            stored.append(message)
        }
    }
}

final class AnalyticsRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [LessonAnalyticsAction] = []

    var actions: [LessonAnalyticsAction] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    var closure: LessonAnalytics {
        { [self] action in
            lock.lock()
            defer { lock.unlock() }
            stored.append(action)
        }
    }
}

/// A folder deleted when the test lets go of it.
final class TemporaryFolder {
    let url: URL

    init() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("lessonskit-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func file(_ name: String) -> URL {
        url.appendingPathComponent(name)
    }
}

enum Fixtures {
    static func image(width: Int = 16, height: Int = 10, gray: CGFloat = 0.5) -> CGImage {
        let context = LessonJPEG.makeContext(width: width, height: height)!
        context.setFillColor(CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    static func image(width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) -> CGImage {
        let context = LessonJPEG.makeContext(width: width, height: height)!
        context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    static func jpeg() -> Data {
        LessonJPEG.encode(image(), maximumWidth: 100)!
    }

    static func lesson(
        id: UUID = UUID(),
        title: String = "How tides work",
        createdAt: Date = Date(timeIntervalSince1970: 1_700_000_000),
        question: String = "Why are there tides?",
        lines: [HelpiiLesson.Line] = [
            .init(text: "The moon pulls the water.", start: 0.5, length: 2),
            .init(text: "So it bulges twice.", start: 3, length: 2),
        ],
        duration: Double = 5.8,
        hasNarration: Bool = false
    ) -> HelpiiLesson {
        HelpiiLesson(
            id: id,
            title: title,
            createdAt: createdAt,
            question: question,
            model: "claude-test",
            canvasWidth: 1280,
            canvasHeight: 800,
            displayWidth: 1440,
            displayHeight: 900,
            lines: lines,
            duration: duration,
            hasNarration: hasNarration
        )
    }

    static func draft(
        title: String = "How tides work",
        lines: [HelpiiLesson.Line] = [.init(text: "The moon pulls the water.", start: 0.5, length: 2)],
        duration: Double = 3.3,
        narrationSamples: [Int16] = [],
        poster: CGImage? = nil,
        photos: [String: CGImage] = [:]
    ) -> HelpiiLessonDraft {
        HelpiiLessonDraft(
            title: title,
            question: "Why are there tides?",
            model: "claude-test",
            program: "say('hi')\n",
            screenJPEG: jpeg(),
            canvasSize: CGSize(width: 1280, height: 800),
            displaySize: CGSize(width: 1440, height: 900),
            lines: lines,
            duration: duration,
            narrationSamples: narrationSamples,
            narrationSampleRate: 24_000,
            poster: poster,
            photos: photos
        )
    }

    /// A real folder a player can open, as a saved lesson would be.
    static func storedLesson(_ lesson: HelpiiLesson = Fixtures.lesson(), in folder: TemporaryFolder, program: String = "say('hi')\n", withFiles: Bool = true) -> StoredHelpiiLesson {
        let url = folder.url.appendingPathComponent(lesson.id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let stored = StoredHelpiiLesson(lesson: lesson, folderURL: url)
        if withFiles {
            try? Data(program.utf8).write(to: stored.programURL)
            try? jpeg().write(to: stored.screenURL)
        }
        try? HelpiiLesson.jsonEncoder().encode(lesson).write(to: stored.lessonURL)
        return stored
    }

    static let screen = LessonScreen(
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875),
        backingScale: 2
    )
}

@MainActor
final class FakeScreens: LessonScreenProviding {
    var screens: [LessonScreen]
    var mouseLocation = CGPoint(x: 10, y: 10)
    var mainScreen: LessonScreen?

    init(_ screens: [LessonScreen] = [Fixtures.screen]) {
        self.screens = screens
        mainScreen = screens.first
    }
}

/// Everything the engine is asked, with the clock's time at that moment when it has a clock.
@MainActor
final class FakeEngine: LessonDrawingEngine {
    enum Call: Equatable {
        case load
        case clear
        case beginStream(width: Double, scale: Double, canvasWidth: Int, canvasHeight: Int)
        case feed(String, done: Bool)
        case line(Int)
        case lineLength(Int, Double)
        case finish
        case stopSounds
    }

    let stageLayer = CALayer()
    var removesFinishedPenMasks = true
    var photoImageProvider: ((String, @escaping (CGImage?) -> Void) -> Void)?
    var onSoundsScheduled: (([DrawingSoundItem]) -> Void)?

    var clock: LessonPlaybackClock?
    var calls: [Call] = []
    var lineTimes: [Int: TimeInterval] = [:]
    var loads = true
    var begins = true

    init() {
        stageLayer.bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
    }

    func load() -> Bool {
        calls.append(.load)
        return loads
    }

    func clear() {
        calls.append(.clear)
    }

    func beginStream(displayWidth: Double, backingScale: Double, canvasWidth: Int, canvasHeight: Int, screenJPEG: Data) -> Bool {
        calls.append(.beginStream(width: displayWidth, scale: backingScale, canvasWidth: canvasWidth, canvasHeight: canvasHeight))
        return begins
    }

    func feed(code: String, done: Bool) {
        calls.append(.feed(code, done: done))
    }

    func line(_ index: Int) -> Bool {
        calls.append(.line(index))
        lineTimes[index] = clock?.time
        return true
    }

    func lineLength(_ index: Int, seconds: Double) {
        calls.append(.lineLength(index, seconds))
    }

    func finish() {
        calls.append(.finish)
    }

    func stopSounds() {
        calls.append(.stopSounds)
    }
}

@MainActor
final class FakePenCursor: LessonPenCursor {
    let layer = CALayer()
    var colorHex: String?
    var didApplyColor = false
    var displaySize: CGSize?
    var resets = 0

    func applyOverlayColor(hex: String?) {
        colorHex = hex
        didApplyColor = true
    }

    func configure(displaySize: CGSize) {
        self.displaySize = displaySize
    }

    func reset() {
        resets += 1
    }
}

final class FakeAudio: LessonAudioPlaying {
    enum Call: Equatable {
        case prepare
        case play(at: TimeInterval)
        case pause
        case stop
    }

    var currentTime: TimeInterval = 0
    var calls: [Call] = []

    func prepareToPlay() -> Bool {
        calls.append(.prepare)
        return true
    }

    func play() -> Bool {
        calls.append(.play(at: currentTime))
        return true
    }

    func pause() {
        calls.append(.pause)
    }

    func stop() {
        calls.append(.stop)
    }
}

@MainActor
final class FakeFactory: LessonPlaybackFactory {
    let engine = FakeEngine()
    let penCursor = FakePenCursor()
    let audio = FakeAudio()
    var audioURL: URL?

    func makeEngine(clock: LessonPlaybackClock) -> any LessonDrawingEngine {
        engine.clock = clock
        return engine
    }

    func makePenCursor(clock: LessonPlaybackClock) -> any LessonPenCursor {
        penCursor
    }

    func makeAudioPlayer(url: URL) -> (any LessonAudioPlaying)? {
        audioURL = url
        return audio
    }
}

final class FakeWorkspace: LessonWorkspace, @unchecked Sendable {
    private let lock = NSLock()
    private var recycledURLs: [URL] = []
    private var revealedURLs: [URL] = []
    private var openedURLs: [URL] = []
    var recycleError: Error?

    var recycled: [URL] { locked { recycledURLs } }
    var revealed: [URL] { locked { revealedURLs } }
    var opened: [URL] { locked { openedURLs } }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    func recycle(_ url: URL) async throws {
        locked { recycledURLs.append(url) }
        if let recycleError { throw recycleError }
    }

    func reveal(_ url: URL) {
        locked { revealedURLs.append(url) }
    }

    func open(_ url: URL) {
        locked { openedURLs.append(url) }
    }
}

/// Keeps pixels readable without any display: returns RGBA bytes of an image, top row first.
func rgba(of image: CGImage) -> (bytes: [UInt8], width: Int, height: Int) {
    let width = image.width
    let height = image.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    bytes.withUnsafeMutableBytes { buffer in
        let context = CGContext(
            data: buffer.baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return (bytes, width, height)
}

func pixel(_ data: (bytes: [UInt8], width: Int, height: Int), x: Int, yFromBottom y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
    let row = data.height - 1 - y
    let offset = (row * data.width + x) * 4
    return (Int(data.bytes[offset]), Int(data.bytes[offset + 1]), Int(data.bytes[offset + 2]), Int(data.bytes[offset + 3]))
}

func isClose(_ a: Double, _ b: Double, accuracy: Double = 1e-9) -> Bool {
    abs(a - b) <= accuracy
}

/// The two control points of a timing function, since `==` on them is identity.
func controlPoints(_ function: CAMediaTimingFunction?) -> [Float] {
    guard let function else { return [] }
    var result: [Float] = []
    for index in 1...2 {
        var point: [Float] = [0, 0]
        function.getControlPoint(at: index, values: &point)
        result += point
    }
    return result
}

/// Animation values as doubles, whatever mix of `Int` and `Double` literals built them.
func numbers(_ values: [Any]?) -> [Double] {
    (values ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }
}
