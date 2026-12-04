import InkNotesKit
import SwiftUI

public struct InkGroupView: View {
    let group: InkGroup

    public init(group: InkGroup) { self.group = group }

    public static let interactiveKinds: Set<InkDocument.Kind> = [.question, .letter, .form, .connect, .items, .quiz, .todo, .gallery, .event, .criteria, .review, .ask]

    public var body: some View {
        if Self.interactiveKinds.contains(group.kind) {
            InkActedOn(group: group) { InkBlockBody(group: group) }
        } else {
            InkBlockBody(group: group)
        }
    }
}

struct InkBlockBody: View {
    @Environment(\.inkClock) private var clock
    let group: InkGroup

    var body: some View {
        if group.kind == .tiles {
            InkTilesView(group: group)
        } else if let block = group.blocks.first {
            content(block)
        }
    }

    @ViewBuilder
    private func content(_ block: InkLiveNote.Block) -> some View {
        switch group.kind {
        case .heading: InkHeadingView(block: block)
        case .answer: InkAnswerView(block: block)
        case .paragraph, .quote, .unknown: InkProseView(block: block)
        case .list, .checklist, .numbered: InkListView(block: block)
        case .table: InkTableView(block: block)
        case .code: InkCodeView(block: block)
        case .rule: InkRuleView(block: block)
        case .figure: InkFiguresView(group: group)
        case .sticky: InkStickiesView(group: group)
        case .ticket: InkTicketView(block: block)
        case .receipt: InkReceiptView(block: block)
        case .photo: InkPhotosView(group: group)
        case .place: InkPlaceView(block: block)
        case .day: InkDayView(block: block)
        case .letter: InkLetterView(block: block)
        case .clip: InkClipView(block: block)
        case .file: files
        case .link: links
        case .ask: InkAsksView(group: group)
        case .question: InkQuestionView(block: block)
        case .chart: InkChartView(block: block)
        case .note: InkMarginNote(block: block)
        case .spark: InkSparkView(block: block)
        case .status: InkStatusBoard(group: group)
        case .progress: InkProgressView(block: block)
        case .tally: InkTallyView(block: block)
        case .streak: InkStreakView(block: block)
        case .countdown: InkCountdownView(block: block)
        case .pipeline: InkPipelineView(block: block)
        case .run: InkRunView(block: block)
        case .quiet: InkQuietView(block: block)
        case .review: InkReviewView(block: block)
        case .tiles: InkTilesView(group: group)
        case .form: InkFormView(block: block)
        case .connect: InkConnectView(block: block)
        case .items: InkItemsView(block: block)
        case .quiz: InkQuizView(block: block)
        case .todo: InkTodoView(block: block)
        case .gallery: InkGalleryView(block: block)
        case .event: InkEventView(block: block)
        case .criteria: InkCriteriaView(block: block)
        case .drawing: InkSketchView(block: block)
        }
    }

    @ViewBuilder
    private var files: some View {
        if InkGrouping.isSupportingFiles(group) {
            InkSupportingFilesView(group: group)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(group.blocks) { InkFileCard(block: $0) }
            }
        }
    }

    /// Made links get a card; the rest stay a sources row.
    @ViewBuilder
    private var links: some View {
        let made = group.blocks.compactMap { block -> (InkLiveNote.Block, String, InkMadeLinks.Match)? in
            let value = block.stamp(at: clock).value
            guard value.attributes[InkGrouping.madeLinkKey] != nil, let url = value.attribute("url") else { return nil }
            return (block, url, InkMadeLinks.match(url: url))
        }
        let rest = group.blocks.filter { block in !made.contains { $0.0.id == block.id } }
        VStack(alignment: .leading, spacing: 8) {
            ForEach(made, id: \.0.id) { InkMadeLinkCard(block: $0.0, url: $0.1, made: $0.2) }
            if !rest.isEmpty { InkSourcesView(group: InkGroup(kind: .link, blocks: rest)) }
        }
    }
}
