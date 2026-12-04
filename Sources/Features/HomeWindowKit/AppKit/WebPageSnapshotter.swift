import AppKit
import WebKit

/// `HomeSpaceWebPageSnapshotter { webView, navigationContinuation, navigationToken, isBusy, waiters }`: the preview
/// picture of a web page file. The page is loaded in one hidden web view and photographed; callers take turns.
@MainActor
public final class HomeSpaceWebPageSnapshotter: NSObject, WKNavigationDelegate {
    public static let shared = HomeSpaceWebPageSnapshotter()

    public static let fileExtensions: Set<String> = ["html", "htm", "xhtml"]
    public static let pageSize = CGSize(width: 1280, height: 800)
    /// The picture is 720 pixels wide whatever the screen: the snapshot width in points is 720 over the scale.
    public static let snapshotPixelWidth: CGFloat = 720
    public static let fallbackScale: CGFloat = 2
    public static let settleNanoseconds: UInt64 = 600_000_000
    public static let navigationTimeoutNanoseconds: UInt64 = 8_000_000_000

    private var webView: WKWebView?
    private var navigationContinuation: CheckedContinuation<Bool, Never>?
    private var navigationToken = 0
    private var isBusy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public nonisolated static func isWebPage(path: String) -> Bool {
        fileExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    public nonisolated static func snapshotWidth(scale: CGFloat) -> CGFloat {
        snapshotPixelWidth / (scale > 0 ? scale : fallbackScale)
    }

    public func snapshot(fileURL: URL, scale: CGFloat? = nil) async -> NSImage? {
        await acquire()
        defer { release() }
        let webView = self.webView ?? makeWebView()
        self.webView = webView
        guard await load(fileURL, in: webView) else {
            webView.stopLoading()
            return nil
        }
        try? await Task.sleep(nanoseconds: Self.settleNanoseconds)
        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(origin: .zero, size: Self.pageSize)
        configuration.snapshotWidth = NSNumber(value: Double(Self.snapshotWidth(scale: scale ?? NSScreen.main?.backingScaleFactor ?? Self.fallbackScale)))
        let image: NSImage? = await withCheckedContinuation { continuation in
            webView.takeSnapshot(with: configuration) { image, _ in continuation.resume(returning: image) }
        }
        // The page is let go once photographed, so nothing in it keeps running.
        webView.loadHTMLString("", baseURL: nil)
        return image
    }

    /// Nothing is kept between pages, and no sound or video starts by itself.
    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let webView = WKWebView(frame: CGRect(origin: .zero, size: Self.pageSize), configuration: configuration)
        webView.navigationDelegate = self
        return webView
    }

    /// The file may read its own folder; the load is given 8 seconds.
    private func load(_ fileURL: URL, in webView: WKWebView) async -> Bool {
        navigationToken += 1
        let token = navigationToken
        return await withCheckedContinuation { continuation in
            navigationContinuation = continuation
            webView.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: Self.navigationTimeoutNanoseconds)
                self?.finishNavigation(token: token, succeeded: false)
            }
        }
    }

    private func finishNavigation(token: Int, succeeded: Bool) {
        guard token == navigationToken, let continuation = navigationContinuation else { return }
        navigationContinuation = nil
        continuation.resume(returning: succeeded)
    }

    private func acquire() async {
        guard isBusy else {
            isBusy = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty {
            isBusy = false
        } else {
            waiters.removeFirst().resume()
        }
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishNavigation(token: navigationToken, succeeded: true)
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finishNavigation(token: navigationToken, succeeded: false)
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        finishNavigation(token: navigationToken, succeeded: false)
    }
}
