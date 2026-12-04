import AppKit
import HelpiiDesign
import PDFKit
import Quartz
import QuickLookThumbnailing
import SwiftUI

/// ViewersKit's host replaces the built-in preview when the app sets this. HomeWindowKit does not depend on ViewersKit.
@MainActor
public enum HomeSpaceDocumentPreviewProvider {
    public static var preview: ((_ path: String, _ mayMountDocument: Bool) -> AnyView)?
}

struct HeyHelpiiWindowDocumentColumn: View {
    var path: String
    var actions: HeyHelpiiWindowActions
    var analytics: HeyHelpiiWindowAnalytics
    var close: () -> Void

    @ViewState private var mayMountDocument = false

    /// Mounting waits for the column spring.
    static let defaultMountDelay: Duration = .milliseconds(320)

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                if let preview = HomeSpaceDocumentPreviewProvider.preview {
                    preview(path, mayMountDocument)
                } else {
                    HomeSpaceArtifactPreviewContent(path: path, mayMountDocument: mayMountDocument)
                }
            }
                .id(path)
                .zIndex(1)
        }
        .background(HelpiiGlassAwareFill(HomeSpaceWindowTheme.documentColumnSurface, glassOpacity: HeyHelpiiWindowMetrics.glassCardOpacity))
        .clipShape(RoundedRectangle(cornerRadius: HeyHelpiiWindowMetrics.cardCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: HeyHelpiiWindowMetrics.cardCornerRadius)
                .stroke(WindowInk.hairline.opacity(HeyHelpiiWindowMetrics.cardStrokeOpacity), lineWidth: 1)
        }
        .padding(.top, HeyHelpiiWindowMetrics.cardPaddingTop)
        .padding(.bottom, HeyHelpiiWindowMetrics.cardPaddingBottom)
        .padding(.trailing, HeyHelpiiWindowMetrics.cardPaddingTrailing)
        .task {
            try? await Task.sleep(for: Self.defaultMountDelay)
            mayMountDocument = true
        }
    }

    private var header: some View {
        let style = HeyHelpiiFileTypeStyle.guessed(forPath: path)
        return HStack(spacing: 8) {
            Image(systemName: style.symbolName)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color(hex: style.tintHex)))
            Text((path as NSString).lastPathComponent)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(WindowInk.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(path)
            Text(style.kindLabel)
                .font(.system(size: 11.5))
                .foregroundStyle(WindowInk.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            HomeSpacePreviewHeaderButton(systemImageName: "arrow.up.forward.app", help: HeyHelpiiWindowCopy.openInItsApp) {
                analytics.record(action: HeyHelpiiWindowAnalyticsAction.documentOpenInApp, properties: [:])
                actions.openFile(path: path)
            }
            HomeSpacePreviewHeaderButton(systemImageName: "folder", help: HeyHelpiiWindowCopy.showInFinder) {
                analytics.record(action: HeyHelpiiWindowAnalyticsAction.revealInFinder, properties: [:])
                actions.revealFile(path: path)
            }
            HomeSpacePreviewHeaderButton(systemImageName: "xmark", help: HeyHelpiiWindowCopy.closeEsc, action: close)
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .overlay(alignment: .bottom) { WindowHairline() }
    }
}

/// `HomeSpacePreviewHeaderButton { systemImageName, helpText, action }` with states `isHovered`, `isShowingTooltip`,
/// `tooltipTask`.
struct HomeSpacePreviewHeaderButton: View {
    static let size: CGFloat = 28
    static let cornerRadius: CGFloat = 7
    static let hoverFillOpacity = 0.08
    static let tooltipDelayMilliseconds = 450
    static let tooltipOffsetY: CGFloat = 34

    var systemImageName: String
    var help: String
    var action: () -> Void

    @ViewState private var isHovered = false
    @ViewState private var isShowingTooltip = false
    @ViewState private var tooltipTask: Task<Void, Never>?

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImageName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isHovered ? HomeSpaceWindowTheme.Token.primaryText.color : HomeSpaceWindowTheme.Token.secondaryText.color)
                .frame(width: Self.size, height: Self.size)
                .background(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                    .fill(HomeSpaceTheme.Token.ink.color.opacity(isHovered ? Self.hoverFillOpacity : 0)))
                .contentShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(help)
        .overlay(alignment: .topTrailing) {
            if isShowingTooltip {
                HomeSpacePreviewHeaderTooltip(text: help)
                    .offset(y: Self.tooltipOffsetY)
                    .transition(.scale(scale: HomeSpacePreviewHeaderTooltip.enterScale, anchor: .topTrailing).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .onHover { hovering in
            isHovered = hovering
            hoverChanged(hovering)
        }
        .onDisappear { tooltipTask?.cancel() }
    }

    /// A new hover starts the wait; leaving cancels it and hides the tooltip.
    private func hoverChanged(_ hovering: Bool) {
        tooltipTask?.cancel()
        tooltipTask = nil
        guard hovering else {
            isShowingTooltip = false
            return
        }
        tooltipTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Self.tooltipDelayMilliseconds))
            guard !Task.isCancelled else { return }
            isShowingTooltip = true
        }
    }
}

/// One line of 11 pt medium white on a dark rounded plate with a faint rim and a soft shadow.
struct HomeSpacePreviewHeaderTooltip: View {
    static let textSize: CGFloat = 11
    static let textOpacity = 0.92
    static let horizontalPadding: CGFloat = 8
    static let verticalPadding: CGFloat = 4
    static let cornerRadius: CGFloat = 6
    static let plateWhite = 0.17
    static let shadowOpacity = 0.35
    static let shadowRadius: CGFloat = 6
    static let shadowY: CGFloat = 2
    static let rimOpacity = 0.12
    static let rimWidth: CGFloat = 1
    static let enterScale: CGFloat = 0.96

    var text: String

    var body: some View {
        Text(text)
            .font(.system(size: Self.textSize, weight: .medium))
            .foregroundStyle(Color.white.opacity(Self.textOpacity))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, Self.horizontalPadding)
            .padding(.vertical, Self.verticalPadding)
            .background(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .fill(Color(white: Self.plateWhite))
                .shadow(color: .black.opacity(Self.shadowOpacity), radius: Self.shadowRadius, x: 0, y: Self.shadowY))
            .overlay(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous).stroke(Color.white.opacity(Self.rimOpacity), lineWidth: Self.rimWidth))
    }
}

struct HomeSpaceArtifactPreviewContent: View {
    var path: String
    var mayMountDocument: Bool

    var body: some View {
        VStack(spacing: 12) {
            if !mayMountDocument {
                loading
            } else if !FileManager.default.fileExists(atPath: path) {
                failed
            } else {
                routed
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var routed: some View {
        let url = URL(fileURLWithPath: path)
        switch HeyHelpiiDocumentRoute.route(path: path) {
        case .pdf:
            if let document = PDFDocument(url: url) {
                HomeSpacePDFView(document: document)
            } else {
                failed
            }
        case .image:
            if let image = NSImage(contentsOf: url) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(12)
            } else {
                failed
            }
        case .markdown:
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                ScrollView(.vertical) {
                    HeyHelpiiReplyView(text: text, openURL: { _ in })
                        .padding(16)
                        .background(RoundedRectangle(cornerRadius: 8).fill(HomeSpaceWindowTheme.mainCardSurface))
                }
            } else {
                failed
            }
        case .html, .spreadsheet, .quickLook:
            // Quick Look shows both for now.
            HomeSpaceQuickLookView(url: url)
        }
    }

    private var loading: some View {
        Text(HeyHelpiiWindowCopy.loadingDocument)
            .font(.system(size: 13))
            .foregroundStyle(WindowInk.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var failed: some View {
        Text(HeyHelpiiWindowCopy.documentFailed)
            .font(.system(size: 13))
            .foregroundStyle(WindowInk.secondary)
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// `singlePageContinuous`, vertical, autoscales, page breaks, surface background.
struct HomeSpacePDFView: NSViewRepresentable {
    var document: PDFDocument

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        Self.configure(view)
        view.document = document
        return view
    }

    func updateNSView(_ nsView: PDFView, context: Context) {
        if nsView.document !== document { nsView.document = document }
    }

    static func configure(_ view: PDFView) {
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.autoScales = true
        view.displaysPageBreaks = true
        view.backgroundColor = HomeSpaceWindowTheme.Token.documentColumnSurface.nsColor
    }
}

/// `autostarts true`, `shouldCloseWithWindow false`.
struct HomeSpaceQuickLookView: NSViewRepresentable {
    var url: URL

    func makeNSView(context: Context) -> NSView {
        guard let view = QLPreviewView(frame: .zero, style: .normal) else { return NSView() }
        view.autostarts = true
        view.shouldCloseWithWindow = false
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? QLPreviewView else { return }
        if (view.previewItem as? NSURL) != (url as NSURL) { view.previewItem = url as NSURL }
    }
}

/// `HomeSpaceArtifactThumbnailLoader`: a queue of 2, a cache of 128 and 32 MiB, images by `CGImageSource`, web page files
/// photographed in a hidden web view (`HomeSpaceWebPageSnapshotter`), everything else by Quick Look with the thumbnail
/// representation.
public final class HeyHelpiiThumbnailLoader: @unchecked Sendable {
    public static let shared = HeyHelpiiThumbnailLoader()

    private let queue: OperationQueue
    let cache: NSCache<NSString, NSImage>
    /// How a web page file is photographed. Replaced in tests, which open no web view.
    var webPageSnapshot: @Sendable (URL, CGFloat) async -> NSImage? = { url, scale in
        await HomeSpaceWebPageSnapshotter.shared.snapshot(fileURL: url, scale: scale)
    }

    public init() {
        queue = OperationQueue()
        queue.name = "HeyHelpii.artifact-thumbnails"
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = HeyHelpiiThumbnailLimits.maxConcurrent
        cache = NSCache()
        cache.countLimit = HeyHelpiiThumbnailLimits.cacheCount
        cache.totalCostLimit = HeyHelpiiThumbnailLimits.cacheTotalCost
    }

    var maxConcurrentOperationCount: Int { queue.maxConcurrentOperationCount }

    public func thumbnail(path: String, scale: CGFloat) async -> NSImage? {
        let key = "\(path)@\(scale)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let ext = (path as NSString).pathExtension.lowercased()
        let image: NSImage?
        if HeyHelpiiThumbnailLimits.imageExtensions.contains(ext) {
            image = await decodeImage(path: path, scale: scale)
        } else if HomeSpaceWebPageSnapshotter.isWebPage(path: path) {
            // Quick Look gives a web page file a generic icon. Quick Look stays the fallback.
            if let page = await webPageSnapshot(URL(fileURLWithPath: path), scale) {
                image = page
            } else {
                image = await quickLook(path: path, scale: scale)
            }
        } else {
            image = await quickLook(path: path, scale: scale)
        }
        if let image {
            let cost = Int(image.size.width * image.size.height * scale * scale * 4)
            cache.setObject(image, forKey: key, cost: cost)
        }
        return image
    }

    private func decodeImage(path: String, scale: CGFloat) async -> NSImage? {
        let maxPixel = max(HeyHelpiiThumbnailLimits.targetSize.width, HeyHelpiiThumbnailLimits.targetSize.height) * scale
        return await withCheckedContinuation { continuation in
            queue.addOperation {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                ]
                guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)))
            }
        }
    }

    private func quickLook(path: String, scale: CGFloat) async -> NSImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: URL(fileURLWithPath: path),
            size: HeyHelpiiThumbnailLimits.targetSize,
            scale: scale,
            representationTypes: .thumbnail
        )
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
    }
}

struct ThumbnailImage: View {
    var path: String
    var placeholderSymbolSize: CGFloat

    @ViewState private var image: NSImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    WindowInk.primary.opacity(0.14)
                    Image(systemName: "doc.fill")
                        .font(.system(size: placeholderSymbolSize))
                        .foregroundStyle(WindowInk.secondary)
                }
            }
        }
        .task(id: path) {
            image = await HeyHelpiiThumbnailLoader.shared.thumbnail(path: path, scale: displayScale)
        }
    }
}

