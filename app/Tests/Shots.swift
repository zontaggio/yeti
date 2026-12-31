import AppKit

/// SHOTS=<folder>: photographs the app's own window in its main states. Needs no screen-recording permission.
private typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
func shoot(_ b: Browser, _ name: String, window: NSWindow? = nil) async {
  let f = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), to: Grab.self)
  guard let i = f(.null, 8, UInt32((window ?? b.window).windowNumber), 1)?.takeRetainedValue() else { return print("no picture: \(name)") }
  let dir = URL(fileURLWithPath: (ProcessInfo.processInfo.environment["SHOTS"] ?? ProcessInfo.processInfo.environment["REAL"])!)
  if window != nil { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: dir.appending(path: name + ".png")); return }
  // Web pages are drawn by another process and stay out of the window photo, so WebKit's own picture is laid in place.
  let out = NSImage(size: b.window.frame.size); let page = b.current?.web, bar = b.window.contentView!.subviews.last!
  let shot = try? await page?.takeSnapshot(configuration: nil)
  out.lockFocus(); NSImage(cgImage: i, size: out.size).draw(in: NSRect(origin: .zero, size: out.size))
  if let shot, let page, bar.isHidden, b.blank.isHidden { let r = page.convert(page.bounds, to: nil); NSBezierPath(roundedRect: r, xRadius: Look.card, yRadius: Look.card).addClip(); shot.draw(in: r) }
  for v in [b.offer, b.plea] as [NSView] where !v.isHidden { let r = v.convert(v.bounds, to: nil), k = CGFloat(i.width) / out.size.width
    if let c = i.cropping(to: CGRect(x: r.minX * k, y: (out.size.height - r.maxY) * k, width: r.width * k, height: r.height * k)) { NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).setClip(); NSImage(cgImage: c, size: r.size).draw(in: r) } }
  out.unlockFocus()
  print(name, "window visible:", b.window.occlusionState.contains(.visible), "page:", shot?.size ?? .zero)
  try? NSBitmapImageRep(data: out.tiffRepresentation!)?.representation(using: .png, properties: [:])?.write(to: dir.appending(path: name + ".png"))
}
func runShots(_ b: Browser) async {
  let wait = { (s: Double) in try? await Task.sleep(for: .seconds(s)) }
  let dark = ProcessInfo.processInfo.environment["DARK"] != nil, tag = dark ? "dark" : "light"
  NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
  UserDefaults.standard.removeObject(forKey: "theme")
  if ProcessInfo.processInfo.environment["AGENT"] != nil { // an agent at work beside the person, and then asking for them
    for u in ["https://www.apple.com/mac-mini/", "https://github.com/zontaggio/yeti"] { _ = b.open(URL(string: u)!, opener: nil, background: false) }
    let mine = b.current!, a = Agent(b, name: "Claude Code", via: "Terminal", lasting: false); await wait(4)
    for u in ["https://en.wikipedia.org/wiki/Yeti", "https://news.ycombinator.com", "https://www.openstreetmap.org/login"] { _ = try? await a.call("open", ["url": u]) }
    b.select(mine); await wait(1.5); await shoot(b, "agent-\(tag)")
    Task { _ = try? await a.call("ask_user", ["what": "Sign in to OpenStreetMap, please"]) }; await wait(2.5); await shoot(b, "agent-asks-\(tag)"); exit(0)
  }
  await wait(7); await shoot(b, "window-\(tag)")
  if ProcessInfo.processInfo.environment["THEMES"] != nil {
    for t in Theme.all { b.peek(t); await wait(0.4); await shoot(b, "theme-\(t.id)-\(tag)") }
    b.unpeek(); b.alwaysShowy = true; b.wear(Theme.all[3], from: NSPoint(x: 620, y: 300)); await wait(0.35); await shoot(b, "reveal-\(tag)"); await wait(1); b.wear(Theme.all[0]); await wait(1.2)
    b.tryThemes(); await wait(0.6); await shoot(b, "themes-\(tag)")
    if let i = b.picture(nil) { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOTS"]! + "/copy-\(tag).png")) }
    exit(0)
  }
  Appearance.show(b); await wait(0.6); if let w = Appearance.window { await shoot(b, "appearance-\(tag)", window: w); w.close() }
  if let t = b.tabs.first(where: { !$0.pinned && $0 !== b.current && !$0.stashed }) { b.stash(t); await wait(0.36); await shoot(b, "put-away-\(tag)"); await wait(1.4) }
  let lost = b.open(URL(string: "http://127.0.0.1:9/")!, opener: nil, background: false); await wait(2.5); await shoot(b, "did-not-open-\(tag)"); b.close(lost); await wait(1.5)
  b.iceOpen = true; b.sidebar.refresh(); b.newTab(); await wait(0.8); await shoot(b, "command-bar-\(tag)")
  b.closeTab(); b.toggleSidebar(); await wait(0.6); await shoot(b, "no-sidebar-\(tag)")
  b.toggleSidebar(); b.iceOpen = false
  for t in b.tabs where t.awake { b.close(t) }
  while let c = b.current { b.close(c) }
  await wait(0.8); await shoot(b, "start-\(tag)")
  exit(0)
}
