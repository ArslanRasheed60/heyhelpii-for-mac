import AppKit
import SwiftUI

/// Source of agent picture avatars. The app points it at its own Application Support folder.
public protocol HelpiiAvatarImageProviding: Sendable {
    func image(forSlug slug: String) -> NSImage?
}

public struct NoAvatarImages: HelpiiAvatarImageProviding {
    public init() {}
    public func image(forSlug slug: String) -> NSImage? { nil }
}

private struct HelpiiAvatarImageProviderKey: EnvironmentKey {
    static let defaultValue: any HelpiiAvatarImageProviding = NoAvatarImages()
}

public extension EnvironmentValues {
    var helpiiAvatarImageProvider: any HelpiiAvatarImageProviding {
        get { self[HelpiiAvatarImageProviderKey.self] }
        set { self[HelpiiAvatarImageProviderKey.self] = newValue }
    }
}

/// Avatar folder lookup: an exact `<slug>.<ext>` file wins, otherwise FNV-1a of the slug picks from the folder's images
/// sorted by name. Hits and misses are cached for the process.
public final class HelpiiAvatarFolder: HelpiiAvatarImageProviding, @unchecked Sendable {
    public static let folderName = "HelpiiAvatars"
    public static let allowedExtensions = ["png", "jpg", "jpeg"]

    public let directory: URL
    private let lock = NSLock()
    private var images: [String: NSImage] = [:]
    private var misses: Set<String> = []
    private var folderImages: [NSImage]?

    public init(directory: URL) {
        self.directory = directory
    }

    /// Non-empty, at most 120 characters and no path separators.
    public static func isValidSlug(_ slug: String) -> Bool {
        !slug.isEmpty && slug.count <= 120 && !slug.contains("/") && !slug.contains("\\")
    }

    public static func fnv1a(_ text: String) -> UInt64 {
        text.utf8.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01B3 }
    }

    /// Only names starting with `_` and an allowed extension form the shared pool.
    public static func isPoolFile(_ url: URL) -> Bool {
        url.lastPathComponent.hasPrefix("_") && allowedExtensions.contains(url.pathExtension.lowercased())
    }

    /// Index into a list of `count` images.
    public static func pickIndex(forSlug slug: String, count: Int) -> Int {
        Int(fnv1a(slug) % UInt64(count))
    }

    public func image(forSlug slug: String) -> NSImage? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = images[slug] { return cached }
        if misses.contains(slug) { return nil }

        var isDirectory: ObjCBool = false
        guard
            FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
            isDirectory.boolValue,
            Self.isValidSlug(slug)
        else {
            misses.insert(slug)
            return nil
        }

        for fileExtension in Self.allowedExtensions {
            let url = directory.appendingPathComponent(slug).appendingPathExtension(fileExtension)
            if let image = NSImage(contentsOf: url) {
                images[slug] = image
                return image
            }
        }

        let list = loadFolderImages()
        guard !list.isEmpty else {
            misses.insert(slug)
            return nil
        }
        let picked = list[Self.pickIndex(forSlug: slug, count: list.count)]
        images[slug] = picked
        return picked
    }

    private func loadFolderImages() -> [NSImage] {
        if let folderImages { return folderImages }
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let loaded = files
            .filter(Self.isPoolFile)
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap(NSImage.init(contentsOf:))
        folderImages = loaded
        return loaded
    }
}

/// Picture avatar in a circle.
public struct HelpiiAvatarImageView: View {
    public var image: NSImage
    public var diameter: CGFloat

    public init(image: NSImage, diameter: CGFloat) {
        self.image = image
        self.diameter = diameter
    }

    public var body: some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fill)
            .frame(width: diameter, height: diameter)
            .clipShape(Circle())
    }
}
