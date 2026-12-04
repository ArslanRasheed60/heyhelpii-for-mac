import CoreGraphics
import DrawingRender
import Foundation
import Testing

@testable import CompanionApp

/// `ScreenDrawingPinnedCards`' decisions without AppKit: hover brings a card out, the 0.08 s pointer watch folds it
/// back after 0.35 s away, unpin and Show Big.
@Suite struct PinnedCardStackTests {
    private func picture() throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try #require(context.makeImage())
    }

    private func stack(_ sizes: [CGSize]) throws -> (PinnedCardStack, [UUID]) {
        let stack = PinnedCardStack()
        let image = try picture()
        var ids: [UUID] = []
        for size in sizes { ids.insert(try #require(stack.insert(picture: image, title: nil, size: size)).card.id, at: 0) }
        return (stack, ids)
    }

    @Test func hoverBringsOneCardOutAndStartsTheWatch() throws {
        let (stack, ids) = try stack([CGSize(width: 300, height: 220), CGSize(width: 100, height: 50)])
        #expect(stack.hoverEntered(ids[0]))
        #expect(stack.expandedCardID == ids[0] && stack.isWatchingPointer)
        #expect(!stack.hoverEntered(ids[0]))  // Already out: only the leave time resets.
        #expect(stack.hoverEntered(ids[1]))  // Another card takes its place.
        #expect(stack.expandedCardID == ids[1])
        let frames = stack.layout(stackHeight: 900)
        #expect(frames.map(\.isExpanded) == [false, true])
        #expect(frames[0].frame == PinnedCardLayout.slotFrame(sizes: stack.cards.map(\.size), index: 0))
        #expect(frames[1].frame == PinnedCardLayout.expandedFrame(sizes: stack.cards.map(\.size), index: 1, stackHeight: 900))
        #expect(stack.slotFrame(of: ids[1]) == PinnedCardLayout.slotFrame(sizes: stack.cards.map(\.size), index: 1))
    }

    @Test func thePointerWatchFoldsBackAfterTheGrace() throws {
        let (stack, ids) = try stack([CGSize(width: 300, height: 220)])
        _ = stack.hoverEntered(ids[0])
        #expect(stack.pointerWatchTick(now: 10, pointerIsNear: true, buttonPressed: false, cardIsShown: true) == .keep)
        #expect(stack.pointerWatchTick(now: 10.25, pointerIsNear: false, buttonPressed: false, cardIsShown: true) == .keep)
        #expect(stack.pointerLeftExpandedCardAt == 10.25)
        #expect(stack.pointerWatchTick(now: 10.5, pointerIsNear: false, buttonPressed: false, cardIsShown: true) == .keep)  // 0.25 away: within the grace
        // Back within reach: the clock restarts.
        #expect(stack.pointerWatchTick(now: 10.6, pointerIsNear: true, buttonPressed: false, cardIsShown: true) == .keep)
        #expect(stack.pointerLeftExpandedCardAt == nil)
        _ = stack.pointerWatchTick(now: 11, pointerIsNear: false, buttonPressed: false, cardIsShown: true)
        // A glyph held down keeps it out however far the pointer goes.
        #expect(stack.pointerWatchTick(now: 12, pointerIsNear: false, buttonPressed: true, cardIsShown: true) == .keep)
        _ = stack.pointerWatchTick(now: 12, pointerIsNear: false, buttonPressed: false, cardIsShown: true)
        #expect(stack.pointerWatchTick(now: 12.25, pointerIsNear: false, buttonPressed: false, cardIsShown: true) == .keep)
        #expect(stack.pointerWatchTick(now: 12.5, pointerIsNear: false, buttonPressed: false, cardIsShown: true) == .collapse(ids[0]))
        #expect(stack.expandedCardID == nil && !stack.isWatchingPointer)
        #expect(stack.pointerWatchTick(now: 13, pointerIsNear: false, buttonPressed: false, cardIsShown: true) == .stop)
    }

    @Test func aCardWithNoWindowStopsTheWatchButStaysOut() throws {
        let (stack, ids) = try stack([CGSize(width: 300, height: 220)])
        _ = stack.hoverEntered(ids[0])
        #expect(stack.pointerWatchTick(now: 1, pointerIsNear: false, buttonPressed: false, cardIsShown: false) == .stop)
        #expect(!stack.isWatchingPointer && stack.expandedCardID == ids[0])
    }

    @Test func unpinRemovesAndTheLastOneEmptiesTheStack() throws {
        let (stack, ids) = try stack([CGSize(width: 300, height: 220), CGSize(width: 100, height: 50)])
        _ = stack.hoverEntered(ids[1])
        let first = try #require(stack.remove(ids[1]))
        #expect(first.wasExpanded && !first.leftEmpty && stack.expandedCardID == nil)
        #expect(stack.remove(ids[1]) == nil)
        // The rest close up: the remaining card takes the top slot.
        #expect(stack.slotFrame(of: ids[0])?.minY == CGFloat(PinnedCardLayout.firstRowTop))
        let last = try #require(stack.remove(ids[0]))
        #expect(last.leftEmpty && !last.wasExpanded && stack.cards.isEmpty && !stack.isWatchingPointer)
    }

    @Test func showBigFoldsTheCardBackFirst() throws {
        let (stack, ids) = try stack([CGSize(width: 300, height: 220), CGSize(width: 100, height: 50)])
        _ = stack.hoverEntered(ids[0])
        let shown = try #require(stack.showBig(ids[0]))
        #expect(shown.card.id == ids[0] && shown.collapsed)
        #expect(stack.expandedCardID == nil && !stack.isWatchingPointer)
        #expect(stack.showBig(ids[1])?.collapsed == false)
        #expect(stack.showBig(UUID()) == nil)
        #expect(stack.cards.count == 2)  // Show Big keeps the card pinned.
    }

    @Test func accessibilityLabels() throws {
        let image = try picture()
        let stack = PinnedCardStack()
        #expect(stack.insert(picture: image, title: nil, size: CGSize(width: 10, height: 10))?.card.accessibilityLabel == "Pinned card")
        #expect(stack.insert(picture: image, title: " Notes ", size: CGSize(width: 10, height: 10))?.card.accessibilityLabel == "Pinned card: Notes")
    }
}
