import Foundation

/// A mark's bounding box as `[x0, y0, x1, y1]` in canvas units.
public struct SoundBox: Sendable, Equatable {
    public var minX: Double
    public var minY: Double
    public var maxX: Double
    public var maxY: Double

    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }
}

/// The only facts about a drawing mark that decide its sound. Field names follow the mark vocabulary
/// (`do`, `role`, `payload`, `snd`, `op.op`, `text`, `outline`, `head`, `stage`) so this package needs no marks dependency.
public struct MarkSoundInput: Sendable, Equatable {
    public var kind: String?
    public var role: String?
    public var payload: String?
    public var sound: String?
    public var editOperation: String?
    public var text: String?
    /// True only for an explicit `outline: false`.
    public var outlineDisabled: Bool
    public var hasHead: Bool
    public var hasStage: Bool
    public var box: SoundBox?

    public init(
        kind: String? = nil,
        role: String? = nil,
        payload: String? = nil,
        sound: String? = nil,
        editOperation: String? = nil,
        text: String? = nil,
        outlineDisabled: Bool = false,
        hasHead: Bool = false,
        hasStage: Bool = false,
        box: SoundBox? = nil
    ) {
        self.kind = kind
        self.role = role
        self.payload = payload
        self.sound = sound
        self.editOperation = editOperation
        self.text = text
        self.outlineDisabled = outlineDisabled
        self.hasHead = hasHead
        self.hasStage = hasStage
        self.box = box
    }

    /// Card marks: role `paper` or `photo`, an image that is not a `source`, 3D kinds, or anything with a stage.
    public var isCardMark: Bool {
        role == "paper" || role == "photo" || (kind == "image" && role != "source")
            || kind == "scene3d" || kind == "part3d" || kind == "label3d" || hasStage
    }
}

public struct MarkSoundEvent: Sendable, Equatable {
    public var id: String
    /// Seconds after the mark starts, or from its end when `fromEnd` is true.
    public var at: TimeInterval
    public var fromEnd: Bool

    public init(id: String, at: TimeInterval = 0, fromEnd: Bool = false) {
        self.id = id
        self.at = at
        self.fromEnd = fromEnd
    }
}

public struct MarkSound: Sendable, Equatable {
    public var texture: DrawingSoundTexture?
    public var events: [MarkSoundEvent]

    public init(texture: DrawingSoundTexture? = nil, events: [MarkSoundEvent] = []) {
        self.texture = texture
        self.events = events
    }

    public var isSilent: Bool { texture == nil && events.isEmpty }
}

/// What the bridge hands the native engine for one mark: its sound plus the fallback placement.
public struct MarkSoundMessage: Sendable, Equatable {
    public var sound: MarkSound
    public var delay: TimeInterval
    public var duration: TimeInterval

    /// Used when the engine has no placement for the mark yet.
    public static let unplacedTiming = (delay: 0.02, duration: 0.4)

    public init(sound: MarkSound, startsIn: (delay: TimeInterval, duration: TimeInterval)?) {
        let timing = startsIn ?? Self.unplacedTiming
        self.sound = sound
        delay = max(0, timing.delay)
        duration = max(0, timing.duration)
    }

    /// Events without a string `id` are skipped, a missing `delay`, `dur` or `at` is 0, and an unknown texture is
    /// none.
    public init?(json: String) {
        guard let data = json.data(using: .utf8),
              let dictionary = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        let events = (dictionary["events"] as? [[String: Any]] ?? []).compactMap { raw -> MarkSoundEvent? in
            guard let id = raw["id"] as? String else { return nil }
            return MarkSoundEvent(id: id, at: (raw["at"] as? NSNumber)?.doubleValue ?? 0, fromEnd: raw["end"] as? Bool ?? false)
        }
        sound = MarkSound(texture: (dictionary["texture"] as? String).flatMap(DrawingSoundTexture.init(rawValue:)), events: events)
        delay = max(0, (dictionary["delay"] as? NSNumber)?.doubleValue ?? 0)
        duration = max(0, (dictionary["dur"] as? NSNumber)?.doubleValue ?? 0)
    }
}

/// Decides what a mark sounds like, in the bridge's order, and remembers the cards drawn so far.
///
/// Call it only for paced marks: unpaced whole-card renders are silent because the bridge returns early for them.
public struct MarkSoundClassifier: Sendable {
    /// A stroke's middle may sit this far outside a card and still count as on it.
    public static let cardMargin = 12.0

    private static let sfxNames: Set<String> = ["tada", "ding", "nope", "stamp", "sparkle", "whoosh", "boing", "page-turn"]
    private static let pillRoles: Set<String> = ["label", "num", "cheer", "button"]
    private static let strokeKinds: Set<String> = ["line", "circle", "ellipse", "rect", "poly", "path", "arrow", "molecule"]

    public private(set) var drawnCardBoxes: [SoundBox] = []

    public init() {}

    public mutating func reset() {
        drawnCardBoxes = []
    }

    /// Records the mark if it is a card, then classifies it. Returns nil when the mark makes no sound.
    public mutating func classify(_ mark: MarkSoundInput) -> MarkSound? {
        if mark.isCardMark, let box = mark.box {
            drawnCardBoxes.append(box)
        }
        let sound = sound(of: mark)
        return sound.isSilent ? nil : sound
    }

    private mutating func sound(of mark: MarkSoundInput) -> MarkSound {
        var events: [MarkSoundEvent] = []
        if mark.role == "sfx" {
            if let name = mark.payload, Self.sfxNames.contains(name) {
                events.append(MarkSoundEvent(id: name))
            }
            return MarkSound(events: events)
        }
        if let id = mark.sound {
            events.append(MarkSoundEvent(id: id, at: id == "tape" ? 0.12 : 0))
        }
        if mark.kind == "edit" {
            switch mark.editOperation {
            case "erase":
                return MarkSound(texture: .eraser, events: events)
            case "move", "moveTo", "scale":
                events.append(MarkSoundEvent(id: "slide"))
            case "startOver":
                drawnCardBoxes = []
                events.append(MarkSoundEvent(id: "page-clear"))
            case "highlight":
                events.append(MarkSoundEvent(id: "highlighter"))
            default:
                break
            }
            return MarkSound(events: events)
        }
        switch mark.role {
        case "type": events.append(MarkSoundEvent(id: "type-keys"))
        case "copy": events.append(MarkSoundEvent(id: "copy-tick"))
        case "target", "hover": events.append(MarkSoundEvent(id: "target-ping"))
        default: break
        }
        if mark.kind == "part3d" { events.append(MarkSoundEvent(id: "build-3d")) }
        if mark.kind == "highlight" { events.append(MarkSoundEvent(id: "highlighter")) }
        if mark.kind == "text" {
            let isPill = mark.role.map(Self.pillRoles.contains) ?? false
            return MarkSound(texture: isPill || Self.isBlank(mark.text) ? nil : .writing, events: events)
        }
        guard let kind = mark.kind, Self.strokeKinds.contains(kind), !mark.outlineDisabled else {
            return MarkSound(events: events)
        }
        if kind == "arrow" || mark.hasHead {
            events.append(MarkSoundEvent(id: "pen-flick", at: -0.04, fromEnd: true))
        }
        return MarkSound(texture: isOnDrawnCard(mark.box) ? .pencil : .felt, events: events)
    }

    private func isOnDrawnCard(_ box: SoundBox?) -> Bool {
        guard let box else { return false }
        let centerX = (box.minX + box.maxX) / 2
        let centerY = (box.minY + box.maxY) / 2
        let margin = Self.cardMargin
        return drawnCardBoxes.contains { card in
            centerX >= card.minX - margin && centerX <= card.maxX + margin
                && centerY >= card.minY - margin && centerY <= card.maxY + margin
        }
    }

    /// JavaScript's `trim()` character set, which differs from `whitespacesAndNewlines` at U+0085 and U+FEFF.
    private static func isBlank(_ text: String?) -> Bool {
        (text ?? "").unicodeScalars.allSatisfy { scalar in
            scalar.properties.generalCategory == .spaceSeparator
                || [0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x2028, 0x2029, 0xFEFF].contains(scalar.value)
        }
    }
}
