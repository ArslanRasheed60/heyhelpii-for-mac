import HelpiiDesign
import SwiftUI

/// Published state behind the indicator chip.
@MainActor
final class HandoffIndicatorChipModel: ObservableObject {
    @Published var appName = ""
    @Published var isPulsing = false
    var onDetach: (@MainActor () -> Void)?
}

/// `Handoff → <app>` beside the attached field.
struct HandoffIndicatorChipView: View {
    @ObservedObject var model: HandoffIndicatorChipModel
    var theme: HandoffTheme
    @TakeoverViewState private var isHoveringDetach = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "triangle.fill")
                .font(.system(size: 10, weight: .bold))
                .rotationEffect(.degrees(35))
                .foregroundColor(theme.pointerColor)
                .shadow(color: theme.pointerColor, radius: model.isPulsing ? 10 : 4)
                .scaleEffect(model.isPulsing ? 1.25 : 1)
                .animation(.spring(response: 0.3, dampingFraction: 0.55), value: model.isPulsing)
            Text(HandoffCopy.indicator(appName: model.appName))
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundColor(theme.textColor)
            Button {
                model.onDetach?()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(theme.textColor)
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(Color.white.opacity(isHoveringDetach ? 0.14 : 0.06)))
            }
            .buttonStyle(.plain)
            .onHover { isHoveringDetach = $0 }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 14).fill(theme.chipFill.opacity(0.92)))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(theme.chipStroke.opacity(0.35), lineWidth: model.isPulsing ? 1.2 : 0.6)
        )
        .shadow(color: .black.opacity(0.35), radius: 10, x: 0, y: 6)
    }
}

/// The three choices after a drag.
struct HandoffPostDragActionBarView: View {
    var hideQueueOnly: Bool
    var theme: HandoffTheme
    var onAction: @MainActor (HandoffPostDragAction) -> Void
    var onCancel: @MainActor () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if !hideQueueOnly {
                HandoffPostDragActionButton(
                    systemImage: "tray.and.arrow.down", title: HandoffCopy.dontSendYet, isPrimary: false, theme: theme
                ) { onAction(.queueOnly) }
            }
            HandoffPostDragActionButton(systemImage: "text.bubble", title: HandoffCopy.sendWithText, isPrimary: false, theme: theme) {
                onAction(.text)
            }
            HandoffPostDragActionButton(systemImage: "mic.fill", title: HandoffCopy.sendWithVoice, isPrimary: true, theme: theme) {
                onAction(.voice)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 14).fill(theme.barFill.opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.barStroke, lineWidth: 0.8))
        .shadow(color: .black.opacity(0.4), radius: 14, x: 0, y: 8)
        .onExitCommand { onCancel() }
    }
}

struct HandoffPostDragActionButton: View {
    var systemImage: String
    var title: String
    var isPrimary: Bool
    var theme: HandoffTheme
    var action: @MainActor () -> Void
    @TakeoverViewState private var isHovering = false

    var body: some View {
        Button(action: { action() }) {
            HStack(spacing: 6) {
                Image(systemName: systemImage).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .foregroundColor(theme.textColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isPrimary ? theme.primaryButtonFill.opacity(isHovering ? 0.85 : 0.7) : theme.secondaryButtonFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(theme.barStroke, lineWidth: isHovering ? 0.95 : 0.6)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

/// Published state behind the voice stop pill.
@MainActor
final class HandoffVoiceStopPillModel: ObservableObject {
    @Published var level: Double = 0
    var onStop: (@MainActor () -> Void)?
}

/// `Listening… click to stop`. Clicking it finishes capture.
struct HandoffVoiceStopPillView: View {
    @ObservedObject var model: HandoffVoiceStopPillModel
    var theme: HandoffTheme
    @TakeoverViewState private var isHovering = false

    var body: some View {
        Button {
            model.onStop?()
        } label: {
            HStack(spacing: 8) {
                // One red dot breathing, not level bars.
                CoreAnimationPingPongLoop(size: CGSize(width: 8, height: 8), tracks: CoreAnimationPingPongTrack.handoffDot) {
                    Circle().fill(Color.red).frame(width: 8, height: 8)
                }
                Text(HandoffCopy.listeningClickToStop)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.textColor)
                Image(systemName: "stop.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(theme.textColor)
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 16).fill(theme.pillFill.opacity(0.95)))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(theme.pillStroke.opacity(isHovering ? 0.7 : 0.45), lineWidth: isHovering ? 1.2 : 0.7)
            )
            .shadow(color: .black.opacity(0.35), radius: 10, x: 0, y: 6)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
