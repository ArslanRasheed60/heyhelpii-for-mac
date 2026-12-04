import CoreGraphics
import Foundation

/// Sizes and rules of the drawing window, free of any view.
public enum DrawingWindowLayout {
    public static let fallbackAspect = 1.6
    public static let horizontalMargin = 200.0
    public static let maximumStageWidth = 1500.0
    public static let verticalMargin = 160.0
    public static let titleBarHeight = 34.0
    public static let controlsHeight = 132.0

    public static let backdropOpacity = 0.82
    public static let hiddenCardScale = 0.94
    public static let appearSpringResponse = 0.38
    public static let appearSpringDamping = 0.86
    public static let exitDuration = 0.18
    public static let exitOrderOutDelay = 0.22

    public static func stageSize(screen: CGSize, displayWidth: Double, displayHeight: Double) -> CGSize {
        let aspect = displayHeight > 0 ? displayWidth / displayHeight : fallbackAspect
        let maximumWidth = min(Double(screen.width) - horizontalMargin, maximumStageWidth)
        let availableHeight = Double(screen.height) - verticalMargin - titleBarHeight - controlsHeight
        let width = min(maximumWidth, availableHeight * aspect)
        return CGSize(width: width.rounded(), height: (width / aspect).rounded())
    }

    /// The content layer fits inside the stage, centred.
    public static func contentFit(bounds: CGSize, content: CGSize) -> (scale: CGFloat, position: CGPoint) {
        let scale = min(bounds.width / content.width, bounds.height / content.height)
        let position = CGPoint(x: (bounds.width - content.width * scale) / 2, y: (bounds.height - content.height * scale) / 2)
        return (scale, position)
    }
}

public enum DrawingWindowKey: Sendable, Equatable {
    case close
    case togglePlayback
    /// Space while recording: swallowed, so playback can't be disturbed.
    case ignore
    case passThrough

    public static let escapeKeyCode: UInt16 = 0x35
    public static let spaceKeyCode: UInt16 = 0x31

    public static func action(keyCode: UInt16, isRecording: Bool) -> DrawingWindowKey {
        switch keyCode {
        case escapeKeyCode: .close
        case spaceKeyCode: isRecording ? .ignore : .togglePlayback
        default: .passThrough
        }
    }
}

public enum LessonTimeFormat {
    /// Scrubber label: floored, never below zero.
    public static func position(_ seconds: Double) -> String {
        let whole = Int(max(0, seconds.rounded(.down)))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    /// Title bar duration: rounded.
    public static func duration(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    public static func label(position seconds: Double, duration: Double) -> String {
        "\(position(seconds)) / \(position(duration))"
    }
}

/// One line's segment in the beat scrubber.
public struct LessonScrubberSegment: Sendable, Equatable {
    public static let spacing = 3.0
    public static let minimumWidth = 4.0
    public static let barHeight = 6.0
    public static let frameHeight = 14.0
    public static let minimumSpan = 0.01

    public var index: Int
    public var start: Double
    public var end: Double
    public var width: Double
    public var text: String

    /// Share of the segment already played, 0 to 1.
    public func fill(position: Double) -> Double {
        min(max((position - start) / max(Self.minimumSpan, end - start), 0), 1)
    }

    public static func segments(lines: [HelpiiLesson.Line], duration: Double, totalWidth: Double) -> [LessonScrubberSegment] {
        let total = max(duration, 0.1)
        let available = max(0, totalWidth - spacing * Double(max(0, lines.count - 1)))
        return lines.enumerated().map { index, line in
            let start = index == 0 ? 0 : line.start
            let end = index + 1 < lines.count ? lines[index + 1].start : total
            return LessonScrubberSegment(
                index: index,
                start: start,
                end: end,
                width: max(minimumWidth, available * (end - start) / total),
                text: line.text
            )
        }
    }
}

/// What the spoken caption shows for a position.
public enum SpokenCaptionContent: Sendable, Equatable {
    public struct Word: Sendable, Equatable {
        public var text: String
        /// 0 until the word is being said, 1 when it has been.
        public var progress: Double

        public var white: Double { 0.56 + 0.44 * progress }
        public var opacity: Double { 0.9 + 0.06 * progress }
    }

    case empty
    case question(String)
    case words([Word])

    public static let idleWhite = 0.56
    public static let idleOpacity = 0.9
    public static let secondsPerCharacter = 0.065

    public static func make(lesson: HelpiiLesson, beat: Int?, position: Double) -> SpokenCaptionContent {
        guard let beat, lesson.lines.indices.contains(beat) else {
            return lesson.question.isEmpty ? .empty : .question("“\(lesson.question)”")
        }
        let line = lesson.lines[beat]
        let nextStart = beat + 1 < lesson.lines.count ? lesson.lines[beat + 1].start : nil
        let lineDuration = line.length ?? nextStart.map { $0 - line.start } ?? Double(line.text.count) * secondsPerCharacter
        let fill = lineDuration > 0 ? min(max((position - line.start) / lineDuration, 0), 1) : 1

        let words = line.text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        // Words are weighted by character count.
        let total = max(1, words.reduce(0) { $0 + $1.count })
        var cumulative = 0
        return .words(words.map { word in
            let from = Double(cumulative) / Double(total)
            cumulative += word.count
            let to = Double(cumulative) / Double(total)
            let progress = min(max((fill - from) / max(0.0001, to - from), 0), 1)
            return Word(text: word, progress: progress)
        })
    }
}
