import AppKit
import Foundation
import Testing
@testable import CompanionApp

/// `CompanionSiteIcons`: a site's own icon for link chips.
@Suite struct SiteIconTests {
    private final class Loader: CompanionPhotoLoading, @unchecked Sendable {
        var asked: [URL] = []
        var answers: [String: Data]
        init(_ answers: [String: Data]) { self.answers = answers }
        func data(from url: URL) async throws -> Data { try await data(from: url, limit: 0, timeout: 0) }
        func data(from url: URL, limit: Int, timeout: Double) async throws -> Data {
            asked.append(url)
            guard let data = answers[url.path] else { throw CompanionPhotoLoadError.badStatus }
            return data
        }
    }

    private static func png() -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }

    @Test func theSitesOwnIconIsTriedFirstThenItsTouchIcon() async {
        let icon = Self.png()
        let first = Loader(["/favicon.ico": icon])
        #expect(await CompanionSiteIcons.data(forHost: "example.com", loader: first) == icon)
        #expect(first.asked.map(\.absoluteString) == ["https://example.com/favicon.ico"])

        let second = Loader(["/favicon.ico": Data("<html>".utf8), "/apple-touch-icon.png": icon])
        #expect(await CompanionSiteIcons.data(forHost: "example.com", loader: second) == icon)
        #expect(second.asked.map(\.path) == ["/favicon.ico", "/apple-touch-icon.png"])

        let none = Loader([:])
        #expect(await CompanionSiteIcons.data(forHost: "example.com", loader: none) == nil)
    }

    @Test func aPrivateOrLocalHostIsNeverAsked() async {
        let loader = Loader(["/favicon.ico": Self.png()])
        for host in ["localhost", "192.168.1.10", "printer.local", "intranet"] {
            #expect(CompanionSiteIcons.urls(forHost: host).isEmpty)
            #expect(await CompanionSiteIcons.data(forHost: host, loader: loader) == nil)
        }
        #expect(loader.asked.isEmpty)
    }
}
