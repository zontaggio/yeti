import AppKit
import Metal

/// Draws the fold off screen, over the page that would be waiting beneath, one PNG per frame.
/// main <under.png> <page.png> <out folder> <top of the yeti in the sidebar, from the top>
let a = CommandLine.arguments, size = CGSize(width: 1240, height: 800), k = 2.0
func load(_ p: String) -> CGImage { NSImage(contentsOfFile: p)!.cgImage(forProposedRect: nil, context: nil, hints: nil)! }
let under = load(a[1]), window = load(a[2]), out = a[3]
let t0 = CACurrentMediaTime(); guard let folder = Folder() else { fatalError("no Metal, or default.metallib is not beside this program") }
print("first use: \(Int((CACurrentMediaTime() - t0) * 1000)) ms"); folder.fit(CGRect(origin: .zero, size: size), k)
let W = Int(size.width * k), H = Int(size.height * k), card = NSRect(x: 244, y: 8, width: 988, height: 784)
let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: W, height: H, mipmapped: false); td.usage = [.renderTarget]; td.storageMode = .shared
let target = folder.layer.device!.makeTexture(descriptor: td)!, scale = Double(window.width) / 1240
let page = window.cropping(to: CGRect(x: card.minX * scale, y: card.minY * scale, width: card.width * scale, height: card.height * scale))!
let block = YetiView(frame: NSRect(x: 0, y: 0, width: 22, height: 22)).face.offsetBy(dx: 15, dy: Double(a[4])!)
let sheet = folder.sheet(page, page: card, slot: block)!, count = Int(EffectsView.tuckTime * 60); var worst = 0.0
let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue, space = CGColorSpace(name: CGColorSpace.sRGB)!
for f in 0...count {
  let b = folder.render(sheet, Float(f) / Float(count), to: target) { _ in }!; b.waitUntilCompleted(); worst = max(worst, (b.gpuEndTime - b.gpuStartTime) * 1000)
  var d = [UInt8](repeating: 0, count: W * H * 4); target.getBytes(&d, bytesPerRow: W * 4, from: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0)
  let drawn = CGContext(data: &d, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: space, bitmapInfo: info)!.makeImage()!
  let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)!, r = CGRect(x: 0, y: 0, width: W, height: H)
  c.draw(under, in: r); c.draw(drawn, in: r)
  try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + String(format: "/%03d.png", f)))
}
print("slowest frame: \(String(format: "%.2f", worst)) ms of GPU")
