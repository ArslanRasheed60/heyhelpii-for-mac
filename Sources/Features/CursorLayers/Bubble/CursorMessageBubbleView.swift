import CursorMotionKit
import SwiftUI

/// `opacity(progress)`, `blur((1 − progress)·1.2)`, `offset(y: (1 − progress)·−1.5)`.
struct WordRevealModifier: ViewModifier, Animatable {
    static let blurAtStart: CGFloat = 1.2
    static let offsetAtStart: CGFloat = -1.5

    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .opacity(progress)
            .blur(radius: (1 - progress) * Self.blurAtStart)
            .offset(y: (1 - progress) * Self.offsetAtStart)
    }
}

/// White text on a tint fill, flowing word by word, each new word easing in.
public struct CursorMessageBubbleView: View {
    public static let wordRevealDuration = 0.46
    public static let presentDuration = 0.24
    public static let presentScale: CGFloat = 0.985
    public static let presentBlur: CGFloat = 0.8

    public var text: String
    public var tint: OverlayCursorColorChoice
    public var style: CursorBubbleStyle
    public var reduceMotion: Bool
    public var onSizeChange: (CGSize) -> Void

    @ViewState private var hasPresented = false

    public init(
        text: String, tint: OverlayCursorColorChoice, style: CursorBubbleStyle, reduceMotion: Bool,
        onSizeChange: @escaping (CGSize) -> Void
    ) {
        self.text = text
        self.tint = tint
        self.style = style
        self.reduceMotion = reduceMotion
        self.onSizeChange = onSizeChange
    }

    private var layout: BubbleTextLayout { BubbleTextLayout(text: text, maximumTextWidth: style.maximumTextWidth) }

    private var wordTransition: AnyTransition {
        reduceMotion
            ? .identity
            : .asymmetric(
                insertion: .modifier(active: WordRevealModifier(progress: 0), identity: WordRevealModifier(progress: 1)),
                removal: .opacity)
    }

    public var body: some View {
        let layout = layout
        let size = layout.bubbleSize(verticalPadding: style.verticalPadding)
        let shape = RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
        ZStack(alignment: .topLeading) {
            shape
                .fill(tint.color)
                .shadow(color: tint.color.opacity(style.shadowOpacity), radius: style.shadowRadius)
                .frame(width: size.width, height: size.height)
            lines(layout)
                .offset(x: BubbleTextLayout.horizontalPadding, y: style.verticalPadding)
                .animation(reduceMotion ? nil : .default, value: layout.lines.count)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .clipShape(shape)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .animation(reduceMotion ? nil : .interactiveSpring(response: 0.28, dampingFraction: 0.98, blendDuration: 0.06), value: size)
        .opacity(hasPresented ? 1 : 0)
        .scaleEffect(hasPresented ? 1 : Self.presentScale, anchor: .topLeading)
        .blur(radius: hasPresented ? 0 : Self.presentBlur)
        .animation(reduceMotion ? nil : .easeOut(duration: Self.presentDuration), value: hasPresented)
        .onAppear {
            hasPresented = true
            report(size)
        }
        .onChange(of: size) { _, new in report(new) }
    }

    private func lines(_ layout: BubbleTextLayout) -> some View {
        VStack(alignment: .leading, spacing: BubbleTextLayout.lineGap) {
            ForEach(layout.lines) { line in
                HStack(alignment: .center, spacing: BubbleTextLayout.wordGap) {
                    ForEach(line.words) { word in
                        Text(word.text)
                            .font(.system(size: BubbleTextLayout.fontSize, weight: .medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize()
                            .frame(width: word.width, height: BubbleTextLayout.lineHeight)
                            .transition(wordTransition)
                    }
                }
                .frame(height: BubbleTextLayout.lineHeight)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: Self.wordRevealDuration), value: layout.lines.flatMap(\.words).count)
    }

    private func report(_ size: CGSize) {
        if style.animateSizeChanges, !reduceMotion {
            withAnimation(.interactiveSpring(response: 0.22, dampingFraction: 0.9, blendDuration: 0.08)) {
                onSizeChange(size)
            }
        } else {
            onSizeChange(size)
        }
    }
}
