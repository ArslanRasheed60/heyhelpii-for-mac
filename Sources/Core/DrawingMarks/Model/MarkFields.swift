import CoreGraphics
import Foundation

/// One option key's route into and out of a mark.
private struct MarkField {
    let read: (Mark) -> MarkValue?
    let write: (inout Mark, MarkValue) -> Void

    static func number(_ path: WritableKeyPath<Mark, Double?>) -> MarkField {
        MarkField(read: { $0[keyPath: path].map { .number($0) } }, write: { mark, value in
            mark[keyPath: path] = value.isNull ? nil : value.numberValue
        })
    }

    static func string(_ path: WritableKeyPath<Mark, String?>) -> MarkField {
        MarkField(read: { $0[keyPath: path].map { .string($0) } }, write: { mark, value in
            mark[keyPath: path] = value.isNull ? nil : value.stringValue
        })
    }

    /// Only a literal `false` reads as false: programs test it with `=== false`, `!== false` or plain truthiness.
    static func flag(_ path: WritableKeyPath<Mark, Bool?>) -> MarkField {
        MarkField(read: { $0[keyPath: path].map { .bool($0) } }, write: { mark, value in
            if case .bool(let b) = value { mark[keyPath: path] = b } else { mark[keyPath: path] = value.isTruthy ? true : nil }
        })
    }

    static func point(_ path: WritableKeyPath<Mark, CGPoint?>) -> MarkField {
        MarkField(read: { $0[keyPath: path].map { MarkValue($0) } }, write: { mark, value in mark[keyPath: path] = value.asPoint })
    }

    static func box(_ path: WritableKeyPath<Mark, Box?>) -> MarkField {
        MarkField(read: { $0[keyPath: path].map(\.asValue) }, write: { mark, value in mark[keyPath: path] = Box(value) })
    }

    static func value(_ path: WritableKeyPath<Mark, MarkValue?>) -> MarkField {
        MarkField(read: { $0[keyPath: path] }, write: { mark, value in mark[keyPath: path] = value.isNull ? nil : value })
    }
}

private let markFields: [String: MarkField] = [
    "do": MarkField(read: { .string($0.kind.rawValue) }, write: { mark, value in mark.kind = MarkKind(rawValue: value.stringValue) }),
    "pts": MarkField(read: { mark in mark.pts.map { .array($0.map { MarkValue($0) }) } }, write: { mark, value in
        mark.pts = value.asArray?.compactMap(\.asPoint)
    }),
    "at": .point(\.at), "r": .number(\.r), "rx": .number(\.rx), "ry": .number(\.ry), "w": .number(\.w), "h": .number(\.h), "rot": .number(\.rot),
    "d": .string(\.d), "shift": .point(\.shift), "smooth": .flag(\.smooth), "close": .flag(\.close),
    "text": .string(\.text), "link": .string(\.link), "style": .string(\.style), "size": .number(\.size),
    "weight": MarkField(read: { mark in mark.weight.map { Double($0.label).map(MarkValue.number) ?? .string($0.label) } }, write: { mark, value in
        mark.weight = value.isTruthy ? TextWeight(label: value.stringValue) : nil
    }),
    "anchor": MarkField(read: { mark in mark.anchor.map { .string($0.rawValue) } }, write: { mark, value in
        mark.anchor = value.asString.flatMap(TextAnchor.init(rawValue:))
    }),
    "baseline": .string(\.baseline), "top": .flag(\.top),
    "fit": MarkField(read: { mark in mark.fit.map { MarkValue($0.height.isFinite ? [$0.width, $0.height] : [$0.width]) } }, write: { mark, value in
        guard value.isTruthy, let list = value.asArray, let width = list.first?.numberValue else {
            mark.fit = nil
            return
        }
        mark.fit = TextFit(width, list.count > 1 ? list[1].numberValue ?? .infinity : .infinity)
    }),
    "wrap": .number(\.wrap), "lineHeight": .number(\.lineHeight), "place": .flag(\.place), "knockout": .flag(\.knockout),
    "tone": .string(\.tone), "fill": .string(\.fill), "fillAlpha": .number(\.fillAlpha), "alpha": .number(\.alpha),
    "brush": MarkField(read: { mark in mark.brush.map { .string($0.rawValue) } }, write: { mark, value in
        mark.brush = value.asString.flatMap(Brush.init(rawValue:))
    }),
    "outline": .flag(\.outline), "wash": .flag(\.wash), "wobble": .number(\.wobble), "bow": .string(\.bow), "jitter": .number(\.jitter), "taper": .number(\.taper),
    "glow": MarkField(read: { mark in mark.glow.map { MarkValue([$0.opacity, $0.radius]) } }, write: { mark, value in
        guard let list = value.asArray, list.count == 2, let opacity = list[0].numberValue, let radius = list[1].numberValue, opacity.isFinite, radius.isFinite else {
            mark.glow = nil
            return
        }
        mark.glow = GlowSpec(opacity: opacity, radius: radius)
    }),
    "dash": MarkField(read: { mark in
        switch mark.dash {
        case .none: return nil
        case .automatic: return .bool(true)
        case .length(let l): return .number(l)
        }
    }, write: { mark, value in
        if !value.isTruthy { mark.dash = nil } else if let n = value.asNumber { mark.dash = .length(n) } else { mark.dash = .automatic }
    }),
    "dashGap": .number(\.dashGap),
    "marquee": MarkField(read: { mark in mark.marquee.map { MarkValue([$0.x, $0.y, $0.w, $0.h, $0.radius]) } }, write: { mark, value in
        guard let list = value.asArray else {
            mark.marquee = nil
            return
        }
        let n = list.map { $0.numberValue ?? 0 } + [0, 0, 0, 0, 0]
        mark.marquee = MarqueeBox(x: n[0], y: n[1], w: n[2], h: n[3], radius: n[4])
    }),
    "head": .number(\.head), "headAngle": .number(\.headAngle),
    "bend": MarkField(read: { mark in
        switch mark.bend {
        case .none: return nil
        case .automatic: return .bool(true)
        case .amount(let a): return .number(a)
        }
    }, write: { mark, value in
        if !value.isTruthy { mark.bend = nil } else if case .bool = value { mark.bend = .automatic } else { mark.bend = .amount(value.numberValue ?? 0) }
    }),
    "label": .string(\.label), "labelDx": .number(\.labelDx), "labelDy": .number(\.labelDy), "labelSize": .number(\.labelSize), "under": .flag(\.under),
    "role": MarkField(read: { mark in mark.role.map { .string($0.rawValue) } }, write: { mark, value in
        mark.role = value.isTruthy ? MarkRole(rawValue: value.stringValue) : nil
    }),
    "together": .flag(\.together), "snd": .string(\.snd), "step": .number(\.step),
    "turn": MarkField(read: { mark in mark.turn.map { .number(Double($0)) } }, write: { mark, value in mark.turn = value.numberValue.map { Int($0) } }),
    "say": .string(\.say), "piece": .string(\.piece), "payload": .string(\.payload), "ring": .number(\.ring), "box": .box(\.box),
    "tieTo": MarkField(read: { mark in mark.tieTo.map { MarkValue([$0.box.x, $0.box.y, $0.box.w, $0.box.h, $0.gap, $0.pad]) } }, write: { mark, value in
        guard let list = value.asArray, list.count >= 4, let box = Box(value) else {
            mark.tieTo = nil
            return
        }
        mark.tieTo = TieTarget(box: box, gap: list.count > 4 ? list[4].numberValue ?? 0 : 0, pad: list.count > 5 ? list[5].numberValue ?? 0 : 0)
    }),
    "onWindow": .point(\.onWindow), "sourceLine": .number(\.sourceLine), "sourceSize": .number(\.sourceSize), "sourcePlate": .flag(\.sourcePlate),
    "inner": .box(\.inner), "header": .number(\.header), "pad": .number(\.pad), "title": .string(\.title), "board": .string(\.board), "bg": .string(\.bg),
    "tint": .string(\.tint), "tintAlpha": .number(\.tintAlpha), "query": .string(\.query), "smiles": .string(\.smiles), "bond": .number(\.bond),
    "id": .string(\.id), "stage": .string(\.stage), "kind": .string(\.partKind), "pos": .value(\.pos), "rotate3": .value(\.rotate3), "scale3": .value(\.scale3),
    "material": .value(\.material), "parent": .string(\.parent), "params": .value(\.params), "three": .value(\.three), "recipe": .value(\.recipe),
    "name": .string(\.name), "copyOf": .value(\.copyOf), "point": .value(\.point), "follow": .value(\.follow), "side": .value(\.side), "ink": .string(\.ink),
    "card": .value(\.card), "cardWindow": .box(\.cardWindow), "camera": .value(\.camera), "look": .value(\.look),
    "op": MarkField(read: { mark in mark.motion }, write: { mark, value in mark.motion = value.isNull ? nil : value }),
]

extension Mark {
    /// `Object.assign(mark, options)`: every key overrides what is there, `null` clears it, and an unknown key is kept in `extra`.
    public mutating func apply(_ options: MarkOptions) {
        for field in options.fields {
            if let route = markFields[field.key] {
                route.write(&self, field.value)
            } else {
                var kept = extra ?? MarkOptions()
                kept[field.key] = field.value
                extra = kept
            }
        }
    }

    /// The mark's program-visible fields, keyed as the program writes them.
    public var asValue: MarkValue {
        var out = MarkOptions()
        for key in markFields.keys.sorted() {
            if let value = markFields[key]?.read(self) { out[key] = value }
        }
        if let extra { out = out.merging(extra) }
        return .object(out)
    }
}
