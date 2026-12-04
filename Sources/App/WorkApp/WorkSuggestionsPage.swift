import AppKit
import HelpiiDesign
import Combine
import CursorMotionKit
import HomeWindowKit
import Foundation
import JobsKit
import PortraitsKit
import ProactiveKit
import SwiftUI

/// `HomeViewModel`'s page state for Suggestions.
///
/// `Show me` settles and collapses through.
@MainActor
public final class WorkSuggestionsModel: ObservableObject {
    @Published public private(set) var isVisible = false
    @Published public private(set) var page: SuggestionsPageViewModel
    @Published public var denyDraft = ""
    /// The voice's state, for the held card's face and hands (`manager.voiceState`).
    @Published public var voiceState: CompanionVoiceState = .idle
    /// A card's portrait look by its key (`roster.appearance(for:)`).
    var appearance: (String) -> HelpiiPortraitAppearance = { PortraitRoster.defaultAppearance(forSlug: $0) }

    let suggestions: ProactiveSuggestionsController
    private let calendar: Calendar
    private let helpiiName: (String) -> String?
    private let compatibilityMode: () -> Bool
    private var selection = HomeSpaceSuggestionSelection()
    private var cancellables: Set<AnyCancellable> = []
    var onVisibleTurnNote: ((String) -> Void)?
    var onOpen: () -> Void = {}

    init(suggestions: ProactiveSuggestionsController, calendar: Calendar = .current, helpiiName: @escaping (String) -> String?, compatibilityMode: @escaping () -> Bool) {
        self.suggestions = suggestions
        self.calendar = calendar
        self.helpiiName = helpiiName
        self.compatibilityMode = compatibilityMode
        page = SuggestionsPageViewModel(
            cards: [], fetchInFlight: false, fetchError: nil, lastFetchedAt: nil, selection: selection, awaitingDenyReason: [], adjustingCardID: nil,
            helpiiName: helpiiName, calendar: calendar
        )
        rebuild()
        suggestions.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.rebuild() }
        }.store(in: &cancellables)
    }

    public func rebuild() {
        selection.update(cardIDs: suggestions.cards.map(\.id))
        page = SuggestionsPageViewModel(
            cards: suggestions.cards, fetchInFlight: suggestions.fetchInFlight, fetchError: suggestions.fetchError, lastFetchedAt: suggestions.lastFetchedAt,
            selection: selection, awaitingDenyReason: suggestions.cardsAwaitingDenyReason, adjustingCardID: suggestions.adjustment?.cardID,
            helpiiName: helpiiName, calendar: calendar
        )
        markSelectedViewed()
    }

    public func open() {
        rebuild()
        isVisible = true
        onOpen()
        pushNote()
    }

    public func close() {
        suggestions.cancelAdjustment(source: .keyboard)
        isVisible = false
    }

    private func markSelectedViewed() {
        guard isVisible, let id = selection.selectedCardID else { return }
        suggestions.markViewed(cardID: id)
    }

    /// `suggestions.perTurnNote` for the next turn, while the page shows.
    private func pushNote() {
        guard isVisible else { return }
        onVisibleTurnNote?(suggestions.perTurnNote(selectedCardID: selection.selectedCardID))
    }

    public var selectedID: UUID? { selection.selectedCardID }

    public func select(_ id: UUID) {
        guard selection.cardIDs.contains(id) else { return }
        selection.selectedCardID = id
        rebuild()
        pushNote()
    }

    /// `±1` from the chevrons or the paging gesture. Stops at the ends.
    public func move(by step: Int) {
        guard let current = selection.selectedCardID, let index = selection.cardIDs.firstIndex(of: current) else { return }
        let next = index + step
        guard selection.cardIDs.indices.contains(next) else { return }
        select(selection.cardIDs[next])
    }

    public func yes(_ id: UUID) {
        _ = suggestions.approve(cardID: id)
        rebuild()
        pushNote()
    }

    public func no(_ id: UUID) {
        denyDraft = ""
        suggestions.noTapped(cardID: id)
        rebuild()
    }

    public func submitDeny(_ id: UUID) {
        let text = denyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = suggestions.submitDenyReason(cardID: id, text: text.isEmpty ? nil : text)
        denyDraft = ""
        rebuild()
        pushNote()
    }

    public func adjust(_ id: UUID) {
        _ = suggestions.beginAdjustment(cardID: id, compatibilityMode: compatibilityMode())
        rebuild()
        pushNote()
    }

    public func cancelAdjust() {
        suggestions.cancelAdjustment(source: .keyboard)
        rebuild()
    }

    /// One spoken answer in the two-question budget.
    func voiceAnswerEnded() {
        guard suggestions.adjustment != nil, let note = suggestions.recordAdjustmentAnswer() else { return }
        onVisibleTurnNote?(note)
    }
}

/// Paging: axis lock 4 pt, one step per 40 pt, 0.3 s gap ends an unphased scroll.
public struct WorkSuggestionPagingGesture: Equatable {
    public static let axisLock: CGFloat = 4
    public static let stepDistance: CGFloat = 40
    public static let unphasedGap: TimeInterval = 0.3

    public enum Axis: Equatable { case horizontal, vertical }

    public private(set) var axis: Axis?
    public private(set) var accumulatedX: CGFloat = 0
    public private(set) var accumulatedY: CGFloat = 0
    public private(set) var hasAdvanced = false
    private var lastTimestamp: TimeInterval?

    public init() {}

    /// Returns ±1 when one step passed.
    public mutating func feed(deltaX: CGFloat, deltaY: CGFloat, timestamp: TimeInterval) -> Int {
        if let last = lastTimestamp, timestamp - last > Self.unphasedGap { reset() }
        lastTimestamp = timestamp
        accumulatedX += deltaX
        accumulatedY += deltaY
        if axis == nil {
            if abs(accumulatedX) >= Self.axisLock || abs(accumulatedY) >= Self.axisLock {
                axis = abs(accumulatedX) >= abs(accumulatedY) ? .horizontal : .vertical
            }
        }
        guard axis == .horizontal, !hasAdvanced, abs(accumulatedX) >= Self.stepDistance else { return 0 }
        hasAdvanced = true
        return accumulatedX > 0 ? -1 : 1
    }

    public mutating func reset() {
        axis = nil
        accumulatedX = 0
        accumulatedY = 0
        hasAdvanced = false
        lastTimestamp = nil
    }
}

/// `HomeSpaceSuggestionsPage`: `VStack(.leading, G)`; with two or more cards the reading column's browsing controls,
/// then the carousel or the sweep state. `G` = 12 + 8·density.
struct WorkSuggestionsPageView: View {
    @ObservedObject var model: WorkSuggestionsModel
    var talkKeyLabel: String?
    @ViewState private var gesture = WorkSuggestionPagingGesture()
    @Environment(\.homeSpaceSurfaceMetrics) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let leadingInset: CGFloat = 51
    static let pageGap: CGFloat = 28

    /// The page's width from the space beside the 51-point inset.
    static func pageWidth(available width: CGFloat, cardCount: Int) -> CGFloat {
        let available = max(1, width - leadingInset)
        let reserve: CGFloat = cardCount >= 2 && available >= 620 ? 100 : 16
        return min(600, max(1, available - reserve))
    }

    /// Each page's x from its distance to the selected one.
    static func pageX(offset k: Int, pageWidth: CGFloat) -> CGFloat { leadingInset + CGFloat(k) * (pageWidth + pageGap) }

    private var spacing: CGFloat { 12 + 8 * metrics.density }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.0001)
            VStack(alignment: .leading, spacing: spacing) {
                readingColumn {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(model.page.statusLine).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                        if model.page.cards.count >= 2 { HStack(spacing: 10) { browsingControls } }
                    }
                    .padding(.top, 10)
                }
                ZStack(alignment: .topLeading) {
                    if model.selectedID != nil, !model.page.cards.isEmpty {
                        GeometryReader { geometry in carousel(geometry.size) }
                    } else {
                        ScrollView(.vertical) { readingColumn { sweepCard } }.transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.page.sweepState)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Button { model.close() } label: {
                Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold)).frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help("Back")
            .padding(.top, 10)
            .padding(.leading, 12)
        }
        .background(.regularMaterial)
        .background(WorkScrollCatcher { dx, dy, time in
            let step = gesture.feed(deltaX: dx, deltaY: dy, timestamp: time)
            if step != 0 { withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { model.move(by: step) } }
        })
        .onExitCommand { if model.page.adjustingCardID != nil { model.cancelAdjust() } else { model.close() } }
    }

    private func readingColumn<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: 600, alignment: .leading)
            .padding(.leading, Self.leadingInset)
            .padding(.trailing, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sweepCard: some View {
        VStack(spacing: 6) {
            Text(model.page.sweepState.title).font(.system(size: 17, weight: .semibold))
            Text(model.page.sweepSubtitle).font(.system(size: 12.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(width: 312)
        .frame(minHeight: 113)
    }

    private func carousel(_ size: CGSize) -> some View {
        let cards = model.page.cards
        let selected = cards.firstIndex { $0.id == model.selectedID } ?? 0
        let width = Self.pageWidth(available: size.width, cardCount: cards.count)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                let k = index - selected
                carouselPage(card, isSelected: k == 0)
                    .frame(width: width, height: size.height, alignment: .topLeading)
                    .offset(x: Self.pageX(offset: k, pageWidth: width))
                    .zIndex(k == 0 ? 1 : 0)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .clipped()
        .animation(.easeInOut(duration: 0.3), value: model.selectedID)
    }

    private func carouselPage(_ card: SuggestionsPageViewModel.CardPresentation, isSelected: Bool) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            pageColumn(card, isSelected: isSelected)
                .padding(.bottom, 24)
                .opacity(isSelected ? 1 : 0.32)
                .allowsHitTesting(isSelected)
                .accessibilityHidden(!isSelected)
                .overlay {
                    if !isSelected {
                        Button { withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { model.select(card.id) } } label: {
                            Color.clear.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(card.viewAccessibilityLabel)
                    }
                }
                .scaleEffect(isSelected ? 1 : 0.7, anchor: .leading)
        }
        .scrollClipDisabled()
        .animation(.easeOut(duration: 0.2), value: isSelected)
    }

    private func pageColumn(_ card: SuggestionsPageViewModel.CardPresentation, isSelected: Bool) -> some View {
        let isAdjusting = model.page.adjustingCardID == card.id
        return VStack(alignment: .leading, spacing: 0) {
            WorkSuggestionHeldCard(
                card: card, appearance: model.appearance(card.appearanceKey),
                voiceState: isSelected ? model.voiceState : .idle, isActive: isSelected)
            VStack(alignment: .leading, spacing: 0) {
                Text(card.askLine)
                    .font(.system(size: metrics.heroSubtitleFontSize, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, spacing)
                if card.isAwaitingDenyReason {
                    conversation
                        .padding(.top, 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    denyComposer(card)
                        .padding(.top, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    actionTransition(card, isAdjusting: isAdjusting)
                        .padding(.top, spacing)
                }
            }
            .opacity(isSelected ? 1 : 0)
            .allowsHitTesting(isSelected)
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.86), value: card.isAwaitingDenyReason)
        .animation(.easeInOut(duration: 0.28), value: isAdjusting)
    }

    private var conversation: some View {
        HStack {
            Spacer(minLength: 60)
            HomeSpaceMessageBubble(text: SuggestionsPageViewModel.noThanksBubble, isOutgoing: true, showsTail: true)
        }
    }

    /// `HomeSpaceSuggestionActionTransition`: the buttons, or while adjusting a hint and the adjustment controls; the
    /// swap comes in with opacity and 4 down, leaves with opacity; the hint comes in from 4 up.
    private func actionTransition(_ card: SuggestionsPageViewModel.CardPresentation, isAdjusting: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if isAdjusting {
                Text(adjustmentHint)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .transition(.opacity.combined(with: .offset(y: -4)))
                adjustmentPill
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 4)), removal: .opacity))
            } else {
                actions(card)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 4)), removal: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.28), value: isAdjusting)
    }

    /// Three gel buttons in a wrapping row, large above density 0.65.
    private func actions(_ card: SuggestionsPageViewModel.CardPresentation) -> some View {
        let isLarge = metrics.density > 0.65
        return FlexWrapHStackLayout(horizontalSpacing: 8, verticalSpacing: 8) {
            HelpiiGelButton(card.noButton.title, systemImageName: card.noButton.symbol, appearance: .secondaryWhite, cornerRadius: 100, isLarge: isLarge) {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { model.no(card.id) }
            }
            HelpiiGelButton(card.adjustButton.title, systemImageName: card.adjustButton.symbol, appearance: .secondaryWhite, cornerRadius: 100, isLarge: isLarge) {
                model.adjust(card.id)
            }
            HelpiiGelButton(card.yesButton.title, systemImageName: card.yesButton.symbol, appearance: .primaryBlue, cornerRadius: 100, isLarge: isLarge) {
                model.yes(card.id)
            }
        }
    }

    private func denyComposer(_ card: SuggestionsPageViewModel.CardPresentation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(card.denyPrompt).font(.system(size: 11.5, weight: .medium))
            HStack(spacing: 8) {
                TextField("", text: $model.denyDraft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(HomeSpaceWindowTheme.receivedBubble))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.2), lineWidth: 1))
                    .onSubmit { model.submitDeny(card.id) }
                HelpiiGelButton("Send", appearance: .secondaryWhite) { model.submitDeny(card.id) }
            }
        }
    }

    /// `HomeSpaceSuggestionAdjustmentControls`: full above density 0.65 (22, 12, 260), else compact (15, 8, 200).
    private var adjustmentPill: some View {
        let isFull = metrics.density > 0.65
        return HStack(spacing: 8) {
            Spacer(minLength: 0)
            Button(SuggestionsPageViewModel.adjustCancelTitle) { model.cancelAdjust() }
                .buttonStyle(.plain)
                .help(SuggestionsPageViewModel.adjustCancelHelp)
                .font(.system(size: 12, weight: .semibold))
        }
        .padding(.horizontal, isFull ? 22 : 15)
        .padding(.vertical, isFull ? 12 : 8)
        .background(Capsule().fill(.black.opacity(0.8)))
        .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1.5))
        .foregroundStyle(.white)
        .frame(maxWidth: isFull ? 260 : 200, alignment: .leading)
    }

    private var adjustmentHint: String {
        "Hold \(talkKeyLabel ?? "your shortcut") to answer. Let go to send, or press Escape to stop adjusting."
    }

    /// Gel chevrons and "i of n" at 11 medium, the ends disabled.
    private var browsingControls: some View {
        let cards = model.page.cards
        let index = cards.firstIndex { $0.id == model.selectedID } ?? 0
        return HStack(spacing: 8) {
            HelpiiGelButton("", systemImageName: "chevron.left", appearance: .secondaryWhite, cornerRadius: 100) {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { model.move(by: -1) }
            }
            .disabled(index == 0)
            .accessibilityLabel(SuggestionsPageViewModel.previousLabel)
            Text("\(index + 1) of \(cards.count)").font(.system(size: 11, weight: .medium)).monospacedDigit()
            HelpiiGelButton("", systemImageName: "chevron.right", appearance: .secondaryWhite, cornerRadius: 100) {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { model.move(by: 1) }
            }
            .disabled(index >= cards.count - 1)
            .accessibilityLabel(SuggestionsPageViewModel.nextLabel)
        }
    }
}

/// `HomeSpaceSuggestionHeldCard`: the Helpii peeks over the top of its card, cut at 0.78 of its size, with its body
/// colour's glow as a shadow, and holds the card's edge with two hands that move with the voice.
struct WorkSuggestionHeldCard: View {
    let card: SuggestionsPageViewModel.CardPresentation
    let appearance: HelpiiPortraitAppearance
    let voiceState: CompanionVoiceState
    let isActive: Bool
    @ViewState private var reactionID = 0
    @Environment(\.homeSpaceSurfaceMetrics) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func expression(_ state: CompanionVoiceState) -> HelpiiPortraitExpression {
        switch state {
        case .idle: .curious
        case .listening: .listening
        case .processing: .thinking
        case .responding: .happy
        }
    }

    /// The right hand's (x, y, degrees); the left mirrors x and the angle.
    static func handPose(_ state: CompanionVoiceState) -> (x: CGFloat, y: CGFloat, degrees: Double) {
        switch state {
        case .idle: (0, 0, 8)
        case .listening: (7, -3, 14)
        case .processing: (-9, 1, 4)
        case .responding: (12, -6, 24)
        }
    }

    static let visibleFraction = 0.7794871794871795

    var body: some View {
        let size = metrics.suggestionCharacterSize
        let gap = 12 + 8 * metrics.density
        VStack(alignment: .leading, spacing: 0) {
            // The portrait, full body, without its glow, cut at 0.78 of its size from the top.
            WorkSuggestionPortrait(
                size: size, isCompact: false, showsGlow: false, isActive: isActive, expression: Self.expression(voiceState), reactionID: reactionID,
                appearance: appearance)
                .frame(height: (size * Self.visibleFraction).rounded(), alignment: .top)
                .clipped()
                .compositingGroup()
                .shadow(color: Color(cgColor: appearance.bodyColor.cgColor).opacity(0.55), radius: size * 0.08, x: 0, y: 0)
                .padding(.top, 16 + 16 * metrics.density)
            VStack(alignment: .leading, spacing: 0.6 * gap) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(card.senderName).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                        if let caption = card.newHelpiiCaption { Text(caption).font(.system(size: 11)).foregroundStyle(.tertiary) }
                    }
                    Spacer(minLength: 0)
                }
                WorkSuggestionProposal(card: card)
            }
            .padding(gap)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(HomeSpaceWindowTheme.receivedBubble)
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 1)))
            .overlay(alignment: .topLeading) { hands(size: size) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: voiceState) { _, state in
            // Answering replays the boop.
            if state == .responding, !reduceMotion { reactionID += 1 }
        }
    }

    /// Two ledge hands `H × H·20/28`, `H` = 18 + 10·density, half above the card's top.
    private func hands(size: CGFloat) -> some View {
        let height = 18 + 10 * metrics.density
        let pose = Self.handPose(voiceState)
        return HStack(spacing: size / 2 - height) {
            hand(height: height, x: -pose.x, y: pose.y, degrees: -pose.degrees)
            hand(height: height, x: pose.x, y: pose.y, degrees: pose.degrees)
        }
        .padding(.leading, size / 4 - height / 2)
        .offset(y: -(height * 20 / 28) / 2)
        .allowsHitTesting(false)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: voiceState)
    }

    private func hand(height: CGFloat, x: CGFloat, y: CGFloat, degrees: Double) -> some View {
        HelpiiCharacterLedgeHand(appearance: appearance, outlineWidth: 1.5)
            .frame(width: height, height: height * 20 / 28)
            .rotationEffect(.degrees(degrees))
            .offset(x: x, y: y)
    }
}

/// `HomeSpaceSuggestionPortrait`: the interactive portrait, full body at 1.18 of its size, or the face on its avatar
/// tile when compact; moving and following the pointer only when full and active. Full with the glow, an ellipse 1.4 ×
/// 1 of the size behind it, filled from the body colour at 0.16 at the centre to clear at 0.7 of the size; no blur.
struct WorkSuggestionPortrait: View {
    let size: CGFloat
    let isCompact: Bool
    let showsGlow: Bool
    let isActive: Bool
    let expression: HelpiiPortraitExpression
    var reactionID = 0
    let appearance: HelpiiPortraitAppearance

    var body: some View {
        HelpiiInteractivePortrait(
            expression: expression, reaction: .boop, motionEnabled: true, reactionID: reactionID, framing: isCompact ? .faceOnly : .fullBody,
            animatesWhileIdle: !isCompact && isActive, tracksPointer: !isCompact && isActive, handlesClicks: false,
            showsAvatarBackground: isCompact, appearance: appearance)
            .frame(width: size, height: isCompact ? size : 1.18 * size)
            .background {
                if !isCompact, showsGlow {
                    Ellipse()
                        .fill(RadialGradient(
                            colors: [Color(cgColor: appearance.bodyColor.cgColor).opacity(0.16), .clear], center: .center, startRadius: 0,
                            endRadius: 0.7 * size))
                        .frame(width: 1.4 * size, height: size)
                        .allowsHitTesting(false)
                }
            }
    }
}

/// Compact: portrait 36, spacing 10, name 12, caption 10; full: 88, 18, 17, 12; the texts 6 apart.
struct WorkSuggestionPresenter: View {
    let card: SuggestionsPageViewModel.CardPresentation
    let appearance: HelpiiPortraitAppearance
    var isCompact = false

    var body: some View {
        HStack(spacing: isCompact ? 10 : 18) {
            // Idle's (`curious`, as the held card at rest).
            WorkSuggestionPortrait(
                size: isCompact ? 36 : 88, isCompact: isCompact, showsGlow: true, isActive: true, expression: .curious, appearance: appearance)
            VStack(alignment: .leading, spacing: 6) {
                Text(card.senderName).font(.system(size: isCompact ? 12 : 17, weight: .semibold))
                Text(card.senderCaption).font(.system(size: isCompact ? 10 : 12)).foregroundStyle(.secondary)
            }
        }
    }
}

/// `HomeSpaceSuggestionProposal` as the held card draws it: not compact, no background.
struct WorkSuggestionProposal: View {
    let card: SuggestionsPageViewModel.CardPresentation
    @Environment(\.homeSpaceSurfaceMetrics) private var metrics

    var body: some View {
        let d = metrics.density
        VStack(alignment: .leading, spacing: 0.6 * (12 + 8 * d)) {
            Text(card.title).font(.system(size: 14 + 4 * d, weight: .semibold)).foregroundStyle(.primary)
            Text(card.description).font(.system(size: 12 + 1.5 * d)).foregroundStyle(.primary.opacity(0.88)).lineSpacing(2 + d)
            if let routine = card.routineLine {
                Label(routine, systemImage: SuggestionsPageViewModel.routineSymbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Receives scroll events for the page's paging gesture, as `HomeSpaceSuggestionPaging.GestureView`.
struct WorkScrollCatcher: NSViewRepresentable {
    var onScroll: (CGFloat, CGFloat, TimeInterval) -> Void

    final class Catcher: NSView {
        var onScroll: (CGFloat, CGFloat, TimeInterval) -> Void = { _, _, _ in }
        override func scrollWheel(with event: NSEvent) { onScroll(event.scrollingDeltaX, event.scrollingDeltaY, event.timestamp) }
    }

    func makeNSView(context: Context) -> Catcher {
        let view = Catcher()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ view: Catcher, context: Context) { view.onScroll = onScroll }
}
