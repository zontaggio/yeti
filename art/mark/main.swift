import AppKit

/// Writes the mark and the app icon from the same shape the app draws. Run ./make.sh.
let out = URL(fileURLWithPath: CommandLine.arguments[1])
func rgb(_ v: Int) -> NSColor { NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
let ink = 0xF3F5F7, eyes = 0x5CD6F5, top = 0x23282E, bottom = 0x101316

func icon(_ px: Int) -> Data {
  let b = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: b)
  let k = CGFloat(px) / 1024, plate = NSRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k), p = NSBezierPath(roundedRect: plate, xRadius: 186 * k, yRadius: 186 * k)
  NSGradient(starting: rgb(top), ending: rgb(bottom))!.draw(in: p, angle: -90)
  // Small sizes give him more of the plate.
  let s = (px <= 32 ? 680 : 580) * k; YetiView.draw(in: NSRect(x: 512 * k - s / 2, y: 512 * k - s / 2 + 28 * k, width: s, height: s), rgb(ink), rgb(eyes))
  NSGraphicsContext.restoreGraphicsState(); return b.representation(using: .png, properties: [:])!
}
let set = out.appending(path: "Yeti.iconset"); try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for n in [16, 32, 128, 256, 512] { for x in [1, 2] { try! icon(n * x).write(to: set.appending(path: "icon_\(n)x\(n)\(x == 2 ? "@2x" : "").png")) } }
try! icon(512).write(to: out.appending(path: "icon.png"))

func svg(_ p: CGPath) -> String {
  var s = ""; let n = { (v: CGFloat) in String(format: "%g", (v * 100).rounded() / 100) }, q = { (p: CGPoint) in n(p.x) + " " + n(p.y) }
  p.applyWithBlock { e in let e = e.pointee, a = e.points
    switch e.type { case .moveToPoint: s += "M" + q(a[0]); case .addLineToPoint: s += "L" + q(a[0]); case .addQuadCurveToPoint: s += "Q" + q(a[0]) + " " + q(a[1]); case .addCurveToPoint: s += "C" + q(a[0]) + " " + q(a[1]) + " " + q(a[2]); default: s += "Z" } }
  return s
}
let dots = YetiView.eyeX.map { x in let r = YetiView.eye.boundingBox; return "<rect x=\"\(x + r.minX)\" y=\"\(YetiView.eyeY + r.minY)\" width=\"\(r.width)\" height=\"\(r.height)\" rx=\"\(r.width / 2)\"/>" }.joined()
try! """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" role="img" aria-label="Yeti">
<style>path{fill:#16191d}g{fill:#0e8fb3}@media(prefers-color-scheme:dark){path{fill:#f3f5f7}g{fill:#5cd6f5}}</style>
<path fill-rule="evenodd" d="\(svg(YetiView.shape))"/><g>\(dots)</g></svg>

""".write(to: out.appending(path: "yeti.svg"), atomically: true, encoding: .utf8)
