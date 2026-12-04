import AppKit
import SwiftUI

/// Voice state of the onboarding interview stage.
public enum StageVoiceState: Int, CaseIterable, Sendable, Hashable {
    case preparing, idle, listening, thinking, speaking

    public var expression: HelpiiPortraitExpression {
        switch self {
        case .preparing: return .curious
        case .idle: return .happy
        case .listening: return .listening
        case .thinking: return .thinking
        case .speaking: return .excited
        }
    }

    public var stageScale: CGFloat {
        switch self {
        case .preparing, .idle: return 1
        case .listening: return 1.06
        case .thinking: return 0.97
        case .speaking: return 1.03
        }
    }

    public var stageOffset: CGFloat {
        switch self {
        case .preparing, .idle: return 0
        case .listening: return -6
        case .thinking: return 3
        case .speaking: return -3
        }
    }
}

/// The reactive character of the onboarding interview. Its look comes from the user's cursor colour.
public struct OnboardingInterviewCharacter: View {
    public var appearance: HelpiiPortraitAppearance?
    public var voiceState: StageVoiceState
    public var greetingReactionID: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.homeSpaceAmbientMotionFrozen) private var ambientMotionFrozen
    @Environment(\.homeSpaceCoreAnimationAmbientLife) private var coreAnimationAmbientLife

    public init(appearance: HelpiiPortraitAppearance?, voiceState: StageVoiceState, greetingReactionID: Int) {
        self.appearance = appearance
        self.voiceState = voiceState
        self.greetingReactionID = greetingReactionID
    }

    public static func width(for appearance: HelpiiPortraitAppearance) -> CGFloat {
        appearance.isCloud ? 195 * 0.9 : 195
    }

    public var body: some View {
        if let appearance {
            let width = Self.width(for: appearance)
            HelpiiInteractivePortrait(
                expression: voiceState.expression,
                reaction: .wave,
                motionEnabled: true,
                reactionID: greetingReactionID,
                framing: .faceOnly,
                animatesWhileIdle: !ambientMotionFrozen || coreAnimationAmbientLife,
                tracksPointer: true,
                handlesClicks: true,
                gazeTarget: nil,
                blinkOverride: nil,
                blinksOnPointerEntry: true,
                showsAvatarBackground: false,
                appearance: appearance
            )
            .compositingGroup()
            .shadow(color: Color(cgColor: appearance.bodyColor.cgColor).opacity(0.55), radius: width * 0.08, x: 0, y: 0)
            .accessibilityLabel("HeyHelpii")
            .frame(width: width, height: width)
            .scaleEffect(reduceMotion ? 1 : voiceState.stageScale)
            .offset(y: reduceMotion ? 0 : voiceState.stageOffset)
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 1), value: voiceState)
        }
    }
}

/// Two painted hands over the ledge of the interview stage.
public struct OnboardingInterviewHands: View {
    public var appearance: HelpiiPortraitAppearance

    public init(appearance: HelpiiPortraitAppearance) {
        self.appearance = appearance
    }

    public var body: some View {
        HStack(spacing: 56) {
            hand(degrees: -8)
            hand(degrees: 8)
        }
        .allowsHitTesting(false)
        .offset(y: -42)
    }

    private func hand(degrees: Double) -> some View {
        HelpiiCharacterLedgeHand(appearance: appearance)
            .frame(width: 28, height: 22)
            .rotationEffect(.degrees(degrees))
    }
}

/// One hand of the character. Paint follows the character's pack.
public struct HelpiiCharacterLedgeHand: View {
    public var appearance: HelpiiPortraitAppearance
    public var outlineWidth: CGFloat

    /// Default from the interview call site.
    public init(appearance: HelpiiPortraitAppearance, outlineWidth: CGFloat = 1.5) {
        self.appearance = appearance
        self.outlineWidth = outlineWidth
    }

    private var ink: Color { Color(cgColor: PortraitPalette.ink.cgColor) }

    public var body: some View {
        Group {
            switch appearance.pack {
            case .classicClouds:
                HelpiiCloudLedgeHandShape()
                    .fill(Color(cgColor: appearance.bodyColor.cgColor))
                    .overlay {
                        if let mesh = ClassicMeshImage.image(for: appearance) {
                            Image(decorative: mesh, scale: 1)
                                .resizable()
                                .clipShape(HelpiiCloudLedgeHandShape())
                        }
                    }
                    .overlay {
                        HelpiiCloudLedgeHandShape().strokeBorder(ink, lineWidth: outlineWidth * 0.8)
                    }
            case .cloudClub:
                HelpiiCloudLedgeHandShape()
                    .fill(LinearGradient(
                        stops: zip(PortraitPalette.cloudClubGradientStops, [0.0, 0.5, 1.0]).map { tint, location in
                            Gradient.Stop(
                                color: Color(cgColor: PortraitPalette.cloudClubTint(appearance.hairColor, toward: tint).cgColor),
                                location: location
                            )
                        },
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    .overlay {
                        HelpiiCloudLedgeHandShape().strokeBorder(ink, lineWidth: outlineWidth * 0.8)
                    }
            default:
                Capsule()
                    .fill(Color(cgColor: appearance.skinPaint.cgColor))
                    .overlay { Capsule().strokeBorder(ink, lineWidth: outlineWidth) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Hand outline, insettable for `strokeBorder`.
public struct HelpiiCloudLedgeHandShape: InsettableShape {
    public var insetAmount: CGFloat

    public init(insetAmount: CGFloat = 0) {
        self.insetAmount = insetAmount
    }

    public func path(in rect: CGRect) -> Path {
        Path(PortraitFaceGeometry.ledgeHandPath(in: rect.insetBy(dx: insetAmount, dy: insetAmount)))
    }

    public func inset(by amount: CGFloat) -> HelpiiCloudLedgeHandShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}
