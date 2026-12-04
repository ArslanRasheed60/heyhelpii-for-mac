import Foundation

public struct EarsTimingLine: Sendable, Equatable {
    public var warm: Bool
    public var outcome: String
    public var heldMilliseconds: Int?
    public var keyDownToTokenMilliseconds: Int?
    public var keyDownToReadyMilliseconds: Int?
    public var keyDownToFirstTextMilliseconds: Int?
    public var finishToFinalMilliseconds: Int?
    public var releaseToWordsMilliseconds: Int?

    public init(warm: Bool, outcome: String) {
        self.warm = warm
        self.outcome = outcome
    }

    /// A field whose moment never came is left out. The line carries timings only, never words.
    public var text: String {
        let fields: [(String, Int?)] = [
            ("held_ms", heldMilliseconds),
            ("keydown_to_token_ms", keyDownToTokenMilliseconds),
            ("keydown_to_ready_ms", keyDownToReadyMilliseconds),
            ("keydown_to_first_text_ms", keyDownToFirstTextMilliseconds),
            ("finish_to_final_ms", finishToFinalMilliseconds),
            ("release_to_words_ms", releaseToWordsMilliseconds),
        ]
        let timings = fields.compactMap { name, value in value.map { "\(name)=\($0)" } }
        return (["[one brain ears]", "warm=\(warm)", "outcome=\(outcome)"] + timings).joined(separator: " ")
    }
}
