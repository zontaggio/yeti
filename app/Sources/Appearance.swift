import AppKit

/// ⌘, : every choice shows in the window behind as it is made. The panel exists only while it is open.
final class Appearance: NSObject, NSWindowDelegate {
  private static var open: Appearance?
  static func show(_ b: Browser) { if open == nil { open = Appearance(b) }; open!.panel.makeKeyAndOrderFront(nil) }
  static var window: NSWindow? { open?.panel }
  static func refresh() { open?.refresh() }
  static func reset() { open?.reset() }

  private unowned let app: Browser
  private let panel: NSPanel, box = Page()
  private var chips: [Chip] = [], bars: [(NSSegmentedControl, () -> Int)] = [], switches: [(NSSwitch, () -> Bool)] = [], labels: [NSTextField] = []
  private var actions: [ObjectIdentifier: (Int) -> Void] = [:]
  private final class Page: NSView { override var isFlipped: Bool { true } }

  private init(_ b: Browser) {
    app = b
    panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 560), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
    super.init()
    panel.title = "Appearance"; panel.titlebarAppearsTransparent = true; panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false; panel.isFloatingPanel = true
    panel.delegate = self; panel.contentView = box
    build(); refresh()
    let f = b.window.frame; panel.setFrameOrigin(NSPoint(x: f.maxX - panel.frame.width - 40, y: f.maxY - panel.frame.height - 60))
  }
  func windowWillClose(_ n: Notification) { DispatchQueue.main.async { Self.open = nil } }

  private func build() {
    let left: CGFloat = 24, wide: CGFloat = 372; var y: CGFloat = 48
    for (i, t) in Theme.all.enumerated() {
      let c = Chip(t.name, on: { Look.theme.id == t.id }, press: { [app] in app.wear(t) }) { r in Self.tile(t, r) }
      c.frame = NSRect(x: left + CGFloat(i % 5) * 75, y: y + CGFloat(i / 5) * 72, width: 72, height: 66); chips.append(c); box.addSubview(c)
    }
    y += CGFloat((Theme.all.count + 4) / 5) * 72 + 14
    func row(_ name: String, _ v: NSView, _ size: NSSize) {
      let l = NSTextField(labelWithString: name); l.font = .systemFont(ofSize: 13); l.frame = NSRect(x: left, y: y + 5, width: 150, height: 18); labels.append(l); box.addSubview(l)
      v.frame = NSRect(x: left + wide - size.width, y: y + (28 - size.height) / 2, width: size.width, height: size.height); v.setAccessibilityLabel(name); box.addSubview(v); y += 38
    }
    func pick(_ name: String, _ l: [String], _ get: @escaping () -> Int, _ set: @escaping (Int) -> Void) {
      let s = NSSegmentedControl(labels: l, trackingMode: .selectOne, target: self, action: #selector(segment(_:))); s.segmentDistribution = .fillEqually
      actions[ObjectIdentifier(s)] = set; bars.append((s, get)); row(name, s, NSSize(width: 222, height: 24))
    }
    func flip(_ name: String, _ get: @escaping () -> Bool, _ set: @escaping (Bool) -> Void) {
      let s = NSSwitch(); s.controlSize = .small; s.target = self; s.action = #selector(toggled(_:)); actions[ObjectIdentifier(s)] = { set($0 == 1) }; switches.append((s, get)); row(name, s, NSSize(width: 36, height: 22))
    }
    pick("Mode", ["Auto", "Light", "Dark"], { UserDefaults.standard.integer(forKey: "light") }) { [app] in app.setLight($0) }
    let dots = Page(); dots.setAccessibilityElement(false)
    for i in -1..<Group.hues.count {
      let c = Chip(i < 0 ? "Theme accent" : Group.hues[i].name, round: true, on: { Look.prefs.accent == (i < 0 ? nil : i) }, press: { [weak self] in self?.change { $0.accent = i < 0 ? nil : i } }) { r in
        let o = NSBezierPath(ovalIn: r.insetBy(dx: 4, dy: 4))
        if i < 0 { let t = Look.theme; Look.dyn(t.light.accent, t.dark.accent).setStroke(); o.lineWidth = 2.5; o.stroke() } else { Group.color(i).setFill(); o.fill() }
      }
      c.frame = NSRect(x: CGFloat(i + 1) * 25, y: 0, width: 22, height: 22); chips.append(c); dots.addSubview(c)
    }
    row("Accent", dots, NSSize(width: 222, height: 22))
    pick("Background", ["Gradient", "Flat"], { Look.prefs.flat ? 1 : 0 }) { [weak self] n in self?.change { $0.flat = n == 1 } }
    pick("Corners", ["Square", "Soft", "Round"], { Look.prefs.corners }) { [weak self] n in self?.change { $0.corners = n } }
    pick("Tabs", ["Cozy", "Compact"], { Look.prefs.compact ? 1 : 0 }) { [weak self] n in self?.change { $0.compact = n == 1 } }
    pick("Page", ["Framed", "Edge to edge"], { Look.prefs.framed ? 0 : 1 }) { [weak self] n in self?.change { $0.framed = n == 0 } }
    flip("Tint the window with the page color", { Look.prefs.tint }) { [weak self] n in self?.change { $0.tint = n } }
    labels.last!.frame.size.width = 280
    flip("Motion", { Look.prefs.motion }) { [weak self] n in self?.change { $0.motion = n } }
    let b = NSButton(title: "Reset", target: self, action: #selector(reset)); b.bezelStyle = .rounded; b.controlSize = .regular; b.frame = NSRect(x: left + wide - 80, y: y + 4, width: 80, height: 28); box.addSubview(b)
    panel.setContentSize(NSSize(width: left * 2 + wide, height: y + 52))
  }
  /// A window in miniature.
  private static func tile(_ t: Theme, _ r: NSRect) {
    let w = NSRect(x: r.minX + 3, y: r.minY + 3, width: r.width - 6, height: 42), p = NSBezierPath(roundedRect: w, xRadius: 7, yRadius: 7), l = t.light, d = t.dark
    NSGraphicsContext.saveGraphicsState(); p.addClip()
    NSGradient(starting: Look.dyn(l.frameTop, d.frameTop), ending: Look.prefs.flat ? Look.dyn(l.frameTop, d.frameTop) : Look.dyn(l.frameBottom, d.frameBottom))?.draw(in: w, angle: 90)
    Look.dyn(l.page, d.page).setFill(); NSBezierPath(roundedRect: NSRect(x: w.minX + 22, y: w.minY + 4, width: w.width - 26, height: w.height - 8), xRadius: 4, yRadius: 4).fill()
    Look.dyn(l.accent, d.accent).setFill(); NSBezierPath(roundedRect: NSRect(x: w.minX + 5, y: w.minY + 8, width: 12, height: 3), xRadius: 1.5, yRadius: 1.5).fill()
    Look.dyn(l.soft, d.soft).withAlphaComponent(0.5).setFill(); for i in 1...2 { NSBezierPath(roundedRect: NSRect(x: w.minX + 5, y: w.minY + 8 + CGFloat(i) * 7, width: 12, height: 3), xRadius: 1.5, yRadius: 1.5).fill() }
    NSGraphicsContext.restoreGraphicsState(); Look.line.setStroke(); p.stroke()
    let s = NSMutableParagraphStyle(); s.alignment = .center
    (t.name as NSString).draw(in: NSRect(x: r.minX, y: r.minY + 49, width: r.width, height: 14), withAttributes: [.font: NSFont.systemFont(ofSize: 10.5), .foregroundColor: Look.theme.id == t.id ? Look.ink : Look.soft, .paragraphStyle: s])
  }
  private func change(_ f: (inout Look.Prefs) -> Void) { var p = Look.prefs; f(&p); Look.prefs = p; app.restyle(); refresh() }
  @objc private func segment(_ s: NSSegmentedControl) { actions[ObjectIdentifier(s)]?(s.selectedSegment); refresh() }
  @objc private func toggled(_ s: NSSwitch) { actions[ObjectIdentifier(s)]?(s.state == .on ? 1 : 0) }
  @objc private func reset() { Look.prefs = Look.Prefs(); app.setLight(0); app.restyle(); app.wear(Theme.all[0]); refresh() }
  private func refresh() {
    panel.backgroundColor = Look.page; labels.forEach { $0.textColor = Look.ink }
    chips.forEach { $0.needsDisplay = true }; bars.forEach { $0.0.selectedSegment = $0.1() }; switches.forEach { $0.0.state = $0.1() ? .on : .off }
  }

  /// A small thing to press, with a ring while it is the one in use.
  final class Chip: NSView {
    private let name: String, round: Bool, on: () -> Bool, press: () -> Void, paint: (NSRect) -> Void
    init(_ n: String, round r: Bool = false, on o: @escaping () -> Bool, press p: @escaping () -> Void, _ f: @escaping (NSRect) -> Void) { name = n; round = r; on = o; press = p; paint = f; super.init(frame: .zero); toolTip = r ? n : nil }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill() }
    override func draw(_ d: NSRect) {
      paint(bounds); guard on() else { return }
      let r = round ? bounds.insetBy(dx: 1, dy: 1) : NSRect(x: 1, y: 1, width: bounds.width - 2, height: 46)
      let p = NSBezierPath(roundedRect: r, xRadius: round ? r.width / 2 : 9, yRadius: round ? r.width / 2 : 9); p.lineWidth = round ? 1.5 : 2; (round ? Look.ink : Look.accent).setStroke(); p.stroke()
    }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { press() }
    override func keyDown(with e: NSEvent) { if e.charactersIgnoringModifiers == " " { press() } else { super.keyDown(with: e) } }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .radioButton }
    override func accessibilityLabel() -> String? { name }
    override func accessibilityValue() -> Any? { on() ? 1 : 0 }
    override func accessibilityPerformPress() -> Bool { press(); return true }
  }
}
