/// `CompanionManager.ScreenDrawingClearing`: what an interrupt reason does to the ink.
public enum DrawingClearing: Sendable, Equatable {
    case keep
    case fadeOut
    case removeAtOnce

    public static func forInterrupt(_ reason: String) -> DrawingClearing {
        switch reason {
        case "ptt_start", "typed_submit", "detached_cursor_click_start": .keep
        case "escape_interrupt": .fadeOut
        default: .removeAtOnce
        }
    }
}
