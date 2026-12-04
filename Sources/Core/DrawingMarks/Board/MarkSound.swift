import Foundation

/// What a mark sounds like, mark side only: a texture that follows the ink, and named events. What is audible is the
/// sound mixer's call.
public struct MarkSound: Sendable, Hashable {
    public struct Event: Sendable, Hashable {
        public var id: String
        /// Seconds after the mark starts; from its end when `fromEnd` is set.
        public var at: Double?
        public var fromEnd = false

        public init(id: String, at: Double? = nil, fromEnd: Bool = false) {
            self.id = id
            self.at = at
            self.fromEnd = fromEnd
        }
    }

    public static let accents: Set<String> = ["tada", "ding", "nope", "stamp", "sparkle", "whoosh", "boing", "page-turn"]
    private static let pillRoles: Set<MarkRole> = [.label, .num, .cheer, .button]
    private static let strokeKinds: Set<MarkKind> = [.line, .circle, .ellipse, .rect, .poly, .path, .arrow, .molecule]

    /// `felt`, `pencil`, `writing`, `eraser` or none.
    public var texture: String?
    public var events: [Event] = []
    /// When the mark starts, from now; `0.02` for a mark the app paints nothing for.
    public var delay = 0.0
    /// How long it takes; `0.4` for a mark the app paints nothing for.
    public var duration = 0.0

    public init(texture: String? = nil, events: [Event] = []) {
        self.texture = texture
        self.events = events
    }

    public var isEmpty: Bool { texture == nil && events.isEmpty }

    public static func of(_ m: Mark, drawnCardBoxes: [Edges]) -> MarkSound {
        var events: [Event] = []
        if m.role == .sfx {
            let name = m.payload ?? ""
            return MarkSound(events: accents.contains(name) ? [Event(id: name)] : [])
        }
        if let snd = m.snd { events.append(Event(id: snd, at: snd == "tape" ? 0.12 : 0)) }
        if m.kind == .edit {
            switch m.op?.kind {
            case .erase:
                return MarkSound(texture: "eraser", events: events)
            case .move, .moveTo, .scale:
                events.append(Event(id: "slide"))
            case .startOver:
                events.append(Event(id: "page-clear"))
            case .highlight:
                events.append(Event(id: "highlighter"))
            default:
                break
            }
            return MarkSound(events: events)
        }
        switch m.role {
        case .type: events.append(Event(id: "type-keys"))
        case .copy: events.append(Event(id: "copy-tick"))
        case .target, .hover: events.append(Event(id: "target-ping"))
        default: break
        }
        if m.kind == .part3d { events.append(Event(id: "build-3d")) }
        if m.kind == .highlight { events.append(Event(id: "highlighter")) }
        if m.kind == .text {
            let quiet = m.role.map(pillRoles.contains) ?? false
            return MarkSound(texture: quiet || JS.trim(m.text ?? "").isEmpty ? nil : "writing", events: events)
        }
        if !strokeKinds.contains(m.kind) || m.outline == false { return MarkSound(events: events) }
        let box = MarkBoxes.markBox(m)
        if m.kind == .arrow || m.head.truthy != nil { events.append(Event(id: "pen-flick", at: -0.04, fromEnd: true)) }
        var onCard = false
        if let box, let test = Placement.onCardTest(drawnCardBoxes) { onCard = test(box) }
        return MarkSound(texture: onCard ? "pencil" : "felt", events: events)
    }
}
