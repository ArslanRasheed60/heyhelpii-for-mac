import SwiftUI

private struct HomeSpaceAmbientMotionFrozenKey: EnvironmentKey {
    static let defaultValue = false
}

private struct HomeSpaceCoreAnimationAmbientLifeKey: EnvironmentKey {
    // False keeps idle life off only while motion is frozen.
    static let defaultValue = false
}

private struct HelpiiPortraitRosterKey: EnvironmentKey {
    static let defaultValue: any HelpiiPortraitRosterProviding = EmptyPortraitRoster()
}

public extension EnvironmentValues {
    /// Freezes ambient motion in the Home window (`HomeSpaceAmbientMotionFrozenKey`, default false).
    var homeSpaceAmbientMotionFrozen: Bool {
        get { self[HomeSpaceAmbientMotionFrozenKey.self] }
        set { self[HomeSpaceAmbientMotionFrozenKey.self] = newValue }
    }

    /// Keeps Core Animation idle life running while ambient motion is frozen (`HomeSpaceCoreAnimationAmbientLifeKey`).
    var homeSpaceCoreAnimationAmbientLife: Bool {
        get { self[HomeSpaceCoreAnimationAmbientLifeKey.self] }
        set { self[HomeSpaceCoreAnimationAmbientLifeKey.self] = newValue }
    }

    /// Where portraits look up a stored appearance for an agent.
    var helpiiPortraitRoster: any HelpiiPortraitRosterProviding {
        get { self[HelpiiPortraitRosterKey.self] }
        set { self[HelpiiPortraitRosterKey.self] = newValue }
    }
}

/// Idle life for a surface of this size. Below 64 points portraits stay still.
public func portraitAnimatesWhileIdle(size: CGFloat, ambientMotionFrozen: Bool, coreAnimationAmbientLife: Bool) -> Bool {
    size >= 64 && (!ambientMotionFrozen || coreAnimationAmbientLife)
}

/// A portrait for an agent or seed.
public struct HelpiiCharacterPortrait: View {
    public var seed: String
    public var size: CGFloat
    public var mood: AgentCloudFaceMood
    public var expressionOverride: CloudFaceExpression?
    public var tracksPointerGaze: Bool
    public var framing: HelpiiPortraitFraming
    public var pointerGazeTargetNormalized: CGPoint?
    public var eyeAnimationOverride: HelpiiEyeAnimationOverride?
    public var blinksOnPointerEntry: Bool
    public var showsAvatarBackground: Bool
    public var appearanceOverride: HelpiiPortraitAppearance?

    @Environment(\.homeSpaceAmbientMotionFrozen) private var ambientMotionFrozen
    @Environment(\.homeSpaceCoreAnimationAmbientLife) private var coreAnimationAmbientLife
    @Environment(\.helpiiPortraitRoster) private var roster

    public init(
        seed: String,
        size: CGFloat,
        mood: AgentCloudFaceMood,
        expressionOverride: CloudFaceExpression? = nil,
        tracksPointerGaze: Bool = true,
        framing: HelpiiPortraitFraming = .faceOnly,
        pointerGazeTargetNormalized: CGPoint? = nil,
        eyeAnimationOverride: HelpiiEyeAnimationOverride? = nil,
        blinksOnPointerEntry: Bool = true,
        showsAvatarBackground: Bool = true,
        appearanceOverride: HelpiiPortraitAppearance? = nil
    ) {
        self.seed = seed
        self.size = size
        self.mood = mood
        self.expressionOverride = expressionOverride
        self.tracksPointerGaze = tracksPointerGaze
        self.framing = framing
        self.pointerGazeTargetNormalized = pointerGazeTargetNormalized
        self.eyeAnimationOverride = eyeAnimationOverride
        self.blinksOnPointerEntry = blinksOnPointerEntry
        self.showsAvatarBackground = showsAvatarBackground
        self.appearanceOverride = appearanceOverride
    }

    public var body: some View {
        HelpiiInteractivePortrait(
            expression: expressionOverride?.rigExpression ?? mood.expression,
            motionEnabled: true,
            reactionID: 0,
            framing: framing,
            animatesWhileIdle: portraitAnimatesWhileIdle(
                size: size,
                ambientMotionFrozen: ambientMotionFrozen,
                coreAnimationAmbientLife: coreAnimationAmbientLife
            ),
            tracksPointer: tracksPointerGaze,
            handlesClicks: false,
            gazeTarget: pointerGazeTargetNormalized ?? eyeAnimationOverride?.gazeTargetNormalized,
            blinkOverride: eyeAnimationOverride?.isBlinking,
            blinksOnPointerEntry: blinksOnPointerEntry,
            showsAvatarBackground: showsAvatarBackground,
            appearance: appearanceOverride ?? PortraitRoster.appearance(forSlug: seed, in: roster)
        )
        .frame(width: size, height: size)
        .accessibilityLabel("Helpii")
    }
}

/// The picture avatar wins only when the user never picked a look.
public struct HelpiiAgentIconView: View {
    public var agentKey: String
    public var title: String
    public var description: String?
    public var size: CGFloat
    public var mood: AgentCloudFaceMood
    public var expressionOverride: CloudFaceExpression?
    public var tracksPointerGaze: Bool
    public var pictureAvatarDiameter: CGFloat?
    public var allowsPictureAvatar: Bool
    public var portraitFraming: HelpiiPortraitFraming

    @Environment(\.helpiiPortraitRoster) private var roster
    @Environment(\.helpiiAvatarImageProvider) private var avatarImages

    public init(
        agentKey: String,
        title: String,
        description: String? = nil,
        size: CGFloat,
        mood: AgentCloudFaceMood = .happy,
        expressionOverride: CloudFaceExpression? = nil,
        tracksPointerGaze: Bool = false,
        pictureAvatarDiameter: CGFloat? = nil,
        allowsPictureAvatar: Bool = false,
        portraitFraming: HelpiiPortraitFraming = .faceOnly
    ) {
        self.agentKey = agentKey
        self.title = title
        self.description = description
        self.size = size
        self.mood = mood
        self.expressionOverride = expressionOverride
        self.tracksPointerGaze = tracksPointerGaze
        self.pictureAvatarDiameter = pictureAvatarDiameter
        self.allowsPictureAvatar = allowsPictureAvatar
        self.portraitFraming = portraitFraming
    }

    public var body: some View {
        if allowsPictureAvatar,
           !PortraitRoster.hasStoredAppearance(forSlug: agentKey, in: roster),
           let image = avatarImages.image(forSlug: agentKey) {
            HelpiiAvatarImageView(image: image, diameter: pictureAvatarDiameter ?? size)
                .frame(width: size, height: size)
        } else {
            HelpiiCharacterPortrait(
                seed: agentKey,
                size: size,
                mood: mood,
                expressionOverride: expressionOverride,
                tracksPointerGaze: tracksPointerGaze,
                framing: portraitFraming
            )
            .accessibilityLabel(title)
        }
    }
}

/// Home window cloud face. The non-legacy branch is the only one any caller was found to take.
public struct HomeSpaceCloudFaceView: View {
    public var seedString: String
    public var mood: AgentCloudFaceMood
    public var faceSize: CGFloat
    public var expressionOverride: CloudFaceExpression?
    public var pointerGazeTargetNormalized: CGPoint?
    public var eyeAnimationOverride: HelpiiEyeAnimationOverride?
    public var blinksOnPointerEntry: Bool
    public var showsAvatarBackground: Bool

    public init(
        seedString: String,
        mood: AgentCloudFaceMood,
        faceSize: CGFloat,
        expressionOverride: CloudFaceExpression? = nil,
        pointerGazeTargetNormalized: CGPoint? = nil,
        eyeAnimationOverride: HelpiiEyeAnimationOverride? = nil,
        blinksOnPointerEntry: Bool = true,
        showsAvatarBackground: Bool = true
    ) {
        self.seedString = seedString
        self.mood = mood
        self.faceSize = faceSize
        self.expressionOverride = expressionOverride
        self.pointerGazeTargetNormalized = pointerGazeTargetNormalized
        self.eyeAnimationOverride = eyeAnimationOverride
        self.blinksOnPointerEntry = blinksOnPointerEntry
        self.showsAvatarBackground = showsAvatarBackground
    }

    public var body: some View {
        HelpiiCharacterPortrait(
            seed: seedString,
            size: faceSize * 0.9,
            mood: mood,
            expressionOverride: expressionOverride,
            pointerGazeTargetNormalized: pointerGazeTargetNormalized,
            eyeAnimationOverride: eyeAnimationOverride,
            blinksOnPointerEntry: blinksOnPointerEntry,
            showsAvatarBackground: showsAvatarBackground
        )
        .frame(width: faceSize, height: faceSize * 0.74)
    }
}
