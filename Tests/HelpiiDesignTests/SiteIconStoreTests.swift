import AppKit
import Testing
@testable import HelpiiDesign

@MainActor
@Suite struct SiteIconStoreTests {
    private static func pngData() -> Data {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.red.setFill()
            rect.fill()
            return true
        }
        return NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
    }

    @Test func hostsAreLowercasedAndBadLinksHaveNone() {
        #expect(HelpiiSiteIconStore.host(ofURLString: " https://WWW.Example.com/a?b=1 ") == "www.example.com")
        #expect(HelpiiSiteIconStore.host(ofURLString: "not a link") == nil)
        #expect(HelpiiSiteIconStore.host(ofURLString: "mailto:a@b.example") == nil)
    }

    @Test func withNoLoaderThereIsNoIcon() {
        let store = HelpiiSiteIconStore()
        #expect(store.icon(forHost: "example.com") == nil)
    }

    @Test func aHostIsAskedOnceAndItsIconArrives() async {
        let asked = AskedHosts()
        let data = Self.pngData()
        let store = HelpiiSiteIconStore(loader: { host in
            await asked.add(host)
            return host == "good.example" ? data : nil
        })
        #expect(store.icon(forHost: "good.example") == nil)
        #expect(store.icon(forHost: "good.example") == nil)
        #expect(store.icon(forHost: "bad.example") == nil)
        for _ in 0..<200 where store.icons["good.example"] == nil { try? await Task.sleep(nanoseconds: 5_000_000) }
        #expect(store.icon(forHost: "good.example") != nil)
        #expect(store.icon(forHost: "bad.example") == nil)
        #expect(await asked.hosts.sorted() == ["bad.example", "good.example"])
    }

    @Test func bytesThatAreNoPictureGiveNoIcon() async {
        let store = HelpiiSiteIconStore(loader: { _ in Data("<html>not found</html>".utf8) })
        _ = store.icon(forHost: "page.example")
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(store.icon(forHost: "page.example") == nil)
    }
}

private actor AskedHosts {
    var hosts: [String] = []
    func add(_ host: String) { hosts.append(host) }
}
