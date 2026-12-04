import AVFoundation
import SkillsKit
import Foundation
import LessonsKit
import ProactiveKit
import SettingsKit
import Testing

@testable import WorkApp
@testable import AppCore

/// The work-values audit's wiring, through the composition over fakes.
@MainActor
@Suite struct VerifyWorkValuesTests {
    @Test func upcomingMeetingsRowAsksThenForcesARefresh() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.work.proactive.coordinator.meetings.stop()
        let calendar = try #require(h.work.proactive.adapters.platform.calendar as? NoCalendar)
        h.work.settings.models.developer.setUpcomingMeetings(true)
        #expect(await h.wait { calendar.calls.first == "ask" })
        #expect(h.work.proactive.coordinator.flags.upcomingMeetingsEnabled)
        // Nothing else started the controller's scheduler: the row itself leads to the fetch, when signed in.
        if h.work.proactive.adapters.snapshot.isSignedIn {
            #expect(await h.wait { calendar.calls == ["ask", "fetch"] })
        }
        h.work.settings.models.developer.setUpcomingMeetings(false)
        #expect(calendar.calls.filter { $0 == "ask" }.count == 1)
    }

    @Test func removingTheKeyStopsTheMonitorAndANewKeyResumesIt() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let tips = h.work.proactive.coordinator.appTips
        let account = h.work.settings.account
        account.keySaved()
        #expect(tips.isMonitoring == false)  // Only a removal arms it: nothing starts early.
        account.removeAPIKey()
        #expect(tips.isMonitoring == false)
        account.keySaved()
        #expect(tips.isMonitoring)
        tips.stop(clearingActive: false)
    }

    @Test func microphoneListFollowsDeviceConnectAndDisconnect() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        final class Mic: MicrophoneSettingsServices {
            var options: [MicrophoneDeviceOption] = []
            func deviceOptions() -> [MicrophoneDeviceOption] { options }
            func selectionDidChange(to id: String) {}
            func startTest(deviceID: String, update: @escaping @MainActor (MicrophoneTestStatus, Double) -> Void) {}
            func stopTest() {}
        }
        final class Companion: CompanionInterface {
            let mic = Mic()
            func submitText(_ text: String, attachments: [URL], threadKey: String?) {}
            func beginVoiceCapture(source: VoiceCaptureOrigin) {}
            func endVoiceCapture() {}
            func interrupt() {}
            func speak(_ line: String) {}
            var voiceSettingsServices: any VoiceSettingsServices { fatalError() }
            var microphoneSettingsServices: any MicrophoneSettingsServices { mic }
            var lessonPlaybackFactory: any LessonPlaybackFactory { fatalError() }
            var lessonReplaySurface: any LessonReplaySurface { fatalError() }
            var lessonAnswerCanvas: any LessonAnswerCanvas { fatalError() }
        }
        let companion = Companion()
        h.environment.features.companion = companion
        let model = h.work.settings.models.microphone
        companion.mic.options = [MicrophoneDeviceOption(id: "headset", displayName: "Headset")]
        NotificationCenter.default.post(name: AVCaptureDevice.wasConnectedNotification, object: nil)
        #expect(await h.wait { model.devices.map(\.id) == ["headset"] })
        companion.mic.options = []
        NotificationCenter.default.post(name: AVCaptureDevice.wasDisconnectedNotification, object: nil)
        #expect(await h.wait { model.devices.isEmpty })
    }
}
