import Carbon
import Foundation

/// The Mac's own languages for the stray-word filter: the preferred languages and the languages of the enabled keyboard
/// input sources, read again at most every 600 s.
@MainActor
public final class SystemLanguages {
    public static let refreshSeconds: TimeInterval = 600
    public static let shared = SystemLanguages()

    private let read: () -> [String]
    private let now: () -> Date
    private var cached: (languages: [String], at: Date)?

    public init(read: @escaping () -> [String] = SystemLanguages.liveRead, now: @escaping () -> Date = Date.init) {
        self.read = read
        self.now = now
    }

    public func current() -> [String] {
        if let cached, now().timeIntervalSince(cached.at) < Self.refreshSeconds { return cached.languages }
        let languages = read()
        cached = (languages, now())
        return languages
    }

    /// Each enabled keyboard source's first listed language is used.
    public static let liveRead: () -> [String] = {
        var languages = Locale.preferredLanguages
        let filter = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String, kTISPropertyInputSourceIsEnabled as String: true] as CFDictionary
        if let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] {
            for source in list {
                guard let pointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else { continue }
                let codes = Unmanaged<CFArray>.fromOpaque(pointer).takeUnretainedValue() as? [String]
                if let first = codes?.first, !languages.contains(first) { languages.append(first) }
            }
        }
        return languages
    }
}
