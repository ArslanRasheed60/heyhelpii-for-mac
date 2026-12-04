import AVFoundation
import Foundation

/// The Mac voice that speaks when the person has not chosen one. The system's default voice is often a plain, robotic
/// one even when a Premium or Enhanced voice is installed, so the best installed voice in the spoken language is
/// used instead. Only installed voices are listed by the system, so nothing is ever downloaded.
public enum MacVoiceChoice {
    /// One installed voice, as the choice sees it.
    public struct Candidate: Sendable, Equatable {
        public var identifier: String
        public var name: String
        public var language: String
        public var quality: SystemVoiceInfo.Quality

        public init(identifier: String, name: String, language: String, quality: SystemVoiceInfo.Quality) {
            self.identifier = identifier
            self.name = name
            self.language = language
            self.quality = quality
        }
    }

    /// Voices made for fun rather than for talking. Matched by name, in any language.
    static let noveltyNames: Set<String> = [
        "albert", "bad news", "bahh", "bells", "boing", "bubbles", "cellos", "wobble", "fred", "good news", "jester",
        "junior", "organ", "superstar", "ralph", "trinoids", "whisper", "zarvox", "deranged", "hysterical",
    ]

    /// True for a novelty voice. Newer systems call the organ voice "Pipe Organ", so a name may also end in one.
    public static func isNovelty(name: String) -> Bool {
        let plain = name.trimmingCharacters(in: .whitespaces).lowercased()
        return noveltyNames.contains { plain == $0 || plain.hasSuffix(" " + $0) }
    }

    /// The language to speak: the first of the person's spoken languages, else the Mac's first preferred language.
    /// English with no region is US English; a script with no region gets that script's usual region.
    public static func targetLanguage(spoken: [String], preferred: [String]) -> String? {
        guard let first = (spoken + preferred).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
        let parts = parts(of: first)
        guard parts.region == nil else { return first }
        switch (parts.base, parts.script) {
        case ("en", _): return "en-US"
        case ("zh", "hant"): return "zh-TW"
        case ("zh", _): return "zh-CN"
        default: return first
        }
    }

    /// The best voice for `language`: Premium, then Enhanced, then the plain ones; among equals one from the
    /// language's own region, then the system's own default for it, then by name. Novelty voices never. Nil when no
    /// installed voice speaks the language, and the system then picks as it always has.
    public static func best(from voices: [Candidate], language: String, systemDefault: String? = nil) -> String? {
        let wanted = parts(of: language)
        let fitting = voices.filter { parts(of: $0.language).base == wanted.base && !isNovelty(name: $0.name) }
        let ranked = fitting.sorted { left, right in
            if left.quality != right.quality { return left.quality > right.quality }
            let leftRegion = parts(of: left.language).region == wanted.region
            let rightRegion = parts(of: right.language).region == wanted.region
            if leftRegion != rightRegion { return leftRegion }
            let leftDefault = left.identifier == systemDefault
            let rightDefault = right.identifier == systemDefault
            if leftDefault != rightDefault { return leftDefault }
            return (left.name, left.identifier) < (right.name, right.identifier)
        }
        return ranked.first?.identifier
    }

    /// A language tag's base language, script and region, lowercased: "zh-Hans-CN" is ("zh", "hans", "cn").
    static func parts(of tag: String) -> (base: String, script: String?, region: String?) {
        let pieces = tag.replacingOccurrences(of: "_", with: "-").lowercased().split(separator: "-").map(String.init)
        let base = pieces.first ?? ""
        let rest = pieces.dropFirst()
        let script = rest.first { $0.count == 4 }
        let region = rest.first { $0.count == 2 || ($0.count == 3 && $0.allSatisfy(\.isNumber)) }
        return (base, script, region)
    }
}

/// The voice a system line is spoken in. A Mac voice the person chose is used as it is; otherwise the best installed
/// voice for the spoken language, worked out once per language.
@MainActor
final class MacVoiceResolver {
    static let shared = MacVoiceResolver()

    private var chosen: [String: String?] = [:]

    func voice(for request: LineSynthesisRequest) -> AVSpeechSynthesisVoice? {
        if let identifier = request.voiceIdentifier, let voice = AVSpeechSynthesisVoice(identifier: identifier) { return voice }
        guard let language = MacVoiceChoice.targetLanguage(spoken: request.languages, preferred: Locale.preferredLanguages) else { return nil }
        let identifier: String?
        if let known = chosen[language] {
            identifier = known
        } else {
            identifier = MacVoiceChoice.best(
                from: Self.installed(), language: language, systemDefault: AVSpeechSynthesisVoice(language: language)?.identifier)
            chosen[language] = .some(identifier)
        }
        return identifier.flatMap { AVSpeechSynthesisVoice(identifier: $0) }
    }

    private static func installed() -> [MacVoiceChoice.Candidate] {
        AVSpeechSynthesisVoice.speechVoices().map { voice in
            let quality: SystemVoiceInfo.Quality =
                switch voice.quality {
                case .premium: .premium
                case .enhanced: .enhanced
                default: .standard
                }
            return MacVoiceChoice.Candidate(identifier: voice.identifier, name: voice.name, language: voice.language, quality: quality)
        }
    }
}
