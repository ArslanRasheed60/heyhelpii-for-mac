import AppKit
import HelpiiDesign
import SwiftUI

/// Response surface state: streaming flags and the 100 ms countdown.
@MainActor
public final class NotchTextResponseModel: ObservableObject {
    @Published public var text = ""
    @Published public var galleryImages: [NotchImageSearchResult] = []
    @Published public private(set) var hasFinishedStreaming = false
    @Published public private(set) var countdown = NotchAutoDismissCountdown()
    @Published public var isNotchHovered = false
    @Published public var isHoverSuspended = false
    @Published public var isComposerSuspended = false
    public var startedDuringOnboardingTour = false
    public var tutorialLocked = false
    public var isChatSessionOpen = false
    public var isGuidedClickFollowUpInFlight = false

    public var onDismiss: (_ reason: String) -> Void = { _ in }
    /// Non-empty text with a chat session open goes to conversation history.
    public var onMoveToHistory: (String) -> Void = { _ in }
    public var isFinishingEmptyResponse = false

    private let scheduler: NotchChatScheduling
    private let clock: @MainActor () -> Date
    private var tickWork: NotchChatScheduledWork?

    public init(scheduler: NotchChatScheduling, clock: @escaping @MainActor () -> Date = { Date() }) {
        self.scheduler = scheduler
        self.clock = clock
    }

    public var isCountdownActive: Bool { countdown.isActive(hasFinishedStreaming: hasFinishedStreaming) }
    public var control: NotchResponseControl {
        .resolve(isCountdownActive: isCountdownActive, userPaused: countdown.userPaused, isNotchHovered: isNotchHovered)
    }
    public var showsComposer: Bool {
        NotchResponseComposerRule.isVisible(startedDuringOnboardingTour: startedDuringOnboardingTour, tutorialLocked: tutorialLocked, hasFinishedStreaming: hasFinishedStreaming)
    }

    public func streamingFinished(explicitDuration: TimeInterval? = nil) {
        switch NotchResponseFinishAction.resolve(
            text: text, isGuidedClickFollowUpInFlight: isGuidedClickFollowUpInFlight, isChatSessionOpen: isChatSessionOpen,
            explicitDuration: explicitDuration, startedDuringOnboardingTour: startedDuringOnboardingTour
        ) {
        case .dismissEmpty:
            isFinishingEmptyResponse = true
            dismiss(reason: "empty_response")
        case .keepForGuidedClick:
            break
        case .moveToConversationHistory:
            onMoveToHistory(text)
            clear()
        case .startCountdown(let duration):
            hasFinishedStreaming = true
            countdown.start(duration: duration, now: clock())
            scheduleTick()
        }
    }

    private func scheduleTick() {
        tickWork = scheduler.schedule(after: NotchAutoDismissDuration.tickInterval) { [weak self] in self?.tick() }
    }

    private func tick() {
        guard countdown.remaining != nil, !countdown.userPaused else { return }
        if countdown.tick(now: clock(), isHoverSuspended: isHoverSuspended, isComposerSuspended: isComposerSuspended) {
            dismiss(reason: "auto_dismiss")
        } else {
            scheduleTick()
        }
    }

    public func pause() {
        countdown.pause()
        tickWork?.cancel()
    }

    public func dismiss(reason: String) {
        clear()
        onDismiss(reason)
    }

    public func clear() {
        tickWork?.cancel()
        countdown.clear()
        galleryImages = []
        text = ""
        hasFinishedStreaming = false
        isHoverSuspended = false
        isComposerSuspended = false
    }
}

public struct NotchTextResponseSurface<Composer: View>: View {
    @ObservedObject var model: NotchTextResponseModel
    var hardwareNotchTopInset: CGFloat
    var open: (URL) -> Void
    var copy: (String) -> Void
    @ViewBuilder var composer: () -> Composer

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var didCopy = false
    @ViewState private var isCopyHovered = false

    public init(model: NotchTextResponseModel, hardwareNotchTopInset: CGFloat, open: @escaping (URL) -> Void, copy: @escaping (String) -> Void, @ViewBuilder composer: @escaping () -> Composer) {
        self.model = model
        self.hardwareNotchTopInset = hardwareNotchTopInset
        self.open = open
        self.copy = copy
        self.composer = composer
    }

    private var animation: Animation {
        reduceMotion ? .easeOut(duration: 0.1) : .spring(response: 0.18, dampingFraction: 0.84)
    }

    public var body: some View {
        ZStack(alignment: .topTrailing) {
            responseBody
            NotchResponseControlStrip(model: model)
        }
        .animation(animation, value: model.showsComposer)
        .animation(animation, value: model.control)
        .onHover { model.isNotchHovered = $0; model.isHoverSuspended = $0 }
    }

    private var responseBody: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(ReplyMarkdown.inlineAttributed(model.text))
                                .font(.system(size: 13))
                                .foregroundStyle(Color.white.opacity(0.92))
                                .tint(.white)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if !model.galleryImages.isEmpty {
                            NotchTextResponseGalleryStrip(images: model.galleryImages, open: open)
                        }
                        copyButton
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, hardwareNotchTopInset + 2)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity)
            }
            if model.showsComposer {
                composer().transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94, anchor: .topTrailing)))
            }
        }
        .offset(y: -hardwareNotchTopInset - 2)
    }

    private var copyButton: some View {
        Button {
            copy(model.text)
            didCopy = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { didCopy = false }
        } label: {
            Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 16, height: 16)
                .foregroundStyle(Color.white.opacity(isCopyHovered ? 0.95 : 0.6))
        }
        .buttonStyle(.plain)
        .help(didCopy ? "Copied" : "Copy response")
        .onHover { isCopyHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isCopyHovered)
        .padding(.bottom, 8)
    }
}

struct NotchResponseControlStrip: View {
    @ObservedObject var model: NotchTextResponseModel

    var body: some View {
        switch model.control {
        case .close:
            Button { model.dismiss(reason: "text_response_close_button") } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.white.opacity(0.1)))
                    .overlay(Circle().stroke(Color.white.opacity(0.08), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help("Close")
        case .dismissPill:
            pill(symbol: "chevron.up", title: "Dismiss", help: "Dismiss") { model.dismiss(reason: "text_response_close_button") }
        case .clock:
            NotchAutoDismissClockButton(progress: model.countdown.progress, diameter: 24) { model.dismiss(reason: "text_response_close_button") }
        case .pausePill:
            HStack(spacing: 6) {
                pill(symbol: "pause.fill", title: "Pause", help: "Pause auto-dismiss") { model.pause() }
                pill(symbol: "chevron.up", title: "Dismiss", help: "Dismiss") { model.dismiss(reason: "text_response_close_button") }
            }
        }
    }

    private func pill(symbol: String, title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 9, weight: .bold))
                Text(title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(Color.white.opacity(0.75))
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(Capsule().fill(Color.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct NotchAutoDismissClockButton: View {
    let progress: Double
    let diameter: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(Color.white.opacity(0.1))
                Circle().stroke(Color.white.opacity(0.08), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(Color.white.opacity(0.95), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.1), value: progress)
                Image(systemName: "clock").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.white.opacity(0.78))
            }
            .frame(width: diameter, height: diameter)
        }
        .buttonStyle(.plain)
        .help("Dismiss now")
        .accessibilityLabel("Auto-dismiss countdown")
        .accessibilityValue(NotchAutoDismissCountdown.percentValue(progress: progress))
    }
}

struct NotchTextResponseGalleryStrip: View {
    let images: [NotchImageSearchResult]
    var thumbnailWidth: CGFloat = 120
    var thumbnailHeight: CGFloat = 80
    var thumbnailSpacing: CGFloat = 8
    let open: (URL) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: thumbnailSpacing) {
                ForEach(images) { image in
                    AsyncImage(url: image.thumbnailURL) { phase in
                        if let loaded = phase.image { loaded.resizable().aspectRatio(contentMode: .fill) } else { Color.white.opacity(0.06) }
                    }
                    .frame(width: thumbnailWidth, height: thumbnailHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.08), lineWidth: 0.5))
                    .onTapGesture { image.openTarget.map(open) }
                }
            }
        }
        .frame(height: thumbnailHeight)
    }
}
