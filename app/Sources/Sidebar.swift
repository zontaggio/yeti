import AppKit
import WebKit

/// The whole sidebar is one view that draws only the rows in sight. No view, layer or observer per tab.
final class Sidebar: NSView {
  enum Row { case tab(Tab), line, ice(Int) }
  unowned let app: Browser
  let scroll = NSScrollView()
  private let list: List
  private let foot = Foot(), top = Top()
  var background: Panel?

  init(_ app: Browser) {
    self.app = app; list = List(app)
    super.init(frame: .zero)
    scroll.documentView = list; scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay; scroll.autohidesScrollers = true
    scroll.contentView.drawsBackground = false
    top.app = app; foot.app = app
    [top, scroll, foot].forEach(addSubview)
  }
  required init?(coder: NSCoder) { fatalError() }
  override var isFlipped: Bool { true }
  override func layout() {
    super.layout()
    let b = bounds
    top.frame = NSRect(x: 0, y: 0, width: b.width, height: 38)
    foot.frame = NSRect(x: 0, y: b.height - 46, width: b.width, height: 46)
    scroll.frame = NSRect(x: 0, y: 38, width: b.width, height: max(0, b.height - 84))
    refresh()
  }
  func refresh() { list.rebuild(width: scroll.contentSize.width, height: scroll.contentSize.height); top.needsDisplay = true; foot.needsDisplay = true }
  func redraw(_ t: Tab) { list.redraw(t); if t === app.current { top.needsDisplay = true } }
  func reveal(_ t: Tab) { list.reveal(t) }
  func act(_ m: YetiView.Motion) { list.act(m) }
  var keeper: YetiView? { list.yeti }
  func refreshFoot() { foot.needsDisplay = true }
  func spot(_ c: WKWebExtensionContext) -> (NSView, NSRect) { (foot, foot.spots.first { $0.1 === c }?.0 ?? NSRect(x: foot.bounds.midX, y: 4, width: 1, height: 1)) }
  func say(_ s: String, _ click: (() -> Void)? = nil) { foot.say(s, click) }
  override func mouseDown(with e: NSEvent) { window?.performDrag(with: e) }

  // MARK: list

  final class List: NSView {
    unowned let app: Browser
    private var rows: [(row: Row, y: CGFloat, h: CGFloat)] = []
    private(set) var yeti: YetiView?  // sits by the ice, only while there is some
    private var waving = false
    private var hover: Int?, dragged: (tab: Tab, dy: CGFloat, y: CGFloat)?
    init(_ a: Browser) { app = a; super.init(frame: .zero); setAccessibilityRole(.list); setAccessibilityLabel("Tabs") }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func rebuild(width: CGFloat, height: CGFloat) {
      var y: CGFloat = 2; rows = []
      func add(_ r: Row, _ h: CGFloat) { rows.append((r, y, h)); y += h + Look.gap }
      let pins = app.tabs.filter { $0.pinned }, loose = app.tabs.filter { !$0.pinned && !$0.stashed }, ice = app.tabs.filter { $0.stashed }
      pins.forEach { add(.tab($0), Look.row) }
      if !pins.isEmpty { add(.line, 11) }
      loose.forEach { add(.tab($0), $0 === app.current ? 46 : Look.row) }
      if !ice.isEmpty || waving { add(.ice(ice.count), 60); if app.iceOpen { ice.forEach { add(.tab($0), $0 === app.current ? 46 : Look.row) } } }
      setFrameSize(NSSize(width: width, height: max(y + 8, height)))
      if let r = rows.first(where: { if case .ice = $0.row { return true }; return false }) {
        let v = yeti ?? YetiView(frame: .zero)
        v.frame = NSRect(x: Look.inset + 2, y: r.y + 1, width: 58, height: 58)
        if yeti == nil { yeti = v; addSubview(v) }
      } else { yeti?.removeFromSuperview(); yeti = nil }
      needsDisplay = true; hoverNow()
    }
    /// When the last tab leaves the ice, its row stays until the yeti has handed the tab back.
    func act(_ m: YetiView.Motion) {
      waving = true; app.sidebar.refresh(); yeti?.play(m)
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in guard let self, waving else { return }; waving = false; app.sidebar.refresh() }
    }
    private func rect(_ i: Int) -> NSRect { NSRect(x: Look.inset, y: rows[i].y, width: bounds.width - Look.inset * 2, height: rows[i].h) }
    private func index(_ t: Tab) -> Int? { rows.firstIndex { if case .tab(let x) = $0.row { return x === t }; return false } }
    private func at(_ p: NSPoint) -> Int? { rows.firstIndex { p.y >= $0.y && p.y < $0.y + $0.h + Look.gap } }
    private func closeBox(_ r: NSRect) -> NSRect { NSRect(x: r.maxX - 28, y: r.midY - 11, width: 22, height: 22) }
    func redraw(_ t: Tab) { if let i = index(t) { setNeedsDisplay(rect(i)) } }
    func reveal(_ t: Tab) { if let i = index(t) { scrollToVisible(rect(i).insetBy(dx: 0, dy: -8)) } }

    override func draw(_ dirty: NSRect) {
      for i in rows.indices where rect(i).intersects(dirty) {
        if case .tab(let t) = rows[i].row, dragged?.tab === t { continue }
        paint(i, rect(i), lifted: false)
      }
      if let d = dragged, let i = index(d.tab) {
        var r = rect(i); r.origin.y = d.y - d.dy
        paint(i, r, lifted: true)
      }
    }
    private func paint(_ i: Int, _ r: NSRect, lifted: Bool) {
      switch rows[i].row {
      case .line: Look.line.setFill(); NSRect(x: r.minX + 8, y: r.midY, width: r.width - 16, height: 1).fill()
      case .ice(let n):
        if hover == i { Look.hover.setFill(); NSBezierPath(roundedRect: r, xRadius: Look.rowRadius, yRadius: Look.rowRadius).fill() }
        Look.text(n == 0 ? "Nothing on ice" : "\(n) on ice", .systemFont(ofSize: 12, weight: .medium), Look.soft, in: NSRect(x: r.minX + 68, y: r.minY, width: r.width - 100, height: r.height))
        if n > 0 { Look.symbol(app.iceOpen ? "chevron.down" : "chevron.right", 10, Look.soft, in: NSRect(x: r.maxX - 28, y: r.minY, width: 22, height: r.height)) }
      case .tab(let t):
        let on = t === app.current, hot = hover == i && dragged == nil
        let shape = NSBezierPath(roundedRect: r, xRadius: Look.rowRadius, yRadius: Look.rowRadius)
        if on || lifted { Look.selected.setFill(); shape.fill() } else if hot { Look.hover.setFill(); shape.fill() }
        let box = NSRect(x: r.minX + 10, y: r.midY - 8, width: 16, height: 16)
        if let img = app.store.icon(t.host) {
          img.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        } else {
          Look.hover.setFill(); NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
          let s = NSAttributedString(string: String(t.host.first ?? "•").uppercased(), attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .bold), .foregroundColor: Look.soft]), z = s.size()
          s.draw(at: NSPoint(x: box.midX - z.width / 2, y: box.midY - z.height / 2))
        }
        let text = NSRect(x: r.minX + 36, y: r.minY, width: r.width - 36 - (hot || on ? 32 : 10), height: r.height)
        let font = NSFont.systemFont(ofSize: 13, weight: .regular)
        if r.height > Look.row {
          // The current tab's row is the address bar.
          Look.text(t.name, font, Look.ink, in: NSRect(x: text.minX, y: r.minY + 6, width: text.width, height: 18))
          let secure = t.url?.scheme != "http" || t.failure != nil
          Look.text((secure ? "" : "Not secure · ") + (t.web?.isLoading == true ? "opening \(t.host)" : t.host), .systemFont(ofSize: 11), secure ? Look.soft : Look.coral, in: NSRect(x: text.minX, y: r.minY + 23, width: text.width, height: 16))
        } else { Look.text(t.name, font, Look.ink, in: text) }
        if hot || on {
          let c = closeBox(r)
          if hot, let w = window, c.contains(convert(w.mouseLocationOutsideOfEventStream, from: nil)) { Look.hover.setFill(); NSBezierPath(roundedRect: c, xRadius: 6, yRadius: 6).fill() }
          Look.symbol(t.pinned ? "minus" : "xmark", 10, Look.soft, in: c)
        }
      }
    }

    // MARK: pointer

    override func updateTrackingAreas() {
      trackingAreas.forEach(removeTrackingArea)
      addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
      super.updateTrackingAreas()
    }
    private func hoverNow() { if let w = window { setHover(at(convert(w.mouseLocationOutsideOfEventStream, from: nil))) } }
    private func setHover(_ i: Int?) {
      let old = hover; hover = i
      for k in [old, i].compactMap({ $0 }) where k < rows.count { setNeedsDisplay(rect(k)) }
      if let i, i < rows.count, case .tab(let t) = rows[i].row { toolTip = t.url?.absoluteString } else { toolTip = nil }
    }
    override func mouseMoved(with e: NSEvent) { setHover(at(convert(e.locationInWindow, from: nil))) }
    override func mouseExited(with e: NSEvent) { setHover(nil) }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) {
      let p = convert(e.locationInWindow, from: nil)
      guard let i = at(p) else { if e.clickCount == 2 { app.newTab() } else { window?.performDrag(with: e) }; return }
      switch rows[i].row {
      case .line: break
      case .ice: app.iceOpen.toggle(); app.sidebar.refresh()
      case .tab(let t):
        if closeBox(rect(i)).contains(p) { return app.close(t) }
        if t === app.current { return trackDrag(t, p, rect(i)) { self.app.editAddress() } }
        app.select(t)
        trackDrag(t, p, index(t).map(rect) ?? rect(i)) {}
      }
    }
    private func trackDrag(_ t: Tab, _ start: NSPoint, _ r: NSRect, click: () -> Void) {
      var moved = false
      while let e = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
        let p = convert(e.locationInWindow, from: nil)
        if e.type == .leftMouseUp { break }
        if !moved, abs(p.y - start.y) < 5 { continue }
        moved = true
        dragged = (t, start.y - r.minY, p.y)
        autoscroll(with: e)
        if let k = at(p), case .tab(let other) = rows[k].row, other !== t { app.move(t, onto: other, below: p.y > rows[k].y + rows[k].h / 2) }
        needsDisplay = true
      }
      dragged = nil; needsDisplay = true
      if moved { app.changed() } else { click() }
    }
    override func otherMouseDown(with e: NSEvent) {
      if e.buttonNumber == 2, let i = at(convert(e.locationInWindow, from: nil)), case .tab(let t) = rows[i].row { app.close(t) }
    }
    override func menu(for e: NSEvent) -> NSMenu? {
      guard let i = at(convert(e.locationInWindow, from: nil)), case .tab(let t) = rows[i].row else { return nil }
      return app.menu(for: t)
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityChildren() -> [Any]? {
      rows.indices.compactMap { i in
        let e = Element(); e.setAccessibilityParent(self); e.setAccessibilityRole(.button)
        e.setAccessibilityFrameInParentSpace(NSRect(x: rect(i).minX, y: bounds.height - rect(i).maxY, width: rect(i).width, height: rect(i).height))
        switch rows[i].row {
        case .line: return nil
        case .ice(let n): e.setAccessibilityLabel("\(n) tabs on ice"); e.press = { [app] in app.iceOpen.toggle(); app.sidebar.refresh() }
        case .tab(let t):
          e.setAccessibilityLabel(t.name + (t.pinned ? ", fixada" : "") + (t.awake ? "" : ", dormindo"))
          e.setAccessibilitySelected(t === app.current); e.press = { [app] in app.select(t) }
        }
        return e
      }
    }
    final class Element: NSAccessibilityElement { var press: (() -> Void)?; override func accessibilityPerformPress() -> Bool { press?(); return press != nil } }
  }

  // MARK: top and foot

  /// Back exists only when there is somewhere to go back to.
  final class Top: NSView {
    weak var app: Browser?
    override var mouseDownCanMoveWindow: Bool { false }
    override var isFlipped: Bool { true }
    private var buttons: [(String, String, NSRect, () -> Void)] {
      guard let app, let t = app.current else { return [] }
      var x = bounds.width - 38, out: [(String, String, NSRect, () -> Void)] = []
      // Centred on the system's window buttons.
      func add(_ s: String, _ l: String, _ f: @escaping () -> Void) { out.append((s, l, NSRect(x: x, y: 2, width: 28, height: 28), f)); x -= 30 }
      if t.awake { t.web?.isLoading == true ? add("xmark", "Stop") { t.web?.stopLoading() } : add("arrow.clockwise", "Reload") { t.web?.reload() } }
      if t.web?.canGoForward == true { add("arrow.right", "Forward") { t.web?.goForward() } }
      if t.canGoBack { add("arrow.left", "Back") { t.back() } }
      return out
    }
    override func draw(_ d: NSRect) { for b in buttons { Look.symbol(b.0, 13, Look.soft, in: b.2) } }
    override func mouseDown(with e: NSEvent) {
      let p = convert(e.locationInWindow, from: nil)
      if let b = buttons.first(where: { $0.2.contains(p) }) { b.3() } else if e.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: e) }
    }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? {
      buttons.map { b in
        let e = List.Element(); e.setAccessibilityParent(self); e.setAccessibilityRole(.button); e.setAccessibilityLabel(b.1); e.press = b.3
        e.setAccessibilityFrameInParentSpace(NSRect(x: b.2.minX, y: bounds.height - b.2.maxY, width: 28, height: 28)); return e
      }
    }
  }
  final class Foot: NSView {
    weak var app: Browser?
    private var note: String?, click: (() -> Void)?, clear: DispatchWorkItem?
    override var isFlipped: Bool { true }
    private var pill: NSRect { NSRect(x: Look.inset, y: 4, width: bounds.width - Look.inset * 2, height: 34) }
    /// Extension icons, right to left, as many as fit. The rest stay one ⌘T away.
    var spots: [(NSRect, WKWebExtensionContext)] {
      let l = app?.extensions.list ?? []
      return l.prefix(max(0, Int((pill.width - 116) / 28))).enumerated().map { i, x in (NSRect(x: pill.maxX - 30 - CGFloat(i) * 28, y: pill.midY - 13, width: 26, height: 26), x.context) }
    }
    func say(_ s: String, _ c: (() -> Void)?) {
      note = s; click = c; needsDisplay = true; clear?.cancel()
      NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [.announcement: s, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
      let w = DispatchWorkItem { [weak self] in self?.note = nil; self?.click = nil; self?.needsDisplay = true }
      clear = w; DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
    }
    override func draw(_ d: NSRect) {
      if note == nil { Look.symbol("plus", 12, Look.soft, in: NSRect(x: pill.minX + 10, y: pill.minY, width: 16, height: pill.height)) }
      else { YetiView.mark.draw(in: NSRect(x: pill.minX + 6, y: pill.midY - 12, width: 24, height: 24), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }
      Look.text(note ?? "New tab", .systemFont(ofSize: 13), note == nil ? Look.soft : Look.ink, in: NSRect(x: pill.minX + 36, y: pill.minY, width: pill.width - 80, height: pill.height))
      if note == nil { for (r, c) in spots {
        app?.extensions.icon(c)?.draw(in: r.insetBy(dx: 4, dy: 4), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        if let b = c.action(for: app?.current)?.badgeText, !b.isEmpty { Look.coral.setFill(); NSBezierPath(ovalIn: NSRect(x: r.maxX - 9, y: r.minY + 2, width: 7, height: 7)).fill() }
      } }
      if note == nil, spots.isEmpty { Look.text("⌘T", .systemFont(ofSize: 11), Look.soft, in: NSRect(x: pill.maxX - 32, y: pill.minY, width: 28, height: pill.height)) }
    }
    override func mouseDown(with e: NSEvent) {
      if note != nil { click?() } else if let c = hit(e) { app?.extensions.perform(c) } else { app?.newTab() }
    }
    private func hit(_ e: NSEvent) -> WKWebExtensionContext? { let p = convert(e.locationInWindow, from: nil); return spots.first { $0.0.contains(p) }?.1 }
    override func menu(for e: NSEvent) -> NSMenu? { hit(e).flatMap { app?.extensions.menu($0) } }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { note ?? "New tab" }
    override func accessibilityPerformPress() -> Bool { if note != nil { click?() } else { app?.newTab() }; return true }
  }
}
