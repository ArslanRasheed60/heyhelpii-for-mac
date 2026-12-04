import AppKit
import SwiftUI

public final class HelpiiLessonStageNSView: NSView {
    private let contentLayer: CALayer
    private let contentSize: CGSize

    public init(contentLayer: CALayer, contentSize: CGSize) {
        self.contentLayer = contentLayer
        self.contentSize = contentSize
        super.init(frame: .zero)
        layer = CALayer()
        wantsLayer = true
        CATransaction.withoutActions {
            contentLayer.anchorPoint = .zero
            layer?.addSublayer(contentLayer)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    public override func layout() {
        super.layout()
        let fit = DrawingWindowLayout.contentFit(bounds: bounds.size, content: contentSize)
        CATransaction.withoutActions {
            contentLayer.setAffineTransform(CGAffineTransform(scaleX: fit.scale, y: fit.scale))
            contentLayer.position = fit.position
        }
    }
}

public struct HelpiiLessonStageView: NSViewRepresentable {
    public let contentLayer: CALayer
    public let contentSize: CGSize

    public init(contentLayer: CALayer, contentSize: CGSize) {
        self.contentLayer = contentLayer
        self.contentSize = contentSize
    }

    public func makeNSView(context: Context) -> HelpiiLessonStageNSView {
        HelpiiLessonStageNSView(contentLayer: contentLayer, contentSize: contentSize)
    }

    public func updateNSView(_ nsView: HelpiiLessonStageNSView, context: Context) {}
}

public struct LessonBeatScrubber: View {
    let lines: [HelpiiLesson.Line]
    let duration: Double
    @ObservedObject var progress: HelpiiLessonPlaybackProgress
    let seekToBeat: (Int) -> Void

    public init(lines: [HelpiiLesson.Line], duration: Double, progress: HelpiiLessonPlaybackProgress, seekToBeat: @escaping (Int) -> Void) {
        self.lines = lines
        self.duration = duration
        self.progress = progress
        self.seekToBeat = seekToBeat
    }

    public var body: some View {
        GeometryReader { geometry in
            HStack(spacing: LessonScrubberSegment.spacing) {
                ForEach(LessonScrubberSegment.segments(lines: lines, duration: duration, totalWidth: geometry.size.width), id: \.index) { segment in
                    bar(for: segment)
                }
            }
        }
    }

    private func bar(for segment: LessonScrubberSegment) -> some View {
        GeometryReader { bar in
            Capsule()
                .fill(Color.white.opacity(0.14))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.85))
                        .frame(width: bar.size.width * segment.fill(position: progress.position))
                }
        }
        .frame(width: segment.width, height: LessonScrubberSegment.barHeight)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { seekToBeat(segment.index) }
        .help(segment.text)
    }
}

public struct LessonTimeLabel: View {
    @ObservedObject var progress: HelpiiLessonPlaybackProgress
    let duration: Double

    public init(progress: HelpiiLessonPlaybackProgress, duration: Double) {
        self.progress = progress
        self.duration = duration
    }

    public var body: some View {
        Text(LessonTimeFormat.label(position: progress.position, duration: duration))
            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
            .foregroundStyle(DrawingWindowPalette.timeLabel)
    }
}

/// The question in quotes before the first line, then the line being said with its words lighting up.
public struct HelpiiDrawingSpokenCaption: View {
    let lesson: HelpiiLesson
    let beat: Int?
    @ObservedObject var progress: HelpiiLessonPlaybackProgress

    public init(lesson: HelpiiLesson, beat: Int?, progress: HelpiiLessonPlaybackProgress) {
        self.lesson = lesson
        self.beat = beat
        self.progress = progress
    }

    public var body: some View {
        Text(attributedText)
            .font(.system(size: 17, weight: .medium))
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .lineSpacing(3)
    }

    private var attributedText: AttributedString {
        switch SpokenCaptionContent.make(lesson: lesson, beat: beat, position: progress.position) {
        case .empty:
            return AttributedString("")
        case let .question(text):
            var run = AttributedString(text)
            run.foregroundColor = Color(white: SpokenCaptionContent.idleWhite).opacity(SpokenCaptionContent.idleOpacity)
            return run
        case let .words(words):
            var joined = AttributedString()
            for (index, word) in words.enumerated() {
                if index > 0 {
                    joined.append(AttributedString(" "))
                }
                var run = AttributedString(word.text)
                run.foregroundColor = Color(white: word.white).opacity(word.opacity)
                joined.append(run)
            }
            return joined
        }
    }
}

/// The Download pill in the title bar, driven by `DrawingDownloadController`.
public struct DrawingDownloadPill: View {
    @ObservedObject var controller: DrawingDownloadController
    @ObservedObject var progress: HelpiiLessonPlaybackProgress
    let duration: Double
    let action: () -> Void

    public init(controller: DrawingDownloadController, progress: HelpiiLessonPlaybackProgress, duration: Double, action: @escaping () -> Void) {
        self.controller = controller
        self.progress = progress
        self.duration = duration
        self.action = action
    }

    public var body: some View {
        let button = controller.state.button
        Button(action: action) {
            HStack(spacing: 5) {
                if button.showsProgress {
                    ProgressView().controlSize(.small)
                }
                if let systemImage = button.systemImage {
                    Image(systemName: systemImage).font(.system(size: button.imageSize, weight: .bold))
                }
                if let label = button.label {
                    Text(label)
                } else {
                    Text("Recording \(LessonTimeFormat.label(position: progress.position, duration: duration))")
                        .monospacedDigit()
                }
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(DrawingWindowPalette.titleInk.opacity(0.8))
            .padding(.horizontal, 10)
            .frame(height: 22)
            .background(Capsule().fill(Color.white.opacity(0.55)))
            .overlay(Capsule().stroke(Color.black.opacity(0.1), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!button.isEnabled)
        .help(button.help)
        .animation(.easeOut(duration: 0.18), value: controller.state)
    }
}
