import AVFoundation
import Foundation

/// The five speed chips. `selectedRealtimeSpeechSpeed` is optional and absent matches `1x`.
public struct VoiceSpeechSpeed: Sendable, Equatable, Identifiable {
    public static let defaultMultiplier = 1.0
    public static let options = [
        VoiceSpeechSpeed(label: "0.5x", multiplier: 0.5),
        VoiceSpeechSpeed(label: "0.75x", multiplier: 0.75),
        VoiceSpeechSpeed(label: "1x", multiplier: 1),
        VoiceSpeechSpeed(label: "1.25x", multiplier: 1.25),
        VoiceSpeechSpeed(label: "1.5x", multiplier: 1.5),
    ]

    public let label: String
    public let multiplier: Double
    public var id: String { label }
}

public struct VoiceRGB: Sendable, Equatable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(_ red: Double, _ green: Double, _ blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

public enum VoiceGender: String, Sendable, Equatable {
    case female, male, neutral
}

/// `RealtimeVoiceOption`'s shape. The provider is always the system.
public struct VoiceOption: Sendable, Equatable, Identifiable {
    public enum Provider: String, Sendable, Equatable {
        case system
    }

    public var id: String
    public var displayName: String
    /// The one-word trait under the name. Assigned locally.
    public var subtitle: String
    public var iconSystemName: String
    public var iconColor: VoiceRGB
    public var sampleSentence: String
    /// Previews are written by `VoicePreviewStore`.
    public var previewResourceName: String?
    public var provider: Provider
    public var gender: VoiceGender
    public var languageCode: String

    public init(
        id: String, displayName: String, subtitle: String, iconSystemName: String, iconColor: VoiceRGB,
        sampleSentence: String, previewResourceName: String? = nil, provider: Provider = .system, gender: VoiceGender,
        languageCode: String
    ) {
        self.id = id
        self.displayName = displayName
        self.subtitle = subtitle
        self.iconSystemName = iconSystemName
        self.iconColor = iconColor
        self.sampleSentence = sampleSentence
        self.previewResourceName = previewResourceName
        self.provider = provider
        self.gender = gender
        self.languageCode = languageCode
    }
}

/// Looks given to system voices: a trait, an icon, a colour and a sample line.
public struct VoiceRowStyle: Sendable, Equatable {
    public var trait: String
    public var symbol: String
    public var color: VoiceRGB
    public var gender: VoiceGender
    public var sample: String

    private static let hello = "Hi, I'm HeyHelpii. "

    private init(_ trait: String, _ symbol: String, _ r: Double, _ g: Double, _ b: Double, _ gender: VoiceGender, _ sample: String) {
        self.trait = trait
        self.symbol = symbol
        self.color = VoiceRGB(r, g, b)
        self.gender = gender
        self.sample = sample
    }

    public static let all: [VoiceRowStyle] = [
        .init("Cozy default", "tree.fill", 0.42, 0.72, 0.52, .male, hello + "I can make hard ideas feel simple."),
        .init("Clear & natural", "water.waves", 0.36, 0.66, 1, .female, hello + "Let's map out what you want to learn."),
        .init("Even-keeled", "circle.grid.cross.fill", 0.6, 0.62, 0.7, .neutral, hello + "I keep busy projects and their agents on track."),
        .init("Calm & steady", "smoke.fill", 0.55, 0.58, 0.64, .male, hello + "Homework knots? I'll loosen them one at a time."),
        .init("Storyteller", "music.note", 0.74, 0.46, 0.92, .male, hello + "Need a story, a pitch or a lesson? Let's brainstorm."),
        .init("Kind", "heart.fill", 1, 0.5, 0.55, .female, hello + "Want to practice a language? I'll gently fix mistakes."),
        .init("Sharp", "dot.radiowaves.left.and.right", 0.4, 0.7, 0.86, .male, hello + "I'll boil your open tabs down to what's next."),
        .init("Thoughtful", "leaf.fill", 0.4, 0.74, 0.46, .female, hello + "Code questions? I'll explain with plenty of examples."),
        .init("Soft & bright", "sparkles", 0.96, 0.78, 0.36, .female, hello + "Give me your notes and I'll make flashcards."),
        .init("Spirited", "text.bubble.fill", 1, 0.62, 0.34, .male, hello + "I can send agents off to work in the background."),
        .init("Cheerful", "face.smiling.inverse", 1, 0.7, 0.3, .male, "Hi, I'm HeyHelpii! Oh, this'll be fun. What are you working on?"),
        .init("Sunny", "sun.max.fill", 1, 0.84, 0.36, .female, hello + "Anything on your screen, I can guide you through it."),
        .init("Relaxed", "wind", 0.52, 0.8, 0.92, .female, hello + "No pressure here. I'll draw it out for you."),
        .init("Energetic", "bolt.fill", 1, 0.48, 0.36, .male, hello + "Big idea? Let's start building it now!"),
        .init("Young", "sparkle", 0.98, 0.56, 0.8, .female, hello + "Stuck on homework? Those are my favorite."),
        .init("Cozy", "flame.fill", 0.96, 0.58, 0.4, .female, hello + "Breathe in. We'll work it out side by side."),
        .init("Kind", "hand.wave.fill", 0.5, 0.78, 0.54, .male, hello + "Leave the dull tasks to me."),
        .init("Bubbly", "party.popper.fill", 0.7, 0.52, 0.96, .male, hello + "Busy inbox today. Shall I tidy it up?"),
        .init("Steady", "diamond.fill", 0.4, 0.62, 0.96, .female, hello + "Three steps and we're finished. Here we go."),
        .init("Explainer", "book.fill", 0.58, 0.64, 0.74, .male, hello + "I'll break this down bit by bit."),
        .init("Resolute", "shield.fill", 0.46, 0.56, 0.7, .male, hello + "One step at a time, we'll get it finished."),
        .init("Laid-back", "sun.haze.fill", 0.98, 0.74, 0.5, .female, hello + "Take your time. Let's see what you have."),
        .init("Radiant", "star.fill", 1, 0.8, 0.3, .female, hello + "Starting something new? Let's plan it together."),
        .init("Hushed", "cloud.fill", 0.66, 0.78, 0.92, .male, hello + "Pause for a moment. Now, let's work it out."),
        .init("Precise", "drop.fill", 0.38, 0.72, 0.96, .male, hello + "That setting is right here. One click."),
        .init("Mellow", "moon.fill", 0.62, 0.58, 0.86, .male, hello + "Grab a seat. This spreadsheet won't beat us."),
        .init("Silky", "waveform", 0.52, 0.66, 0.92, .male, hello + "I finished the article. Shall I sum it up?"),
        .init("Velvety", "seal.fill", 0.9, 0.56, 0.74, .female, hello + "I'll guide you through it, slowly and simply."),
        .init("Lucid", "circle.hexagongrid.fill", 0.44, 0.8, 0.76, .female, hello + "Only three things count here. I'll sketch them."),
        .init("Rugged", "mountain.2.fill", 0.64, 0.56, 0.48, .male, hello + "Okay, sleeves up. Let's squash this bug."),
        .init("Teacherly", "lightbulb.fill", 0.98, 0.84, 0.42, .male, hello + "Want to see how plants make food? Step by step."),
        .init("Peppy", "music.note", 0.96, 0.5, 0.62, .female, hello + "Done! That was the final step. Great job!"),
        .init("Quiet", "moon.stars.fill", 0.8, 0.74, 0.92, .female, hello + "Long day? Let me lighten the load."),
        .init("Direct", "bolt.horizontal.fill", 0.4, 0.58, 0.8, .male, hello + "You fly out at nine forty. The gate is on your screen now."),
        .init("Level", "equal.circle.fill", 0.56, 0.7, 0.66, .male, hello + "Your calendar is free on Tuesday afternoon."),
        .init("Seasoned", "leaf.fill", 0.54, 0.72, 0.44, .female, hello + "I know this sort of problem. We'll fix it."),
        .init("Candid", "arrow.forward.circle.fill", 0.96, 0.56, 0.4, .female, hello + "Honestly? I'd pick the second option."),
        .init("Easy", "cup.and.saucer.fill", 0.74, 0.58, 0.44, .male, hello + "So, what's on the list today?"),
        .init("Tender", "heart.fill", 0.96, 0.6, 0.7, .female, hello + "Getting stuck is normal. Let's give it another go."),
        .init("Well-read", "graduationcap.fill", 0.5, 0.62, 0.9, .male, hello + "Did you know octopuses have three hearts? Ask me why."),
    ]
}

/// A system voice as the pure catalog sees it.
public struct SystemVoiceInfo: Sendable, Equatable {
    public enum Quality: Int, Sendable, Equatable, Comparable {
        case standard = 1
        case enhanced = 2
        case premium = 3

        public static func < (lhs: Quality, rhs: Quality) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public var identifier: String
    public var name: String
    public var languageCode: String
    public var quality: Quality
    public var gender: VoiceGender

    public init(identifier: String, name: String, languageCode: String, quality: Quality, gender: VoiceGender) {
        self.identifier = identifier
        self.name = name
        self.languageCode = languageCode
        self.quality = quality
        self.gender = gender
    }
}

/// Builds rows from system voices: premium and enhanced when any exist, styles assigned in a stable order by gender.
public enum SystemVoiceCatalog {
    public static func rows(voices: [SystemVoiceInfo]) -> [VoiceOption] {
        let good = voices.filter { $0.quality >= .enhanced }
        let chosen = good.isEmpty ? voices : good
        let ordered = chosen.sorted {
            ($0.languageCode, -$0.quality.rawValue, $0.name, $0.identifier)
                < ($1.languageCode, -$1.quality.rawValue, $1.name, $1.identifier)
        }
        var counters: [VoiceGender: Int] = [:]
        return ordered.map { voice in
            let pool = VoiceRowStyle.all.filter { voice.gender == .neutral || $0.gender == voice.gender }
            let index = counters[voice.gender, default: 0]
            counters[voice.gender] = index + 1
            let style = pool[index % pool.count]
            return VoiceOption(
                id: voice.identifier, displayName: voice.name, subtitle: style.trait, iconSystemName: style.symbol,
                iconColor: style.color, sampleSentence: style.sample, gender: voice.gender,
                languageCode: voice.languageCode)
        }
    }

    /// Unset or unknown falls back to the first row in the preferred language, then the first row.
    public static func resolveSelected(id: String?, rows: [VoiceOption], preferredLanguage: String?) -> VoiceOption? {
        if let id, let row = rows.first(where: { $0.id == id }) { return row }
        if let preferredLanguage, let row = rows.first(where: { $0.languageCode.hasPrefix(preferredLanguage) }) {
            return row
        }
        return rows.first
    }

    /// The system's voice list. Reads no audio and needs no permission.
    @MainActor
    public static func systemVoices() -> [SystemVoiceInfo] {
        AVSpeechSynthesisVoice.speechVoices().map { voice in
            let quality: SystemVoiceInfo.Quality =
                switch voice.quality {
                case .premium: .premium
                case .enhanced: .enhanced
                default: .standard
                }
            let gender: VoiceGender =
                switch voice.gender {
                case .female: .female
                case .male: .male
                default: .neutral
                }
            return SystemVoiceInfo(
                identifier: voice.identifier, name: voice.name, languageCode: voice.language, quality: quality,
                gender: gender)
        }
    }
}
