import AppKit
import Metal
import QuartzCore

/// Two movements over the window. A page put away folds into its place in the sidebar and unfolds when it comes back;
/// a new theme opens as a circle from where it was chosen. Metal is touched on the first fold and let go soon after the last.
final class EffectsView: NSView {
  static let tuckTime = 0.42, untuckTime = 0.38, revealTime = 0.5
  override var isFlipped: Bool { true }
  override func hitTest(_ p: NSPoint) -> NSView? { nil }

  private var folder: Folder?, still: CALayer?, link: CADisplayLink?, rest: DispatchWorkItem?
  private var fold: (sheet: Folder.Sheet, start: Double, time: Double, back: Bool)?, done: (() -> Void)?, turn = 0
  private(set) var frames = 0

  override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; isHidden = true }
  required init?(coder: NSCoder) { nil }

  func tuck(_ page: CGImage, from: NSRect, to: NSRect, done: @escaping () -> Void) { play(page, from, to, back: false, done) }
  func untuck(_ page: CGImage, from: NSRect, to: NSRect, done: @escaping () -> Void) { play(page, to, from, back: true, done) }

  /// `old` stays on top while a hole grows in it from `p`.
  func reveal(_ old: CGImage, from p: NSPoint, done: @escaping () -> Void) {
    finish(); cover(old, bounds)
    guard !calm, let l = still else { fade(); return done() }
    let far = [NSPoint.zero, NSPoint(x: bounds.maxX, y: 0), NSPoint(x: 0, y: bounds.maxY), NSPoint(x: bounds.maxX, y: bounds.maxY)].map { hypot($0.x - p.x, $0.y - p.y) }.max()!
    func hole(_ r: CGFloat) -> CGPath { let c = CGMutablePath(); c.addRect(bounds); c.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)); return c }
    let mask = CAShapeLayer(); mask.frame = bounds; mask.fillRule = .evenOdd; mask.path = hole(far + 1); l.mask = mask
    let a = CABasicAnimation(keyPath: "path"); a.fromValue = hole(0.5); a.toValue = mask.path; a.duration = Self.revealTime; a.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.1, 1)
    mask.add(a, forKey: "reveal"); self.done = done; end(after: Self.revealTime)
  }

  private var calm: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
  /// `page` is where the picture lies flat; `slot` is where it goes.
  private func play(_ img: CGImage, _ page: NSRect, _ slot: NSRect, back: Bool, _ then: @escaping () -> Void) {
    finish()
    guard page.width > 40, page.height > 40, window != nil else { return then() }
    // The picture goes up at once; the first drawn frame takes its place a moment later.
    if !back { cover(img, page) }
    guard !calm, wake(), let s = folder?.sheet(img, page: page, slot: slot) else { fade(); return then() }
    let time = back ? Self.untuckTime : Self.tuckTime
    fold = (s, CACurrentMediaTime(), time, back); done = then; end(after: time + 0.25)
  }
  /// A covered window gets no frames; the end comes all the same.
  private func end(after s: Double) { turn += 1; let mine = turn; DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in if self?.turn == mine { self?.finish() } } }
  private func cover(_ img: CGImage, _ r: NSRect) {
    let l = CALayer(); CATransaction.begin(); CATransaction.setDisableActions(true)
    l.contents = img; l.frame = r; l.cornerRadius = r == bounds ? 0 : Look.card; l.masksToBounds = true
    still?.removeFromSuperlayer(); layer?.insertSublayer(l, at: 0); isHidden = false; still = l; CATransaction.commit()
  }
  private func fade() {
    guard let l = still else { return settle() }
    still = nil; CATransaction.begin(); CATransaction.setAnimationDuration(0.12); CATransaction.setCompletionBlock { [weak self] in l.removeFromSuperlayer(); self?.settle() }; l.opacity = 0; CATransaction.commit()
  }
  private func uncover() { CATransaction.begin(); CATransaction.setDisableActions(true); still?.removeFromSuperlayer(); CATransaction.commit(); still = nil }
  private func wake() -> Bool {
    rest?.cancel(); rest = nil
    if folder == nil { folder = Folder(); if let l = folder?.layer { layer?.addSublayer(l) } }
    guard let folder else { return false }
    CATransaction.begin(); CATransaction.setDisableActions(true); folder.fit(bounds, window?.backingScaleFactor ?? 2); CATransaction.commit()
    isHidden = false
    if link == nil { link = displayLink(target: self, selector: #selector(tick)); link?.add(to: .main, forMode: .common) }
    return true
  }
  @objc private func tick() {
    guard let f = fold else { return settle() }
    let t = (CACurrentMediaTime() - f.start) / f.time
    if t >= 1 { return finish() }
    if folder?.draw(f.sheet, Float(f.back ? 1 - t : t)) == true { frames += 1; if frames > 1, still != nil { uncover() } }
  }
  /// Ends the movement now, whatever the reason. `done` runs once.
  private func finish() {
    turn += 1; fold = nil; frames = 0; uncover()
    let d = done; done = nil; d?()
    settle()
  }
  private func settle() {
    guard fold == nil, still == nil else { return }
    link?.invalidate(); link = nil; isHidden = true
    rest?.cancel(); let w = DispatchWorkItem { [weak self] in self?.folder?.layer.removeFromSuperlayer(); self?.folder = nil }
    rest = w; DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: w)
  }
  var idle: Bool { link == nil && isHidden }
  var asleep: Bool { folder == nil }
  override func viewWillMove(toWindow w: NSWindow?) { super.viewWillMove(toWindow: w); if w == nil { finish() } }
}

/// The page as one soft sheet: a grid that narrows towards its slot and slides into it, nearest side first.
final class Folder {
  struct Sheet { let picture: MTLTexture, page, slot: NSRect }
  struct Uniforms { var view = SIMD2<Float>(), t: Float = 0, radius: Float = 0, page = SIMD4<Float>(), slot = SIMD4<Float>() }
  static let columns = 128
  let layer = CAMetalLayer()
  private let device: MTLDevice, queue: MTLCommandQueue, pipe: MTLRenderPipelineState
  private var size = CGSize.zero

  init?() {
    guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue(), let lib = d.makeDefaultLibrary() else { return nil }
    let p = MTLRenderPipelineDescriptor(); p.vertexFunction = lib.makeFunction(name: "sheetV"); p.fragmentFunction = lib.makeFunction(name: "sheetF")
    let c = p.colorAttachments[0]!; c.pixelFormat = .bgra8Unorm; c.isBlendingEnabled = true
    c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
    guard let made = try? d.makeRenderPipelineState(descriptor: p) else { return nil }
    device = d; queue = q; pipe = made
    layer.device = d; layer.pixelFormat = .bgra8Unorm; layer.isOpaque = false; layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
  }
  func fit(_ b: CGRect, _ k: CGFloat) {
    layer.frame = b; layer.contentsScale = k; size = b.size
    let px = CGSize(width: max(1, b.width * k), height: max(1, b.height * k))
    if layer.drawableSize != px { layer.drawableSize = px }
  }
  func sheet(_ img: CGImage, page: NSRect, slot: NSRect) -> Sheet? {
    let w = min(img.width, 4096), h = max(1, img.height * w / img.width)
    let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: true); td.usage = [.shaderRead]
    guard let tex = device.makeTexture(descriptor: td),
      let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
    c.interpolationQuality = .low; c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: c.data!, bytesPerRow: w * 4)
    if let b = queue.makeCommandBuffer(), let e = b.makeBlitCommandEncoder() { e.generateMipmaps(for: tex); e.endEncoding(); b.commit() }
    return Sheet(picture: tex, page: page, slot: slot)
  }
  /// `t` runs from 0, flat, to 1, put away.
  func draw(_ s: Sheet, _ t: Float) -> Bool {
    guard let d = layer.nextDrawable() else { return false }
    return render(s, t, to: d.texture) { $0.present(d) } != nil
  }
  @discardableResult
  func render(_ s: Sheet, _ t: Float, to out: MTLTexture, before: (MTLCommandBuffer) -> Void) -> MTLCommandBuffer? {
    let p = MTLRenderPassDescriptor(), a = p.colorAttachments[0]!; a.texture = out; a.loadAction = .clear; a.storeAction = .store; a.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
    guard let b = queue.makeCommandBuffer(), let e = b.makeRenderCommandEncoder(descriptor: p) else { return nil }
    func four(_ r: NSRect) -> SIMD4<Float> { [Float(r.minX), Float(r.minY), Float(r.width), Float(r.height)] }
    var u = Uniforms(view: [Float(size.width), Float(size.height)], t: t, radius: Float(Look.card), page: four(s.page), slot: four(s.slot))
    e.setRenderPipelineState(pipe); e.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0); e.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0); e.setFragmentTexture(s.picture, index: 0)
    e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: Self.columns * 2)
    e.endEncoding(); before(b); b.commit(); return b
  }
}
