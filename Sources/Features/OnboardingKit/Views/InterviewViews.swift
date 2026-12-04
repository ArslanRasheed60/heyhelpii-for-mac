import HelpiiDesign
import PortraitsKit
import SwiftUI

/// Supplies the portrait look.
public struct InterviewAppearanceSource {
    public var appearance: HelpiiPortraitAppearance?
    public init(appearance: HelpiiPortraitAppearance?) { self.appearance = appearance }
    /// The look of the cursor colour.
    public init(cursorColorIndex: Int) { appearance = OverlayCursorColorChoice(rawValue: cursorColorIndex)?.classicAppearance }
}

/// What HeyHelpii says in the interview, one sentence to a bubble, the newest at the bottom.
public struct InterviewThoughtBubbles: View {
    public var text: String
    public var isLoading: Bool
    public var compact: Bool
    public var maximumWidth: CGFloat
    public var maximumHeight: CGFloat
    public var audibleCharacterCount: Int?
    @ViewState private var pagination = InterviewBubblePagination()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let fill = Color.white.opacity(0.09)
    static let stroke = Color.white.opacity(0.16)

    public init(text: String, isLoading: Bool, compact: Bool = true, maximumWidth: CGFloat = 360, maximumHeight: CGFloat = 216, audibleCharacterCount: Int? = nil) {
        self.text = text
        self.isLoading = isLoading
        self.compact = compact
        self.maximumWidth = maximumWidth
        self.maximumHeight = maximumHeight
        self.audibleCharacterCount = audibleCharacterCount
        var seeded = InterviewBubblePagination()
        seeded.update(with: text)
        _pagination = ViewState(initialValue: seeded)
    }

    private var metrics: ThoughtBubbleMetrics { compact ? .compact : .regular }

    public var body: some View {
        let visible = pagination.visibleBubbles(audibleCount: audibleCharacterCount)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(visible.enumerated()), id: \.offset) { index, bubble in
                        bubbleView(Text(bubble), first: index == 0)
                            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 6)), removal: .opacity))
                    }
                    if isLoading && visible.isEmpty {
                        bubbleView(loadingDots, first: true)
                    }
                    Color.clear.frame(height: 14).id("interview-bottom")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.bottom)
            .frame(maxHeight: maximumHeight)
            .frame(width: maximumWidth, alignment: .leading)
            .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 1), value: visible)
            .onChange(of: text) { _, new in
                pagination.update(with: new)
                withAnimation { proxy.scrollTo("interview-bottom", anchor: .bottom) }
            }
        }
    }

    private var loadingDots: some View {
        Text("•••")
            .foregroundStyle(OnboardingStyle.secondaryText)
            .frame(width: 32)
            .accessibilityLabel("HeyHelpii is thinking")
    }

    private func bubbleView<Content: View>(_ content: Content, first: Bool) -> some View {
        let shape = bubbleShape(first: first)
        return content
            .font(.system(size: metrics.fontSize, weight: .medium))
            .foregroundStyle(OnboardingStyle.primaryText)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, metrics.verticalPadding)
            .padding(.horizontal, metrics.horizontalInset + 6)
            .background(shape.fill(Self.fill))
            .overlay(shape.strokeBorder(Self.stroke, lineWidth: 1))
    }

    /// The first bubble of a group is rounder, with one small corner at its bottom left, the side the character is on.
    /// The ones after it are plain rounded rectangles.
    private func bubbleShape(first: Bool) -> UnevenRoundedRectangle {
        let radius = first ? metrics.firstCornerRadius : metrics.cornerRadius
        return UnevenRoundedRectangle(
            topLeadingRadius: radius, bottomLeadingRadius: first ? metrics.firstAnchorRadius : radius,
            bottomTrailingRadius: radius, topTrailingRadius: radius, style: .continuous)
    }
}

/// The interview step of the tour: its header, then the framed stage where the talk happens.
struct OnboardingInterviewStepPage: View {
    @ObservedObject var tour: OnboardingTourController
    var appearance: InterviewAppearanceSource
    var accent: Color

    init(tour: OnboardingTourController, appearance: InterviewAppearanceSource, accent: Color) {
        self.tour = tour
        self.appearance = appearance
        self.accent = accent
    }

    /// Founded count picks the reveal title.
    private var title: String {
        guard tour.isRevealed else { return TourCopy.title(.helpiiInterview) }
        return tour.foundedSlugs.count == 1 ? "Meet your first Helpii" : "Meet your Helpiis"
    }

    private var message: String {
        tour.isRevealed
            ? "Find them in Home, in the notch."
            : TourCopy.body(.helpiiInterview, shortcuts: tour.shortcuts)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: InterviewStageMetrics.headerGap) {
            OnboardingPageHeader(eyebrow: TourCopy.stepLabel(.helpiiInterview, in: tour.machine.railSteps), title: title, message: message)
            OnboardingStage {
                // The stage stands on the bottom of its frame, so the controls stay put while the frame takes up
                // whatever height the header leaves.
                OnboardingInterviewPage(tour: tour, appearance: appearance, accent: accent)
                    .padding(.top, InterviewStageMetrics.frameTopInset)
                    .padding(.bottom, InterviewStageMetrics.frameBottomInset)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The interview's stage: the character, what it says, and the two ways to answer (hold the keys and talk, or type).
public struct OnboardingInterviewPage: View {
    @ObservedObject var tour: OnboardingTourController
    var appearance: InterviewAppearanceSource
    var accent: Color
    @FocusState private var typedFocused: Bool

    public init(tour: OnboardingTourController, appearance: InterviewAppearanceSource, accent: Color) {
        self.tour = tour
        self.appearance = appearance
        self.accent = accent
    }

    private var inputs: InterviewPageInputs { tour.interview }
    private var controlShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: InterviewStageMetrics.controlCornerRadius, style: .continuous)
    }

    public var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let appearance = appearance.appearance {
                let scale: CGFloat = appearance.isCloud ? 1 : 0.74
                OnboardingInterviewCharacter(appearance: appearance, voiceState: inputs.stageVoiceState, greetingReactionID: tour.greetingReactionID)
                    .scaleEffect(scale, anchor: .bottom)
                    .offset(y: -12)
                if !inputs.stepCompleted {
                    OnboardingInterviewHands(appearance: appearance)
                        .frame(height: InterviewStageMetrics.handsHeight)
                        .frame(width: 195 * (appearance.isCloud ? 0.9 : 1))
                }
            }
            if inputs.showsBubbles {
                InterviewThoughtBubbles(
                    text: inputs.bubbleText, isLoading: inputs.isLoading, compact: true,
                    maximumWidth: InterviewStageMetrics.speechWidth, maximumHeight: InterviewStageMetrics.bubbleMaxHeight,
                    audibleCharacterCount: inputs.audibleCount
                )
                .frame(width: InterviewStageMetrics.speechWidth, alignment: .bottomLeading)
                .fixedSize(horizontal: false, vertical: true)
                .offset(x: InterviewStageMetrics.speechOffset.width, y: InterviewStageMetrics.speechOffset.height)
            }
            if !inputs.stepCompleted {
                controls
                    .frame(width: InterviewStageMetrics.controlsWidth, height: InterviewStageMetrics.controlHeight)
                    .padding(.horizontal, 24)
            }
        }
        // Pinned to the stage's left edge, so the character and the bubbles stay where they are when the controls go
        // away at the end of the step.
        .frame(width: InterviewStageMetrics.stageWidth, alignment: .bottomLeading)
        // The bubbles are lifted above the controls, so the stage keeps the room its tallest pile of them climbs into.
        .frame(minHeight: InterviewStageMetrics.height, alignment: .bottom)
        .frame(maxWidth: .infinity)
    }

    private var controls: some View {
        HStack(spacing: 16) {
            if !inputs.typedExpanded { voiceControl }
            typedField
        }
        .animation(.spring(response: 0.28, dampingFraction: 1), value: inputs.typedExpanded)
    }

    /// Shows what the voice is doing, in the person's colour. Pressing it goes back to answering by voice.
    private var voiceControl: some View {
        let ink = OnboardingStyle.ink(on: accent)
        return Button {
            tour.interview.prefersVoiceAnswer = true
            typedFocused = false
        } label: {
            HStack(spacing: 8) {
                Group {
                    switch inputs.statusIndicator {
                    case .bars(let isEnergetic): PillPhaseBarsView(barColor: ink, isEnergetic: isEnergetic)
                    case .dots: PillPhaseDotsView(dotColor: ink)
                    case .symbol(let name): Image(systemName: name).font(.system(size: 13, weight: .bold))
                    }
                }
                Text(inputs.statusLabel).lineLimit(1).minimumScaleFactor(0.85)
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
            .frame(height: InterviewStageMetrics.controlHeight)
            .background(controlShape.fill(accent))
            .contentShape(controlShape)
        }
        .buttonStyle(.plain)
        .frame(width: InterviewStageMetrics.voiceButtonWidth)
        .accessibilityHint("Switch to voice")
    }

    private var typedField: some View {
        let hasText = !inputs.typedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let ink = OnboardingStyle.ink(on: accent)
        return HStack(spacing: 8) {
            Image(systemName: "keyboard").font(.system(size: 12)).foregroundStyle(OnboardingStyle.secondaryText)
            // The field is dark, so its words and its hint are coloured by hand. Its caret and selection are right for
            // a dark field because the whole tour window is dark (`OnboardingPanelSpec.isDark`).
            TextField(
                "Or type here", text: Binding(get: { tour.interview.typedText }, set: { tour.interview.typedText = $0 }),
                prompt: Text("Or type here").foregroundStyle(OnboardingStyle.secondaryText)
            )
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .foregroundStyle(OnboardingStyle.primaryText)
                .focused($typedFocused)
                .onSubmit { if tour.interview.canType { tour.submitTypedAnswer() } }
            Button { if tour.interview.canType { tour.submitTypedAnswer() } } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ink)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(accent))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(hasText ? 1 : 0)
            .scaleEffect(hasText ? 1 : 0.6)
            .animation(.spring(response: 0.28, dampingFraction: 0.75), value: hasText)
            .accessibilityLabel("Send")
        }
        .padding(.leading, 14)
        .padding(.trailing, 13)
        .padding(.vertical, 6)
        .frame(width: inputs.typedExpanded ? InterviewStageMetrics.typedExpandedWidth : InterviewStageMetrics.typedWidth, height: InterviewStageMetrics.controlHeight)
        .background(controlShape.fill(OnboardingStyle.fieldFill))
        .overlay(controlShape.strokeBorder(inputs.isTypedFocused ? accent.opacity(0.8) : OnboardingStyle.fieldStroke, lineWidth: 1))
        .disabled(!inputs.canType)
        .opacity(inputs.typedFieldOpacity)
        .contentShape(controlShape)
        .onTapGesture {
            tour.interview.prefersVoiceAnswer = false
            typedFocused = true
        }
        .onChange(of: typedFocused) { _, focused in
            withAnimation(.easeInOut(duration: 0.18)) { tour.interview.isTypedFocused = focused }
        }
    }
}
