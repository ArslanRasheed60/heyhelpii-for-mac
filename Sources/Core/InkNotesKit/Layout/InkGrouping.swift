import Foundation

/// A sheet row's worth of blocks.
public struct InkGroup: Sendable, Equatable, Identifiable {
    public var kind: InkDocument.Kind
    public var blocks: [InkLiveNote.Block]

    public init(kind: InkDocument.Kind, blocks: [InkLiveNote.Block]) {
        self.kind = kind
        self.blocks = blocks
    }

    public var id: String { blocks.first?.id ?? kind.rawValue }
}

public enum InkGrouping {
    /// Adjacent blocks of these kinds become one row.
    public static let mergingKinds: Set<InkDocument.Kind> = [.figure, .ask, .link, .sticky, .photo, .status]
    /// Headings that already say a link run is its sources.
    public static let sourceWords = ["source", "link", "reference", "reading", "read more", "citation"]
    /// Short text that names a list of sources.
    public static func readsAsSources(_ text: String) -> Bool {
        let lowered = InkInlineMarker.strip(text).lowercased()
        return lowered.count < 33 && sourceWords.contains { lowered.contains($0) }
    }

    /// Tag on a link block that takes a made-link card.
    public static let madeLinkKey = "_made"
    private static let madeLinkHosts: Set<String> = [
        "mail.google.com", "docs.google.com", "sheets.google.com", "drive.google.com", "calendar.google.com",
        "notion.so", "www.notion.so", "figma.com", "www.figma.com", "canva.com", "www.canva.com", "airtable.com",
    ]
    private static let madeLinkSuffixes = [".notion.site", ".vercel.app", ".netlify.app", ".github.io", ".pages.dev"]
    private static let actionPrefixes = ["open ", "open:", "view ", "edit ", "see the draft", "see the page"]

    /// A label that sends you somewhere.
    public static func isActionLabel(_ label: String) -> Bool {
        let trimmed = InkInlineMarker.strip(label).lowercased().trimmingCharacters(in: .whitespaces)
        return trimmed == "open" || actionPrefixes.contains { trimmed.hasPrefix($0) }
    }

    public static func isMadeHost(_ host: String) -> Bool {
        let lowered = host.lowercased()
        return madeLinkHosts.contains(lowered) || madeLinkSuffixes.contains { lowered.hasSuffix($0) }
    }

    /// At most three links on a page are things the agent made rather than sources. A link is made if its label is an
    /// action; or it stands alone right after the answer; or it stands alone on a made host on a page with no file
    /// block. A label that reads as sources never is.
    public static func madeLinkIDs(blocks: [(id: String, value: InkDocument.Block)]) -> Set<String> {
        guard blocks.contains(where: { $0.value.kind == .link }) else { return [] }
        let pageHasFile = blocks.contains { $0.value.kind == .file }
        var made: Set<String> = []
        for (index, block) in blocks.enumerated() where block.value.kind == .link && made.count < 3 {
            let label = block.value.text
            guard !readsAsSources(label) else { continue }
            let alone = (index == 0 || blocks[index - 1].value.kind != .link)
                && (index + 1 >= blocks.count || blocks[index + 1].value.kind != .link)
            let host = block.value.attribute("url").flatMap { URL(string: $0)?.host } ?? ""
            let afterAnswer = index > 0 && blocks[index - 1].value.kind == .answer
            if isActionLabel(label) || (alone && afterAnswer) || (alone && !pageHasFile && isMadeHost(host)) {
                made.insert(block.id)
            }
        }
        return made
    }

    /// Blocks visible at `clock` into rows.
    public static func groups(page: InkLiveNote.Page, clock: Double, notePath: String? = nil) -> [InkGroup] {
        var groups: [InkGroup] = []
        for block in page.blocks where !block.isGone(at: clock) {
            let value = block.stamp(at: clock).value
            if let tiles = value.attributes["_tiles"] {
                if let last = groups.last, last.kind == .tiles, last.blocks.first?.stamp(at: clock).value.attributes["_tiles"] == tiles {
                    groups[groups.count - 1].blocks.append(block)
                } else {
                    groups.append(InkGroup(kind: .tiles, blocks: [block]))
                }
                continue
            }
            if mergingKinds.contains(value.kind), let index = groups.lastIndex(where: { $0.kind == value.kind }) {
                let onlyGoneBetween = groups[(index + 1)...].allSatisfy { group in group.blocks.allSatisfy { $0.goneAt != nil } }
                if index == groups.count - 1 || (block.goneAt == nil && onlyGoneBetween) {
                    groups[index].blocks.append(block)
                    continue
                }
            }
            groups.append(InkGroup(kind: value.kind, blocks: [block]))
        }
        labellingSourceRuns(&groups, page: page, clock: clock)
        tagMadeLinks(&groups, page: page, clock: clock)
        return collectingSupportingFiles(groups, notePath: notePath)
    }

    private static func tagMadeLinks(_ groups: inout [InkGroup], page: InkLiveNote.Page, clock: Double) {
        let visible = page.blocks.filter { !$0.isGone(at: clock) }.map { (id: $0.id, value: $0.stamp(at: clock).value) }
        let made = madeLinkIDs(blocks: visible)
        guard !made.isEmpty else { return }
        for group in groups.indices where groups[group].kind == .link {
            for index in groups[group].blocks.indices where made.contains(groups[group].blocks[index].id) {
                tagAll(&groups[group].blocks[index], key: madeLinkKey)
            }
        }
    }

    private static func tagAll(_ block: inout InkLiveNote.Block, key: String) {
        for index in block.stamps.indices { block.stamps[index].value.attributes[key] = "1" }
    }

    /// `_labelled=1` on a link run whose heading or page name already reads as its sources.
    private static func labellingSourceRuns(_ groups: inout [InkGroup], page: InkLiveNote.Page, clock: Double) {
        for index in groups.indices where groups[index].kind == .link {
            guard groups[index].blocks.first?.stamp(at: clock).value.attributes["_labelled"] == nil else { continue }
            var candidates = [String]()
            if index > 0, groups[index - 1].kind == .heading, let heading = groups[index - 1].blocks.first {
                candidates.append(heading.words.text)
            }
            if index == 0 { candidates.append(page.name.text) }
            if candidates.contains(where: readsAsSources) {
                tag(&groups[index].blocks[0], key: "_labelled", value: "1")
            }
        }
    }

    /// Files past the first, from the same folder, sink to one `also made` row.
    private static func collectingSupportingFiles(_ groups: [InkGroup], notePath: String?) -> [InkGroup] {
        let fileGroups = groups.filter { $0.kind == .file }
        let allFiles = fileGroups.flatMap(\.blocks)
        guard allFiles.count >= 2 else { return groups }
        func folder(_ block: InkLiveNote.Block) -> String? {
            guard let path = block.current.attribute("path") else { return nil }
            let resolved = notePath.map { InkNoteActions.resolvePath(path, notePath: $0) } ?? (path as NSString).expandingTildeInPath
            return ((resolved as NSString).standardizingPath as NSString).deletingLastPathComponent
        }
        let mainFolder = folder(allFiles[0])
        var supporting: [InkLiveNote.Block] = []
        var result: [InkGroup] = []
        var sawMain = false
        for group in groups {
            guard group.kind == .file else {
                result.append(group)
                continue
            }
            var kept: [InkLiveNote.Block] = []
            for block in group.blocks {
                if !sawMain {
                    sawMain = true
                    kept.append(block)
                } else if let mainFolder, folder(block)?.hasPrefix(mainFolder) == true {
                    supporting.append(block)
                } else {
                    kept.append(block)
                }
            }
            if !kept.isEmpty { result.append(InkGroup(kind: .file, blocks: kept)) }
        }
        guard !supporting.isEmpty else { return groups }
        tag(&supporting[0], key: "_supporting_files", value: "1")
        result.append(InkGroup(kind: .file, blocks: supporting))
        return result
    }

    private static func tag(_ block: inout InkLiveNote.Block, key: String, value: String) {
        guard !block.stamps.isEmpty else { return }
        block.stamps[block.stamps.count - 1].value.attributes[key] = value
    }

    /// Whether a group is a set of tiles' or a supporting-files row.
    public static func isSupportingFiles(_ group: InkGroup) -> Bool {
        group.kind == .file && group.blocks.first?.current.attributes["_supporting_files"] != nil
    }
}

public enum InkPageMetrics {
    public static let pageWidth = 450.0
    public static let pageHeight = 560.0
    public static let contentWidth = 378.0
    public static let bodyHeightBase = 534.0  // Body height is this minus the header

    /// Header height by (first page, has title).
    public static func headerHeight(isFirstPage: Bool, hasTitle: Bool) -> Double {
        if !isFirstPage { return 60 }
        return hasTitle ? 92 : 78
    }
}

/// The dashboard split.
public struct InkDashboardBoard: Sendable, Equatable {
    public var run: InkDocument.Block?
    public var answer: InkDocument.Block?
    public var quiet: InkDocument.Block?
    public var strip: [InkDocument.Block]
    public var move: [InkDocument.Block]
    public var sources: [InkDocument.Block]
    public var sections: [Section]
    public var overall: InkStatusState?
    public var changes: Changes

    public struct Section: Sendable, Equatable {
        public var title: String
        public var blocks: [InkDocument.Block]
    }

    public struct Changes: Sendable, Equatable {
        public var updated = 0
        public var gone = 0
        public var new = 0
    }

    public static let moveNames: Set<String> = ["your move", "needs you", "for you", "your call", "decide", "decisions", "to decide"]
    public static let leadNames: Set<String> = ["in short", "today", "this run"]

    /// Blocks first, sorted out by what they are; other blocks stay in sections under their page name.
    public init(document: InkDocument) {
        run = nil
        answer = nil
        quiet = nil
        strip = []
        move = []
        sources = []
        sections = []
        overall = nil
        changes = Changes()
        for (pageIndex, page) in document.pages.enumerated() {
            let name = InkInlineMarker.strip(page.name).inkTrimmedWhitespace
            let lowered = name.lowercased()
            let isMove = Self.moveNames.contains(lowered)
            var rest: [InkDocument.Block] = []
            for block in page.blocks {
                switch block.kind {
                case .run where run == nil:
                    run = block
                case .answer where answer == nil:
                    answer = block
                case .quiet where quiet == nil:
                    quiet = block
                case .link:
                    sources.append(block)
                default:
                    if block.attributes["_tiles"] != nil, pageIndex == 0 {
                        strip.append(block)
                    } else if isMove || block.kind == .question || block.kind == .review {
                        move.append(block)
                    } else {
                        rest.append(block)
                    }
                }
                changes.new += block.items.filter { $0.mark == .new }.count
            }
            if !rest.isEmpty {
                let title = Self.leadNames.contains(lowered) || pageIndex == 0 ? (lowered == "in short" ? "In short" : "This run") : name
                sections.append(Section(title: title, blocks: rest))
            }
        }
        let states = strip.filter { $0.kind == .status }.map { InkStatusState(word: $0.attribute("state", "status", "value") ?? "") }
        if states.contains(.bad) { overall = .bad }
        else if states.contains(.watch) { overall = .watch }
        else if !states.isEmpty { overall = .ok }
    }

    /// Board used when the page has `isBoard` or a run line.
    public static func usesBoard(_ document: InkDocument) -> Bool {
        document.pages.contains { $0.isBoard || $0.blocks.contains { $0.kind == .run } }
    }
}
