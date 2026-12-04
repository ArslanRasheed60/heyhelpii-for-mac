import CoreGraphics
import Foundation

/// Helpii's paper: windows, stickies, prints and credits, sized in raw canvas units.
extension MarkCanvas {
    private var shadow: MarkValue { .string(InkPalette.shadow) }

    // MARK: Window container

    /// `__win`: the box given is the writing area; the window grows around it and keeps on screen.
    mutating func windowCard(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ o: MarkOptions = [:], footer: Bool = false) throws {
        let head = pt(28), pad = pt(24)
        let outerX = Swift.max(2, x - pad), outerY = Swift.max(2, y - pad - head)
        let outerW = x + w + pad - outerX, outerH = y + h + pad - outerY
        if footer { boards.append(Box(x, y, w, h)) }
        let title = o.present("title").map { JS.prefix(JS.collapseWhitespace($0.stringValue), 60) } ?? ""
        let requested = o["board"]?.asString
        let board: String
        if let requested, ["dots", "grid", "plain"].contains(requested) {
            board = requested
        } else {
            board = o["grid"] == .bool(false) ? "plain" : "grid"
        }
        try window(outerX, outerY, outerW, outerH, [
            "header": .number(head), "pad": .number(pad), "inner": Box(x, y, w, h).asValue, "title": .string(title), "board": .string(board),
            "bg": .string(o.truthyString("bg") ?? palette.paperCard), "tint": .string(palette.washColour), "tintAlpha": .number(palette.washAlpha),
            "role": "paper", "snd": .string(o.truthyString("snd") ?? "paper-place"),
        ])
    }

    /// A window to draw a diagram, chart or picture on; returns the area under the heading.
    @discardableResult
    public mutating func paper(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ o: MarkOptions = [:]) throws -> PaperArea {
        let clean = { (key: String) -> String in o.present(key).map { JS.collapseWhitespace($0.stringValue) } ?? "" }
        let heading = clean("heading"), subtitle = clean("subtitle")
        var title = clean("title")
        if title.isEmpty { title = heading.split(separator: " ", omittingEmptySubsequences: false).count <= 5 ? heading : "" }
        var windowOptions: MarkOptions = ["title": .string(title)]
        if let board = o["board"] { windowOptions["board"] = board }
        if let grid = o["grid"] { windowOptions["grid"] = grid }
        try windowCard(x, y, w, h, windowOptions, footer: true)
        var top = y
        if !heading.isEmpty {
            try text(x, y + 20, heading, ["style": "title", "size": 26, "tone": "ink", "place": false, "fit": MarkValue([w, 34])])
            top = y + 20 + 26 * 0.3
        }
        if !subtitle.isEmpty {
            let baseline = !heading.isEmpty ? y + 50 : y + 14
            try text(x, baseline, subtitle, ["size": 18, "tone": "grey", "place": false, "fit": MarkValue([w, 24])])
            top = baseline + 18 * 0.3
        }
        if top > y { top += 32 }
        return PaperArea(x: x, y: top, w: w, h: Swift.max(40, y + h - top))
    }

    /// A short list in a window, its title on top of the board.
    public mutating func receipt(_ rawX: Double, _ rawY: Double, _ title: String, _ items: [String] = [], _ o: MarkOptions = [:]) throws {
        let w = o.truthyNumber("w") ?? 240, lh = 30.0, h = 48 + Double(items.count) * lh
        let p = clearOfFigures(rawX, rawY, w, h)
        let x = Double(p.x), y = Double(p.y)
        var options: MarkOptions = ["board": .string(o.truthyString("board") ?? "plain")]
        if let t = o["title"] { options["title"] = t }
        try windowCard(x, y, w, h, options)
        try text(x, y + 24, title, ["style": "title", "size": 20, "tone": "ink", "fit": MarkValue([w, 28])])
        for (i, item) in items.enumerated() {
            try text(x, y + 54 + Double(i) * lh, "\(i + 1). \(item)", ["style": "hand", "size": 19, "tone": "ink", "fit": MarkValue([w, lh])])
        }
    }

    /// A fact in a window, its source in the title bar.
    public mutating func clipping(_ rawX: Double, _ rawY: Double, _ w: Double, _ title: String, _ body: String, _ source: String? = nil, _ o: MarkOptions = [:]) throws {
        let h = o.truthyNumber("h") ?? 130
        let p = clearOfFigures(rawX, rawY, w, h)
        let x = Double(p.x), y = Double(p.y)
        var options: MarkOptions = ["board": .string(o.truthyString("board") ?? "plain")]
        if let source = source.truthy {
            options["title"] = .string(source)
        } else if let t = o["title"] {
            options["title"] = t
        }
        try windowCard(x, y, w, h, options)
        try text(x, y + 24, title, ["style": "title", "size": 20, "tone": "ink", "fit": MarkValue([w, 28])])
        try text(x, y + 52, body, ["style": "body", "size": 17, "tone": "grey", "fit": MarkValue([w, h - 56]), "baseline": "alphabetic"])
    }

    // MARK: Sticky and tape

    /// Torn ends, translucent, in the light gel tone.
    mutating func tape(_ cx: Double, _ cy: Double, _ w: Double, _ h: Double, degrees: Double) throws {
        let x = cx - w / 2, y = cy - h / 2, n = 4
        var left: [CGPoint] = [], right: [CGPoint] = []
        for i in 0...n {
            let odd = i % 2 == 1
            left.append(CGPoint(x: x + (odd ? 2.5 : 0), y: y + Double(i) * h / Double(n)))
            right.append(CGPoint(x: x + w - (odd ? 0 : 2.5), y: y + h - Double(i) * h / Double(n)))
        }
        try poly(HandGeometry.tilt(left.reversed() + right.reversed(), degrees: degrees),
                 ["fill": .string(palette.gelMid), "fillAlpha": 0.8, "outline": false, "wash": false, "role": "paper", "snd": "tape"])
    }

    /// Two soft shadows and the sheet, all tilted.
    private mutating func sheet(_ pts: [CGPoint], fill: String, degrees: Double, snd: String) throws {
        let lowered = { (dy: Double) in pts.map { CGPoint(x: Double($0.x), y: Double($0.y) + dy) } }
        try poly(HandGeometry.tilt(lowered(3), degrees: degrees), ["fill": "ink", "fillAlpha": 0.07, "outline": false, "wash": false, "role": "paper", "together": true])
        try poly(HandGeometry.tilt(lowered(1), degrees: degrees), ["fill": "ink", "fillAlpha": 0.08, "outline": false, "wash": false, "role": "paper", "together": true])
        try poly(HandGeometry.tilt(pts, degrees: degrees), ["fill": .string(fill), "fillAlpha": 1, "outline": false, "wash": false, "role": "paper", "snd": .string(snd)])
    }

    /// A note, a touch askew.
    public mutating func sticky(_ rawX: Double, _ rawY: Double, _ str: String, _ color: String = "butter", _ o: MarkOptions = [:]) throws {
        let s = o.truthyNumber("size") ?? 170
        let deg = o.present("tilt")?.numberValue ?? -2
        let c = palette.paper(named: color) ?? color
        let p = clearOfFigures(rawX, rawY, s, s)
        let x = Double(p.x), y = Double(p.y)
        let outline = [CGPoint(x: x, y: y), CGPoint(x: x + s, y: y), CGPoint(x: x + s, y: y + s - 24), CGPoint(x: x + s - 24, y: y + s), CGPoint(x: x, y: y + s)]
        try sheet(outline, fill: c, degrees: deg, snd: "sticky-press")
        let fold = [CGPoint(x: x + s - 24, y: y + s), CGPoint(x: x + s, y: y + s - 24), CGPoint(x: x + s - 20, y: y + s - 20)]
        try poly(HandGeometry.tilt(fold, degrees: deg), ["fill": "ink", "fillAlpha": 0.12, "outline": false])
        try tape(x + s * 0.5, y + 1, s * 0.4, 20, degrees: deg)
        try text(x + 16, y + 40, str, ["style": "hand", "size": .number(o.truthyNumber("textSize") ?? 22), "tone": "ink", "fit": MarkValue([s - 32, s - 50]), "rot": .number(deg), "baseline": "alphabetic"])
    }

    // MARK: Photo

    /// A real photo printed as a taped polaroid; `x, y, w, h` is the picture itself.
    @discardableResult
    public mutating func photo(_ rawX: Double, _ rawY: Double, _ w: Double, _ h: Double, _ query: String?, _ caption: String? = nil, _ o: MarkOptions = [:]) throws -> PieceBox {
        let subtitle = o["subtitle"]?.asString.map(JS.trim) ?? ""
        let hasSubtitle = !subtitle.isEmpty
        let strip = Swift.max(w * 0.24, pt(34))
        let size = Swift.min(Swift.max(strip * 0.42, 18), 30)
        let small = Swift.max(16, JS.round(size * 0.74))
        let captionAt = hasSubtitle ? strip * 0.5 : strip * 0.62
        let subtitleAt = captionAt + size * 0.3 + 5 + small * 0.75
        let bottom = hasSubtitle ? subtitleAt + small * 0.3 + strip * 0.2 : strip
        let side = Swift.max(pt(7), w * 0.055)
        let deg = o.present("tilt")?.numberValue ?? -2
        let cleared = clearOfFigures(rawX - side, rawY - side, w + 2 * side, h + side + bottom)
        let x = Double(cleared.x) + side, y = Double(cleared.y) + side
        let print = HandGeometry.corners(x - side, y - side, w + 2 * side, h + side + bottom)
        let centre = CGPoint(x: x + w / 2, y: y + (h + bottom - side) / 2)
        let turn = { (p: CGPoint) in MarkMath.rotate(p, about: centre, by: deg * Double.pi / 180) }
        let shadowOffset = CGPoint(x: pt(1.5), y: pt(4))
        try poly(print.map { turn(CGPoint(x: Double($0.x) + Double(shadowOffset.x), y: Double($0.y) + Double(shadowOffset.y))) },
                 ["fill": shadow, "fillAlpha": 0.2, "outline": false, "wash": false, "role": "paper", "together": true])
        try poly(print.map(turn), ["fill": .string(palette.paperPrint), "fillAlpha": 1, "outline": false, "wash": false, "role": "paper", "together": true, "snd": "photo-drop"])
        let picture = turn(CGPoint(x: x + w / 2, y: y + h / 2))

        var from = ""
        if let page = o["from"]?.asString, page.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) != nil { from = JS.trim(page) }
        if !from.isEmpty, photoPages.contains(from) { from = "" }
        if !from.isEmpty { photoPages.insert(from) }
        let name = query.truthy ?? caption.truthy ?? ""
        let searched = (o.isTruthy("noPeople") ? "nopeople: " : "") + (!from.isEmpty ? "page: " + from + " :: " + name : (o.isTruthy("web") ? "web: " : "") + name)
        try image(Double(picture.x) - w / 2, Double(picture.y) - h / 2, w, h, ["query": .string(searched), "r": .number(pt(1)), "rot": .number(deg), "role": "photo"])

        let tapeW = Swift.min(w * 0.42, pt(80)), tapeH = pt(18)
        let tapeCentre = turn(CGPoint(x: x + w / 2, y: y - side))
        try tape(Double(tapeCentre.x), Double(tapeCentre.y) - tapeH * 0.05, tapeW, tapeH, degrees: deg + 3)
        if let caption = caption.truthy {
            let c = turn(CGPoint(x: x + w / 2, y: y + h + captionAt))
            try text(Double(c.x), Double(c.y), caption, ["style": "hand", "size": .number(size), "tone": "ink", "anchor": "middle", "fit": MarkValue([w, strip * 0.8]), "rot": .number(deg), "place": false, "role": "photo"])
        }
        if hasSubtitle {
            let c = turn(CGPoint(x: x + w / 2, y: y + h + (caption.truthy != nil ? subtitleAt : strip * 0.62)))
            try text(Double(c.x), Double(c.y), subtitle, ["style": "hand", "size": .number(small), "tone": "grey", "anchor": "middle", "fit": MarkValue([w * 0.94, small * 2]), "rot": .number(deg), "place": false, "role": "photo"])
        }
        return PieceBox(box: Box(x - side, y - side, w + 2 * side, h + side + bottom))
    }

    // MARK: Tie

    /// A curved arrow from a row to the photo or card it is about, stopping short of its nearest edge. Nil if `from` is
    /// inside.
    @discardableResult
    public mutating func tie(_ from: CGPoint, to b: Box, _ o: MarkOptions = [:]) throws -> Mark? {
        let cx = b.x + b.w / 2, cy = b.y + b.h / 2, dx = Double(from.x) - cx, dy = Double(from.y) - cy
        if dx == 0, dy == 0 { return nil }
        let reach = TieGeometry.reach(box: b, dx: dx, dy: dy, gap: pt(6))
        if reach >= 1 { return nil }
        var opts: MarkOptions = ["arrow": true, "bend": .number(pt(22)), "size": .number(pt(2.5)), "taper": 1, "glow": .null, "head": .number(pt(8)), "headAngle": 0.5]
        opts = opts.merging(o)
        opts["role"] = "tie"
        opts["tieTo"] = MarkValue([b.x, b.y, b.w, b.h, pt(6), pt(8)])
        return try ink([from, CGPoint(x: cx + dx * reach, y: cy + dy * reach)], opts)
    }

    // MARK: Credits and keys

    /// Trim, lowercase, strip scheme, cut at `/ ? #`, strip `www.`.
    static func hostName(_ domain: String?) -> String {
        var host = JS.trim(domain ?? "").lowercased()
        if host.hasPrefix("https://") { host.removeFirst(8) } else if host.hasPrefix("http://") { host.removeFirst(7) }
        if let cut = host.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) { host = String(host[..<cut]) }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    /// A credit: the site's own icon, then the words in grey. Returns the text mark.
    @discardableResult
    public mutating func source(_ x: Double, _ y: Double, _ domain: String?, _ words: String, _ o: MarkOptions = [:]) throws -> Mark {
        let size = o.truthyNumber("size") ?? 15
        let icon = JS.round(size * 0.95), gap = JS.round(size * 0.4)
        let host = MarkCanvas.hostName(domain)
        if !host.isEmpty {
            try image(x, y - size * 0.82, icon, icon, ["query": .string("favicon: " + host), "r": .number(pt(2)), "role": "source"])
        }
        var opts: MarkOptions = ["size": .number(size), "tone": "grey"]
        opts = opts.merging(o)
        opts["place"] = false
        return try text(!host.isEmpty ? x + icon + gap : x, y, words, opts)
    }

    /// Every site an answer came from, in one quiet line: under the nearest whiteboard, or on its own small plate.
    public mutating func sources(_ rawX: Double, _ rawY: Double, _ list: [(domain: String?, name: String?)], _ o: MarkOptions = [:]) throws {
        let size = o.truthyNumber("size") ?? 13
        let icon = JS.round(size * 0.95), gap = JS.round(size * 0.35), apart = JS.round(size * 1.2)
        let wide = { (s: String) in Double(JS.length(s)) * size * 0.42 }
        var seen: Set<String> = []
        var sites: [(host: String, name: String)] = []
        for entry in list {
            let host = MarkCanvas.hostName(entry.domain)
            if host.isEmpty || seen.contains(host) { continue }
            seen.insert(host)
            sites.append((host, entry.name.truthy ?? host))
        }
        if sites.isEmpty { return }
        var x = rawX, y = rawY
        var maxWidth = o.truthyNumber("maxWidth")
        let distance = { (b: Box) in hypot(Swift.max(b.x - x, 0, x - (b.x + b.w)), Swift.max(b.y - y, 0, y - (b.y + b.h))) }
        let board = boards.filter { b in x >= b.x - pt(30) && x <= b.x + b.w && y >= b.y && y <= b.y + b.h + pt(48) }.last
            ?? boards.stableSorted(by: distance).first
        if board == nil, host.hidesLoneSourcesNow?() ?? host.hidesLoneSources { return }
        if let board {
            x = board.x
            y = board.y + board.h + pt(24) + size * 0.7
            maxWidth = Double?.some(board.w).truthy
        } else {
            let padX = JS.round(size * 0.9), padY = JS.round(size * 0.6), lineStep = JS.round(size * 1.6)
            var rowX = wide("Sources") + apart, rows = 1.0, widest = rowX
            for site in sites {
                let span = icon + gap + wide(site.name)
                if let maxWidth, rowX + span > maxWidth, rowX > 0 {
                    rows += 1
                    rowX = 0
                }
                rowX += span + apart
                widest = Swift.max(widest, rowX - apart)
            }
            let plate = clampBox(Box(x - padX, y - size * 0.95 - padY, widest + 2 * padX, size * 1.2 + (rows - 1) * lineStep + 2 * padY))
            x = plate.x + padX
            y = plate.y + padY + size * 0.95
            try poly(HandGeometry.roundRect(plate.x, plate.y + pt(1), plate.w, plate.h, pt(8)), ["fill": shadow, "fillAlpha": 0.08, "outline": false, "wash": false, "role": "source", "together": true])
            try poly(HandGeometry.roundRect(plate.x, plate.y, plate.w, plate.h, pt(8)), ["fill": .string(palette.paperCard), "fillAlpha": 1, "outline": false, "wash": false, "role": "paper", "together": true, "sourcePlate": true])
        }
        var tags: MarkOptions = [:]
        if let board {
            tags["onWindow"] = MarkValue([board.x, board.y])
            tags["sourceLine"] = .number(y)
            tags["sourceSize"] = .number(size)
        }
        var line: MarkOptions = ["size": .number(size), "tone": "grey", "place": false]
        line = line.merging(tags)
        try text(x, y, "Sources", line)
        var cx = x + wide("Sources") + apart, cy = y
        for site in sites {
            let span = icon + gap + wide(site.name)
            if let maxWidth, cx + span > x + maxWidth, cx > x {
                cx = x
                cy += JS.round(size * 1.6)
            }
            var favicon: MarkOptions = ["query": .string("favicon: " + site.host), "r": .number(pt(2)), "role": "source"]
            favicon = favicon.merging(tags)
            try image(cx, cy - size * 0.82, icon, icon, favicon)
            try text(cx + icon + gap, cy, site.name, line)
            cx += span + apart
        }
    }

    /// A row of colour keys, each a small dot and its words in grey; returns how wide it is.
    @discardableResult
    public mutating func legend(_ x: Double, _ y: Double, _ items: [(tone: String?, words: String?)], _ o: MarkOptions = [:]) throws -> Double {
        let size = o.truthyNumber("size") ?? 15
        let r = Swift.max(3, JS.round(size * 0.3)), gap = JS.round(size * 0.45), apart = JS.round(size * 1.3)
        var cx = x
        for item in items {
            guard let words = item.words.truthy else { continue }
            let colour = MarkValue.string(item.tone.truthy ?? "grey")
            try dot(cx + r, y - size * 0.3, r, ["tone": colour, "fill": colour, "role": "key"])
            try text(cx + 2 * r + gap, y, words, ["size": .number(size), "tone": "grey", "place": false])
            cx += 2 * r + gap + Double(JS.length(words)) * size * 0.42 + apart
        }
        return Swift.max(0, cx - apart - x)
    }

    // MARK: 3D figures on cards

    /// The smallest non-erased window whose outer box overlaps the figure's rectangle by at least 60% of that
    /// rectangle.
    private func hostCardIndex(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Int? {
        var best: Int?
        for (i, m) in marks.enumerated() where m.kind == .window && !m.isErased && m.inner != nil {
            guard let at = m.at, let mw = m.w, let mh = m.h else { continue }
            let ow = Swift.min(x + w, Double(at.x) + mw) - Swift.max(x, Double(at.x))
            let oh = Swift.min(y + h, Double(at.y) + mh) - Swift.max(y, Double(at.y))
            if ow <= 0 || oh <= 0 || ow * oh < 0.6 * w * h { continue }
            if let b = best, (marks[b].w ?? 0) * (marks[b].h ?? 0) <= mw * mh { continue }
            best = i
        }
        return best
    }

    /// Stands a 3D figure's stage in its rectangle: on a card the program drew, on a window of its own when the screen
    /// under it is busy, or floating. Pushes the `stage3d` mark. The parts belong to the 3D stage builder.
    @discardableResult
    public mutating func standStage(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ o: MarkOptions = [:], look: MarkValue? = nil) throws -> (id: String, ink: String) {
        stageCount += 1
        let id = "st\(stageCount)"
        var tiles = 0, busyTiles = 0
        var ty = y
        while ty < y + h {
            var tx = x
            while tx < x + w {
                tiles += 1
                if host.busyFor(tx, ty, Swift.min(64, x + w - tx), Swift.min(64, y + h - ty)) > 0.02 { busyTiles += 1 }
                tx += 64
            }
            ty += 64
        }
        let floats = host.figuresFloat()
        let onCard = floats ? nil : hostCardIndex(x, y, w, h)
        if let onCard { marks[onCard].board = "plain" }
        let wantsCard = o["card"] == .bool(true)
        let refusesCard = o["card"] == .bool(false)
        let busy = !floats && onCard == nil && (wantsCard || (!refusesCard && tiles > 0 && Double(busyTiles) / Double(tiles) >= 0.08))
        stageBoxes.append(Box(x, y, w, h))
        if busy {
            var card: MarkOptions = ["board": .string(o.truthyString("board") ?? "plain")]
            if let title = o["title"] { card["title"] = title }
            try windowCard(x, y, w, h, card, footer: true)
        }
        let ink = busy || onCard != nil ? Tones.screen["ink"]! : host.inkFor(x, y, w, h)
        var mark = Mark(kind: .stage3d)
        mark.id = id
        mark.at = CGPoint(x: x, y: y)
        mark.w = w
        mark.h = h
        mark.ink = ink
        if let onCard { mark.cardWindow = marks[onCard].inner }
        let finite = { (key: String) -> Double? in o.number(key).flatMap { $0.isFinite ? $0 : nil } }
        var camera = MarkOptions()
        camera["tilt"] = .number(finite("tilt").map { Swift.max(-80, Swift.min(80, $0)) } ?? 15)
        camera["fov"] = .number(finite("fov") ?? 35)
        camera["spin"] = .number(finite("spin").map { Swift.min(2, Swift.max(0.5, $0)) } ?? 0.7)
        mark.camera = .object(camera)
        mark.look = look
        try push(mark)
        return (id, ink)
    }
}

/// The shared tie reach.
enum TieGeometry {
    static func reach(box b: Box, dx: Double, dy: Double, gap: Double) -> Double {
        Swift.min(dx != 0 ? (b.w / 2 + gap) / abs(dx) : .infinity, dy != 0 ? (b.h / 2 + gap) / abs(dy) : .infinity)
    }
}
