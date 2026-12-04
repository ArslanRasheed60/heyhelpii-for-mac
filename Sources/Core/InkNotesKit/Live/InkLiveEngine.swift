import Foundation

extension InkLiveNote {
    /// A saved version, the engine's input.
    public struct Input: Sendable, Equatable {
        public var at: Double
        public var document: InkDocument
        public var isEdit: Bool
        public var isPartial: Bool
        public var startsNewEdit: Bool?

        public init(at: Double, document: InkDocument, isEdit: Bool, isPartial: Bool = false, startsNewEdit: Bool? = nil) {
            self.at = at
            self.document = document
            self.isEdit = isEdit
            self.isPartial = isPartial
            self.startsNewEdit = startsNewEdit
        }
    }

    /// Rebuilds a note from its whole history.
    public static func replay(_ inputs: [Input]) -> InkLiveNote {
        var note = InkLiveNote()
        for input in inputs { note.advance(input) }
        return note
    }

    /// Applies a version. A trial run at speed 1 measures the pending writing, then the real run uses the speed that
    /// keeps the pen from falling behind.
    public mutating func advance(_ input: Input) {
        let now = input.at
        let backlog = max(0, penFreeAt - now)
        // A lead-in only when the pen is idle and this isn't another streamed patch of the same write.
        let leadIn = (versionCount >= 1 && backlog <= 0 && !(input.isPartial && lastVersionWasPartial)) ? InkPenTiming.leadIn : 0
        let start = max(now + leadIn, penFreeAt)

        var trial = self
        trial.apply(input, speed: 1, leadIn: leadIn)
        let pending = max(0, trial.penFreeAt - start)

        var speed = InkPenTiming.backlogSpeed(backlog: backlog, pending: pending)
        // A streamed patch with no backlog stretches to fill the gap until the next patch arrives.
        if input.isPartial, speed <= 1, backlog < 0.25, let lastVersionAt, lastVersionWasPartial, pending > 0 {
            let gap = min(1.2, max(0.15, now - lastVersionAt))
            speed = min(1, max(0.6, pending / gap))
        }
        apply(input, speed: speed, leadIn: leadIn)
    }

    private mutating func apply(_ input: Input, speed: Double, leadIn: Double) {
        let now = input.at
        let start = max(now + leadIn, penFreeAt)
        let continues = input.startsNewEdit.map { !$0 }
            ?? (lastVersionWasEdit && lastVersionAt.map { now - $0 < InkPenTiming.continuingEditLimit } ?? false)
        if input.isEdit, !(continues && !editStarts.isEmpty) {
            editStarts.append(start)
        }
        lastVersionAt = now
        lastVersionWasEdit = input.isEdit
        lastVersionWasPartial = input.isPartial
        versionArrivals.append(now)
        focusKnownSince.append(FocusKnown(from: start, since: now))

        var pen = InkPen(
            start: start, now: now, speed: speed,
            edit: input.isEdit ? editStarts.count : nil,
            isPartial: input.isPartial,
            lastPlace: { () -> InkPen.Place? in
                guard let penLastPage, let penLastBlock else { return nil }
                return InkPen.Place(page: penLastPage, block: penLastBlock)
            }())

        if let newTitle = input.document.title {
            if title == nil { pen.advance(InkPenTiming.blockGap) }
            title = pen.update(title, to: newTitle, rate: InkPenTiming.titleRate)
        }

        let lastPageIndex = input.document.pages.count - 1
        let oldPages = pages
        var candidates = oldPages.flatMap { page in
            page.blocks.filter { $0.goneAt == nil && $0.vanishesAt == nil }.map { (pageID: page.id, block: $0) }
        }
        var claimedPages = Set<String>()
        var claimedBlocks = Set<String>()
        var newPages: [Page] = []

        for (pageIndex, page) in input.document.pages.enumerated() {
            let oldPage = oldPages.first(where: { !claimedPages.contains($0.id) && InkPenTiming.isSameLine($0.name.text, page.name) })
                ?? (pageIndex < oldPages.count && !claimedPages.contains(oldPages[pageIndex].id) ? oldPages[pageIndex] : nil)
            if let oldPage { claimedPages.insert(oldPage.id) }
            let pageID = oldPage?.id ?? "p\(versionCount)-\(pageIndex)"
            pen.pageStart = pen.at

            let isShortPage = pageIndex == 0 && page.name.inkTrimmedWhitespace.lowercased() == "in short"
            let nameRate = isShortPage ? Double.infinity : InkPenTiming.pageNameRate
            let name = pen.update(oldPage?.name, to: page.name, rate: nameRate)

            let matches = Self.alignBlocks(new: page.blocks, pageID: pageID, oldPage: oldPage, candidates: candidates, claimed: &claimedBlocks)

            var blocks: [Block] = []
            for (blockIndex, block) in page.blocks.enumerated() {
                pen.place = InkPen.Place(page: pageIndex, block: blockIndex)
                if let matchIndex = matches[blockIndex] {
                    let old = candidates[matchIndex].block
                    let isTail = input.isPartial && pageIndex == lastPageIndex && blockIndex == page.blocks.count - 1
                    if isTail, Self.isTruncated(old: old.current, new: block) {
                        blocks.append(old)
                    } else {
                        blocks.append(Self.update(old, to: block, pen: &pen))
                    }
                } else {
                    blocks.append(Self.newBlock(block, id: "b\(versionCount)-\(pageIndex)-\(blockIndex)", pen: &pen))
                }
            }

            if let oldPage {
                var anchorID: String?
                for old in oldPage.blocks {
                    if claimedBlocks.contains(old.id) {
                        if blocks.contains(where: { $0.id == old.id }) { anchorID = old.id }
                        continue
                    }
                    let carried = Self.carryForward(old, pen: &pen)
                    claimedBlocks.insert(old.id)
                    let position = anchorID.flatMap { id in blocks.firstIndex(where: { $0.id == id }).map { $0 + 1 } } ?? 0
                    blocks.insert(carried, at: min(position, blocks.count))
                    anchorID = old.id
                }
            }
            candidates = candidates.filter { !claimedBlocks.contains($0.block.id) }

            newPages.append(Page(id: pageID, name: name, isBoard: page.isBoard, blocks: blocks, landsAt: oldPage?.landsAt ?? pen.pageStart ?? pen.at))
        }

        // Pages the new version dropped: their remaining blocks go, unless a streamed patch just hasn't reached them.
        for old in oldPages where !claimedPages.contains(old.id) {
            var remaining = old.blocks.filter { !claimedBlocks.contains($0.id) }
            guard !remaining.isEmpty else { continue }
            if !input.isPartial {
                remaining = remaining.map { Self.goingWithPage($0, now: pen.now) }
            }
            var carried = old
            carried.blocks = remaining
            newPages.append(carried)
        }

        pages = newPages
        versionCount += 1
        penFreeAt = pen.at
        if let place = pen.lastPlace {
            penLastPage = place.page
            penLastBlock = place.block
        }
    }

    // MARK: Alignment

    /// Kinds that are distinct things, so position alone never pairs them.
    private static let identityKinds: Set<InkDocument.Kind> = [.link, .file, .ticket, .photo, .place, .ask, .clip, .status, .question]

    /// Kinds that can turn into each other.
    static func kindsCompatible(_ first: InkDocument.Kind, _ second: InkDocument.Kind) -> Bool {
        if first == second { return true }
        let numberedLists: Set<InkDocument.Kind> = [.list, .numbered]
        let prose: Set<InkDocument.Kind> = [.paragraph, .quote, .note]
        return (numberedLists.contains(first) && numberedLists.contains(second)) || (prose.contains(first) && prose.contains(second))
    }

    /// The words that identify a block.
    static func identityText(_ block: InkDocument.Block) -> String {
        var parts = [block.text] + block.columns + block.items.prefix(8).map(\.text)
        for key in ["to", "from", "subject", "path", "query", "url", "title"] {
            if let value = block.attributes[key] { parts.append(value) }
        }
        return parts.joined(separator: " ")
    }

    /// Scores every old block on any page: similarity plus 0.08 on the same page and 0.04 for the same
    /// kind, over 0.36. Then unmatched non-identity blocks pair with the same-kind live block at their
    /// position on the old page.
    private static func alignBlocks(new: [InkDocument.Block], pageID: String, oldPage: Page?, candidates: [(pageID: String, block: Block)], claimed: inout Set<String>) -> [Int: Int] {
        var matches: [Int: Int] = [:]
        for (index, block) in new.enumerated() {
            let text = identityText(block)
            var best: Int?
            var bestScore = 0.36
            for (candidateIndex, candidate) in candidates.enumerated() where !claimed.contains(candidate.block.id) {
                let current = candidate.block.current
                guard kindsCompatible(current.kind, block.kind) else { continue }
                var score = InkPenTiming.lineSimilarity(identityText(current), text)
                if candidate.pageID == pageID { score += 0.08 }
                if current.kind == block.kind { score += 0.04 }
                if bestScore < score {
                    best = candidateIndex
                    bestScore = score
                }
            }
            if let best {
                matches[index] = best
                claimed.insert(candidates[best].block.id)
            }
        }
        guard let oldPage else { return matches }
        for (index, block) in new.enumerated() where matches[index] == nil && !identityKinds.contains(block.kind) {
            let position = new[..<index].filter { $0.kind == block.kind }.count
            let live = oldPage.blocks.filter { $0.goneAt == nil && $0.vanishesAt == nil && $0.kind == block.kind }
            guard position < live.count, !claimed.contains(live[position].id),
                  let candidateIndex = candidates.firstIndex(where: { $0.block.id == live[position].id }) else { continue }
            matches[index] = candidateIndex
            claimed.insert(live[position].id)
        }
        return matches
    }

    /// A streamed tail that is only behind the saved block, not different from it.
    private static func isTruncated(old: InkDocument.Block, new: InkDocument.Block) -> Bool {
        if new.items.count < old.items.count { return true }
        let oldText = InkInlineMarker.strip(old.text)
        let newText = InkInlineMarker.strip(new.text)
        return newText.count < oldText.count && oldText.lowercased().hasPrefix(newText.lowercased())
    }

    // MARK: Blocks

    /// Kinds that land as objects. Kinds 7, 10-19, 22, 23, 36-43.
    static let objectKinds: Set<InkDocument.Kind> = [
        .table, .figure, .sticky, .ticket, .receipt, .photo, .place, .day, .letter, .clip, .file, .question, .chart,
        .form, .connect, .items, .quiz, .todo, .gallery, .event, .criteria,
    ]

    /// Kinds whose rows write cell by cell.
    private static let cellKinds: Set<InkDocument.Kind> = [.table, .receipt, .chart, .day]

    /// Blocks that vanish the moment they go.
    private static let instantGoneKinds: Set<InkDocument.Kind> = [.checklist, .ask, .question, .quiet]

    /// A block that wasn't on the page before.
    private static func newBlock(_ block: InkDocument.Block, id: String, pen: inout InkPen) -> Block {
        if let place = pen.place { pen.lastPlace = place }
        pen.advance(0.1)
        let landsAt = pen.at
        pen.fade(objectKinds.contains(block.kind) ? 0.55 : 0.14)
        let words = pen.write(block.text, rate: InkPenTiming.blockRate(block.kind))
        let items = block.items.enumerated().map { index, item in
            newItem(item, id: "\(id)-i\(index)", kind: block.kind, pen: &pen)
        }
        var result = Block(id: id, stamps: [Stamp(at: landsAt, value: block, edit: pen.edit)], words: words, items: items, landsAt: landsAt)
        result.bornInEdit = pen.edit
        result.isPreview = pen.isPartial
        if block.attribute("big", "value") != nil {
            result.numberShownSince = landsAt
            result.numberLineWrittenAt = pen.at
        }
        return result
    }

    private static func newItem(_ item: InkDocument.Item, id: String, kind: InkDocument.Kind, pen: inout InkPen) -> Item {
        let landsAt = pen.at
        pen.fade(0.1)
        var cells: [Words] = []
        var words: Words
        if cellKinds.contains(kind), !item.cells.isEmpty {
            cells = item.cells.map { pen.write($0, rate: InkPenTiming.cellRate) }
            words = Words(segments: [Segment(text: item.text)])
        } else {
            words = pen.write(item.text, rate: InkPenTiming.itemRate)
        }
        let detail = item.detail.map { pen.write($0, rate: InkPenTiming.detailRate) }
        var result = Item(id: id, stamps: [Stamp(at: landsAt, value: item, edit: pen.edit)], words: words, cells: cells, detail: detail, landsAt: landsAt)
        result.isPreview = pen.isPartial
        return result
    }

    /// A block that stays, changed.
    private static func update(_ old: Block, to block: InkDocument.Block, pen: inout InkPen) -> Block {
        var result = old
        let start = pen.at
        if !pen.isPartial { result.isPreview = false }
        let current = old.current
        if current != block {
            if pen.isFarJump {
                result.penArrivals.append(pen.at)
                pen.fade(InkPenTiming.farJump)
            }
            result.stamps.append(Stamp(at: pen.at, value: block, edit: pen.edit))
        }
        let numberChanged = ["big", "value"].contains { key in
            current.attributes[key] != block.attributes[key]
        }
        if numberChanged {
            result.numberShownSince = pen.at
            pen.advance(InkPenTiming.valueChangeGap)
        }
        result.words = pen.update(old.words, to: block.text, rate: InkPenTiming.blockRate(block.kind))
        if numberChanged { result.numberLineWrittenAt = pen.at }
        result.items = updatedItems(old: old, block: block, pen: &pen)
        pen.noteMoved(since: start)
        return result
    }

    /// Items pair by similarity (over 0.4, plus 0.3 when the first cells match), then by position
    /// except in cell kinds. Unpaired old items strike in place.
    private static func updatedItems(old: Block, block: InkDocument.Block, pen: inout InkPen) -> [Item] {
        let oldItems = old.items
        var claimed = Set<String>()
        var matches: [Int: Item] = [:]
        for (index, item) in block.items.enumerated() {
            var best: Item?
            var bestScore = 0.4
            for candidate in oldItems where !claimed.contains(candidate.id) && candidate.goneAt == nil && candidate.vanishesAt == nil {
                let current = candidate.current
                var score = InkPenTiming.lineSimilarity(current.text, item.text)
                if let firstCell = current.cells.first, firstCell == item.cells.first { score += 0.3 }
                if bestScore < score {
                    best = candidate
                    bestScore = score
                }
            }
            if let best {
                matches[index] = best
                claimed.insert(best.id)
            }
        }
        if !cellKinds.contains(block.kind) {
            for index in block.items.indices where matches[index] == nil && index < oldItems.count {
                let candidate = oldItems[index]
                guard !claimed.contains(candidate.id), candidate.goneAt == nil, candidate.vanishesAt == nil else { continue }
                matches[index] = candidate
                claimed.insert(candidate.id)
            }
        }

        var items: [Item] = []
        for (index, item) in block.items.enumerated() {
            guard var kept = matches[index] else {
                let id = "\(old.id)-e\(pen.edit ?? 0)-\(pen.at)-i\(index)"
                items.append(newItem(item, id: id, kind: block.kind, pen: &pen))
                continue
            }
            if !pen.isPartial { kept.isPreview = false }
            let current = kept.current
            if current != item {
                kept.stamps.append(Stamp(at: pen.at, value: item, edit: pen.edit))
                if current.isChecked != item.isChecked || current.mark != item.mark {
                    pen.advance(InkPenTiming.blockGap)
                }
            }
            if cellKinds.contains(block.kind), !item.cells.isEmpty {
                let previous = kept.cells
                kept.cells = item.cells.enumerated().map { cellIndex, text in
                    cellIndex < previous.count
                        ? pen.update(previous[cellIndex], to: text, rate: InkPenTiming.cellRate)
                        : pen.write(text, rate: InkPenTiming.cellRate)
                }
                kept.words = Words(segments: [Segment(text: item.text)])
            } else {
                kept.words = pen.update(kept.words, to: item.text, rate: InkPenTiming.itemRate)
            }
            if let detail = item.detail {
                kept.detail = pen.update(kept.detail, to: detail, rate: InkPenTiming.detailRate)
            } else if let previous = kept.detail, !previous.text.isEmpty {
                kept.detail = pen.update(previous, to: "", rate: InkPenTiming.detailRate)
            }
            items.append(kept)
        }

        var anchorID: String?
        for candidate in oldItems {
            if claimed.contains(candidate.id) {
                anchorID = candidate.id
                continue
            }
            let carried = carryForward(candidate, pen: &pen)
            let position = anchorID.flatMap { id in items.firstIndex(where: { $0.id == id }).map { $0 + 1 } } ?? 0
            items.insert(carried, at: min(position, items.count))
            anchorID = candidate.id
        }
        return items
    }

    /// A streamed patch leaves it alone. Otherwise a live block goes now; one struck in an earlier edit vanishes.
    private static func carryForward(_ old: Block, pen: inout InkPen) -> Block {
        var result = old
        let isAlive = old.goneAt == nil && old.vanishesAt == nil
        if pen.isPartial, isAlive { return result }
        if isAlive {
            if pen.edit != nil, !old.isPreview {
                let range = pen.advance(InkPenTiming.blockGap)
                result.goneAt = range.lowerBound
                result.goneInEdit = pen.edit
                if instantGoneKinds.contains(old.kind) { result.vanishesAt = range.lowerBound }
            } else {
                result.vanishesAt = pen.pageStart ?? pen.at
            }
        } else if old.vanishesAt == nil, pen.edit != nil, old.goneInEdit != pen.edit {
            result.vanishesAt = pen.now
        }
        return result
    }

    private static func carryForward(_ old: Item, pen: inout InkPen) -> Item {
        var result = old
        let isAlive = old.goneAt == nil && old.vanishesAt == nil
        if pen.isPartial, isAlive { return result }
        if isAlive {
            if pen.edit != nil, !old.isPreview {
                let range = pen.advance(InkPenTiming.blockGap)
                result.goneAt = range.lowerBound
                result.goneInEdit = pen.edit
            } else {
                result.vanishesAt = pen.at
            }
        } else if old.vanishesAt == nil, pen.edit != nil, old.goneInEdit != pen.edit {
            result.vanishesAt = pen.now
        }
        return result
    }

    /// A block on a page the note no longer has.
    private static func goingWithPage(_ old: Block, now: Double) -> Block {
        var result = old
        if old.goneAt == nil, !old.isPreview { result.goneAt = now }
        if old.vanishesAt == nil { result.vanishesAt = now + 0.3 }
        return result
    }
}

// MARK: - Reading the timeline

extension InkLiveNote {
    /// `penFreeAt` with the tail.
    public var tailEndsAt: Double { penFreeAt + InkPenTiming.tailExtension }

    /// The newest edit, for "fresh" ink colour.
    public var latestEdit: Int? { editStarts.isEmpty ? nil : editStarts.count }

    /// The last document state as the note says it now.
    public var document: InkDocument {
        InkDocument(title: title?.text, pages: pages.map { page in
            InkDocument.Page(name: page.name.text, isBoard: page.isBoard, blocks: page.blocks.filter { $0.goneAt == nil && $0.vanishesAt == nil }.map(\.current))
        })
    }

    /// Every pen window, for the marker and "is the pen working".
    public var penSchedule: InkPenSchedule {
        var busy: [InkTimeRange] = []
        func add(_ words: Words?) {
            guard let words else { return }
            for segment in words.segments {
                if let written = segment.written, written.upperBound > written.lowerBound { busy.append(written) }
                if let struck = segment.struck, struck.upperBound > struck.lowerBound { busy.append(struck) }
            }
        }
        add(title)
        var arrivals = versionArrivals
        for page in pages {
            add(page.name)
            for block in page.blocks {
                add(block.words)
                arrivals.append(contentsOf: block.penArrivals)
                for item in block.items {
                    add(item.words)
                    add(item.detail)
                    item.cells.forEach(add)
                }
            }
        }
        busy.sort { $0.lowerBound < $1.lowerBound }
        return InkPenSchedule(busy: Self.coalesced(busy), arrivals: arrivals.sorted())
    }

    private static func coalesced(_ ranges: [InkTimeRange]) -> [InkTimeRange] {
        var result: [InkTimeRange] = []
        for range in ranges {
            if let last = result.last, range.lowerBound <= last.upperBound + InkPenTiming.epsilon {
                result[result.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                result.append(range)
            }
        }
        return result
    }

    /// The camera's timeline, oldest first. Each entry is known from the version that created it.
    public var penFocuses: [PenFocus] {
        var focuses: [PenFocus] = []
        func knownSince(_ at: Double) -> Double {
            focusKnownSince.last(where: { $0.from <= at + InkPenTiming.epsilon })?.since ?? at
        }
        func add(_ words: Words?, placeID: String, itemID: String? = nil) {
            guard let words else { return }
            for segment in words.segments {
                for window in [segment.written, segment.struck].compactMap({ $0 }) where window.upperBound > window.lowerBound {
                    focuses.append(PenFocus(at: window.lowerBound, until: window.upperBound, placeID: placeID, itemID: itemID, knownSince: knownSince(window.lowerBound), isLanding: false))
                }
            }
        }
        add(title, placeID: "title")
        for page in pages {
            add(page.name, placeID: page.id)
            for block in page.blocks where block.vanishesAt == nil {
                let landing = block.landsAt...(block.landsAt + InkPenTiming.landWindow)
                focuses.append(PenFocus(at: landing.lowerBound, until: landing.upperBound, placeID: block.id, knownSince: knownSince(landing.lowerBound), isLanding: true))
                add(block.words, placeID: block.id)
                for item in block.items where item.vanishesAt == nil {
                    add(item.words, placeID: block.id, itemID: item.id)
                    add(item.detail, placeID: block.id, itemID: item.id)
                    item.cells.forEach { add($0, placeID: block.id, itemID: item.id) }
                }
            }
        }
        return focuses.sorted { $0.at < $1.at }
    }

    /// The focus at `clock`: the one in progress, or the latest known and finished one.
    public func penFocus(at clock: Double) -> PenFocus? {
        let known = penFocuses.filter { $0.knownSince <= clock + InkPenTiming.epsilon }
        return known.last(where: { $0.at <= clock && clock < $0.until }) ?? known.last(where: { $0.until <= clock })
    }

    /// Motion windows for one block's row.
    public func rowMotion(for block: Block) -> InkRowMotion {
        var windows: [InkTimeRange] = [block.landsAt...(block.landsAt + InkPenTiming.landWindow)]
        func add(_ words: Words?) {
            guard let words else { return }
            windows.append(contentsOf: words.segments.compactMap(\.written))
            windows.append(contentsOf: words.segments.compactMap(\.struck))
        }
        add(block.words)
        for item in block.items {
            add(item.words)
            add(item.detail)
            item.cells.forEach(add)
        }
        return InkRowMotion(windows: windows)
    }

    /// Plain text a block's row carries at `clock`, for tests and accessibility.
    public func isSettled(at clock: Double) -> Bool {
        clock >= penFreeAt
    }
}
