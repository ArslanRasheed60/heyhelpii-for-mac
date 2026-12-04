import CoreGraphics
import Foundation
import Testing
@testable import DrawingMarks

@Suite("Mark timing")
struct TimingTests {
    private func line(_ length: Double) -> Mark {
        var m = Mark(kind: .line)
        m.pts = pts([[0, 0], [length, 0]])
        return m
    }

    private func arrow(_ length: Double) -> Mark {
        var m = Mark(kind: .arrow)
        m.pts = pts([[0, 0], [length, 0]])
        return m
    }

    @Test func penDurationClampsOnTheScreenPen() {
        #expect(PenConfig.screen.duration(forLength: 0) == 0.3)
        #expect(PenConfig.screen.duration(forLength: 70) == 0.3)
        #expect(near(PenConfig.screen.duration(forLength: 490), 0.6))
        #expect(PenConfig.screen.duration(forLength: 1610) == 1.4)
        #expect(PenConfig.screen.duration(forLength: 5000) == 1.4)
    }

    @Test func labPenHasItsOwnClamp() {
        #expect(PenConfig.lab.duration(forLength: 0) == 0.14)
        #expect(near(PenConfig.lab.duration(forLength: 300), 0.5))
        #expect(PenConfig.lab.duration(forLength: 6000) == 0.7)
        #expect(PenConfig.lab.curve == CubicBezier(0.4, 0.1, 0.3, 1))
        #expect(PenConfig.screen.curve == CubicBezier(0.35, 0.2, 0.55, 0.95))
    }

    /// The worked table in.
    @Test func workedSequentialValues() {
        let cases: [(Mark, Double, Double)] = [
            (line(70), 0.3, 0.33), (line(100), 0.3214, 0.3514), (line(490), 0.6, 0.63), (line(1000), 0.9643, 0.9943), (line(1610), 1.4, 1.43),
            (arrow(490), 0.76, 0.79), (arrow(700), 0.91, 0.94),
        ]
        for (m, dur, adv) in cases {
            let timing = MarkTiming.sequential(m)
            #expect(near(timing.dur, dur, 5e-5))
            #expect(near(timing.adv, adv, 5e-5))
        }
        var circle = Mark(kind: .circle)
        circle.r = 50
        #expect(near(MarkTiming.sequential(circle).dur, 0.4879, 5e-5))
        #expect(near(MarkTiming.sequential(circle).adv, 0.5179, 5e-5))
        var rect = Mark(kind: .rect)
        rect.w = 200
        rect.h = 100
        #expect(near(MarkTiming.sequential(rect).dur, 0.6786, 5e-5))
        var text = Mark(kind: .text)
        text.text = "Hello world"
        #expect(near(MarkTiming.sequential(text).dur, 0.565, 1e-9))
        #expect(near(MarkTiming.sequential(text).adv, 0.595, 1e-9))
    }

    @Test func aGelLayerAndAHostDotKeepTheirNaturalAdvance() {
        var layer = Mark(kind: .poly)
        layer.pts = pts([[0, 0], [10, 0], [10, 10]])
        layer.outline = false
        layer.together = true
        #expect(MarkTiming.sequential(layer) == MarkDuration(dur: 0.3, adv: 0))
        var dot = Mark(kind: .dot)
        dot.r = 0.1
        #expect(MarkTiming.sequential(dot) == MarkDuration(dur: 0.25, adv: 0.06))
    }

    @Test func togetherZeroesTheNaturalAdvanceButTheSequentialRuleOverridesOutlinedMarks() {
        var m = line(490)
        m.together = true
        #expect(MarkTiming.natural(m).adv == 0)
        #expect(near(MarkTiming.sequential(m).adv, 0.63))
    }

    @Test func naturalTable() {
        var dashed = line(450)
        dashed.dash = .automatic
        #expect(near(MarkTiming.natural(dashed).dur, 0.7))
        #expect(near(MarkTiming.natural(dashed).adv, 0.49))

        var marquee = dashed
        marquee.marquee = MarqueeBox(x: 0, y: 0, w: 1, h: 1, radius: 0)
        #expect(MarkTiming.natural(marquee).dur == 0.55)
        #expect(near(MarkTiming.natural(marquee).adv, 0.44))

        var tint = Mark(kind: .poly)
        tint.pts = pts([[0, 0], [1, 0], [1, 1]])
        tint.marquee = marquee.marquee
        tint.outline = false
        #expect(MarkTiming.natural(tint) == MarkDuration(dur: 0.55, adv: 0))

        var relative = Mark(kind: .path)
        relative.d = "M0 0 l10 0"
        #expect(near(MarkTiming.natural(relative).dur, 0.4))
        var absolute = Mark(kind: .path)
        absolute.d = "M0 0 L700 0"
        #expect(near(MarkTiming.natural(absolute).dur, 0.75))

        let fixed: [(MarkKind, Double, Double)] = [(.dot, 0.25, 0.06), (.stage3d, 0.35, 0.12), (.image, 0.5, 0.3), (.window, 0.45, 0.3), (.part3d, 0.65, 0.12), (.motion3d, 0, 0), (.camera3d, 0, 0), (.tick3d, 0, 0)]
        for (kind, dur, adv) in fixed { #expect(MarkTiming.natural(Mark(kind: kind)) == MarkDuration(dur: dur, adv: adv)) }
        #expect(near(MarkTiming.natural(Mark(kind: .highlight)).adv, 0.245))
        #expect(near(MarkTiming.natural(Mark(kind: .molecule)).adv, 0.42))
        #expect(near(MarkTiming.natural(Mark(kind: "unknown")).adv, 0.21))

        var filled = Mark(kind: .circle)
        filled.r = 10
        filled.outline = false
        #expect(MarkTiming.natural(filled).dur == 0.3)
    }

    @Test func sequentialSkipsDotsNoOutlineAndPartCopies() {
        var copy = Mark(kind: .part3d)
        copy.copyOf = "st1p1"
        #expect(MarkTiming.sequential(copy) == MarkDuration(dur: 0.65, adv: 0.12))
        var group = Mark(kind: .part3d)
        group.partKind = "group"
        #expect(MarkTiming.sequential(group).adv == 0.12)
        let part = Mark(kind: .part3d)
        #expect(near(MarkTiming.sequential(part).adv, 0.68))
    }

    @Test func eraseStaggerCaps() {
        #expect(MarkTiming.eraseStagger(count: 1, brisk: false) == 0)
        #expect(MarkTiming.eraseStagger(count: 2, brisk: false) == 0.05)
        #expect(near(MarkTiming.eraseStagger(count: 21, brisk: false), 0.025))
        #expect(MarkTiming.eraseStagger(count: 2, brisk: true) == 0.03)
        #expect(near(MarkTiming.eraseStagger(count: 31, brisk: true), 0.01))
    }

    /// The table in.
    @Test func editEstimates() {
        let two = [Mark(kind: .line), Mark(kind: .line)]
        #expect(MarkTiming.editEstimate(kind: .erase, touched: []) == 0.05)
        #expect(MarkTiming.editEstimate(kind: .startOver, touched: []) == 0.02)
        #expect(near(MarkTiming.editEstimate(kind: .erase, touched: two), 0.45))
        #expect(near(MarkTiming.editEstimate(kind: .startOver, touched: two), 0.43))
        #expect(MarkTiming.editEstimate(kind: .move, touched: two) == 0.5)
        #expect(MarkTiming.editEstimate(kind: .scale, touched: two) == 0.5)
        #expect(MarkTiming.editEstimate(kind: .highlight, touched: two) == 0.6)
        #expect(MarkTiming.editEstimate(kind: .erase, touched: nil) == 0.6)
        #expect(MarkTiming.editEstimate(kind: .startOver, touched: nil) == 0.7)
        #expect(MarkTiming.editEstimate(kind: .recolor, touched: nil) == 0.6)
        #expect(MarkTiming.editEstimate(kind: .turn, touched: nil) == 0)
        // Recolor: natural values at 0.55 pace, minimum 0.3.
        #expect(MarkTiming.editEstimate(kind: .recolor, touched: [Mark(kind: "other")]) == 0.3)
        let long = line(1610)
        #expect(near(MarkTiming.editEstimate(kind: .recolor, touched: [long, long]), 1.4 * 0.7 * 0.55 + 1.4 * 0.55))
    }

    @Test func anEditMarkUsesItsPlannedEstimate() {
        var m = Mark(kind: .edit)
        m.op = EditOp(kind: .erase)
        #expect(MarkTiming.natural(m) == MarkDuration(dur: 0.6, adv: 0.6))
        m.estimate = 0.43
        #expect(MarkTiming.natural(m) == MarkDuration(dur: 0.43, adv: 0.43))
        #expect(near(MarkTiming.sequential(m).adv, 0.46))
    }

    @Test func stepEstimate() {
        var text = Mark(kind: .text)
        text.text = "abc"
        #expect(near(MarkTiming.stepEstimate(text), 0.33))
        #expect(MarkTiming.stepEstimate(Mark(kind: .dot)) == 0.05)
        #expect(MarkTiming.stepEstimate(Mark(kind: .molecule)) == 0.6)
        #expect(MarkTiming.stepEstimate(Mark(kind: .part3d)) == 0.12)
        #expect(MarkTiming.stepEstimate(Mark(kind: .tick3d)) == 0)
        #expect(MarkTiming.stepEstimate(Mark(kind: .line)) == 0.3)
    }

    private func at(_ x: Double, _ y: Double) -> Mark {
        var m = Mark(kind: .rect)
        m.at = CGPoint(x: x, y: y)
        m.w = 0
        m.h = 0
        return m
    }

    /// The flight table in.
    @Test func penFlightDistances() {
        for (far, flight) in [(109.0, 0.0), (110, 0.2458), (240, 0.30), (600, 0.45), (840, 0.55), (2000, 0.55)] {
            var tracker = PenFlightTracker()
            #expect(tracker.flight(toward: at(0, 0)) == 0.45)
            #expect(near(tracker.flight(toward: at(far, 0)), flight, 5e-5))
        }
    }

    @Test func penFlightSkipsWhatThePenDoesNotVisit() {
        var tracker = PenFlightTracker()
        let excluded: [MarkRole] = [.type, .copy, .open, .handoff]
        for role in excluded {
            var m = at(500, 500)
            m.role = role
            #expect(tracker.flight(toward: m) == 0)
        }
        var spot = Mark(kind: .dot)
        spot.at = CGPoint(x: 500, y: 500)
        spot.r = 0.1
        #expect(tracker.flight(toward: spot) == 0)
        var button = Mark(kind: .dot)
        button.at = CGPoint(x: 500, y: 500)
        button.r = 3
        button.role = .button
        #expect(tracker.flight(toward: button) == 0)
        #expect(tracker.flight(toward: Mark(kind: .edit)) == 0)
        #expect(tracker.penAt == nil)
    }

    @Test func aFlightMovesTheBarrierAndALaterMarkWaitsForIt() {
        var tracker = PenFlightTracker()
        #expect(near(tracker.start(for: at(0, 0), clock: 1), 1.45))
        #expect(tracker.landsAt == 1.45)
        // Nearby: no flight of its own, but it still waits for the landing.
        #expect(tracker.start(for: at(50, 0), clock: 1.2) == 1.45)
        #expect(tracker.landsAt == 1.45)
        // A stroke still drawing does not delay the next mark past the landing.
        #expect(tracker.start(for: at(60, 0), clock: 3) == 3)
    }
}
