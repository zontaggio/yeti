import AppKit

/// The yeti: one shape, a screen for a face, two eyes. The shape takes the ink of the theme and the eyes its accent.
/// All feeling is in the eyes. Drawn on a 64-unit square.
final class YetiView: NSView {
  enum Motion: CaseIterable { case hello, keep, wake, notFound }
  /// Eyes shut, while he keeps tabs.
  var resting = false { didSet { if resting != oldValue { pose() } } }
  /// Where a page goes when he takes it: his face.
  var face: NSRect { let k = side / 64; return NSRect(x: bounds.midX - 14.5 * k, y: bounds.midY - 6 * k, width: 29 * k, height: 20 * k) }

  private let stage = CALayer(), head = CAShapeLayer(), eyes = [CAShapeLayer(), CAShapeLayer()]
  private var side: CGFloat { min(bounds.width, bounds.height) }
  override var isFlipped: Bool { true }
  override var wantsUpdateLayer: Bool { true }
  override func hitTest(_ p: NSPoint) -> NSView? { nil }

  override init(frame: NSRect) {
    super.init(frame: frame); wantsLayer = true
    stage.bounds = CGRect(x: 0, y: 0, width: 64, height: 64); layer?.addSublayer(stage)
    head.path = Self.shape; stage.addSublayer(head)
    for (e, x) in zip(eyes, Self.eyeX) { e.path = Self.eye; e.position = CGPoint(x: x, y: Self.eyeY); stage.addSublayer(e) }
  }
  required init?(coder: NSCoder) { nil }
  override func layout() {
    super.layout(); quietly {
      stage.position = CGPoint(x: bounds.midX, y: bounds.midY); stage.setAffineTransform(CGAffineTransform(scaleX: side / 64, y: side / 64))
      let k = (window?.backingScaleFactor ?? 2) * max(1, side / 64); ([head] + eyes).forEach { $0.contentsScale = k }
    }
  }
  override func updateLayer() { quietly { head.fillColor = Look.ink.cgColor; eyes.forEach { $0.fillColor = Look.accent.cgColor } } }
  private func quietly(_ f: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); f(); CATransaction.commit() }
  private func pose() { quietly { eyes.forEach { $0.setAffineTransform(resting ? Self.shut : .identity) } } }

  // MARK: gestures

  private static let shut = CGAffineTransform(scaleX: 1.25, y: 0.24)
  /// Each one ends in the resting pose and may be cut short by the next.
  func play(_ m: Motion) {
    if resting, m == .hello { return }
    stage.removeAnimation(forKey: "nod"); eyes.forEach { $0.removeAnimation(forKey: "look") }
    if Look.still { return }
    func at(_ x: CGFloat, _ y: CGFloat, _ open: CGFloat = 1) -> CGAffineTransform { CGAffineTransform(translationX: x, y: y).scaledBy(x: open < 0.5 ? 1.25 : 1, y: open) }
    let shut = Self.shut, end = resting ? shut : .identity
    switch m {
    case .hello: look([(0, shut), (260, shut), (380, at(0, 0, 1.15)), (480, .identity), (900, .identity), (960, shut), (1040, .identity)]); nod([(0, 3), (260, 3), (440, -1), (600, 0)])
    case .keep: look([(0, .identity), (120, at(-3, 0)), (420, at(-3, 0)), (520, at(0, 2)), (620, shut), (760, end)]); nod([(0, 0), (420, 0), (560, 2.5), (760, 0)])
    case .wake: look([(0, shut), (120, at(0, 0, 1.2)), (240, at(3, -1)), (620, at(3, -1)), (760, end)]); nod([(0, 0), (140, -2.5), (360, 0)])
    case .notFound: look([(0, .identity), (140, at(-5, 0)), (460, at(-5, 0)), (620, at(5, 0)), (940, at(5, 0)), (1080, .identity), (1180, shut), (1260, .identity)])
    }
  }
  private func look(_ k: [(Double, CGAffineTransform)]) { eyes.forEach { $0.add(track("transform", k.map { ($0.0, NSValue(caTransform3D: CATransform3DMakeAffineTransform($0.1))) }), forKey: "look") } }
  private func nod(_ k: [(Double, CGFloat)]) { let a = track("position.y", k.map { ($0.0, NSNumber(value: $0.1 * side / 64)) }); a.isAdditive = true; stage.add(a, forKey: "nod") }
  private func track(_ path: String, _ k: [(Double, NSValue)]) -> CAKeyframeAnimation {
    let a = CAKeyframeAnimation(keyPath: path), end = k.last!.0
    a.values = k.map(\.1); a.keyTimes = k.map { NSNumber(value: $0.0 / end) }; a.duration = end / 1000
    a.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: k.count - 1); return a
  }

  // MARK: the drawing

  static let eyeX: [CGFloat] = [26, 38], eyeY: CGFloat = 36
  static let eye = CGPath(roundedRect: CGRect(x: -2.1, y: -4.25, width: 4.2, height: 8.5), cornerWidth: 2.1, cornerHeight: 2.1, transform: nil)
  static let shape: CGPath = {
    let head = path("M 32 13 C 47 13 53 19 53 34 C 53 50 46 57 32 57 C 18 57 11 50 11 34 C 11 19 17 13 32 13 Z")
    let left = path("M 22 16 C 15 17 11.5 14.5 11 10.5 C 10.6 8 7.6 7.8 6.4 10 C 3 16.5 5.5 26 13 29 Z")
    let right = path("M 42 16 C 49 17 52.5 14.5 53 10.5 C 53.4 8 56.4 7.8 57.6 10 C 61 16.5 58.5 26 51 29 Z")
    let screen = path("M 27 26 L 37 26 C 43.5 26 46.5 29.5 46.5 36 C 46.5 42.5 43.5 46 37 46 L 27 46 C 20.5 46 17.5 42.5 17.5 36 C 17.5 29.5 20.5 26 27 26 Z")
    return head.union(left).union(right).subtracting(screen)
  }()
  private static func path(_ s: String) -> CGPath {
    let p = CGMutablePath(); var t = s.split(separator: " ").makeIterator()
    func q() -> CGPoint { CGPoint(x: Double(t.next()!)!, y: Double(t.next()!)!) }
    while let op = t.next() {
      switch op { case "M": p.move(to: q()); case "L": p.addLine(to: q()); case "C": let a = q(), b = q(); p.addCurve(to: q(), control1: a, control2: b); default: p.closeSubpath() }
    }
    return p
  }
  /// Draws him still, for lists, buttons and the icon.
  static func draw(in r: NSRect, _ ink: NSColor, _ accent: NSColor) {
    guard let c = NSGraphicsContext.current else { return }
    c.cgContext.saveGState(); defer { c.cgContext.restoreGState() }
    c.cgContext.translateBy(x: r.minX, y: c.isFlipped ? r.minY : r.maxY); c.cgContext.scaleBy(x: r.width / 64, y: (c.isFlipped ? 1 : -1) * r.height / 64)
    c.cgContext.addPath(shape); c.cgContext.setFillColor(ink.cgColor); c.cgContext.fillPath()
    for x in eyeX { var m = CGAffineTransform(translationX: x, y: eyeY); if let e = eye.copy(using: &m) { c.cgContext.addPath(e) } }
    c.cgContext.setFillColor(accent.cgColor); c.cgContext.fillPath()
  }
}
