import Combine
import CoreGraphics
import Foundation

/// An sRGB color with alpha. Accent values come from the app.
public struct DriveColor: Sendable, Equatable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

/// What the drive and consent notch surfaces read. Every update names the drive token it belongs to, so a stale overlay
/// cannot touch a newer drive.
@MainActor
public final class DriveNotchState: ObservableObject {
    /// The consent card's content: it carries its own note line, the name of its yes button, an optional "always" button
    /// and its picture, so other questions can reuse it.
    public struct Consent: Sendable, Equatable, Identifiable {
        public var id: UUID
        public var goal: String
        public var line: String?
        public var note: String
        public var acceptTitle: String
        public var alwaysTitle: String?
        public var glyph: DriveConsentGlyph

        public init(
            id: UUID, goal: String, line: String?, note: String = TakeOverCopy.consentHandsOff, acceptTitle: String = TakeOverCopy.consentYes,
            alwaysTitle: String? = nil, glyph: DriveConsentGlyph = .drive
        ) {
            self.id = id
            self.goal = goal
            self.line = line
            self.note = note
            self.acceptTitle = acceptTitle
            self.alwaysTitle = alwaysTitle
            self.glyph = glyph
        }

        /// The title: the line, else "Want me to do it?".
        public var title: String { line ?? TakeOverCopy.consentDefaultTitle }

        /// The goal line is left out when it only repeats the title.
        public var showsGoal: Bool { !goal.isEmpty && line != goal }
    }

    @Published public private(set) var drivingToken: UUID?
    @Published public private(set) var status: String = ""
    @Published public private(set) var isActing = false
    @Published public private(set) var isWaitingForUserMouse = false
    @Published public private(set) var userMouseNudgeCount = 0
    @Published public private(set) var accent: DriveColor?
    @Published public private(set) var consent: Consent?

    public private(set) var acceptConsent: (@MainActor () -> Void)?
    public private(set) var declineConsent: (@MainActor () -> Void)?
    public private(set) var alwaysConsent: (@MainActor () -> Void)?
    /// Whether the last consent dismissal asked for animation. The notch presenter reads it.
    public private(set) var lastConsentDismissalWasAnimated = false

    public init() {}

    // MARK: Driving

    public func beginDriving(status: String, accent: DriveColor) -> UUID {
        let token = UUID()
        drivingToken = token
        self.status = status
        self.accent = accent
        isActing = false
        isWaitingForUserMouse = false
        return token
    }

    public func endDriving(token: UUID) {
        guard drivingToken == token else { return }
        drivingToken = nil
        status = ""
        isActing = false
        isWaitingForUserMouse = false
    }

    public func updateStatus(_ newStatus: String, token: UUID) {
        guard drivingToken == token else { return }
        status = newStatus
    }

    public func setActing(_ acting: Bool, token: UUID) {
        guard drivingToken == token else { return }
        isActing = acting
    }

    /// Turning the hint on counts as a nudge, which shakes the row.
    public func setWaitingForUserMouse(_ waiting: Bool, token: UUID) {
        guard drivingToken == token else { return }
        if waiting { userMouseNudgeCount += 1 }
        isWaitingForUserMouse = waiting
    }

    // MARK: Consent

    public func showConsent(
        id: UUID, goal: String, line: String?, accent: DriveColor,
        accept: @escaping @MainActor () -> Void, decline: @escaping @MainActor () -> Void
    ) {
        showConsent(Consent(id: id, goal: goal, line: line), accent: accent, accept: accept, decline: decline, always: nil)
    }

    public func showConsent(
        _ consent: Consent, accent: DriveColor, accept: @escaping @MainActor () -> Void, decline: @escaping @MainActor () -> Void,
        always: (@MainActor () -> Void)?
    ) {
        self.accent = accent
        acceptConsent = accept
        declineConsent = decline
        alwaysConsent = always
        self.consent = consent
    }

    public func dismissConsent(id: UUID, animated: Bool) {
        guard consent?.id == id else { return }
        lastConsentDismissalWasAnimated = animated
        consent = nil
        acceptConsent = nil
        declineConsent = nil
        alwaysConsent = nil
    }

    /// A press of the "always" button.
    public func answerConsentAlways() {
        alwaysConsent?()
    }

    /// A press of `Go ahead` or `Not now`.
    public func answerConsent(accepted: Bool) {
        let action = accepted ? acceptConsent : declineConsent
        action?()
    }
}

/// The surfaces' sizes. The notch shell sizes the real card through NotchCore's `NotchDriveConsentSizing`, which holds
/// the same rule.
public enum DriveNotchLayout {
    public static func consentWidth(notchWidth: CGFloat, hasAlways: Bool = false) -> CGFloat {
        hasAlways ? max(600, notchWidth + 400) : max(500, notchWidth + 300)
    }
    public static func driveWidth(notchWidth: CGFloat) -> CGFloat { max(460, notchWidth + 300) }
    public static func driveHeight(topInset: CGFloat) -> CGFloat { topInset + 54 }

    /// Side padding 24 twice, then the chip and its gap.
    public static let consentTextHorizontalInset: CGFloat = 48 + 42
    /// The title gives up this much for its stamp.
    public static let consentStampAllowance: CGFloat = 48
    public static let lineFontSize: CGFloat = 14
    public static let goalFontSize: CGFloat = 11
    public static let consentLineLimit = 2

    public struct TextToMeasure: Sendable, Equatable {
        public var text: String
        public var fontSize: CGFloat
        public var isSemibold: Bool
        public var width: CGFloat
    }

    /// What `measure` returns: the text's laid-out height and its font's default line height.
    public struct Measured: Sendable, Equatable {
        public var height: CGFloat
        public var lineHeight: CGFloat

        public init(height: CGFloat, lineHeight: CGFloat) {
            self.height = height
            self.lineHeight = lineHeight
        }
    }

    /// Consent height without the top inset: `12 + max(32, block) + 12 + 34 + 20`, the block being the title, then the
    /// goal and the note 3 below each when shown, each at least one and at most two lines.
    public static func consentHeight(
        consent: DriveNotchState.Consent?, width: CGFloat, measure: (TextToMeasure) -> Measured
    ) -> CGFloat {
        let textWidth = width - consentTextHorizontalInset
        func height(_ text: String, size: CGFloat, semibold: Bool, width: CGFloat) -> CGFloat {
            let measured = measure(TextToMeasure(text: text, fontSize: size, isSemibold: semibold, width: max(1, width)))
            return min(max(ceil(measured.height), measured.lineHeight), measured.lineHeight * CGFloat(consentLineLimit))
        }
        var block = height(consent?.title ?? TakeOverCopy.consentDefaultTitle, size: lineFontSize, semibold: true, width: textWidth - consentStampAllowance)
        if let consent, consent.showsGoal {
            block += 3 + height(ConsentGoalText.display(consent.goal), size: goalFontSize, semibold: false, width: textWidth)
        }
        if let consent, !consent.note.isEmpty {
            block += 3 + height(consent.note, size: goalFontSize, semibold: false, width: textWidth)
        }
        return 12 + max(32, block) + 12 + 34 + 20
    }
}

public enum ConsentGoalText {
    public static let characterLimit = 110
    private static let sentenceEnds: Set<Character> = [".", "!", "?", "…"]
    private static let sentenceEndBoundaryMinimum = 41

    public static func display(_ goal: String) -> String {
        sentenceCased(sanitized(goal))
    }

    static func sanitized(_ text: String) -> String {
        let stripped = text.filter { !"`*_#".contains($0) }
        let collapsed = stripped.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard collapsed.count > characterLimit else { return collapsed }
        let prefix = String(collapsed.prefix(characterLimit))
        if let index = prefix.lastIndex(where: { sentenceEnds.contains($0) }),
            prefix.distance(from: prefix.startIndex, to: index) >= sentenceEndBoundaryMinimum
        {
            return String(prefix[...index])
        }
        let words = prefix.split(separator: " ").dropLast()
        let cut = (words.isEmpty ? prefix : words.joined(separator: " "))
        return cut.trimmingCharacters(in: CharacterSet(charactersIn: ",;: "))
    }

    /// Nil when nothing is left.
    public static func cleanedLine(_ line: String?) -> String? {
        guard let trimmed = line?.nonEmptyTrimmed, let first = trimmed.first else { return nil }
        var result = first.uppercased() + trimmed.dropFirst()
        if let last = result.last, ![".", "!", "?"].contains(last) {
            result.append(".")
        }
        return result
    }

    static func sentenceCased(_ text: String) -> String {
        let trimmed = text.trimmedForTakeOver
        guard let first = trimmed.first else { return "" }
        var result = first.uppercased() + trimmed.dropFirst()
        if let last = result.last, ![".", "!", "?", "…"].contains(last) {
            result.append(".")
        }
        return result
    }
}

/// The picture on the consent card's chip. Raw values match the chip's own glyph list.
public enum DriveConsentGlyph: Int, CaseIterable, Sendable {
    case drive, macStep, yourTurn, heyHelpii
}

