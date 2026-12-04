import CoreGraphics
import Foundation

/// Marks where the app acts: invisible host spots that draw nothing. Sentinels at `(2,2)`, `(4,2)`, `(6,2)`, `(8,2)`
/// are meaningless coordinates.
extension MarkCanvas {
    private mutating func spot(_ x: Double, _ y: Double, role: MarkRole, payload: String, _ extra: MarkOptions = [:]) throws -> Mark {
        var o: MarkOptions = ["tone": .string(InkPalette.lightText), "fillAlpha": 0, "outline": false, "role": .string(role.rawValue), "payload": .string(payload)]
        o = o.merging(extra)
        return try dot(x, y, 0.1, o)
    }

    /// Text into the field at `x, y`; never presses Return.
    @discardableResult
    public mutating func typeText(_ x: Double, _ y: Double, _ text: String?) throws -> Mark { try spot(x, y, role: .type, payload: text ?? "") }

    /// Exact text onto the clipboard.
    @discardableResult
    public mutating func copyText(_ text: String?) throws -> Mark { try spot(2, 2, role: .copy, payload: text ?? "") }

    /// A web page opened as this line is heard.
    @discardableResult
    public mutating func openPage(_ url: String?) throws -> Mark { try spot(4, 2, role: .open, payload: url ?? "") }

    /// Work given to one of the user's agents: an object as written, or `{task}` for anything else.
    @discardableResult
    public mutating func handOff(_ o: MarkValue?) throws -> Mark {
        let payload: MarkValue
        if case .object? = o { payload = o! } else if case .array? = o { payload = o! } else { payload = ["task": .string(o.map { $0.isNull ? "" : $0.stringValue } ?? "")] }
        return try spot(6, 2, role: .handoff, payload: payload.jsonString)
    }

    /// A sound as the next mark lands. Only named accents play.
    @discardableResult
    public mutating func sfx(_ name: String?) throws -> Mark { try spot(8, 2, role: .sfx, payload: name ?? "") }

    // MARK: Tour

    @discardableResult
    public mutating func tourJob(_ o: MarkValue?) throws -> Mark {
        let payload: MarkValue
        if case .object? = o { payload = o! } else if case .array? = o { payload = o! } else { payload = ["title": .string(o.map { $0.isNull ? "" : $0.stringValue } ?? "")] }
        return try spot(6, 2, role: .tourJob, payload: payload.jsonString)
    }

    @discardableResult
    public mutating func tuckJobs() throws -> Mark { try spot(6, 2, role: .tourTuck, payload: "tuck") }

    @discardableResult
    public mutating func showNotch(_ o: MarkOptions = [:]) throws -> Mark { try spot(6, 2, role: .tourNotch, payload: o.isTruthy("apps") ? "apps" : "notch") }

    @discardableResult
    public mutating func fadeAway() throws -> Mark { try spot(6, 2, role: .tourFade, payload: "fade") }

    /// Pills after the voice ends: `[text, plan]`, `{text, plan or ask}` or a string. Entries without text are dropped.
    @discardableResult
    public mutating func nextQuestions(_ list: [MarkValue]) throws -> Mark {
        let entries: [MarkValue] = list.compactMap { q in
            let text: String, plan: String
            switch q {
            case .array(let pair):
                text = pair.first.flatMap { $0.isTruthy ? $0.stringValue : nil } ?? ""
                plan = pair.count > 1 && pair[1].isTruthy ? pair[1].stringValue : ""
            case .object(let o):
                text = o.truthyString("text") ?? ""
                plan = o.truthyString("plan") ?? o.truthyString("ask") ?? ""
            default:
                text = q.isTruthy ? q.stringValue : ""
                plan = ""
            }
            return text.isEmpty ? nil : ["text": .string(text), "plan": .string(plan)]
        }
        return try spot(6, 2, role: .tourAsks, payload: MarkValue.array(entries).jsonString)
    }

    // MARK: Button

    /// A real button for the user's likely next step, top-left at `x, y`, moved clear of the ink. Nil for empty text or
    /// an action with no kind.
    @discardableResult
    public mutating func button(_ x: Double, _ y: Double, _ text: String?, _ action: MarkOptions = [:]) throws -> Box? {
        try makeButton(free: CGPoint(x: x, y: y), anchor: nil, text: text, action: action)
    }

    /// The anchored form: centred on the box's bottom edge, half over it, like a price tag. No ink test.
    @discardableResult
    public mutating func button(on anchor: Box, _ text: String?, _ action: MarkOptions = [:]) throws -> Box? {
        try makeButton(free: nil, anchor: anchor, text: text, action: action)
    }

    private mutating func makeButton(free: CGPoint?, anchor: Box?, text rawText: String?, action: MarkOptions) throws -> Box? {
        let str = JS.trim(rawText ?? "")
        if str.isEmpty { return nil }
        let kind: String
        if action.isTruthy("open") {
            kind = "open"
        } else if action.isTruthy("copy") {
            kind = "copy"
        } else if action.isTruthy("ask") {
            kind = "ask"
        } else if action.isTruthy("handOff") {
            kind = "handoff"
        } else if action.isTruthy("card") {
            kind = "card"
        } else {
            return nil
        }
        let textSize = pt(13)
        let (pw, h) = Placement.pillSize(str, size: textSize)
        let w = JS.round(pw + textSize * 1.6), hh = JS.round(h * 1.25)
        let box: Box
        if let anchor {
            box = clampBox(Box(anchor.x + anchor.w / 2 - w / 2, anchor.y + anchor.h - hh / 2, w, hh))
        } else {
            let start = clampBox(Box(Double(free!.x), Double(free!.y), w, hh))
            box = Placement.buttonClearOfInk(start, ink: inkBoxes, pills: pills, config: config)
        }
        pills.append(box)
        var payload: MarkOptions = ["text": .string(str), "kind": .string(kind)]
        payload["value"] = action[kind == "handoff" ? "handOff" : kind] ?? .null
        _ = try spot(box.x, box.y, role: .button, payload: MarkValue.object(payload).jsonString, ["box": box.asValue])
        return box
    }

    // MARK: Job ticket

    /// One job as a little hand-drawn ticket; `x, y` is its top-left.
    @discardableResult
    public mutating func jobTicket(_ rawX: Double, _ rawY: Double, _ o: MarkOptions = [:]) throws -> JobTicketResult {
        let steps = (o["steps"]?.asArray ?? []).map { $0.isTruthy ? JS.trim($0.stringValue) : "" }.filter { !$0.isEmpty }.prefix(3).map { String($0) }
        let w = o.truthyNumber("w") ?? 310, h = o.truthyNumber("h") ?? 122, stub = 92.0, r = 12.0
        let colour = o.truthyString("color")
        let tint = palette.paper(named: colour) ?? colour ?? palette.paper(named: "mint")!
        let p = clearOfFigures(rawX, rawY, w, h + 20)
        let x = Double(p.x), y = Double(p.y)
        let card = HandGeometry.roundRect(x, y, w, h, r)
        try poly(card.map { CGPoint(x: Double($0.x) + 1, y: Double($0.y) + 5) }, ["fill": "ink", "fillAlpha": 0.12, "outline": false, "wash": false, "role": "paper", "together": true])
        try poly(card, ["fill": "#FFFDF7", "fillAlpha": 1, "outline": false, "wash": false, "role": "paper", "snd": "paper-place"])
        var stubPts = [CGPoint(x: x + stub, y: y)]
        for k in 0...6 {
            let a = -Double.pi / 2 - Double(k) * Double.pi / 12
            stubPts.append(CGPoint(x: x + r + cos(a) * r, y: y + r + sin(a) * r))
        }
        for k in 0...6 {
            let a = Double.pi - Double(k) * Double.pi / 12
            stubPts.append(CGPoint(x: x + r + cos(a) * r, y: y + h - r + sin(a) * r))
        }
        stubPts.append(CGPoint(x: x + stub, y: y + h))
        try poly(stubPts, ["fill": .string(tint), "fillAlpha": 1, "outline": false, "wash": false, "role": "paper", "together": true])
        try poly(card, ["tone": "ink", "size": 1.8, "fillAlpha": 0, "wash": false, "role": "paper"])
        try line([CGPoint(x: x + stub, y: y + 10), CGPoint(x: x + stub, y: y + h - 10)], ["tone": "grey", "size": 1.6, "dash": true, "smooth": false])
        if let photo = o.truthyString("photo") {
            let ps = stub - 26, px = x + 13, py = y + 10
            try poly(HandGeometry.corners(px - 3, py - 3, ps + 6, ps + 6).map { CGPoint(x: Double($0.x) + 1, y: Double($0.y) + 2) }, ["fill": "ink", "fillAlpha": 0.14, "outline": false, "wash": false, "role": "paper", "together": true])
            try poly(HandGeometry.corners(px - 3, py - 3, ps + 6, ps + 6), ["fill": "#FFFFFF", "fillAlpha": 1, "outline": false, "wash": false, "role": "paper", "snd": "photo-drop"])
            try image(px, py, ps, ps, ["query": .string((o.isTruthy("web") ? "web: " : "") + photo), "r": 2, "rot": 0, "role": "photo"])
        } else {
            try jobIcon(o.truthyString("icon"), cx: x + stub / 2, cy: y + h / 2 - 12, s: 40)
        }
        if let time = o.truthyString("time") {
            try text(x + stub / 2, y + h - 12, time, ["style": "caps", "size": 12, "tone": "ink", "anchor": "middle", "fit": MarkValue([stub - 10, 16]), "place": false])
        }
        let bx = x + stub + 18, bw = w - stub - 30
        try text(bx, y + 40, o.truthyString("title") ?? "", ["style": "title", "size": 22, "tone": "ink", "fit": MarkValue([bw, 30]), "place": false])
        if !steps.isEmpty {
            var shown = steps.map { step -> String in
                var t = step
                while t.hasSuffix(".") { t.removeLast() }
                return t
            }
            let joined = { (list: [String]) in "I'll " + list.joined(separator: " \u{00B7} ") }
            while shown.count > 1, JS.length(joined(shown)) > 52 { shown.removeLast() }
            try text(bx, y + 62, joined(shown), ["style": "hand", "size": 16, "tone": "grey", "fit": MarkValue([bw, 40]), "baseline": "alphabetic", "place": false])
        }
        var buttonBox: Box?
        if let handOff = o["handOff"], handOff.isTruthy {
            buttonBox = try button(on: Box(x + stub, y, w - stub, h), o.truthyString("button") ?? o.truthyString("title") ?? "Start", ["handOff": handOff])
        }
        return JobTicketResult(box: Box(x, y, w, h), button: buttonBox)
    }

    /// The hand-drawn stub icons. An unknown or missing name uses `spark`.
    private mutating func jobIcon(_ name: String?, cx: Double, cy: Double, s: Double) throws {
        let pen: MarkOptions = ["tone": "ink", "size": 2.4, "smooth": false]
        let P = { (dx: Double, dy: Double) in CGPoint(x: cx + dx * s, y: cy + dy * s) }
        func with(_ extra: MarkOptions) -> MarkOptions { pen.merging(extra) }
        switch name {
        case "search":
            try circle(cx - s * 0.12, cy - s * 0.12, s * 0.3, pen)
            try line([P(0.1, 0.1), P(0.42, 0.42)], with(["size": 3.2]))
        case "reviews":
            for (dx, dy) in [(-0.28, -0.28), (0.05, -0.38)] {
                let r = s * 0.17
                let star = (0..<10).map { k in MarkMath.polar(cx + dx * s, cy + dy * s, k % 2 == 1 ? r * 0.45 : r, -Double.pi / 2 + Double(k) * Double.pi / 5) }
                try poly(star, ["tone": "ink", "size": 1.8, "fill": "sun", "fillAlpha": 0.9])
            }
            try circle(cx + s * 0.02, cy + s * 0.08, s * 0.24, pen)
            try line([P(0.2, 0.26), P(0.44, 0.48)], with(["size": 3.2]))
        case "page":
            try rect(cx - s * 0.48, cy - s * 0.36, s * 0.96, s * 0.72, with(["fill": "white", "fillAlpha": 0.9]))
            try line([P(-0.48, -0.18), P(0.48, -0.18)], pen)
            try rect(cx - s * 0.32, cy - s * 0.04, s * 0.36, s * 0.22, ["tone": "ink", "size": 1.6, "fill": "sky", "fillAlpha": 0.8])
            try line([CGPoint(x: cx + s * 0.12, y: cy), CGPoint(x: cx + s * 0.34, y: cy)], ["tone": "grey", "size": 2, "smooth": false])
            try line([P(0.12, 0.12), P(0.28, 0.12)], ["tone": "grey", "size": 2, "smooth": false])
        case "people":
            for (dx, k) in [(-0.2, 1.0), (0.22, 0.85)] {
                try circle(cx + dx * s, cy - s * 0.2 * k, s * 0.13 * k, with(["fill": "peach", "fillAlpha": 0.9]))
                try curve([CGPoint(x: cx + dx * s - s * 0.22 * k, y: cy + s * 0.34), CGPoint(x: cx + dx * s, y: cy + s * 0.02), CGPoint(x: cx + dx * s + s * 0.22 * k, y: cy + s * 0.34)], ["tone": "ink", "size": 2.4])
            }
        case "mail":
            try rect(cx - s * 0.46, cy - s * 0.3, s * 0.92, s * 0.6, with(["fill": "white", "fillAlpha": 0.9]))
            try line([P(-0.46, -0.3), CGPoint(x: cx, y: cy + s * 0.06), P(0.46, -0.3)], pen)
            try line([P(0.26, -0.52), P(0.5, -0.52), P(0.4, -0.42)], ["tone": "ink", "size": 1.8, "smooth": false])
        case "chart":
            try line([P(-0.45, -0.4), P(-0.45, 0.38), P(0.46, 0.38)], pen)
            for (k, bar) in [(0.22, "sky"), (0.42, "mint"), (0.66, "leaf")].enumerated() {
                try rect(cx - s * 0.32 + Double(k) * s * 0.26, cy + s * 0.38 - s * bar.0, s * 0.18, s * bar.0, ["tone": "ink", "size": 1.6, "fill": .string(bar.1), "fillAlpha": 0.85])
            }
        case "list":
            for k in 0..<3 {
                let y0 = cy - s * 0.3 + Double(k) * s * 0.3
                try rect(cx - s * 0.44, y0 - s * 0.09, s * 0.18, s * 0.18, ["tone": "ink", "size": 1.8])
                try line([CGPoint(x: cx - s * 0.16, y: y0), CGPoint(x: cx + s * (0.44 - Double(k) * 0.1), y: y0)], ["tone": "grey", "size": 2.2, "smooth": false])
            }
            try line([P(-0.42, -0.31), P(-0.36, -0.25), P(-0.24, -0.42)], ["tone": "leaf", "size": 2.4, "smooth": false])
        case "map":
            try poly([CGPoint(x: cx, y: cy + s * 0.46), P(-0.3, -0.02), P(-0.3, -0.2), P(-0.18, -0.4), CGPoint(x: cx, y: cy - s * 0.46), P(0.18, -0.4), P(0.3, -0.2), P(0.3, -0.02)],
                     ["tone": "ink", "size": 2.2, "fill": "coral", "fillAlpha": 0.85, "smooth": true])
            try circle(cx, cy - s * 0.16, s * 0.1, ["tone": "ink", "size": 1.8, "fill": "white", "fillAlpha": 1])
        case "code":
            try line([P(-0.18, -0.3), CGPoint(x: cx - s * 0.46, y: cy), P(-0.18, 0.3)], pen)
            try line([P(0.18, -0.3), CGPoint(x: cx + s * 0.46, y: cy), P(0.18, 0.3)], pen)
            try line([P(0.08, -0.38), P(-0.08, 0.38)], ["tone": "ink", "size": 2, "smooth": false])
        case "calendar":
            try rect(cx - s * 0.42, cy - s * 0.32, s * 0.84, s * 0.74, with(["fill": "white", "fillAlpha": 0.9]))
            try rect(cx - s * 0.42, cy - s * 0.32, s * 0.84, s * 0.2, ["tone": "ink", "size": 2, "fill": "coral", "fillAlpha": 0.85])
            for (dx, dy) in [(-0.2, 0.06), (0.04, 0.06), (0.26, 0.06), (-0.2, 0.24), (0.04, 0.24)] {
                try dot(cx + dx * s, cy + dy * s, 2.2, ["tone": "ink"])
            }
        case "chat":
            try poly([P(-0.44, -0.32), P(0.44, -0.32), P(0.44, 0.18), P(-0.1, 0.18), P(-0.3, 0.38), P(-0.26, 0.18), P(-0.44, 0.18)], with(["fill": "white", "fillAlpha": 0.9]))
            try line([P(-0.28, -0.12), P(0.28, -0.12)], ["tone": "grey", "size": 2, "smooth": false])
            try line([P(-0.28, 0.02), P(0.12, 0.02)], ["tone": "grey", "size": 2, "smooth": false])
        default:
            let star = (0..<8).map { k in MarkMath.polar(cx, cy, k % 2 == 1 ? s * 0.16 : s * 0.46, -Double.pi / 2 + Double(k) * Double.pi / 4) }
            try poly(star, ["tone": "ink", "size": 2, "fill": "sun", "fillAlpha": 0.9])
        }
    }

    // MARK: Dream medal

    /// A goal as it will look when it comes true; `x, y` is the medallion's centre.
    @discardableResult
    public mutating func dreamMedal(_ rawX: Double, _ rawY: Double, _ big: String?, _ o: MarkOptions = [:]) throws -> PieceBox {
        let R = 62.0
        let gold = o.truthyString("color") ?? "sun"
        let cleared = clearOfFigures(rawX - R - 42, rawY - R - 42, 2 * R + 84, 2 * R + 122)
        let x = Double(cleared.x) + R + 42, y = Double(cleared.y) + R + 42
        try circle(x, y, R + 42, ["fill": "#FFF6D6", "fillAlpha": 0.95, "outline": false, "wash": false, "role": "paper"])
        try circle(x, y, R + 42, ["tone": "sun", "size": 1.6, "fillAlpha": 0, "dash": true])
        let rays = (0..<16).map { k -> String in
            let a = Double(k) * Double.pi / 8
            let p0 = MarkMath.polar(x, y, R + 12, a), p1 = MarkMath.polar(x, y, R + (k % 2 == 1 ? 26 : 36), a)
            return "M\(JS.string(Double(p0.x))),\(JS.string(Double(p0.y))) L\(JS.string(Double(p1.x))),\(JS.string(Double(p1.y)))"
        }.joined(separator: " ")
        try path(rays, ["tone": "sun", "size": 3])
        try circle(x + 2, y + 5, R, ["fill": "ink", "fillAlpha": 0.16, "outline": false, "wash": false, "together": true])
        try circle(x, y, R, ["fill": .string(gold), "fillAlpha": 1, "tone": "ink", "size": 2.4, "wash": false, "snd": "sparkle"])
        try circle(x, y, R - 10, ["tone": "#B7791F", "size": 2, "fillAlpha": 0])
        let s = JS.trim(big ?? "")
        let length = JS.length(s)
        try text(x, y + (length <= 2 ? 18 : 12), s, ["style": "title", "size": .number(length <= 2 ? 54 : length <= 4 ? 40 : 30), "tone": "ink", "anchor": "middle", "fit": MarkValue([2 * R - 24, 70]), "place": false])
        if let caption = o.truthyString("caption") {
            let cw = Swift.max(150, Double(JS.length(caption)) * 9 + 50), ry = y + R + 10, rh = 34.0
            let ribbon = [CGPoint(x: x - cw / 2 - 14, y: ry + 4), CGPoint(x: x - cw / 2, y: ry), CGPoint(x: x + cw / 2, y: ry), CGPoint(x: x + cw / 2 + 14, y: ry + 4),
                          CGPoint(x: x + cw / 2, y: ry + rh / 2 + 2), CGPoint(x: x + cw / 2 + 14, y: ry + rh), CGPoint(x: x - cw / 2 - 14, y: ry + rh), CGPoint(x: x - cw / 2, y: ry + rh / 2 + 2)]
            try poly(ribbon, ["fill": "coral", "fillAlpha": 1, "tone": "ink", "size": 2, "wash": false, "smooth": false])
            try text(x, ry + rh / 2 + 7, caption, ["style": "hand", "size": 19, "tone": "#FFFFFF", "anchor": "middle", "fit": MarkValue([cw - 10, rh - 6]), "place": false])
        }
        return PieceBox(box: Box(x - R - 42, y - R - 42, 2 * R + 84, 2 * R + 122))
    }
}
