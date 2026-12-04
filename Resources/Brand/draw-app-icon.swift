import AppKit
import CoreGraphics

let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// Drawn y-down.
ctx.translateBy(x: 0, y: S); ctx.scaleBy(x: 1, y: -1)
func c(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}
// The body spans 80…944 of 1024, the macOS icon grid.
let body = CGRect(x: 80, y: 80, width: 864, height: 864)
let shape = CGPath(roundedRect: body, cornerWidth: 196, cornerHeight: 196, transform: nil)
ctx.saveGState()
ctx.addPath(shape); ctx.clip()
// The gradient: green to teal to blue, top-left to bottom-right.
let aurora = CGGradient(colorsSpace: cs, colors: [c(0x22C55E), c(0x14B8A6), c(0x3B82F6)] as CFArray, locations: [0, 0.5, 1])!
ctx.drawLinearGradient(aurora, start: CGPoint(x: 80, y: 80), end: CGPoint(x: 944, y: 944), options: [])
// A soft light in the top-left corner.
let glow = CGGradient(colorsSpace: cs, colors: [c(0xFFFFFF, 0.32), c(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 322, y: 270), startRadius: 0, endCenter: CGPoint(x: 322, y: 270), endRadius: 432, options: [])
ctx.restoreGState()
// The face. Two Control signs (⌃) for eyes and an Option sign (⌥) for the smile, drawn on a 100-unit grid over the body.
func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: body.minX + x * body.width / 100, y: body.minY + y * body.height / 100) }
let mark = CGMutablePath()
mark.move(to: p(24, 43)); mark.addLine(to: p(34, 33)); mark.addLine(to: p(44, 43))
mark.move(to: p(56, 43)); mark.addLine(to: p(66, 33)); mark.addLine(to: p(76, 43))
mark.move(to: p(28, 58)); mark.addLine(to: p(42, 58)); mark.addLine(to: p(57, 75)); mark.addLine(to: p(72, 75))
mark.move(to: p(55, 58)); mark.addLine(to: p(72, 58))
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: c(0x0B3A5C, 0.3))
ctx.addPath(mark); ctx.setStrokeColor(c(0xFFFFFF)); ctx.setLineWidth(body.width * 7 / 100); ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.strokePath()
let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
