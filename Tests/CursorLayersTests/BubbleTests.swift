import CoreGraphics
import CursorMotionKit
import Testing

@testable import CursorLayers

private func fiveEach(_ word: String) -> CGFloat { CGFloat(word.count) * 5 }

@Suite struct BubbleTextLayoutTests {
    @Test func emptyTextIsOneByFifteen() {
        let layout = BubbleTextLayout(text: "   ", maximumTextWidth: 300, measure: fiveEach)
        #expect(layout.lines.isEmpty)
        #expect(layout.textSize == CGSize(width: 1, height: 15))
        #expect(layout.bubbleSize(verticalPadding: 4) == CGSize(width: 17, height: 23))
    }

    @Test func wordsStayOnTheLineWhileTheGapAndWordFit() {
        // Words of width 50. A second fits at 50 + 3 + 50 = 103, a third would need 156.
        let text = "aaaaaaaaaa bbbbbbbbbb cccccccccc"
        let exact = BubbleTextLayout(text: text, maximumTextWidth: 103, measure: fiveEach)
        #expect(exact.lines.map { $0.words.count } == [2, 1])
        let short = BubbleTextLayout(text: text, maximumTextWidth: 102, measure: fiveEach)
        #expect(short.lines.map { $0.words.count } == [1, 1, 1])
    }

    @Test func textSizeFollowsLinesAndGaps() {
        let layout = BubbleTextLayout(text: "aaaaaaaaaa bbbbbbbbbb cccccccccc", maximumTextWidth: 103, measure: fiveEach)
        #expect(layout.textSize == CGSize(width: 103, height: 2 * 15 + 1))
        #expect(layout.bubbleSize(verticalPadding: 5) == CGSize(width: 119, height: 41))
    }

    @Test func anOverlongWordIsCappedAtTheMaximumWidth() {
        let layout = BubbleTextLayout(text: String(repeating: "a", count: 100), maximumTextWidth: 300, measure: fiveEach)
        #expect(layout.lines.count == 1)
        #expect(layout.textSize.width == 300)
    }

    @Test func widthsRoundUp() {
        let layout = BubbleTextLayout(text: "a", maximumTextWidth: 300) { _ in 10.2 }
        #expect(layout.lines[0].words[0].width == 11)
    }

    @Test func wordIdentityIsItsPositionInTheText() {
        let layout = BubbleTextLayout(text: "one two three", maximumTextWidth: 40, measure: fiveEach)
        #expect(layout.lines.flatMap(\.words).map(\.id) == [0, 1, 2])
        // Streaming more text keeps earlier identities, so only new words transition.
        let more = BubbleTextLayout(text: "one two three four", maximumTextWidth: 40, measure: fiveEach)
        #expect(more.lines.flatMap(\.words).prefix(3).map(\.text) == ["one", "two", "three"])
        #expect(more.lines.flatMap(\.words).last?.id == 3)
    }

    @Test func realFontMeasurementIsPositive() {
        let layout = BubbleTextLayout(text: "hi there")
        #expect(layout.lines[0].words[0].width > 0)
        #expect(layout.lines[0].words[0].width == layout.lines[0].words[0].width.rounded(.up))
    }

    @Test func styleTablesMatchTheContract() {
        let streamed = CursorBubbleStyle.streamed
        #expect(streamed.maximumTextWidth == 300)
        #expect(streamed.verticalPadding == 4)
        #expect(streamed.cornerRadius == 6)
        #expect(streamed.shadowOpacity == 0.5)
        #expect(streamed.shadowRadius == 6)
        #expect(streamed.animateSizeChanges)
        let coach = CursorBubbleStyle.permissionCoach
        #expect(coach.verticalPadding == 5)
        #expect(coach.cornerRadius == 7)
        #expect(coach.shadowOpacity == 0.4)
        #expect(coach.shadowRadius == 10)
        #expect(CursorBubbleStyle.stageFrame == CGSize(width: 316, height: 180))
        #expect(CursorBubbleStyle.stageCenterOffset == CGVector(dx: 158, dy: 90))
        #expect(BubbleTextLayout.fontSize == 11)
        #expect(BubbleTextLayout.lineHeight == 15)
        #expect(BubbleTextLayout.wordGap == 3)
        #expect(BubbleTextLayout.lineGap == 1)
    }

    @Test func revealConstants() {
        #expect(CursorMessageBubbleView.wordRevealDuration == 0.46)
        #expect(CursorMessageBubbleView.presentDuration == 0.24)
        #expect(CursorMessageBubbleView.presentScale == 0.985)
        #expect(CursorMessageBubbleView.presentBlur == 0.8)
        #expect(WordRevealModifier.blurAtStart == 1.2)
        #expect(WordRevealModifier.offsetAtStart == -1.5)
    }

    @Test func navigationBubbleShadowGrowsAsItIsSmall() {
        #expect(CursorNavigationBubbleStyle.shadowOpacity(scale: 1) == 0.5)
        #expect(CursorNavigationBubbleStyle.shadowRadius(scale: 1) == 6)
        #expect(CursorNavigationBubbleStyle.shadowOpacity(scale: 0.5) == 1)
        #expect(CursorNavigationBubbleStyle.shadowRadius(scale: 0.5) == 14)
    }
}

@Suite struct WelcomeAnimatorTests {
    @Test func typesHoldsFadesAndRemoves() {
        let scheduler = ManualCursorScheduler()
        let animator = CursorWelcomeAnimator(scheduler: scheduler, message: "hi")
        var updates: [CursorWelcomeAnimator.Update] = []
        var fades: [Bool] = []
        var finished = 0
        animator.onUpdate = {
            updates.append($0)
            fades.append($1)
        }
        animator.onFinished = { finished += 1 }
        animator.start()
        #expect(updates.last?.show == true)
        #expect(updates.last?.text == "")
        #expect(fades.last == true)
        scheduler.advance(by: 0.03)
        #expect(updates.last?.text == "h")
        scheduler.advance(by: 0.03)
        #expect(updates.last?.text == "hi")
        #expect(updates.last?.bubbleOpacity == 1)
        scheduler.advance(by: 1.99)
        #expect(updates.last?.bubbleOpacity == 1)
        scheduler.advance(by: 0.02)
        #expect(updates.last?.bubbleOpacity == 0)
        #expect(updates.last?.show == true)
        scheduler.advance(by: 0.5)
        #expect(updates.last?.show == false)
        #expect(finished == 1)
    }

    @Test func cancelStopsEverything() {
        let scheduler = ManualCursorScheduler()
        let animator = CursorWelcomeAnimator(scheduler: scheduler)
        var count = 0
        animator.onUpdate = { _, _ in count += 1 }
        animator.start()
        animator.cancel()
        scheduler.advance(by: 10)
        #expect(count == 1)
    }
}
