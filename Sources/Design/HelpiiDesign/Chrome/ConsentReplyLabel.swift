import Foundation

public enum ConsentReplyLabel {
    public static let approvedMarker = "[Mac control allowed for this turn]"
    public static let droveMarker = "[Helpii handled this step on your screen]"
    /// Sent when the person declines a job's request to use the Mac.
    public static let declinedMarker = "Not now. Finish it without taking over my Mac"

    public static let approved = "You let it use your Mac"
    public static let declined = "You said not now"
    public static let drove = "HeyHelpii did this on your Mac"

    /// The decline sent to the job: the marker, then a request for what was finished.
    public static let declineMessage = declinedMarker + ", and let me know what you managed to finish."

    public static func label(for text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix(approvedMarker) { return approved }
        if trimmed.hasPrefix(droveMarker) { return drove }
        if trimmed.hasPrefix(declinedMarker) { return declined }
        return nil
    }

    /// The text to show for a message the person sent: its label when it carries a marker, else itself.
    public static func shown(_ text: String) -> String { label(for: text) ?? text }
}
