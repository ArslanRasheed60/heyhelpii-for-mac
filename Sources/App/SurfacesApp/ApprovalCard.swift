import HelpiiDesign
import Combine
import AppCore
import SwiftUI

/// The notch's approval card. It shows `pending.first` with the exact payload. `surfaceAppeared` holds only while the
/// card can really be seen. The notch holds its peek open while a request waits, so the card comes up by itself.
@MainActor
public final class ApprovalCardModel: ObservableObject {
    public let center: ApprovalCenter
    public private(set) var isAttached = false

    init(center: ApprovalCenter) { self.center = center }

    public func setVisible(_ visible: Bool) {
        guard visible != isAttached else { return }
        isAttached = visible
        if visible { center.surfaceAppeared() } else { center.surfaceDisappeared() }
    }

    public var current: ApprovalRequest? { center.pending.first }
    public func resolve(_ decision: ApprovalDecision) {
        guard let current else { return }
        center.resolve(current.id, decision)
    }
}

struct ApprovalCardView: View {
    @ObservedObject var center: ApprovalCenter
    let model: ApprovalCardModel

    var body: some View {
        if let request = center.pending.first {
            VStack(alignment: .leading, spacing: 8) {
                Text(request.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                if !request.detail.isEmpty {
                    Text(request.detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.62))
                }
                ScrollView {
                    Text(request.payload)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.9))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
                HStack(spacing: 8) {
                    Button("Allow") { model.resolve(.allowOnce) }.buttonStyle(.plain).foregroundStyle(.white)
                    if request.turnID != nil {
                        Button("Allow for this turn") { model.resolve(.allowForTurn) }.buttonStyle(.plain).foregroundStyle(.white)
                    }
                    Spacer()
                    Button("Decline") { model.resolve(.decline) }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.7))
                }
                .font(.system(size: 12, weight: .semibold))
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.1)))
            .padding(8)
        }
    }
}
