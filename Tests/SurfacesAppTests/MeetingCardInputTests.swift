import Foundation
import NotchCore
import Testing

@testable import SurfacesApp

@MainActor @Suite struct MeetingCardInputTests {
    @Test func kindAndLinkFollowTheMeeting() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        var inputs = notch.ownInputs
        inputs.meetingCountdown = NotchMeetingCountdown(title: "Design review", startsAt: Date().addingTimeInterval(45), hasJoinAction: true)
        inputs.meetingActionKind = .directions
        inputs.meetingURLString = nil
        notch.ownInputs = inputs
        #expect(notch.notices.meetingActionKind == .directions)
        #expect(notch.notices.meetingURLString == nil)
        inputs.meetingActionKind = .open
        inputs.meetingURLString = "https://example.com/room"
        notch.ownInputs = inputs
        #expect(notch.notices.meetingActionKind == .open)
        #expect(notch.notices.meetingURLString == "https://example.com/room")
        inputs.meetingCountdown = nil
        inputs.meetingActionKind = nil
        inputs.meetingURLString = nil
        notch.ownInputs = inputs
        #expect(notch.notices.meetingActionKind == nil)
        #expect(notch.notices.meetingURLString == nil)
    }
}
