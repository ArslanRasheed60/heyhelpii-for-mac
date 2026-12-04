import AppKit
import HelpiiDesign
import SwiftUI

/// Full-page document with its copy pill.
public struct MarkdownViewerContentView: View {
    @ObservedObject public var documentModel: MarkdownViewerDocumentModel
    public var mayReuseNativePreview: Bool
    public var onCopyBlock: (() -> Void)?
    public var onOpenLink: ((Any) -> Void)?
    @ViewState private var didJustCopyWholeDocument = false
    @ViewState private var resetTask: Task<Void, Never>?

    public init(
        documentModel: MarkdownViewerDocumentModel,
        mayReuseNativePreview: Bool = true,
        onCopyBlock: (() -> Void)? = nil,
        onOpenLink: ((Any) -> Void)? = nil
    ) {
        self.documentModel = documentModel
        self.mayReuseNativePreview = mayReuseNativePreview
        self.onCopyBlock = onCopyBlock
        self.onOpenLink = onOpenLink
    }

    public var body: some View {
        ZStack(alignment: .topTrailing) {
            Color(nsColor: MarkdownViewerPalette.pageBackground).ignoresSafeArea()
            if let prepared = documentModel.preparedDocument {
                MarkdownViewerSelectableDocumentView(
                    path: documentModel.fileURL.path,
                    text: prepared.renderResult.attributedText,
                    reusesCachedView: mayReuseNativePreview,
                    onCopyWholeDocument: copyWholeDocument,
                    onCopyBlock: onCopyBlock,
                    onOpenLink: onOpenLink
                )
                copyPill
            } else if let error = documentModel.loadingError {
                HomeSpaceDocumentLoadingView(error: error)
            } else {
                HomeSpaceDocumentLoadingView(error: nil)
            }
        }
    }

    private var copyPill: some View {
        Button(action: copyWholeDocument) {
            HStack(spacing: 5) {
                Image(systemName: didJustCopyWholeDocument ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11, weight: .medium))
                if didJustCopyWholeDocument {
                    Text("Copied").font(.system(size: 11, weight: .medium))
                }
            }
            .foregroundStyle(Color(nsColor: MarkdownViewerPalette.copyPillForeground))
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Capsule(style: .continuous).fill(Color(nsColor: MarkdownViewerPalette.copyPillFill)))
        }
        .buttonStyle(.plain)
        .help("Copy markdown")
        .padding(.top, 18)
        .padding(.trailing, 20)
    }

    private func copyWholeDocument() {
        guard let source = documentModel.preparedDocument?.source else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(source, forType: .string)
        didJustCopyWholeDocument = true
        resetTask?.cancel()
        resetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard !Task.isCancelled else { return }
            didJustCopyWholeDocument = false
        }
    }
}

/// Scroll view around the page text view. Reuses the cached view keyed `markdown:<path>`.
struct MarkdownViewerSelectableDocumentView: NSViewRepresentable {
    var path: String
    var text: NSAttributedString
    var reusesCachedView: Bool
    var onCopyWholeDocument: () -> Void
    var onCopyBlock: (() -> Void)?
    var onOpenLink: ((Any) -> Void)?

    static func makeScrollView() -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let textView = MarkdownViewerSelectableTextView()
        textView.configureForPage()
        scroll.documentView = textView
        return scroll
    }

    func makeNSView(context: Context) -> NSScrollView {
        let key = "markdown:" + path
        if reusesCachedView, let cached = HomeSpaceNativeDocumentViewCache.shared.view(forKey: key, revision: nil) {
            return cached as! NSScrollView
        }
        let scroll = Self.makeScrollView()
        HomeSpaceNativeDocumentViewCache.shared.store(scroll, forKey: key, revision: nil)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let textView = scroll.documentView as? MarkdownViewerSelectableTextView else { return }
        textView.onCopyWholeDocumentWhenNothingSelected = onCopyWholeDocument
        textView.onCopyBlock = onCopyBlock
        textView.onOpenLink = onOpenLink
        if context.coordinator.installedText !== text {
            context.coordinator.installedText = text
            textView.setDocument(text)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var installedText: NSAttributedString?
    }
}

/// Width-keyed height memo for the inline view.
public struct MarkdownViewerInlineHeightCache: Sendable {
    public static let entryLimit = 16
    private var heightsByWidth: [Int: CGFloat] = [:]

    public init() {}

    public func height(forWidth width: CGFloat) -> CGFloat? {
        heightsByWidth[Int(width.rounded())]
    }

    public mutating func store(_ height: CGFloat, forWidth width: CGFloat) {
        if heightsByWidth.count > Self.entryLimit { heightsByWidth.removeAll() }
        heightsByWidth[Int(width.rounded())] = height
    }

    public mutating func reset() { heightsByWidth.removeAll() }
    public var count: Int { heightsByWidth.count }
}

/// Render cache for chat replies.
enum MarkdownViewerInlineRenderCache {
    final class Entry {
        let blocks: [MarkdownViewerBlock]
        let result: MarkdownViewerTextRenderer.RenderResult
        init(blocks: [MarkdownViewerBlock], result: MarkdownViewerTextRenderer.RenderResult) {
            self.blocks = blocks
            self.result = result
        }
    }

    static let countLimit = 8

    private static let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = countLimit
        return cache
    }()

    static func key(markdown: String, baseDirectory: URL?) -> String {
        markdown + "\u{1F}" + (baseDirectory?.path ?? "")
    }

    static func entry(markdown: String, baseDirectory: URL?) -> Entry {
        let cacheKey = key(markdown: markdown, baseDirectory: baseDirectory) as NSString
        if let hit = cache.object(forKey: cacheKey) { return hit }
        let blocks = MarkdownViewerParser.parse(markdown)
        let rendered = MarkdownViewerTextRenderer.render(blocks, baseDirectory: baseDirectory)
        let scaled = MarkdownViewerTextRenderer.RenderResult(
            attributedText: MarkdownViewerTextRenderer.scaled(
                rendered.attributedText, by: MarkdownViewerTextRenderer.inlineDocumentScale
            ),
            remoteImageSourcesToLoad: rendered.remoteImageSourcesToLoad
        )
        let entry = Entry(blocks: blocks, result: scaled)
        cache.setObject(entry, forKey: cacheKey)
        return entry
    }
}

/// Markdown in a chat row, at scale 0.875.
public struct MarkdownViewerInlineDocument: View {
    public var markdown: String
    public var baseDirectoryURL: URL?
    public var remoteImageLoader: (any MarkdownRemoteImageLoading)?
    @ViewState private var renderWithRemoteImages: (markdown: String, text: NSAttributedString)?

    public init(
        markdown: String,
        baseDirectoryURL: URL? = nil,
        remoteImageLoader: (any MarkdownRemoteImageLoading)? = URLSessionMarkdownRemoteImageLoader()
    ) {
        self.markdown = markdown
        self.baseDirectoryURL = baseDirectoryURL
        self.remoteImageLoader = remoteImageLoader
    }

    private var entry: MarkdownViewerInlineRenderCache.Entry {
        MarkdownViewerInlineRenderCache.entry(markdown: markdown, baseDirectory: baseDirectoryURL)
    }

    public var body: some View {
        let current = entry
        let text = renderWithRemoteImages?.markdown == markdown
            ? renderWithRemoteImages!.text
            : current.result.attributedText
        MarkdownViewerInlineTextView(markdown: markdown, text: text)
            .clipped()
            .task(id: markdown) {
                await loadRemoteImages(current)
            }
    }

    private func loadRemoteImages(_ entry: MarkdownViewerInlineRenderCache.Entry) async {
        let sources = entry.result.remoteImageSourcesToLoad
        guard let remoteImageLoader, !sources.isEmpty else { return }
        var images: [String: NSImage] = [:]
        for source in sources {
            if Task.isCancelled { return }
            if let image = await remoteImageLoader.image(for: source) { images[source] = image }
        }
        guard !Task.isCancelled else { return }
        let rendered = MarkdownViewerTextRenderer.render(
            entry.blocks, baseDirectory: baseDirectoryURL, loadedImages: images
        )
        renderWithRemoteImages = (markdown, MarkdownViewerTextRenderer.scaled(
            rendered.attributedText, by: MarkdownViewerTextRenderer.inlineDocumentScale
        ))
    }
}

struct MarkdownViewerInlineTextView: NSViewRepresentable {
    var markdown: String
    var text: NSAttributedString

    func makeNSView(context: Context) -> MarkdownViewerSelectableTextView {
        let view = MarkdownViewerSelectableTextView()
        view.configureForInline()
        return view
    }

    func updateNSView(_ view: MarkdownViewerSelectableTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.markdown = markdown
        view.onCopyWholeDocumentWhenNothingSelected = { [weak coordinator] in
            guard let coordinator else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(coordinator.markdown, forType: .string)
        }
        if coordinator.installedText !== text {
            coordinator.installedText = text
            view.setDocument(text)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: MarkdownViewerSelectableTextView,
        context: Context
    ) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let coordinator = context.coordinator
        if coordinator.measuredText !== text {
            coordinator.measuredText = text
            coordinator.heights.reset()
        }
        if let cached = coordinator.heights.height(forWidth: width) {
            return CGSize(width: width, height: cached)
        }
        let height = coordinator.measure(text, width: width)
        coordinator.heights.store(height, forWidth: width)
        return CGSize(width: width, height: height)
    }

    final class Coordinator {
        var markdown = ""
        var installedText: NSAttributedString?
        var measuredText: NSAttributedString?
        var heights = MarkdownViewerInlineHeightCache()
        private lazy var measuringView: MarkdownViewerSelectableTextView = {
            let view = MarkdownViewerSelectableTextView()
            view.configureForInline()
            return view
        }()
        private var measuringInstalled: NSAttributedString?

        @MainActor
        func measure(_ text: NSAttributedString, width: CGFloat) -> CGFloat {
            if measuringInstalled !== text {
                measuringInstalled = text
                measuringView.setDocument(text)
            }
            return MarkdownViewerInlineMeasure.height(of: measuringView, width: width)
        }
    }
}

enum MarkdownViewerInlineMeasure {
    /// `usedRect` height plus twice the inset, rounded up.
    @MainActor
    static func height(of view: NSTextView, width: CGFloat) -> CGFloat {
        view.setFrameSize(NSSize(width: width, height: view.frame.height))
        guard let container = view.textContainer, let manager = view.layoutManager else { return 0 }
        container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        return ceil(manager.usedRect(for: container).height + 2 * view.textContainerInset.height)
    }
}
