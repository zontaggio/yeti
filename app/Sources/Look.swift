import AppKit

/// Every size, color and duration lives here.
enum Look {
  static let pad: CGFloat = 8, gap: CGFloat = 2
  static var inset: CGFloat { prefs.framed ? 8 : 0 }
  static var card: CGFloat { prefs.framed ? [0, 10, 18][prefs.corners] : 0 }
  static var row: CGFloat { prefs.compact ? 28 : 34 }
  static var tall: CGFloat { prefs.compact ? 40 : 46 }  // the tab in use
  static var rowRadius: CGFloat { [2, 8, 14][prefs.corners] }
  /// The person's own choices, on top of any theme.
  struct Prefs: Codable, Equatable {
    var accent: Int?                        // nil follows the theme
    var flat = false, compact = false, framed = true, tint = true, motion = true
    var corners = 1                         // square, soft, round
  }
  static var prefs: Prefs = UserDefaults.standard.data(forKey: "look").flatMap { try? JSONDecoder().decode(Prefs.self, from: $0) } ?? Prefs() {
    didSet { paints = Paints(theme); if prefs == Prefs() { UserDefaults.standard.removeObject(forKey: "look") } else { UserDefaults.standard.set(try? JSONEncoder().encode(prefs), forKey: "look") } }
  }
  /// Nothing moves: by the Mac's setting or by ours.
  static var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || !prefs.motion }
  /// Kept for good: on macOS 27.2 a monospaced system font that nobody holds can crash CoreText while it draws.
  static func mono(_ size: CGFloat) -> NSFont { if let f = monos[size] { return f }; let f = NSFont.monospacedSystemFont(ofSize: size, weight: .regular); monos[size] = f; return f }
  private static var monos: [CGFloat: NSFont] = [:]
  static let side: ClosedRange<CGFloat> = 190...380
  static let slide = 0.11
  static func dyn(_ l: Int, _ d: Int, _ a: CGFloat = 1) -> NSColor {
    let c = { (v: Int) in NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a) }
    return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? c(d) : c(l) }
  }
  static let coral = dyn(0xC8402B, 0xFF8E78)
  static var theme = Theme.all.first { $0.id == UserDefaults.standard.string(forKey: "theme") } ?? Theme.all[0] { didSet { paints = Paints(theme) } }
  private static var paints = Paints(theme)
  static var frame: NSColor { paints.frame }
  static var frameEnd: NSColor { paints.frameEnd }
  static var page: NSColor { paints.page }
  static var raised: NSColor { paints.raised }
  static var ink: NSColor { paints.ink }
  static var soft: NSColor { paints.soft }
  static var accent: NSColor { paints.accent }
  static var selected: NSColor { paints.selected }
  static var hover: NSColor { paints.hover }
  static var line: NSColor { paints.line }
  private struct Paints {
    let frame, frameEnd, page, raised, ink, soft, accent, selected, hover, line: NSColor
    init(_ t: Theme) {
      let l = t.light, d = t.dark
      frame = dyn(l.frameTop, d.frameTop); frameEnd = Look.prefs.flat ? frame : dyn(l.frameBottom, d.frameBottom); page = dyn(l.page, d.page); raised = dyn(l.raised, d.raised)
      ink = dyn(l.ink, d.ink); soft = dyn(l.soft, d.soft); accent = Look.prefs.accent.map(Group.color) ?? dyn(l.accent, d.accent); selected = dyn(l.selected, d.selected)
      hover = dyn(l.ink, d.ink, 0.07); line = dyn(l.ink, d.ink, 0.12)
    }
  }
  /// Two halves of the page color and the accent, for lists.
  static func swatch(_ t: Theme) -> NSImage {
    NSImage(size: NSSize(width: 16, height: 16), flipped: false) { r in
      let o = NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5)); o.addClip()
      NSGradient(starting: dyn(t.light.frameTop, t.dark.frameTop), ending: dyn(t.light.frameBottom, t.dark.frameBottom))?.draw(in: r, angle: -90)
      dyn(t.light.accent, t.dark.accent).setFill(); NSRect(x: 8, y: 0, width: 8, height: 16).fill()
      line.setStroke(); o.stroke(); return true
    }
  }

  static func text(_ s: String, _ font: NSFont, _ color: NSColor, in r: NSRect, right: Bool = false) {
    let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail; p.alignment = right ? .right : .natural
    let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p])
    let h = ceil(font.ascender - font.descender)
    a.draw(with: NSRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
  }
  static func symbol(_ n: String, _ size: CGFloat, _ color: NSColor, in r: NSRect) {
    guard let i = NSImage(systemSymbolName: n, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .medium).applying(.init(paletteColors: [color]))) else { return }
    i.draw(in: NSRect(x: r.midX - i.size.width / 2, y: r.midY - i.size.height / 2, width: i.size.width, height: i.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
  }
}

/// The window behind everything: the theme's two colors, a breath of the page's own, and a little grain.
final class Backdrop: Panel {
  var tint: NSColor? { didSet { needsDisplay = true } }
  private let fade = CAGradientLayer(), grain = CALayer()
  init(radius: CGFloat = 0) {
    super.init(.clear, radius: radius)
    fade.cornerRadius = radius; fade.cornerCurve = .continuous; grain.cornerRadius = radius; grain.masksToBounds = true
    layer?.addSublayer(fade); layer?.addSublayer(grain)
  }
  required init?(coder: NSCoder) { fatalError() }
  override func layout() { super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); fade.frame = bounds; grain.frame = bounds; CATransaction.commit() }
  override func updateLayer() {
    super.updateLayer()
    let night = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    let mix = { (c: NSColor) in (NSColor(cgColor: c.cgColor)?.blended(withFraction: self.tint == nil ? 0 : 0.16, of: self.tint ?? c) ?? c).cgColor }
    CATransaction.begin(); CATransaction.setDisableActions(true)
    fade.colors = [mix(Look.frame), mix(Look.frameEnd)]
    // Core Animation puts y = 0 at the top of a flipped view's layer.
    fade.startPoint = CGPoint(x: 0.5, y: 0); fade.endPoint = CGPoint(x: 0.5, y: 1)
    let g = Look.prefs.flat ? 0 : night ? Look.theme.dark.grain : Look.theme.light.grain
    if g > 0, grain.backgroundColor == nil { grain.backgroundColor = NSColor(patternImage: NSImage(cgImage: Self.tile, size: NSSize(width: Self.tile.width / 2, height: Self.tile.height / 2))).cgColor }
    grain.opacity = Float(g); grain.isHidden = g == 0
    CATransaction.commit()
  }
  private static let tile = Theme.grainTile()
}

/// A plain view whose layer follows light and dark.
class Panel: NSView {
  var fill: NSColor { didSet { needsDisplay = true } }
  var stroke: NSColor?
  init(_ c: NSColor, radius: CGFloat = 0) { fill = c; super.init(frame: .zero); wantsLayer = true; layer?.cornerRadius = radius; layer?.cornerCurve = .continuous }
  required init?(coder: NSCoder) { fatalError() }
  override var isFlipped: Bool { true }
  override var wantsUpdateLayer: Bool { true }
  override func updateLayer() { layer?.backgroundColor = fill.cgColor; if let stroke { layer?.borderColor = stroke.cgColor; layer?.borderWidth = 1 } }
}

extension NSImage { var bits: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) } }
