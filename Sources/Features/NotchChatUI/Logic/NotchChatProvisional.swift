import CoreGraphics

public enum NotchChatProvisional {
    /// Takeover input foreground opacity.
    public static let takeoverInputForegroundOpacity = 0.92
    public static let takeoverSendDisabledGlyphOpacity = 0.4
    public static let sendEnabledFillOpacity = 0.95
    public static let sendDisabledFillOpacity = 0.12
    /// Bubble fill opacities.
    public static let outgoingBubbleFillOpacity = 0.95
    public static let incomingBubbleFillOpacity = 0.1
    /// Bubble tail width (corner 17, tail 7).
    public static let bubbleTailWidth: CGFloat = 7
    /// Top fade curve: 30 segments, eased with this power.
    public static let topFadeEasingPower = 2.0
    /// Replacement for unsafe characters in the hand-off file name.
    public static let sanitizedAccountReplacement: Character = "_"
    /// Peek body opacity while hidden under a second layer.
    public static let hiddenBodyOpacity = 0.0
    public static let followUpSuggestionNote = "The user tapped one of the suggested follow-ups."
    public static let followUpTypedNote = "The user typed this under the last reply."
    public static let chartRowSeparators: [Character] = [":"]
    /// `HelpiiLibraryModeEnabled`: true is read aloud on.
    public static let readAloudOnMeansLibraryModeTrue = true
}
