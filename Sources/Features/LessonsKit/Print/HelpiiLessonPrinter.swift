import AppKit
import HelpiiSound
import CoreText
import ImageIO
import Metal
import QuartzCore

struct LessonPreparedPrint: @unchecked Sendable {
    var lessonID: UUID
    var screenSize: CGSize
    var backingScale: CGFloat
    var layout: LessonPrintLayout
    var cardImage: CGImage?
    var titleImage: CGImage?
    var warpPicture: CGImage?

    func matches(lessonID: UUID, screenSize: CGSize, backingScale: CGFloat) -> Bool {
        self.lessonID == lessonID && self.screenSize == screenSize && self.backingScale == backingScale
    }
}

/// Everything a print draws with, from a job and a screen.
enum LessonPrintPreparation {
    /// `finalFrame`, or the lesson's `poster.jpg` when the job came with no picture.
    static func picture(for job: HelpiiLessonPrintJob) -> CGImage? {
        job.finalFrame ?? (try? Data(contentsOf: job.stored.posterURL)).flatMap(LessonJPEG.decode)
    }

    static func prepare(
        job: HelpiiLessonPrintJob,
        screenSize: CGSize,
        backingScale: CGFloat,
        includesWarp: Bool,
        font: (CGFloat) -> CTFont
    ) -> LessonPreparedPrint {
        let layout = LessonPrintLayout(screenSize: screenSize)
        let picture = picture(for: job)
        return LessonPreparedPrint(
            lessonID: job.stored.id,
            screenSize: screenSize,
            backingScale: backingScale,
            layout: layout,
            cardImage: LessonPrintImages.card(picture: picture, layout: layout, scale: backingScale),
            titleImage: LessonPrintImages.title(job.stored.lesson.title, layout: layout, scale: backingScale, font: font),
            warpPicture: includesWarp ? picture : nil
        )
    }
}

@MainActor
public final class HelpiiLessonPrinter: LessonPrinting {
    public static let skillUpVolume: Float = 0.30
    public static let textReceiveVolume: Float = 0.32

    private var panel: NSPanel?
    private var displayLink: CADisplayLink?
    private var warp: HelpiiLessonWarp?
    private var warpStartTime: TimeInterval = 0
    private var pendingFinish: DispatchWorkItem?
    private var landingChimeTimer: (any DispatchSourceTimer)?
    private var preparation: Task<Void, Never>?
    private var prepared: LessonPreparedPrint?

    private let playChime: (Chime, Float) -> Void
    private let titleFont: @Sendable (CGFloat) -> CTFont
    private let reduceMotion: () -> Bool
    private let now: LessonNow
    private let log: LessonLog

    /// `titleFont` should return Patrick Hand (`HelpiiDraw-PatrickHand.ttf`) once the app has registered it.
    public init(
        playChime: @escaping (Chime, Float) -> Void,
        titleFont: @escaping @Sendable (CGFloat) -> CTFont = { LessonPrintImages.defaultTitleFont(size: $0) },
        reduceMotion: @escaping () -> Bool = LessonReduceMotion.system,
        now: @escaping LessonNow = LessonTime.host,
        log: @escaping LessonLog = LessonLogging.system
    ) {
        self.playChime = playChime
        self.titleFont = titleFont
        self.reduceMotion = reduceMotion
        self.now = now
        self.log = log
    }

    /// Draws ahead while the drawing is still up, so the print starts without a hitch.
    public func prepare(_ job: HelpiiLessonPrintJob, on screen: LessonScreen) {
        preparation?.cancel()
        let size = screen.frame.size
        let scale = screen.backingScale
        let font = titleFont
        preparation = Task { [weak self] in
            let done = await Task.detached(priority: .userInitiated) {
                LessonPrintPreparation.prepare(job: job, screenSize: size, backingScale: scale, includesWarp: true, font: font)
            }.value
            guard !Task.isCancelled else { return }
            self?.prepared = done
        }
    }

    /// `usesWarp` is the caller's request: the clear's fade flag, or false when no drawing is up.
    public func print(_ job: HelpiiLessonPrintJob, on screen: LessonScreen, usesWarp: Bool) {
        pendingFinish?.perform()
        pendingFinish = nil
        preparation?.cancel()
        preparation = nil

        let size = screen.frame.size
        let scale = screen.backingScale
        let isReducing = reduceMotion()
        let wantsWarp = usesWarp && !isReducing

        var drawn = prepared
        prepared = nil
        if drawn?.matches(lessonID: job.stored.id, screenSize: size, backingScale: scale) != true {
            drawn = LessonPrintPreparation.prepare(job: job, screenSize: size, backingScale: scale, includesWarp: wantsWarp, font: titleFont)
        }
        guard let drawn else { return }

        var warp: HelpiiLessonWarp?
        if wantsWarp, let picture = drawn.warpPicture {
            do {
                warp = try HelpiiLessonWarp(picture: picture, drawableSize: CGSize(width: size.width * scale, height: size.height * scale))
            } catch {
                log("lesson print: no warp: \(error)")
            }
        }

        let panel = Self.makePanel(frame: screen.frame)
        guard let root = panel.contentView?.layer else { return }
        self.panel = panel

        let placement = LessonPrintPlacement(screen: screen, layout: drawn.layout)
        let path = LessonPrintTimeline.path(reduceMotion: isReducing, hasWarp: warp != nil)
        let timeline = LessonPrintTimeline(path: path, start: now())
        _ = LessonPrintScene(
            root: root,
            placement: placement,
            timeline: timeline,
            scale: scale,
            cardImage: drawn.cardImage,
            titleImage: drawn.titleImage,
            warpLayer: warp?.layer
        )

        switch path {
        case .reduceMotion:
            playChime(.textReceive, Self.textReceiveVolume)
        case .grow:
            playChime(.skillUp, Self.skillUpVolume)
            scheduleLandingChime(at: timeline.swingStart)
        case .warp:
            if let warp {
                let rects = LessonWarpUniforms.normalizedRects(placement: placement, layout: drawn.layout)
                warp.target = rects.target
                warp.photo = rects.photo
                warp.render(progress: 0)
                startWarp(warp, panel: panel, start: timeline.warpStart)
            }
            playChime(.skillUp, Self.skillUpVolume)
            scheduleLandingChime(at: timeline.swingStart)
        }
        scheduleFinish(at: timeline.finish)
    }

    private func startWarp(_ warp: HelpiiLessonWarp, panel: NSPanel, start: TimeInterval) {
        self.warp = warp
        warpStartTime = start
        guard let view = panel.contentView else { return }
        let link = view.displayLink(target: self, selector: #selector(stepWarp(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func stepWarp(_ link: CADisplayLink) {
        guard let warp else { return }
        let elapsed = now() - warpStartTime
        let step = LessonPrintTimeline.warpProgress(elapsed: elapsed)
        warp.render(progress: step.progress)
        guard step.isFinished else { return }
        link.invalidate()
        displayLink = nil
        CATransaction.withoutActions {
            warp.layer.isHidden = true
        }
        self.warp = nil
    }

    private func scheduleLandingChime(at time: TimeInterval) {
        landingChimeTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.schedule(deadline: .now() + max(0, time - now()), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.playChime(.textReceive, Self.textReceiveVolume)
                self.landingChimeTimer?.cancel()
                self.landingChimeTimer = nil
            }
        }
        timer.resume()
        landingChimeTimer = timer
    }

    /// Runs at the given time but at least 0.1 s from now. A new print runs it early.
    private func scheduleFinish(at time: TimeInterval) {
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.finish() }
        }
        pendingFinish = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(LessonPrintTimeline.minimumFinishDelay, time - now()), execute: item)
    }

    private func finish() {
        landingChimeTimer?.cancel()
        landingChimeTimer = nil
        displayLink?.invalidate()
        displayLink = nil
        warp = nil
        panel?.orderOut(nil)
        panel = nil
        pendingFinish = nil
    }

    private static func makePanel(frame: CGRect) -> NSPanel {
        let panel = NSPanel(
            contentRect: frame,
            styleMask: NSWindow.StyleMask(rawValue: LessonPanelStyle.styleMaskRawValue),
            backing: .buffered,
            defer: false
        )
        LessonPanelStyle.print.apply(to: panel)
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.layer = CALayer()
        view.wantsLayer = true
        panel.contentView = view
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        return panel
    }
}
