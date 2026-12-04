import Foundation

/// Response surface auto-dismiss.
public enum NotchAutoDismissDuration {
    public static let tickInterval: TimeInterval = 0.1
    public static let onboardingTourCap: TimeInterval = 6
    public static let charactersPerLine = 74

    public static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }

    /// `(max(count, 1) + 73) / 74` per `\n` component, so an empty line is one line.
    public static func lineCount(_ text: String) -> Int {
        text.components(separatedBy: "\n").reduce(0) { total, line in
            total + (max(line.count, 1) + charactersPerLine - 1) / charactersPerLine
        }
    }

    public static func duration(for text: String, explicit: TimeInterval? = nil, startedDuringOnboardingTour: Bool = false) -> TimeInterval {
        let base = explicit ?? tier(for: text)
        return startedDuringOnboardingTour ? min(onboardingTourCap, base) : base
    }

    private static func tier(for text: String) -> TimeInterval {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return 10 }
        let words = wordCount(trimmed)
        let lines = lineCount(trimmed)
        if words < 33 && lines < 4 { return 10 }
        if words < 91 && lines < 9 { return 20 }
        return 30
    }
}

public struct NotchAutoDismissCountdown: Equatable, Sendable {
    public private(set) var duration: TimeInterval?
    public private(set) var remaining: TimeInterval?
    public private(set) var lastTick: Date?
    public private(set) var userPaused = false

    public init() {}

    public mutating func start(duration: TimeInterval, now: Date) {
        self.duration = duration
        remaining = duration
        lastTick = now
        userPaused = false
    }

    public mutating func clear() { self = .init() }

    /// Returns true on the tick that reaches zero. While suspended only the tick date moves, so suspended time never counts.
    public mutating func tick(now: Date, isHoverSuspended: Bool, isComposerSuspended: Bool) -> Bool {
        guard !userPaused, let current = remaining else { return false }
        defer { lastTick = now }
        if isHoverSuspended || isComposerSuspended { return false }
        let elapsed = max(0, now.timeIntervalSince(lastTick ?? now))
        let next = max(0, current - elapsed)
        remaining = next
        return next == 0
    }

    /// No resume path was found; a new response starts over.
    public mutating func pause() {
        guard remaining != nil else { return }
        userPaused = true
        lastTick = nil
    }

    public var progress: Double {
        guard let duration, let remaining, duration > 0 else { return 0 }
        return min(1, max(0, remaining / duration))
    }

    public func isActive(hasFinishedStreaming: Bool) -> Bool {
        hasFinishedStreaming && duration != nil && remaining != nil
    }

    public static func percentValue(progress: Double) -> String { "\(Int((progress * 100).rounded(.up))) percent remaining" }
}

public enum NotchResponseControl: Equatable, Sendable {
    case close
    case dismissPill
    case clock
    case pausePill

    /// Exact order at.
    public static func resolve(isCountdownActive: Bool, userPaused: Bool, isNotchHovered: Bool) -> Self {
        if !isCountdownActive { return .close }
        if userPaused { return .dismissPill }
        return isNotchHovered ? .pausePill : .clock
    }
}

/// What finishing a stream does.
public enum NotchResponseFinishAction: Equatable, Sendable {
    case dismissEmpty
    case keepForGuidedClick
    case moveToConversationHistory
    case startCountdown(TimeInterval)

    public static func resolve(
        text: String,
        isGuidedClickFollowUpInFlight: Bool,
        isChatSessionOpen: Bool,
        explicitDuration: TimeInterval? = nil,
        startedDuringOnboardingTour: Bool = false
    ) -> Self {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return isGuidedClickFollowUpInFlight ? .keepForGuidedClick : .dismissEmpty
        }
        if isChatSessionOpen { return .moveToConversationHistory }
        return .startCountdown(NotchAutoDismissDuration.duration(
            for: text, explicit: explicitDuration, startedDuringOnboardingTour: startedDuringOnboardingTour))
    }
}

public enum NotchResponseComposerRule {
    public static func isVisible(startedDuringOnboardingTour: Bool, tutorialLocked: Bool, hasFinishedStreaming: Bool) -> Bool {
        !startedDuringOnboardingTour && !tutorialLocked && hasFinishedStreaming
    }

    public static func suspendsAutoDismiss(isFocused: Bool, draft: NotchComposerDraft) -> Bool {
        isFocused || draft.hasContent
    }
}

public struct NotchImageSearchResult: Equatable, Hashable, Sendable, Identifiable {
    public var thumbnailURL: URL?
    public var sourceURL: URL?
    public var fullURL: URL?
    public var id: String { (thumbnailURL ?? fullURL ?? sourceURL)?.absoluteString ?? "" }

    public init(thumbnailURL: URL?, sourceURL: URL?, fullURL: URL?) {
        self.thumbnailURL = thumbnailURL
        self.sourceURL = sourceURL
        self.fullURL = fullURL
    }

    /// Tap opens `source_url` or `full_url`.
    public var openTarget: URL? { sourceURL ?? fullURL }
}
