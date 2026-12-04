import CoreGraphics
import Foundation

/// Stretches one line's samples so it keeps its pitch at normal speed.
public protocol LessonTimeStretching: Sendable {
    func stretch(samples: [Int16], rate: Double) -> [Int16]?
}

public protocol LessonPhotoCollecting {
    func photos(usedBy program: String) -> [String: CGImage]
}

public final class HelpiiLessonRecorder {
    public static let sampleRate = 24_000.0
    public static let rateTolerance = 0.01
    public static let untimedLineLength = 3.0
    public static let durationTail = 0.8
    public static let keepInChatMinimumLines = 1
    public static let offerSaveMinimumLines = 3

    public let question: String
    public let screenJPEG: Data
    public let canvasSize: CGSize
    public let displayFrame: CGRect
    public let startedAt: TimeInterval
    /// Filled in by the stream as the program arrives. Empty until then, and a draft needs it non-empty.
    public var program = ""
    public var model = ""

    public private(set) var lineStarts: [Int: Double] = [:]
    public private(set) var lineAudio: [Int: [Int16]] = [:]
    public private(set) var linePlaybackRate: [Int: Double] = [:]

    private let now: LessonNow
    private let stretcher: any LessonTimeStretching
    private let photos: (any LessonPhotoCollecting)?

    public init(
        question: String,
        screenJPEG: Data,
        canvasWidth: Int,
        canvasHeight: Int,
        displayFrame: CGRect,
        now: @escaping LessonNow = LessonTime.host,
        stretcher: any LessonTimeStretching = AVAudioEngineTimeStretcher(),
        photos: (any LessonPhotoCollecting)? = nil
    ) {
        self.question = question
        self.screenJPEG = screenJPEG
        canvasSize = CGSize(width: Double(canvasWidth), height: Double(canvasHeight))
        self.displayFrame = displayFrame
        self.now = now
        self.stretcher = stretcher
        self.photos = photos
        startedAt = now()
    }

    public func lineStarted(_ index: Int) {
        lineStarts[index] = now() - startedAt
    }

    /// Little-endian 16-bit voice bytes. The rate is remembered even when there are too few bytes for one sample.
    public func lineAudio(_ index: Int, data: Data, playbackRate: Double) {
        linePlaybackRate[index] = playbackRate
        let count = data.count / 2
        guard count >= 1 else { return }
        var samples = [Int16](repeating: 0, count: count)
        data.withUnsafeBytes { bytes in
            for i in 0..<count {
                samples[i] = Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))
            }
        }
        lineAudio[index, default: []].append(contentsOf: samples)
    }

    /// The draft, or nil unless enough lines were spoken, a program arrived and every line has a start.
    public func finish(spokenLines: [String], poster: CGImage?, minimumLines: Int) -> HelpiiLessonDraft? {
        guard spokenLines.count >= minimumLines,
              !program.isEmpty,
              spokenLines.indices.allSatisfy({ lineStarts[$0] != nil })
        else { return nil }

        stretchLinesPlayedOffSpeed()

        let allAudio = spokenLines.indices.allSatisfy { lineAudio[$0] != nil }
        let lines = spokenLines.enumerated().map { index, text in
            HelpiiLesson.Line(
                text: text,
                start: lineStarts[index] ?? 0,
                length: allAudio ? Double(lineAudio[index]?.count ?? 0) / Self.sampleRate : nil
            )
        }
        let duration = Self.duration(of: lines)
        let narration = allAudio ? mixNarration(lines: lines, duration: duration) : []

        return HelpiiLessonDraft(
            title: LessonTitle.resolve(program: program, spokenLines: spokenLines, question: question),
            question: question,
            model: model,
            program: program,
            screenJPEG: screenJPEG,
            canvasSize: canvasSize,
            displaySize: displayFrame.size,
            lines: lines,
            duration: duration,
            narrationSamples: narration,
            narrationSampleRate: Self.sampleRate,
            poster: poster,
            photos: photos?.photos(usedBy: program) ?? [:]
        )
    }

    /// max(start + (length or 3.0)), or 0 with no lines, then + 0.8..
    public static func duration(of lines: [HelpiiLesson.Line]) -> Double {
        (lines.map { $0.start + ($0.length ?? untimedLineLength) }.max() ?? 0) + durationTail
    }

    private func stretchLinesPlayedOffSpeed() {
        for (index, rate) in linePlaybackRate where abs(rate - 1) > Self.rateTolerance {
            guard let samples = lineAudio[index], let stretched = stretcher.stretch(samples: samples, rate: rate) else { continue }
            lineAudio[index] = stretched
        }
        linePlaybackRate.removeAll()
    }

    /// Lines at their starts with a saturating add. Anything past the end is ignored.
    private func mixNarration(lines: [HelpiiLesson.Line], duration: Double) -> [Int16] {
        var mix = [Int16](repeating: 0, count: Int(duration * Self.sampleRate))
        for (index, line) in lines.enumerated() {
            guard let samples = lineAudio[index] else { continue }
            let offset = Int(line.start * Self.sampleRate)
            for (position, sample) in samples.enumerated() {
                let target = offset + position
                guard target < mix.count else { break }
                mix[target] = Int16(clamping: Int32(mix[target]) + Int32(sample))
            }
        }
        return mix
    }
}
