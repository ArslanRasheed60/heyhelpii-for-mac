import Foundation
import PortraitsKit

public struct OnboardingInterviewTranscriptLine: Codable, Hashable, Sendable {
    public enum Role: String, Codable, Sendable { case user, assistant }
    public var role: Role
    public var text: String
    public init(role: Role, text: String) {
        self.role = role
        self.text = text
    }
}

/// Splits streaming text into sentence bubbles without rescanning.
public struct InterviewBubblePagination: Sendable, Equatable {
    public private(set) var source = ""
    public private(set) var bubbles: [String] = []
    public private(set) var bubbleStartOffsets: [Int] = []
    private var startsNextBubble = false

    public init() {}

    public mutating func update(with text: String) {
        let appended: Substring
        if text.hasPrefix(source) {
            appended = text.dropFirst(source.count)
        } else {
            self = InterviewBubblePagination()
            appended = Substring(text)
        }
        var offset = source.count
        for character in appended {
            if bubbles.isEmpty {
                bubbles = [""]
                bubbleStartOffsets = [offset]
            }
            if character.isWhitespace {
                if character.isNewline || Self.endsSentence(bubbles[bubbles.count - 1]) {
                    startsNextBubble = true
                } else {
                    bubbles[bubbles.count - 1].append(character)
                }
            } else {
                if startsNextBubble {
                    bubbles.append("")
                    bubbleStartOffsets.append(offset)
                    startsNextBubble = false
                }
                bubbles[bubbles.count - 1].append(character)
            }
            offset += 1
        }
        source = text
    }

    public static func endsSentence(_ text: String) -> Bool {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = trimmed.last, "\"'”’)]".contains(last) { trimmed.removeLast() }
        guard let last = trimmed.last, ".!?。！？".contains(last) else { return false }
        let lastWord = trimmed.split(whereSeparator: \.isWhitespace).last.map { $0.lowercased() } ?? ""
        return !["mr.", "mrs.", "ms.", "dr.", "e.g.", "i.e.", "etc."].contains(lastWord)
    }

    /// Nil shows all; otherwise bubbles whose start is within the audible count.
    public func visibleBubbles(audibleCount: Int?) -> [String] {
        guard let audibleCount else { return bubbles }
        var out: [String] = []
        for (bubble, start) in zip(bubbles, bubbleStartOffsets) {
            guard start <= audibleCount else { break }
            out.append(bubble)
        }
        return out
    }
}

/// Everything the page derives from companion state.
public struct InterviewPageInputs: Sendable, Equatable {
    public enum Voice: Sendable, Equatable { case idle, listening, processing, responding }

    public var active = false
    public var voice = Voice.idle
    public var wrappingUp = false
    public var starterInFlight = false
    public var hasHeardFirstQuestion = false
    public var stepCompleted = false
    public var spokenText = ""
    public var audibleCharacterCount = 0
    public var typedText = ""
    public var prefersVoiceAnswer = true
    public var isTypedFocused = false
    public var holdKeys = "Control + Option"

    public init() {}

    public var stageVoiceState: StageVoiceState {
        if !active && hasHeardFirstQuestion { return .idle }
        switch voice {
        case .listening: return .listening
        case .processing: return .thinking
        case .responding: return .speaking
        case .idle: break
        }
        if wrappingUp || starterInFlight { return .thinking }
        return hasHeardFirstQuestion ? .idle : .preparing
    }

    public var canAnswer: Bool {
        guard !stepCompleted, active, !(wrappingUp || starterInFlight) else { return false }
        return voice == .listening || (hasHeardFirstQuestion && voice != .responding && voice != .processing)
    }

    public var canType: Bool { canAnswer && voice != .listening }

    public var typedFieldOpacity: Double { canType ? 1 : 0.62 }

    public var typedExpanded: Bool {
        !prefersVoiceAnswer && (isTypedFocused || !typedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    public var statusLabel: String {
        if !active && hasHeardFirstQuestion { return "You're all set" }
        if voice == .listening { return "Listening… release to send" }
        if voice == .responding { return "HeyHelpii is speaking…" }
        if starterInFlight { return "Setting up your space…" }
        if wrappingUp { return "Got it…" }
        if voice == .processing { return "Thinking…" }
        if stageVoiceState == .preparing { return "HeyHelpii is getting ready…" }
        return "Hold \(holdKeys) to answer"
    }

    public enum StatusIndicator: Equatable, Sendable {
        case bars(isEnergetic: Bool)
        case dots
        case symbol(String)
    }

    /// `statusIcon` has a `waveform` case, but this branch hides it.
    public var statusIndicator: StatusIndicator {
        if voice == .listening { return .bars(isEnergetic: false) }
        if voice == .responding { return .bars(isEnergetic: true) }
        if voice == .processing || stageVoiceState == .preparing { return .dots }
        return .symbol(statusIcon)
    }

    public var statusIcon: String {
        if voice == .listening { return "waveform" }
        if voice == .responding { return "speaker.wave.2.fill" }
        if starterInFlight { return "sparkles" }
        if wrappingUp { return "checkmark.circle" }
        if voice == .processing { return "ellipsis" }
        return "mic.fill"
    }

    public var bubbleText: String { Self.normalizeSpeech(spokenText) }

    /// Prefix by audible count, same normalization.
    public var audibleCount: Int? {
        guard active else { return nil }
        return Self.normalizeSpeech(String(spokenText.prefix(audibleCharacterCount))).count
    }

    public var isLoading: Bool {
        bubbleText.isEmpty && (voice == .responding || hasHeardFirstQuestion) && active
    }

    public var showsBubbles: Bool { !bubbleText.isEmpty || isLoading }

    public static func normalizeSpeech(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s*[—–]\s*"#, with: ", ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum InterviewStageMetrics {
    public static let stageWidth: CGFloat = 594
    public static let controlsWidth: CGFloat = 546
    public static let controlHeight: CGFloat = 52
    /// The corners of the voice button and of the typing field.
    public static let controlCornerRadius: CGFloat = 12
    public static let speechWidth: CGFloat = 360
    public static let speechOffset = CGSize(width: 208, height: -112)
    public static let bubbleMaxHeight: CGFloat = 216
    public static let voiceButtonWidth: CGFloat = 330
    public static let typedWidth: CGFloat = 200
    public static let typedExpandedWidth: CGFloat = 478
    public static let handsHeight: CGFloat = 22
    /// How far the tallest pile of bubbles reaches above the bottom of the stage. The stage is at least this tall, so
    /// the bubbles never climb over the page's header.
    public static let height: CGFloat = bubbleMaxHeight - speechOffset.height
    /// The gap between the page's header and the frame around the stage.
    public static let headerGap: CGFloat = 16
    /// The room the frame leaves above the tallest pile of bubbles and under the controls.
    public static let frameTopInset: CGFloat = 8
    public static let frameBottomInset: CGFloat = 16
}

/// Compact and regular thought bubble values. The interview page passes compact.
public struct ThoughtBubbleMetrics: Sendable, Equatable {
    public var fontSize: CGFloat
    public var verticalPadding: CGFloat
    public var horizontalInset: CGFloat
    public var cornerRadius: CGFloat
    /// The first bubble of a group is rounder than the rest, except for one small corner at its bottom left, the side
    /// the character is on.
    public var firstCornerRadius: CGFloat
    public var firstAnchorRadius: CGFloat

    public static let compact = ThoughtBubbleMetrics(fontSize: 13, verticalPadding: 7, horizontalInset: 6, cornerRadius: 12, firstCornerRadius: 14, firstAnchorRadius: 4)
    public static let regular = ThoughtBubbleMetrics(fontSize: 16, verticalPadding: 11, horizontalInset: 9, cornerRadius: 16, firstCornerRadius: 18, firstAnchorRadius: 5)
}

/// Answer count, turn notes and watcher thresholds.
public struct InterviewSessionState: Sendable, Equatable {
    public static let answerLimit = 4
    /// Fixed two-part opener. Blank line makes two bubbles.
    public static let opener = """
    So, I'm HeyHelpii! I help you build stuff, learn stuff, launch a business, whatever you're after.

    Honestly, I'm just curious, so I've got four quick questions. What are you up to lately? What's your story?
    """

    public private(set) var transcript: [OnboardingInterviewTranscriptLine] = []
    public private(set) var answerCount = 0

    public init() {}

    public var hasUserLine: Bool { transcript.contains { $0.role == .user } }

    public mutating func reset() { self = InterviewSessionState() }

    public mutating func recordAssistant(_ text: String) {
        transcript.append(.init(role: .assistant, text: text))
    }

    /// Returns true on the fourth answer.
    public mutating func recordAnswer(_ text: String) -> Bool {
        transcript.append(.init(role: .user, text: text))
        answerCount += 1
        return answerCount >= Self.answerLimit
    }

    /// The note for the current turn.
    public func turnNote() -> String {
        let remaining = Self.answerLimit - answerCount
        if remaining <= 0 {
            return "[Onboarding interview] That was the last answer. Close warmly in one or two short sentences. Do not ask anything else. No dashes."
        }
        let asked = transcript.filter { $0.role == .assistant }.map(\.text).joined(separator: " | ")
        let prior = asked.isEmpty ? "" : " Already asked: \(asked)."
        if remaining == 1 {
            return "[Onboarding interview] ONE question left. Make it the last one, and ask whether they have used AI agents before.\(prior) No dashes."
        }
        return "[Onboarding interview] \(remaining) questions left. React briefly, then ask one easy question.\(prior) No dashes."
    }

    /// `[About the user]`, answers in order.
    public var aboutTheUserNote: String {
        let answers = transcript.filter { $0.role == .user }.map(\.text).joined(separator: "\n")
        return "[About the user]\n\(answers)"
    }
}

public struct InterviewEndWatcher: Sendable, Equatable {
    public var poll: Double
    public var doneQuiet: Double
    public var timeoutElapsed: Double
    public var timeoutQuiet: Double

    public static let fourthAnswer = InterviewEndWatcher(poll: 0.1, doneQuiet: 1.5, timeoutElapsed: 20, timeoutQuiet: 3)
    public static let skipTool = InterviewEndWatcher(poll: 0.25, doneQuiet: 1.0, timeoutElapsed: 8, timeoutQuiet: 1.0)

    public func shouldEnd(replyDone: Bool, quiet: Double, elapsed: Double) -> Bool {
        (replyDone && quiet >= doneQuiet) || (elapsed >= timeoutElapsed && quiet >= timeoutQuiet)
    }
}
