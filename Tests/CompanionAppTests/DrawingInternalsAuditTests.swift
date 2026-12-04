import AppKit
import CoreGraphics
import Drawing3DStage
import DrawingHost
import DrawingMarks
import DrawingRender
import Foundation
import ImageIO
import Testing

@testable import CompanionApp

/// Audit round 2, drawing internals. Through the composition with fakes: no window, no capture, no sound.
@MainActor @Suite(.serialized) struct DrawingInternalsAuditTests {
    static let program = "```js\nsay('Look.');\nconst c = card(100,100,400,200,{title:'Notes'});\nnote('a',{in:c});\nconst b = button('Go on', {ask:'Why?'});\n```"

    private func drawn(_ recorder: SurfaceRecorder, configure: @escaping (inout CompanionSystem) -> Void = { _ in }) async -> CompanionRig {
        let rig = CompanionRig(replies: [FakeTransport.text(Self.program)]) {
            $0.canvasSurfaceFactory = recorder.factory
            configure(&$0)
        }
        rig.holdAndRelease()
        await rig.finishTurn()
        return rig
    }

    @Test func zoomIsCappedAtThreeAndNeedsARealCard() throws {
        let canvas = CGSize(width: 1000, height: 800)
        let small = try #require(CompanionCanvasSurfaces.fullScreenTransform(card: CGRect(x: 0, y: 0, width: 10, height: 10), canvas: canvas, pointsPerUnit: 1))
        #expect(small.k == 3)
        #expect(CompanionCanvasSurfaces.fullScreenTransform(card: CGRect(x: 0, y: 0, width: 0, height: 10), canvas: canvas, pointsPerUnit: 1) == nil)
        #expect(CompanionCanvasSurfaces.fullScreenTransform(card: CGRect(x: 0, y: 0, width: 10, height: 10), canvas: CGSize(width: 100, height: 100), pointsPerUnit: 1) == nil)
    }

    @Test func goingFullScreenDimsHidesAndComesBack() async throws {
        let recorder = SurfaceRecorder()
        let rig = await drawn(recorder)
        defer { rig.cleanUp() }
        let c = rig.composition!
        let surfaces = c.canvasSurfaces
        let painter = try #require(c.painter)
        let ids = painter.unitIDsForTest.sorted()
        let kept = Array(ids.prefix(1))
        let other = ids.dropFirst().first.flatMap { painter.layer(forUnit: $0) }
        let card = DraggableCard(box: Box(10, 10, 100, 100), marks: [0], units: kept, window: nil)
        let extra = painter.stageLayer.sublayers?.count ?? 0

        surfaces.windowButton(.fullScreen, card: card)
        #expect(surfaces.zoomedCardMarks == card.marks)
        let dim = try #require(painter.stageLayer.sublayers?.first)
        #expect(painter.stageLayer.sublayers?.count == extra + 1)
        #expect(dim.backgroundColor?.alpha == 0.42)
        if let other { #expect(other.isHidden || other.superlayer?.isHidden == true) }

        surfaces.windowButton(.fullScreen, card: card)
        #expect(surfaces.zoomedCardMarks == nil)
        if let other { #expect(!other.isHidden && other.superlayer?.isHidden != true) }
    }

    @Test func everyLiveButtonHidesForFullScreenAndComesBack() async throws {
        let recorder = SurfaceRecorder()
        let rig = await drawn(recorder)
        defer { rig.cleanUp() }
        let c = rig.composition!
        let surfaces = c.canvasSurfaces
        let box = CGRect(x: 0, y: 0, width: 10, height: 10)
        let own = FakeButton(button: ActionButton(title: "a", action: .dismiss), mark: 0, box: box, services: surfaces)
        let other = FakeButton(button: ActionButton(title: "b", action: .dismiss), mark: 99, box: box, services: surfaces)
        surfaces.adoptForTest([own, other])
        let card = DraggableCard(box: Box(10, 10, 100, 100), marks: [0], units: [], window: nil)
        surfaces.zoomCard(card)
        #expect(own.isHiddenForFullScreenCard && other.isHiddenForFullScreenCard)
        surfaces.zoomCardBack()
        #expect(!own.isHiddenForFullScreenCard && !other.isHiddenForFullScreenCard)
    }

    @Test func aPostedNotchSurfaceCoversAButton() async throws {
        let recorder = SurfaceRecorder()
        let rig = await drawn(recorder)
        defer { rig.cleanUp() }
        let surfaces = rig.composition.canvasSurfaces
        let under = FramedFakeButton(button: ActionButton(title: "a", action: .dismiss), mark: 0, box: .zero, services: surfaces)
        under.frame = CGRect(x: 100, y: 100, width: 50, height: 20)
        let clear = FramedFakeButton(button: ActionButton(title: "b", action: .dismiss), mark: 0, box: .zero, services: surfaces)
        clear.frame = CGRect(x: 500, y: 500, width: 50, height: 20)
        surfaces.adoptForTest([under, clear])
        let name = Notification.Name("helpiiNotchVisibleSurfacesDidChange")
        NotificationCenter.default.post(name: name, object: nil, userInfo: ["surfaces": [CGRect(x: 90, y: 90, width: 100, height: 40)]])
        #expect(await waitUntil { under.isCoveredByNotch })
        #expect(!clear.isCoveredByNotch)
        NotificationCenter.default.post(name: name, object: nil, userInfo: ["surfaces": [CGRect]()])
        #expect(await waitUntil { !under.isCoveredByNotch })
    }

    @Test func downloadNamesAreCleanDatedAndNew() {
        let date = Date(timeIntervalSince1970: 0)
        let folder = URL(fileURLWithPath: "/nowhere")
        let stamp: String = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            return f.string(from: date)
        }()
        let plain = CompanionCanvasSurfaces.downloadTarget(title: "a/b: \"c\"\n  d", folder: folder, date: date, exists: { _ in false })
        // Each banned character becomes a space and only the ends are trimmed, so inner runs stay.
        #expect(plain.lastPathComponent == "a b   c    d \(stamp).png")
        let empty = CompanionCanvasSurfaces.downloadTarget(title: "///", folder: folder, date: date, exists: { _ in false })
        #expect(empty.lastPathComponent == "HeyHelpii drawing \(stamp).png")
        var taken = Set(["/nowhere/t \(stamp).png", "/nowhere/t \(stamp) 2.png"])
        let third = CompanionCanvasSurfaces.downloadTarget(title: "t", folder: folder, date: date, exists: { taken.contains($0) })
        #expect(third.lastPathComponent == "t \(stamp) 3.png")
        taken = []
    }

    @Test func aCaptureCropsAtItsOwnScale() {
        let mapping = CanvasScreenMapping(displayFrame: CGRect(x: 0, y: 0, width: 1000, height: 500), canvasSize: CGSize(width: 2000, height: 1000))
        // Canvas 2000 wide, display 1000 points, capture 2000 pixels: one to one.
        #expect(CompanionCanvasSurfaces.captureCrop(card: Box(100, 50, 200, 100), mapping: mapping, imageWidth: 2000) == CGRect(x: 100, y: 50, width: 200, height: 100))
        #expect(CompanionCanvasSurfaces.captureCrop(card: Box(100, 50, 200, 100), mapping: mapping, imageWidth: 4000) == CGRect(x: 200, y: 100, width: 400, height: 200))
    }

    @Test func wordsGoThroughThePaintersWritePathAndFollowTheirBox() async throws {
        let recorder = SurfaceRecorder()
        let rig = await drawn(recorder)
        defer { rig.cleanUp() }
        let painter = try #require(rig.composition.painter)
        let words = CompanionStageWords(painter: painter)
        var strokes = 0
        let previous = painter.onPenStrokes
        painter.onPenStrokes = { strokes += $0.count; previous?($0) }
        let word = LabelWords.forTest(id: "l", lines: ["Heart"], x: 300, baseline: 200, fill: SIMD4(1, 1, 1, 1))
        words.paint([word], outerOrigin: .zero, now: 0)
        let units = painter.unitIDsForTest.filter { $0 >= 1_000_000_000 }
        #expect(units.count == 1)
        let unit = try #require(units.first)
        #expect(strokes > 0)  // The pen visits the label.
        let start = try #require(painter.positionOfUnit(unit))
        var moved = word
        moved.x += 7
        moved.baseline += 3
        words.paint([moved], outerOrigin: .zero, now: 1)
        #expect(painter.unitIDsForTest.filter { $0 >= 1_000_000_000 } == units)  // Written once.
        #expect(painter.positionOfUnit(unit) == CGPoint(x: start.x + 7, y: start.y + 3))
        words.paint([], outerOrigin: .zero, now: 2)
        #expect(painter.unitIDsForTest.filter { $0 >= 1_000_000_000 }.isEmpty)
    }

    @Test func aDownloadCapturesTheWindowWithOnlyTheCardAndSavesANewFile() async throws {
        let recorder = SurfaceRecorder()
        let context = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let shot = context.makeImage()!
        nonisolated(unsafe) var asked: [Int] = []
        let rig = await drawn(recorder) { system in
            system.captureCanvasWindow = { number in
                asked.append(number)
                return shot
            }
        }
        defer { rig.cleanUp() }
        let c = rig.composition!
        let surfaces = c.canvasSurfaces
        surfaces.canvasWindowNumber = { 7 }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("di2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        surfaces.downloadFolder = folder
        let painter = try #require(c.painter)
        let ids = painter.unitIDsForTest.sorted()
        let card = DraggableCard(box: Box(0, 0, 50, 50), marks: [0], units: Array(ids.prefix(1)), window: nil)

        var results: [Bool] = []
        surfaces.download(card) { results.append($0) }
        #expect(await waitUntil { results.count == 1 })
        #expect(results == [true])
        #expect(asked == [7])
        var again: [Bool] = []
        surfaces.download(card) { again.append($0) }
        #expect(await waitUntil { again.count == 1 })
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names.count == 2)  // Never overwrites: a new second or a number.
        #expect(names.allSatisfy { $0.hasPrefix("HeyHelpii drawing ") && $0.hasSuffix(".png") })
        #expect(ids.compactMap { painter.layer(forUnit: $0) }.allSatisfy { !$0.isHidden })  // Given back.
    }

    @Test func aFailedCaptureSavesNothingAndShowsNoTick() async throws {
        let recorder = SurfaceRecorder()
        let rig = await drawn(recorder) { $0.captureCanvasWindow = { _ in nil } }
        defer { rig.cleanUp() }
        let surfaces = rig.composition.canvasSurfaces
        surfaces.canvasWindowNumber = { 7 }
        var results: [Bool] = []
        surfaces.download(DraggableCard(box: Box(0, 0, 50, 50), marks: [0], units: [], window: nil)) { results.append($0) }
        #expect(await waitUntil { results.count == 1 })
        #expect(results == [false])
        #expect(surfaces.lastLog?.contains("card image unavailable") == true)
    }

    @Test func hexKeepsTheGlowTablesInk() {
        #expect(CompanionStageWords.hex(SIMD4(1, 1, 1, 1)) == "#FFFFFF")
        #expect(CompanionStageWords.hex(SIMD4(0, 0, 0, 1)) == "#000000")
    }
}

@MainActor final class FramedFakeButton: CompanionButtonPanel {
    var isRetired: Bool { false }
    let markIndex: Int?
    var frame = CGRect.zero
    var isCoveredByNotch = false
    var isHiddenForFullScreenCard = false
    init(button: ActionButton, mark: Int?, box: CGRect, services: any ActionButtonServices) { markIndex = mark }
    func show(above canvas: NSWindow?) {}
    func tearDown() {}
    var rideOrigin: CGPoint { .zero }
    func setRideOrigin(_ origin: CGPoint) {}
    var passThroughRect: CGRect { frame }
}

extension LabelWords {
    static func forTest(id: String, lines: [String], x: CGFloat, baseline: CGFloat, fill: SIMD4<Float>) -> LabelWords {
        LabelWords(id: id, lines: lines, x: x, baseline: baseline, anchor: .start, size: 20, fill: fill, start: 0, duration: 0.5)
    }
}

private func jpeg() -> Data {
    let context = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
    let image = context.makeImage()!
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
}

private final class Recording: @unchecked Sendable {
    let lock = NSLock()
    private var values: [String] = []
    func add(_ s: String) { lock.withLock { values.append(s) } }
    var all: [String] { lock.withLock { values } }
}

private struct CountingSearch: CompanionPhotoSearching {
    let log: Recording
    var answers: @Sendable (Int) -> [CompanionPhotoHit]
    func search(query: String) async throws -> [URL] { [] }
    func hits(query: String) async throws -> [CompanionPhotoHit] {
        log.add(query)
        return answers(log.all.count)
    }
}

private struct ScriptedLoader: CompanionPhotoLoading {
    let log: Recording
    var answer: @Sendable (URL) async throws -> Data
    func data(from url: URL) async throws -> Data { try await data(from: url, limit: 0, timeout: 0) }
    func data(from url: URL, limit: Int, timeout: Double) async throws -> Data {
        log.add("\(url.absoluteString) \(limit) \(timeout)")
        return try await answer(url)
    }
}

@MainActor @Suite struct PhotoChainAuditTests {
    let a = URL(string: "https://a.example.com/1.jpg")!
    let b = URL(string: "https://b.example.com/2.jpg")!

    private func image(_ provider: CompanionPhotoProvider, _ query: String) async -> CGImage? {
        await withCheckedContinuation { c in provider.image(for: query) { c.resume(returning: $0) } }
    }

    @Test func queriesParse() {
        #expect(CompanionPhotoQuery("favicon: GitHub.com").faviconHost == "github.com")
        let n = CompanionPhotoQuery("NoPeople: web: city at night")
        #expect(n.noPeople && n.isWeb && n.text == "city at night")
        let p = CompanionPhotoQuery("nopeople: page: https://x.example.com/a :: The Name")
        #expect(p.noPeople && p.page == URL(string: "https://x.example.com/a") && p.text == "The Name")
        #expect(CompanionPhotoQuery("cats").text == "cats")
    }

    @Test func aFaviconNeverSearchesAndComesBackGrey() async throws {
        let searched = Recording(), loaded = Recording()
        let data = jpeg()
        let provider = CompanionPhotoProvider(
            search: CountingSearch(log: searched, answers: { _ in [] }), loader: ScriptedLoader(log: loaded, answer: { _ in data }))
        let icon = try #require(await image(provider, "favicon: github.com"))
        #expect(searched.all.isEmpty)
        #expect(loaded.all.first?.hasPrefix("https://icons.duckduckgo.com/ip3/github.com.ico ") == true)
        let bytes = icon.dataProvider!.data! as Data
        #expect(bytes[0] == bytes[1] && bytes[1] == bytes[2])
    }

    @Test func prefixesLeaveTheSearchWords() async {
        let searched = Recording()
        let hit = a
        let data = jpeg()
        let provider = CompanionPhotoProvider(
            search: CountingSearch(log: searched, answers: { _ in [CompanionPhotoHit(full: hit)] }), loader: ScriptedLoader(log: Recording(), answer: { _ in data }), peopleTest: { _ in false })
        _ = await image(provider, "web: red fox")
        _ = await image(provider, "page: https://x.example.com/a :: Blue Whale")
        #expect(searched.all == ["red fox", "Blue Whale"])
    }

    @Test func noPeoplePassesOverAPicture() async {
        let hits = [CompanionPhotoHit(full: a), CompanionPhotoHit(full: b)]
        let notes = Recording()
        let data = jpeg()
        let provider = CompanionPhotoProvider(
            search: CountingSearch(log: Recording(), answers: { _ in hits }), loader: ScriptedLoader(log: Recording(), answer: { _ in data }), peopleTest: { _ in true },
            sleep: { _ in }, note: { notes.add($0) })
        let result = await image(provider, "nopeople: crowd")
        #expect(result == nil)
        #expect(notes.all.contains { $0.contains("passed over: it shows people") })
    }

    @Test func peopleThresholds() {
        #expect(CompanionPeopleTest.counts(faceHeight: 0.07) && !CompanionPeopleTest.counts(faceHeight: 0.06))
        #expect(CompanionPeopleTest.counts(humanConfidence: 0.6, area: 0.06))
        #expect(!CompanionPeopleTest.counts(humanConfidence: 0.5, area: 0.5) && !CompanionPeopleTest.counts(humanConfidence: 0.9, area: 0.05))
    }

    @Test func anEmptyAnswerAsksOnceMoreAfterADelay() async {
        let searched = Recording(), slept = Recording()
        let hit = a
        let data = jpeg()
        let provider = CompanionPhotoProvider(
            search: CountingSearch(log: searched, answers: { $0 == 1 ? [] : [CompanionPhotoHit(full: hit)] }), loader: ScriptedLoader(log: Recording(), answer: { _ in data }),
            sleep: { slept.add("\($0)") })
        let result = await image(provider, "cat")
        #expect(result != nil)
        #expect(searched.all.count == 2)
        #expect(slept.all == ["0.3"])
    }

    @Test func aSlowFirstHitDoesNotBlockTheNext() async {
        let hits = [CompanionPhotoHit(full: a), CompanionPhotoHit(full: b)]
        let first = a
        let data = jpeg()
        let slept = Recording()
        let provider = CompanionPhotoProvider(
            search: CountingSearch(log: Recording(), answers: { _ in hits }),
            loader: ScriptedLoader(log: Recording(), answer: { url in
                if url == first { try await Task.sleep(nanoseconds: 30_000_000_000) }
                return data
            }),
            sleep: { slept.add("\($0)") })
        let result = await image(provider, "cat")
        #expect(result != nil)
        #expect(slept.all == ["1.5"])
    }

    @Test func oneQueryIsOneLoad() async {
        let searched = Recording()
        let hit = a
        let data = jpeg()
        let provider = CompanionPhotoProvider(
            search: CountingSearch(log: searched, answers: { _ in [CompanionPhotoHit(full: hit)] }), loader: ScriptedLoader(log: Recording(), answer: { _ in data }))
        async let one = image(provider, "cat")
        async let two = image(provider, "cat")
        _ = await (one, two)
        #expect(searched.all.count == 1)
    }

    @Test func downloadsCarryTheirLimits() async {
        let loaded = Recording()
        let data = jpeg()
        let small = URL(string: "https://a.example.com/small.jpg")!
        let hit = CompanionPhotoHit(thumbnail: small, full: a)
        let got = await CompanionPhotoProvider.download(hit, loader: ScriptedLoader(log: loaded, answer: { _ in data }), graceSleep: { _ in })
        #expect(got != nil)
        #expect(loaded.all.contains { $0.contains("1.jpg 15000000 6.0") })
    }

    @Test func aFailedFullImageSettlesForTheSmallCopy() async {
        let small = URL(string: "https://a.example.com/small.jpg")!
        let full = a
        let data = jpeg()
        let hit = CompanionPhotoHit(thumbnail: small, full: full)
        let got = await CompanionPhotoProvider.download(hit, loader: ScriptedLoader(log: Recording(), answer: { url in
            if url == full { throw CompanionPhotoLoadError.badStatus }
            return data
        }), graceSleep: { _ in })
        #expect(got != nil)
    }

    @Test func theGuardRefusesNonPublicAddresses() {
        for bad in ["ftp://a.example.com/x", "https://user:pw@a.example.com/x", "https://a.intranet/x", "https://a.invalid/x", "https://a.onion/x", "https://a.corp/x", "https://a.lan/x", "https://a.home/x", "https://a.arpa/x", "https://a.test/x", "https://single/x", "https://127.0.0.1/x", "https://[::1]/x", "https://[fe80::1]/x", "https://[::ffff:10.0.0.1]/x", "https://169.254.1.1/x"] {
            #expect(!CompanionPhotoGuard.isPublic(URL(string: bad)!), "\(bad)")
        }
        #expect(CompanionPhotoGuard.isPublic(URL(string: "https://8.8.8.8/x")!))
    }

    @Test func aRedirectIsCheckedAgain() {
        #expect(!PhotoRedirectGuard.allows(URL(string: "http://192.168.0.2/x")))
        #expect(!PhotoRedirectGuard.allows(nil))
        #expect(PhotoRedirectGuard.allows(URL(string: "https://cdn.example.com/x")))
    }
}
