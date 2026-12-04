import CoreGraphics
import Foundation
import QuartzCore
@testable import EdgeDeckKit

func near(_ a: CGFloat, _ b: CGFloat, _ tolerance: CGFloat = 0.01) -> Bool { abs(a - b) <= tolerance }
func near(_ a: Double, _ b: Double, _ tolerance: Double = 0.0001) -> Bool { abs(a - b) <= tolerance }

final class MemoryDefaults: EdgeDeckDefaults {
    var values: [String: Any] = [:]
    func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
}

@MainActor
final class FakeSound: EdgeDeckSoundPlaying {
    var chimes: [(EdgeDeckChime, Float)] = []
    var prepares = 0
    var clips: [(String, TimeInterval, Float)] = []
    func playChime(_ chime: EdgeDeckChime, volume: Float) { chimes.append((chime, volume)) }
    func prepareDrawingSounds() { prepares += 1 }
    func scheduleDrawingClip(_ name: String, after delay: TimeInterval, volume: Float) { clips.append((name, delay, volume)) }
}

@MainActor
final class FakeAnalytics: EdgeDeckAnalytics {
    var events: [(String, [String: String])] = []
    func record(_ action: String, _ properties: [String: String]) { events.append((action, properties)) }
    func last(_ action: String) -> [String: String]? { events.last { $0.0 == action }?.1 }
}

@MainActor
final class FakeNotch: EdgeShelfNotchState {
    var isTabHome = true
    var isLiveEventAgentPeek = true
    var isHeldOpen = false
    var closes: [String] = []
    func shelfDidClose(reason: String) { closes.append(reason) }
}

@MainActor
final class FakeWork: EdgeShelfWork {
    var log: [String] = []
    var items: [DeckItem] = []
    func noteInteraction(key: String) { log.append("interact:\(key)") }
    func loadHelpii(slug: String) { log.append("load:\(slug)") }
    func startRosterStore() { log.append("roster") }
    func refreshNotchFileIndex() { log.append("fileIndex") }
    func cleanUpComposing(key: String) { log.append("clean:\(key)") }
    func markHandled(key: String) { log.append("handled:\(key)") }
    func stopHelpii(slug: String) {
        log.append("stop:\(slug)")
        items.removeAll { $0.key == "helpii:\(slug)" }
    }
    func dismissJob(id: String) {
        log.append("dismiss:\(id)")
        items.removeAll { $0.key == "job:\(id)" }
    }
    func openJobInChat(id: String) { log.append("chat:\(id)") }
    func pinJob(id: String) { log.append("pin:\(id)") }
    func openHome() { log.append("home") }
    func rebuildItems() -> [DeckItem] { items }
}

@MainActor
final class RecordingAnimator: ShelfAnimating {
    var motions: [ShelfMotion] = []
    func perform(_ motion: ShelfMotion, _ body: () -> Void) {
        motions.append(motion)
        body()
    }
}

/// A shelf with fake services and a hand-driven clock. Three items by default, middle in focus when opened via focus index.
@MainActor
final class Rig {
    let notch = FakeNotch()
    let work = FakeWork()
    let sound = FakeSound()
    let analytics = FakeAnalytics()
    let animator = RecordingAnimator()
    let defaults = MemoryDefaults()
    var time: TimeInterval = 1000
    var pointer = CGPoint(x: 5, y: 900)
    var soundsOn = true
    lazy var pins = HelpiiEdgeShelfPins(defaults: defaults, sound: sound)
    lazy var engine: EdgeShelfEngine = {
        let engine = EdgeShelfEngine(
            notch: notch, work: work, pins: pins, sound: sound, analytics: analytics, animator: animator,
            drawingSoundsEnabled: { [unowned self] in soundsOn },
            pointer: { [unowned self] in pointer },
            now: { [unowned self] in time }
        )
        engine.model.topArcMetrics = TopArcScreenMetrics(
            panelSize: CGSize(width: 1512, height: 982), menuBarHeight: 37,
            notchSurface: CGRect(x: 656, y: 0, width: 200, height: 37)
        )
        engine.model.isNotchExpanded = true
        return engine
    }()
    var model: HelpiiEdgeShelfModel { engine.model }

    init(count: Int = 3) {
        let items = (0..<count).map { i in
            i.isMultiple(of: 2)
                ? DeckItem(subject: .helpii(slug: "a\(i)"), title: "A\(i)", state: .writing, isPinned: false)
                : DeckItem(subject: .job(id: "j\(i)", isOffered: false), title: "J\(i)", state: .ready, isPinned: false)
        }
        work.items = items
        engine.setItems(items)
    }

    func tick(_ point: CGPoint? = nil) {
        if let point { pointer = point }
        engine.evaluate(pointer: pointer)
    }

    /// Far away from every rect.
    static let away = CGPoint(x: 5, y: 900)

    func frames(card: CGRect? = nil, rail: CGRect = CGRect(x: 300, y: 40, width: 900, height: 240), faces: [String: CGRect] = [:]) {
        var geometry = HelpiiEdgeShelfGeometry()
        geometry.railFrame = rail
        geometry.cardFrame = card ?? .null
        geometry.faceFrames = faces
        engine.setGeometry(geometry)
    }
}
