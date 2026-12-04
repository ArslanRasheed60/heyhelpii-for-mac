import SwiftUI

/// Colors of a work card. Values belong to edge-ui; this package only reads `washHex` and `washAlpha`.
public struct HelpiiCardTheme: Hashable, Sendable {
    public var boardHex: String
    public var washHex: String
    public var washAlpha: Double
    public var accentDeepHex: String

    public init(boardHex: String, washHex: String, washAlpha: Double, accentDeepHex: String) {
        self.boardHex = boardHex
        self.washHex = washHex
        self.washAlpha = washAlpha
        self.accentDeepHex = accentDeepHex
    }
}

/// A card footer strip, despite the name. Its only consumer is `HelpiiCardFooter`.
public struct HelpiiWindowTitleBarBackground: View {
    public var theme: HelpiiCardTheme

    public init(theme: HelpiiCardTheme) {
        self.theme = theme
    }

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    HelpiiColorValue(hex: "#D6D5D7").color,
                    HelpiiColorValue(hex: "#F0F0F0").color,
                    HelpiiColorValue(hex: "#D6D5D7").color,
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            HelpiiColorValue(hex: theme.washHex).color.opacity(theme.washAlpha)
        }
        .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(0.7)).frame(height: 1).padding(.top, 1)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.black.opacity(0.09)).frame(height: 1)
        }
    }
}
