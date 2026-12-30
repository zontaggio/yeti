import AppKit

/// The only extra surface: open tabs, history, addresses, search and commands in one box.
final class CommandBar: NSView, NSTextFieldDelegate {
  struct Item { var icon: String, image: NSImage?, title: String, detail: String, run: () -> Void, peek: (() -> Void)? = nil }
  enum Mode { case open, edit, find }
  unowned let app: Browser
  private let sheet = Panel(Look.raised, radius: 14), box = NSView(), field = NSTextField(), list = Results()
  private(set) var mode = Mode.open

  init(_ a: Browser) {
    app = a; super.init(frame: .zero)
    sheet.stroke = Look.line; sheet.addSubview(box); addSubview(sheet)
    sheet.shadow = { let s = NSShadow(); s.shadowBlurRadius = 32; s.shadowOffset = NSSize(width: 0, height: 10); s.shadowColor = NSColor(srgbRed: 0.06, green: 0.17, blue: 0.2, alpha: 0.28); return s }()
    field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none; field.font = .systemFont(ofSize: 18); field.textColor = Look.ink
    field.cell?.usesSingleLineMode = true; field.cell?.isScrollable = true; field.delegate = self
    list.pick = { [weak self] i in self?.run(i) }
    box.addSubview(field); box.addSubview(list)
  }
  required init?(coder: NSCoder) { fatalError() }
  override var isFlipped: Bool { true }

  func show(_ m: Mode, text: String = "") {
    mode = m; field.stringValue = text
    field.placeholderString = m == .find ? "Find on this page" : "Search, open or command"
    isHidden = false; update()
    window?.makeFirstResponder(field); field.currentEditor()?.selectAll(nil)
    if text.hasSuffix(" ") { field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0) } // half a command: go on typing
  }
  /// Colors changed under an open box.
  func repaint() { sheet.fill = Look.raised; sheet.layer?.cornerRadius = [4, 14, 22][Look.prefs.corners]; sheet.stroke = Look.line; field.textColor = Look.ink; list.needsDisplay = true }
  private func peek() { if list.items.indices.contains(list.chosen), let p = list.items[list.chosen].peek { p() } else { app.unpeek() } }
  func hide(keep: Bool = false) { if isHidden { return }; isHidden = true; if !keep { app.unpeek() }; if let w = app.current?.web { window?.makeFirstResponder(w) } }
  override func mouseDown(with e: NSEvent) { if !sheet.frame.contains(convert(e.locationInWindow, from: nil)) { hide() } }

  override func layout() {
    super.layout()
    let w = min(620, bounds.width - 48), h = 56 + (list.items.isEmpty ? 0 : CGFloat(list.items.count) * 40 + 10)
    sheet.frame = NSRect(x: (bounds.width - w) / 2, y: mode == .find ? 16 : max(24, bounds.height * 0.2), width: w, height: h)
    box.frame = sheet.bounds
    // `box` is not flipped: the field sits at the top.
    field.frame = NSRect(x: 22, y: h - 41, width: w - 44, height: 26)
    list.frame = NSRect(x: 8, y: 8, width: w - 16, height: max(0, h - 64))
  }
  func controlTextDidChange(_ n: Notification) { update() }
  private func update() { list.items = mode == .find ? [] : app.suggest(field.stringValue, mode); list.chosen = 0; needsLayout = true; peek() }
  private func run(_ i: Int) { guard i < list.items.count else { return }; let it = list.items[i]; hide(keep: it.peek != nil); it.run() }
  func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
    switch s {
    case #selector(NSResponder.moveDown(_:)): list.chosen = min(list.chosen + 1, max(0, list.items.count - 1)); peek()
    case #selector(NSResponder.moveUp(_:)): list.chosen = max(0, list.chosen - 1); peek()
    case #selector(NSResponder.insertNewline(_:)): if mode == .find { app.find(field.stringValue, back: NSApp.currentEvent?.modifierFlags.contains(.shift) == true) } else { run(list.chosen) }
    case #selector(NSResponder.cancelOperation(_:)): hide()
    default: return false
    }
    return true
  }

  final class Results: NSView {
    var items: [Item] = [] { didSet { needsDisplay = true } }
    var chosen = 0 { didSet { needsDisplay = true; if items.indices.contains(chosen), let w = window { NSAccessibility.post(element: w, notification: .announcementRequested, userInfo: [.announcement: items[chosen].title, .priority: NSAccessibilityPriorityLevel.high.rawValue]) } } }
    var pick: ((Int) -> Void)?
    override var isFlipped: Bool { true }
    override func draw(_ d: NSRect) {
      for (i, it) in items.enumerated() {
        let r = NSRect(x: 0, y: CGFloat(i) * 40, width: bounds.width, height: 38)
        if i == chosen { Look.hover.setFill(); NSBezierPath(roundedRect: r, xRadius: Look.rowRadius, yRadius: Look.rowRadius).fill() }
        let b = NSRect(x: 14, y: r.midY - 8, width: 16, height: 16)
        if let m = it.image { m.draw(in: b, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) } else { Look.symbol(it.icon, 13, i == chosen ? Look.accent : Look.soft, in: b) }
        let dw = min(210, bounds.width * 0.36)
        Look.text(it.title, .systemFont(ofSize: 14), Look.ink, in: NSRect(x: 42, y: r.minY, width: bounds.width - 42 - dw - 24, height: 38))
        Look.text(it.detail, Look.mono(11), Look.soft, in: NSRect(x: bounds.width - dw - 14, y: r.minY, width: dw, height: 38), right: true)
      }
    }
    override func mouseDown(with e: NSEvent) { let i = Int(convert(e.locationInWindow, from: nil).y / 40); if items.indices.contains(i) { pick?(i) } }
  }
}
