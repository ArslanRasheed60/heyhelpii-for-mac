import Foundation

/// One thing on a card a model can name. Ids follow program order, so they stay stable while a program streams in.
public struct DrawingPart: Sendable, Hashable {
    public struct StatementCall: Sendable, Hashable {
        public var call: String?
        public var firstMark: Int
        public var endMark: Int
    }

    public let id: String
    public var marks: [Int]
    public var step: Double?
    public var turn = 1
    public var isText = false
    public var hasTail = false
    public var statements: [StatementCall] = []
    public var piece: String?
    public var pieceText: String?
    public var desc: String?
    /// Marks not erased (and, with `drawnOnly`, not waiting for their line).
    public var visible: [Int] = []
    public var box: Edges?
    public var pending = 0
    /// `text`, `mixed` or `shape`.
    public var kind = "shape"

    public init(id: String, marks: [Int]) {
        self.id = id
        self.marks = marks
    }
}

/// `describe()`'s result: the parts, the program's own helpers, and its 3D figure constants.
public struct DrawingPartList: Sendable, Hashable {
    public var parts: [DrawingPart]
    public var helpers: [String]
    public var figures: [(name: String, stage: String)]

    public static func == (a: DrawingPartList, b: DrawingPartList) -> Bool {
        a.parts == b.parts && a.helpers == b.helpers && a.figures.map(\.name) == b.figures.map(\.name) && a.figures.map(\.stage) == b.figures.map(\.stage)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(parts)
        hasher.combine(helpers)
    }
}

/// The public piece names: calling one makes a part of its own.
public enum PieceVocabulary {
    public static let pieceNames: Set<String> = [
        "lessonTitle", "plan", "label", "point", "target", "hover", "frame", "ring", "ink", "inkCircle", "write", "num", "underline", "connect", "trace", "check", "cross", "strike",
        "scroll", "cheer", "photo", "tie", "source", "sources", "typeText", "copyText", "openPage", "button", "handOff", "tuckJobs", "showNotch", "fadeAway", "nextQuestions", "tourJob", "sfx",
        "task", "waitForUser", "onScreen", "tag", "sticky", "spotlight", "jobTicket", "dreamMedal", "receipt", "clipping", "legend", "paper",
    ]
    /// Engine calls treated as pieces though no helper defines them.
    static let engineCalls: Set<String> = ["graph", "timeline", "molecule"]
    /// Calls that make no mark; the app reads them from the program text.
    public static let noMarkCalls: Set<String> = ["plan", "lessonTitle", "task", "waitForUser", "onScreen", "seen", "noted"]
}

/// Deriving parts from a program's own statements and comments.
enum PartDescriber {
    private struct LineRecord {
        var start: Int
        var isBlank: Bool
        var fullComment: String?
        var tailComment: String?
    }

    private static func indexLines(_ code: [UInt16]) -> [LineRecord] {
        var out: [LineRecord] = []
        var start = 0
        var i = 0
        while i <= code.count {
            if i == code.count || code[i] == 10 {
                let line = Array(code[start..<i])
                out.append(record(line, start: start))
                start = i + 1
            }
            i += 1
        }
        return out
    }

    private static func string(_ units: ArraySlice<UInt16>) -> String { String(decoding: units, as: UTF16.self) }

    private static func dropLeading(_ s: String, _ set: (Character) -> Bool) -> String { String(s.drop(while: set)) }

    private static func record(_ line: [UInt16], start: Int) -> LineRecord {
        let raw = string(line[...])
        let t = JS.trim(raw)
        var rec = LineRecord(start: start, isBlank: t.isEmpty)
        if t.hasPrefix("//") {
            rec.fullComment = JS.trim(dropComment(t))
        } else if t.hasPrefix("/*") || t.hasPrefix("*") {
            var body = t
            if body.hasPrefix("/") { body.removeFirst() }
            body = dropLeading(body) { $0 == "*" }
            if body.hasPrefix("/") { body.removeFirst() }
            body = JS.trim(body)
            let reversedTrim = JS.trim(body)
            if reversedTrim.hasSuffix("*/") { body = String(reversedTrim.dropLast(2)) }
            rec.fullComment = JS.trim(body)
        } else if !t.isEmpty {
            if let k = commentStart(line) {
                let tail = JS.trim(dropComment(string(line[k...])))
                rec.tailComment = tail.isEmpty ? nil : tail
            }
        }
        return rec
    }

    /// Removes `//+\s*` from the front.
    private static func dropComment(_ s: String) -> String {
        let afterSlashes = dropLeading(s) { $0 == "/" }
        var view = afterSlashes.unicodeScalars
        while let first = view.first, JS.isWhitespace(first) { view.removeFirst() }
        return String(view)
    }

    /// Where a line's trailing `//` starts, outside any string.
    private static func commentStart(_ line: [UInt16]) -> Int? {
        var quote: UInt16?
        var i = 0
        while i < line.count {
            let c = line[i]
            if let q = quote {
                if c == 92 { i += 1 } else if c == q { quote = nil }
            } else if c == 34 || c == 39 || c == 96 {
                quote = c
            } else if c == 47, i + 1 < line.count, line[i + 1] == 47 {
                return i
            }
            i += 1
        }
        return nil
    }

    private static func lineIndex(_ lines: [LineRecord], offset: Int) -> Int {
        var lo = 0, hi = lines.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) >> 1
            if lines[mid].start <= offset { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    private static let figurePattern = try! NSRegularExpression(pattern: "^(?:const|let|var)\\s+([A-Za-z_$][A-Za-z0-9_$]*)\\s*=\\s*scene3d\\s*\\(")
    private static let functionPattern = try! NSRegularExpression(pattern: "^function\\s+([A-Za-z_$][A-Za-z0-9_$]*)\\s*\\(([^)]*)\\)")
    private static let arrowPattern = try! NSRegularExpression(pattern: "^(?:const|let|var)\\s+([A-Za-z_$][A-Za-z0-9_$]*)\\s*=\\s*(?:function\\s*)?\\(?([^)=]*?)\\)?\\s*=>")
    private static let namedFunctionPattern = try! NSRegularExpression(pattern: "^function\\s+([A-Za-z_$][A-Za-z0-9_$]*)")
    private static let namedValuePattern = try! NSRegularExpression(pattern: "^(?:const|let|var)\\s+([A-Za-z_$][A-Za-z0-9_$]*)\\s*=\\s*(?:function\\b|\\(|[A-Za-z_$][A-Za-z0-9_$]*\\s*=>)")
    private static let callPattern = try! NSRegularExpression(pattern: "^[A-Za-z_$][A-Za-z0-9_$.]*\\s*\\(")
    private static let controlPattern = try! NSRegularExpression(pattern: "^(for|if|while|switch)\\b")
    private static let calleePattern = try! NSRegularExpression(pattern: "^([A-Za-z_$][A-Za-z0-9_$]*)\\s*\\(")
    private static let wordsPattern = try! NSRegularExpression(pattern: "\"((?:[^\"\\\\]|\\\\.)*)\"|'((?:[^'\\\\]|\\\\.)*)'|`([^`]*)`")
    private static let planPattern = try! NSRegularExpression(pattern: "^plan\\b", options: [.caseInsensitive])

    private static func groups(_ regex: NSRegularExpression, _ text: String) -> [String?]? {
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { k in
            let r = m.range(at: k)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    /// The first string among a call's arguments, outside any `{…}`.
    private static func firstStringArgument(_ call: String) -> String {
        let units = Array(call.utf16)
        var args: [UInt16] = []
        var depth = 0
        var quote: UInt16?
        var k = 0
        while k < units.count {
            let ch = units[k]
            if let q = quote {
                if depth == 0 { args.append(ch) }
                if ch == 92 {
                    k += 1
                    if depth == 0, k < units.count { args.append(units[k]) }
                } else if ch == q {
                    quote = nil
                }
                k += 1
                continue
            }
            if ch == 34 || ch == 39 || ch == 96 {
                quote = ch
                if depth == 0 { args.append(ch) }
                k += 1
                continue
            }
            if ch == 123 {
                depth += 1
            } else if ch == 125 {
                depth = Swift.max(0, depth - 1)
            } else if depth == 0 {
                args.append(ch)
            }
            k += 1
        }
        guard let words = groups(wordsPattern, String(decoding: args, as: UTF16.self)) else { return "" }
        return words[1].truthy ?? words[2].truthy ?? words[3].truthy ?? ""
    }

    static func zone(_ b: Edges?, width: Double, height: Double) -> String {
        guard let b else { return "" }
        let cx = (b.x0 + b.x1) / 2 / width, cy = (b.y0 + b.y1) / 2 / height
        let v = cy < 0.34 ? "top" : cy > 0.66 ? "bottom" : "", h = cx < 0.34 ? "left" : cx > 0.66 ? "right" : ""
        if !v.isEmpty, !h.isEmpty { return v + "-" + h }
        return !v.isEmpty ? v : !h.isEmpty ? h : "centre"
    }

    static func describe(program: ProgramText, added: [DrawingPart], width: Double, height: Double, drawnOnly: Bool,
                         mark: (Int) -> Mark?, box: (Int) -> Edges?, pending: (Int) -> Bool) -> DrawingPartList {
        let code = Array(program.code.utf16)
        let lines = indexLines(code)
        var parts: [DrawingPart] = []
        var helpers: [String] = []
        var figures: [(name: String, stage: String)] = []
        var helperNames = PieceVocabulary.pieceNames
        var current: Int?
        var section: String?
        var carry: String?
        var previousEnd = -1

        let isSpace = { (u: UInt16) -> Bool in Unicode.Scalar(u).map(JS.isWhitespace) ?? false }
        for st in program.statements {
            var b = Swift.max(0, st.start)
            let e = Swift.min(st.end, code.count)
            skipping: while true {
                while b < e, isSpace(code[b]) { b += 1 }
                if b + 1 < code.count, code[b] == 47, code[b + 1] == 47 {
                    var j = b
                    while j < code.count, code[j] != 10 { j += 1 }
                    b = j >= code.count ? e : Swift.min(j, e)
                    continue skipping
                }
                if b + 1 < code.count, code[b] == 47, code[b + 1] == 42 {
                    var j = b + 2
                    var closed = false
                    while j + 1 < code.count {
                        if code[j] == 42, code[j + 1] == 47 {
                            closed = true
                            break
                        }
                        j += 1
                    }
                    b = closed ? Swift.min(j + 2, e) : e
                    continue skipping
                }
                break
            }
            if b >= e { continue }
            let l0 = lineIndex(lines, offset: b)
            var l1 = lineIndex(lines, offset: Swift.max(b, e - 1))
            while l1 > l0, lines[l1].isBlank || lines[l1].fullComment != nil { l1 -= 1 }
            let body = JS.trim(string(code[b..<e]))
            var head: [String] = []
            var k = l0 - 1
            while k > previousEnd, k >= 0, let comment = lines[k].fullComment {
                head.insert(comment, at: 0)
                k -= 1
            }
            let headingText = head.filter { !$0.isEmpty && !matches(planPattern, $0) }.joined(separator: " / ")
            let heading: String? = headingText.isEmpty ? nil : headingText
            var blank = false
            var scan = previousEnd + 1
            while scan < l0 - head.count {
                if lines.indices.contains(scan), lines[scan].isBlank { blank = true }
                scan += 1
            }
            previousEnd = l1

            let figure = groups(figurePattern, body)
            if let figure, let name = figure[1] {
                for i in st.firstMark..<Swift.max(st.firstMark, st.endMark) {
                    if let m = mark(i), m.kind == .stage3d, let id = m.id {
                        figures.append((name, id))
                        break
                    }
                }
            }
            let fn = figure != nil ? nil : (groups(functionPattern, body) ?? groups(arrowPattern, body))
            if let fn, let name = fn[1], b >= program.helpersFrom {
                helpers.append(name + "(" + JS.trim(collapseRuns(fn[2] ?? "")) + ")")
            }
            if let named = groups(namedFunctionPattern, body) ?? groups(namedValuePattern, body), let name = named[1] { helperNames.insert(name) }
            if blank {
                section = nil
                carry = nil
            }
            var ms: [Int] = []
            var edits = 0
            for i in st.firstMark..<Swift.max(st.firstMark, st.endMark) {
                if mark(i)?.kind == .edit { edits += 1 } else { ms.append(i) }
            }
            if ms.isEmpty {
                if edits > 0 {
                    current = nil
                    carry = nil
                } else if let heading, fn == nil {
                    carry = heading
                } else if fn != nil {
                    carry = nil
                }
                continue
            }
            if edits > 0 { current = nil }
            let own = heading ?? carry
            carry = nil
            if let heading { section = heading }
            let tail = lines[l1].tailComment ?? lines[l0].tailComment
            let first = mark(ms[0])
            let step = first?.step, turn = first?.turn.flatMap { $0 == 0 ? nil : $0 } ?? 1
            if ms.allSatisfy({ mark($0)?.kind == .text }) {
                for i in ms {
                    var part = DrawingPart(id: "p\(parts.count + 1)", marks: [i])
                    part.step = step
                    part.turn = turn
                    part.isText = true
                    parts.append(part)
                    current = parts.count - 1
                }
                continue
            }
            var call: String?
            if matches(callPattern, body), !matches(controlPattern, body) {
                call = body.hasSuffix(";") ? String(body.dropLast()) : body
            }
            let callee = call.flatMap { groups(calleePattern, $0)?[1] }
            let piece = callee.flatMap { helperNames.contains($0) || PieceVocabulary.engineCalls.contains($0) ? $0 : nil }
            let desc: String? = own.map { o in tail.map { o + ": " + $0 } ?? o } ?? tail.map { t in section.map { $0 + ": " + t } ?? t }
            if let piece, let call {
                var part = DrawingPart(id: "p\(parts.count + 1)", marks: ms)
                part.step = step
                part.turn = turn
                part.statements = [DrawingPart.StatementCall(call: call, firstMark: st.firstMark, endMark: st.endMark)]
                part.piece = piece
                part.pieceText = firstStringArgument(call)
                part.desc = desc
                parts.append(part)
                current = nil
                continue
            }
            let currentPart = current.map { parts[$0] }
            if currentPart == nil || own != nil || tail != nil || currentPart!.isText || currentPart!.hasTail || blank || currentPart!.step != step || currentPart!.turn != turn {
                var part = DrawingPart(id: "p\(parts.count + 1)", marks: ms)
                part.step = step
                part.turn = turn
                part.hasTail = tail != nil
                part.desc = desc
                parts.append(part)
                current = parts.count - 1
            } else {
                parts[current!].marks.append(contentsOf: ms)
            }
            parts[current!].statements.append(DrawingPart.StatementCall(call: call, firstMark: st.firstMark, endMark: st.endMark))
        }

        var all = parts + added
        for k in all.indices {
            all[k].visible = all[k].marks.filter { i in
                guard let m = mark(i), !m.isErased else { return false }
                return !(drawnOnly && pending(i))
            }
            all[k].box = Edges.union(all[k].visible.map(box))
            all[k].pending = all[k].visible.filter(pending).count
        }
        let texts = all.filter { $0.visible.count == 1 && mark($0.visible[0])?.kind == .text }
        for k in all.indices {
            let ms = all[k].visible.compactMap(mark)
            if all[k].desc == nil, !ms.isEmpty, let pb = all[k].box, ms.allSatisfy({ $0.kind == .highlight }) {
                let on = texts.filter { t in
                    guard let tb = t.box else { return false }
                    return Swift.min(tb.x1, pb.x1) - Swift.max(tb.x0, pb.x0) > 0.4 * (tb.x1 - tb.x0) && Swift.min(tb.y1, pb.y1) - Swift.max(tb.y0, pb.y0) > 0.3 * (tb.y1 - tb.y0)
                }
                if !on.isEmpty {
                    let names = on.prefix(2).map { "\"" + JS.clip(mark($0.visible[0])?.text ?? "", 30) + "\"" }
                    all[k].desc = "highlight behind " + names.joined(separator: " and ")
                }
            }
            if all[k].desc == nil, let piece = all[k].piece {
                let words = all[k].pieceText.truthy.map { " \"" + JS.clip($0, 40) + "\"" } ?? ""
                all[k].desc = piece + words + ", " + zone(all[k].box, width: width, height: height)
            }
            if all[k].desc == nil {
                let t = ms.first { $0.kind == .text }
                if ms.count == 1, let t {
                    all[k].desc = "\"" + JS.clip(t.text ?? "", 48) + "\""
                } else {
                    var kinds: [String] = []
                    for m in ms {
                        let kind = m.kind == .line && m.smooth == true ? "curve" : m.kind.rawValue
                        if !kinds.contains(kind) { kinds.append(kind) }
                    }
                    let withText = t.map { " with \"" + JS.clip($0.text ?? "", 30) + "\"" } ?? ""
                    all[k].desc = kinds.prefix(3).joined(separator: " + ") + withText + ", " + zone(all[k].box, width: width, height: height)
                }
            }
            all[k].kind = !ms.isEmpty && ms.allSatisfy({ $0.kind == .text }) ? "text" : ms.contains { $0.kind == .text } ? "mixed" : "shape"
        }
        return DrawingPartList(parts: all, helpers: helpers, figures: figures)
    }

    private static func collapseRuns(_ s: String) -> String {
        var view = String.UnicodeScalarView()
        var inRun = false
        for scalar in s.unicodeScalars {
            if JS.isWhitespace(scalar) {
                if !inRun { view.append(" ") }
                inRun = true
            } else {
                view.append(scalar)
                inRun = false
            }
        }
        return String(view)
    }
}
