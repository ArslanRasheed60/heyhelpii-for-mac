import SwiftUI
import HelpiiDesign

/// Files fanned at the right of the answer and note faces.
public struct HelpiiStickyFileCardStack: View {
    public static let cardWidth: CGFloat = 138
    public static let thumbSize: CGFloat = 124
    public static let rotations: [Double] = [-3, 2.5, -1.5, 3.5]
    public static let defaultMaxCards = 4
    public static let defaultYStep: CGFloat = 26

    let entries: [ArcFile]
    let onOpen: (ArcFile) -> Void
    var onArrived: () -> Void = {}
    @ViewState private var hovered: String?
    @ViewState private var hasArrived = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public static func rotation(index: Int, arrived: Bool) -> Double {
        rotations[index % rotations.count] + (arrived ? 0 : 10)
    }

    /// 0.08 plus 0.07 for each card, spring 0.55, 0.82.
    public static func arrivalDelay(index: Int) -> Double { 0.08 + Double(index) * 0.07 }

    public var body: some View {
        let shown = Array(entries.prefix(Self.defaultMaxCards))
        ZStack(alignment: .topLeading) {
            ForEach(shown.indices, id: \.self) { index in
                let file = shown[index]
                let isHovered = hovered == file.id
                card(file)
                    .rotationEffect(.degrees(Self.rotation(index: index, arrived: hasArrived || reduceMotion)))
                    .scaleEffect(isHovered ? 1.05 : 1)
                    .offset(y: isHovered ? -18 : 0)
                    .offset(y: CGFloat(index) * Self.defaultYStep + (hasArrived || reduceMotion ? 0 : 178))
                    .opacity(hasArrived || reduceMotion ? 1 : 0)
                    .animation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.82).delay(Self.arrivalDelay(index: index)), value: hasArrived)
                    .zIndex(isHovered ? 100 : Double(shown.count - index))
                    .contentShape(Rectangle())
                    .onTapGesture { onOpen(file) }
                    .onHover { inside in
                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) { hovered = inside ? file.id : (hovered == file.id ? nil : hovered) }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(file.title)
                    .accessibilityAddTraits(.isButton)
            }
        }
        .frame(width: Self.cardWidth, alignment: .topLeading)
        .padding(.trailing, 6)
        .padding(.top, 8)
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            guard !hasArrived else { return }
            hasArrived = true
            onArrived()
        }
    }

    private func card(_ file: ArcFile) -> some View {
        let isHovered = hovered == file.id
        return VStack(alignment: .leading, spacing: 5) {
            Group {
                if file.isLink {
                    ArcFileChipIcon(file: file).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.04))
                } else {
                    ArcFileChoiceThumbnail(path: file.path)
                }
            }
            .frame(width: Self.thumbSize, height: Self.thumbSize * 0.7)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.black.opacity(0.22), lineWidth: 1))
            Text(file.title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.8))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(7)
        .frame(width: Self.cardWidth, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.black.opacity(0.07), lineWidth: 0.5))
        .shadow(color: .black.opacity(isHovered ? 0.24 : 0.16), radius: isHovered ? 10 : 5, y: isHovered ? 6 : 3)
    }
}
