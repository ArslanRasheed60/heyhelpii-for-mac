import CoreGraphics
import Foundation
import JobsKit
import LessonsKit
import NotchChatUI
import NotchCore
import NotchUI
import AppCore
import PortraitsKit
import SettingsKit
import Testing
@testable import SurfacesApp

/// The notch's open items, over the harness.
@MainActor @Suite(.serialized) struct NotchOpenItemsWiringTests {
    private func openChat(_ h: Harness) -> NotchCoordinator {
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.mutatePresenter { $0.openChatSession(via: .doubleControl, now: $1) }
        return notch
    }

    /// The full reply has its own composer, a follow-up to that reply; a job's follow-up goes to the job.
    @Test func theFullReplyComposerFollowsUpTheOpenReply() throws {
        let h = Harness()
        defer { h.cleanUp() }
        let notch = openChat(h)
        let entry = try #require(notch.handOffs.recordCameBack(jobID: "j1", title: "Report", outcome: .finished, reply: "done", threadID: "t1"))
        notch.chatView.openFullReply(entry)
        #expect(notch.fullReplyComposer.followUpEntry?.id == entry.id)
        #expect(notch.chatComposer.followUpEntry == nil)
        notch.fullReplyComposer.setText("and the totals?")
        notch.fullReplyComposer.send()
        #expect(h.work.followUps.map(\.0) == ["j1"])
        #expect(h.work.followUps.map(\.1) == ["and the totals?"])
        #expect(h.companion.submitted.isEmpty)
        notch.mutatePresenter { presenter, _ in presenter.tabs.closeFullReply(reason: nil) }
        #expect(notch.fullReplyComposer.followUpEntry == nil)
    }

    /// The document's composer follows the finished return listing the file; with none, no composer.
    @Test func theDocumentComposerFollowsTheDocumentsHandOff() throws {
        let h = Harness()
        defer { h.cleanUp() }
        let notch = openChat(h)
        try FileManager.default.createDirectory(at: h.root, withIntermediateDirectories: true)
        let listed = h.root.appendingPathComponent("report.md")
        let loose = h.root.appendingPathComponent("loose.md")
        try "# Report".write(to: listed, atomically: true, encoding: .utf8)
        try "# Loose".write(to: loose, atomically: true, encoding: .utf8)
        let entry = try #require(notch.handOffs.recordCameBack(jobID: "j1", title: "Report", outcome: .finished, artifactEntries: [listed.path], threadID: "t1"))
        #expect(notch.openDocument(path: listed.path, threadID: "t1"))
        #expect(notch.documentComposer.followUpEntry?.id == entry.id)
        #expect(notch.openDocument(path: loose.path, threadID: nil))
        #expect(notch.documentComposer.followUpEntry == nil)
    }

    /// Both callers test the open session before opening it: a send keeps an open document.
    @Test func aSendWithTheSessionOpenLeavesTheDocumentOpen() throws {
        let h = Harness()
        defer { h.cleanUp() }
        let notch = openChat(h)
        try FileManager.default.createDirectory(at: h.root, withIntermediateDirectories: true)
        let file = h.root.appendingPathComponent("a.md")
        try "a".write(to: file, atomically: true, encoding: .utf8)
        #expect(notch.openDocument(path: file.path, threadID: nil))
        notch.chatServices.openChatSessionIfNeeded(via: .send)
        #expect(notch.shell.presenter.tabs.selected == .document)
        #expect(notch.shell.presenter.isNotchDocumentOpen)
    }

    @Test func aChatResizeHoldsThePeekAndAppliesDuringTheDrag() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let notch = openChat(h)
        #expect(notch.shell.presenter.presentation.isAgentPeek)
        #expect(notch.shell.presenter.tabs.selected == .chat)
        let before = try #require(notch.shell.windows.instances[Harness.screenID]).lastAppliedFrame.width
        notch.sizeStore.isResizing = true
        #expect(notch.shell.presenter.isNotchChatBeingResized)
        #expect(notch.root.isChatBeingResized)
        notch.sizeStore.apply(width: before + 100, height: 500, screenHeight: 982, top: 37)
        try await Task.sleep(nanoseconds: 100_000_000)
        let during = try #require(notch.shell.windows.instances[Harness.screenID]).lastAppliedFrame.width
        #expect(during > before)
        notch.sizeStore.isResizing = false
        #expect(!notch.shell.presenter.isNotchChatBeingResized)
        #expect(!notch.root.isChatBeingResized)
    }

    /// `_composerFocusRequestID` reaches the chat's composer, which clears the pending flag through the tabs.
    @Test func aFocusRequestReachesTheChatComposer() {
        let h = Harness()
        defer { h.cleanUp() }
        let notch = openChat(h)
        #expect(notch.shell.presenter.tabs.hasPendingComposerFocusRequest)
        #expect(notch.chatComposer.focusRequest == NotchComposerFocusRequest(id: notch.shell.presenter.tabs.composerFocusRequestID, isPending: true))
        notch.chatComposer.clearPendingFocusRequest()
        #expect(!notch.shell.presenter.tabs.hasPendingComposerFocusRequest)
        #expect(!notch.chatComposer.focusRequest.isPending)
    }

    /// A focused field holds the peek and sets `notchChatComposerIsFocused`; letting go releases both.
    @Test func aFocusedComposerHoldsThePeek() {
        let h = Harness()
        defer { h.cleanUp() }
        let notch = openChat(h)
        notch.chatComposer.isFocused = true
        #expect(notch.shell.presenter.notchChatComposerIsFocused)
        #expect(notch.shell.presenter.isNotchAgentPeekHeldOpen)
        notch.chatComposer.isFocused = false
        #expect(!notch.shell.presenter.notchChatComposerIsFocused)
        #expect(!notch.shell.presenter.isNotchAgentPeekHeldOpen)
    }

    /// The chat's draft lives in the tabs (and the peek's copy), and the presenter knows a draft exists.
    @Test func theChatDraftLivesInTheTabs() {
        let h = Harness()
        defer { h.cleanUp() }
        let notch = openChat(h)
        notch.chatComposer.setText("half a question")
        #expect(notch.shell.presenter.tabs.composerDraftText == "half a question")
        #expect(notch.peek.tabs.composerDraftText == "half a question")
        #expect(notch.shell.presenter.notchChatComposerHasDraft)
        notch.chatComposer.setText(" ")
        #expect(!notch.shell.presenter.notchChatComposerHasDraft)
    }

    /// The leading task's tint is its face's body colour from the roster's stored look, or the slug's default look.
    @Test func theLeadingTaskTintIsItsFacesBodyColour() throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.setRunningTasks([NotchLeadingTask(seed: "ada", title: "Ada")])
        let fallback = PortraitRoster.defaultAppearance(forSlug: "ada").bodyColor
        #expect(notch.root.leadingTaskTint == NotchRGBA(fallback.red, fallback.green, fallback.blue, alpha: fallback.alpha))
        #expect(notch.chatView.activeAgentTargetKeys == ["job:ada", "helpii:ada"])

        let defaults = PortraitRoster.classicDefaults
        let index = defaults.firstIndex(of: PortraitRoster.defaultAppearance(forSlug: "ada")) ?? 0
        let stored = defaults[(index + 1) % defaults.count]
        var roster = StoredRoster()
        roster.portraitAppearancesBySlug = ["ada": try JSONDecoder().decode(RosterJSON.self, from: JSONEncoder().encode(stored))]
        try h.environment.jobDocuments.set(JobJSON.encoder().encode(roster), forKey: JobKeys.roster)
        notch.setRunningTasks([NotchLeadingTask(seed: "ada", title: "Ada")])
        let body = stored.bodyColor
        #expect(notch.root.leadingTaskTint == NotchRGBA(body.red, body.green, body.blue, alpha: body.alpha))

        notch.setRunningTasks([])
        #expect(notch.root.leadingTaskTint == nil)
        #expect(notch.chatView.activeAgentTargetKeys.isEmpty)
    }

    /// Off by default.
    @Test func alwaysOnFollowsTheCompanion() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.refresh()
        #expect(!notch.activity.isAlwaysOnVoiceModeEnabled)
        let companion = AlwaysOnCompanion()
        withExtendedLifetime(companion) {
            h.environment.features.companion = companion
            notch.refresh()
            #expect(notch.activity.isAlwaysOnVoiceModeEnabled)
            #expect(NotchActivityLabels.label(for: .listening, isAlwaysOnVoiceModeEnabled: notch.activity.isAlwaysOnVoiceModeEnabled) == "Always on")
        }
        h.environment.features.companion = h.companion
        notch.refresh()
        #expect(!notch.activity.isAlwaysOnVoiceModeEnabled)
    }

    /// Hosts a return read reach its sites chip normalized; none means no chip.
    @Test func sitesReadReachTheReturnedRow() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.recordWork(jobID: "j1", helpiiSlug: nil, title: "Job", threadID: "t1", taskTitle: nil, isRoutineRun: false, outcome: "finished",
                         reply: "ok", fullReply: nil, artifacts: [], followUps: [], sitesRead: [" WWW.Example.com", "localhost"])
        #expect(notch.handOffs.entries.last?.sitesRead == ["example.com"])
        notch.recordWork(jobID: "j2", helpiiSlug: nil, title: "Job", threadID: "t2", taskTitle: nil, isRoutineRun: false, outcome: "finished",
                         reply: "ok", fullReply: nil, artifacts: [], followUps: [])
        #expect(notch.handOffs.entries.last?.sitesRead == nil)
    }
}

@MainActor
final class AlwaysOnCompanion: CompanionInterface {
    var isAlwaysOnVoiceModeEnabled: Bool { true }
    func submitText(_ text: String, attachments: [URL], threadKey: String?) {}
    func beginVoiceCapture(source: VoiceCaptureOrigin) {}
    func endVoiceCapture() {}
    func interrupt() {}
    func speak(_ line: String) {}
    var voiceSettingsServices: any VoiceSettingsServices { fatalError("unused") }
    var microphoneSettingsServices: any MicrophoneSettingsServices { fatalError("unused") }
    var lessonPlaybackFactory: any LessonPlaybackFactory { fatalError("unused") }
    var lessonReplaySurface: any LessonReplaySurface { fatalError("unused") }
    var lessonAnswerCanvas: any LessonAnswerCanvas { fatalError("unused") }
}
