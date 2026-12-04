import Foundation

/// A pen texture: the looping bed a stroke voice plays.
public enum DrawingSoundTexture: String, Sendable, Hashable, CaseIterable {
    case felt, pencil, writing, eraser

    public var clipID: String {
        switch self {
        case .felt: "pen-screen-bed"
        case .pencil: "pencil-paper-bed"
        case .writing: "handwriting-bed"
        case .eraser: "eraser-bed"
        }
    }

    public var gain: Float {
        switch self {
        case .felt: 1.50
        case .pencil: 1.45
        case .writing: 1.25
        case .eraser: 0.90
        }
    }
}

/// Which sound ids exist, which clips back them and how the drawing stream treats them.
public enum DrawingSoundCatalog {
    /// Clips load only for these 29 ids.
    public static let knownSoundIDs: Set<String> = [
        "pen-screen-bed", "pencil-paper-bed", "handwriting-bed", "eraser-bed",
        "pen-flick", "gel-pop", "badge-pop", "paper-place", "sticky-press", "tape", "photo-drop", "highlighter", "slide",
        "page-clear", "target-ping", "type-keys", "copy-tick", "button-appear", "build-3d", "tada", "ding", "nope",
        "stamp", "sparkle", "whoosh", "boing", "paper-unfold", "page-turn", "scissor-snip",
    ]

    /// Used only when the id has no clips of its own.
    public static let aliases: [String: String] = [
        "paper-unfold": "page-clear",
        "page-turn": "slide",
        "scissor-snip": "paper-place",
    ]

    /// The 19 stream event gains. An id missing from this table is discarded.
    public static let streamGains: [String: Float] = [
        "photo-drop": 0.60,
        "paper-place": 0.45,
        "sticky-press": 0.50,
        "button-appear": 0.65,
        "target-ping": 0.55,
        "type-keys": 0.45,
        "copy-tick": 0.55,
        "page-clear": 0.55,
        "build-3d": 0.50,
        "boing": 0.70,
        "tada": 0.80,
        "ding": 0.80,
        "nope": 0.75,
        "stamp": 0.80,
        "sparkle": 0.75,
        "whoosh": 0.70,
        "paper-unfold": 0.75,
        "page-turn": 0.55,
        "scissor-snip": 0.50,
    ]

    /// Accents throttle against each other; everything else in the gain table throttles as ambient.
    public static let accentSoundIDs: Set<String> = ["tada", "ding", "nope", "stamp", "sparkle", "whoosh", "boing"]

    /// Ids the bridge emits that the stream filter discards. They sound only through direct cues, if at all.
    public static let droppedStreamEventIDs: Set<String> = ["gel-pop", "badge-pop", "tape", "highlighter", "slide", "pen-flick"]

    /// The `-1/-2/-3` variant convention on a clip file name. Returns nil for anything but a `.wav`.
    public static func soundID(fromClipFileName fileName: String) -> String? {
        guard fileName.hasSuffix(".wav") else { return nil }
        let stem = fileName.dropLast(4)
        if let dash = stem.lastIndex(of: "-"), Int(stem[stem.index(after: dash)...]) != nil {
            return String(stem[..<dash])
        }
        return String(stem)
    }
}

/// Decoded clips and the variants of each sound id. Indexes are positions in `clips`, the order the mixer sees.
public struct DrawingClipBank: Sendable, Equatable {
    public private(set) var clips: [[Float]] = []
    public private(set) var indexesBySoundID: [String: [Int]] = [:]

    public init() {}

    /// Sorted file names, `.wav` only, known ids only. A file that fails to load is skipped.
    public init(fileNames: [String], load: (String) -> [Float]?) {
        for fileName in fileNames.sorted() {
            guard let id = DrawingSoundCatalog.soundID(fromClipFileName: fileName),
                  DrawingSoundCatalog.knownSoundIDs.contains(id),
                  let samples = load(fileName)
            else { continue }
            indexesBySoundID[id, default: []].append(clips.count)
            clips.append(samples)
        }
    }

    /// The id's own variants, otherwise its alias's.
    public func variants(forEventSoundID id: String) -> [Int]? {
        if let own = indexesBySoundID[id] { return own }
        return DrawingSoundCatalog.aliases[id].flatMap { indexesBySoundID[$0] }
    }

    public func variants(for texture: DrawingSoundTexture) -> [Int]? {
        indexesBySoundID[texture.clipID]
    }
}

/// App sounds that call the player directly.
public enum DrawingSoundCue: String, Sendable, CaseIterable {
    case tourJobCardShown
    case stickyFileCard
    case downloadSaved
    case onboardingDriveCheck
    case clearButtonOrEscape
    case userClosedCard
    case nextQuestionPillsSparkle
    case tourCardsTucked
    case cardPinnedToEdge
    case edgeShelfCardOpening
    case nextQuestionPills
    case cardFullScreenOrRestored

    public var soundID: String { spec.soundID }
    public var gain: Float { spec.gain }
    /// Seconds after "now" the sound begins.
    public var delay: TimeInterval { spec.delay }
    /// Minimum seconds the calling surface keeps between plays, enforced there because its other guards live there.
    public var surfaceGuardIntervals: [TimeInterval] { spec.guards }
    public var context: String { spec.context }

    private struct Spec {
        var soundID: String
        var gain: Float
        var delay: TimeInterval = 0
        var guards: [TimeInterval] = []
        var context: String
    }

    private var spec: Spec {
        switch self {
        case .tourJobCardShown:
            Spec(soundID: "paper-place", gain: 0.35, context: "Tour job card shown")
        case .stickyFileCard:
            // 0.45 s since a separate surface timestamp and 0.12 s since this cue.
            Spec(soundID: "paper-place", gain: 0.14, delay: 0.02, guards: [0.45, 0.12], context: "Sticky file card")
        case .downloadSaved:
            Spec(soundID: "copy-tick", gain: 0.35, context: "Download saved")
        case .onboardingDriveCheck:
            Spec(soundID: "copy-tick", gain: 0.22, context: "Onboarding drive checks")
        case .clearButtonOrEscape:
            Spec(soundID: "page-clear", gain: 0.55, context: "Clear button and Esc")
        case .userClosedCard:
            Spec(soundID: "page-clear", gain: 0.35, context: "User closed a card")
        case .nextQuestionPillsSparkle:
            Spec(soundID: "sparkle", gain: 0.35, context: "With next-question pills, conditional")
        case .tourCardsTucked:
            Spec(soundID: "whoosh", gain: 0.40, context: "Tour cards tucked")
        case .cardPinnedToEdge:
            Spec(soundID: "whoosh", gain: 0.30, context: "Card pinned to edge")
        case .edgeShelfCardOpening:
            Spec(soundID: "gel-pop", gain: 0.20, delay: 0.03, guards: [0.12], context: "Edge shelf card opening, skipped for the same card")
        case .nextQuestionPills:
            Spec(soundID: "badge-pop", gain: 0.55, context: "Next-question pills")
        case .cardFullScreenOrRestored:
            Spec(soundID: "slide", gain: 0.30, context: "Card full screen or restored")
        }
    }
}
