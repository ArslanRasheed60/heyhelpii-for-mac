import Foundation

public struct HostedVoice: Identifiable, Equatable, Sendable {
    public enum Provider: String, Sendable { case gemini, openAI }
    public var id: String
    public var name: String
    public var subtitle: String
    public var symbolName: String
    public var sampleLine: String
    public var provider: Provider
}

public enum HostedVoices {
    /// Gemini voices: expressive, and natural in many languages. Names and ids are the provider's own.
    public static let gemini: [HostedVoice] = [
        g("Puck", "Cheerful", "face.smiling.inverse", "Hi, I'm HeyHelpii! Oh, this'll be fun. What are you working on?"),
        g("Zephyr", "Sunny", "sun.max.fill", "Hi, I'm HeyHelpii. Anything on your screen, I can guide you through it."),
        g("Aoede", "Relaxed", "wind", "Hi, I'm HeyHelpii. No pressure here. I'll draw it out for you."),
        g("Fenrir", "Energetic", "bolt.fill", "Hi, I'm HeyHelpii! Big idea? Let's start building it now!"),
        g("Leda", "Young", "sparkle", "Hi, I'm HeyHelpii. Stuck on homework? Those are my favorite."),
        g("Sulafat", "Cozy", "flame.fill", "Hi, I'm HeyHelpii. Breathe in. We'll work it out side by side."),
        g("Achird", "Kind", "hand.wave.fill", "Hi, I'm HeyHelpii. Leave the dull tasks to me."),
        g("Sadachbia", "Bubbly", "party.popper.fill", "Hi, I'm HeyHelpii! Busy inbox today. Shall I tidy it up?"),
        g("Kore", "Steady", "diamond.fill", "Hi, I'm HeyHelpii. Three steps and we're finished. Here we go."),
        g("Charon", "Explainer", "book.fill", "Hi, I'm HeyHelpii. I'll break this down bit by bit."),
        g("Orus", "Resolute", "shield.fill", "Hi, I'm HeyHelpii. One step at a time, we'll get it finished."),
        g("Callirrhoe", "Laid-back", "sun.haze.fill", "Hi, I'm HeyHelpii. Take your time. Let's see what you have."),
        g("Autonoe", "Radiant", "star.fill", "Hi, I'm HeyHelpii! Starting something new? Let's plan it together."),
        g("Enceladus", "Hushed", "cloud.fill", "Hi, I'm HeyHelpii. Pause for a moment. Now, let's work it out."),
        g("Iapetus", "Precise", "drop.fill", "Hi, I'm HeyHelpii. That setting is right here. One click."),
        g("Umbriel", "Mellow", "moon.fill", "Hi, I'm HeyHelpii. Grab a seat. This spreadsheet won't beat us."),
        g("Algieba", "Silky", "waveform", "Hi, I'm HeyHelpii. I finished the article. Shall I sum it up?"),
        g("Despina", "Velvety", "seal.fill", "Hi, I'm HeyHelpii. I'll guide you through it, slowly and simply."),
        g("Erinome", "Lucid", "circle.hexagongrid.fill", "Hi, I'm HeyHelpii. Only three things count here. I'll sketch them."),
        g("Algenib", "Rugged", "mountain.2.fill", "Hi, I'm HeyHelpii. Okay, sleeves up. Let's squash this bug."),
        g("Rasalgethi", "Teacherly", "lightbulb.fill", "Hi, I'm HeyHelpii. Want to see how plants make food? Step by step."),
        g("Laomedeia", "Peppy", "music.note", "Hi, I'm HeyHelpii! Done! That was the final step. Great job!"),
        g("Achernar", "Quiet", "moon.stars.fill", "Hi, I'm HeyHelpii. Long day? Let me lighten the load."),
        g("Alnilam", "Direct", "bolt.horizontal.fill", "Hi, I'm HeyHelpii. You fly out at nine forty. The gate is on your screen now."),
        g("Schedar", "Level", "equal.circle.fill", "Hi, I'm HeyHelpii. Your calendar is free on Tuesday afternoon."),
        g("Gacrux", "Seasoned", "leaf.fill", "Hi, I'm HeyHelpii. I know this sort of problem. We'll fix it."),
        g("Pulcherrima", "Candid", "arrow.forward.circle.fill", "Hi, I'm HeyHelpii. Honestly? I'd pick the second option."),
        g("Zubenelgenubi", "Easy", "cup.and.saucer.fill", "Hi, I'm HeyHelpii. So, what's on the list today?"),
        g("Vindemiatrix", "Tender", "heart.fill", "Hi, I'm HeyHelpii. Getting stuck is normal. Let's give it another go."),
        g("Sadaltager", "Well-read", "graduationcap.fill", "Hi, I'm HeyHelpii. Did you know octopuses have three hearts? Ask me why."),
    ]

    /// OpenAI voices, strongest in English.
    public static let openAI: [HostedVoice] = [
        o("cedar", "Cedar", "Cozy default", "tree.fill", "Hi, I'm HeyHelpii. I can make hard ideas feel simple."),
        o("marin", "Marin", "Clear & natural", "water.waves", "Hi, I'm HeyHelpii. Let's map out what you want to learn."),
        o("alloy", "Alloy", "Even-keeled", "circle.grid.cross.fill", "Hi, I'm HeyHelpii. I keep busy projects and their agents on track."),
        o("ash", "Ash", "Calm & steady", "smoke.fill", "Hi, I'm HeyHelpii. Homework knots? I'll loosen them one at a time."),
        o("ballad", "Ballad", "Storyteller", "music.note", "Hi, I'm HeyHelpii. Need a story, a pitch or a lesson? Let's brainstorm."),
        o("coral", "Coral", "Kind", "heart.fill", "Hi, I'm HeyHelpii. Want to practice a language? I'll gently fix mistakes."),
        o("echo", "Echo", "Sharp", "dot.radiowaves.left.and.right", "Hi, I'm HeyHelpii. I'll boil your open tabs down to what's next."),
        o("sage", "Sage", "Thoughtful", "leaf.fill", "Hi, I'm HeyHelpii. Code questions? I'll explain with plenty of examples."),
        o("shimmer", "Shimmer", "Soft & bright", "sparkles", "Hi, I'm HeyHelpii. Give me your notes and I'll make flashcards."),
        o("verse", "Verse", "Spirited", "text.bubble.fill", "Hi, I'm HeyHelpii. I can send agents off to work in the background."),
    ]

    /// The onboarding default is `gemini:Puck`; the OpenAI default is Cedar.
    public static let defaultGemini = "gemini:Puck"
    public static let defaultOpenAI = "cedar"

    public static func voice(id: String?) -> HostedVoice? {
        guard let id else { return nil }
        return gemini.first { $0.id == id } ?? openAI.first { $0.id == id }
    }

    public static func provider(of id: String?) -> HostedVoice.Provider? { voice(id: id)?.provider }

    public static let femaleGeminiNames: Set<String> = [
        "Zephyr", "Aoede", "Leda", "Sulafat", "Kore", "Callirrhoe", "Autonoe", "Despina", "Erinome", "Laomedeia", "Achernar", "Gacrux",
        "Pulcherrima", "Vindemiatrix",
    ]

    public static func isFemale(_ id: String?) -> Bool {
        guard let id, provider(of: id) == .gemini else { return false }
        return femaleGeminiNames.contains(String(id.dropFirst("gemini:".count)))
    }

    /// The catalog's gender column for the OpenAI voices: f, m or n.
    static let openAIGenders: [String: String] = [
        "cedar": "male", "marin": "female", "alloy": "neutral", "ash": "male", "ballad": "male", "coral": "female", "echo": "male",
        "sage": "female", "shimmer": "female", "verse": "male",
    ]

    /// `voice_gender` for a hosted voice: "female", "male" or "neutral"; nil for a voice not in these lists.
    public static func gender(of id: String?) -> String? {
        switch provider(of: id) {
        case .gemini: isFemale(id) ? "female" : "male"
        case .openAI: id.flatMap { openAIGenders[$0] }
        case nil: nil
        }
    }

    /// The OpenAI voice that stands in for a Gemini voice: Marin for a female voice, Cedar otherwise.
    public static func openAISubstitute(for id: String?) -> String { isFemale(id) ? "marin" : "cedar" }

    private static func g(_ name: String, _ label: String, _ symbol: String, _ sample: String) -> HostedVoice {
        HostedVoice(id: "gemini:\(name)", name: name, subtitle: label, symbolName: symbol, sampleLine: sample, provider: .gemini)
    }

    private static func o(_ id: String, _ name: String, _ label: String, _ symbol: String, _ sample: String) -> HostedVoice {
        HostedVoice(id: id, name: name, subtitle: label, symbolName: symbol, sampleLine: sample, provider: .openAI)
    }
}

public enum HostedVoiceError: LocalizedError, Equatable {
    case rejected(provider: String, status: Int)
    case noAudio(provider: String)

    public var errorDescription: String? {
        switch self {
        case .rejected(let provider, let status): return "\(provider) refused the speech request (\(status))."
        case .noAudio(let provider): return "\(provider) sent no audio."
        }
    }
}
