import CoreGraphics
import Foundation

public enum MorningHelpiiCharacter: Int, CaseIterable, Sendable, Hashable {
    case left, center, right
}

public enum MorningHelpiiGreetingBeat: Int, CaseIterable, Sendable, Hashable {
    case waiting, centerBlink, lookLeft, leftLooksBack, leftBlink, lookRight, rightLooksBack, rightBlink, settle
}

/// One face of the morning card's constellation.
public struct MorningHelpiiFace: Sendable, Hashable {
    public var character: MorningHelpiiCharacter
    public var size: CGFloat
    public var offset: CGSize
    /// Degrees.
    public var tilt: Double
    /// Arrival delay, seconds.
    public var delay: Double
    /// Float cycle; the loop's period is twice this.
    public var duration: Double
}

/// What a greeting beat does to one face's eyes.
public struct MorningHelpiiEyeOverride: Sendable, Hashable {
    public var gaze: CGPoint
    public var isBlinking: Bool
}

/// `MorningHelpiiConstellation`: three faces in a 260 by 94 space that look at the pointer while it is over them and,
/// once, greet each other when it is not.
public enum MorningHelpiiConstellation {
    public static let canvas = CGSize(width: 260, height: 94)

    /// In stacking order: left, right, then center on top.
    public static let faces: [MorningHelpiiFace] = [
        MorningHelpiiFace(character: .left, size: 88, offset: CGSize(width: -64, height: -5), tilt: -9, delay: 0, duration: 3.2),
        MorningHelpiiFace(character: .right, size: 86, offset: CGSize(width: 64, height: -6), tilt: 8, delay: 0.12, duration: 3.7),
        MorningHelpiiFace(character: .center, size: 120, offset: CGSize(width: 0, height: 4), tilt: -2, delay: 0.24, duration: 3.4),
    ]

    /// The surface draws the constellation at 0.62 in a 161.2 by `ceil(58.28)` frame.
    public static let surfaceScale: CGFloat = 0.62
    public static let surfaceFrame = CGSize(width: 161.2, height: 59)

    // MARK: Float and arrival

    public static let portraitSizeFactor: CGFloat = 0.9
    public static let heightFactor: CGFloat = 0.74
    public static let loopMargin: CGFloat = 64
    public static let restingExtraTiltDegrees: Double = 1
    public static let restingLift: CGFloat = -1.5
    public static let shadowOpacity: Double = 0.55
    public static let shadowRadiusFactor: CGFloat = 0.08
    public static let arrivalScale: CGFloat = 0.84
    public static let arrivalLift: CGFloat = -14
    public static let arrivalCurve: (Double, Double, Double, Double) = (0.22, 1, 0.36, 1)
    public static let arrivalSeconds: Double = 0.48

    // MARK: Appearance

    /// Which sender's look a face takes: the cards' senders with repeats dropped, at most three; left, center and right take the
    /// first, second and third, wrapping when there are fewer. Nil when there are no senders: the face takes its classic colour.
    public static func sender(for character: MorningHelpiiCharacter, senders: [String]) -> String? {
        var seen = Set<String>()
        let unique = senders.filter { seen.insert($0).inserted }.prefix(3)
        guard !unique.isEmpty else { return nil }
        return unique[unique.startIndex + character.rawValue % unique.count]
    }

    /// The classic cloud each face takes with no sender, as an index into the cursor colours red, blue, yellow, green:
    /// left green, center blue, right red.
    public static func classicColorIndex(for character: MorningHelpiiCharacter) -> Int {
        switch character {
        case .left: 3
        case .center: 1
        case .right: 0
        }
    }

    // MARK: Pointer gaze

    /// The pointer in the face's own turned frame, in half-sizes. Nil without a pointer. Not clamped here: the portrait does that.
    public static func gazeTarget(pointer: CGPoint?, face: MorningHelpiiFace) -> CGPoint? {
        guard let pointer else { return nil }
        let angle = face.tilt * .pi / 180
        let x = pointer.x - canvas.width / 2 - face.offset.width
        let y = pointer.y - canvas.height / 2 - face.offset.height
        let half = face.size / 2
        return CGPoint(x: (x * cos(angle) + y * sin(angle)) / half, y: (-x * sin(angle) + y * cos(angle)) / half)
    }

    // MARK: Greeting

    public static let greetingLeadIn: Double = 1
    public static let greetingJitter: ClosedRange<Double> = 0.9...1.1

    /// Each beat and how long it holds, before the jitter.
    public static let greetingScript: [(beat: MorningHelpiiGreetingBeat, seconds: Double)] = [
        (.centerBlink, 0.13), (.waiting, 0.22), (.lookLeft, 0.36), (.leftLooksBack, 0.25), (.leftBlink, 0.12), (.leftLooksBack, 0.55),
        (.lookRight, 0.40), (.rightLooksBack, 0.28), (.rightBlink, 0.14), (.rightLooksBack, 0.60), (.settle, 0.45),
    ]

    /// The greeting runs once, and only while no pointer is over the faces and motion is allowed.
    public static func startsGreeting(hasPointer: Bool, isStill: Bool, hasStarted: Bool) -> Bool {
        !hasPointer && !isStill && !hasStarted
    }

    /// The eyes of one face during a beat; nil leaves them to the portrait. Used only with no pointer and motion allowed.
    public static func eyeOverride(beat: MorningHelpiiGreetingBeat?, character: MorningHelpiiCharacter) -> MorningHelpiiEyeOverride? {
        guard let beat else { return nil }
        let centerLeft = CGPoint(x: -1, y: -0.3)
        let centerRight = CGPoint(x: 1, y: -0.3)
        switch (beat, character) {
        case (.centerBlink, .center): return MorningHelpiiEyeOverride(gaze: .zero, isBlinking: true)
        case (.lookLeft, .center), (.leftLooksBack, .center), (.leftBlink, .center): return MorningHelpiiEyeOverride(gaze: centerLeft, isBlinking: false)
        case (.leftLooksBack, .left): return MorningHelpiiEyeOverride(gaze: CGPoint(x: 1, y: 0.3), isBlinking: false)
        case (.leftBlink, .left): return MorningHelpiiEyeOverride(gaze: CGPoint(x: 1, y: 0.3), isBlinking: true)
        case (.lookRight, .center), (.rightLooksBack, .center), (.rightBlink, .center): return MorningHelpiiEyeOverride(gaze: centerRight, isBlinking: false)
        case (.rightLooksBack, .right): return MorningHelpiiEyeOverride(gaze: CGPoint(x: -1, y: 0.3), isBlinking: false)
        case (.rightBlink, .right): return MorningHelpiiEyeOverride(gaze: CGPoint(x: -1, y: 0.3), isBlinking: true)
        default: return nil
        }
    }
}

/// What the morning card says.
public enum MorningCardCopy {
    public static let paperReady = "Your morning paper is ready"
    public static let suggestionsSubtitle = "Choose what I should handle."
    public static let readIt = "Read it"
    public static let readItHint = "Show this morning's paper"
    public static let notNow = "Not now"
    public static let dismiss = "Dismiss"
    public static let closesHint = "You'll find today's ideas in Suggestions"
    public static let showMe = "Show me"
    public static let showMeHint = "Open Suggestions"

    /// Today's saved headline when it has one (with its line); else, with a paper today, the ready line and no second
    /// line; else nothing, and the card offers the suggestions.
    public static func paperHeadline(hasPaperToday: Bool, headline: String?, line: String?) -> (headline: String, line: String?)? {
        guard hasPaperToday else { return nil }
        if let headline, !headline.isEmpty { return (headline, line) }
        return (paperReady, nil)
    }

    /// "THIS <WEEKDAY> MORNING".
    public static func eyebrow(date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEEE"
        return "This \(formatter.string(from: date)) morning".uppercased()
    }

    public static func suggestionsTitle(count: Int) -> String {
        count == 1 ? "1 thing I could do for you today" : "\(count) things I could do for you today"
    }
}
