import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Testing
@testable import SystemContext

@MainActor
final class FakeWindow: CapturePolicyWindow {
    let captureWindowNumber: Int
    var captureSharing = WindowSharing.none
    init(_ n: Int) { captureWindowNumber = n }
}

@MainActor
@Suite struct CapturePolicyTests {
    @Test func effectTable() {
        let chrome = FakeWindow(1), cursor = FakeWindow(2), standalone = FakeWindow(3)
        let policy = WindowCapturePolicy { [chrome, cursor, standalone] }
        policy.assign(chrome, role: .ambientChrome)
        policy.assign(cursor, role: .cursorChromeHiddenFromOwnCapture)
        policy.assign(standalone, role: .standalonePanel)
        #expect(chrome.captureSharing == .none && cursor.captureSharing == .none && standalone.captureSharing == .readOnly)
        policy.setShowInRecordings(true)
        #expect(chrome.captureSharing == .readOnly && cursor.captureSharing == .readOnly && standalone.captureSharing == .readOnly)
        #expect(policy.ownCaptureExclusionIDs == [2])
    }

    @Test func reassigningMovesBetweenSets() {
        let w = FakeWindow(9)
        let policy = WindowCapturePolicy { [w] }
        policy.assign(w, role: .standalonePanel)
        policy.assign(w, role: .cursorChromeHiddenFromOwnCapture)
        #expect(w.captureSharing == .none)
        #expect(policy.ownCaptureExclusionIDs == [9])
        policy.assign(w, role: .ambientChrome)
        #expect(policy.ownCaptureExclusionIDs.isEmpty)
    }

    @Test func temporarySetAndWeakness() {
        let w = FakeWindow(4)
        let policy = WindowCapturePolicy { [] }
        policy.setTemporarilyExcluded(w, true)
        #expect(policy.ownCaptureExclusionIDs == [4])
        policy.setTemporarilyExcluded(w, false)
        #expect(policy.ownCaptureExclusionIDs.isEmpty)
        do {
            let gone = FakeWindow(5)
            policy.assign(gone, role: .cursorChromeHiddenFromOwnCapture)
        }
        #expect(policy.ownCaptureExclusionIDs.isEmpty, "weak tables")
    }

    @Test func panelRoles() {
        #expect(WindowCapturePolicy.Panel.notch.role == .ambientChrome)
        #expect(WindowCapturePolicy.Panel.placeDetail.role == .ambientChrome)
        #expect(WindowCapturePolicy.Panel.overlay.role == .cursorChromeHiddenFromOwnCapture)
        #expect(WindowCapturePolicy.Panel.permissionGuide.role == .cursorChromeHiddenFromOwnCapture)
        #expect(WindowCapturePolicy.Panel.onboardingTutorial.role == .standalonePanel)
        #expect(WindowCapturePolicy.Panel.allCases.filter { $0.role == .standalonePanel }.count == 4)
        #expect(WindowCapturePolicy.Panel.allCases.filter { $0.role == .ambientChrome }.count == 2)
        #expect(WindowCapturePolicy.Panel.allCases.filter { $0.role == .cursorChromeHiddenFromOwnCapture }.count == 14)
    }
}

@Suite struct CaptureGeometryTests {
    @Test func longEdgeRule() {
        let big = CGRect(x: 0, y: 0, width: 3000, height: 1000)
        let small = CGRect(x: 0, y: 0, width: 1000, height: 500)
        let mid = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        #expect(CaptureGeometry.longEdge(highResolution: false, frame: big) == 1280)
        #expect(CaptureGeometry.longEdge(highResolution: true, frame: big) == 2000)
        #expect(CaptureGeometry.longEdge(highResolution: true, frame: small) == 1280)
        #expect(CaptureGeometry.longEdge(highResolution: true, frame: mid) == 1728)
    }

    @Test func requestSizes() {
        let land = CaptureGeometry.requestSize(highResolution: false, frame: CGRect(x: 0, y: 0, width: 1600, height: 1000))
        #expect(land.width == 1280 && land.height == 800)
        let port = CaptureGeometry.requestSize(highResolution: false, frame: CGRect(x: 0, y: 0, width: 1000, height: 1600))
        #expect(port.height == 1280 && port.width == 800)
        let square = CaptureGeometry.requestSize(highResolution: false, frame: CGRect(x: 0, y: 0, width: 1000, height: 1000))
        #expect(square.width == 1280 && square.height == 1280)
    }

    @Test func labels() {
        #expect(CaptureGeometry.label(index: 0, count: 1, isCursorScreen: false) == "the user's screen (the cursor is on it)")
        #expect(CaptureGeometry.label(index: 0, count: 2, isCursorScreen: true) == "screen 1 of 2 — cursor is on this screen (primary focus)")
        #expect(CaptureGeometry.label(index: 1, count: 2, isCursorScreen: false) == "screen 2 of 2 — secondary screen")
    }

    @Test func regionPlan() {
        let display = CGRect(x: 500, y: 500, width: 1000, height: 800)
        let plan = CaptureGeometry.regionPlan(displayFrame: display, region: CGRect(x: 100, y: 100, width: 400, height: 200), maxPixelLongEdge: 1600, backingScale: nil)
        #expect(plan == .init(sourceRect: CGRect(x: 100, y: 100, width: 400, height: 200), width: 800, height: 400), "fallback scale 2, no upscale")
        let large = CaptureGeometry.regionPlan(displayFrame: display, region: CGRect(x: 0, y: 0, width: 1000, height: 500), maxPixelLongEdge: 1600, backingScale: 2)
        #expect(large?.width == 1600 && large?.height == 800)
        let flipped = CaptureGeometry.regionPlan(displayFrame: display, region: CGRect(x: 110, y: 110, width: -10, height: -10), maxPixelLongEdge: 1600, backingScale: 1)
        #expect(flipped?.sourceRect == CGRect(x: 100, y: 100, width: 10, height: 10), "standardized")
        #expect(CaptureGeometry.regionPlan(displayFrame: display, region: CGRect(x: 999, y: 0, width: 100, height: 100), maxPixelLongEdge: 1600, backingScale: 1) == nil, "under 2 wide")
        #expect(CaptureGeometry.regionPlan(displayFrame: display, region: CGRect(x: 5000, y: 0, width: 100, height: 100), maxPixelLongEdge: 1600, backingScale: 1) == nil)
    }

    @Test func samplerSize() {
        let s = CaptureGeometry.samplerSize(display: .init(displayID: 1, frame: .zero, width: 1920, height: 1080))
        #expect(s.width == 192 && s.height == 108)
        #expect(CaptureGeometry.samplerSize(display: .init(displayID: 1, frame: .zero, width: 100000, height: 1)).height == 1)
    }

    @Test func errors() {
        #expect(CompanionCaptureError.noDisplay.code == -1)
        #expect(CompanionCaptureError.noDisplay.domain == "CompanionScreenCapture")
        #expect(CompanionCaptureError.nothingCaptured.localizedDescription == "Failed to capture any screen")
        #expect(CompanionCaptureError.regionOutside.code == -3)
        #expect(CompanionCaptureError.unreadableSample.code == -4)
    }
}

@MainActor
final class FakeBackend: ScreenCaptureBackend {
    var mouseLocation = CGPoint(x: 10, y: 10)
    var ownBundleIdentifier: String? = "me"
    var snapshot = ShareableSnapshot(displays: [], windows: [])
    var requests: [CaptureRequest] = []
    var qualities: [Double] = []
    var failure: Error?
    var nilDataDisplays: Set<UInt32> = []
    func shareableContent() async throws -> ShareableSnapshot { snapshot }
    func captureJPEG(_ request: CaptureRequest, in content: ShareableSnapshot, quality: Double) async throws -> CapturedJPEG {
        if let failure { throw failure }
        requests.append(request)
        qualities.append(quality)
        return .init(data: nilDataDisplays.contains(request.displayID) ? nil : Data([1]), pixelWidth: request.width, pixelHeight: request.height)
    }
    func captureGray(_ request: CaptureRequest, in content: ShareableSnapshot) async throws -> GrayFrame? {
        requests.append(request)
        return .init(width: 1, height: 1, bytes: [0])
    }
}

@MainActor
@Suite struct CaptureServiceTests {
    let left = CaptureDisplayInfo(displayID: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 500), width: 1000, height: 500,
                                  screenFrame: CGRect(x: 0, y: 0, width: 1000, height: 500), backingScale: 2, isMainScreen: true)
    let right = CaptureDisplayInfo(displayID: 2, frame: CGRect(x: 1000, y: 0, width: 800, height: 1000), width: 800, height: 1000,
                                   screenFrame: CGRect(x: 1000, y: 0, width: 800, height: 1000))

    func service(_ b: FakeBackend, ids: Set<UInt32> = [7, 8]) -> CompanionScreenCaptureService {
        CompanionScreenCaptureService(backend: b, exclusionIDs: { ids })
    }

    @Test func cursorDisplayFirstWithLabelsAndExclusions() async throws {
        let b = FakeBackend()
        b.mouseLocation = CGPoint(x: 1200, y: 100)
        b.snapshot = .init(displays: [left, right], windows: [.init(windowID: 7, bundleIdentifier: "me"),
                                                              .init(windowID: 9, bundleIdentifier: "me"),
                                                              .init(windowID: 8, bundleIdentifier: "other")])
        let shots = try await service(b).captureAll(highResolution: false)
        #expect(shots.map(\.label) == ["screen 1 of 2 — cursor is on this screen (primary focus)", "screen 2 of 2 — secondary screen"])
        #expect(shots[0].isCursorScreen && !shots[1].isCursorScreen)
        #expect(b.requests[0].displayID == 2)
        #expect(b.requests[0].excludedWindowIDs == [7], "own bundle and in the exclusion set only")
        #expect(b.requests[0].showsCursor == nil, "not set for this capture")
        #expect(b.requests[0].height == 1280 && b.requests[0].width == 1024)
        #expect(Set(b.qualities) == [0.8])
        #expect(shots[0].displayWidthInPoints == 800 && shots[0].screenshotHeightInPixels == 1280)
    }

    @Test func singleDisplayLabelAndEmptyThrows() async throws {
        let b = FakeBackend()
        b.snapshot = .init(displays: [left], windows: [])
        #expect(try await service(b).captureAll(highResolution: false)[0].label == "the user's screen (the cursor is on it)")
        b.snapshot = .init(displays: [], windows: [])
        await #expect(throws: CompanionCaptureError.noDisplay) { try await service(b).captureAll(highResolution: false) }
    }

    @Test func encodeFailureSkipsThenThrowsWhenNothingLeft() async throws {
        let b = FakeBackend()
        b.snapshot = .init(displays: [left, right], windows: [])
        b.nilDataDisplays = [2]
        let shots = try await service(b).captureAll(highResolution: false)
        #expect(shots.count == 1)
        #expect(shots[0].label == "screen 1 of 2 — cursor is on this screen (primary focus)")
        b.nilDataDisplays = [1, 2]
        await #expect(throws: CompanionCaptureError.nothingCaptured) { try await service(b).captureAll(highResolution: false) }
    }

    @Test func wrapperReturnsEmpty() async {
        let b = FakeBackend()
        b.snapshot = .init(displays: [left], windows: [])
        b.failure = CompanionCaptureError.noDisplay
        #expect(await service(b).captureAllOrEmpty(highResolution: true).isEmpty)
    }

    @Test func unmappedDisplayUsesOwnSize() async throws {
        let b = FakeBackend()
        b.mouseLocation = CGPoint(x: 5, y: 5)
        b.snapshot = .init(displays: [.init(displayID: 3, frame: CGRect(x: 0, y: 0, width: 10, height: 10), width: 2000, height: 1000)], windows: [])
        let shot = try await service(b).captureAll(highResolution: true)[0]
        #expect(shot.displayFrame == CGRect(x: 0, y: 0, width: 2000, height: 1000))
        #expect(b.requests[0].width == 2000 && b.requests[0].height == 1000)
    }

    @Test func regionUsesQualityAndMatchedScale() async throws {
        let b = FakeBackend()
        b.snapshot = .init(displays: [right, left], windows: [])
        let out = try await service(b).captureRegion(displayFrame: left.screenFrame!, region: CGRect(x: 0, y: 0, width: 100, height: 50), maxPixelLongEdge: 1600)
        #expect(b.requests[0].displayID == 1)
        #expect(b.requests[0].sourceRect == CGRect(x: 0, y: 0, width: 100, height: 50))
        #expect(b.qualities == [0.85])
        #expect(out.width == 200 && out.height == 100)
        await #expect(throws: CompanionCaptureError.regionOutside) {
            try await service(b).captureRegion(displayFrame: left.screenFrame!, region: CGRect(x: 5000, y: 0, width: 10, height: 10), maxPixelLongEdge: 1600)
        }
        b.nilDataDisplays = [1]
        await #expect(throws: CompanionCaptureError.regionEncodeFailed) {
            try await service(b).captureRegion(displayFrame: left.screenFrame!, region: CGRect(x: 0, y: 0, width: 10, height: 10), maxPixelLongEdge: 1600)
        }
    }

    @Test func screenContentProbe() async {
        let b = FakeBackend()
        b.snapshot = .init(displays: [left], windows: [.init(windowID: 7, bundleIdentifier: "me")])
        #expect(await service(b).probeScreenContent())
        #expect(b.requests[0].width == 320 && b.requests[0].height == 240 && b.requests[0].excludedWindowIDs.isEmpty)
        b.failure = CompanionCaptureError.noDisplay
        #expect(await !service(b).probeScreenContent())
    }

    @Test func samplerExcludesAllOwnWindowsAndHidesCursor() async throws {
        let b = FakeBackend()
        b.snapshot = .init(displays: [left, right], windows: [.init(windowID: 1, bundleIdentifier: "me"), .init(windowID: 2, bundleIdentifier: "me"), .init(windowID: 3, bundleIdentifier: "x")])
        let sampler = try await service(b, ids: []).makeSampler(x: 1100, y: 10)
        _ = try await sampler.sample()
        #expect(b.requests[0].displayID == 2)
        #expect(b.requests[0].excludedWindowIDs == [1, 2])
        #expect(b.requests[0].showsCursor == false)
        #expect(b.requests[0].width == 192 && b.requests[0].height == 240)
        b.requests = []
        _ = try await service(b).makeSampler(x: -1, y: -1).sample()
        #expect(b.requests[0].displayID == 1, "falls to the main screen")
        b.snapshot = .init(displays: [], windows: [])
        await #expect(throws: CompanionCaptureError.noDisplayToSample) { try await service(b).makeSampler(x: 0, y: 0) }
    }
}

@Suite struct FrameDiffTests {
    @Test func toleranceIsThirteen() {
        #expect(FrameComparison.diff([100], [112]) == 0, "12 is unchanged")
        #expect(FrameComparison.diff([100], [113]) == 1)
        #expect(FrameComparison.diff([113], [100]) == 1)
        #expect(FrameComparison.diff([0, 0, 0, 0], [0, 0, 0, 200]) == 0.25)
    }
    @Test func mismatchOrEmptyIsOne() {
        #expect(FrameComparison.diff([], []) == 1)
        #expect(FrameComparison.diff([1], [1, 2]) == 1)
    }

    func jpeg(gray: UInt8, width: Int = 64, height: Int = 64) -> Data {
        var bytes = [UInt8](repeating: gray, count: width * height)
        let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        let image = context.makeImage()!
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }

    @Test func storedJPEGComparison() {
        #expect(FrameComparison.isSameFrame(threshold: 0.005, jpegA: jpeg(gray: 100), jpegB: jpeg(gray: 105)))
        #expect(!FrameComparison.isSameFrame(threshold: 0.03, jpegA: jpeg(gray: 100), jpegB: jpeg(gray: 200)))
        #expect(!FrameComparison.isSameFrame(threshold: 1, jpegA: jpeg(gray: 100), jpegB: jpeg(gray: 100, height: 32)), "size differs")
        #expect(!FrameComparison.isSameFrame(threshold: 1, jpegA: Data([1, 2]), jpegB: jpeg(gray: 100)))
        #expect(FrameComparison.grayThumbnail(jpeg: jpeg(gray: 100, width: 400, height: 200))?.width == 192)
    }
}

@MainActor
final class ScriptedSampler: SettleSampling {
    var frames: [[UInt8]?]
    var index = 0
    init(_ frames: [[UInt8]?]) { self.frames = frames }
    func sample() async throws -> GrayFrame? {
        defer { index += 1 }
        let f = index < frames.count ? frames[index] : frames.last ?? nil
        guard let f else { throw CompanionCaptureError.unreadableSample }
        return GrayFrame(width: f.count, height: 1, bytes: f)
    }
}

@MainActor
@Suite struct SettleWaitTests {
    let a: [UInt8] = [0, 0, 0, 0]
    let b: [UInt8] = [200, 200, 200, 200]

    func run(_ frames: [[UInt8]?], fallback: Double = 0.9) async -> (ScreenSettleWait.Outcome, ManualClock, TimeInterval) {
        let clock = ManualClock(auto: true)
        let start = clock.now()
        let sampler = ScriptedSampler(frames)
        let outcome = await ScreenSettleWait(clock: clock).wait(fallbackDelay: fallback) { sampler }
        return (outcome, clock, clock.now().timeIntervalSince(start))
    }

    @Test func changedThenStableSettlesAfterTwoStable() async {
        let (outcome, clock, _) = await run([a, b, b, b])
        #expect(outcome == .settled(samples: 3, changed: true))
        #expect(clock.sleeps == [0.25, 0.15, 0.15])
    }

    @Test func unchangedWaitsUntilOnePointFive() async {
        let (outcome, _, elapsed) = await run([a])
        guard case .settled(_, let changed) = outcome else { Issue.record("\(outcome)"); return }
        #expect(!changed)
        #expect(elapsed >= 1.5 && elapsed < 1.65)
    }

    @Test func constantlyChangingHitsCap() async {
        var frames: [[UInt8]?] = []
        for i in 0..<60 { frames.append(i % 2 == 0 ? a : b) }
        let (outcome, _, elapsed) = await run(frames)
        guard case .capReached = outcome else { Issue.record("\(outcome)"); return }
        #expect(elapsed >= 4.0 && elapsed < 4.15)
    }

    @Test func samplerFailureSleepsFallback() async {
        let clock = ManualClock(auto: true)
        let outcome = await ScreenSettleWait(clock: clock).wait(fallbackDelay: 0.6) { throw CompanionCaptureError.noDisplayToSample }
        #expect(outcome == .samplerUnavailable)
        #expect(clock.sleeps == [0.6])
        let (baseline, clock2, _) = await run([nil], fallback: 0.8)
        #expect(baseline == .samplerUnavailable)
        #expect(clock2.sleeps == [0.8])
    }

    @Test func midLoopFailureSleepsRemainder() async {
        let (outcome, clock, _) = await run([a, nil], fallback: 0.9)
        #expect(outcome == .sampleFailed)
        #expect(clock.sleeps.count == 2)
        #expect(abs(clock.sleeps[1] - 0.65) < 1e-9)
    }
}

final class FakeSession: TeardownCaptureSession {
    var teardownConnections: [AnyObject] = [NSObject()]
    var teardownInputs: [AnyObject] = [NSObject(), NSObject()]
    var teardownOutputs: [AnyObject] = [NSObject()]
    var removed = 0
    func teardownRemoveInput(_ input: AnyObject) { removed += 1 }
    func teardownRemoveOutput(_ output: AnyObject) { removed += 1 }
}

@Suite struct TeardownTests {
    @Test func removesAndDefersAll() {
        let s = FakeSession()
        var held: [AnyObject] = []
        CaptureSessionSafeTeardown.teardown(s) { held = $0 }
        #expect(s.removed == 3)
        #expect(held.count == 4)
        #expect(CaptureSessionSafeTeardown.deferredReleaseSeconds == 3.0)
    }
}
