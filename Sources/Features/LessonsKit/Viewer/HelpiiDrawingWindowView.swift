import AppKit
import SwiftUI

extension Notification.Name {
    /// Posted so the window's view can animate out before its panel goes.
    public static let helpiiDrawingWindowClosing = Notification.Name("helpiiDrawingWindowClosing")
}

public struct HelpiiDrawingWindowView: View {
    let stored: StoredHelpiiLesson
    let screenSize: CGSize
    @ObservedObject var viewer: DrawingWindowState
    @ObservedObject var player: HelpiiLessonInlinePlayer
    @ObservedObject var download: DrawingDownloadController
    let components: LessonChromeComponents
    let close: () -> Void
    let playFullScreen: () -> Void

    @ViewState private var isShown = false
    @ViewState private var headerTint: LessonHeaderTint?
    @ViewState private var isTitleBarHovered = false
    @ViewState private var isStageHovered = false
    @ViewState private var hostWindow: NSWindow?
    @ViewState private var stageFrameInWindow = CGRect.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        stored: StoredHelpiiLesson,
        screenSize: CGSize,
        viewer: DrawingWindowState,
        player: HelpiiLessonInlinePlayer,
        download: DrawingDownloadController,
        components: LessonChromeComponents,
        close: @escaping () -> Void,
        playFullScreen: @escaping () -> Void
    ) {
        self.stored = stored
        self.screenSize = screenSize
        self.viewer = viewer
        self.player = player
        self.download = download
        self.components = components
        self.close = close
        self.playFullScreen = playFullScreen
    }

    private var lesson: HelpiiLesson { stored.lesson }
    private var stageSize: CGSize {
        DrawingWindowLayout.stageSize(screen: screenSize, displayWidth: lesson.displayWidth, displayHeight: lesson.displayHeight)
    }

    public var body: some View {
        ZStack {
            DrawingWindowPalette.backdrop
                .opacity(isShown ? DrawingWindowLayout.backdropOpacity : 0)
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
            card
                .scaleEffect(isShown || reduceMotion ? 1 : DrawingWindowLayout.hiddenCardScale)
                .opacity(isShown ? 1 : 0)
        }
        .frame(width: screenSize.width, height: screenSize.height)
        .onAppear {
            withAnimation(.spring(response: DrawingWindowLayout.appearSpringResponse, dampingFraction: DrawingWindowLayout.appearSpringDamping)) {
                isShown = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .helpiiDrawingWindowClosing)) { _ in
            withAnimation(.easeIn(duration: DrawingWindowLayout.exitDuration)) {
                isShown = false
            }
        }
        .task {
            let poster = stored.posterURL
            let tint = await Task.detached(priority: .utility) { LessonHeaderTint.fromPoster(url: poster) }.value
            headerTint = tint
        }
        .background(LessonHostWindowReader { hostWindow = $0 })
        .onDisappear { download.cancel() }
        .environment(\.colorScheme, .light)
    }

    private var card: some View {
        VStack(spacing: 0) {
            titleBar
            stage
            controls
        }
        .frame(width: stageSize.width)
        .background(Color(.sRGB, white: 0.09))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.07)], startPoint: .top, endPoint: .bottom))
        )
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 40, x: 0, y: 20)
    }

    private var titleBar: some View {
        ZStack {
            titleBarBackground
            HStack(spacing: 2) {
                components.trafficButton(.close, isTitleBarHovered, "Close (esc)", close)
                components.trafficButton(.fullScreen, isTitleBarHovered, "Play full screen", playFullScreen)
                Spacer()
                titleBarTrailing
            }
            .padding(.horizontal, 8)
            Text(lesson.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DrawingWindowPalette.titleInk.opacity(0.85))
                .lineLimit(1)
                .padding(.horizontal, 190)
                .allowsHitTesting(false)
        }
        .frame(height: DrawingWindowLayout.titleBarHeight)
        .onHover { isTitleBarHovered = $0 }
    }

    private var titleBarBackground: some View {
        ZStack {
            LinearGradient(colors: DrawingWindowPalette.titleBarStops, startPoint: .leading, endPoint: .trailing)
            if let headerTint {
                Color(lessonTint: headerTint).opacity(0.62)
            }
        }
        .animation(.easeOut(duration: 0.3), value: headerTint)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.black.opacity(0.1)).frame(height: 0.5)
        }
    }

    private var titleBarTrailing: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                if lesson.hasNarration {
                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 10.5, weight: .semibold))
                }
                Text(LessonTimeFormat.duration(lesson.duration))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(DrawingWindowPalette.titleInk.opacity(0.55))
            DrawingDownloadPill(controller: download, progress: player.progress, duration: lesson.duration) {
                download.buttonTapped(window: captureWindow, stageFrame: stageFrameInWindow)
            }
        }
        .padding(.trailing, 8)
    }

    private var captureWindow: DrawingCaptureWindow? {
        hostWindow.map { DrawingCaptureWindow(windowNumber: $0.windowNumber, backingScale: $0.backingScaleFactor) }
    }

    private var stage: some View {
        HelpiiLessonStageView(
            contentLayer: player.contentLayer,
            contentSize: CGSize(width: lesson.displayWidth, height: lesson.displayHeight)
        )
        .frame(width: stageSize.width, height: stageSize.height)
        .background(
            GeometryReader { geometry in
                Color.clear
                    .onAppear { stageFrameInWindow = geometry.frame(in: .global) }
                    .onChange(of: geometry.frame(in: .global)) { _, frame in stageFrameInWindow = frame }
            }
        )
        .overlay { bigGlyph }
        .animation(.easeOut(duration: 0.18), value: player.isPlaying)
        .contentShape(Rectangle())
        .onTapGesture { player.togglePlayback() }
        .onHover { isStageHovered = $0 }
        .allowsHitTesting(!viewer.isRecording)
    }

    @ViewBuilder
    private var bigGlyph: some View {
        if !player.isPlaying {
            Image(systemName: player.hasEnded ? "arrow.counterclockwise" : "play.fill")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.82))
                .offset(x: player.hasEnded ? 0 : 2)
                .frame(width: 72, height: 72)
                .background(components.gelCircle(isStageHovered))
                .shadow(color: .black.opacity(0.35), radius: 10, x: 0, y: 3)
                .allowsHitTesting(false)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
        }
    }

    private var controls: some View {
        VStack {
            HelpiiDrawingSpokenCaption(lesson: lesson, beat: player.currentBeat, progress: player.progress)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(.easeOut(duration: 0.2), value: player.currentBeat)
            HStack(spacing: 14) {
                playButton
                LessonBeatScrubber(lines: lesson.lines, duration: lesson.duration, progress: player.progress) { player.seek(toBeat: $0) }
                    .frame(height: LessonScrubberSegment.frameHeight)
                LessonTimeLabel(progress: player.progress, duration: lesson.duration)
                    .environment(\.colorScheme, .dark)
            }
            .frame(height: 32)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 16)
        .frame(height: DrawingWindowLayout.controlsHeight)
        .allowsHitTesting(!viewer.isRecording)
        .opacity(viewer.isRecording ? 0.55 : 1)
    }

    private var playButton: some View {
        Button {
            player.togglePlayback()
        } label: {
            Image(systemName: player.isPlaying ? "pause.fill" : (player.hasEnded ? "arrow.counterclockwise" : "play.fill"))
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.82))
                .frame(width: 32, height: 32)
                .background(components.gelCircle(false))
        }
        .buttonStyle(.plain)
        .help(player.isPlaying ? "Pause (space)" : "Play (space)")
    }
}

/// Tells its owner which window the view landed in.
struct LessonHostWindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    final class ReaderView: NSView {
        var onWindow: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window)
        }
    }

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: ReaderView, context: Context) {
        nsView.onWindow = onWindow
    }
}
