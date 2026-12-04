import HelpiiSound
import CoreGraphics
import Foundation
import QuartzCore

/// The drawing engine as a replay drives it.
@MainActor
public protocol LessonDrawingEngine: AnyObject {
    /// `painter.stageLayer`. Its height decides where it sits in the content layer.
    var stageLayer: CALayer { get }
    /// `painter.removesFinishedPenMasks`. A seekable player turns it off so ink stays rebuildable.
    var removesFinishedPenMasks: Bool { get set }
    /// `painter.photoImageProvider`. Replays resolve queries against the lesson's own `photos` folder.
    var photoImageProvider: ((String, @escaping (CGImage?) -> Void) -> Void)? { get set }
    /// `onSoundsScheduled` (+0x98): called with the filtered items just before they go to the shared mixer.
    var onSoundsScheduled: (([DrawingSoundItem]) -> Void)? { get set }

    /// True at once when already loaded.
    func load() -> Bool
    func clear()
    /// Always with `subtitles: false`.
    func beginStream(displayWidth: Double, backingScale: Double, canvasWidth: Int, canvasHeight: Int, screenJPEG: Data) -> Bool
    /// Replays feed the whole program with `done: true`.
    func feed(code: String, done: Bool)
    /// Returns the engine's accepted flag.
    @discardableResult
    func line(_ index: Int) -> Bool
    func lineLength(_ index: Int, seconds: Double)
    func finish()
    /// Drops pending mark sounds and stops this engine's voices in the shared mixer.
    func stopSounds()
}

/// The pen cursor for one replay. `ScreenDrawingPenCursor` lives in another package.
@MainActor
public protocol LessonPenCursor: AnyObject {
    var layer: CALayer { get }
    /// `overlayCursorColorHex` matched against the cursor palette, palette index 1 when nil or unmatched.
    func applyOverlayColor(hex: String?)
    func configure(displaySize: CGSize)
    func reset()
}

public protocol LessonAudioPlaying: AnyObject {
    var currentTime: TimeInterval { get set }
    @discardableResult func prepareToPlay() -> Bool
    @discardableResult func play() -> Bool
    func pause()
    func stop()
}

/// Everything an inline player constructs for itself. The engine and pen cursor must read and schedule on `clock`.
@MainActor
public protocol LessonPlaybackFactory: AnyObject {
    func makeEngine(clock: LessonPlaybackClock) -> any LessonDrawingEngine
    func makePenCursor(clock: LessonPlaybackClock) -> any LessonPenCursor
    /// nil when the file can't be opened.
    func makeAudioPlayer(url: URL) -> (any LessonAudioPlaying)?
}

public struct LessonPhotoFolder: Sendable {
    public var folderURL: URL

    public init(folderURL: URL) {
        self.folderURL = folderURL
    }

    public func imageURL(forQuery query: String) -> URL {
        folderURL.appendingPathComponent(LessonPhotoNames.fileName(forKey: query))
    }

    /// Delivers on the main actor. A photo with no file delivers nil, which leaves the grey base in place.
    @MainActor
    public func load(query: String, completion: @escaping (CGImage?) -> Void) {
        let url = imageURL(forQuery: query)
        Task.detached(priority: .userInitiated) {
            let image = (try? Data(contentsOf: url)).flatMap(LessonJPEG.decode)
            let box = LessonImageBox(image: image)
            await MainActor.run { completion(box.image) }
        }
    }
}

/// CGImage is not marked Sendable in every SDK this package builds against.
struct LessonImageBox: @unchecked Sendable {
    let image: CGImage?
}
