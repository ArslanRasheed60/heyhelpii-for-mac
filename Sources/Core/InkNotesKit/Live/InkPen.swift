import Foundation

/// The pen while one version is written. Only one thing writes at a time, so everything queues on `at`.
struct InkPen {
    struct Place: Equatable {
        var page: Int
        var block: Int
    }

    var at: Double
    var now: Double
    var edit: Int?
    var speed: Double
    var pageStart: Double?
    var isPartial: Bool
    var place: Place?
    var lastPlace: Place?

    /// Speed floors at 0.6.
    init(start: Double, now: Double, speed: Double, edit: Int?, isPartial: Bool, lastPlace: Place?) {
        self.at = start
        self.now = now
        self.edit = edit
        self.speed = max(0.6, speed)
        self.isPartial = isPartial
        self.lastPlace = lastPlace
    }

    @discardableResult
    mutating func advance(_ duration: Double) -> InkTimeRange {
        let start = at
        at += duration / speed
        return start...at
    }

    /// Fades cap the speed-up at 1.6.
    mutating func fade(_ duration: Double) {
        at += duration / min(speed, InkPenTiming.fadeSpeedCap)
    }

    /// An edit that has to travel. More than one page away, or more than one block away on the same page.
    var isFarJump: Bool {
        guard edit != nil, !isPartial, let place, let lastPlace else { return false }
        if abs(place.page - lastPlace.page) > 1 { return true }
        return place.page == lastPlace.page && abs(place.block - lastPlace.block) > 1
    }

    /// Record where the pen last wrote.
    mutating func noteMoved(since start: Double) {
        if start < at, let place { lastPlace = place }
    }

    // MARK: Writing words

    /// `rate` of infinity is instant.
    mutating func write(_ text: String, rate: Double) -> InkLiveNote.Words {
        guard !text.isEmpty else { return InkLiveNote.Words() }
        let range = advance(InkPenTiming.weightedLength(text) / rate)
        return InkLiveNote.Words(segments: [InkLiveNote.Segment(text: text, written: range, edit: edit, isPreview: isPartial)])
    }

    private enum Change: Equatable {
        case kept(String), removed, added(String)
    }

    /// Changes `old` to read `text`.
    mutating func update(_ old: InkLiveNote.Words?, to text: String, rate: Double) -> InkLiveNote.Words {
        guard let old, !old.segments.isEmpty else { return write(text, rate: rate) }
        let carried = old.segments.map(vanishingOldStrike)
        let live = carried.filter(\.isLive)
        let oldText = live.map(\.text).joined()
        if oldText == text { return InkLiveNote.Words(segments: carried) }

        // Only inline markers moved: the words stay as they were written.
        if InkInlineMarker.strip(oldText) == InkInlineMarker.strip(text) {
            return InkLiveNote.Words(segments: replacingLiveText(of: carried, with: text))
        }

        var pieces: [InkLiveNote.Segment] = []
        var deadAfter: [Int: [InkLiveNote.Segment]] = [:]
        for segment in carried {
            if segment.isLive {
                pieces.append(contentsOf: Self.tokens(of: segment))
            } else {
                deadAfter[pieces.count - 1, default: []].append(segment)
            }
        }

        let newTokens = Self.tokenize(text)
        let changes = Self.diff(old: pieces.map(\.text), new: newTokens)

        // A partial version never takes back committed words.
        if isPartial {
            var cursor = 0
            for change in changes {
                switch change {
                case .added: continue
                case .kept: cursor += 1
                case .removed:
                    if !pieces[cursor].isPreview { return InkLiveNote.Words(segments: carried) }
                    cursor += 1
                }
            }
        }

        if edit != nil, !isPartial, Self.isRewrite(pieces: pieces, changes: changes, oldText: oldText, newText: text) {
            return rewriting(pieces: pieces, deadAfter: deadAfter, text: text, rate: rate)
        }

        var result = deadAfter[-1] ?? []
        var cursor = 0
        for change in changes {
            switch change {
            case .kept(let token):
                var piece = pieces[cursor]
                let hadSpace = piece.text.hasSuffix(" ")
                piece.text = hadSpace && !token.hasSuffix(" ") ? token + " " : token
                if !isPartial { piece.isPreview = false }
                result.append(piece)
                result.append(contentsOf: deadAfter[cursor] ?? [])
                cursor += 1
            case .removed:
                var piece = pieces[cursor]
                if piece.isPreview {
                    piece.vanishesAt = at
                } else if !isPartial {
                    let hasWords = !piece.text.allSatisfy(\.isWhitespace)
                    if edit != nil, hasWords {
                        piece.struck = advance(InkPenTiming.wordStrikeDuration(characters: piece.text.count))
                        piece.struckInEdit = edit
                    } else {
                        piece.vanishesAt = at
                    }
                }
                result.append(piece)
                result.append(contentsOf: deadAfter[cursor] ?? [])
                cursor += 1
            case .added(let token):
                // A word after a struck or finished word needs a space between them.
                if let last = result.lastIndex(where: { $0.vanishesAt == nil }), !result[last].text.hasSuffix(" ") {
                    result[last].text += " "
                }
                let range = advance(InkPenTiming.weightedLength(token) / rate)
                result.append(InkLiveNote.Segment(text: token, written: range, edit: edit, isPreview: isPartial))
            }
        }
        return InkLiveNote.Words(segments: Self.merged(result))
    }

    /// A strike lasts until the next edit, then the struck words vanish.
    private func vanishingOldStrike(_ segment: InkLiveNote.Segment) -> InkLiveNote.Segment {
        guard segment.struck != nil, segment.vanishesAt == nil, edit == nil || segment.struckInEdit != edit else { return segment }
        var result = segment
        result.vanishesAt = now
        return result
    }

    /// The whole old line strikes, then the new line writes.
    private mutating func rewriting(pieces: [InkLiveNote.Segment], deadAfter: [Int: [InkLiveNote.Segment]], text: String, rate: Double) -> InkLiveNote.Words {
        var result = deadAfter[-1] ?? []
        let characters = pieces.filter { !$0.isPreview }.map(\.text.count).reduce(0, +)
        let strikeTime = InkPenTiming.strikeDuration(characters: characters)
        for (index, original) in pieces.enumerated() {
            var piece = original
            if piece.isPreview || piece.text.allSatisfy(\.isWhitespace) {
                piece.vanishesAt = at
            } else {
                piece.struck = advance(strikeTime * Double(piece.text.count) / Double(max(1, characters)))
                piece.struckInEdit = edit
            }
            result.append(piece)
            result.append(contentsOf: deadAfter[index] ?? [])
        }
        if let last = result.lastIndex(where: { $0.vanishesAt == nil }), !result[last].text.hasSuffix(" ") {
            result[last].text += " "
        }
        let range = advance(InkPenTiming.weightedLength(text) / rate)
        result.append(InkLiveNote.Segment(text: text, written: range, edit: edit))
        return InkLiveNote.Words(segments: Self.merged(result))
    }

    private func replacingLiveText(of segments: [InkLiveNote.Segment], with text: String) -> [InkLiveNote.Segment] {
        let dead = segments.filter { !$0.isLive }
        let live = segments.filter(\.isLive)
        let lowers = live.compactMap { $0.written?.lowerBound }
        let uppers = live.compactMap { $0.written?.upperBound }
        var merged = InkLiveNote.Segment(text: text, edit: live.first?.edit, isPreview: live.first?.isPreview ?? false)
        if let lower = lowers.min(), let upper = uppers.max() { merged.written = lower...upper }
        return dead + [merged]
    }

    /// Edits to a line of five or more words rewrite it when its words mostly changed (similarity under 0.3) or the
    /// changes come in more than two separate places.
    private static func isRewrite(pieces: [InkLiveNote.Segment], changes: [Change], oldText: String, newText: String) -> Bool {
        guard InkPenTiming.lineTokens(oldText).count >= 5 else { return false }
        guard InkPenTiming.lineSimilarity(oldText, newText) >= 0.3 else { return true }
        var runs = 0
        var inRun = false
        var cursor = 0
        for change in changes {
            switch change {
            case .kept:
                inRun = false
                cursor += 1
            case .removed:
                let piece = pieces[cursor]
                if !piece.isPreview, !piece.text.allSatisfy(\.isWhitespace) {
                    if !inRun { runs += 1 }
                    inRun = true
                }
                cursor += 1
            case .added:
                break
            }
        }
        return runs > 2
    }

    // MARK: Tokens

    /// A space ends a token and stays on it.
    static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if character == " " {
                tokens.append(current)
                current = ""
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    /// One segment cut into word tokens, each with its share of the writing window by weight.
    private static func tokens(of segment: InkLiveNote.Segment) -> [InkLiveNote.Segment] {
        let tokens = tokenize(segment.text)
        guard let written = segment.written, tokens.count > 1 else { return [segment] }
        let cumulative = InkPenTiming.cumulativeWeights(segment.text)
        let total = max(cumulative.last ?? 0, InkPenTiming.minStep)
        let span = written.upperBound - written.lowerBound
        var offset = 0
        return tokens.map { token in
            let start = written.lowerBound + span * cumulative[offset] / total
            let endIndex = min(offset + token.count, cumulative.count - 1)
            let end = written.lowerBound + span * cumulative[endIndex] / total
            offset += token.count
            var piece = segment
            piece.text = token
            piece.written = start...max(start, end)
            return piece
        }
    }

    /// Tokens compare without markers, whitespace or case.
    private static func comparisonKey(_ token: String) -> String {
        InkInlineMarker.strip(token).inkTrimmedWhitespace.lowercased()
    }

    /// Longest common subsequence walked forward. Ties remove before they add. Over 200,000 cells it gives up and
    /// replaces everything.
    private static func diff(old: [String], new: [String]) -> [Change] {
        if old.count * new.count >= 200_000 {
            return old.map { _ in Change.removed } + new.map { Change.added($0) }
        }
        let oldKeys = old.map(comparisonKey)
        let newKeys = new.map(comparisonKey)
        var table = [[Int]](repeating: [Int](repeating: 0, count: new.count + 1), count: old.count + 1)
        if !old.isEmpty, !new.isEmpty {
            for i in stride(from: old.count - 1, through: 0, by: -1) {
                for j in stride(from: new.count - 1, through: 0, by: -1) {
                    table[i][j] = oldKeys[i] == newKeys[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
                }
            }
        }
        var changes: [Change] = []
        var i = 0, j = 0
        while i < old.count, j < new.count {
            if oldKeys[i] == newKeys[j] {
                changes.append(.kept(new[j]))
                i += 1
                j += 1
            } else if table[i + 1][j] < table[i][j + 1] {
                changes.append(.added(new[j]))
                j += 1
            } else {
                changes.append(.removed)
                i += 1
            }
        }
        while i < old.count {
            changes.append(.removed)
            i += 1
        }
        while j < new.count {
            changes.append(.added(new[j]))
            j += 1
        }
        return changes
    }

    /// Neighbors with the same state and touching windows become one segment.
    static func merged(_ segments: [InkLiveNote.Segment]) -> [InkLiveNote.Segment] {
        var result: [InkLiveNote.Segment] = []
        for segment in segments {
            guard var last = result.last, canMerge(last, segment) else {
                result.append(segment)
                continue
            }
            last.text += segment.text
            if let lower = last.written?.lowerBound, let upper = segment.written?.upperBound {
                last.written = lower...max(lower, upper)
            }
            if let lower = last.struck?.lowerBound, let upper = segment.struck?.upperBound {
                last.struck = lower...max(lower, upper)
            }
            result[result.count - 1] = last
        }
        return result
    }

    private static func canMerge(_ first: InkLiveNote.Segment, _ second: InkLiveNote.Segment) -> Bool {
        guard first.edit == second.edit, first.struckInEdit == second.struckInEdit,
              first.isPreview == second.isPreview, first.vanishesAt == second.vanishesAt else { return false }
        switch (first.written, second.written) {
        case (nil, nil): break
        case let (left?, right?):
            guard abs(right.lowerBound - left.upperBound) < InkPenTiming.epsilon else { return false }
        default: return false
        }
        switch (first.struck, second.struck) {
        case (nil, nil): return true
        case let (left?, right?): return abs(right.lowerBound - left.upperBound) < InkPenTiming.epsilon
        default: return false
        }
    }
}
