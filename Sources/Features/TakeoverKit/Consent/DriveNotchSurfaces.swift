import SwiftUI

/// The row's shake when the user moves the mouse mid-drive.
struct DriveNudgeShake: GeometryEffect {
    var phase: CGFloat

    var animatableData: CGFloat {
        get { phase }
        set { phase = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: sin(phase * .pi * 6) * 5, y: 0))
    }
}

extension DriveColor {
    var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

/// `HeyHelpii is driving`, the status, and the esc hint. Embed in the notch's `helpiiDriving` presentation; the notch
/// shell sizes it with `DriveNotchLayout`. `chip` is `HelpiiHandoffChip(glyph .drive, stock 0, seed 11, size 28,
/// showsTape true)` from the design package.
public struct DriveNotchSurface<Chip: View>: View {
    @ObservedObject private var state: DriveNotchState
    private let hardwareNotchTopInset: CGFloat
    private let reduceMotion: Bool
    private let chip: () -> Chip

    @TakeoverViewState private var isBobbing = false
    @TakeoverViewState private var shimmerPhase: CGFloat = -0.4

    public init(
        state: DriveNotchState, hardwareNotchTopInset: CGFloat, reduceMotion: Bool, @ViewBuilder chip: @escaping () -> Chip
    ) {
        self.state = state
        self.hardwareNotchTopInset = hardwareNotchTopInset
        self.reduceMotion = reduceMotion
        self.chip = chip
    }

    public var body: some View {
        VStack(spacing: 0) {
            row
                .frame(height: 48)
                .modifier(DriveNudgeShake(phase: CGFloat(state.userMouseNudgeCount)))
                .animation(reduceMotion ? nil : .linear(duration: 0.42), value: state.userMouseNudgeCount)
            shimmer
        }
        .padding(.horizontal, 22)
        .padding(.top, max(0, hardwareNotchTopInset - 6))
    }

    private var row: some View {
        HStack(spacing: 12) {
            lead
            Spacer(minLength: 0)
            escHint
        }
    }

    private var lead: some View {
        HStack(spacing: 6) {
            chip()
                .offset(y: isBobbing ? -1.5 : 1.5)
                .onAppear {
                    guard !reduceMotion else { return }
                    withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { isBobbing = true }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(TakeOverCopy.driveTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                subtitle
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: state.isWaitingForUserMouse)
        }
    }

    @ViewBuilder
    private var subtitle: some View {
        if state.isWaitingForUserMouse {
            Text(TakeOverCopy.userMovedMouse)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Color(.sRGB, red: 1.0, green: 0.78, blue: 0.42, opacity: 1))
                .lineLimit(1)
                .truncationMode(.tail)
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.2), value: state.isWaitingForUserMouse)
        } else {
            Text(state.status)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.62))
                .lineLimit(1)
                .truncationMode(.tail)
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.25), value: state.status)
        }
    }

    private var escHint: some View {
        let waiting = state.isWaitingForUserMouse
        return HStack(spacing: 6) {
            Text(TakeOverCopy.escKeyCap)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(.black.opacity(0.8))
                .frame(width: 30, height: 20)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(waiting ? 1.0 : 0.9)))
                .scaleEffect(waiting ? 1.12 : 1.0)
            Text(waiting ? TakeOverCopy.escToTakeOver : TakeOverCopy.escToStop)
                .font(.system(size: 11, weight: waiting ? .semibold : .regular))
                .foregroundColor(.white.opacity(waiting ? 0.9 : 0.5))
        }
    }

    private var shimmer: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            Rectangle()
                .fill(LinearGradient(colors: [.clear, .white.opacity(0.95), .clear], startPoint: .leading, endPoint: .trailing))
                .frame(width: width * 0.4)
                .offset(x: width * shimmerPhase)
        }
        .frame(height: 1.5)
        .clipped()
        .padding(.bottom, 6)
        .opacity(state.isActing ? 1 : 0)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { shimmerPhase = 1.0 }
        }
    }
}

/// How a consent button looks: the gel button's blue, white and outline.
public enum ConsentButtonRole: Sendable, Equatable {
    case primary, secondary, outline
}

/// One button of the consent card, in the order drawn.
public struct ConsentButtonSpec: Sendable, Equatable, Identifiable {
    public enum Answer: Sendable, Equatable { case always, accept, decline }

    public var answer: Answer
    public var title: String
    public var role: ConsentButtonRole
    /// The "always" button takes the spare width.
    public var fillsWidth: Bool

    public var id: Answer { answer }

    public static func buttons(for consent: DriveNotchState.Consent?) -> [ConsentButtonSpec] {
        let accept = consent?.acceptTitle ?? TakeOverCopy.consentYes
        if let always = consent?.alwaysTitle {
            return [
                ConsentButtonSpec(answer: .always, title: always, role: .primary, fillsWidth: true),
                ConsentButtonSpec(answer: .accept, title: accept, role: .secondary, fillsWidth: false),
                ConsentButtonSpec(answer: .decline, title: TakeOverCopy.consentNo, role: .outline, fillsWidth: false),
            ]
        }
        return [
            ConsentButtonSpec(answer: .accept, title: accept, role: .primary, fillsWidth: false),
            ConsentButtonSpec(answer: .decline, title: TakeOverCopy.consentNo, role: .secondary, fillsWidth: false),
        ]
    }
}

/// `chip` is `HelpiiHandoffChip` for the glyph; `stamp` is the "you" stamp (status 0, seed 11); `button` is a
/// `HelpiiGelButton` 34 high with a 13 pt label and at least 100 wide.
public struct ConsentNotchSurface<Chip: View, Stamp: View, GelButton: View>: View {
    @ObservedObject private var state: DriveNotchState
    private let hardwareNotchTopInset: CGFloat
    private let chip: (DriveConsentGlyph) -> Chip
    private let stamp: () -> Stamp
    private let button: (_ spec: ConsentButtonSpec, _ action: @escaping @MainActor () -> Void) -> GelButton

    public init(
        state: DriveNotchState, hardwareNotchTopInset: CGFloat, @ViewBuilder chip: @escaping (DriveConsentGlyph) -> Chip,
        @ViewBuilder stamp: @escaping () -> Stamp,
        @ViewBuilder button: @escaping (_ spec: ConsentButtonSpec, _ action: @escaping @MainActor () -> Void) -> GelButton
    ) {
        self.state = state
        self.hardwareNotchTopInset = hardwareNotchTopInset
        self.chip = chip
        self.stamp = stamp
        self.button = button
    }

    public var body: some View {
        let consent = state.consent
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                chip(consent?.glyph ?? .drive)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .top, spacing: 8) {
                        Text(consent?.title ?? TakeOverCopy.consentDefaultTitle)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.95))
                            .lineLimit(DriveNotchLayout.consentLineLimit)
                            .fixedSize(horizontal: false, vertical: true)
                        stamp()
                    }
                    if let consent, consent.showsGoal {
                        Text(ConsentGoalText.display(consent.goal))
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.62))
                            .lineLimit(DriveNotchLayout.consentLineLimit)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let note = consent?.note, !note.isEmpty {
                        Text(note)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.5))
                            .lineLimit(DriveNotchLayout.consentLineLimit)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                ForEach(ConsentButtonSpec.buttons(for: consent)) { spec in
                    button(spec) { answer(spec.answer) }
                }
            }
            .padding(.leading, 42)
        }
        .padding(.horizontal, 24)
        .padding(.top, max(0, hardwareNotchTopInset + 12 - 6))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func answer(_ answer: ConsentButtonSpec.Answer) {
        switch answer {
        case .always: state.answerConsentAlways()
        case .accept: state.answerConsent(accepted: true)
        case .decline: state.answerConsent(accepted: false)
        }
    }
}
