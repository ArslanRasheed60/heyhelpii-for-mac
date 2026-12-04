import SwiftUI

/// Fill and stroke tokens the Handoff surfaces read. The integrator may swap these for `HelpiiDesign` tokens.
public struct HandoffTheme: Sendable {
    public var chipFill: Color
    public var chipStroke: Color
    public var pointerColor: Color
    public var textColor: Color
    public var barFill: Color
    public var barStroke: Color
    public var primaryButtonFill: Color
    public var secondaryButtonFill: Color
    public var pillFill: Color
    public var pillStroke: Color

    public init(
        chipFill: Color = Color(red: 0.08, green: 0.09, blue: 0.12),
        chipStroke: Color = Color(red: 0.58, green: 0.77, blue: 0.99),
        pointerColor: Color = Color(red: 0.58, green: 0.77, blue: 0.99),
        textColor: Color = Color(red: 0.925, green: 0.925, blue: 0.937),
        barFill: Color = Color(red: 0.08, green: 0.09, blue: 0.12),
        barStroke: Color = Color.white.opacity(0.18),
        primaryButtonFill: Color = Color(red: 0.2, green: 0.54, blue: 1.0),
        secondaryButtonFill: Color = Color.white.opacity(0.1),
        pillFill: Color = Color(red: 0.08, green: 0.09, blue: 0.12),
        pillStroke: Color = Color(red: 0.58, green: 0.77, blue: 0.99)
    ) {
        self.chipFill = chipFill
        self.chipStroke = chipStroke
        self.pointerColor = pointerColor
        self.textColor = textColor
        self.barFill = barFill
        self.barStroke = barStroke
        self.primaryButtonFill = primaryButtonFill
        self.secondaryButtonFill = secondaryButtonFill
        self.pillFill = pillFill
        self.pillStroke = pillStroke
    }
}

typealias TakeoverViewState<Value> = SwiftUI.State<Value>
