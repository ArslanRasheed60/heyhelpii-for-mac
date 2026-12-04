import SwiftUI

/// A Helpii's suggested first requests. A click sends that request to the Helpii as if typed.
public enum HeyHelpiiWindowFirstAsks {
    public static let limit = 3

    public static func visible(_ asks: [String]) -> [String] {
        Array(asks.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(limit))
    }

    /// Only a chat with nothing in it yet: no stored or live turn, nothing just sent, the agent not at work.
    public static func shows(_ thread: HeyHelpiiWindowThreadContent, pendingCount: Int) -> Bool {
        guard case .helpii = thread.sendTarget else { return false }
        return !thread.firstAsks.isEmpty && thread.turns.isEmpty && thread.liveTurn == nil && pendingCount == 0 && !thread.isBusy
    }
}

struct HeyHelpiiWindowFirstAsksList: View {
    var asks: [String]
    var pick: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(asks, id: \.self) { ask in
                Button { pick(ask) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(WindowInk.tertiary)
                        Text(ask)
                            .font(.system(size: 13))
                            .foregroundStyle(WindowInk.primary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(WindowInk.primary.opacity(0.05)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(WindowInk.primary.opacity(0.10), lineWidth: 1))
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(ask)
            }
        }
        .frame(maxWidth: 520, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
    }
}
