import HelpiiDesign
import Combine
import SwiftUI

/// Everything a tour page needs beyond the controller.
public struct TourPageEnvironment {
    public var accent: Color
    public var accentCG: CGColor
    public var microphoneName: String
    public var microphones: [(id: String, name: String)]
    public var selectedMicrophoneMissing: Bool
    public var onSelectMicrophone: (String) -> Void
    public var firstName: String?

    public init(
        accent: Color, accentCG: CGColor, microphoneName: String = "",
        microphones: [(id: String, name: String)] = [], selectedMicrophoneMissing: Bool = false,
        onSelectMicrophone: @escaping (String) -> Void = { _ in }, firstName: String? = nil
    ) {
        self.accent = accent
        self.accentCG = accentCG
        self.microphoneName = microphoneName
        self.microphones = microphones
        self.selectedMicrophoneMissing = selectedMicrophoneMissing
        self.onSelectMicrophone = onSelectMicrophone
        self.firstName = firstName
    }
}

/// The tour window: the step list down the left, the step on show beside it, and Back and Continue under the step.
public struct OnboardingTutorialView: View {
    @ObservedObject var tour: OnboardingTourController
    @ObservedObject var mic: TutorialMicLevelMonitor
    @ObservedObject var modifiers: HelpiiModifierFlagsChangeMonitor
    var drive: OnboardingDriveDemo?
    var environment: TourPageEnvironment
    var interviewAppearance: InterviewAppearanceSource

    @AppStorage(HelpiiPanelStylePreference.transparentPanesKey) private var transparentPanes = HelpiiPanelStylePreference.defaultTransparentPanes
    @AppStorage(OnboardingDefaultsKey.selectedMicrophone) private var selectedMic = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var appeared = false

    public init(
        tour: OnboardingTourController, mic: TutorialMicLevelMonitor, modifiers: HelpiiModifierFlagsChangeMonitor,
        drive: OnboardingDriveDemo?, environment: TourPageEnvironment, interviewAppearance: InterviewAppearanceSource
    ) {
        self.tour = tour
        self.mic = mic
        self.modifiers = modifiers
        self.drive = drive
        self.environment = environment
        self.interviewAppearance = interviewAppearance
    }

    private var step: OnboardingTutorialStep { tour.machine.displayedStep }
    private var completed: Bool { tour.machine.displayedStepCompleted }

    public var body: some View {
        OnboardingShell(usesTransparentPanes: transparentPanes) {
            TourStepList(tour: tour, accent: environment.accent)
        } page: {
            TourPageColumn(tour: tour, mic: mic, modifiers: modifiers, drive: drive, environment: environment, interviewAppearance: interviewAppearance)
        }
        // Both sides are fixed: the panel takes its size from this view, and the step list alone would stretch to
        // any height the panel happened to have. The page column comes to the same height by itself.
        .frame(width: TourWindowMetrics.width(step: step), height: TourWindowMetrics.totalHeight(step: step))
        .animation(OnboardingAnimationSpec.stepChange(reduceMotion: reduceMotion).animation, value: step)
        .animation(.easeOut(duration: 0.18), value: completed)
        .opacity(appeared ? 1 : 0)
        .scaleEffect(appeared ? 1 : 0.985)
        .offset(y: appeared ? 0 : 10)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.4, dampingFraction: 0.86)) { appeared = true }
            modifiers.start()
            if step == .micCheck { startMicAfterDelay() }
        }
        .onDisappear {
            mic.stop()
            modifiers.stop()
        }
        .onChange(of: step) { _, new in
            if new == .micCheck { startMicAfterDelay() } else { mic.stop() }
            if new == .dictation { tour.enteredDictationStep() }
            if new != .helpiiDrive { drive?.cancelForLeavingStep() }
        }
        .onChange(of: mic.hasHeardSustainedLoudInput) { _, heard in
            if heard && step == .micCheck { tour.micHeardSustainedInput() }
        }
        .onChange(of: selectedMic) { _, _ in
            if step == .micCheck { mic.start(deviceID: selectedMic) }
        }
    }

    private func startMicAfterDelay() {
        Task { @MainActor in
            try? await tour.clock.sleep(seconds: TourTiming.micMonitorStartDelay)
            if step == .micCheck { mic.start(deviceID: selectedMic) }
        }
    }
}

/// The tour's step list. A step already reached can be picked to go back to it; "Skip tour" sits at the bottom until
/// the last step.
struct TourStepList: View {
    @ObservedObject var tour: OnboardingTourController
    var accent: Color

    var body: some View {
        OnboardingRail(
            items: TourRail.items(for: tour.machine), accent: accent,
            onSelect: { item in
                if let picked = TourRail.step(for: item) { tour.jump(to: picked) }
            },
            footer: {
                if tour.machine.showsSkip {
                    OnboardingGhostButton("Skip tour") { tour.skip() }
                }
            }
        )
    }
}

/// The page side of the tour window: the step on show in its fixed area, then the footer row. Its height is the
/// window's height on that step (`TourWindowMetrics.totalHeight`) whatever the step shows.
struct TourPageColumn: View {
    @ObservedObject var tour: OnboardingTourController
    @ObservedObject var mic: TutorialMicLevelMonitor
    @ObservedObject var modifiers: HelpiiModifierFlagsChangeMonitor
    var drive: OnboardingDriveDemo?
    var environment: TourPageEnvironment
    var interviewAppearance: InterviewAppearanceSource

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var continuePop: CGFloat = 1

    private var step: OnboardingTutorialStep { tour.machine.displayedStep }
    private var completed: Bool { tour.machine.displayedStepCompleted }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                TourPage(tour: tour, mic: mic, modifiers: modifiers, drive: drive, environment: environment, interviewAppearance: interviewAppearance)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .id(step)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 10)).combined(with: .scale(scale: 0.985)),
                        removal: .opacity.combined(with: .offset(y: -6))
                    ))
            }
            .frame(height: TourWindowMetrics.pageHeight(step: step), alignment: .top)
            footer.padding(.top, TourWindowMetrics.footerTop)
        }
        .padding(TourWindowMetrics.outerPadding)
        .frame(maxWidth: .infinity)
        // Continue gives a small bounce when the drawing step is done, to draw the eye to it.
        .onChange(of: completed) { _, isCompleted in
            guard isCompleted, step == .drawDemo, !reduceMotion else { return }
            withAnimation(.spring(response: 0.22, dampingFraction: 0.5)) { continuePop = 1.14 }
            Task { @MainActor in
                try? await tour.clock.sleep(seconds: 0.2)
                withAnimation(.spring(response: 0.42, dampingFraction: 0.55)) { continuePop = 1 }
            }
        }
    }

    /// Back on the left, Continue on the right. The row keeps its height on every step. The interview step hides
    /// Continue until it is done, and the last step has its own button on the page instead.
    private var footer: some View {
        let waiting = step == .helpiiInterview && tour.machine.sendOffInProgress && tour.planInFlight
        let hidden = step == .helpiiInterview && !completed
        return HStack(spacing: 0) {
            if tour.machine.previousForBack != nil {
                // Pulled left by the button's own inset, so the chevron lines up with the page's text.
                OnboardingGhostButton("Back", systemImage: "chevron.left") { tour.back() }
                    .padding(.leading, -8)
            }
            Spacer(minLength: 0)
            if step != .finale {
                OnboardingPrimaryButton("Continue", accent: environment.accent, isLoading: waiting) { tour.continuePressed() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!tour.machine.canContinue || waiting)
                    .scaleEffect(continuePop)
                    .opacity(hidden ? 0 : 1)
                    .accessibilityHidden(hidden)
            }
        }
        .frame(height: TourWindowMetrics.footerHeight)
    }
}

/// The rows of the tour's step list.
enum TourRail {
    /// The width a row of the step list has for its title at full size: the 150-point list, less 10 of padding on each
    /// side, 8 inside the row on each side, the 14-point mark and the 8-point gaps before and after the title.
    static let titleRoom: CGFloat = 84

    /// One row per step of this run, in order. Steps before the one on show are done, later ones are still to come,
    /// and a row can be picked once its step has been reached. A row's id is its step's number.
    static func items(for machine: OnboardingTutorialMachine) -> [OnboardingRailItem] {
        let current = machine.displayedStep
        return machine.railSteps.map { step in
            OnboardingRailItem(
                id: step.rawValue, title: TourCopy.railTitle(step),
                progress: step < current ? .done : (step == current ? .current : .upcoming),
                isReachable: machine.railReached(step))
        }
    }

    static func step(for item: OnboardingRailItem) -> OnboardingTutorialStep? {
        OnboardingTutorialStep(rawValue: item.id)
    }
}

/// A step's page: its header, then the framed area where the step is tried out, which takes the rest of the height.
struct TourStepLayout<Interactive: View>: View {
    var eyebrow: String?
    var title: String
    var message: String
    var info: String? = nil
    @ViewBuilder var interactive: Interactive

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            OnboardingPageHeader(eyebrow: eyebrow, title: title, message: message, info: info)
            OnboardingStage { interactive.padding(.horizontal, 16) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

public enum TourCopy {
    public static func title(_ step: OnboardingTutorialStep) -> String {
        switch step {
        case .micCheck: return "Check your microphone"
        case .speakerCheck: return "Your volume is at zero"
        case .voiceHello: return "Talk to HeyHelpii"
        case .helpiiInterview: return "About you"
        case .drawDemo: return "Ask about your screen"
        case .drawToAsk: return "Circle to ask"
        case .helpiiDrive: return "Let HeyHelpii drive"
        case .textMode: return "Type instead"
        case .emailDraft: return "Screen dictation"
        case .dictation: return "Dictate anywhere"
        case .finale: return "One more thing"
        }
    }

    /// The short name of a step in the step list. A row has `TourRail.titleRoom` points for it, and a name that needs
    /// more is drawn smaller than its neighbours, so each name shown in a run is kept short enough to fit.
    public static func railTitle(_ step: OnboardingTutorialStep) -> String {
        switch step {
        case .micCheck: return "Mic check"
        case .speakerCheck: return "Sound"
        case .voiceHello: return "Talk to me"
        case .helpiiInterview: return "About you"
        case .drawDemo: return "Watch me"
        case .drawToAsk: return "Circle to ask"
        case .helpiiDrive: return "Let me drive"
        case .textMode: return "Type instead"
        case .emailDraft: return "Screen dictation"
        case .dictation: return "Dictate"
        case .finale: return "One more"
        }
    }

    /// "Step 2 of 9": where a step sits among the steps of this run. Nil when the step is not one of them.
    public static func stepLabel(_ step: OnboardingTutorialStep, in steps: [OnboardingTutorialStep]) -> String? {
        guard let index = steps.firstIndex(of: step) else { return nil }
        return "Step \(index + 1) of \(steps.count)"
    }

    /// One short line under a step's title: what to do, and with which keys.
    public static func body(_ step: OnboardingTutorialStep, shortcuts: TourShortcuts) -> String {
        switch step {
        case .micCheck: return "Say something and watch the bars move."
        case .speakerCheck: return "Turn it up to hear HeyHelpii."
        case .voiceHello: return "Hold \(shortcuts.voiceDisplay), say hi, then let go."
        case .helpiiInterview: return "Four quick questions so HeyHelpii fits how you work."
        case .drawDemo: return "Hold \(shortcuts.voiceDisplay), ask, and watch your screen."
        case .drawToAsk: return "Hold \(shortcuts.voiceDisplay), circle something, and ask about it."
        case .helpiiDrive: return "Ask, and HeyHelpii moves the mouse. Move it to take over."
        case .textMode:
            let lead = shortcuts.textIsDoubleTap ? "Double-tap \(shortcuts.textDisplay.lowercased())" : "Press \(shortcuts.textDisplay)"
            return lead + " to type instead."
        case .emailDraft: return "HeyHelpii reads your screen and writes at your cursor."
        case .dictation: return "Hold \(shortcuts.dictationDisplay) and speak. Your words appear in any text box."
        case .finale: return "You've seen the basics. There's one more."
        }
    }

    /// The details behind a step's info button. Nil for a step that needs none.
    public static func info(_ step: OnboardingTutorialStep) -> String? {
        switch step {
        case .micCheck: return "Built-in and wired mics work best. Bluetooth mics can cut out."
        default: return nil
        }
    }

    public static func voiceLine(firstName: String?) -> String { "My name is \(firstName ?? "[your name]")" }
    public static let micLine = "Testing, testing, 1, 2, 3"
    public static let drawLine = "Show me how you'd help me"
    public static let driveLine = "Take over my computer and write a list"
    public static let dictationLine = "Hey Claude, build me a billion-dollar app, and get it all right"
    public static let circleLabel = "highlight anything, then ask"
    public static let micDefaultRow = "System Default"
    public static let micDisconnected = "Unavailable Microphone"
    public static let micDisconnectedDetail = "Disconnected"

    /// Status row words. Empty when completed.
    public static func status(voice: InterviewPageInputs.Voice, completed: Bool) -> String {
        if completed { return "" }
        switch voice {
        case .idle: return "waiting for you…"
        case .listening: return "listening…"
        case .processing: return "thinking…"
        case .responding: return "speaking…"
        }
    }
}

/// Picks the page for the step on show and draws the simpler pages itself. `emailDraft` is hidden in every run, so
/// it has no page.
struct TourPage: View {
    @ObservedObject var tour: OnboardingTourController
    @ObservedObject var mic: TutorialMicLevelMonitor
    @ObservedObject var modifiers: HelpiiModifierFlagsChangeMonitor
    var drive: OnboardingDriveDemo?
    var environment: TourPageEnvironment
    var interviewAppearance: InterviewAppearanceSource

    private var step: OnboardingTutorialStep { tour.machine.displayedStep }
    private var completed: Bool { tour.machine.displayedStepCompleted }
    private var shortcuts: TourShortcuts { tour.shortcuts }
    private var status: String { TourCopy.status(voice: tour.interview.voice, completed: completed) }
    private var eyebrow: String? { TourCopy.stepLabel(step, in: tour.machine.railSteps) }
    @AppStorage(OnboardingDefaultsKey.selectedMicrophone) private var selectedMicrophone = ""

    var body: some View {
        switch step {
        case .helpiiInterview:
            // The interview draws its own header, so it gets the whole page.
            OnboardingInterviewStepPage(tour: tour, appearance: interviewAppearance, accent: environment.accent)
        case .finale:
            finalePage
        default:
            TourStepLayout(eyebrow: eyebrow, title: TourCopy.title(step), message: TourCopy.body(step, shortcuts: shortcuts), info: TourCopy.info(step)) {
                content
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .micCheck: micPage
        case .speakerCheck: speakerPage
        case .voiceHello: voicePage
        case .drawDemo: drawPage
        case .drawToAsk: drawToAskPage
        case .helpiiDrive:
            if let drive {
                OnboardingHelpiiDriveStepContent(demo: drive, accent: environment.accent, keys: shortcuts.voiceKeys, modifiers: modifiers.state)
            }
        case .textMode: textPage
        case .dictation: dictationPage
        default: EmptyView()
        }
    }

    private func label(_ text: String, size: CGFloat, width: CGFloat? = nil, alignment: Alignment = .center) -> some View {
        Text(text)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(OnboardingStyle.secondaryText)
            .frame(width: width, alignment: alignment)
    }

    private var statusRow: some View {
        ZStack {
            Text(status)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(OnboardingStyle.secondaryText)
                .transition(.opacity)
        }
        .frame(height: 16)
    }

    private var micPage: some View {
        VStack(spacing: 16) {
            TutorialMicLevelLayerMeter(levels: mic.levels.eraseToAnyPublisher(), litColor: environment.accentCG)
                .frame(width: MicMeterGeometry.totalWidth, height: MicMeterGeometry.height)
                .accessibilityLabel("Microphone level meter")
            OnboardingSayCard(text: TourCopy.micLine, accent: environment.accent)
            Menu {
                Button { environment.onSelectMicrophone("") } label: {
                    if selectedMicrophone.isEmpty { Label(TourCopy.micDefaultRow, systemImage: "checkmark") } else { Text(TourCopy.micDefaultRow) }
                }
                ForEach(environment.microphones, id: \.id) { device in
                    Button { environment.onSelectMicrophone(device.id) } label: {
                        if selectedMicrophone == device.id { Label(device.name, systemImage: "checkmark") } else { Text(device.name) }
                    }
                }
                if environment.selectedMicrophoneMissing {
                    Button("\(TourCopy.micDisconnected) \(TourCopy.micDisconnectedDetail)") {}.disabled(true)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "mic.fill").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(OnboardingStyle.secondaryText)
                    Text(environment.microphoneName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(OnboardingStyle.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(OnboardingStyle.secondaryText)
                        .padding(.leading, 2)
                }
                .onboardingFieldBox()
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .animation(.spring(response: 0.32, dampingFraction: 0.9), value: environment.microphoneName)
        }
    }

    private var speakerPage: some View {
        VStack(spacing: 18) {
            Image(systemName: completed ? "speaker.wave.2.fill" : "speaker.slash.fill")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(completed ? environment.accent : OnboardingStyle.secondaryText)
                .frame(height: 40)
            OnboardingPrimaryButton("Set volume to 50%", systemImage: "speaker.wave.2.fill", accent: environment.accent) {
                tour.setVolumeToHalf()
            }
            .disabled(completed)
        }
        .onReceive(Timer.publish(every: TourTiming.speakerPoll, on: .main, in: .common).autoconnect()) { _ in tour.speakerTick() }
    }

    /// "Hold", the keys, then the trailing words. The two labels share a width so the keys stay centred.
    private func holdRow(trailing: String, labelSize: CGFloat, labelWidth: CGFloat, keys: Set<TutorialModifierKey>, size: TutorialKeyCap.CapSize, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            label("Hold", size: labelSize, width: labelWidth, alignment: .trailing)
            TutorialKeyCapRow(keys: keys, state: modifiers.state, accent: environment.accent, size: size)
            label(trailing, size: labelSize, width: labelWidth, alignment: .leading)
        }
    }

    private var voicePage: some View {
        VStack(spacing: 14) {
            VStack(spacing: 14) {
                holdRow(trailing: "and say", labelSize: 12.5, labelWidth: 56, keys: shortcuts.voiceKeys, size: .regular, spacing: 10)
                OnboardingSayCard(text: TourCopy.voiceLine(firstName: environment.firstName), accent: environment.accent)
            }
            statusRow
        }
    }

    private var drawPage: some View {
        VStack(spacing: 14) {
            VStack(spacing: 14) {
                TutorialStaggeredReveal(delaySeconds: 0.5) {
                    holdRow(trailing: "and say", labelSize: 12.5, labelWidth: 56, keys: shortcuts.voiceKeys, size: .regular, spacing: 10)
                }
                TutorialStaggeredReveal(delaySeconds: 0.85) {
                    OnboardingSayCard(text: TourCopy.drawLine, accent: environment.accent)
                }
            }
            statusRow
        }
    }

    private var drawToAskPage: some View {
        VStack(spacing: 12) {
            CircleAndAskIllustration(accent: environment.accent)
            HStack(spacing: 7) {
                label("Hold", size: 11.5)
                TutorialKeyCapRow(keys: shortcuts.voiceKeys, state: modifiers.state, accent: environment.accent, size: .mini, spacing: 7)
                label("and", size: 11.5)
                Image(systemName: "scribble.variable")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(environment.accent)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(OnboardingStyle.fieldFill))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(OnboardingStyle.fieldStroke, lineWidth: 1))
                label(TourCopy.circleLabel, size: 11.5).lineLimit(1).minimumScaleFactor(0.85)
            }
            ZStack {
                Text(tour.interview.voice == .idle ? "" : status)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(OnboardingStyle.secondaryText)
            }
            .frame(height: 14)
        }
    }

    private var textPage: some View {
        VStack(spacing: 14) {
            TextModeKeycaps(tour: tour, state: modifiers.state, accent: environment.accent)
            Text(shortcuts.textIsDoubleTap ? "tap it twice, quickly" : "press the combo")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(OnboardingStyle.secondaryText)
            ZStack {
                if tour.notchTextResponseInProgress || tour.interview.voice == .processing || tour.interview.voice == .responding {
                    Text("answering in the notch…").font(.system(size: 11.5, weight: .medium)).foregroundStyle(OnboardingStyle.secondaryText)
                }
            }
            .frame(height: 16)
        }
    }

    private var dictationPage: some View {
        VStack(spacing: 10) {
            DictationTerminal(tour: tour)
                .frame(maxWidth: 380)
                .padding(.bottom, 8)
            VStack(spacing: 12) {
                holdRow(trailing: "and say", labelSize: 12, labelWidth: 52, keys: shortcuts.dictationKeys, size: .compact, spacing: 8)
                OnboardingSayCard(text: TourCopy.dictationLine, accent: environment.accent)
            }
        }
    }

    private var finalePage: some View {
        TourStepLayout(eyebrow: eyebrow, title: TourCopy.title(.finale), message: TourCopy.body(.finale, shortcuts: shortcuts)) {
            VStack(spacing: 32) {
                OnboardingLogoTile(side: 88)
                    .shadow(color: environment.accent.opacity(0.55), radius: 22)
                    .shadow(color: environment.accent.opacity(0.35), radius: 40)
                if tour.finaleWaitingForPlan {
                    OnboardingPrimaryButton("One moment…", systemImage: nil, accent: environment.accent, isLoading: true) {}
                        .disabled(true)
                        .accessibilityLabel("Hang on, your Helpiis are being set up")
                } else {
                    OnboardingPrimaryButton("Show me", accent: environment.accent) { tour.continuePressed() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
    }
}

/// The text shortcut's keys at full size. When the shortcut is a double tap, they press themselves twice every few
/// seconds to show the rhythm.
struct TextModeKeycaps: View {
    @ObservedObject var tour: OnboardingTourController
    var state: TutorialModifierKeyState
    var accent: Color
    @ViewState private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TutorialKeyCapRow(keys: tour.shortcuts.textKeys, state: state, pulse: pulse, accent: accent, size: .regular, spacing: 12)
            .task {
                guard tour.shortcuts.textIsDoubleTap, !reduceMotion else { return }
                while !Task.isCancelled {
                    var elapsed = 0.0
                    for entry in TextKeycapPulse.schedule {
                        try? await tour.clock.sleep(seconds: entry.time - elapsed)
                        elapsed = entry.time
                        withAnimation(.easeOut(duration: TextKeycapPulse.ease)) { pulse = entry.pressed }
                    }
                    guard (try? await tour.clock.sleep(seconds: TextKeycapPulse.period - elapsed)) != nil else { return }
                }
            }
    }
}

/// A drawn terminal window with a real text box at its prompt, where the dictated words land. The box takes the
/// keyboard shortly after the step appears.
struct DictationTerminal: View {
    @ObservedObject var tour: OnboardingTourController
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack { MockTrafficLights(); Spacer() }
                Text("~/notes — zsh")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.white.opacity(0.07))
            .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
            HStack(alignment: .top, spacing: 6) {
                Text(">").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(.white.opacity(0.55)).padding(.top, 1)
                ZStack(alignment: .topLeading) {
                    if tour.machine.dictationText.isEmpty {
                        Text("your words land here…")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.3))
                            .padding(.top, 1)
                            .padding(.leading, 5)
                    }
                    TextEditor(text: Binding(get: { tour.machine.dictationText }, set: { tour.dictationTextChanged($0) }))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.9))
                        .scrollContentBackground(.hidden)
                        .focused($focused)
                        .frame(height: 64)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(TourPalette.hex(0x1E1E1E)))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
        .task {
            try? await tour.clock.sleep(seconds: TourTiming.dictationFocusDelay)
            focused = true
        }
    }
}
