import AppKit
import CoreText
import Foundation
import SwiftUI

/// Looks fonts up by name for views that need a bundled face, with a system fallback.
public struct HelpiiFontResolver: Sendable {
    public typealias Lookup = @Sendable (_ name: String, _ size: CGFloat) -> CTFont?

    private let lookup: Lookup

    public init(lookup: @escaping Lookup) {
        self.lookup = lookup
    }

    /// Finds nothing, so every lookup falls back to the system font.
    public static let systemOnly = HelpiiFontResolver { _, _ in nil }

    /// `url` maps a font name to its file. Descriptors are cached per name, including a missing file.
    public static func fontFiles(url: @escaping @Sendable (_ name: String) -> URL?) -> HelpiiFontResolver {
        let cache = HelpiiFontDescriptorCache()
        return HelpiiFontResolver { name, size in
            guard let descriptor = cache.descriptor(named: name, url: url) else { return nil }
            return CTFontCreateWithFontDescriptor(descriptor, size, nil)
        }
    }

    public func ctFont(named name: String, size: CGFloat) -> CTFont? {
        lookup(name, size)
    }

    public func nsFont(named name: String, size: CGFloat, fallbackWeight: NSFont.Weight = .regular) -> NSFont {
        if let font = lookup(name, size) {
            return font as NSFont
        }
        return .systemFont(ofSize: size, weight: fallbackWeight)
    }

    public func font(named name: String, size: CGFloat, fallbackWeight: Font.Weight = .regular) -> Font {
        if let font = lookup(name, size) {
            return Font(font)
        }
        return .system(size: size, weight: fallbackWeight)
    }
}

private final class HelpiiFontDescriptorCache: @unchecked Sendable {
    private let lock = NSLock()
    private var descriptors: [String: CTFontDescriptor?] = [:]

    func descriptor(named name: String, url: (String) -> URL?) -> CTFontDescriptor? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = descriptors[name] {
            return cached
        }
        let loaded = url(name).flatMap { fileURL -> CTFontDescriptor? in
            let found = CTFontManagerCreateFontDescriptorsFromURL(fileURL as CFURL) as? [CTFontDescriptor]
            return found?.first
        }
        descriptors[name] = .some(loaded)
        return loaded
    }
}

private struct HelpiiFontResolverKey: EnvironmentKey {
    static let defaultValue = HelpiiFontResolver.systemOnly
}

extension EnvironmentValues {
    /// Defaults to `HelpiiFontResolver.systemOnly`.
    public var helpiiFontResolver: HelpiiFontResolver {
        get { self[HelpiiFontResolverKey.self] }
        set { self[HelpiiFontResolverKey.self] = newValue }
    }
}
