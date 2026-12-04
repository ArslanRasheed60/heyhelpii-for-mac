import Foundation

public struct SidecarLearningPromptViewModel: Equatable, Sendable {
    public var suggestion: ActiveSidecarLearningSuggestion

    public init(suggestion: ActiveSidecarLearningSuggestion) {
        self.suggestion = suggestion
    }

    public var headline: String { "I can help with \(suggestion.displayName)" }
    public var body: String { "I have a skill for \(suggestion.displayName)." }
    public var combinedLine: String {
        "\(headline). \(body)"
    }
    public let actionTitle = "Activate skill"
    public let actionSymbol = "sparkles"

    /// `sidecarLearningSuggestion` row: `max(620, closedW+420)` by 92.
    public static func notchSize(closedWidth: Double) -> (width: Double, height: Double) {
        (max(620, closedWidth + 420), 92)
    }
}

public enum SpotifyVoiceTipViewModel {
    public static let headline = "I can play songs on Spotify"
    public static let body = "Try \"Play Good Morning by Kanye West\""
    public static let actionTitle = "Got it"
    public static let actionSymbol = "checkmark"
    public static let iconSymbol = "music.note"

    /// `spotifyVoiceTip` row: `max(680, closedW+460)` by 92.
    public static func notchSize(closedWidth: Double) -> (width: Double, height: Double) {
        (max(680, closedWidth + 460), 92)
    }
}
