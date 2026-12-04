import NotchCore
import SwiftUI

/// What the voice pill reads from the presenter: its phase, whether the agent peek is showing, and whether the job deck's
/// arc is holding the notch open. The app mirrors it after every presenter change, so both pills follow one source.
@MainActor
public final class NotchVoicePillFeed: ObservableObject {
    @Published public private(set) var phase: NotchActivityPhase?
    @Published public private(set) var isAgentPeek = false
    @Published public private(set) var isHeldOpenByArc = false

    public init() {}

    public func update(phase: NotchActivityPhase?, isAgentPeek: Bool, isHeldOpenByArc: Bool) {
        if self.phase != phase { self.phase = phase }
        if self.isAgentPeek != isAgentPeek { self.isAgentPeek = isAgentPeek }
        if self.isHeldOpenByArc != isHeldOpenByArc { self.isHeldOpenByArc = isHeldOpenByArc }
    }
}

/// One view, two places: `.notch` under the hardware notch inside the peek, and `.arc` at the top of the job deck's
/// panel while the deck's arc is what holds the notch open.
public struct NotchVoicePill: View {
    public enum Placement: Sendable, Equatable { case notch, arc }

    /// `frame(height:)` of the strip before scaling.
    public static let height: CGFloat = 24
    public static let strokeOpacity: Double = 0.14
    public static let strokeWidth: CGFloat = 1
    public static let scale: CGFloat = 0.86
    /// The frame the scaled pill keeps, 24 × 0.86.
    public static let scaledHeight: CGFloat = 20.64
    public static let shadowOpacity: Double = 0.45
    public static let shadowRadius: CGFloat = 10
    public static let shadowY: CGFloat = 3
    /// The insertion's scale when motion is allowed.
    public static let transitionScale: CGFloat = 0.8
    public static let springResponse: Double = 0.32
    public static let springDamping: Double = 0.82
    public static let reducedMotionFade: Double = 0.15

    /// The phase this placement shows: the presenter's voice pill phase, only during the agent peek, and only in the place
    /// that matches who holds the notch: the arc's copy while the deck holds it, the notch's copy otherwise.
    public static func visiblePhase(phase: NotchActivityPhase?, isAgentPeek: Bool, placement: Placement, isHeldOpenByArc: Bool) -> NotchActivityPhase? {
        guard isAgentPeek, (placement == .arc) == isHeldOpenByArc else { return nil }
        return phase
    }

    private let placement: Placement
    @ObservedObject private var feed: NotchVoicePillFeed
    @ObservedObject private var model: NotchActivityModel
    private let leadingTaskTint: NotchRGBA?
    private let external: NotchExternalSurfaces
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        placement: Placement, feed: NotchVoicePillFeed, model: NotchActivityModel, leadingTaskTint: NotchRGBA? = nil,
        external: NotchExternalSurfaces = NotchExternalSurfaces()
    ) {
        self.placement = placement
        self.feed = feed
        self.model = model
        self.leadingTaskTint = leadingTaskTint
        self.external = external
    }

    private var visiblePhase: NotchActivityPhase? {
        Self.visiblePhase(phase: feed.phase, isAgentPeek: feed.isAgentPeek, placement: placement, isHeldOpenByArc: feed.isHeldOpenByArc)
    }

    public var body: some View {
        ZStack {
            if let phase = visiblePhase {
                NotchVoicePillChrome {
                    NotchActivitySurface(
                        phase: phase, compactGap: NotchActivityStrip.voicePillCompactGap, model: model, leadingTaskTint: leadingTaskTint,
                        external: external)
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: Self.transitionScale, anchor: .top)))
            }
        }
        .animation(
            reduceMotion ? .easeOut(duration: Self.reducedMotionFade) : .spring(response: Self.springResponse, dampingFraction: Self.springDamping),
            value: visiblePhase)
        .allowsHitTesting(false)
    }
}

/// The pill's capsule around any content, kept apart so a picture can be drawn without a live presenter.
public struct NotchVoicePillChrome<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .fixedSize()
            .frame(height: NotchVoicePill.height)
            .background(Capsule(style: .continuous).fill(Color.black))
            .overlay(Capsule(style: .continuous).stroke(Color.white.opacity(NotchVoicePill.strokeOpacity), lineWidth: NotchVoicePill.strokeWidth))
            .clipShape(Capsule(style: .continuous))
            .scaleEffect(NotchVoicePill.scale, anchor: .top)
            .frame(height: NotchVoicePill.scaledHeight, alignment: .top)
            .shadow(color: Color.black.opacity(NotchVoicePill.shadowOpacity), radius: NotchVoicePill.shadowRadius, x: 0, y: NotchVoicePill.shadowY)
    }
}
