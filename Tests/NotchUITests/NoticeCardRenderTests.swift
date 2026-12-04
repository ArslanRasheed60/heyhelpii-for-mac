import AppKit
import NotchCore
import SwiftUI
import Testing

@testable import NotchUI

/// With `HEYHELPII_RENDER_DIR` set, the PNGs land there for a look.
@MainActor @Suite struct NoticeCardRenderTests {
    private func render(_ view: some View, size: CGSize, name: String) throws -> NSBitmapImageRep {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height).background(Color.black).environment(\.colorScheme, .dark))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        let rep = NSBitmapImageRep(cgImage: image)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        return rep
    }

    /// Something light is drawn in the band where a line of text sits.
    private func hasInk(_ rep: NSBitmapImageRep, rows: ClosedRange<Int>) -> Bool {
        for y in rows {
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                if let color = rep.colorAt(x: x, y: y), color.brightnessComponent > 0.5 { return true }
            }
        }
        return false
    }

    /// The strip while the turn waits for the open document.
    @Test func theReadingYourDocumentStripDrawsItsLabel() throws {
        let view = NotchActivitySurface(phase: .custom(label: NotchToolStatus.readingDocumentLabel), model: NotchActivityModel())
        let rep = try render(view, size: CGSize(width: 260, height: 32), name: "reading-your-document-strip")
        #expect(hasInk(rep, rows: 2 * 10...2 * 22))
    }

    @Test func theMutedReplyCardDrawsItsLinesAndButton() throws {
        let notices = NotchNoticeModel()
        notices.mutedReplyRemainingSeconds = 6
        let top: CGFloat = 32
        let view = NotchMutedSpeakerVoiceReplySurface(
            title: "Your Mac is muted", subtitle: "Your reply is copied. Press ⌘V to paste", actionTitle: "Unmute",
            top: top, notices: notices, restore: {}, dismiss: {})
        let rep = try render(view, size: CGSize(width: 380, height: top + 10 + 90 + 16), name: "muted-reply-card")
        #expect(hasInk(rep, rows: 2 * 36...2 * 70))
    }

    @Test func theDocumentCardDrawsBothButtonsAndTheCornerDismiss() throws {
        let top: CGFloat = 32
        let view = NotchDocumentAccessSurface(
            title: "This document is off-limits to HeyHelpii", subtitle: "Let HeyHelpii into your Documents folder", showsDontShowAgain: true,
            top: top, givePermission: {}, dontShowAgain: {}, dismiss: {})
        let rep = try render(view, size: CGSize(width: 620, height: top + 60), name: "document-access-card")
        #expect(hasInk(rep, rows: 2 * 36...2 * 70))
        let flat = NotchDocumentAccessSurface(
            title: "This document is off-limits to HeyHelpii", subtitle: "Let HeyHelpii into this file's folder", showsDontShowAgain: false,
            top: 0, givePermission: {}, dontShowAgain: {}, dismiss: {})
        _ = try render(flat, size: CGSize(width: 520, height: 60), name: "document-access-card-no-notch")
    }

    @Test func theMeetingCardsButtonFollowsItsKind() throws {
        let top: CGFloat = 32
        for (kind, url, name) in [
            (NotchMeetingActionKind.join, "https://meet.google.com/abc", "meeting-join"),
            (.open, "https://example.invalid/room", "meeting-open"),
            (.directions, "https://www.google.com/maps/search/?api=1&query=Caf%C3%A9", "meeting-directions"),
        ] as [(NotchMeetingActionKind, String?, String)] {
            let notices = NotchNoticeModel()
            notices.meetingActionKind = kind
            notices.meetingURLString = url
            let view = NotchMeetingCountdownSurface(
                title: "Design review", startsAt: Date().addingTimeInterval(45), hasJoinAction: true, top: top, notices: notices,
                actions: NotchSurfaceActions())
            let rep = try render(view, size: CGSize(width: 480, height: top + 10 + 34 + 16), name: name)
            #expect(hasInk(rep, rows: 2 * 40...2 * 76))
        }
    }

    /// The pin is red with a white dot, 12 × 16, pointed at the bottom.
    @Test func theMapPinIsRedWithAWhiteDot() throws {
        let renderer = ImageRenderer(content: NotchMapMarkerGlyph().padding(2).background(Color.black))
        renderer.scale = 4
        let rep = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("map-pin.png"))
        }
        #expect(rep.pixelsWide == 4 * 16 && rep.pixelsHigh == 4 * 20)
        // The dot at the circle's centre (2 + 6 down, 2 + 6 across) is white; beside it the pin is red; the bottom corners are empty.
        let dot = try #require(rep.colorAt(x: 4 * 8, y: 4 * 8)?.usingColorSpace(.sRGB))
        #expect(dot.redComponent > 0.9 && dot.greenComponent > 0.9)
        let body = try #require(rep.colorAt(x: 4 * 4, y: 4 * 8)?.usingColorSpace(.sRGB))
        #expect(body.redComponent > 0.8 && body.greenComponent < 0.4)
        let corner = try #require(rep.colorAt(x: 4 * 3, y: 4 * 17)?.usingColorSpace(.sRGB))
        #expect(corner.redComponent < 0.2)
    }

    @Test func theSkillCardDrawsTheSkillsAppAndActivate() throws {
        let icon = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            NSColor.systemPurple.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 6, dy: 6), xRadius: 14, yRadius: 14).fill()
            return true
        }
        let view = NotchSidecarLearningSuggestionSurface(displayName: "Figma", appIcon: nil, skillAppIcon: icon, activate: {})
        let rep = try render(view, size: CGSize(width: 560, height: 70), name: "skill-card")
        #expect(hasInk(rep, rows: 2 * 14...2 * 40))
    }

    @Test func theSpotifyTipDrawsItsLinesAndGotIt() throws {
        let view = NotchSpotifyVoiceTipSurface(appIcon: nil, spotifyIcon: nil, dismiss: {})
        let rep = try render(view, size: CGSize(width: 560, height: 70), name: "spotify-tip")
        #expect(hasInk(rep, rows: 2 * 14...2 * 40))
    }
}

