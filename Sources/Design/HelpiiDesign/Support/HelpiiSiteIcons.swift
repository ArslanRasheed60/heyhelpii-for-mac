import AppKit
import SwiftUI

/// Site icons for link chips and source rows. HeyHelpii has no such server, so the app supplies a loader that reads the
/// site's own icon. Icons are kept in memory for the run; a host that gave nothing is not asked again.
@MainActor
public final class HelpiiSiteIconStore: ObservableObject {
    public typealias Loader = @Sendable (_ host: String) async -> Data?

    public static let shared = HelpiiSiteIconStore()

    /// Set once by the app. With no loader every host shows its fallback.
    public var loader: Loader?

    @Published public private(set) var icons: [String: NSImage] = [:]
    private var asked: Set<String> = []

    public init(loader: Loader? = nil) {
        self.loader = loader
    }

    /// The host a link's icon is filed under: lowercased, as the URL gives it.
    public nonisolated static func host(ofURLString urlString: String) -> String? {
        guard let host = URL(string: urlString.trimmingCharacters(in: .whitespaces))?.host, !host.isEmpty else { return nil }
        return host.lowercased()
    }

    /// The icon if it is in hand; otherwise nil, and the first ask for a host starts its load.
    public func icon(forHost host: String) -> NSImage? {
        if let icon = icons[host] { return icon }
        guard let loader, !asked.contains(host) else { return nil }
        asked.insert(host)
        Task { [weak self] in
            guard let data = await loader(host), let image = NSImage(data: data), image.isValid, image.size.width > 0 else { return }
            self?.icons[host] = image
        }
        return nil
    }

    /// For tests and previews.
    public func setIcon(_ image: NSImage, forHost host: String) {
        asked.insert(host)
        icons[host] = image
    }
}

/// `HomeSpaceLinkFavicon { urlString, size, fallback }`: the site's icon, scaled to fit a square, or the fallback while
/// there is none.
public struct HomeSpaceLinkFavicon<Fallback: View>: View {
    var urlString: String
    var size: CGFloat
    var fallback: () -> Fallback

    @ObservedObject private var store: HelpiiSiteIconStore

    public init(urlString: String, size: CGFloat, store: HelpiiSiteIconStore? = nil, @ViewBuilder fallback: @escaping () -> Fallback) {
        self.urlString = urlString
        self.size = size
        self.fallback = fallback
        self.store = store ?? .shared
    }

    public var body: some View {
        Group {
            if let host = HelpiiSiteIconStore.host(ofURLString: urlString), let icon = store.icon(forHost: host) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                fallback()
            }
        }
        .frame(width: size, height: size)
    }
}
