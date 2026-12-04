import AppKit
import HelpiiDesign
import NotchCore
import NotchUI
import PortraitsKit
import SwiftUI

/// With a paper today (`MorningCardCopy.paperHeadline`) it offers the paper; otherwise today's ideas. Both: the faces
/// at 0.62 on the left, the text column, `padding(.top, top + 6)`, `padding(.bottom, 12)`, top-aligned in the whole
/// space, no side padding.
struct NotchMorningSuggestionsSurface: View {
    let card: NotchMorningCard?
    let top: CGFloat
    /// The stored look of a sender; nil draws the roster's default for it.
    let appearance: (String) -> HelpiiPortraitAppearance
    let primary: () -> Void
    let secondary: () -> Void

    private var paper: (headline: String, line: String?)? {
        MorningCardCopy.paperHeadline(hasPaperToday: card?.hasPaperToday ?? false, headline: card?.headline, line: card?.headlineLine)
    }

    var body: some View {
        Group {
            if let paper {
                HStack(alignment: .center, spacing: 16) {
                    constellation
                    paperColumn(paper)
                }
            } else {
                HStack(alignment: .center, spacing: 14) {
                    constellation
                    suggestionsColumn
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.top, top + 6)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// Happy faces, scaled 0.62 in a 161.2 by 59 frame.
    private var constellation: some View {
        MorningHelpiiConstellationView(mood: .happy, senders: card?.faces ?? [], appearance: appearance)
            .scaleEffect(MorningHelpiiConstellation.surfaceScale, anchor: .center)
            .frame(width: MorningHelpiiConstellation.surfaceFrame.width, height: MorningHelpiiConstellation.surfaceFrame.height, alignment: .center)
    }

    /// Eyebrow 10 semibold tracked 0.8, headline 15 semibold in up to two lines, the optional line 12 in one, then Read
    /// it (blue, `newspaper.fill`) and Not now (outline) 10 below.
    private func paperColumn(_ paper: (headline: String, line: String?)) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(MorningCardCopy.eyebrow(date: Date()))
                .font(.system(size: 10, weight: .semibold)).tracking(0.8)
                .foregroundStyle(DS.Colors.textSecondary)
                .padding(.bottom, 4)
            Text(paper.headline)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 3)
            if let line = paper.line {
                Text(line).font(.system(size: 12)).foregroundStyle(DS.Colors.textSecondary).lineLimit(1).truncationMode(.tail)
            }
            HStack(alignment: .center, spacing: 8) {
                HelpiiGelButton(MorningCardCopy.readIt, systemImageName: "newspaper.fill", appearance: .primaryBlue, cornerRadius: 100, action: primary)
                    .accessibilityHint(MorningCardCopy.readItHint)
                HelpiiGelButton(MorningCardCopy.notNow, appearance: .secondaryOutline, cornerRadius: 100, action: secondary)
                    .accessibilityHint(MorningCardCopy.closesHint)
            }
            .padding(.top, 10)
        }
        .frame(width: 320, alignment: .leading)
    }

    /// The count line 14 semibold (one line, scale 0.85), the pick line 11, then Dismiss (outline) and Show me (blue,
    /// `lightbulb.fill`).
    private var suggestionsColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(card?.title ?? "")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.85)
                .padding(.bottom, 2)
            Text(MorningCardCopy.suggestionsSubtitle)
                .font(.system(size: 11))
                .foregroundStyle(DS.Colors.textSecondary)
                .lineLimit(1)
                .padding(.bottom, 7)
            HStack(spacing: 8) {
                HelpiiGelButton(MorningCardCopy.dismiss, appearance: .secondaryOutline, cornerRadius: 100, action: secondary)
                    .accessibilityHint(MorningCardCopy.closesHint)
                HelpiiGelButton(MorningCardCopy.showMe, systemImageName: "lightbulb.fill", appearance: .primaryBlue, cornerRadius: 100, action: primary)
                    .accessibilityHint(MorningCardCopy.showMeHint)
            }
        }
        .frame(width: 250, alignment: .leading)
    }
}

/// `MorningHelpiiConstellation`: the three faces, the pointer read over their 260 by 94 space, and the one greeting
/// played while no pointer is there.
struct MorningHelpiiConstellationView: View {
    var mood: AgentCloudFaceMood
    var senders: [String]
    var appearance: (String) -> HelpiiPortraitAppearance

    @ViewState private var pointerLocation: CGPoint?
    @ViewState private var greetingBeat: MorningHelpiiGreetingBeat?
    @ViewState private var hasStartedGreeting = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.homeSpaceAmbientMotionFrozen) private var ambientMotionFrozen

    private var isStill: Bool { systemReduceMotion || ambientMotionFrozen }

    /// The sender's look, else the face's classic cloud.
    private func look(_ character: MorningHelpiiCharacter) -> HelpiiPortraitAppearance {
        if let sender = MorningHelpiiConstellation.sender(for: character, senders: senders) { return appearance(sender) }
        return PortraitRoster.classicDefaults[MorningHelpiiConstellation.classicColorIndex(for: character)]
    }

    /// Only with no pointer, motion allowed and a beat set.
    private func eyes(_ character: MorningHelpiiCharacter) -> HelpiiEyeAnimationOverride? {
        guard pointerLocation == nil, !isStill,
            let override = MorningHelpiiConstellation.eyeOverride(beat: greetingBeat, character: character)
        else { return nil }
        return HelpiiEyeAnimationOverride(gazeTargetNormalized: override.gaze, isBlinking: override.isBlinking)
    }

    var body: some View {
        ZStack(alignment: .center) {
            ForEach(MorningHelpiiConstellation.faces, id: \.character) { face in
                MorningFloatingHelpii(
                    appearance: look(face.character), size: face.size, tilt: face.tilt, mood: mood, delay: face.delay, duration: face.duration,
                    pointerGazeTarget: MorningHelpiiConstellation.gazeTarget(pointer: pointerLocation, face: face),
                    eyeAnimationOverride: eyes(face.character)
                )
                .offset(face.offset)
            }
        }
        .frame(width: MorningHelpiiConstellation.canvas.width, height: MorningHelpiiConstellation.canvas.height)
        .contentShape(Rectangle())
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active(let point): pointerLocation = point
            case .ended: pointerLocation = nil
            }
        }
        .accessibilityHidden(true)
        .task(id: pointerLocation != nil || isStill) { await greet() }
    }

    /// One pass of the script, each beat held for its time within ±10 %; a pointer arriving cancels it and it does not replay.
    private func greet() async {
        guard MorningHelpiiConstellation.startsGreeting(hasPointer: pointerLocation != nil, isStill: isStill, hasStarted: hasStartedGreeting) else { return }
        hasStartedGreeting = true
        defer { greetingBeat = nil }
        do {
            try await Task.sleep(nanoseconds: UInt64(MorningHelpiiConstellation.greetingLeadIn * 1_000_000_000))
            for step in MorningHelpiiConstellation.greetingScript {
                try Task.checkCancellation()
                greetingBeat = step.beat
                let seconds = step.seconds * Double.random(in: MorningHelpiiConstellation.greetingJitter)
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
        } catch {}
    }
}

/// `MorningFloatingHelpii`: the face alone at 0.9 of its size in a `size` by `0.74·size` frame with a glow of its dark
/// hair colour, turned by its tilt (+1° while moving) and lifted 1.5, floating in the render server (1° and 1.5 pt at
/// twice its duration), arriving from 0.84 scale, 14 above and clear on its delay.
struct MorningFloatingHelpii: View {
    var appearance: HelpiiPortraitAppearance
    var size: CGFloat
    var tilt: Double
    var mood: AgentCloudFaceMood
    var delay: Double
    var duration: Double
    var pointerGazeTarget: CGPoint?
    var eyeAnimationOverride: HelpiiEyeAnimationOverride?

    @ViewState private var hasArrived = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.homeSpaceAmbientMotionFrozen) private var ambientMotionFrozen

    private var isStill: Bool { systemReduceMotion || ambientMotionFrozen }
    private var height: CGFloat { size * MorningHelpiiConstellation.heightFactor }

    private var portrait: some View {
        let glow = PortraitPalette.darkHair(appearance.hairColor)
        return HelpiiCharacterPortrait(
            seed: "morning-invitation", size: size * MorningHelpiiConstellation.portraitSizeFactor, mood: mood, expressionOverride: nil,
            tracksPointerGaze: true, framing: .faceOnly, pointerGazeTargetNormalized: pointerGazeTarget, eyeAnimationOverride: eyeAnimationOverride,
            blinksOnPointerEntry: false, showsAvatarBackground: false, appearanceOverride: appearance
        )
        .frame(width: size, height: height)
        .compositingGroup()
        .shadow(
            color: Color(red: glow.red, green: glow.green, blue: glow.blue, opacity: glow.alpha).opacity(MorningHelpiiConstellation.shadowOpacity),
            radius: size * MorningHelpiiConstellation.shadowRadiusFactor, x: 0, y: 0)
    }

    var body: some View {
        let arrived = hasArrived || isStill
        let margin = MorningHelpiiConstellation.loopMargin
        RenderServerLoop(
            size: CGSize(width: size + margin, height: height + margin), tracks: NotchMotionConsumers.morningFloating(duration: duration), isStatic: isStill
        ) {
            portrait
                .rotationEffect(.degrees(tilt + (isStill ? 0 : MorningHelpiiConstellation.restingExtraTiltDegrees)), anchor: .center)
                .offset(x: 0, y: isStill ? 0 : MorningHelpiiConstellation.restingLift)
        }
        .frame(width: size, height: height)
        .scaleEffect(arrived ? 1 : MorningHelpiiConstellation.arrivalScale, anchor: .center)
        .offset(x: 0, y: arrived ? 0 : MorningHelpiiConstellation.arrivalLift)
        .opacity(arrived ? 1 : 0)
        .animation(
            isStill
                ? nil
                : .timingCurve(
                    MorningHelpiiConstellation.arrivalCurve.0, MorningHelpiiConstellation.arrivalCurve.1, MorningHelpiiConstellation.arrivalCurve.2,
                    MorningHelpiiConstellation.arrivalCurve.3, duration: MorningHelpiiConstellation.arrivalSeconds
                ).delay(delay),
            value: hasArrived
        )
        .onAppear { hasArrived = true }
    }
}
