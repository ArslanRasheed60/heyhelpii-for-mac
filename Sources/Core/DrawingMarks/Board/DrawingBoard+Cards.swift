import CoreGraphics
import Foundation

/// A card the user can drag: touching card marks plus everything riding on them.
public struct DrawingCard: Sendable, Hashable {
    public struct Chrome: Sendable, Hashable {
        public var mark: Int
        public var box: Box
        public var header: Double
        public var scale: Double
        public var isZoomed: Bool
        public var title: String
        /// A 3D figure stands on it, so its window gets no full-screen button.
        public var has3D: Bool
    }

    public var box: Box
    public var marks: [Int]
    /// The live elements that follow the pointer during a drag.
    public var nodes: [Int]
    public var window: Chrome?
}

/// Reading the board as the app does: cards, screen changes, drags.
extension DrawingBoard {
    /// Marks on the card now, edit-made ones included.
    public var visibleMarks: [Int] {
        var all = marks.indices.filter { marks[$0].kind != .edit && isDrawn($0) }
        all += editMarks.keys.sorted().filter { editMarks[$0]?.kind != .edit && isDrawn($0) }
        return all
    }

    /// `visibleCount`: host spots count, so a drawing reduced to them still has state.
    public var visibleCount: Int { visibleMarks.count }

    /// `inkCount`: marks still showing ink. Host spots do not hold a drawing open.
    public var inkCount: Int { visibleMarks.filter { !(mark($0)?.isHostSpot ?? false) }.count }

    private func cardTest(_ visible: [Int]) -> ((Edges) -> Bool)? {
        Placement.onCardTest(visible.filter { mark($0)?.isCardMark == true }.compactMap(box))
    }

    /// The screen under a finished drawing changed: erase what pointed at it, keep the cards. `kept` 0 with nothing
    /// dropped means the host clears everything.
    public mutating func keepNotesOnly(now: Double) -> (kept: Int, dropped: Int, motions: [PaintMotion]) {
        let visible = visibleMarks
        guard let onACard = cardTest(visible) else { return (0, 0, []) }
        let drop = visible.filter { i in
            guard let m = mark(i) else { return false }
            if m.isCardMark || m.role == .tie { return false }
            guard let b = box(i) else { return true }
            return !onACard(b)
        }
        let motions = drop.isEmpty ? [] : dropNow(drop, now: now)
        return (visible.count - drop.count, drop.count, motions)
    }

    /// The screen changed mid-answer: only what points at the screen goes.
    public mutating func dropPointing(now: Double) -> (dropped: Int, left: Int, motions: [PaintMotion]) {
        let visible = visibleMarks
        let onACard = cardTest(visible)
        let drop = visible.filter { i in
            guard let m = mark(i), m.pointsAtScreen else { return false }
            guard let b = box(i), let onACard else { return true }
            return !onACard(b)
        }
        let motions = drop.isEmpty ? [] : dropNow(drop, now: now)
        return (drop.count, visible.count - drop.count, motions)
    }

    /// `cardsNow`: the cards the user can drag, each with what rides on it.
    public var cards: [DrawingCard] {
        let visible = visibleMarks
        var userCardOf: [Int: Int] = [:]
        for (g, set) in userCards.enumerated() {
            for i in set { userCardOf[i] = g }
        }
        var seeds: [(i: Int, b: Edges)] = []
        for i in visible {
            guard let m = mark(i), m.isCardMark, !m.isCard3D, m.role != .source, let b = box(i) else { continue }
            seeds.append((i, b))
        }
        if seeds.isEmpty { return [] }
        var parent = Array(seeds.indices)
        func find(_ j: Int) -> Int {
            var j = j
            while parent[j] != j {
                parent[j] = parent[parent[j]]
                j = parent[j]
            }
            return j
        }
        for a in seeds.indices {
            for b in (a + 1)..<Swift.max(a + 1, seeds.count) {
                if userCardOf[seeds[a].i] != userCardOf[seeds[b].i] { continue }
                let A = seeds[a].b, B = seeds[b].b
                if A.x0 - 2 <= B.x1, B.x0 - 2 <= A.x1, A.y0 - 2 <= B.y1, B.y0 - 2 <= A.y1 { parent[find(a)] = find(b) }
            }
        }
        struct Group {
            var box: Edges?
            var marks: [Int]
            var userCard: Int?
        }
        var byRoot: [Int: Int] = [:]
        var groups: [Group] = []
        for (j, seed) in seeds.enumerated() {
            let root = find(j)
            if let g = byRoot[root] {
                groups[g].marks.append(seed.i)
                groups[g].box = groups[g].box?.union(seed.b) ?? seed.b
            } else {
                byRoot[root] = groups.count
                groups.append(Group(box: seed.b, marks: [seed.i], userCard: userCardOf[seed.i]))
            }
        }
        // JavaScript's object keys iterate ascending, so cards come out by their union-find root.
        let rootOrder = byRoot.sorted { $0.key < $1.key }.map(\.value)
        groups = rootOrder.map { groups[$0] }
        let taken = Set(seeds.map(\.i))
        let area = { (b: Edges) in (b.x1 - b.x0) * (b.y1 - b.y0) }
        for i in visible {
            guard let m = mark(i) else { continue }
            if taken.contains(i) || (m.isCard3D && m.kind != .stage3d) || m.role == .tie { continue }
            if let user = userCardOf[i], let carrier = groups.firstIndex(where: { $0.userCard == user }) {
                groups[carrier].marks.append(i)
                continue
            }
            guard let b = box(i) else { continue }
            let c = b.centre
            let cx = Double(c.x), cy = Double(c.y)
            let mostlyOn = { (card: Edges) -> Bool in
                if m.pointsAtScreen { return false }
                let ow = Swift.min(b.x1, card.x1) - Swift.max(b.x0, card.x0), oh = Swift.min(b.y1, card.y1) - Swift.max(b.y0, card.y0)
                return ow > 0 && oh > 0 && ow * oh >= 0.4 * Swift.max(1, (b.x1 - b.x0) * (b.y1 - b.y0))
            }
            var on = groups.indices.filter { g in
                guard groups[g].userCard == nil, let card = groups[g].box else { return false }
                return (cx >= card.x0 - 12 && cx <= card.x1 + 12 && cy >= card.y0 - 12 && cy <= card.y1 + 12) || mostlyOn(card)
            }
            if m.kind == .stage3d { on = on.filter { g in groups[g].marks.contains { mark($0)?.kind == .window } } }
            guard !on.isEmpty else { continue }
            let smallest = on.stableSorted { area(groups[$0].box!) }[0]
            groups[smallest].marks.append(i)
        }
        return groups.map { group in
            var chrome: DrawingCard.Chrome?
            let windows = group.marks.filter { mark($0)?.kind == .window }.compactMap { i in box(i).map { (i: i, b: $0) } }
            if let top = windows.stableSorted(by: { -area($0.b) }).first, let m = mark(top.i) {
                let k = m.xf?.k.nonZero ?? 1
                chrome = DrawingCard.Chrome(mark: top.i, box: top.b.box, header: (m.header ?? 0) * k, scale: k, isZoomed: m.xfBeforeZoom != nil, title: m.title ?? "",
                                            has3D: group.marks.contains { mark($0)?.kind == .stage3d })
            }
            let nodes = group.marks.flatMap { i in (nodesByMark[i] ?? []).filter { !$0.isGone }.map(\.id) }
            return DrawingCard(box: (group.box ?? Edges(0, 0, 0, 0)).box, marks: group.marks, nodes: nodes, window: chrome)
        }
    }

    /// The user dropped a card: its marks stay there, and it becomes a card of its own. Returns how many moved and the
    /// instant motion.
    public mutating func moveCard(marks ms: [Int], dx: Double, dy: Double) -> (moved: Int, motions: [PaintMotion]) {
        if dx == 0, dy == 0 { return (0, []) }
        var moved: [Int] = []
        var motions: [PaintMotion] = []
        for i in ms {
            guard let m = mark(i), !m.isErased, isDrawn(i) else { continue }
            let a = m.xf ?? .identity
            let to = MarkTransform(k: a.k, tx: a.tx + dx, ty: a.ty + dy)
            updateMark(i) { $0.xf = to }
            glideMark(i, to: to, duration: 0.001, into: &motions)
            moved.append(i)
        }
        if !moved.isEmpty { userCards.append(Set(moved)) }
        return (moved.count, motions)
    }

    private mutating func glideMark(_ i: Int, to: MarkTransform, duration: Double, into motions: inout [PaintMotion]) {
        guard var list = nodesByMark[i] else { return }
        var items: [GlideItem] = []
        for k in list.indices where !list[k].isGone {
            items.append(GlideItem(node: list[k].id, from: list[k].transform ?? .identity, to: to))
            list[k].transform = to
        }
        nodesByMark[i] = list
        if !items.isEmpty { motions.append(.glide(items: items, at: 0, duration: duration, curve: .editMotion)) }
    }

    /// `to = [scale, dx, dy]` on top of the saved transform, or nil to go back. Glides over 0.4 s.
    public mutating func zoomCard(marks ms: [Int], to: MarkTransform?) -> (moved: Int, motions: [PaintMotion]) {
        var moved: [Int] = []
        var motions: [PaintMotion] = []
        for i in ms {
            guard let m = mark(i), !m.isErased, isDrawn(i) else { continue }
            let target: MarkTransform?
            if let to {
                let saved = m.xfBeforeZoom ?? m.xf ?? .identity
                let k = to.k == 0 ? 1 : to.k
                target = MarkTransform(k: saved.k * k, tx: k * saved.tx + to.tx, ty: k * saved.ty + to.ty)
                updateMark(i) {
                    $0.xfBeforeZoom = saved
                    $0.xf = target
                }
            } else {
                guard let saved = m.xfBeforeZoom else { continue }
                let isIdentity = saved.k == 1 && saved.tx == 0 && saved.ty == 0
                target = isIdentity ? nil : saved
                updateMark(i) {
                    $0.xfBeforeZoom = nil
                    $0.xf = target
                }
            }
            glideMark(i, to: target ?? .identity, duration: MarkTiming.glideDuration * 0.8, into: &motions)
            moved.append(i)
        }
        if to != nil, !moved.isEmpty { userCards.append(Set(moved)) }
        return (moved.count, motions)
    }

    /// The user closed a card: its marks go, a figure with everything built into it. `left` counts marks still showing
    /// ink.
    public mutating func closeCard(marks ms: [Int], now: Double) -> (closed: Int, left: Int, motions: [PaintMotion]) {
        var gone = ms.filter { mark($0).map { !$0.isErased } ?? false }
        let stages = Set(gone.compactMap { i -> String? in
            guard let m = mark(i), m.kind == .stage3d else { return nil }
            return m.id
        })
        if !stages.isEmpty {
            for i in visibleMarks {
                if let stage = mark(i)?.stage, stages.contains(stage), !gone.contains(i) { gone.append(i) }
            }
        }
        let motions = gone.isEmpty ? [] : dropNow(gone, now: now)
        return (gone.count, inkCount, motions)
    }

    /// A button about to go up: where it can sit without touching the drawing's words. Only words count, not shapes;
    /// photo captions and buttons do not count.
    public func buttonSpot(box: Box, gap: Double?, avoid: [Box] = []) -> Box {
        var others: [Box] = []
        for nodes in nodesByMark.values {
            for node in nodes where !node.isGone && node.role != .photo && node.role != .button {
                guard let text = node.textNode, text.description.lines.contains(where: { !$0.text.isEmpty }) else { continue }
                let live = Placement.liveBox(text.box, nudge: text.nudge, transform: node.transform)
                if live.w > 0, live.h > 0 { others.append(live) }
            }
        }
        return Placement.buttonSpot(box: box, gap: gap, others: others + avoid, width: width, height: height)
    }
}

extension Double {
    var nonZero: Double? { self == 0 ? nil : self }
}
