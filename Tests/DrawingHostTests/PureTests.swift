import CoreGraphics
@testable import DrawingMarks
import DrawingRender
import Drawing3DStage
import Foundation
import Testing
@testable import DrawingHost

@Suite struct SanitizerTests {
    @Test func stripsMarkdownLinksWithOptionalParens() {
        #expect(ProgramSanitizer.stripLinks("say('a');\n([docs](https://a.b/c))\nsay('b');") == "say('a');\n\nsay('b');")
        #expect(ProgramSanitizer.stripLinks("say('no link');") == "say('no link');")
    }
    /// A match inside a literal stays for the engine's `linkedText`.
    @Test func keepsLinksInsideStringLiterals() {
        for code in ["text(1,2,\"[shop](https://a.b/c)\");", "text(1,2,'[shop](https://a.b/c)');", "text(1,2,`x\n[shop](https://a.b/c)`);"] {
            #expect(ProgramSanitizer.stripLinks(code) == code)
        }
        #expect(ProgramSanitizer.stripLinks("text(1,2,'it\\'s [shop](https://a.b)');[x](https://c.d)") == "text(1,2,'it\\'s [shop](https://a.b)');")
    }
    @Test func commentQuotesOpenNoLiteral() {
        #expect(ProgramSanitizer.stripLinks("// don't\n[a](https://b.c)\n") == "// don't\n\n")
        #expect(ProgramSanitizer.stripLinks("/* ' */[a](https://b.c)") == "/* ' */")
        // A newline ends a quote, so a stray apostrophe cannot hide a citation on the next line.
        #expect(ProgramSanitizer.stripLinks("x='oops\n[a](https://b.c)") == "x='oops\n")
    }
    @Test func twoLinksAreRemovedBackToFront() {
        #expect(ProgramSanitizer.stripLinks("[a](http://x) y [b](https://z)") == " y ")
    }
    @Test func dropsLeadingProseUntilFirstCodeLine() {
        #expect(ProgramSanitizer.stripLeadingProse("Sure thing\n\nHere it is\nsay('hi');\nplain") == "say('hi');\nplain")
        #expect(ProgramSanitizer.stripLeadingProse("// note\nfoo") == "// note\nfoo")
        #expect(ProgramSanitizer.stripLeadingProse("/* a */\nfoo") == "/* a */\nfoo")
        #expect(ProgramSanitizer.stripLeadingProse("only prose\nno code") == "")
    }
    @Test(arguments: ["(", ")", "{", "}", "[", "]", "=", ";", "`"]) func eachCodeCharacterMakesCode(_ c: String) {
        #expect(ProgramSanitizer.stripLeadingProse("word\(c)") == "word\(c)")
    }
}

@MainActor @Suite struct StageTimingTests {
    private func adapter(now: Double) -> Stage3DAdapter {
        let stage = Stage3DAdapter(now: { now })
        stage.configure(canvas: CGSize(width: 1000, height: 800), pointsPerUnit: 1, backing: 2)
        _ = stage.addStage(unit: 1, node: Scene3DNode(id: "st1", box: Box(100, 100, 400, 400), ink: "#FFFFFF", camera: .object(MarkOptions()), card: nil, canvas: CGSize(width: 1000, height: 800), look: nil))
        return stage
    }
    private func part() -> Part3DNode {
        var p: MarkOptions = [:]
        p["id"] = .string("st1p1")
        p["kind"] = .string("sphere")
        return Part3DNode(stage: "st1", part: .object(p))
    }
    @Test func aPartGrowsOnItsMarksClock() throws {
        let stage = adapter(now: 1)
        let spec = ResolvedSpec(name: .grow, duration: 0.3, begin: 5, curve: CubicBezier(0, 0, 1, 1))
        stage.addPart(unit: 2, node: part(), spec: spec)
        let model = try #require(stage.board?.stages["st1"])
        #expect(abs(model.buildEnd - 5.3) < 0.001)
        #expect(!stage.isSettled)
    }
    @Test func noSpecFallsBackToNow() throws {
        let stage = adapter(now: 1)
        stage.addPart(unit: 2, node: part(), spec: nil)
        let model = try #require(stage.board?.stages["st1"])
        #expect(abs(model.buildEnd - 1.65) < 0.001)
    }
}

/// C: the flag follows the canvas field on every feed, through a real engine.
@MainActor @Suite struct LoneSourcesFollowTheCanvasTests {
    private func marksAfterContinuing(hides: Bool) -> Int {
        let engine = ProgramCanvasEngine(environment: .init(clock: HostClock(), painter: CanvasPainter(textShaper: CoreTextShaper())))
        _ = engine.beginStream(width: 1000, scale: 1, w: 1000, h: 800, imageData: nil, hidesLoneSources: false)
        _ = engine.feed(code: "dot(1,1,2)\nsources(10,10,[{domain:'a.com'}])\n", done: true)
        _ = engine.continueStream()
        engine.setHidesLoneSources(hides)
        return engine.feed(code: "sources(10,60,[{domain:'b.com'}])\ndot(3,3,2)\n", done: true)?.marks ?? 0
    }
    @Test func aContinuedStreamReadsTheNewValue() {
        #expect(marksAfterContinuing(hides: true) < marksAfterContinuing(hides: false))
    }
}

@Suite struct FirstStatementTests {
    @Test func headSkipsWhitespaceSemicolonsAndComments() {
        #expect(FirstStatement.head(of: " ;\n// x\n/* y */ startOver();") == "startOver();")
        #expect(FirstStatement.head(of: "/* open") == "")
        #expect(FirstStatement.head(of: String(repeating: "a", count: 30)).count == 24)
        #expect(FirstStatement.head(of: "a\nb") == "a b")
    }
    @Test func displayChoice() {
        #expect(FirstStatement.display(code: "onScreen(2);", done: false, displayCount: 2) == .display(1))
        #expect(FirstStatement.display(code: "onScreen(2", done: false, displayCount: 2) == .undecided)
        #expect(FirstStatement.display(code: "onScreen(2", done: true, displayCount: 2) == .display(0))
        #expect(FirstStatement.display(code: "onScreen(9)", done: false, displayCount: 2) == .display(0))
        #expect(FirstStatement.display(code: "onScreen(x)", done: false, displayCount: 2) == .display(0))
        #expect(FirstStatement.display(code: "onS", done: false, displayCount: 2) == .undecided)
        #expect(FirstStatement.display(code: "onS", done: true, displayCount: 2) == .display(0))
        #expect(FirstStatement.display(code: "line(", done: false, displayCount: 2) == .display(0))
    }
    @Test func startOverDecision() {
        #expect(FirstStatement.continuation(code: "startOver();", done: false) == .startOver)
        #expect(FirstStatement.continuation(code: "start", done: false) == .undecided)
        #expect(FirstStatement.continuation(code: "start", done: true) == .buildOn)
        #expect(FirstStatement.continuation(code: "say('x')", done: false) == .buildOn)
    }
    @Test func historyScans() {
        #expect(FirstStatement.taskTitle(in: "task( 'Do it');") == "Do it")
        #expect(FirstStatement.waitsForUser("waitForUser ()"))
        #expect(!FirstStatement.waitsForUser("xwaitForUser()"))
    }
}

@Suite struct StaleDecisionTests {
    typealias I = StaleDecision.Input
    static let moves: [StaleReason] = [.click, .appSwitch, .spaceChange]
    static let others: [StaleReason] = [.scroll, .windowMoved, .windowClosed, .anotherWindowInFront]

    func input(told: Bool = false, notes: Bool = false, picture: Bool = true, live: Bool = true) -> I {
        I(defersUntilFirstLine: false, isStreamingNarration: told, hasLiveDrawing: live, isNotesOnly: notes, drawsPicture: picture)
    }

    // Table, row by row.
    @Test func beingToldAlwaysStays() {
        for reason in StaleReason.allCases {
            #expect(StaleDecision.step(for: reason, input(told: true)) == .stayAndRearm)
            let beforeFirst = I(defersUntilFirstLine: true, isStreamingNarration: false, hasLiveDrawing: true, isNotesOnly: false, drawsPicture: true)
            #expect(StaleDecision.step(for: reason, beforeFirst) == .stayAndRearm)
        }
    }
    @Test func finishedPicture() {
        for r in Self.moves { #expect(StaleDecision.step(for: r, input()) == .clear) }
        for r in Self.others { #expect(StaleDecision.step(for: r, input()) == .dropPointing) }
    }
    @Test func finishedNoPicture() {
        for r in StaleReason.allCases { #expect(StaleDecision.step(for: r, input(picture: false)) == .clear) }
    }
    @Test func finishedNotesOnly() {
        for r in Self.moves { #expect(StaleDecision.step(for: r, input(notes: true)) == .clear) }
        for r in Self.others { #expect(StaleDecision.step(for: r, input(notes: true)) == .stayAndRearm) }
    }
    @Test func userActedOnlyWhenNotToldForClickAndScroll() {
        #expect(StaleDecision.notesUserActed(.click, input()))
        #expect(StaleDecision.notesUserActed(.scroll, input()))
        #expect(!StaleDecision.notesUserActed(.click, input(told: true)))
        #expect(!StaleDecision.notesUserActed(.appSwitch, input()))
    }
    @Test func reasonTexts() {
        #expect(StaleReason.click.modelText == "the user clicked")
        #expect(StaleReason.anotherWindowInFront.rawValue == "another window in front")
        #expect(StaleReason.anotherWindowInFront.modelText == "a different window moved on top of it")
        #expect(StaleReason.spaceChange.modelText == "the user switched Spaces")
    }
}

@Suite struct StaleWindowRuleTests {
    let display = CGRect(x: 0, y: 0, width: 1000, height: 800)
    func win(_ n: Int, _ rect: CGRect, pid: Int32 = 7, layer: Int = 0) -> WatchedWindowInfo {
        WatchedWindowInfo(number: n, ownerPID: pid, layer: layer, bounds: rect)
    }
    @Test func quartzFrameFlipsAgainstFirstScreen() {
        #expect(StaleWindowRules.quartzFrame(CGRect(x: 0, y: 100, width: 10, height: 20), firstScreenHeight: 800) == CGRect(x: 0, y: 680, width: 10, height: 20))
    }
    @Test func topWindowFilters() {
        let small = win(1, CGRect(x: 0, y: 0, width: 159, height: 500))
        let short = win(2, CGRect(x: 0, y: 0, width: 500, height: 119))
        let otherPID = win(3, CGRect(x: 0, y: 0, width: 500, height: 500), pid: 9)
        let badLayer = win(4, CGRect(x: 0, y: 0, width: 500, height: 500), layer: 3)
        let offDisplay = win(5, CGRect(x: 900, y: 0, width: 500, height: 500))
        let good = win(6, CGRect(x: 0, y: 0, width: 160, height: 120))
        #expect(StaleWindowRules.topWindow(in: [small, short, otherPID, badLayer, offDisplay, good], pid: 7, display: display)?.number == 6)
    }
    @Test func pollResults() {
        let watched = win(1, CGRect(x: 10, y: 10, width: 500, height: 500))
        #expect(StaleWindowRules.pollResult(windows: [], watched: watched, pid: 7, display: display) == nil)
        #expect(StaleWindowRules.pollResult(windows: [win(2, CGRect(x: 0, y: 0, width: 9, height: 9))], watched: watched, pid: 7, display: display) == .windowClosed)
        #expect(StaleWindowRules.pollResult(windows: [win(1, CGRect(x: 14, y: 10, width: 500, height: 500))], watched: watched, pid: 7, display: display) == nil)
        #expect(StaleWindowRules.pollResult(windows: [win(1, CGRect(x: 14.5, y: 10, width: 500, height: 500))], watched: watched, pid: 7, display: display) == .windowMoved)
        let front = win(2, CGRect(x: 10, y: 10, width: 400, height: 400))
        #expect(StaleWindowRules.pollResult(windows: [front, watched], watched: watched, pid: 7, display: display) == .anotherWindowInFront)
        let tiny = win(2, CGRect(x: 10, y: 10, width: 200, height: 200))
        #expect(StaleWindowRules.pollResult(windows: [tiny, watched], watched: watched, pid: 7, display: display) == nil)
    }
    @Test func scrollAndScreenshotRules() {
        #expect(StaleWindowRules.scrollDelta(dx: 1, dy: -1, isPrecise: false) == 24)
        #expect(StaleWindowRules.scrollDelta(dx: 1, dy: -1, isPrecise: true) == 2)
        #expect(StaleWindowRules.isScreenshotUI(bundleID: "com.apple.ScreenCaptureUI", name: nil))
        #expect(StaleWindowRules.isScreenshotUI(bundleID: nil, name: "Screenshot"))
        #expect(!StaleWindowRules.isScreenshotUI(bundleID: "com.apple.finder", name: "Finder"))
        #expect(StaleWindowRules.ownEventTag == 0x4F484344)
    }
}

@Suite struct ClearingAndTimingTests {
    @Test func clearingMap() {
        for keep in ["ptt_start", "typed_submit", "detached_cursor_click_start"] { #expect(DrawingClearing.forInterrupt(keep) == .keep) }
        #expect(DrawingClearing.forInterrupt("escape_interrupt") == .fadeOut)
        for gone in ["overlay_hide:x", "point_none", "space_change", "app_switch"] { #expect(DrawingClearing.forInterrupt(gone) == .removeAtOnce) }
    }
    @Test func estimateClamp() {
        #expect(NarrationTiming.estimate("one") == 1.6)
        #expect(abs(NarrationTiming.estimate(Array(repeating: "w", count: 10).joined(separator: " ")) - 3.6) < 1e-9)
        #expect(NarrationTiming.estimate(Array(repeating: "w", count: 40).joined(separator: " ")) == 6)
    }
    @Test func textOnlyReveal() {
        // 10 words: estimate 3.6, min(2.88, max(0.6, 2.4)) = 2.4
        #expect(abs(NarrationTiming.textOnlyReveal(Array(repeating: "w", count: 10).joined(separator: " ")) - 2.4) < 1e-9)
        #expect(abs(NarrationTiming.textOnlyReveal("w") - 0.6) < 1e-9)
        #expect(abs(NarrationTiming.textOnlyHold("w") - 2.8) < 1e-9)
    }
    @Test func voiceCaption() {
        #expect(NarrationTiming.voiceCaptionReveal("hi") == 0.8)
        #expect(abs(NarrationTiming.voiceCaptionReveal(String(repeating: "a", count: 29)) - 2.0) < 1e-9)
        #expect(abs(NarrationTiming.voiceCaptionReveal(String(repeating: "a", count: 29), rate: 0.1) - 4.0) < 1e-9)
        #expect(NarrationTiming.voiceCaptionHold(reveal: 2) == 3)
    }
    @Test func failureLines() {
        typealias L = NarrationFailureLine
        // A stale screen: the screen-changed line, except after an app switch or a Space change.
        #expect(L.line(failure: nil, isStale: true, staleReason: .scroll, isBrainTurn: true) == L.screenChanged)
        #expect(L.line(failure: "x", isStale: true, staleReason: nil, isBrainTurn: false) == L.screenChanged)
        #expect(L.line(failure: nil, isStale: true, staleReason: .appSwitch, isBrainTurn: true) == nil)
        #expect(L.line(failure: nil, isStale: true, staleReason: .spaceChange, isBrainTurn: false) == nil)
        // One brain: nothing without a failure; HTTP 429 at the start is the rate limit; any other failure, no answer.
        #expect(L.line(failure: nil, isStale: false, staleReason: nil, isBrainTurn: true) == nil)
        #expect(L.line(failure: "HTTP 429 oops", isStale: false, staleReason: nil, isBrainTurn: true) == L.rateLimited)
        #expect(L.line(failure: "oops HTTP 429", isStale: false, staleReason: nil, isBrainTurn: true) == L.noAnswer)
        // The other lane: no failure, it didn't come through; a failure, it couldn't draw.
        #expect(L.line(failure: nil, isStale: false, staleReason: nil, isBrainTurn: false) == L.notThrough)
        #expect(L.line(failure: "HTTP 429", isStale: false, staleReason: nil, isBrainTurn: false) == L.noDrawing)
    }
    @Test func captionLayout() {
        #expect(CaptionLayout.maxWidth(panelWidth: 2000) == 780)
        #expect(CaptionLayout.maxWidth(panelWidth: 1000) == 700)
        #expect(CaptionLayout.cornerRadius(height: 20) == 10)
        #expect(CaptionLayout.cornerRadius(height: 80) == 18)
        #expect(CaptionLayout.plateSize(used: CGSize(width: 10.2, height: 20)) == CGSize(width: 55, height: 46))
        let starts = CaptionLayout.wordStarts(text: "ab cd", reveal: 3)
        #expect(starts.count == 2)
        #expect(starts[0].start == 0)
        #expect(abs(starts[1].start - 1.5) < 1e-9)
    }
}

@Suite struct AnnotationSessionTests {
    @Test func noStrokeBelowEightPoints() {
        var s = AnnotationSession()
        s.start(at: .zero)
        #expect(s.sample(CGPoint(x: 7.9, y: 0), at: 1) == .ignored)
        #expect(s.strokes.isEmpty)
        #expect(s.sample(CGPoint(x: 8, y: 0), at: 2) == .strokeStarted)
        #expect(s.strokes[0].points == [.zero, CGPoint(x: 8, y: 0)])
        #expect(s.strokes[0].pointTimes == [2, 2])
    }
    @Test func spacingAndEndTime() {
        var s = AnnotationSession()
        s.start(at: .zero)
        _ = s.sample(CGPoint(x: 10, y: 0), at: 1)
        #expect(s.sample(CGPoint(x: 11, y: 0), at: 1.1) == .updated)
        #expect(s.strokes[0].points.count == 2)
        #expect(s.strokes[0].endTime == 1)
        _ = s.sample(CGPoint(x: 11.5, y: 0), at: 1.2)
        #expect(s.strokes[0].points.count == 3)
        #expect(s.strokes[0].endTime == 1.2)
    }
    @Test func dwellRecordedOnLeavingOrEnd() {
        var s = AnnotationSession()
        s.start(at: .zero)
        _ = s.sample(CGPoint(x: 10, y: 0), at: 1)
        _ = s.sample(CGPoint(x: 15, y: 0), at: 1.4)
        #expect(s.strokes[0].dwellEvents.isEmpty)
        _ = s.sample(CGPoint(x: 23, y: 0), at: 1.5)  // 13 from anchor, 0.5 s
        #expect(s.strokes[0].dwellEvents.count == 1)
        #expect(s.strokes[0].dwellEvents[0].location == CGPoint(x: 10, y: 0))
        #expect(abs(s.strokes[0].dwellEvents[0].duration - 0.5) < 1e-9)
        _ = s.sample(CGPoint(x: 40, y: 0), at: 1.7)  // left after 0.2: too short
        #expect(s.strokes[0].dwellEvents.count == 1)
        s.end(at: 2.1)  // 0.4 at the last anchor
        #expect(s.strokes[0].dwellEvents.count == 2)
    }
    @Test func onlyOneStrokePerHoldAndEndKeepsIt() {
        var s = AnnotationSession()
        s.start(at: .zero)
        _ = s.sample(CGPoint(x: 10, y: 0), at: 1)
        _ = s.sample(CGPoint(x: 30, y: 0), at: 2)
        s.end(at: 3)
        #expect(s.sample(CGPoint(x: 90, y: 0), at: 4) == .ignored)
        #expect(s.strokes.count == 1)
        s.cancel()
        #expect(s.strokes.isEmpty)
    }
    @Test func inkAlive() {
        var s = AnnotationSession()
        s.start(at: .zero)
        _ = s.sample(CGPoint(x: 10, y: 0), at: 1)
        #expect(s.isInkAlive(now: 1.9))
        #expect(!s.isInkAlive(now: 2.1))
        #expect(!s.isInkAlive(now: 1.1, fade: 0))
    }
}

@Suite struct AnnotationGestureTests {
    let gesture = AnnotationGesture(screens: [CGRect(x: 0, y: 0, width: 1000, height: 1000)])

    func stroke(_ points: [CGPoint], dwell: [DwellEvent] = []) -> AnnotationStroke {
        AnnotationStroke(points: points, pointTimes: points.map { _ in 0 }, startTime: 0, endTime: 0, dwellEvents: dwell)
    }

    func circle(center: CGPoint, r: CGFloat) -> [CGPoint] {
        (0...40).map { CGPoint(x: center.x + r * cos(Double($0) / 40 * 2 * .pi), y: center.y + r * sin(Double($0) / 40 * 2 * .pi)) }
    }

    @Test func regions() {
        #expect(gesture.region(CGPoint(x: 500, y: 500)) == "center")
        #expect(gesture.region(CGPoint(x: 100, y: 500)) == "left")
        #expect(gesture.region(CGPoint(x: 900, y: 500)) == "right")
        #expect(gesture.region(CGPoint(x: 500, y: 900)) == "top")
        #expect(gesture.region(CGPoint(x: 500, y: 100)) == "bottom")
        #expect(gesture.region(CGPoint(x: 100, y: 900)) == "top-left")
        #expect(gesture.region(CGPoint(x: 900, y: 100)) == "bottom-right")
        // AppKit y up: ny = (1000 − 660)/1000 = 0.34 is middle, 661 → 0.339 top.
        #expect(gesture.region(CGPoint(x: 500, y: 660)) == "center")
        #expect(gesture.region(CGPoint(x: 500, y: 661)) == "top")
    }
    @Test func shapes() {
        #expect(AnnotationGesture.shape(of: [.zero]) == .scribble)
        #expect(AnnotationGesture.shape(of: [.zero, CGPoint(x: 0.5, y: 0.5)]) == .scribble)
        #expect(AnnotationGesture.shape(of: [.zero, CGPoint(x: 100, y: 10)]) == .line)
        #expect(AnnotationGesture.shape(of: circle(center: CGPoint(x: 500, y: 500), r: 100)) == .circle)
        let zig: [CGPoint] = [.zero, CGPoint(x: 100, y: 60), CGPoint(x: 40, y: 30), CGPoint(x: 200, y: 100)]
        #expect(AnnotationGesture.shape(of: zig) == .scribble)
    }
    @Test func sentences() {
        #expect(gesture.part(stroke([CGPoint(x: 100, y: 500), CGPoint(x: 900, y: 510)])) == "drew a line from the left toward the right")
        #expect(gesture.part(stroke([CGPoint(x: 400, y: 500), CGPoint(x: 600, y: 505)])) == "drew a line across the center area")
        #expect(gesture.part(stroke(circle(center: CGPoint(x: 500, y: 500), r: 100))) == "circled the center area")
        let dwell = stroke([CGPoint(x: 400, y: 500), CGPoint(x: 600, y: 505)], dwell: [
            DwellEvent(location: CGPoint(x: 100, y: 500), duration: 0.44), DwellEvent(location: CGPoint(x: 500, y: 500), duration: 1.26),
        ])
        #expect(gesture.part(dwell).hasSuffix(", pausing about 1.3s on the center"))
        #expect(gesture.sentence([stroke(circle(center: CGPoint(x: 500, y: 500), r: 100))]) == "While asking, the user circled the center area. Take this as precisely what they mean to point at.")
        #expect(gesture.sentence([stroke([.zero])]) == nil)
    }
    @Test func nonLineAppendsMovement() {
        let zig: [CGPoint] = [CGPoint(x: 100, y: 500), CGPoint(x: 400, y: 800), CGPoint(x: 300, y: 300), CGPoint(x: 900, y: 500)]
        #expect(gesture.part(stroke(zig)).hasSuffix(", moving from the left toward the right"))
    }
    @Test func smoothingKeepsEndsAndSampleCount() {
        let points = [CGPoint.zero, CGPoint(x: 25, y: 0), CGPoint(x: 50, y: 0)]
        let out = AnnotationSmoothing.smooth(points: points, times: [0, 1, 2])
        #expect(out.first?.point == .zero)
        #expect(abs((out.last?.point.x ?? 0) - 50) < 1e-6)
        #expect(out.count == 21)  // 1 + round(25/2.5) × 2
        #expect(abs((out.last?.time ?? 0) - 2) < 1e-9)
        let far = AnnotationSmoothing.smooth(points: [.zero, CGPoint(x: 1000, y: 0), CGPoint(x: 2000, y: 0)], times: [0, 1, 2])
        #expect(far.count == 1 + 48 * 2)
    }
    @Test func levels() {
        #expect(AnnotationSmoothing.alpha(at: 0, now: 0.5, fade: 1) == 0.5)
        #expect(AnnotationSmoothing.alpha(at: 0, now: 2, fade: 1) == 0)
        #expect(AnnotationSmoothing.level(1, 1) == 128)
        #expect(AnnotationSmoothing.level(0.5, 0.5) == 64)
    }
    @Test func harvestRules() {
        typealias H = AnnotationHarvest
        let bounds = CGRect(x: 100, y: 100, width: 100, height: 100)
        #expect(H.samplePoints(bounds: bounds, dwell: CGPoint(x: 95, y: 150)).count == 11)
        #expect(H.samplePoints(bounds: bounds, dwell: CGPoint(x: 91, y: 150)).count == 10)
        #expect(H.samplePoints(bounds: bounds, dwell: nil)[0] == CGPoint(x: 150, y: 150))
        let screen = [CGRect(x: 0, y: 0, width: 100, height: 100)]
        #expect(H.isHarvestable(bounds: CGRect(x: 0, y: 0, width: 80, height: 100), screens: screen))
        #expect(!H.isHarvestable(bounds: CGRect(x: 0, y: 0, width: 81, height: 100), screens: screen))
        #expect(H.roleNoun("AXPopUpButton") == "button")
        #expect(H.roleNoun("AXRow") == "table cell")
        #expect(H.roleNoun("AXWeird") == "element")
        #expect(H.truncate(String(repeating: "a", count: 121)).count == 121)
        #expect(H.truncate(String(repeating: "a", count: 120)).count == 120)
        #expect(H.cleanLabel(title: "My Doc - Pages", description: nil, windowTitle: "my doc") == nil)
        #expect(H.cleanLabel(title: " ", description: "Save", windowTitle: "x") == "Save")
        #expect(H.cleanURL("not a url") == nil)
        #expect(H.describe(.init(roleNoun: "link", label: "A", value: "B", url: "u://x", linkURL: "l://y")) == "a link \"A\" (value: \"B\") → u://x (linked from l://y)")
        let many = (0..<9).map { H.Element(roleNoun: "text", label: "\($0)") }
        #expect(H.collect(many + many).count == 6)
        #expect(H.collect([.init(roleNoun: "text")]).isEmpty)
        #expect(H.output([])  == nil)
        #expect(H.output([.init(roleNoun: "text", label: "A")])?.hasSuffix("a text \"A\".") == true)
    }
}

@Suite struct ScreenSamplerTests {
    @Test func decodesScreenshotForLumAndInk() throws {
        let pixels = try #require(ScreenshotDecoder.decode(jpeg(width: 40, height: 30, gray: 1), width: 40, height: 30))
        #expect(pixels.width == 40)
        #expect(pixels.luminance(x: 0, y: 0, w: 39, h: 29) > 0.9)
        #expect(pixels.ink(x: 0, y: 0, w: 39, h: 29) == "#15171C")
        #expect(pixels.busyness(x: 0, y: 0, w: 39, h: 29) < 0.01)
        let dark = try #require(ScreenshotDecoder.decode(jpeg(width: 40, height: 30, gray: 0.1), width: 40, height: 30))
        #expect(dark.ink(x: 0, y: 0, w: 39, h: 29) == "#FFFFFF")
    }
    @Test func invalidInputGivesNoPixels() {
        #expect(ScreenshotDecoder.decode(nil, width: 4, height: 4) == nil)
        #expect(ScreenshotDecoder.decode(Data([1, 2]), width: 4, height: 4) == nil)
        #expect(ScreenshotDecoder.decode(jpeg(width: 4, height: 4, gray: 1), width: 0, height: 4) == nil)
    }
    @Test func preferencesDefaults() throws {
        let defaults = try #require(UserDefaults(suiteName: "drawinghost.tests.\(UUID())"))
        let p = HostPreferences(defaults: defaults)
        #expect(!p.figuresFloat)
        #expect(!p.voiceCaptions)
        #expect(p.annotationEnabled)
        #expect(!p.disablesJavaScriptJIT)
        defaults.set(false, forKey: "HelpiiJavaScriptJIT")
        #expect(p.disablesJavaScriptJIT)
        var touched = false
        p.applyJavaScriptJITPreference { touched = getenv("JSC_useJIT") != nil }
        #expect(touched)
        #expect(getenv("JSC_useJIT") == nil)
    }
}
