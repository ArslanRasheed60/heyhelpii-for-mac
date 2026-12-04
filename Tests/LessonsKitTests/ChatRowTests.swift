import AppKit
import Foundation
import SwiftUI
import Testing
@testable import LessonsKit

@Suite("Chat drawing row data")
struct DrawingChatRowCopyTests {
    @Test func copyIsExact() {
        #expect(DrawingChatRowCopy.drewPrefix == "Drew ")
        #expect(DrawingChatRowCopy.playInWindow == "Play it in a window")
        #expect(DrawingChatRowCopy.playAgain == "Play again")
        #expect(DrawingChatRowCopy.playOnWhiteBoard == "Play on a white board")
        #expect(DrawingChatRowCopy.showInFinder == "Show in Finder")
        #expect(DrawingChatRowCopy.removeFromChat == "Remove from chat")
        #expect(DrawingChatRowCopy.removeHelp == "Remove from chat. It stays in Drawings.")
        #expect(DrawingChatRowCopy.accessibilityLabel(title: "Tides") == "Drawing: Tides")
        #expect(DrawingChatRowCopy.playHelp(title: "Tides") == "Play “Tides” again in a window")
    }

    @Test func entryRoundTripsWithFieldNameKeys() throws {
        let entry = DrawingChatEntry(id: "x", lessonID: UUID(), title: "Tides", createdAt: Date(timeIntervalSince1970: 1000))
        #expect(DrawingChatEntry.kind == "drawing")
        let data = try JSONEncoder().encode(entry)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["lessonID"] as? String == entry.lessonID.uuidString)
        #expect(object["title"] as? String == "Tides")
        #expect(try JSONDecoder().decode(DrawingChatEntry.self, from: data) == entry)
    }

    @Test func sizes() {
        #expect(HelpiiDrawingLaptopScreen.screenSize == CGSize(width: 480, height: 266))
        #expect(HelpiiDrawingLaptopScreen.titleBarHeight == 34)
        #expect(HelpiiDrawingLaptopScreen.contentSize == CGSize(width: 480, height: 300))
        #expect(HelpiiDrawingLaptopScreen.bezelPadding == 7)
        #expect(HelpiiDrawingLaptopScreen.outerSize == CGSize(width: 494, height: 314))
        #expect(DrawingPosterCache.countLimit == 60)
    }
}

@MainActor
@Suite("Chat drawing row actions")
struct DrawingChatRowActionTests {
    @MainActor private final class Rig {
        let folder = TemporaryFolder()
        let analytics = AnalyticsRecorder()
        var opened: [UUID] = []
        var whiteBoard: [UUID] = []
        var revealed: [UUID] = []
        var removed: [DrawingChatEntry] = []
        let store: HelpiiLessonStore
        lazy var actions = DrawingChatRowActions(
            store: store,
            openInWindow: { [unowned self] in opened.append($0.id) },
            playOnWhiteBoard: { [unowned self] in whiteBoard.append($0.id) },
            reveal: { [unowned self] in revealed.append($0.id) },
            removeEntry: { [unowned self] in removed.append($0) },
            analytics: analytics.closure
        )

        init() {
            store = HelpiiLessonStore(root: folder.url, workspace: FakeWorkspace())
        }
    }

    @Test func aNormalPlayOpensTheWindowAndAWhiteBoardPlayGoesFullScreen() {
        let rig = Rig()
        let stored = Fixtures.storedLesson(Fixtures.lesson(), in: rig.folder)
        rig.actions.play(stored, whiteBoard: false)
        #expect(rig.opened == [stored.id])
        #expect(rig.whiteBoard.isEmpty)
        rig.actions.play(stored, whiteBoard: true)
        #expect(rig.whiteBoard == [stored.id])
        #expect(rig.analytics.actions == [.drawingPlayed, .drawingPlayed])
    }

    @Test func showInFinderReveals() {
        let rig = Rig()
        let stored = Fixtures.storedLesson(Fixtures.lesson(), in: rig.folder)
        rig.actions.showInFinder(stored)
        #expect(rig.revealed == [stored.id])
    }

    @Test func removingDropsTheRowNotTheLesson() async throws {
        let rig = Rig()
        await rig.store.waitUntilLoaded()
        let stored = try #require(await rig.store.save(Fixtures.draft()))
        let entry = DrawingChatEntry(lessonID: stored.id, title: stored.lesson.title, createdAt: Date())
        #expect(rig.actions.stored(for: entry) == stored)
        rig.actions.remove(entry)
        #expect(rig.removed == [entry])
        #expect(rig.analytics.actions == [.chatDrawingRemoved])
        #expect(rig.store.lessons == [stored])
    }

    @Test func aLessonThatLeftTheStoreResolvesToNothing() {
        let rig = Rig()
        let entry = DrawingChatEntry(lessonID: UUID(), title: "Gone", createdAt: Date())
        #expect(rig.actions.stored(for: entry) == nil)
    }
}

@MainActor
@Suite("Poster cache")
struct DrawingPosterCacheTests {
    @Test func loadsOnceAndServesFromMemory() async throws {
        let folder = TemporaryFolder()
        let url = folder.file("poster.jpg")
        try LessonJPEG.encode(Fixtures.image(width: 400, height: 200), maximumWidth: 1800)!.write(to: url)
        let cache = DrawingPosterCache()
        #expect(cache.cached(url) == nil)
        let first = try #require(await cache.load(url, maximumPixelSize: 100))
        #expect(cache.cached(url) === first)
        #expect(await cache.load(url, maximumPixelSize: 100) === first)
    }

    @Test func thumbnailsRespectTheLimit() throws {
        let folder = TemporaryFolder()
        let url = folder.file("poster.jpg")
        try LessonJPEG.encode(Fixtures.image(width: 400, height: 200), maximumWidth: 1800)!.write(to: url)
        let thumbnail = try #require(DrawingPosterCache.thumbnail(url: url, maximumPixelSize: 100))
        #expect(thumbnail.width == 100)
        #expect(thumbnail.height == 50)
    }

    @Test func aMissingFileGivesNothing() async {
        let folder = TemporaryFolder()
        #expect(await DrawingPosterCache().load(folder.file("missing.jpg"), maximumPixelSize: 100) == nil)
    }
}

/// Pictures are written when `HEYHELPII_RENDER_DIR` is set.
@MainActor
@Suite struct DrawingLaptopScreenTests {
    @Test func cornersAndTheNotchSize() throws {
        typealias L = HelpiiDrawingLaptopScreen
        #expect(L.cornerRadii(outer: nil) == (17, 10))
        #expect(L.cornerRadii(outer: 30.875) == (30.875, 23.875))
        #expect(L.cornerRadii(outer: 4) == (4, 0))
        #expect(abs(L.notchScale - 96.0 / 494.0) < 1e-12)
        #expect(abs(L.notchOuterCornerRadius * L.notchScale - 6) < 1e-9)
        #expect(L.notchHeight == 62)
        #expect(L.outerSize == CGSize(width: 494, height: 314))

        let stored = StoredHelpiiLesson(lesson: Fixtures.lesson(), folderURL: URL(fileURLWithPath: "/tmp/heyhelpii-no-lesson"))
        func picture(_ view: some View, size: CGSize, name: String) throws {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Color.black))
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            #expect(bitmap.pixelsWide > 0)
            if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
                try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
            }
        }
        let full = L(stored: stored, play: { _ in }, showInFinder: {}, remove: {}, components: .approximate)
        try picture(full.padding(20), size: CGSize(width: 540, height: 360), name: "drawing-laptop-full")
        let notch = L(stored: stored, play: { _ in }, showInFinder: {}, remove: {}, outerCornerRadius: L.notchOuterCornerRadius, components: .approximate)
            .scaleEffect(L.notchScale, anchor: .center)
            .frame(width: L.notchWidth, height: L.notchHeight)
        try picture(notch.padding(10), size: CGSize(width: 116, height: 82), name: "drawing-laptop-notch")
    }
}
