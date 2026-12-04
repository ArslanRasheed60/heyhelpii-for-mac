import HelpiiDesign
import CursorLayers
import NotchCore
import SwiftUI

/// The compact strip, drawn on the layer path.
public struct NotchActivitySurface: View {
    public var phase: NotchActivityPhase
    public var compactGap: CGFloat?
    @ObservedObject private var model: NotchActivityModel
    private let tintOverride: NotchRGBA?
    private let external: NotchExternalSurfaces

    /// Matches `NotchPreferences`.
    public static let showAgentLabelsDefault = false
    @AppStorage("HelpiiShowAgentLabelsInActivityStrip") private var showAgentLabels = NotchActivitySurface.showAgentLabelsDefault

    public init(
        phase: NotchActivityPhase, compactGap: CGFloat? = nil, model: NotchActivityModel,
        leadingTaskTint: NotchRGBA? = nil, external: NotchExternalSurfaces = NotchExternalSurfaces()
    ) {
        self.phase = phase
        self.compactGap = compactGap
        self.model = model
        tintOverride = leadingTaskTint
        self.external = external
    }

    private var layout: NotchActivityStrip.Layout { NotchActivityStrip.layout(compactGap: compactGap) }
    private var hasBadge: Bool {
        NotchActivityStrip.hasBadge(phase: phase, runningCount: model.runningCount, runningTaskPredicateMatches: model.runningTaskPredicateMatches)
    }
    private var hidesLabel: Bool {
        NotchActivityLabels.hidesLabel(for: phase, showAgentLabels: showAgentLabels, runningTaskCount: model.runningCount)
    }

    public var body: some View {
        HStack(spacing: layout.spacing) {
            leading
            if layout.hasSpacer { Spacer(minLength: 6) }
            trailing
        }
        .padding(.horizontal, layout.horizontalPadding)
        .frame(maxWidth: layout.fillsWidth ? .infinity : nil, alignment: .leading)
        .task(id: model.runningCount > 1) { await rotationLoop() }
        .onChange(of: model.runningCount) { model.runningCountChanged() }
    }

    /// Sleep `max(0, 5 − since) + 0.002`, ends on cancellation or a count of 1 or less.
    private func rotationLoop() async {
        while !Task.isCancelled, model.runningCount > 1 {
            let elapsed = Date.timeIntervalSinceReferenceDate
            _ = model.advanceRotationIfDue(elapsed: elapsed)
            let wait = model.rotationSleep(elapsed: Date.timeIntervalSinceReferenceDate)
            try? await Task.sleep(for: .seconds(wait))
        }
    }

    // MARK: Leading

    @ViewBuilder private var leading: some View {
        switch phase {
        case .docked:
            EmptyView()
        case .agentMulti:
            HStack(spacing: 10) {
                faceAndBadge(task: currentTask).padding(.trailing, hidesLabel ? 8 : 0)
                if !hidesLabel { MultiAgentScrollingLabel(titles: model.runningTasks.map(\.title), cursor: model.rotation.cursorIndex) }
            }
        default:
            HStack(spacing: NotchActivityStrip.leadingSpacing(hasBadge: hasBadge, phase: phase)) {
                if hasBadge { faceAndBadge(task: currentTask).padding(.trailing, hidesLabel ? 8 : 0) }
                if !hidesLabel { label }
            }
        }
    }

    private var currentTask: NotchLeadingTask? {
        guard !model.runningTasks.isEmpty else { return nil }
        if case .agentMulti = phase { return model.runningTasks[model.leadingTaskIndex] }
        return model.runningTasks[0]
    }

    private func faceAndBadge(task: NotchLeadingTask?) -> some View {
        HStack(spacing: 10) {
            if let task {
                external.agentFace(task).frame(width: NotchActivityStrip.faceBadgeSize, height: NotchActivityStrip.faceBadgeSize)
            }
        }
    }

    @ViewBuilder private var label: some View {
        let text = Text(NotchActivityLabels.label(for: phase, isAlwaysOnVoiceModeEnabled: model.isAlwaysOnVoiceModeEnabled))
            .font(.system(size: NotchActivityStrip.labelFontSize, weight: .semibold))
            .foregroundStyle(Tokens.Colors.textPrimary)
            .monospacedDigit()
        if hasBadge {
            text.lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: NotchActivityStrip.labelMaxWidthWithBadge, alignment: .leading)
        } else {
            text.fixedSize()
        }
    }

    // MARK: Trailing

    private var trailingSpec: NotchActivityStrip.Trailing {
        NotchActivityStrip.trailing(for: phase, leadingTaskColor: tintOverride, cursorColorChoice: model.overlayCursorColorChoice)
    }

    @ViewBuilder private var trailing: some View {
        let spec = trailingSpec
        NotchActivityIndicatorView(kind: spec.kind, tint: spec.tint, audioLevel: spec.usesAudioModel ? model.audioLevel : nil)
            .frame(width: spec.kind.intrinsicSize.width, height: spec.kind.intrinsicSize.height)
    }
}

struct MultiAgentScrollingLabel: View {
    var titles: [String]
    var cursor: Int

    var body: some View {
        Text(NotchActivityStrip.multiAgentLabel(titles: titles, cursor: cursor))
            .font(.system(size: NotchActivityStrip.labelFontSize, weight: .semibold))
            .foregroundStyle(Tokens.Colors.textPrimary)
            .monospacedDigit()
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: NotchActivityStrip.labelMaxWidthWithBadge, alignment: .leading)
            .id(titles.isEmpty ? 0 : cursor % titles.count)
            .transition(.asymmetric(
                insertion: .move(edge: .bottom).combined(with: .opacity),
                removal: .move(edge: .top).combined(with: .opacity)
            ))
            .frame(height: 14)
            .clipped()
    }
}

public struct NotchRestingMarkSurface: View {
    @ObservedObject private var model: NotchActivityModel
    public init(model: NotchActivityModel) { self.model = model }

    public var body: some View {
        HStack(spacing: 8) {
            Text(NotchRestingMark.label(workingCount: model.workingCount))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Tokens.Colors.textPrimary)
                .monospacedDigit()
            Spacer(minLength: 6)
            HelpiiComputerMark(isWorking: model.workingCount > 0, attentionSymbol: model.alertPhase.attentionSymbol)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(NotchRestingMark.accessibilityLabel(workingCount: model.workingCount))
    }
}

public struct HelpiiComputerMark: View {
    public var lineColor: Color
    public var isWorking: Bool
    public var attentionSymbol: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(lineColor: Color = .white, isWorking: Bool, attentionSymbol: String?) {
        self.lineColor = lineColor
        self.isWorking = isWorking
        self.attentionSymbol = attentionSymbol
    }

    private static let size = NotchRestingMark.markSize
    static let alertColor = Color(.sRGB, red: 0.85, green: 0.33, blue: 0.24)

    public var body: some View {
        ZStack {
            if let attentionSymbol {
                // A steady glyph plus a coloured copy fading 0 to 1 and back.
                ZStack {
                    glyph(attentionSymbol).foregroundStyle(lineColor)
                    RenderServerLoop(size: Self.size, tracks: [NotchMotionConsumers.computerMarkAttention], isStatic: reduceMotion) {
                        glyph(attentionSymbol)
                            .foregroundStyle(Self.alertColor)
                            .shadow(color: Self.alertColor.opacity(0.9), radius: 3)
                    }
                    .allowsHitTesting(false)
                }
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            } else {
                HelpiiBrandMarkLayerView(markWidth: 24, strokeColor: lineColor, isStatic: reduceMotion, isWorking: isWorking, strokeWeight: 1.25)
                    .frame(width: Self.size.width, height: Self.size.height)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .animation(.spring(response: 0.32, dampingFraction: 0.7), value: attentionSymbol)
        .accessibilityHidden(true)
    }

    private func glyph(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .bold))
            .frame(width: Self.size.width, height: Self.size.height)
    }
}

/// `NotchAgentSurface`, layer path.
public struct NotchAgentSurface: View {
    @ObservedObject private var model: NotchActivityModel
    private let tint: NotchRGBA?
    private let external: NotchExternalSurfaces

    public init(model: NotchActivityModel, leadingTaskTint: NotchRGBA?, external: NotchExternalSurfaces) {
        self.model = model
        tint = leadingTaskTint
        self.external = external
    }

    public var body: some View {
        HStack(spacing: 10) {
            if let task = model.runningTasks.first {
                external.agentFace(task).frame(width: NotchActivityStrip.faceBadgeSize, height: NotchActivityStrip.faceBadgeSize)
            }
            Spacer()
            NotchActivityIndicatorView(kind: .agentDots, tint: tint ?? NotchActivityStrip.thinkingTint)
                .frame(width: 23, height: 18)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
