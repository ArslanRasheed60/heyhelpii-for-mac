import AppKit
import SwiftUI
import Testing
@testable import HelpiiDesign

@MainActor
@Test func debugPixels() {
    let a = render(HelpiiGelSwitch(isOn: .constant(true)).environment(\.isEnabled, true), colorScheme: .light, backdrop: .black)
    let b = render(HelpiiGelSwitch(isOn: .constant(true)).environment(\.isEnabled, false), colorScheme: .light, backdrop: .black)
    print("switch", a.color(x: 34, y: 12), b.color(x: 34, y: 12))
    print("switch gel", a.color(x: 12, y: 12), b.color(x: 12, y: 12))
    let layout = OffscreenLayout(
        Button {} label: { Image(systemName: "xmark") }.buttonStyle(DSIconButtonStyle(size: 32)).frame(width: 40, height: 40).background(Color.black).environment(\.colorScheme, .dark),
        size: CGSize(width: 40, height: 40)
    )
    layout.settle()
    let rep = layout.host.bitmapImageRepForCachingDisplay(in: layout.host.bounds)!
    layout.host.cacheDisplay(in: layout.host.bounds, to: rep)
    print("host rep", rep.pixelsWide, rep.pixelsHigh, rep.colorSpace, rep.colorAt(x: 10, y: 20) as Any, rep.colorAt(x: 10, y: 20)?.usingColorSpace(.sRGB) as Any)
    print("host outside", rep.colorAt(x: 1, y: 1) as Any)
    layout.close()
}
