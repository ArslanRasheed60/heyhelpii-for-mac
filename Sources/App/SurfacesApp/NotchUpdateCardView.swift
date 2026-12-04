import AppKit
import HelpiiDesign
import EdgeDeckKit
import NotchChatUI
import NotchCore
import SwiftUI

// MARK: Rules

public extension NotchUpdateCard {
    /// The stamp's and chip's seed, from the rail key.
    static func stampSeed(railKey: String) -> Int {
        railKey.unicodeScalars.reduce(7) { ($0 * 31 + Int($1.value)) & 0xffff }
    }

    /// The second line when there is no summary.
    var statusLine: String {
        switch kind {
        case .needsYou: "Needs you"
        case .failed: isStopped ? "Interrupted" : "Didn't finish"
        case .done: "Done"
        }
    }

    /// The stamp beside the title.
    var stamp: (word: String, status: HandOffStamp.Status) {
        switch kind {
        case .needsYou: ("you", .needsYou)
        case .failed: isStopped ? ("stopped", .paused) : ("oops", .needsYou)
        case .done: ("done", .ready)
        }
    }

    /// The summary, else the status line.
    var secondLine: String { (body?.isEmpty == false ? body : nil) ?? statusLine }

    var hasSummary: Bool { body?.isEmpty == false }

    /// A card that is not done and waits on something draws the request row.
    var showsRequestRow: Bool { kind != .done && request != nil }

    /// The request row's words. With the work's title: a failure reads "Didn't finish <title>", and a big job names the title
    /// in its detail. Without one, the request's own words.
    static func requestCopy(_ request: HelpiiCardFooterRequest, title: String?) -> (title: String, detail: String) {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return (request.title, request.detail) }
        switch request {
        case .failed:
            return ("Didn't finish \(title)", request.detail)
        case .extraUsage:
            return (request.title, "\(title) is a big one. Let it keep going?")
        default:
            return (request.title, request.detail)
        }
    }

    /// The stamp shows on the request row only for a step on the Mac or a step of yours.
    static func requestShowsStamp(_ request: HelpiiCardFooterRequest) -> Bool {
        switch request {
        case .computerUse, .userStep: true
        default: false
        }
    }

    /// The request row's taped glyph.
    static func requestGlyph(_ request: HelpiiCardFooterRequest) -> HelpiiHandoffGlyph? {
        switch request {
        case .computerUse: .macStep
        case .userStep: .yourTurn
        default: nil
        }
    }

    /// Otherwise the request's detail as the row words it, nil without a request (so a failed card with no request
    /// sizes for no text though it draws its summary).
    var sizingBodyText: String? {
        if kind == .done { return body }
        return request.map { Self.requestCopy($0, title: contentTitle).detail }
    }

    /// Full report leads when there is a reply and nothing single to open.
    var reportIsPrimary: Bool {
        guard hasReply else { return false }
        switch readyOutput {
        case nil, .files?, .nothing?: return true
        default: return false
        }
    }

    var showsReadyButton: Bool { readyOutput != nil && !reportIsPrimary }

    var readyButtonSymbol: String? {
        guard let readyOutput else { return nil }
        switch readyOutput {
        case .file, .files, .link: return readyOutput.copy.symbol
        case .nothing: return nil
        }
    }

    /// "<cadence> · run <n>".
    static func routineChipText(_ routine: Routine) -> String { "\(routine.cadence) · run \(max(1, routine.runCount))" }

    /// The done card's title, over the routine's title when the run was a routine's, else the work's. With something
    /// ready to open (a file, several, a link) it says "is ready"; a name led by an -ing verb says "Finished …" only
    /// when nothing is ready. Without a name: "Your job is done" or "Your job has something ready". A link
    /// outside a routine uses the link's own ready line.
    static func doneTitle(jobName: String?, routineTitle: String?, readyOutput: ReadyOutput?) -> String {
        let isReady: Bool
        switch readyOutput {
        case .file?, .files?, .link?: isReady = true
        default: isReady = false
        }
        if case .link? = readyOutput, routineTitle == nil, let output = readyOutput { return output.copy.title }
        let name = (routineTitle ?? jobName)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { return isReady ? "Your job has something ready" : "Your job is done" }
        if !isReady { return doneTitle(jobName: name) }
        return "\(name) is ready"
    }
}

/// The file kinds the preview's badge names.
public struct NotchUpdateFileKind: Equatable, Sendable {
    public var symbol: String
    public var tintHex: String
    public var label: String

    static let table: [(extensions: Set<String>, symbol: String, tintHex: String, label: String)] = [
        (["pdf"], "doc.richtext.fill", "#EF4444", "PDF"),
        (["png", "jpg", "jpeg", "gif", "tiff", "heic", "webp", "bmp", "svg"], "photo.fill", "#EC4899", "Image"),
        (["csv", "tsv", "xlsx", "xls", "numbers"], "tablecells.fill", "#22C55E", "Spreadsheet"),
        (["doc", "docx", "pages", "rtf", "odt"], "doc.text.fill", "#2563EB", "Document"),
        (["md", "markdown"], "text.alignleft", "#6366F1", "Markdown"),
        (["txt"], "doc.plaintext.fill", "#64748B", "Text"),
        (["html", "htm"], "globe", "#F97316", "Web page"),
        (["key", "ppt", "pptx"], "rectangle.on.rectangle.fill", "#F59E0B", "Slides"),
        (["mp4", "mov", "m4v", "webm"], "film.fill", "#8B5CF6", "Video"),
        (["mp3", "wav", "m4a", "aac", "flac"], "waveform", "#14B8A6", "Audio"),
        (["json", "yaml", "yml", "toml", "xml"], "curlybraces", "#EAB308", "Data"),
        (["swift", "ts", "tsx", "js", "jsx", "py", "rb", "go", "rs", "java", "kt", "c", "cpp", "h", "hpp", "sh", "css", "scss"],
         "chevron.left.forwardslash.chevron.right", "#A855F7", "Code"),
        (["app"], "app.badge.fill", "#0EA5E9", "App"),
        (["zip", "tar", "gz", "bz2", "7z", "dmg"], "doc.zipper", "#78716C", "Archive"),
    ]

    /// A link is `link` blue; a path with no extension is a folder.
    public static func kind(forPath path: String) -> NotchUpdateFileKind {
        let lowered = path.lowercased()
        if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") { return NotchUpdateFileKind(symbol: "link", tintHex: "#3B82F6", label: "Link") }
        let ext = (lowered as NSString).pathExtension
        if ext.isEmpty { return NotchUpdateFileKind(symbol: "folder.fill", tintHex: "#0EA5E9", label: "Folder") }
        if let row = table.first(where: { $0.extensions.contains(ext) }) { return NotchUpdateFileKind(symbol: row.symbol, tintHex: row.tintHex, label: row.label) }
        return NotchUpdateFileKind(symbol: "doc.fill", tintHex: "#94A3B8", label: ext.uppercased())
    }
}

/// `HelpiiNotchUpdatePreview` sizing: as tall as the card's text block, 1.3 times as wide, at most 132.
public enum NotchUpdatePreviewSize {
    public static func size(blockHeight: CGFloat) -> CGSize {
        CGSize(width: min(132, (1.3 * blockHeight).rounded()), height: blockHeight)
    }
}

// MARK: Views

/// What the card's buttons do.
struct NotchUpdateCardActions {
    var openPreview: () -> Void = {}
    var openReady: () -> Void = {}
    var fullReport: () -> Void = {}
    var request: (HelpiiCardFooterRequest, String) -> Void = { _, _ in }
    var dismiss: () -> Void = {}
}

/// `HelpiiNotchUpdateSurface`: 12 at the sides, `max(top, 30) − 2` on top, 14 below, top-leading, with the dismiss in a
/// header laid over the top. A done card, or one with nothing to answer, draws the standard layout; a card that waits
/// on something draws the request row.
struct HelpiiNotchUpdateSurfaceView: View {
    let card: NotchUpdateCard
    let top: CGFloat
    let remaining: Double?
    /// The text block's height (`NotchUpdateCardSizing.block`): the preview is this tall.
    let blockHeight: CGFloat
    let thumbnail: (String) -> NSImage?
    let actions: NotchUpdateCardActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var seed: Int { NotchUpdateCard.stampSeed(railKey: card.railKey) }

    var body: some View {
        Group {
            if card.showsRequestRow, let request = card.request {
                NotchUpdateRequestRow(card: card, request: request, seed: seed, perform: actions.request)
            } else {
                standard
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, max(top, 30) - 2)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .overlay(alignment: .top) { header }
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
        .animation(.easeOut(duration: 0.1), value: card)
    }

    // MARK: Standard layout

    private var standard: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: card.hasSummary ? 9 : 12) {
                HStack(alignment: card.hasSummary ? .top : .center, spacing: 10) {
                    face
                    VStack(alignment: .leading, spacing: card.hasSummary ? 3 : 1) {
                        HStack(alignment: .center, spacing: 8) {
                            Text(card.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.white.opacity(0.95)).lineLimit(1)
                            NotchHeyHelpiiChatStamp(word: card.stamp.word, status: card.stamp.status, seed: seed).layoutPriority(1)
                            if card.kind == .done, let routine = card.routine { routineChip(routine).layoutPriority(1) }
                        }
                        Text(card.secondLine)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.62))
                            .lineLimit(card.hasSummary ? 3 : 1)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(minHeight: 32, alignment: .top)
                buttons.padding(.leading, 42)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if card.kind == .done, let first = card.previewPaths.first {
                HelpiiNotchUpdatePreview(
                    path: first, moreCount: card.previewPaths.count - 1, size: NotchUpdatePreviewSize.size(blockHeight: blockHeight),
                    thumbnail: thumbnail, open: actions.openPreview)
            }
        }
    }

    /// The work's note chip at 32, taped; with none, a tick on a white disc.
    @ViewBuilder private var face: some View {
        if let chip = card.chip {
            NotchHeyHelpiiChatTapedChip(chip: chip, showsTape: true)
        } else {
            Image(systemName: "checkmark")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.85))
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.white))
        }
    }

    private func routineChip(_ routine: NotchUpdateCard.Routine) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "repeat").font(.system(size: 9, weight: .bold))
            Text(NotchUpdateCard.routineChipText(routine)).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(Color.white.opacity(0.7))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule(style: .continuous).fill(Color.white.opacity(0.1)))
        .help("Routine: \(routine.title)")
    }

    /// What is ready to open, then Full report; the report leads when there is nothing single to open.
    private var buttons: some View {
        HStack(spacing: 10) {
            if card.showsReadyButton, let output = card.readyOutput {
                HelpiiGelButton(
                    output.copy.button, systemImageName: card.readyButtonSymbol, appearance: .primaryBlue, cornerRadius: 100, minimumHeight: 34, labelFontSize: 13,
                    action: actions.openReady)
            }
            if card.hasReply {
                HelpiiGelButton(
                    ArcCopy.fullReport, systemImageName: "doc.text", appearance: card.reportIsPrimary ? .primaryBlue : .secondaryWhite, cornerRadius: 100,
                    minimumHeight: 34, labelFontSize: 13, action: actions.fullReport)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Spacer()
            Button(action: actions.dismiss) {
                ZStack {
                    if card.kind == .done {
                        Circle().stroke(Color.white.opacity(0.12), lineWidth: 1.8).frame(width: 24, height: 24)
                        Circle().trim(from: 0, to: max(0, min(1, (remaining ?? HelpiiNotchUpdates.doneLifetime) / HelpiiNotchUpdates.doneLifetime)))
                            .stroke(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: 24, height: 24)
                            .animation(.linear(duration: HelpiiNotchUpdates.tickInterval), value: remaining)
                    }
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.white.opacity(0.1)))
                }
                .frame(width: 24, height: 24)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .helpiiSettingsHover(cornerRadius: 999, role: .icon)
            .help("Dismiss")
        }
        .padding(.trailing, 12)
        .frame(height: max(top, 30))
        .padding(.top, 4)
        .offset(y: -6)
    }
}

/// `HelpiiCardFooterRequestRow` on the dark notch: the icon, the request's title with the "you" stamp, its detail, and
/// the buttons that answer it.
struct NotchUpdateRequestRow: View {
    let card: NotchUpdateCard
    let request: HelpiiCardFooterRequest
    let seed: Int
    let perform: (HelpiiCardFooterRequest, String) -> Void

    private var copy: (title: String, detail: String) { NotchUpdateCard.requestCopy(request, title: card.contentTitle) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                icon
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(copy.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.white.opacity(0.95)).lineLimit(1)
                        if NotchUpdateCard.requestShowsStamp(request) {
                            NotchHeyHelpiiChatStamp(word: "you", status: .needsYou, seed: seed).layoutPriority(1)
                        }
                    }
                    if !copy.detail.isEmpty {
                        Text(copy.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.62))
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(alignment: .center, spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { answerButtons }
                    VStack(alignment: .leading, spacing: 8) { answerButtons }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 42)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(copy.detail.isEmpty ? copy.title : "\(copy.title). \(copy.detail)")
    }

    /// The taped hand-off glyph on the work's paper for a step.
    @ViewBuilder private var icon: some View {
        if let glyph = NotchUpdateCard.requestGlyph(request) {
            if let chip = card.chip {
                HelpiiHandoffChip(glyph: glyph, paper: chip.fill.color, ink: chip.ink.color, seed: seed, size: 32, showsTape: true)
            } else {
                HelpiiHandoffChip(glyph: glyph, stock: 0, seed: seed, size: 32, showsTape: true)
            }
        } else {
            Image(systemName: request.symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.85))
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.white))
        }
    }

    /// Gel capsules 34 high with 13 pt labels, blue or white as each button's case gives.
    @ViewBuilder private var answerButtons: some View {
        ForEach(Array(request.buttons.enumerated()), id: \.offset) { _, button in
            HelpiiGelButton(
                button.title, systemImageName: button.symbol, appearance: button.isPrimary ? .primaryBlue : .secondaryWhite, cornerRadius: 100, minimumHeight: 34,
                labelFontSize: 13
            ) { perform(request, button.title) }
        }
    }
}

/// `HelpiiNotchUpdatePreview`: the first file's picture on a white card, tilted 2° until the pointer is over it, with
/// its kind bottom-left and "+N" top-right.
struct HelpiiNotchUpdatePreview: View {
    let path: String
    let moreCount: Int
    let size: CGSize
    let thumbnail: (String) -> NSImage?
    let open: () -> Void
    @ViewState private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var kind: NotchUpdateFileKind { NotchUpdateFileKind.kind(forPath: path) }

    var body: some View {
        let tint = HelpiiColorValue(hex: kind.tintHex).color
        Button(action: open) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white)
                if let image = thumbnail(path) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: size.width - 6, height: size.height - 6, alignment: .top)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(tint.opacity(0.14)).padding(3)
                    Image(systemName: kind.symbol).font(.system(size: 22, weight: .semibold)).foregroundStyle(tint.opacity(0.9))
                }
            }
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 4) {
                    Image(systemName: kind.symbol).font(.system(size: 9, weight: .semibold))
                    Text(kind.label).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                }
                .foregroundStyle(Color.black)
                .shadow(color: Color.white.opacity(0.8), radius: 1, x: 0, y: 1.5)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(HelpiiGelSurface(shape: Capsule(), appearance: .secondaryWhite))
                .padding(6)
            }
            .overlay(alignment: .topTrailing) {
                if moreCount > 0 {
                    Text("+\(moreCount)").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Color.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color.black.opacity(0.62)))
                        .padding(6)
                }
            }
            .shadow(color: Color.black.opacity(0.35), radius: 6, x: 0, y: 2)
            .rotationEffect(.degrees(isHovered || reduceMotion ? 0 : 2))
            .scaleEffect(isHovered && !reduceMotion ? 1.03 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in withAnimation(.spring(response: 0.28, dampingFraction: 0.75)) { isHovered = hovering } }
        .help("Open \((path as NSString).lastPathComponent)")
    }
}
