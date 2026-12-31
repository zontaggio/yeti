import AppKit
import WebKit

final class Browser: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation, NSMenuDelegate, WKWebExtensionWindow {
  func tabs(for c: WKWebExtensionContext) -> [any WKWebExtensionTab] { tabs.filter { $0.jar == nil } }
  func activeTab(for c: WKWebExtensionContext) -> (any WKWebExtensionTab)? { current?.jar == nil ? current : nil }
  func frame(for c: WKWebExtensionContext) -> CGRect { window.frame }
  func screenFrame(for c: WKWebExtensionContext) -> CGRect { window.screen?.frame ?? .null }
  func focus(for c: WKWebExtensionContext, completionHandler done: @escaping ((any Error)?) -> Void) { window.makeKeyAndOrderFront(nil); done(nil) }

  /// Every window. The first keeps tabs and history; the others are private and keep nothing.
  static var all: [Browser] { [browser] + secrets }
  static var secrets: [Browser] = []
  static let endurance = Endurance()

  let store: Store, engine = Engine()
  /// A private window's cookies and site data. They live in memory and die with it.
  let jar: WKWebsiteDataStore?
  var secret: Bool { jar != nil }
  init(secret: Bool = false) { store = secret ? Store(beside: browser.store) : Store(); jar = secret ? .nonPersistent() : nil; super.init() }
  private(set) lazy var extensions = Extensions(self)
  var window: NSWindow!
  var tabs: [Tab] = []
  private(set) var current: Tab?
  var iceOpen = false
  var unblocked = Set(UserDefaults.standard.stringArray(forKey: "unblocked") ?? [])
  var downloadsDir = URL.downloadsDirectory
  private var closed: [(SavedTab, Int, Group?)] = []
  private weak var into: Group?  // where the next new tab goes
  private var downloads: [ObjectIdentifier: (d: WKDownload, tab: Tab, file: URL?)] = [:]
  private var savedWidth: CGFloat = 244
  private var pressure: DispatchSourceMemoryPressure?, timer: Timer?, sweeping = false
  private var terminating = false
  private weak var agentMenu: NSMenu?

  // MARK: launch

  func applicationDidFinishLaunching(_ n: Notification) {
    engine.app = self
    NSApp.mainMenu = makeMenu(); light()
    let s = store.loadSession()
    let kept = Dictionary((s.groups ?? []).map { ($0.id, Group(saved: $0)) }, uniquingKeysWith: { a, _ in a })
    tabs = ordered(s.tabs.map { let t = Tab(self, saved: $0); t.group = $0.group.flatMap { kept[$0] }; return t })
    savedWidth = min(max(CGFloat(s.sidebarWidth), Look.side.lowerBound), Look.side.upperBound)
    buildWindow(s.frame)
    let src = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    src.setEventHandler { [weak self, unowned src] in self?.sweep(src.data.contains(.critical) ? .critical : .warning) }
    src.resume(); pressure = src
    let front = tabs.first { $0.id == s.current }
    sidebar.refresh(); if front == nil { showPage() } // no greeting that a page would cut short
    window.makeKeyAndOrderFront(nil); NSApp.activate()
    if !early.isEmpty { let u = early; early = []; application(NSApp, open: u) }
    // The tab in front comes back; every other one waits for a click. A link that opened the app goes first.
    if let front { DispatchQueue.main.async { if self.current == nil { self.select(front) } } }
    if extensions.any { DispatchQueue.main.async { self.extensions.ready {} } } // icons and shortcuts, even with no page open
    Updates.shared.start(); Agents.shared.start()
    #if TESTS
    let env = ProcessInfo.processInfo.environment
    if let f = env["COLD"] { Task { try? await Task.sleep(for: .seconds(2)); try? (current?.url?.absoluteString ?? "nothing").write(toFile: f, atomically: true, encoding: .utf8); exit(0) }; return }
    Task { if env["SITES"] != nil { await runSites(self) } else if env["SHOTS"] != nil { await runShots(self) } else if env["REAL"] != nil { await runReal(self) } else if env["BENCH"] != nil { await runBench(self) } else if env["SOAK"] != nil { await runSoak(self) } else { await runTests(self) } }
    #endif
  }
  @objc func newPrivateWindow() {
    let b = Browser(secret: true); Self.secrets.append(b)
    b.engine.app = b; b.buildWindow(nil)
    let near = (Front.shared.active.window ?? window).frame; b.window.setFrame(near.offsetBy(dx: 28, dy: -28), display: false)
    b.window.appearance = NSAppearance(named: .darkAqua); b.window.title = "Yeti, private"
    b.blank.yeti.resting = true; b.sidebar.refresh(); b.showPage(); b.window.makeKeyAndOrderFront(nil)
  }
  private var early: [URL] = []  // the link that starts the app arrives before there is a window
  func application(_ a: NSApplication, open urls: [URL]) {
    guard window != nil else { early += urls; return }
    urls.forEach { open(Links.clean($0), opener: nil, background: false) }; window.makeKeyAndOrderFront(nil)
  }
  func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool { window.makeKeyAndOrderFront(nil); return true }
  func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
    Self.all.contains { !$0.downloads.isEmpty && $0.staysForDownloads("Quit") } ? .terminateCancel : .terminateNow
  }
  private func staysForDownloads(_ leave: String) -> Bool {
    let q = NSAlert(); q.messageText = "A download is in progress"; q.informativeText = "Leaving now stops it."; q.addButton(withTitle: "Stay"); q.addButton(withTitle: leave)
    return q.runModal() == .alertFirstButtonReturn
  }
  func windowShouldClose(_ w: NSWindow) -> Bool { !secret || downloads.isEmpty || !staysForDownloads("Close") }
  func applicationWillTerminate(_ n: Notification) { terminating = true; save(now: true); Agents.shared.shut(); Updates.shared.leave() }
  /// Closing the window lets every page that may sleep go to sleep.
  func windowWillClose(_ n: Notification) {
    if secret { // everything it held goes; the object itself waits for WebKit's last answers
      tabs.forEach { $0.forget() }; tabs = []; current = nil; closed = []; Self.secrets.removeAll { $0 === self }
      DispatchQueue.main.asyncAfter(deadline: .now() + 30) { _ = self }; return
    }
    if !terminating { let c = current; current = nil; c?.web?.removeFromSuperview(); showPage(); sweep(.critical); lastShown = c } }
  func windowDidBecomeKey(_ n: Notification) { if current == nil, let c = lastShown { lastShown = nil; if tabs.contains(where: { $0 === c }) { select(c) } } }
  private weak var lastShown: Tab?

  // MARK: window

  private let root = Backdrop(), card = Panel(Look.page, radius: Look.card), notch = NSTextField(labelWithString: ""), handle = Handle()
  let blank = Blank(), offer = Offer(), plea = Plea()
  private(set) lazy var sidebar = Sidebar(self)
  private(set) lazy var bar = CommandBar(self)
  private let floating = Backdrop(radius: 14)
  private var hidden = false, peeking = false, peekTimer: DispatchWorkItem?
  var pageBounds: NSRect { card.bounds }

  private func buildWindow(_ frame: String?) {
    window = Window(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 800), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
    window.title = "Yeti"; window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
    window.isReleasedWhenClosed = false; window.tabbingMode = .disallowed; window.minSize = NSSize(width: 520, height: 360)
    window.disableSnapshotRestoration(); window.isRestorable = false
    window.delegate = self; window.contentView = root
    if let frame { window.setFrame(NSRectFromString(frame), display: false); if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) { window.center() } } else { window.center() }
    card.stroke = Look.line; card.layer?.masksToBounds = true
    notch.font = .systemFont(ofSize: 11, weight: .medium); notch.textColor = Look.soft; notch.alignment = .center
    floating.isHidden = true; floating.stroke = Look.line; floating.shadow = { let s = NSShadow(); s.shadowBlurRadius = 18; s.shadowColor = .black.withAlphaComponent(0.18); return s }()
    blank.app = self; blank.autoresizingMask = [.width, .height]; card.addSubview(blank)
    handle.app = self; bar.isHidden = true
    plea.isHidden = true; plea.asker = { [self] in place(animated: false) }
    offer.isHidden = true; offer.press = { [self] in if let id = Extensions.storeID(current?.url) { extensions.addFromStore(id) } }
    [card, notch, offer, plea, floating, sidebar, handle, bar].forEach(root.addSubview)
    (window as! Window).app = self
    root.postsFrameChangedNotifications = true
    NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: root, queue: nil) { [weak self] _ in self?.place(animated: false) }
    place(animated: false)
  }
  private func place(animated: Bool) {
    let b = root.bounds, full = window.styleMask.contains(.fullScreen)
    let side = hidden ? 0 : savedWidth
    let top: CGFloat = hidden ? 26 : Look.inset
    let page = NSRect(x: hidden ? Look.inset : side, y: top, width: max(100, b.width - (hidden ? Look.inset : side) - Look.inset), height: max(100, b.height - top - Look.inset))
    let sideFrame = hidden ? (peeking ? NSRect(x: 6, y: 6, width: savedWidth, height: b.height - 12) : NSRect(x: -savedWidth - 24, y: 6, width: savedWidth, height: b.height - 12)) : NSRect(x: 0, y: 0, width: savedWidth, height: b.height)
    let still = !animated || Look.still
    if peeking { floating.isHidden = false }
    NSAnimationContext.runAnimationGroup { c in
      c.duration = still ? 0 : Look.slide; c.timingFunction = CAMediaTimingFunction(name: .easeOut); c.allowsImplicitAnimation = !still
      if still { card.frame = page; sidebar.frame = sideFrame; floating.frame = sideFrame } else { card.animator().frame = page; sidebar.animator().frame = sideFrame; floating.animator().frame = sideFrame }
    } completionHandler: { [self] in floating.isHidden = !peeking }
    notch.isHidden = !hidden; notch.frame = NSRect(x: b.width / 2 - 200, y: 6, width: 400, height: 16)
    handle.frame = NSRect(x: savedWidth - 4, y: 44, width: 8, height: max(0, b.height - 88)); handle.isHidden = hidden
    bar.frame = b; offer.frame = NSRect(x: page.midX - 88, y: page.maxY - 68, width: 176, height: 48)
    let ask = plea.size(page.width); plea.frame = NSRect(x: page.midX - ask.width / 2, y: page.maxY - 60, width: ask.width, height: ask.height)
    for k in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      guard let v = window.standardWindowButton(k) else { continue }
      v.isHidden = hidden && !peeking && !full
    }
  }
  func resizeSide(_ x: CGFloat) { savedWidth = min(max(x, Look.side.lowerBound), Look.side.upperBound); place(animated: false); save() }
  @objc func toggleSidebar() { hidden.toggle(); peeking = false; place(animated: true) }
  /// The hidden sidebar comes back at the left edge, after a short rest so a passing pointer shows nothing.
  func pointer(_ p: NSPoint) {
    guard hidden else { return }
    if peeking { if p.x > savedWidth + 60 { peeking = false; place(animated: true) } } else if p.x < 5 {
      if peekTimer == nil {
        let w = DispatchWorkItem { [self] in peekTimer = nil; if hidden, window.mouseLocationOutsideOfEventStream.x < 24 { peeking = true; place(animated: true) } }
        peekTimer = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.11, execute: w)
      }
    } else { peekTimer?.cancel(); peekTimer = nil }
  }
  func retint() {
    // A quiet wash of the page's own color. Text on it keeps the system contrast.
    var c: NSColor?
    if Look.prefs.tint, let w = current?.web, let p = (w.themeColor ?? w.underPageBackgroundColor)?.usingColorSpace(.sRGB), p.alphaComponent > 0.9, p.saturationComponent > 0.08 {
      c = p
    }
    if root.tint != c { root.tint = c; floating.tint = c }
  }
  private func showPage() {
    let w = current?.web
    for v in card.subviews where v !== blank && v !== w { v.removeFromSuperview() }
    if let w { if w.superview !== card { w.frame = card.bounds; card.addSubview(w) } }
    let failed = current?.failure
    if let failed { blank.show(.failed(current!.host, failed)) } else { blank.show(w == nil && current == nil ? .start : .waiting) }
    if failed != nil, let w { card.addSubview(blank, positioned: .above, relativeTo: w) }
    blank.isHidden = w != nil && failed == nil
    retint(); label()
  }
  func failureChanged(_ t: Tab) { if t === current { showPage() } }
  /// The yeti by the ice puts a tab away or hands it back; the big one does it too when it is on screen.
  private func act(_ m: YetiView.Motion) { sidebar.act(m); if !blank.isHidden, blank.state == .start { blank.yeti.play(m) } }
  private func label() {
    let id = Extensions.storeID(current?.url)
    offer.isHidden = secret || id == nil || extensions.has(id!)
    window.title = secret ? "Yeti, private" : current?.name ?? "Yeti"
    notch.stringValue = current.map { ($0.url?.scheme == "http" && $0.failure == nil ? "Not secure · " : "") + $0.host } ?? ""
  }

  // MARK: theme and effects

  /// Nothing is played for a window nobody sees.
  var showy: Bool { alwaysShowy || window.occlusionState.contains(.visible) }
  var alwaysShowy = false
  private(set) var effects: EffectsView?
  private var keeperSpot: NSRect? { hidden && !peeking ? nil : sidebar.keeper.map { root.convert($0.face, from: $0) }.flatMap { root.bounds.contains($0) ? $0 : nil } }
  private func overlay() -> EffectsView {
    if let effects { effects.frame = root.bounds; return effects }
    let v = EffectsView(frame: root.bounds); v.autoresizingMask = [.width, .height]; root.addSubview(v, positioned: .below, relativeTo: bar); effects = v; return v
  }
  private var kept: Theme?  // to go back to, while others are only being tried on
  func peek(_ t: Theme) { if kept == nil { kept = Look.theme }; paint(t) }
  func unpeek() { if let k = kept { kept = nil; paint(k) } }
  private func paint(_ t: Theme) {
    if t.id == Look.theme.id { return }
    Look.theme = t; restyle()
  }
  /// Colors or sizes changed: everything on screen follows.
  func restyle() { Self.all.filter { $0.window != nil }.forEach { $0.recolor() }; Appearance.refresh() }
  private func recolor() {
    card.layer?.cornerRadius = Look.card; if root.bounds.width > 0 { place(animated: false) }; retint()
    card.fill = Look.page; card.stroke = Look.line; floating.stroke = Look.line; notch.textColor = Look.soft
    root.needsDisplay = true; floating.needsDisplay = true; blank.needsDisplay = true; blank.yeti.needsDisplay = true; sidebar.keeper?.needsDisplay = true; offer.needsDisplay = true
    sidebar.refresh(); bar.repaint()
  }
  func wear(_ t: Theme, from p: NSPoint? = nil) {
    UserDefaults.standard.set(t.id, forKey: "theme")
    let p = p ?? NSPoint(x: root.bounds.midX, y: root.bounds.height * 0.3)
    guard showy, t.id != (kept ?? Look.theme).id else { kept = nil; return paint(t) }
    Task {
      let w = current?.failure == nil ? current?.web : nil
      let page: NSImage? = w == nil ? nil : await within(0.3) { answer in w!.takeSnapshot(with: nil) { i, _ in answer(i) } }
      unpeek()
      let old = picture(page); paint(t)
      if let old { overlay().reveal(old, from: p) {} }
    }
  }
  /// The window as it looks now. Pages are drawn by another process, so theirs is laid in place.
  func picture(_ page: NSImage?) -> CGImage? {
    let k = window.backingScaleFactor, z = root.bounds.size
    root.layoutSubtreeIfNeeded(); root.displayIfNeeded(); CATransaction.flush()
    guard let l = root.layer, let c = CGContext(data: nil, width: Int(z.width * k), height: Int(z.height * k), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
    c.scaleBy(x: k, y: k)
    c.saveGState(); if l.isGeometryFlipped { c.translateBy(x: 0, y: z.height); c.scaleBy(x: 1, y: -1) }; l.render(in: c); c.restoreGState()
    if let page = page?.bits {
      let r = card.frame, d = NSRect(x: r.minX, y: z.height - r.maxY, width: r.width, height: r.height)
      c.addPath(CGPath(roundedRect: d, cornerWidth: Look.card, cornerHeight: Look.card, transform: nil)); c.clip(); c.draw(page, in: d)
    }
    return c.makeImage()
  }
  @objc func showAppearance() { Appearance.show(self) }
  @objc func pickTheme(_ i: NSMenuItem) { wear(Theme.all[i.tag]) }
  @objc func tryThemes() { bar.show(.open, text: "theme ") }
  /// 0 follows the Mac, 1 is light, 2 is dark.
  @objc func pickLight(_ i: NSMenuItem) { setLight(i.tag) }
  func setLight(_ n: Int) { UserDefaults.standard.set(n, forKey: "light"); light() }
  private func light() { NSApp.appearance = [nil, NSAppearance(named: .aqua), NSAppearance(named: .darkAqua)][min(2, max(0, UserDefaults.standard.integer(forKey: "light")))] }

  // MARK: tabs

  @discardableResult
  func open(_ url: URL?, opener: Tab?, background: Bool, config: WKWebViewConfiguration? = nil) -> Tab {
    let t = Tab(self, url: url); t.opener = opener; t.group = opener?.group; t.jar = opener?.jar; if let opener { t.group?.agent?.follow(t, from: opener) }
    // Next to the tab that opened it, else on top of the loose ones.
    let at = opener.flatMap { o in o.pinned ? nil : tabs.firstIndex { $0 === o }.map { $0 + 1 } } ?? tabs.filter(\.pinned).count
    if opener == nil, let g = into, let i = tabs.lastIndex(where: { $0.group === g }) { t.group = g; tabs.insert(t, at: i + 1) } else { tabs.insert(t, at: at) }
    into = nil; if t.jar == nil { extensions.controller?.didOpenTab(t) }
    if let config { t.wake(config) }
    if background { engine.ready { t.wake(); self.changed() } } else { select(t) }
    changed(); return t
  }
  func select(_ t: Tab) {
    if t === current { return }
    current?.seen = Date()
    if t.jar == nil { extensions.controller?.didActivateTab(t, previousActiveTab: current?.jar == nil ? current : nil) }
    current = t; t.seen = Date()
    if t.stashed {
      let k = keeperSpot, img = showy ? t.still?.bits : nil
      t.stashed = false; act(.wake)
      if let k, let img { overlay().untuck(img, from: k, to: card.frame) {} }
    }
    sidebar.refresh(); sidebar.reveal(t); showPage()
    engine.ready { [self] in
      guard current === t else { return }
      t.wake(); showPage()
      if bar.isHidden, let w = t.web { window.makeFirstResponder(w) }
    }
    save()
  }
  func close(_ t: Tab, thenShow next: Tab? = nil, undoable: Bool = true) {
    guard let i = tabs.firstIndex(where: { $0 === t }) else { return }
    let near = next ?? tabs.filter { $0 !== t && !$0.stashed && ($0.awake || !$0.pinned) }.max { $0.seen < $1.seen }
    if t.pinned {
      // A pin is always there. Closing it lets the page rest; what was typed stays safe.
      if t === current { current = nil; if let near { select(near) } else { showPage() } }
      if t.awake { Task { if case .stay(let why) = await t.trySleep(pressure: .critical) { sidebar.say("Still awake: \(why)") } } }
    } else {
      if undoable, t.jar == nil { closed.append((t.saved, i, t.group)); if closed.count > 50 { closed.removeFirst() } }
      tabs.remove(at: i); if t.jar == nil { extensions.controller?.didCloseTab(t, windowIsClosing: false) }; t.forget()
      if t === current { current = nil; if let near, tabs.contains(where: { $0 === near }) { select(near) } else { showPage() } }
    }
    changed()
  }
  func move(_ t: Tab, onto o: Tab, below: Bool) {
    guard let i = tabs.firstIndex(where: { $0 === t }) else { return }
    if o.pinned != t.pinned { t.home = o.pinned ? (t.url ?? o.home) : nil }
    t.stashed = o.stashed && t !== current; t.group = o.pinned || o.stashed ? t.group : o.group
    tabs.remove(at: i)
    let j = tabs.firstIndex { $0 === o }! + (below ? 1 : 0)
    tabs.insert(t, at: j); sidebar.refresh()
  }
  func moveToEnd(_ t: Tab) { t.home = nil; t.group = nil; t.stashed = false; tabs.removeAll { $0 === t }; tabs.append(t); sidebar.refresh() }
  func changed() { tabs = ordered(tabs); sidebar.refresh(); label(); save() }
  func pageChanged() { showPage() }
  func tabChanged(_ t: Tab) { if t.jar == nil { extensions.controller?.didChangeTabProperties([.title, .URL, .loading], for: t) }; sidebar.redraw(t); if t === current { label() }; save() }
  func save(now: Bool = false) {
    store.save({ [self] in Session(tabs: tabs.filter { $0.jar == nil }.map(\.saved), current: (current ?? lastShown)?.id, sidebarWidth: savedWidth, frame: NSStringFromRect(window.frame), groups: groups.map(\.saved)) }, now: now)
  }

  // MARK: sleep

  /// The clock runs only while there is a hidden page that could sleep.
  func livePagesChanged() {
    let need = tabs.contains { $0.awake && $0 !== current }
    if need, timer == nil {
      let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.sweep(.normal) }
      t.tolerance = 15; RunLoop.main.add(t, forMode: .common); timer = t
    } else if !need { timer?.invalidate(); timer = nil }
    Self.endurance.pagesChanged(Self.all.contains { $0.tabs.contains(where: \.awake) })
  }
  func sweep(_ p: Pressure) {
    // Loose tabs left alone for half a day go on ice. Nothing is closed.
    let old = tabs.filter { !$0.pinned && !$0.stashed && $0 !== current && Date().timeIntervalSince($0.seen) > 12 * 3600 }
    if !old.isEmpty { old.forEach { $0.stashed = true }; sidebar.refresh(); act(.keep); sidebar.say(old.count == 1 ? "Yeti put 1 tab on ice" : "Yeti put \(old.count) tabs on ice") }
    if sweeping { return }
    sweeping = true
    Task {
      // One at a time, oldest first: saving many at once asks for memory at the worst moment.
      for t in tabs.filter({ $0.awake && $0 !== current }).sorted(by: { $0.seen < $1.seen }) { _ = await t.trySleep(pressure: p) }
      sweeping = false; livePagesChanged()
    }
  }
  func stash(_ t: Tab) {
    guard t === current, showy, let w = t.web, t.failure == nil else { return putOnIce(t, nil) }
    Task {
      let img: NSImage? = await within(0.3) { answer in w.takeSnapshot(with: nil) { i, _ in answer(i) } }
      if tabs.contains(where: { $0 === t }) { putOnIce(t, img) }
    }
  }
  private func putOnIce(_ t: Tab, _ img: NSImage?) {
    if t === current { let next = tabs.filter { $0 !== t && !$0.stashed && !$0.pinned }.max { $0.seen < $1.seen }; current = nil; if let next { select(next) } else { showPage() } }
    t.stashed = true; changed()
    // The page folds into the yeti, who shuts his eyes on it.
    if let cg = img?.bits, let k = keeperSpot { overlay().tuck(cg, from: card.frame, to: k) { [weak self] in self?.act(.keep) } } else { act(.keep) }
    Task { if case .stay(let why) = await t.trySleep(pressure: .critical, picture: img), t.awake { sidebar.say("Still awake: \(why)") } }
  }

  // MARK: outside

  func openOutside(_ u: URL, from host: String) {
    guard let app = NSWorkspace.shared.urlForApplication(toOpen: u) else { return }
    let q = NSAlert(); q.messageText = "Open in \(app.deletingPathExtension().lastPathComponent)?"; q.informativeText = "\(host) wants to open another app."
    q.addButton(withTitle: "Open"); q.addButton(withTitle: "Cancel")
    q.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { NSWorkspace.shared.open(u) } }
  }
  func keep(_ d: WKDownload, for t: Tab) { downloads[ObjectIdentifier(d)] = (d, t, nil) }
  func downloadStarted(_ d: WKDownload, _ u: URL) { downloads[ObjectIdentifier(d)]?.file = u; sidebar.say("Downloading \(u.lastPathComponent)") }
  func downloadEnded(_ d: WKDownload, error: Error?) {
    guard let x = downloads.removeValue(forKey: ObjectIdentifier(d)) else { return }
    if let error { return sidebar.say("Download failed: \(error.localizedDescription)") }
    if let f = x.file { sidebar.say("Done: \(f.lastPathComponent)") { NSWorkspace.shared.activateFileViewerSelecting([f]) } }
  }

  // MARK: command bar

  func suggest(_ text: String, _ mode: CommandBar.Mode) -> [CommandBar.Item] {
    let t = text.trimmingCharacters(in: .whitespaces), words = t.lowercased().split(separator: " ").map(String.init)
    var out: [CommandBar.Item] = []
    let others = tabs.filter { $0 !== current }
    let hit = { (s: String) in words.allSatisfy { s.lowercased().contains($0) } }
    let tabItem = { (x: Tab) in CommandBar.Item(icon: "square.on.square", image: self.store.icon(x.host), title: x.name, detail: x.stashed ? "on ice" : "open tab") { self.select(x) } }
    if words.isEmpty { return others.sorted { $0.seen > $1.seen }.prefix(6).map(tabItem) }
    if words[0] == "history" || words[0] == "bookmarks" {
      let rest = Array(words.dropFirst())
      var l = words[0] == "history" ? store.search(rest, limit: 10, latest: true).map { v in place(v.url, v.title, "clock", Self.ago.localizedString(for: v.last, relativeTo: Date()), mode) }
        : store.bookmarks(rest, limit: 10).map { place($0.url, $0.title, "star", Links.host($0.url), mode) }
      if !rest.isEmpty, let u = Links.resolve(t) { l.append(.init(icon: "magnifyingglass", image: nil, title: t, detail: "search") { [self] in open(u, opener: nil, background: false) }) }
      if !l.isEmpty { return l }
    }
    if words[0] == "theme" || words[0] == "themes" {
      let name = words.dropFirst().joined(separator: " "), l = Theme.all.filter { name.isEmpty || $0.name.lowercased().contains(name) }
      if !l.isEmpty { return l.map { x in .init(icon: "circle", image: Look.swatch(x), title: x.name, detail: x.id == (kept ?? Look.theme).id ? "in use" : "theme", run: { self.wear(x) }, peek: { self.peek(x) }) } }
    }
    let edited = mode == .edit && t == current?.url?.absoluteString
    if let u = Links.resolve(t) {
      let search = u.host() == "www.google.com" && !t.contains("google.com")
      let go = CommandBar.Item(icon: search ? "magnifyingglass" : "arrow.right", image: nil, title: t, detail: search ? "search" : "open") { [self] in
        if mode == .edit, let c = current { engine.ready { c.go(u); self.showPage() } } else { open(u, opener: nil, background: false) }
      }
      if edited { return [go] }
      let open = others.filter { hit($0.name + " " + ($0.url?.absoluteString ?? "")) }.sorted { $0.seen > $1.seen }.prefix(3).map(tabItem)
      let cmds = groups.filter { hit($0.name + " group") }.prefix(2).map { g in CommandBar.Item(icon: "", image: Group.dot(g.hue), title: g.name, detail: "group · \(members(g).count)") { [self] in g.open = true; if let t = members(g).max(by: { $0.seen < $1.seen }) { select(t) }; changed() } } + commands.filter { hit($0.title) }.prefix(2)
      // A strong match on an open tab goes first; otherwise what was typed does.
      let strong = others.contains { $0.host.hasPrefix(t.lowercased()) } && search
      out = (strong ? open + [go] : [go] + open) + cmds
    }
    var seen = Set(others.compactMap { $0.url?.absoluteString })
    for b in store.bookmarks(words, limit: 3) where seen.insert(b.url.absoluteString).inserted { out.append(place(b.url, b.title, "star", "bookmark", mode)) }
    for v in store.search(words, limit: 8) where !seen.contains(v.url.absoluteString) && out.count < 8 { out.append(place(v.url, v.title, "clock", Links.host(v.url), mode)) }
    return Array(out.prefix(8))
  }
  private func place(_ u: URL, _ title: String, _ icon: String, _ detail: String, _ mode: CommandBar.Mode) -> CommandBar.Item {
    .init(icon: icon, image: store.icon(Links.host(u)), title: title.isEmpty ? u.absoluteString : title, detail: detail) { [self] in
      if mode == .edit, let c = current { engine.ready { c.go(u); self.showPage() } } else { open(u, opener: nil, background: false) }
    }
  }
  private static let ago: RelativeDateTimeFormatter = { let f = RelativeDateTimeFormatter(); f.locale = Locale(identifier: "en_US"); f.unitsStyle = .short; return f }()
  private var commands: [CommandBar.Item] {
    func c(_ i: String, _ t: String, _ k: String, _ s: Selector) -> CommandBar.Item { .init(icon: i, image: nil, title: t, detail: k) { [self] in _ = perform(s) } }
    return [c("pin", current?.pinned == true ? "Unpin tab" : "Pin tab", "⌘D", #selector(togglePin)), c("moon.zzz", "Put tab on ice", "⌥⌘W", #selector(stashCurrent)),
      c("sidebar.left", "Show or hide tabs", "⌘S", #selector(toggleSidebar)), c("arrow.uturn.backward", "Reopen closed tab", "⇧⌘T", #selector(reopen)),
      c("shield", unblocked.contains(current?.host ?? "") ? "Turn blocker on for this site" : "Turn blocker off for this site", "", #selector(toggleBlocker)),
      c("text.magnifyingglass", "Find on this page", "⌘F", #selector(findInPage)), c("printer", "Print", "⌘P", #selector(printPage)),
      c("rectangle.3.group", "Group this tab", "⌃⌘G", #selector(groupCurrent)), c("rectangle.3.group", "Group tabs by site", "", #selector(groupBySite)),
      c("star", store.marked(current?.url) ? "Remove bookmark" : "Bookmark this page", "⇧⌘D", #selector(toggleBookmark)), c("star", "Bookmarks…", "⌥⌘B", #selector(showBookmarks)), c("clock", "History…", "⌘Y", #selector(showHistory)),
      c("eye.slash", "New private window", "⇧⌘N", #selector(newPrivateWindow)),
      c("paintpalette", "Change theme…", "", #selector(tryThemes)), c("slider.horizontal.3", "Appearance…", "⌘,", #selector(showAppearance)), c("puzzlepiece.extension", "Browse extensions", "", #selector(findExtensions)), c("puzzlepiece.extension", "Add extension from a file…", "", #selector(addExtensionFile)),
      c("square.and.arrow.down", "Import from another browser…", "", #selector(importData)), .init(icon: "sparkle", image: nil, title: Agents.shared.on ? "Stop letting AI agents connect" : "Let AI agents connect", detail: "MCP") { [self] in Agents.shared.on.toggle(); sidebar.say(Agents.shared.on ? "Agents may ask to come in. See the Agents menu" : "No agent can connect") }, c("house", "Make Yeti the default browser", "", #selector(makeDefault)), c("trash", "Clear history and site data", "", #selector(clearData))] + extensions.list.map { x in .init(icon: "puzzlepiece.extension", image: extensions.icon(x.context), title: x.record.name, detail: "extension") { [self] in extensions.perform(x.context) } }
  }
  func find(_ s: String, back: Bool) {
    let c = WKFindConfiguration(); c.backwards = back; c.wraps = true
    current?.web?.find(s, configuration: c) { [weak self] r in if !r.matchFound { self?.sidebar.say("“\(s)” not found") } }
  }

  // MARK: actions

  @objc func newTab() { into = nil; bar.show(.open) }
  func addTab(to g: Group) { bar.show(.open); into = g }
  @objc func editAddress() { current == nil ? bar.show(.open) : bar.show(.edit, text: current?.url?.absoluteString ?? "") }
  @objc func findInPage() { if current?.awake == true { bar.show(.find) } }
  @objc func closeTab() { if !bar.isHidden { bar.hide() } else if let c = current { close(c) } else { window.performClose(nil) } }
  @objc func reopen() {
    guard let (s, i, g) = closed.popLast() else { return }
    let t = Tab(self, saved: s); t.group = g; tabs.insert(t, at: min(i, tabs.count)); changed(); select(t)
  }
  @objc func reload() { current?.web?.reload() }
  @objc func goBack() { current?.back() }
  @objc func goForward() { current?.web?.goForward() }
  @objc func togglePin() { guard let c = current else { return }; c.home = c.pinned ? nil : c.url; changed() }
  @objc func toggleBookmark() {
    guard let u = current?.url, u.scheme?.hasPrefix("http") == true else { return }
    if store.marked(u) { store.unmark(u); sidebar.say("Bookmark removed") } else { store.mark([Bookmark(url: u, title: current!.name)]); sidebar.say("Bookmarked. Find it with ⌘T") }
  }
  @objc func showBookmarks() { bar.show(.open, text: "bookmarks ") }
  @objc func showHistory() { bar.show(.open, text: "history ") }
  @objc func stashCurrent() { if let c = current, !c.pinned { stash(c) } }
  @objc func copyLink() { if let u = current?.url { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Links.clean(u).absoluteString, forType: .string); sidebar.say("Link copied") } }
  @objc func zoomIn() { current?.web?.pageZoom *= 1.1 }
  @objc func zoomOut() { current?.web?.pageZoom /= 1.1 }
  @objc func zoomReset() { current?.web?.pageZoom = 1 }
  @objc func nextTab() { step(1) }
  @objc func previousTab() { step(-1) }
  @objc func lastTab() { if let t = tabs.filter({ $0 !== current && !$0.stashed }).max(by: { $0.seen < $1.seen }) { select(t) } }
  private func step(_ d: Int) {
    let v = tabs.filter(shown); guard !v.isEmpty else { return }
    let i = v.firstIndex { $0 === current } ?? (d > 0 ? -1 : 0); select(v[(i + d + v.count) % v.count])
  }
  @objc func selectNumber(_ m: NSMenuItem) { let v = tabs.filter(shown); if m.tag == 9 { if let l = v.last { select(l) } } else if v.indices.contains(m.tag - 1) { select(v[m.tag - 1]) } }
  @objc func printPage() {
    guard let w = current?.web else { return }
    let o = w.printOperation(with: .shared); o.view?.frame = NSRect(x: 0, y: 0, width: 595, height: 842); o.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
  }
  @objc func toggleBlocker() {
    guard let c = current, !c.host.isEmpty else { return }
    if unblocked.remove(c.host) == nil { unblocked.insert(c.host) }
    if !secret { UserDefaults.standard.set(Array(unblocked), forKey: "unblocked") }
    if let w = c.web { engine.apply(to: w, host: c.host); w.reload() }
  }
  @objc func findExtensions() { browser.window.makeKeyAndOrderFront(nil); browser.open(URL(string: "https://chromewebstore.google.com/category/extensions")!, opener: nil, background: false) }
  @objc func addExtensionFile() { browser.extensions.addFromFile() }
  @objc func makeDefault() { NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "http") { _ in }; NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "https") { _ in } }
  @objc func checkUpdates() { Updates.shared.ready == nil ? Updates.shared.check(aloud: true) : Updates.shared.restart() }
  @objc func toggleUpdates() { Updates.shared.on.toggle() }
  @objc func clearData() {
    if secret { return browser.clearData() } // here there is nothing to clear
    let q = NSAlert(); q.messageText = "Clear history and site data?"; q.informativeText = "You will be signed out of every site. This cannot be undone. Your tabs stay."; q.addButton(withTitle: "Clear"); q.addButton(withTitle: "Cancel")
    q.beginSheetModal(for: window) { [self] r in
      guard r == .alertFirstButtonReturn else { return }
      wipe()
      WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { self.save(now: true); self.sidebar.say("All clear") }
    }
  }
  func wipe() { store.clearHistory(); store.clearIcons(); closed = []; tabs.forEach { $0.scrub() } }
  func menu(for t: Tab) -> NSMenu {
    let m = NSMenu()
    func add(_ s: String, _ f: @escaping () -> Void) { let i = ActionItem(s, f); m.addItem(i) }
    add(t.pinned ? "Unpin" : "Pin") { t.home = t.pinned ? nil : t.url; self.changed() }
    if let h = t.home, h != t.url { add("Back to the pinned page") { self.select(t); t.go(h) } }
    if !t.pinned { add("Put on ice") { self.stash(t) }; groupItems(for: t).forEach(m.addItem) }
    add("Copy link") { if let u = t.url { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Links.clean(u).absoluteString, forType: .string) } }
    m.addItem(.separator()); add(t.pinned ? "Rest" : "Close") { self.close(t) }
    return m
  }
  func validateMenuItem(_ i: NSMenuItem) -> Bool {
    switch i.action {
    case #selector(pickTheme(_:)): i.state = Theme.all[i.tag].id == Look.theme.id ? .on : .off; return true
    case #selector(pickLight(_:)): i.state = UserDefaults.standard.integer(forKey: "light") == i.tag ? .on : .off; return true
    case #selector(checkUpdates): i.title = Updates.shared.ready.map { "Restart to update to \($0)" } ?? "Check for updates…"; return true
    case #selector(toggleUpdates): i.state = Updates.shared.on ? .on : .off; return Updates.shared.installed
    case #selector(toggleBookmark): i.title = store.marked(current?.url) ? "Remove bookmark" : "Bookmark this page"; return current?.url != nil
    case #selector(goBack): return current?.canGoBack == true
    case #selector(goForward): return current?.web?.canGoForward == true
    case #selector(reopen): return !closed.isEmpty
    case #selector(reload), #selector(findInPage), #selector(printPage), #selector(zoomIn), #selector(zoomOut), #selector(zoomReset), #selector(copyLink), #selector(togglePin), #selector(toggleBlocker): return current != nil
    case #selector(ungroupCurrent): return current?.group != nil
    case #selector(groupCurrent), #selector(stashCurrent): return current.map { !$0.pinned } ?? false
    default: return true
    }
  }

  private func makeMenu() -> NSMenu {
    let main = NSMenu()
    func menu(_ t: String, _ items: [NSMenuItem]) { let i = NSMenuItem(), m = NSMenu(title: t); items.forEach(m.addItem); i.submenu = m; main.addItem(i) }
    func me(_ t: String, _ s: Selector, _ k: String, _ mod: NSEvent.ModifierFlags = .command, tag: Int = 0) -> NSMenuItem { let i = NSMenuItem(title: t, action: s, keyEquivalent: k); i.keyEquivalentModifierMask = mod; i.target = Front.shared; i.tag = tag; return i }
    func sys(_ t: String, _ s: Selector, _ k: String, _ mod: NSEvent.ModifierFlags = .command) -> NSMenuItem { let i = NSMenuItem(title: t, action: s, keyEquivalent: k); i.keyEquivalentModifierMask = mod; return i }
    let up = String(UnicodeScalar(NSUpArrowFunctionKey)!), down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
    menu("Yeti", [sys("About Yeti", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""), me("Check for updates…", #selector(checkUpdates), ""), me("Update by itself", #selector(toggleUpdates), ""), .separator(), me("Appearance…", #selector(showAppearance), ","), .separator(), me("Import from another browser…", #selector(importData), ""), me("Make default browser…", #selector(makeDefault), ""), me("Clear history and site data…", #selector(clearData), ""), .separator(), sys("Hide Yeti", #selector(NSApplication.hide(_:)), "h"), sys("Quit", #selector(NSApplication.terminate(_:)), "q")])
    menu("Tab", [me("New tab", #selector(newTab), "t"), me("New private window", #selector(newPrivateWindow), "n", [.command, .shift]), me("Edit address", #selector(editAddress), "l"), .separator(), me("Close tab", #selector(closeTab), "w"), me("Reopen closed tab", #selector(reopen), "t", [.command, .shift]), me("Put on ice", #selector(stashCurrent), "w", [.command, .option]), me("Pin or unpin", #selector(togglePin), "d"), .separator(), me("Bookmark this page", #selector(toggleBookmark), "d", [.command, .shift]), me("Bookmarks…", #selector(showBookmarks), "b", [.command, .option]), me("History…", #selector(showHistory), "y"), .separator(), me("Group this tab", #selector(groupCurrent), "g", [.command, .control]), me("Remove from group", #selector(ungroupCurrent), ""), me("Group tabs by site", #selector(groupBySite), ""), .separator(), me("Last used tab", #selector(lastTab), "\t", .control), me("Next tab", #selector(nextTab), down, [.command, .option]), me("Previous tab", #selector(previousTab), up, [.command, .option])] + (1...9).map { me("Tab \($0)", #selector(selectNumber(_:)), "\($0)", tag: $0) })
    menu("Edit", [sys("Undo", Selector(("undo:")), "z"), sys("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(), sys("Cut", #selector(NSText.cut(_:)), "x"), sys("Copy", #selector(NSText.copy(_:)), "c"), sys("Paste", #selector(NSText.paste(_:)), "v"), sys("Select all", #selector(NSText.selectAll(_:)), "a"), .separator(), me("Copy page link", #selector(copyLink), "c", [.command, .shift]), me("Find on page…", #selector(findInPage), "f")])
    menu("View", [me("Show or hide tabs", #selector(toggleSidebar), "s"), .separator(), me("Back", #selector(goBack), "["), me("Forward", #selector(goForward), "]"), me("Reload", #selector(reload), "r"), .separator(), me("Zoom in", #selector(zoomIn), "+"), me("Zoom out", #selector(zoomOut), "-"), me("Actual size", #selector(zoomReset), "0"), .separator(), me("Blocker on this site", #selector(toggleBlocker), ""), me("Print…", #selector(printPage), "p"), sys("Full screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])])
    let looks = NSMenu(title: "Theme"), holder = NSMenuItem(title: "Theme", action: nil, keyEquivalent: "")
    for (n, t) in Theme.all.enumerated() { let i = me(t.name, #selector(pickTheme(_:)), "", tag: n); i.image = Look.swatch(t); looks.addItem(i) }
    looks.addItem(.separator()); for (n, t) in ["Match the Mac", "Light", "Dark"].enumerated() { looks.addItem(me(t, #selector(pickLight(_:)), "", tag: n)) }
    holder.submenu = looks; main.items.last!.submenu!.insertItem(holder, at: 1)
    menu("Extensions", [me("Browse the store…", #selector(findExtensions), ""), me("From a file…", #selector(addExtensionFile), "")])
    main.items.last!.submenu!.delegate = self
    menu("Agents", []); agentMenu = main.items.last!.submenu; agentMenu?.delegate = self
    menu("Window", [sys("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), sys("Zoom", #selector(NSWindow.performZoom(_:)), "")])
    return main
  }

  /// The installed extensions, listed when the menu opens.
  func menuNeedsUpdate(_ m: NSMenu) {
    if m === agentMenu { return Agents.shared.fill(m) }
    while m.numberOfItems > 2 { m.removeItem(at: 2) }
    if !extensions.list.isEmpty { m.addItem(.separator()) }
    for x in extensions.list { let i = NSMenuItem(title: x.record.name, action: nil, keyEquivalent: ""), s = extensions.menu(x.context); s.insertItem(ActionItem("Open") { [self] in extensions.perform(x.context) }, at: 0); i.submenu = s; m.addItem(i) }
  }

  /// Menus act on the window in front.
  final class Front: NSObject, NSMenuItemValidation {
    static let shared = Front()
    var active: Browser { Browser.all.first { $0.window === NSApp.keyWindow } ?? Browser.all.first { $0.window === NSApp.mainWindow } ?? browser }
    override func responds(to s: Selector!) -> Bool { super.responds(to: s) || active.responds(to: s) }
    override func forwardingTarget(for s: Selector!) -> Any? { active }
    func validateMenuItem(_ i: NSMenuItem) -> Bool { active.validateMenuItem(i) }
  }

  // MARK: small views

  /// On a store page: the button that Google's own one cannot be here.
  final class Offer: NSView {
    var press: () -> Void = {}
    override var isFlipped: Bool { true }
    override func draw(_ d: NSRect) {
      Look.ink.setFill(); NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
      YetiView.draw(in: NSRect(x: 16, y: 11, width: 26, height: 26), Look.page, Look.page)
      Look.text("Add to Yeti", .systemFont(ofSize: 15, weight: .semibold), Look.page, in: NSRect(x: 54, y: 0, width: bounds.width - 60, height: bounds.height))
    }
    override func mouseDown(with e: NSEvent) { press() }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { "Add to Yeti" }
    override func accessibilityPerformPress() -> Bool { press(); return true }
  }

  final class ActionItem: NSMenuItem {
    private let f: () -> Void
    init(_ t: String, _ f: @escaping () -> Void) { self.f = f; super.init(title: t, action: #selector(go), keyEquivalent: ""); target = self }
    required init(coder: NSCoder) { fatalError() }
    @objc func go() { f() }
  }
  final class Window: NSWindow {
    weak var app: Browser?
    override func sendEvent(_ e: NSEvent) {
      if e.type == .mouseMoved || e.type == .leftMouseDragged { app?.pointer(e.locationInWindow) }
      super.sendEvent(e)
    }
    override func becomeKey() { super.becomeKey(); acceptsMouseMovedEvents = true; app?.extensions.controller?.didFocusWindow(app) }
    /// Yeti's own shortcuts win over an extension's.
    override func performKeyEquivalent(with e: NSEvent) -> Bool { super.performKeyEquivalent(with: e) || NSApp.mainMenu?.performKeyEquivalent(with: e) == true || app?.extensions.key(e) == true }
  }
  final class Handle: NSView {
    weak var app: Browser?
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDown(with e: NSEvent) { while let n = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), n.type == .leftMouseDragged { app?.resizeSide(n.locationInWindow.x) } }
  }
  /// The start screen and the "did not open" screen: the yeti, two lines, and no web page behind them.
  final class Blank: NSView {
    enum State: Equatable { case waiting, start, failed(String, String) }
    weak var app: Browser?
    let yeti = YetiView(frame: NSRect(x: 0, y: 0, width: 96, height: 96))
    private(set) var state = State.waiting
    override var isFlipped: Bool { true }
    override init(frame: NSRect) { super.init(frame: frame); addSubview(yeti) }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ s: State) {
      if s == state { return }
      state = s; yeti.isHidden = s == .waiting; needsLayout = true; needsDisplay = true
      switch s { case .start: yeti.play(.hello); case .failed: yeti.play(.notFound); case .waiting: break }
    }
    private var top: CGFloat { bounds.midY - size - 4 }
    private var size: CGFloat { max(64, min(96, bounds.height * 0.2)) }
    override func layout() { super.layout(); yeti.frame = NSRect(x: bounds.midX - size / 2, y: top, width: size, height: size) }
    private var lines: (String, String) {
      switch state { case .waiting: ("", ""); case .start: app?.secret == true ? ("I saw nothing.", "History and cookies go when this window closes.\nDownloads and bookmarks stay.") : ("Hey, bro.", "⌘T and go."); case .failed(let host, let why): ("It didn’t open.", (host.isEmpty ? "" : host + "\n") + why + "\nClick to try again.") }
    }
    override func draw(_ d: NSRect) {
      if case .failed = state { Look.page.setFill(); bounds.fill() }
      let p = NSMutableParagraphStyle(); p.alignment = .center; p.lineSpacing = 3
      let w = min(440, bounds.width - 40)
      (lines.0 as NSString).draw(in: NSRect(x: bounds.midX - w / 2, y: top + size + 14, width: w, height: 26), withAttributes: [.font: NSFont.systemFont(ofSize: 19, weight: .semibold), .foregroundColor: Look.ink, .paragraphStyle: p])
      (lines.1 as NSString).draw(in: NSRect(x: bounds.midX - w / 2, y: top + size + 44, width: w, height: 90), withAttributes: [.font: Look.mono(12), .foregroundColor: Look.soft, .paragraphStyle: p])
    }
    override func mouseDown(with e: NSEvent) { press() }
    private func press() { switch state { case .start: app?.newTab(); case .failed: app?.reload(); case .waiting: break } }
    override func isAccessibilityElement() -> Bool { state != .waiting }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { state == .start ? "New tab" : lines.0 + " " + lines.1 }
    override func accessibilityPerformPress() -> Bool { press(); return state != .waiting }
  }
}
