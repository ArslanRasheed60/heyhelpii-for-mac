import HelpiiDesign
import NotchCore
import SwiftUI

/// The read-aloud toggle, `HelpiiLibraryModeEnabled`. The state machine is NotchCore's.
public struct NotchLibraryModeSwitchView: View {
    public var tooltipEdge: VerticalEdge
    public var buttonDiameter: CGFloat
    public var onToggle: (Bool) -> Void

    @AppStorage("HelpiiLibraryModeEnabled") private var isOn = false
    @ViewState private var machine = NotchCore.NotchLibraryModeSwitch()
    @ViewState private var tooltipTask: Task<Void, Never>?

    public init(tooltipEdge: VerticalEdge = .bottom, buttonDiameter: CGFloat = 20, onToggle: @escaping (Bool) -> Void = { _ in }) {
        self.tooltipEdge = tooltipEdge
        self.buttonDiameter = buttonDiameter
        self.onToggle = onToggle
    }

    private var isAbove: Bool { tooltipEdge == .top }
    private var anchor: UnitPoint { isAbove ? .bottomTrailing : .topTrailing }

    public var body: some View {
        let appearance: HelpiiGelButtonAppearance = isOn ? .secondaryWhite : .secondaryOutline
        let glyph = Self.glyphColor(isOn: isOn, isHovered: machine.isHovered)
        Button {
            isOn.toggle()
            onToggle(isOn)
            tooltipTask?.cancel()
            machine.isOn = !isOn
            machine.click()
        } label: {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: NotchCore.NotchLibraryModeSwitch.glyphSize(buttonDiameter: buttonDiameter), weight: .semibold))
                .foregroundStyle(glyph)
                .frame(width: buttonDiameter, height: buttonDiameter)
                .background(Gel(shape: Circle(), appearance: appearance, isHovered: machine.isHovered, tint: nil))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .onHover(perform: hoverChanged)
        .overlay(alignment: isAbove ? .bottomTrailing : .topTrailing) {
            if machine.isShowingTooltip { tooltip }
        }
        .animation(.easeOut(duration: 0.18), value: isOn)
        .animation(.easeOut(duration: 0.14), value: machine.isHovered)
        .animation(.easeOut(duration: 0.16), value: machine.isShowingTooltip)
        .onDisappear {
            tooltipTask?.cancel()
            machine.disappeared()
        }
        .accessibilityLabel(NotchCore.NotchLibraryModeSwitch.accessibilityLabel)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityHint(NotchCore.NotchLibraryModeSwitch.accessibilityHint)
    }

    private func hoverChanged(_ hovering: Bool) {
        tooltipTask?.cancel()
        let now = Date()
        machine.setHovering(hovering, now: now)
        guard hovering else { return }
        tooltipTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            machine.tick(now: now.addingTimeInterval(NotchCore.NotchLibraryModeSwitch.tooltipDelay))
        }
    }

    static func glyphColor(isOn: Bool, isHovered: Bool) -> Color {
        var value = NotchCore.NotchLibraryModeSwitch(isOn: isOn)
        value.setHovering(isHovered, now: Date())
        let (white, opacity) = value.glyphColor
        return Color(white: white).opacity(opacity)
    }

    static func tooltipCopy(isOn: Bool) -> String {
        isOn
            ? "Reads answers aloud. Click to turn off."
            : "Click to read answers aloud."
    }

    private var tooltip: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(NotchCore.NotchLibraryModeSwitch.tooltipTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.95))
                Text(isOn ? "On" : "Off")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(isOn ? Color.black.opacity(0.8) : Color.white.opacity(0.75))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Gel(shape: Capsule(), appearance: isOn ? .secondaryWhite : .secondaryOutline, isHovered: false, tint: nil))
            }
            Text(Self.tooltipCopy(isOn: isOn))
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.68))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: 210, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(white: 0.17))
                .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
        )
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.12), lineWidth: 1))
        .offset(y: NotchCore.NotchLibraryModeSwitch.tooltipOffsetY(tooltipAbove: isAbove, diameter: buttonDiameter))
        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: anchor)))
        .allowsHitTesting(false)
    }
}

/// Normal row and tutorial close button.
struct NotchComposerChrome: View {
    var hw: CGFloat
    var isTutorialTextModeStep: Bool
    var countdownArmedAt: Date?
    var actions: NotchSurfaceActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if isTutorialTextModeStep {
                NotchTutorialComposerCloseButton(armedAt: countdownArmedAt, action: actions.closeTutorialComposer)
            } else {
                HStack(spacing: 8) {
                    NotchLibraryModeSwitchView(tooltipEdge: .bottom, buttonDiameter: 20, onToggle: actions.readAloudToggled)
                    Capsule().fill(Color.white.opacity(0.14)).frame(width: 1, height: 12)
                    Button(action: actions.closeComposer) {
                        NotchXmarkDisc().frame(width: 24, height: 24).contentShape(Circle())
                    }
                    .buttonStyle(NotchChromePressButtonStyle())
                    .helpiiSettingsHover(cornerRadius: 999, role: .icon)
                }
            }
        }
        .padding(.trailing, NotchRootLayout.composerTrailingPadding)
        .padding(.top, NotchRootLayout.composerTopPadding(hw: hw))
        .transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .topTrailing).combined(with: .opacity))
    }
}

/// The ring starts full and empties over 3 seconds when the button appears with the tour's auto-close armed. Here the
/// armed date reaches the button one main-queue hop after the composer opens, so the same start also runs when it
/// arrives.
struct NotchTutorialComposerCloseButton: View {
    var armedAt: Date?
    var action: () -> Void
    @ViewState private var progress: CGFloat = 0
    @ViewState private var startedFor: Date?

    /// Whether the ring should start now: armed, and not already started for this arming.
    static func startsRing(armedAt: Date?, startedFor: Date?) -> Bool {
        armedAt != nil && armedAt != startedFor
    }

    var body: some View {
        Button(action: action) { NotchCloseRingLabel(progress: progress) }
            .buttonStyle(NotchChromePressButtonStyle())
            .helpiiSettingsHover(cornerRadius: 999, role: .icon)
            .help("Close")
            .onAppear { startRing(armedAt) }
            .onChange(of: armedAt) { startRing(armedAt) }
    }

    private func startRing(_ armedAt: Date?) {
        guard Self.startsRing(armedAt: armedAt, startedFor: startedFor) else { return }
        startedFor = armedAt
        progress = 1
        DispatchQueue.main.async {
            withAnimation(.linear(duration: NotchRootLayout.tutorialComposerCountdownSeconds)) { progress = 0 }
        }
    }
}

/// Chrome row over the onboarding card.
struct NotchOnboardingContent<Card: View>: View {
    var introHomeWelcomeActive: Bool
    var isSignedIn: Bool
    var actions: NotchSurfaceActions
    @ViewBuilder var card: () -> Card
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                if !introHomeWelcomeActive {
                    Spacer()
                    Menu {
                        Button("Check for Updates…", action: actions.checkForUpdates)
                        if isSignedIn { Button("Log Out", action: actions.logOut) }
                        Divider()
                        Button("Quit HeyHelpii", action: actions.quit)
                    } label: {
                        chromeGlyph("ellipsis")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .help("More")
                    .helpiiSettingsHover(cornerRadius: 999, role: .icon)

                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { actions.closeOnboardingPin() }
                    } label: {
                        chromeGlyph("xmark")
                    }
                    .buttonStyle(NotchChromePressButtonStyle())
                    .help("Close")
                    .helpiiSettingsHover(cornerRadius: 999, role: .icon)
                }
            }
            .frame(height: 22)
            .padding(.leading, 8)
            .padding(.trailing, 12)
            .padding(.top, 6)
            .padding(.bottom, 4)
            card()
        }
    }

    private func chromeGlyph(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Tokens.Colors.textSecondary)
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
    }
}
