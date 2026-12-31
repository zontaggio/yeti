import AppKit
import CryptoKit
import WebKit

private var failed = 0
private func check(_ ok: Bool, _ what: String) { print((ok ? "ok    " : "FAIL  ") + what); if !ok { failed += 1 } }
private func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
// By the clock, not by the key: macOS keeps finished animations on a covered window until it is seen again.
private func moving(_ l: CALayer?) -> Bool {
  guard let l else { return false }
  let live = (l.animationKeys() ?? []).compactMap { l.animation(forKey: $0) }.contains { $0.beginTime == 0 || $0.repeatCount > 0 || $0.repeatDuration > 0 || $0.beginTime + $0.duration > CACurrentMediaTime() }
  return live || (l.sublayers ?? []).contains(where: moving)
}
private func until(_ s: Double = 8, _ f: () -> Bool) async { let end = Date().addingTimeInterval(s); while !f(), Date() < end { await pause(0.05) } }
extension Tab {
  fileprivate func js(_ s: String) async -> Any? { try? await web?.callAsyncJavaScript(s, contentWorld: .page) }
}

func runTests(_ b: Browser) async {
  setbuf(stdout, nil)
  let base = "http://127.0.0.1:\(ProcessInfo.processInfo.environment["PORT"]!)"
  let u = { (p: String) in URL(string: base + p)! }

  // Pure rules
  var f = TabFacts(); f.idle = 1799
  check(decideSleep(f, pressure: .normal, lowPower: false) == .stay("used recently"), "29:59 stays awake")
  f.idle = 1800; check(decideSleep(f, pressure: .normal, lowPower: false) == .sleep, "30 min sleeps")
  f.idle = 300; check(decideSleep(f, pressure: .warning, lowPower: false) == .sleep, "memory warning: 5 min")
  f.idle = 600; check(decideSleep(f, pressure: .normal, lowPower: true) == .sleep, "low power: 10 min")
  let guards: [(String, WritableKeyPath<TabFacts, Bool>)] = [("on screen", \.visible), ("sound", \.audible), ("camera", \.capturing), ("download", \.downloading), ("text", \.typed), ("popup", \.popupPending), ("form", \.oneTime), ("loading", \.loading), ("no answer", \.unknown)]
  for (n, k) in guards { var g = TabFacts(); g.idle = 1e9; g[keyPath: k] = true; check(decideSleep(g, pressure: .critical, lowPower: true) != .sleep, "never sleeps: \(n), even when memory is critical") }
  check(Links.clean(URL(string: "https://a.com/x?utm_source=n&id=7&fbclid=z")!).absoluteString == "https://a.com/x?id=7", "tracking goes, the rest stays")
  let signed = URL(string: "https://a.com/f?utm_source=n&X-Amz-Signature=ab%2Fc")!
  check(Links.clean(signed) == signed, "a signed link is left alone")
  let odd = URL(string: "https://a.com/?q=a%2Bb&x=1+2")!; check(Links.clean(odd).absoluteString == odd.absoluteString, "no tracking, same URL")
  for (t, want) in [("github.com/a", "https://github.com/a"), ("localhost:3000", "http://localhost:3000"), ("node.js tutorial", "https://www.google.com/search?q=node.js%20tutorial"), ("c++", "https://www.google.com/search?q=c%2B%2B"), ("127.0.0.1:80/x", "http://127.0.0.1:80/x"), ("3.14", "https://www.google.com/search?q=3.14"), ("javascript:alert(1)", "https://www.google.com/search?q=javascript:alert(1)")] {
    check(Links.resolve(t)?.absoluteString == want, "typed “\(t)” → \(Links.resolve(t)?.absoluteString ?? "nothing")")
  }

  // A blank start touches no page
  check(b.tabs.isEmpty && Blocker.shared.lists.isEmpty, "empty start: no page, blocker not even read")

  // The yeti greets, then stands still
  check(b.blank.state == .start && moving(b.blank.yeti.layer), "the yeti says hello on the empty screen")
  await pause(1.4); check(!moving(b.blank.yeti.layer), "and then rests: no animation alive")
  for m in YetiView.Motion.allCases { b.blank.yeti.play(m); await pause(0.2) } // each one interrupts the last
  await pause(1.4); check(!moving(b.blank.yeti.layer), "interrupted gestures end too")
  NSApp.appearance = NSAppearance(named: .darkAqua); let night = YetiView(frame: NSRect(x: 0, y: 0, width: 50, height: 50)); b.window.contentView!.addSubview(night); await pause(0.1)
  check(night.layer?.sublayers?.isEmpty == false, "the yeti draws in the dark too"); night.removeFromSuperview(); NSApp.appearance = nil

  // Sleep and wake
  let a = b.open(u("/one.html"), opener: nil, background: false)
  await until { a.title == "One" }
  a.go(u("/long.html")); await until { a.title == "Long" && a.web?.isLoading == false }
  _ = await a.js("sessionStorage.k='v';document.getElementById('p60').scrollIntoView();scrollBy(0,-120)")
  await pause(0.4)
  let y0 = await a.js("return scrollY") as? Double ?? 0, top0 = await a.js("return document.getElementById('p60').getBoundingClientRect().top") as? Double ?? 0
  check(y0 > 1000, "page scrolled (\(Int(y0)))")
  let c = b.open(u("/form.html"), opener: nil, background: false)
  await until { c.title == "Form" && c.web?.isLoading == false }
  let rested = await a.trySleep(pressure: .critical)
  check(rested == .sleep && !a.awake, "a hidden tab sleeps: \(rested)")
  check(b.tabs.contains { $0 === a } && a.title == "Long", "it stays in the list, with its name")
  b.select(a); await until { a.title == "Long" && a.web?.isLoading == false && a.web?.url != nil }; await pause(2.8)
  check(await a.js("return sessionStorage.k") as? String == "v", "wakes with sessionStorage")
  let top1 = await a.js("return document.getElementById('p60').getBoundingClientRect().top") as? Double ?? -1
  check(abs(top1 - top0) < 8, "wakes at the same height (\(Int(top0)) → \(Int(top1)))")
  check(a.web?.canGoBack == true, "wakes with its history")

  // Back to the sentence when the window changed while it slept
  b.select(c); _ = await a.trySleep(pressure: .critical)
  let frame = b.window.frame; b.window.setFrame(NSRect(x: frame.minX, y: frame.minY, width: 760, height: frame.height), display: true)
  b.select(a); await until { a.web?.isLoading == false && a.web?.url != nil }; await pause(2.8)
  let top2 = await a.js("return document.getElementById('p60').getBoundingClientRect().top") as? Double ?? -9999
  check(abs(top2 - top0) < 40, "narrower window: back to the same sentence (\(Int(top0)) → \(Int(top2)))")
  b.window.setFrame(frame, display: true)

  // Typed text keeps a page
  b.select(c); await pause(0.3)
  c.web!.window!.makeFirstResponder(c.web!); _ = await c.js("document.querySelector('textarea').focus()")
  for ch in ["h", "i"] { for t in [NSEvent.EventType.keyDown, .keyUp] { c.web!.window!.sendEvent(NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: b.window.windowNumber, context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: 0)!) } }
  await until(3) { c.typed }
  check(c.typed, "typed text is noticed")
  b.select(a); let kept = await c.trySleep(pressure: .critical)
  check(kept == .stay("it holds typed text") && c.awake, "typed text keeps the page: \(kept)")
  check(await c.js("return document.querySelector('textarea').value") as? String == "hi", "the text is still there")

  // Muted autoplay is not sound; sound is
  let s1 = b.open(u("/sound.html"), opener: nil, background: false); await until { s1.title == "Sound" && s1.web?.isLoading == false }
  _ = await s1.js("const a=document.querySelector('audio');a.muted=false;await a.play()"); await pause(1); b.select(a)
  check(await s1.trySleep(pressure: .critical) == .stay("playing sound"), "a tab with sound stays awake")
  _ = await s1.js("document.querySelector('audio').muted=true"); await pause(1)
  check(await s1.js("return document.querySelector('audio').paused") as? Bool == false, "muted media keeps playing")
  let muted = await s1.trySleep(pressure: .critical); check(muted == .sleep, "muted media may sleep: \(muted)")

  // A hung page is left alone and does not block the queue
  let hung = b.open(u("/form.html"), opener: nil, background: false); await until { hung.title == "Form" && hung.web?.isLoading == false }; b.select(a)
  hung.web?.evaluateJavaScript("const t=Date.now();while(Date.now()-t<7000);", completionHandler: nil)
  let t0 = Date(), stuck = await hung.trySleep(pressure: .critical)
  check(stuck == .stay("the page did not answer") && Date().timeIntervalSince(t0) < 6.5, "a hung page does not hold the queue: \(stuck)")

  // Popups
  _ = await a.js("window.w=window.open('\(base)/popup.html')"); await until { b.tabs.contains { $0.title == "Popup" } }
  let pop = b.tabs.first { $0.title == "Popup" }
  check(pop?.opener === a, "a popup opens in a tab and knows its opener")
  check(await a.trySleep(pressure: .critical) == .stay("talking to another open tab"), "the opener stays awake")
  _ = await pop?.js("opener.postMessage('ok','*')"); await pause(0.4)
  check(await a.js("return window.got") as? String == "ok", "the popup talks to its opener")
  _ = await pop?.js("window.close()"); await until { !b.tabs.contains { $0 === pop } }
  check(b.current === a, "closing the popup returns to its opener")

  // Back past the beginning
  let child = b.open(u("/one.html"), opener: a, background: false); await until { child.title == "One" && child.web?.isLoading == false }
  child.back(); check(b.current === a && !b.tabs.contains { $0 === child }, "back past the beginning closes the child")
  b.reopen(); check(b.current?.url == u("/one.html"), "⇧⌘T brings it back")

  // Pins rest, never vanish
  let p = b.current!; await until { p.title == "One" && p.web?.isLoading == false }; b.togglePin(); b.close(p); await until { !p.awake }
  check(b.tabs.contains { $0 === p } && !p.awake && p.pinned, "closing a pin only lets it rest")

  // Downloads
  let d = b.open(u("/one.html"), opener: nil, background: false); await until { d.title == "One" && d.web?.isLoading == false }
  b.downloadsDir = b.store.dir; _ = await d.js("location.href='/file.zip'")
  let file = b.store.dir.appending(path: "file.zip"); await until { FileManager.default.fileExists(atPath: file.path) && d.downloads == 0 }
  check((try? Data(contentsOf: file).count) == 5000, "download complete")
  check(getxattr(file.path, "com.apple.quarantine", nil, 0, 0, 0) > 0, "download is quarantined")
  check(d.url == u("/one.html"), "the page stays where it was")

  // Blocker, in both directions
  let probe = "return await new Promise(r=>{const s=document.createElement('script');s.src='https://www.googletagmanager.com/gtag/js?id=G-1&'+Math.random();s.onload=()=>r('passed');s.onerror=()=>r('blocked');document.head.append(s)})"
  check(await d.js(probe) as? String == "blocked", "tracker blocked")
  b.toggleBlocker(); await pause(0.5); await until { d.web?.isLoading == false }
  check(await d.js(probe) as? String == "passed", "with the blocker off for the site, it passes")
  b.toggleBlocker()

  // The full lists: made by another process, then used by every page
  check(Filters.pattern("||ads.com^") == "^[^:]+://+([^:/]+\\.)?ads\\.com[/:?]" && Filters.pattern("|https://a.b/*x^") == "^https://a\\.b/.*x" && Filters.pattern("ab") == nil, "filters become WebKit patterns")
  var fl = Filters(); fl.add("! note\n||x.com^$third-party\n/ad\\d+/$script\n||y.com^$redirect=noop.js\na.com##.ad\n##.ad:-abp-has(b)\n~b.com##.promo\na.com,~c.a.com##.z"); check(fl.taken == 3 && fl.skipped == 4, "what WebKit cannot express is left out (\(fl.taken) in, \(fl.skipped) out)")
  check(Blocker.sources(["pt-BR", "en"]).last?.hasSuffix("easylistportuguese.txt") == true || ProcessInfo.processInfo.environment["YETI_FILTERS"] != nil, "the Mac's language adds its own list")
  await until(20) { Blocker.shared.full }
  check(Blocker.shared.full && Blocker.shared.lists.count == 2, "the full lists take over by themselves"); d.go(u("/ads.html")); await until { d.title == "Ads" && d.web?.isLoading == false }; await pause(0.3)
  let seen = await d.js("return [window.banner,window.okay,window.fine,getComputedStyle(document.querySelector('.sponsor')).display,getComputedStyle(document.querySelector('.keep')).display].join()") as? String
  check(seen == ",1,1,none,block", "ads neither load nor show, and exceptions pass: \(seen ?? "")")
  b.toggleBlocker(); await pause(0.5); await until { d.web?.isLoading == false }; check(await d.js("return window.banner") as? Int == 1, "off for the site, everything loads"); b.toggleBlocker(); await pause(0.4)
  d.go(u("/banner-ad.html")); await until { d.title == "One" || d.title == "Going" }; check(d.title == "Going", "a page opened on purpose is never blocked"); d.go(u("/one.html")); await until { d.title == "One" }
  Blocker.shared.refresh { check(!$0, "fresh lists are not fetched again") }

  // Site icons that would vanish in the dark
  func dot(_ c: NSColor) -> NSImage { let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r); c.setFill(); NSBezierPath(ovalIn: NSRect(x: 4, y: 4, width: 24, height: 24)).fill(); NSGraphicsContext.restoreGraphicsState()
    let i = NSImage(size: NSSize(width: 32, height: 32)); i.addRepresentation(r); return i }
  let black = dot(.black), red = dot(.red); check(Store.legible(black) !== black && Store.legible(red) === red, "a black site icon gets a plate in the dark; others stay as they are")

  // The buttons under the transparent title bar take clicks
  let top = b.window.contentView!.superview!, h = top.bounds.height
  check(top.hitTest(NSPoint(x: b.sidebar.frame.width - 24, y: h - 16)) is Sidebar.Top, "reload takes the click even under the title bar")

  // The way a person does it: ⌘T, type, Return; then ⌘L, ⌘S, ⌘W from the keyboard
  func key(_ s: String, _ code: UInt16 = 0, _ m: NSEvent.ModifierFlags = []) {
    let plain = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: b.window.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!
    let e = m.isEmpty ? plain : { let c = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!; c.flags = CGEventFlags(rawValue: UInt64(m.rawValue)); return NSEvent(cgEvent: c)! }() // menus read more than NSEvent's own fields
    if m.isEmpty { b.window.sendEvent(e) } else if NSApp.mainMenu?.performKeyEquivalent(with: e) != true { check(false, "shortcut ⌘\(s) did not answer") }
  }
  let count = b.tabs.count
  key("t", 17, .command); await pause(0.2)
  check(b.window.firstResponder is NSTextView, "⌘T puts the cursor in the box")
  (b.window.firstResponder as? NSTextView)?.insertText("127.0.0.1:\(ProcessInfo.processInfo.environment["PORT"]!)/popup.html", replacementRange: NSRange(location: NSNotFound, length: 0))
  key("\r", 36); await until { b.current?.title == "Popup" }
  check(b.tabs.count == count + 1 && b.current?.title == "Popup", "typing and Return opens a new tab")
  key("l", 37, .command); await pause(0.2)
  (b.window.firstResponder as? NSTextView)?.insertText("127.0.0.1:\(ProcessInfo.processInfo.environment["PORT"]!)/one.html", replacementRange: NSRange(location: 0, length: (b.window.firstResponder as? NSTextView)?.string.utf16.count ?? 0))
  key("\r", 36); await until { b.current?.title == "One" }
  check(b.tabs.count == count + 1 && b.current?.title == "One", "⌘L changes the address in the same tab")
  check(b.suggest("long", .open).contains { $0.detail == "open tab" && $0.title == "Long" }, "the box finds the open tab")
  let wide = b.pageBounds.width; key("s", 1, .command); await pause(0.4); check(b.pageBounds.width > wide + 200, "⌘S hides the tabs"); key("s", 1, .command); await pause(0.4)
  key("w", 13, .command); await pause(0.2); check(b.tabs.count == count, "⌘W closes")

  // Forgotten tabs go on ice, and nothing is closed
  let idle = b.tabs.first { !$0.pinned && $0 !== b.current && !$0.awake } ?? b.open(u("/one.html"), opener: nil, background: true)
  let total = b.tabs.count; idle.seen = Date().addingTimeInterval(-13 * 3600); b.sweep(.normal); await pause(0.3)
  check(idle.stashed && b.tabs.count == total, "a forgotten tab goes on ice and stays in the list")
  let keeper = b.sidebar.keeper
  check(moving(keeper?.layer), "the yeti puts the tab away")
  await pause(1.4); check(b.sidebar.keeper === keeper && !moving(keeper?.layer), "and sits still beside it")
  let away = b.tabs.filter { $0.stashed }; for t in away { b.select(t) }
  check(moving(b.sidebar.keeper?.layer) && !b.tabs.contains { $0.stashed }, "the yeti hands back the last tab")
  await pause(1.5); check(b.sidebar.keeper == nil, "nothing on ice, no yeti in the sidebar")

  // Bookmarks and history in the box
  b.select(a); key("d", 2, [.command, .shift]); check(b.store.marked(a.url) && b.store.bookmarks(["long"], limit: 3).count == 1, "⇧⌘D bookmarks the page")
  check(b.suggest("bookmarks lo", .open).first?.title == "Long", "“bookmarks lo” finds it"); check(b.suggest("history", .open).first?.detail.isEmpty == false && b.suggest("history popup", .open).first?.title == "Popup", "“history” lists the last visits first")
  check((try? JSONDecoder().decode([Bookmark].self, from: Data(contentsOf: b.store.dir.appending(path: "bookmarks.json"))))?.count == 1, "bookmarks are on disk"); b.toggleBookmark(); check(!b.store.marked(a.url), "and off again")

  // Private window
  let disk = { () -> [String] in ((FileManager.default.enumerator(atPath: b.store.dir.path)?.allObjects as? [String]) ?? []).filter { !$0.hasPrefix("Blocker") }.sorted() }
  b.save(now: true); let filesBefore = disk(), visitsBefore = b.store.history.count, tabsBefore = b.tabs.count
  key("n", 45, [.command, .shift]); await until { Browser.secrets.count == 1 }
  weak var ghost: Browser? = Browser.secrets.first; if let v = Browser.secrets.first {
    check(v.window.isVisible && v.blank.state == .start && v.blank.yeti.resting, "⇧⌘N opens a private window, and the yeti shuts his eyes")
    let p1 = v.open(u("/form.html?secret=1"), opener: nil, background: false); await until { p1.title == "Form" && p1.web?.isLoading == false }
    _ = await p1.js("document.cookie='who=me';localStorage.k='v'"); let p2 = v.open(u("/one.html?secret=2"), opener: nil, background: false); await until { p2.title == "One" && p2.web?.isLoading == false }
    check(await p2.js("return document.cookie") as? String == "who=me", "its tabs share a sign-in"); let out = b.open(u("/one.html"), opener: nil, background: false); await until { out.title == "One" && out.web?.isLoading == false }
    check(await out.js("return document.cookie+(localStorage.k||'')") as? String == "", "which the other window never sees"); b.close(out, undoable: false)
    let r = await p1.trySleep(pressure: .critical); check(r == .sleep, "private tabs sleep too: \(r)"); v.select(p1); await until { p1.title == "Form" && p1.web?.isLoading == false && p1.web?.url != nil }; check(await p1.js("return document.cookie") as? String == "who=me", "and wake signed in")
    v.save(now: true); b.save(now: true); await pause(1.2)
    check(b.store.history.count == visitsBefore && b.store.search(["secret=1"], limit: 1).isEmpty && !v.extensions.any, "no history, no extensions"); check(disk() == filesBefore, "nothing written to disk: \(Set(disk()).subtracting(filesBefore))")
    check(v.suggest("history", .open).count > 0, "it can still open what you already knew"); v.window.performClose(nil); if v.window.isVisible { v.window.close() }
  }
  check(Browser.secrets.isEmpty && b.tabs.count == tabsBefore, "closed, it leaves nothing"); _ = ghost; b.window.makeKeyAndOrderFront(nil)

  // Errors
  b.select(d)
  let port = Int(ProcessInfo.processInfo.environment["PORT"]!)! + 1, dead = URL(string: "http://127.0.0.1:\(port)/one.html")!
  d.go(dead); await until { d.title == "It didn’t open" }; await pause(0.2)
  check(d.title == "It didn’t open" && d.failure != nil && !b.blank.isHidden, "a dead address shows the yeti")
  check(b.blank.superview?.subviews.last === b.blank && moving(b.blank.yeti.layer), "the yeti looks both ways")
  check(d.url == dead && b.store.search(["didn", "open"], limit: 5).isEmpty, "it keeps the address and stays out of history")
  b.select(a); check(b.blank.isHidden, "another tab does not inherit the error"); b.select(d); check(!b.blank.isHidden, "the error stays in its own tab")
  let late = Process(); late.executableURL = URL(fileURLWithPath: "/usr/bin/env"); late.arguments = ["python3", "-m", "http.server", "\(port)", "--bind", "127.0.0.1", "-d", ProcessInfo.processInfo.environment["WWW"]!]
  late.standardError = FileHandle.nullDevice; late.standardOutput = FileHandle.nullDevice; try? late.run(); await pause(1)
  b.reload(); await until { d.title == "One" && d.web?.isLoading == false }
  check(d.title == "One" && d.failure == nil && b.blank.isHidden, "the site is back: reload opens it and clears the screen"); late.terminate()
  d.go(URL(string: "http://127.0.0.1:9/")!); await until { d.failure != nil }; d.go(u("/popup.html")); await until { d.title == "Popup" }; await pause(0.3)
  check(d.failure == nil && b.blank.isHidden, "navigating as it fails leaves nothing on top")

  // Long sessions: a page that keeps crashing, and a graphics process renewed only when nobody would notice
  typealias F = Endurance.Facts
  check(!Endurance.renew(F(surfaces: 9_999, away: 1e6)) && Endurance.renew(F(surfaces: 10_000, away: 300)) && !Endurance.renew(F(surfaces: 14_499, away: 60)) && Endurance.renew(F(surfaces: 14_500, away: 60)), "graphics are renewed at 10,000 surfaces after 5 min away, at 14,500 after one")
  check(!Endurance.renew(F(surfaces: 16_000, away: 1e6, busy: true)) && !Endurance.renew(F(surfaces: 16_000, away: 1e6, last: 3599)), "never over sound or a call, nor twice in an hour")
  b.select(a); await until { a.web?.isLoading == false }
  let g0 = a.web.flatMap(Endurance.graphics); check(g0 != nil && Endurance.surfaces(of: g0!) > 0, "surfaces are counted: \(g0.map(Endurance.surfaces) ?? -1)")
  let mark = await a.js("window.alive=1;return 1") as? Int, done = await Browser.endurance.check(pretend: 20_000, away: 600)
  await until { a.web.flatMap(Endurance.graphics).map { $0 != g0 } == true }
  check(done && mark == 1 && a.web.flatMap(Endurance.graphics) != g0, "a new graphics process takes over"); check(await a.js("return window.alive") as? Int == 1, "and the page never noticed")
  check(await Browser.endurance.check(pretend: 20_000, away: 600) == false, "the second time waits an hour")
  if let w = a.web { for i in 1...3 { let n = w.value(forKey: "_webProcessIdentifier") as? Int32 ?? 0; if n > 0 { kill(n, SIGKILL) }; if i < 3 { await until { (w.value(forKey: "_webProcessIdentifier") as? Int32 ?? 0) != n && a.title == "Long" && !w.isLoading }; await pause(0.3); check(a.failure == nil, "crash \(i): the page comes back alone") } } }
  await until { a.failure != nil }; check(a.failure == "This page keeps crashing.", "crash 3 in a minute: it stops and says so"); b.reload(); await until { a.failure == nil && a.title == "Long" }; check(a.failure == nil, "reload tries again")

  // Clearing data leaves no picture, icon or history behind
  let z = b.open(u("/long.html"), opener: nil, background: false); await until { z.title == "Long" && z.web?.isLoading == false }
  b.select(a); _ = await z.trySleep(pressure: .warning); z.seen = .distantPast; _ = await z.trySleep(pressure: .warning)
  let left = { ((try? FileManager.default.contentsOfDirectory(atPath: b.store.pictures.path)) ?? []).count }
  check(!z.awake && left() == 1, "a sleeping tab keeps one picture")
  b.wipe(); check(left() == 0 && b.store.search(["long"], limit: 5).isEmpty, "clearing data removes pictures and history")

  // Extensions: a package with a page script, a background, a popup, a shortcut and a helper program
  check(b.extensions.controller == nil && b.extensions.list.isEmpty, "no extension, no extension code in memory")
  b.select(a); await until { a.web?.isLoading == false }
  do { try await b.extensions.addLocal(URL(fileURLWithPath: ProcessInfo.processInfo.environment["WWW"]! + "/ext"), ask: false) } catch { check(false, "install: \(error)") }
  let x = b.extensions.list.first
  check(x?.record.name == "Test" && x?.record.permissions.contains("nativeMessaging") == true, "extension installed")
  await until { a.web?.isLoading == false && a.web?.url != nil }; await pause(1)
  check(await a.js("return document.documentElement.getAttribute('ext')") as? String == "yes", "it runs in a page already open")
  func ask(_ q: String) async -> String { _ = await a.js("dispatchEvent(new CustomEvent('ask',{detail:'\(q)'}))"); for _ in 0..<80 { if let r = await a.js("return document.documentElement.getAttribute('r-\(q)')") as? String { return r }; await pause(0.05) }; return "nothing" }
  let n1 = await ask("native"); check(n1.contains("\"hi\":\"café\"") && n1.contains("chrome-extension://\(x?.record.id ?? "?")/"), "the bridge to a Mac app answers: \(n1)")
  let n2 = await ask("once"); check(n2.contains("\"one\":1"), "single messages too")
  let n3 = await ask("foreign"); check(n3.contains("error"), "an app that did not allow this extension is not started")
  check(await ask("tabs") == "\(b.tabs.count)", "it sees the tabs")
  let j = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.option, .shift], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: b.window.windowNumber, context: nil, characters: "J", charactersIgnoringModifiers: "J", isARepeat: false, keyCode: 38)!
  check(b.extensions.key(j), "the extension shortcut answers"); await pause(0.4); check(await ask("cmd") == "\"hi\"", "and reaches it")
  check(b.sidebar.spot(x!.context).1.width == 26, "icon in the sidebar")
  b.extensions.perform(x!.context); await until { x!.context.action(for: b.current)?.popupPopover?.isShown == true }
  check(x!.context.action(for: b.current)?.popupPopover?.isShown == true, "the popup opens at the icon"); x!.context.action(for: b.current)?.closePopup()
  let o = b.open(x!.context.optionsPageURL, opener: nil, background: false); await until { o.title == "Options" && o.web?.isLoading == false }
  check((await o.js("return document.body.innerText") as? String)?.contains(x!.record.id) == true, "the options page opens in a tab"); check(o.host == "Test", "with its name as the address")
  check(Extensions.storeID(URL(string: "https://chromewebstore.google.com/detail/dark-reader/eimadpbcbfnmbkopoojfekhnkhdbieeh?hl=pt")) == "eimadpbcbfnmbkopoojfekhnkhdbieeh" && Extensions.storeID(URL(string: "https://evil.com/detail/x/eimadpbcbfnmbkopoojfekhnkhdbieeh")) == nil, "the install button shows only in the real store")
  check(Extensions.words(["nativeMessaging"], ["<all_urls>"]).first?.contains("every site") == true, "permissions explained in plain words")
  b.extensions.remove(x!.record.id); await pause(0.3)
  check(b.extensions.list.isEmpty && !b.extensions.any && !b.tabs.contains { $0 === o }, "removing takes its files, icon and pages")

  // Themes and effects
  UserDefaults.standard.removeObject(forKey: "theme"); b.select(a); await until { a.web?.isLoading == false }
  let before = Look.theme.id, list = b.suggest("theme", .open)
  check(list.count == 10 && list.allSatisfy { $0.peek != nil }, "“theme” lists the 10 themes")
  list[4].peek?(); check(Look.theme.id == Theme.all[4].id && UserDefaults.standard.string(forKey: "theme") == nil, "moving down the list previews without saving")
  b.unpeek(); check(Look.theme.id == before, "giving up restores the last one")
  check(b.suggest("theme for", .open).first?.title == "Forest", "“theme for” finds Forest")
  b.tryThemes(); (b.window.firstResponder as? NSTextView)?.insertText("for", replacementRange: NSRange(location: NSNotFound, length: 0)); await pause(0.2)
  check(Look.theme.id == "forest", "the theme list lets you go on typing"); b.bar.hide(); check(Look.theme.id == before, "Esc restores the last theme")
  check(b.effects == nil, "no effect yet, no Metal in memory")
  b.alwaysShowy = true
  b.wear(Theme.all[4]); await until(2) { b.effects?.idle == false }
  check(Look.theme.id == "forest" && UserDefaults.standard.string(forKey: "theme") == "forest", "choosing a theme saves it")
  check(b.effects?.idle == false && b.effects?.asleep == true, "the new theme opens over the old one"); await until(3) { b.effects?.idle == true }; check(b.effects?.idle == true, "and the effect ends")
  let cold = b.open(u("/one.html"), opener: a, background: false); await until { cold.title == "One" && cold.web?.isLoading == false }; await pause(0.3)
  b.stash(cold); await until(2) { b.effects?.idle == false }; check(cold.stashed && b.effects?.idle == false, "putting away folds the page")
  await until(3) { b.effects?.idle == true }; await pause(0.8); check(b.effects?.idle == true && b.sidebar.keeper != nil && cold.still != nil, "it reaches the yeti")
  b.select(cold); check(b.effects?.idle == false && !cold.stashed, "coming back unfolds it")
  await until(3) { b.effects?.idle == true }; await until { cold.web?.isLoading == false && cold.title == "One" }; check(b.effects?.idle == true && cold.awake && b.current === cold, "and the page is back")
  b.stash(cold); await until(2) { cold.stashed && b.effects?.idle == false }; b.select(cold); b.close(cold); await until(4) { b.effects?.idle == true }
  check(b.effects?.idle == true && !b.tabs.contains { $0 === cold }, "put away, bring back and close mid-effect leaves nothing behind")
  await pause(4.4); check(b.effects?.asleep == true, "at rest, Metal leaves memory")
  b.alwaysShowy = false; b.wear(Theme.all[0]); UserDefaults.standard.removeObject(forKey: "theme")

  // Tab groups
  while let t = b.tabs.first(where: { !$0.pinned }) { b.close(t, undoable: false) }
  let g1 = b.open(u("/one.html"), opener: nil, background: false), g2 = b.open(u("/popup.html"), opener: nil, background: false), g3 = b.open(u("/long.html"), opener: nil, background: false)
  await until { [g1, g2, g3].allSatisfy { $0.web?.isLoading == false && $0.url != nil && $0.title.count > 2 } }
  let order = { b.tabs.filter { !$0.pinned }.map(\.title) }
  check(order() == ["Long", "Popup", "One"], "three loose tabs, newest on top")
  let work = b.group([g3, g1], name: "Work")
  check(order() == ["Long", "One", "Popup"] && b.groups.count == 1, "grouping puts the tabs side by side")
  let kid = b.open(u("/form.html"), opener: g1, background: true); check(kid.group === work && b.members(work).count == 3, "a link opened from a group stays in it")
  b.select(g2); check(b.shown(g1), "an open group shows its tabs"); b.toggle(work); check(!b.shown(g1) && !b.shown(g3) && b.shown(g2), "a closed one hides them")
  b.nextTab(); check(b.current?.pinned == true || b.current === g2, "the keyboard skips what is hidden")
  b.select(g1); check(b.shown(g1) && !b.shown(g3), "a closed group still shows the tab in use"); b.toggle(work)
  let play = b.group([g2]); check(play.hue != work.hue && play.name == "New group", "a second group takes another color")
  b.sidebar.rename(play); (b.window.firstResponder as? NSTextView)?.insertText("Play", replacementRange: NSRange(location: 0, length: 9)); key("\r", 36); await pause(0.1)
  check(play.name == "Play", "renamed in its own row")
  b.join(g3, play); check(g3.group === play && order().last == "Long", "a tab changes group")
  b.join(g3, nil); check(g3.group == nil && b.groups.count == 2, "and leaves it")
  b.move(play, onto: g1, below: false); b.changed(); check(b.groups.first === play && b.members(work).count == 2, "a group moves whole, and never into another")
  b.move(g3, onto: g1, below: true); b.changed(); check(g3.group === work, "a tab dropped among grouped tabs joins them")
  b.toggle(work); b.save(now: true)
  let gs = b.store.loadSession(); check(gs.groups?.count == 2 && gs.groups?.contains { $0.name == "Work" && !$0.open } == true && gs.tabs.filter { $0.group == work.id }.count == 3, "groups are saved with their tabs"); b.toggle(work)
  check(b.suggest("work group", .open).contains { $0.title == "Work" }, "the box finds a group by name")
  b.select(g1); b.togglePin(); check(g1.pinned && g1.group == nil, "a pinned tab leaves its group"); b.togglePin()
  let m = b.members(work).count; b.close(kid); b.reopen(); check(b.members(work).count == m && b.current?.group === work, "a closed tab reopens in its group")
  // Dragged by a real pointer: rows are found by their VoiceOver names
  let rows = b.sidebar.scroll.documentView!
  func middle(_ n: String) -> NSPoint? {
    guard let e = rows.accessibilityChildren()?.compactMap({ $0 as? NSAccessibilityElement }).first(where: { $0.accessibilityLabel()?.hasPrefix(n) == true }) else { return nil }
    let r = e.accessibilityFrameInParentSpace(); return rows.convert(NSPoint(x: r.minX + 60, y: rows.bounds.height - r.midY), to: nil)
  }
  func drag(_ from: String, _ to: String, _ dy: CGFloat) {
    guard let p = middle(from), let q = middle(to) else { return check(false, "row not found: \(from) or \(to)") }
    let e = { (t: NSEvent.EventType, y: CGFloat) in NSEvent.mouseEvent(with: t, location: NSPoint(x: p.x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: b.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
    for i in 1...12 { NSApp.postEvent(e(.leftMouseDragged, p.y + (q.y - dy - p.y) * CGFloat(i) / 12), atStart: false) }
    NSApp.postEvent(e(.leftMouseUp, q.y - dy), atStart: false); rows.mouseDown(with: e(.leftMouseDown, p.y))
  }
  b.join(g2, nil); b.select(g2); b.changed(); let whole = b.members(work).count, mine = b.group([b.open(u("/one.html"), opener: nil, background: true)], name: "Mine")
  drag("Popup", "Work", 8); check(g2.group === work && b.members(work).count == whole + 1, "dropped on a group's lower half, a tab goes in")
  drag("Popup", "Work", -10); check(g2.group !== work, "on its upper half, it comes out")
  b.move(mine, onto: b.members(work)[0], below: false); b.changed(); let first = b.groups[0]; let second = b.groups[1]
  drag(first.name, second.name, 12); check(b.groups.map(\.name) == [second.name, first.name] && b.members(work).allSatisfy { $0.group === work }, "a dragged group changes places whole")
  let was = work.open; drag("Work", "Work", 0); check(work.open != was, "a click without moving opens or closes it"); work.open = true
  b.close(mine); b.join(g2, nil); let last = b.group([g2], name: "Last")
  b.ungroup(last); check(b.groups.count == 1 && b.tabs.contains { $0 === g2 }, "ungrouping keeps the tabs")
  let size = b.tabs.count, k = b.members(work).count; b.close(work); check(b.tabs.count == size - k && b.groups.isEmpty, "closing a group closes its tabs"); b.reopen(); check(b.groups.first === work, "and ⇧⌘T brings them back"); b.ungroup(work)
  while let t = b.tabs.first(where: { !$0.pinned }) { b.close(t, undoable: false) }
  for _ in 0..<2 { b.open(u("/one.html"), opener: nil, background: true) }; b.groupBySite(); check(b.groups.count == 1 && b.members(b.groups[0]).count == 2, "tabs of one site group themselves"); b.select(b.members(b.groups[0])[0])
  b.sidebar.refresh(); check(b.sidebar.scroll.documentView?.accessibilityChildren()?.compactMap { ($0 as? NSAccessibilityElement)?.accessibilityLabel() }.contains { $0.contains("group of 2, open") } == true, "VoiceOver reads the group")

  // Import from Arc and Chrome
  let l0 = Import.sources(in: URL(fileURLWithPath: ProcessInfo.processInfo.environment["SUPPORT"]!))
  check(l0.map { "\($0.name) \($0.detail)" } == ["Arc ", "Chrome Home", "Chrome Work"], "finds each browser and profile: \(l0.map(\.name))")
  if l0.count == 3, let arc = try? Import.read(l0[0]), let chrome = try? Import.read(l0[1]) {
    check(arc.pins.map(\.title) == ["Mail"] && arc.groups.map(\.name) == ["Studio", "Inner", "Docs"] && arc.groups[0].tabs.map(\.title) == ["Board", "Left"] && arc.loose.map(\.title) == ["Today"], "Arc: favorites, spaces, folders within folders, split views and today’s tabs: \(arc.groups.map(\.name))")
    check(chrome.bookmarks.map(\.title) == ["Bar", "Deep one"] && chrome.visits.map(\.title) == ["Old page"], "Chrome: bookmarks from every folder, history without hidden pages")
    check(chrome.visits.first.map { Calendar.current.component(.year, from: $0.last) } == 2025, "with the right dates: \(chrome.visits.first?.last ?? .distantPast)")
    let n = b.tabs.count, live = b.tabs.filter(\.awake).count; b.take(arc); b.take(chrome)
    check(b.tabs.count == n + 6 && b.tabs.filter(\.awake).count == live && b.groups.contains { $0.name == "Studio" && !$0.open }, "tabs arrive asleep, in closed groups"); check(b.tabs.first { $0.title == "Mail" }?.pinned == true, "favorites arrive pinned")
    b.take(arc); b.take(chrome); check(b.tabs.count == n + 6 && b.store.marks == 2, "a second import brings nothing twice"); check(b.suggest("old page", .open).contains { $0.title == "Old page" } && b.suggest("deep one", .open).contains { $0.detail == "bookmark" }, "and the box finds it all")
    for t in b.tabs where t.host.hasSuffix(".example") { t.home = nil; b.close(t, undoable: false) }
  }
  check(Import.html("<DT><A HREF=\"https://a.example/?a=1&amp;b=2\" ADD_DATE=\"1\">Tom &amp; Co</A><DT><A HREF=\"javascript:x\">No</A>") == [Bookmark(url: URL(string: "https://a.example/?a=1&b=2")!, title: "Tom & Co")], "a bookmarks file from any browser"); check((try? Import.arc(Data("{}".utf8))) == nil, "an unknown shape is refused, not guessed")

  // Updates: signed, checked, swapped in as Yeti quits
  do {
    let fm = FileManager.default, www = URL(fileURLWithPath: ProcessInfo.processInfo.environment["WWW"]!), k = Curve25519.Signing.PrivateKey(), pub = k.publicKey.rawRepresentation.base64EncodedString(), mine = Updates.build
    let next = www.appending(path: "next/Yeti.app"), home = www.appending(path: "home/Yeti.app"); for d in [next, home] { try fm.createDirectory(at: d.deletingLastPathComponent(), withIntermediateDirectories: true); try fm.copyItem(at: Bundle.main.bundleURL, to: d) }
    func sh(_ t: String, _ a: String...) { let p = Process(); p.executableURL = URL(fileURLWithPath: t); p.arguments = a; p.standardError = FileHandle.nullDevice; try? p.run(); p.waitUntilExit() }
    let plist = next.appending(path: "Contents/Info.plist"), info = NSMutableDictionary(contentsOf: plist)!; info["CFBundleVersion"] = "\(mine + 1)"; info["CFBundleShortVersionString"] = "9.9"; info.write(to: plist, atomically: true)
    sh("/usr/bin/codesign", "--force", "-s", "-", next.path); sh("/usr/bin/ditto", "-c", "-k", "--keepParent", next.path, www.path + "/Yeti.zip")
    let hash = SHA256.hash(data: try Data(contentsOf: www.appending(path: "Yeti.zip"))).map { String(format: "%02x", $0) }.joined(), zip = u("/Yeti.zip").absoluteString
    func publish(_ n: Int, _ h: String, sign: Curve25519.Signing.PrivateKey, minimum: String = "26.0") throws { let s = try sign.signature(for: Data("yeti-update\n\(n)\n9.9\n\(minimum)\n\(h)\n\(zip)".utf8)); try JSONSerialization.data(withJSONObject: ["build": n, "version": "9.9", "minimum": minimum, "url": zip, "sha256": h, "signature": s.base64EncodedString()]).write(to: www.appending(path: "update.json")) }
    try publish(mine + 1, hash, sign: .init()); check((try? await Updates.newest(u("/update.json"), key: pub)) == nil, "an update signed with another key is refused")
    try publish(mine, hash, sign: k); check(try await Updates.newest(u("/update.json"), key: pub) == nil, "the same version is not an update"); try publish(mine + 1, hash, sign: k, minimum: "99.0"); check(try await Updates.newest(u("/update.json"), key: pub) == nil, "nor is one for a later macOS")
    try publish(mine + 1, String(repeating: "0", count: 64), sign: k); if let o = try await Updates.newest(u("/update.json"), key: pub) { do { try await Updates.shared.stage(o); check(false, "a swapped file was accepted") } catch { check(Updates.shared.ready == nil, "a file that is not the signed one is refused: \(error.localizedDescription)") } }
    try publish(mine + 1, hash, sign: k); if let o = try await Updates.newest(u("/update.json"), key: pub) { try await Updates.shared.stage(o) }
    check(Updates.shared.ready == "9.9", "the real one waits aside"); check(Updates.shared.swap(into: home) && (NSDictionary(contentsOf: home.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String) == "9.9", "and takes the old one’s place")
    check(getxattr(home.path + "/Contents/MacOS/Yeti", "com.apple.quarantine", nil, 0, 0, 0) < 0 && (try? fm.contentsOfDirectory(atPath: home.deletingLastPathComponent().path)) == ["Yeti.app"], "macOS will not question it, and nothing is left behind")
    check(!Updates.shared.installed && Data(base64Encoded: Updates.key)?.count == 32, "a copy built from source never replaces itself")
  } catch { check(false, "updates: \(error)") }

  await agentTests(b, base) { check($0, $1) }

  // Appearance
  b.showAppearance(); check(Appearance.window?.isVisible == true, "⌘, opens the Appearance panel")
  let height = b.pageBounds.height, tall = Look.row
  Look.prefs.framed = false; Look.prefs.compact = true; Look.prefs.corners = 0; Look.prefs.accent = 6; b.restyle()
  check(b.pageBounds.height == height + 16 && Look.row < tall && Look.card == 0 && Look.rowRadius == 2, "page, density and corners change at once")
  check(Look.accent.usingColorSpace(.sRGB) == Group.color(6).usingColorSpace(.sRGB), "a chosen accent wins over the theme's")
  let stored = UserDefaults.standard.data(forKey: "look").flatMap { try? JSONDecoder().decode(Look.Prefs.self, from: $0) }
  check(stored == Look.prefs, "choices are saved"); Look.prefs.motion = false; check(Look.still, "motion can be turned off")
  b.blank.yeti.play(.hello); check(!moving(b.blank.yeti.layer), "and then the yeti keeps still"); b.setLight(2); check(NSApp.appearance?.name == .darkAqua, "dark by choice")
  Appearance.reset(); check(Look.prefs == Look.Prefs() && UserDefaults.standard.data(forKey: "look") == nil && NSApp.appearance == nil && b.pageBounds.height == height, "Reset goes back to the start")
  Appearance.window?.close(); await pause(0.1); check(Appearance.window == nil, "closed, the panel leaves memory")
  UserDefaults.standard.removeObject(forKey: "theme"); UserDefaults.standard.removeObject(forKey: "light")
  let canvas = NSImage(size: NSSize(width: 200, height: 40)); canvas.lockFocus()
  for _ in 0..<3000 { autoreleasepool { Look.text("⌘T and go.", Look.mono(12), Look.soft, in: NSRect(x: 0, y: 0, width: 200, height: 40)) } }
  canvas.unlockFocus(); check(true, "3,000 monospaced lines drawn without a crash")

  // Session on disk
  b.save(now: true); let s = b.store.loadSession()
  check(s.tabs.count == b.tabs.count && s.current == b.current?.id, "session saved with \(s.tabs.count) tabs")

  print(failed == 0 ? "ALL GOOD" : "\(failed) FAILED"); fflush(stdout)
  exit(failed == 0 ? 0 : 1)
}
