import AppKit
import HelpiiDesign
import PDFKit
import Quartz
import SwiftUI

public enum HomeSpaceDocumentCopy {
    public static let loadFailed = "This document couldn’t be loaded."
    public static let loading = "Loading document…" // home-window, HomeSpaceDocumentLoadingView
}

public struct HomeSpaceDocumentLoadingView: View {
    public var error: String?

    public init(error: String?) { self.error = error }

    public var body: some View {
        Text(error ?? HomeSpaceDocumentCopy.loading)
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .padding(error == nil ? 0 : 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Routes any file to its preview. `mayMountDocument` defers the heavy views until the host's column animation has
/// finished; the host owns that timing.
public struct HomeSpaceArtifactPreviewContent: View {
    public var fileURL: URL
    public var mayMountDocument: Bool
    public var remoteImageLoader: (any MarkdownRemoteImageLoading)?
    public var onCopyBlock: (() -> Void)?
    @ViewState private var loadedAsset: HomeSpacePreviewAsset?
    @ViewState private var didFail = false

    public init(
        fileURL: URL,
        mayMountDocument: Bool = true,
        remoteImageLoader: (any MarkdownRemoteImageLoading)? = nil,
        onCopyBlock: (() -> Void)? = nil
    ) {
        self.fileURL = fileURL
        self.mayMountDocument = mayMountDocument
        self.remoteImageLoader = remoteImageLoader
        self.onCopyBlock = onCopyBlock
    }

    private var isMarkdown: Bool {
        HomeSpacePreviewRoute.route(forExtension: fileURL.pathExtension) == .markdown
    }

    public var body: some View {
        VStack(spacing: 12) {
            if isMarkdown {
                HomeSpaceMarkdownPreview(
                    fileURL: fileURL,
                    remoteImageLoader: remoteImageLoader,
                    mayMountDocument: mayMountDocument,
                    onCopyBlock: onCopyBlock
                )
            } else if didFail {
                HomeSpaceDocumentLoadingView(error: HomeSpaceDocumentCopy.loadFailed)
            } else if mayMountDocument, let loadedAsset {
                assetView(loadedAsset)
            } else {
                HomeSpaceDocumentLoadingView(error: nil)
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: fileURL) { await load() }
    }

    @ViewBuilder
    private func assetView(_ asset: HomeSpacePreviewAsset) -> some View {
        switch asset {
        case .pdf(let document):
            HomeSpacePDFPreview(fileURL: fileURL, document: document)
        case .image(let image):
            GeometryReader { proxy in
                Group {
                    if DocumentAnimatedImageSupport.isAnimated(image) {
                        DocumentAnimatedImagePreview(image: image)
                    } else {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .center)
            }
        case .spreadsheet(let workbook):
            HomeSpaceSpreadsheetPreview(workbook: workbook, workbookIdentity: fileURL.path)
        case .quickLook(let revision):
            HomeSpaceQuickLookPreview(fileURL: fileURL, revision: revision)
                .padding(12)
        }
    }

    private func load() async {
        guard !isMarkdown else { return }
        didFail = false
        guard let revision = HomeSpaceDocumentRevision.revision(of: fileURL) else {
            didFail = true
            return
        }
        if let cached = HomeSpaceDocumentAssetCache.shared.asset(for: fileURL, revision: revision) {
            loadedAsset = cached
            return
        }
        loadedAsset = nil
        guard let asset = await HomeSpaceDocumentAssetLoader.load(url: fileURL, revision: revision) else {
            if !Task.isCancelled { didFail = true }
            return
        }
        guard !Task.isCancelled else { return }
        HomeSpaceDocumentAssetCache.shared.store(asset, for: fileURL, revision: revision)
        loadedAsset = asset
    }
}

/// Markdown body with its file watcher: padding 16, radius 8.
public struct HomeSpaceMarkdownPreview: View {
    @StateObject private var documentModel: MarkdownViewerDocumentModel
    @ViewState private var fileWatcher: MarkdownViewerFileWatcher?
    public var mayMountDocument: Bool
    public var onCopyBlock: (() -> Void)?
    private let fileURL: URL

    public init(
        fileURL: URL,
        remoteImageLoader: (any MarkdownRemoteImageLoading)? = nil,
        mayMountDocument: Bool = true,
        onCopyBlock: (() -> Void)? = nil
    ) {
        self.fileURL = fileURL
        self.mayMountDocument = mayMountDocument
        self.onCopyBlock = onCopyBlock
        _documentModel = StateObject(wrappedValue: MainActor.assumeIsolated {
            MarkdownViewerDocumentModel.shared(for: fileURL, remoteImageLoader: remoteImageLoader)
        })
    }

    public var body: some View {
        Group {
            if mayMountDocument {
                MarkdownViewerContentView(documentModel: documentModel, onCopyBlock: onCopyBlock)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                HomeSpaceDocumentLoadingView(error: nil)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            documentModel.load()
            let model = documentModel
            fileWatcher = MarkdownViewerFileWatcher(fileURL: fileURL) {
                MainActor.assumeIsolated { model.load() }
            }
        }
        .onDisappear {
            fileWatcher = nil
            documentModel.cancel()
        }
    }
}

public struct HomeSpacePDFPreview: NSViewRepresentable {
    // Document column surface, home-window token.
    static let surface = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 28 / 255, green: 28 / 255, blue: 27 / 255, alpha: 1)
            : NSColor(srgbRed: 243 / 255, green: 243 / 255, blue: 242 / 255, alpha: 1)
    }

    public var fileURL: URL
    public var document: PDFDocument

    public init(fileURL: URL, document: PDFDocument) {
        self.fileURL = fileURL
        self.document = document
    }

    /// Configuration per home-window.md.
    static func configure(_ view: PDFView) {
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.autoScales = true
        view.displaysPageBreaks = true
        view.backgroundColor = surface
    }

    public func makeNSView(context: Context) -> PDFView {
        let key = "pdf:" + fileURL.path
        if let cached = HomeSpaceNativeDocumentViewCache.shared.view(forKey: key, revision: nil) as? PDFView {
            return cached
        }
        let view = PDFView()
        Self.configure(view)
        HomeSpaceNativeDocumentViewCache.shared.store(view, forKey: key, revision: nil)
        return view
    }

    public func updateNSView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}

public struct HomeSpaceQuickLookPreview: NSViewRepresentable {
    public var fileURL: URL
    public var revision: String

    public init(fileURL: URL, revision: String) {
        self.fileURL = fileURL
        self.revision = revision
    }

    public func makeNSView(context: Context) -> NSView {
        let key = "quicklook:" + fileURL.path
        if let cached = HomeSpaceNativeDocumentViewCache.shared.view(forKey: key, revision: revision) {
            return cached
        }
        guard let view = QLPreviewView(frame: .zero, style: .normal) else { return NSView() }
        view.autostarts = true
        view.shouldCloseWithWindow = false
        view.previewItem = fileURL as NSURL
        HomeSpaceNativeDocumentViewCache.shared.store(view, forKey: key, revision: revision)
        return view
    }

    public func updateNSView(_ view: NSView, context: Context) {}
}
