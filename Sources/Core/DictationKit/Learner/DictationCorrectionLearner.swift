import Foundation

public struct DictationLearnedCorrection: Sendable, Equatable {
    public var original: String
    public var corrected: String

    public init(original: String, corrected: String) {
        self.original = original
        self.corrected = corrected
    }
}

/// Decides whether an edit to the field was a one-word fix worth keeping.
public enum DictationCorrectionDetector {
    public static let minimumSimilarity = 0.3
    private static let edgePunctuation = CharacterSet(charactersIn: ".,;:!?\"'()[]{}…")

    public static func detect(before: String, after: String, insertedText: String) -> DictationLearnedCorrection? {
        let beforeTokens = tokens(before)
        let afterTokens = tokens(after)
        guard !beforeTokens.isEmpty, beforeTokens.count == afterTokens.count else { return nil }

        var changedIndex: Int?
        for index in beforeTokens.indices where beforeTokens[index] != afterTokens[index] {
            guard changedIndex == nil else { return nil }
            changedIndex = index
        }
        guard let changedIndex else { return nil }

        let original = trim(beforeTokens[changedIndex])
        let corrected = trim(afterTokens[changedIndex])
        guard !original.isEmpty, !corrected.isEmpty, original.lowercased() != corrected.lowercased() else { return nil }
        guard qualifies(corrected) else { return nil }

        let inserted = Set(tokens(insertedText).map { trim($0).lowercased() })
        guard inserted.contains(original.lowercased()) else { return nil }
        guard similarity(original.lowercased(), corrected.lowercased()) >= minimumSimilarity else { return nil }
        return DictationLearnedCorrection(original: original, corrected: corrected)
    }

    /// Whether a corrected token looks like a name or jargon.
    public static func qualifies(_ word: String) -> Bool {
        guard (2...40).contains(word.count), word.contains(where: \.isLetter), !word.allSatisfy(\.isNumber) else { return false }
        if word.first?.isUppercase == true { return true }
        if word.contains("_") { return true }
        if (2...6).contains(word.count), word.allSatisfy({ $0.isUppercase || $0.isNumber }) { return true }
        return word.first?.isLowercase == true && word.dropFirst().contains(where: \.isUppercase)
    }

    /// `1 − levenshtein / max(length)`. Two empty strings count as identical.
    public static func similarity(_ a: String, _ b: String) -> Double {
        let length = max(a.count, b.count)
        guard length > 0 else { return 1 }
        return 1 - Double(levenshtein(Array(a), Array(b))) / Double(length)
    }

    static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let substitution = previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)
                current[j] = min(previous[j] + 1, current[j - 1] + 1, substitution)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    private static func tokens(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func trim(_ token: String) -> String {
        token.trimmingCharacters(in: edgePunctuation)
    }
}

/// Watches a field after an insertion and reports a one-word fix. The next session start cancels it.
@MainActor
public final class DictationCorrectionLearner {
    public static let firstReadDelay: TimeInterval = 0.7
    public static let pollInterval: TimeInterval = 2.5
    public static let watchWindow: TimeInterval = 20.0
    public static let maxTextLength = 20_000

    private let clock: any DictationClock
    private let fieldReader: any DictationFieldReading
    private var generation = 0
    private var pending: (any DictationWorkItem)?

    public init(clock: any DictationClock, fieldReader: any DictationFieldReading) {
        self.clock = clock
        self.fieldReader = fieldReader
    }

    public var isWatching: Bool { pending != nil }

    /// Cancels any earlier watch first.
    public func start(element: any DictationAXElement, insertedText: String, onCorrection: @escaping (DictationLearnedCorrection) -> Void) {
        cancel()
        let watch = generation
        pending = clock.schedule(after: Self.firstReadDelay) { [weak self] in
            guard let self, self.generation == watch else { return }
            self.pending = nil
            self.fieldReader.readValue(of: element, limit: nil) { [weak self] value in
                guard let self, self.generation == watch else { return }
                guard let value, value.count <= Self.maxTextLength else { return }
                let deadline = self.clock.now.addingTimeInterval(Self.watchWindow)
                self.scheduleNextRead(element: element, insertedText: insertedText, baseline: value, deadline: deadline, watch: watch, onCorrection: onCorrection)
            }
        }
    }

    public func cancel() {
        generation += 1
        pending?.cancel()
        pending = nil
    }

    private func scheduleNextRead(
        element: any DictationAXElement,
        insertedText: String,
        baseline: String,
        deadline: Date,
        watch: Int,
        onCorrection: @escaping (DictationLearnedCorrection) -> Void
    ) {
        guard clock.now < deadline else { return }
        pending = clock.schedule(after: Self.pollInterval) { [weak self] in
            guard let self, self.generation == watch else { return }
            self.pending = nil
            self.fieldReader.readValue(of: element, limit: nil) { [weak self] value in
                guard let self, self.generation == watch else { return }
                guard let value else { return }
                if value != baseline, let correction = DictationCorrectionDetector.detect(before: baseline, after: value, insertedText: insertedText) {
                    onCorrection(correction)
                    return
                }
                self.scheduleNextRead(element: element, insertedText: insertedText, baseline: value, deadline: deadline, watch: watch, onCorrection: onCorrection)
            }
        }
    }
}
