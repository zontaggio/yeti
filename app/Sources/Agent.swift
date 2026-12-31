import AppKit
import WebKit

/// One AI agent the person let in. It works in a group of its own, with a cookie jar of its own, so what it reads on the web
/// can never reach what the person is signed in to. A tab they lend it is the one exception, and stays theirs.
final class Agent {
  /// A tab that uses the person's sign-ins. It is good for one site; acting there is asked for apart from reading.
  final class Loan { let site: String; var acts = false; init(_ s: String) { site = s } }
  struct Reply { var text = "", image: Data? }
  struct Oops: LocalizedError { var errorDescription: String?; init(_ s: String) { errorDescription = s } }

  let name: String, via: String, lasting: Bool, jar = WKWebsiteDataStore.nonPersistent()
  var group: Group?, stopped = false, busy = 0, busyAt = Date.distantPast
  private(set) var log: [(at: Date, what: String)] = []
  private var loans: [UUID: Loan] = [:], numbers: [UUID: Int] = [:], last: UUID?, answers: [String: Int] = [:], asking = Set<String>()
  private unowned let app: Browser
  init(_ a: Browser, name n: String, via v: String, lasting l: Bool) { app = a; name = n; via = v; lasting = l }

  func note(_ s: String) { log.append((Date(), s)); if log.count > 60 { log.removeFirst() }; app.sidebar.say("\(name) \(s)"); busyAt = Date(); app.sidebar.refresh() }

  // MARK: tabs

  /// The agent's own tabs in the group, and the ones lent to it. Taking a tab out of the group takes it back.
  var tabs: [Tab] {
    guard let group else { return [] }
    let l = app.members(group); loans = loans.filter { k, _ in l.contains { $0.id == k } }
    return l.filter { $0.jar != nil || loans[$0.id] != nil }
  }
  /// The person put a tab of theirs in the group.
  func lend(_ t: Tab) {
    guard t.jar == nil, loans[t.id] == nil, let h = t.url.map(Links.host), !h.isEmpty else { return }
    loans[t.id] = Loan(h); app.sidebar.say("Lent to \(name), for \(h) only")
  }
  /// What a lent tab opens is lent for the same site, wherever it leads.
  func follow(_ t: Tab, from o: Tab) { if let l = loans[o.id] { loans[t.id] = Loan(l.site) } }
  private func allowed(_ t: Tab) throws {
    guard let o = loans[t.id] else { if t.jar == nil { throw Oops("That tab is the user’s again.") }; return }
    let h = Links.host(t.web?.url ?? t.url)
    guard h == o.site || h.hasSuffix("." + o.site) else { throw Oops("This tab was lent for \(o.site) and is now at \(h). Open \(h) yourself, with as_user if it needs the user’s sign-in.") }
  }
  private func number(_ t: Tab) -> Int { if let n = numbers[t.id] { return n }; let n = (numbers.values.max() ?? 0) + 1; numbers[t.id] = n; return n }
  private func find(_ a: [String: Any], asking: Bool = false) throws -> Tab {
    let l = tabs, n = (a["tab"] as? NSNumber)?.intValue
    guard let t = n == nil ? l.first(where: { $0.id == last }) ?? l.last : l.first(where: { numbers[$0.id] == n }) else { throw Oops(l.isEmpty ? "You have no tab yet: open one." : "No tab \(n ?? 0). Yours: \(l.map { String(number($0)) }.joined(separator: ", ")).") }
    if t.handed, !asking { throw Oops("The user is busy in that tab. Call ask_user again to go on waiting.") } // what they type there is not to be watched
    last = t.id; try allowed(t); return t
  }
  private func make(_ u: URL, loan: Loan?) -> Tab {
    let g = group ?? Group(name, hue: 7); group = g; g.agent = self; g.open = true
    let t = Tab(app, url: u); t.group = g; t.jar = loan == nil ? jar : nil
    if let loan { loans[t.id] = loan }
    let i = app.tabs.lastIndex { $0.group === g }.map { $0 + 1 } ?? app.tabs.filter(\.pinned).count
    app.tabs.insert(t, at: i); if t.jar == nil { app.extensions.controller?.didOpenTab(t) }; app.changed(); last = t.id; return t
  }
  private func title(_ t: Tab) -> String { "tab \(number(t)) · \(t.name) · \(t.url?.absoluteString ?? "")" }

  // MARK: questions

  /// nil while nobody answered. The question stays on screen, and the agent may come back for the answer.
  private func question(_ key: String, _ title: String, _ text: String, _ buttons: [String]) async -> Int? {
    if answers[key] == nil, asking.insert(key).inserted {
      let q = NSAlert(); q.messageText = title; q.informativeText = text; buttons.forEach { q.addButton(withTitle: $0) }
      q.buttons.first?.keyEquivalent = ""; q.buttons.last?.keyEquivalent = "\u{1b}" // a stray Return must not say yes
      if !NSApp.isActive { NSApp.requestUserAttention(.criticalRequest) }
      q.beginSheetModal(for: app.window) { [weak self] in self?.asking.remove(key); self?.answers[key] = $0.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue }
    }
    for _ in 0..<500 where answers[key] == nil && !stopped { try? await Task.sleep(for: .seconds(0.1)) }
    return answers.removeValue(forKey: key)
  }
  private func permit(_ key: String, _ title: String, _ text: String, _ buttons: [String]) async throws -> Int {
    guard let a = await question(key, title, text, buttons) else { throw Oops("The user has not answered yet. Ask them to look at Yeti, then make the same call again.") }
    if a == buttons.count - 1 || a < 0 { note("was told no"); throw Oops("The user said no. Do not try another way around it.") }
    return a
  }

  // MARK: the page

  private func js(_ t: Tab, _ code: String, _ args: [String: Any] = [:], in f: WKFrameInfo? = nil) async throws -> Any? {
    try allowed(t); guard let w = t.web else { throw Oops("The page is not open.") }
    let r: Result<Any?, Error>? = await within(20) { done in w.callAsyncJavaScript(AgentPage.kit + "\n" + code, arguments: args, in: f, in: Engine.world) { r in done(r.map { $0 as Any? }) } }
    guard let r else { throw Oops("The page did not answer.") }
    return try r.get()
  }
  /// Awake, and laid out as if seen, so it behaves the same whether or not the person is looking.
  private func ready(_ t: Tab) async throws {
    if !t.awake { await withCheckedContinuation { c in app.engine.ready { t.wake(); c.resume() } } }
    Stage.shared.hold(t); try await loaded(t)
  }
  private func loaded(_ t: Tab, _ limit: Double = 20) async throws {
    Stage.shared.hold(t); let end = Date().addingTimeInterval(limit)
    while t.web?.isLoading == true || t.web?.url == nil && t.failure == nil && t.url != nil, Date() < end { try? await Task.sleep(for: .seconds(0.05)) }
    if stopped { throw Oops("The user stopped you.") }
    if let f = t.failure { throw Oops("\(t.host) did not open: \(f)") }
    _ = try? await js(t, "await yeti.settle(2500)")
  }
  /// `12`, or `f2.12` for something inside the page's second frame.
  private func place(_ ref: Any?, _ t: Tab) throws -> (n: Int, frame: WKFrameInfo?)? {
    guard let s = (ref as? String) ?? (ref as? NSNumber)?.stringValue, !s.isEmpty else { return nil }
    let p = s.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).split(separator: ".")
    if p.count == 2, let f = Int(p[0].dropFirst()), let n = Int(p[1]) { guard t.frames.indices.contains(f - 1) else { throw Oops("That frame is gone: read the page again.") }; return (n, t.frames[f - 1]) }
    guard p.count == 1, let n = Int(p[0]) else { throw Oops("“\(s)” is not a ref. Refs are the numbers in [12: name].") }
    return (n, nil)
  }
  private func lines(_ t: Tab, only: Bool = false, ref: Any? = nil) async throws -> [String] {
    let at = try place(ref, t)
    guard var l = try await js(t, "return yeti.read(only,ref)", ["only": only, "ref": at.map { $0.n as Any } ?? NSNull()], in: at?.frame) as? [String] else { throw Oops("That part of the page is gone: read it again.") }
    if at == nil { for (i, f) in t.frames.enumerated().prefix(12) {
      guard let inside = try? await js(t, "return innerWidth>30&&innerHeight>20?yeti.read(only,null):[]", ["only": only], in: f) as? [String], !inside.isEmpty else { continue }
      l.append("(inside frame \(i + 1), \(f.request.url?.host() ?? ""))"); l += inside.map { $0.replacingOccurrences(of: #"\[(\d+)(?=[: \]])"#, with: "[f\(i + 1).$1", options: .regularExpression) }
    } }
    return l
  }
  private func page(_ t: Tab, limit: Int = 9000, from: Int = 0, only: Bool = false, ref: Any? = nil, find: String? = nil) async throws -> String {
    var l = try await lines(t, only: only, ref: ref)
    if let find { l = l.filter { $0.localizedCaseInsensitiveContains(find) }; if l.isEmpty { return title(t) + "\nNothing on the page says “\(find)”." } }
    if from == 0, find == nil, ref == nil, t.jar != nil, let k = try? await t.web?.callAsyncJavaScript("return window[Symbol.for('yeti')]?.list()||[]", contentWorld: .page) as? [String], !k.isEmpty { l.insert("(tools this site offers, for act with do: tool)\n" + k.joined(separator: "\n"), at: 0) }
    let all = l.joined(separator: "\n"), rest = all.dropFirst(from), cut = rest.prefix(limit)
    return title(t) + "\n" + cut + (rest.count > cut.count ? "\n(\(rest.count - cut.count) more characters: read with from \(from + cut.count), or find)" : "") + said(t)
  }
  private func said(_ t: Tab) -> String { defer { t.said = [] }; return t.said.isEmpty ? "" : "\n" + t.said.map { "(\($0))" }.joined(separator: "\n") }

  // MARK: tools

  func call(_ tool: String, _ a: [String: Any]) async throws -> Reply {
    if stopped { throw Oops("The user stopped you.") }
    busy += 1; defer { busy -= 1; busyAt = Date() }
    switch tool {
    case "tabs":
      let l = tabs; if l.isEmpty { return Reply(text: "No tabs yet. Open one.") }
      return Reply(text: l.map { t in title(t) + (loans[t.id].map { " (the user’s, signed in\($0.acts ? "" : "; acting asks them first"))" } ?? "") }.joined(separator: "\n"))
    case "open":
      let s = (a["url"] as? String ?? "").trimmingCharacters(in: .whitespaces)
      if ["back", "forward", "reload"].contains(s) {
        let t = try find(a); try await ready(t); s == "back" ? t.web?.goBack() : s == "forward" ? t.web?.goForward() : t.web?.reload()
        try? await Task.sleep(for: .seconds(0.2)); try await loaded(t); _ = try find(["tab": number(t)]); return Reply(text: try await page(t, limit: 6000))
      }
      guard let u = Links.resolve(s), ["http", "https"].contains(u.scheme?.lowercased()), u.user() == nil else { throw Oops("Only web addresses open here.") }
      let host = Links.host(u); var t: Tab
      if a["as_user"] as? Bool == true {
        _ = try await permit("open " + host, "Let \(name) use \(host) as you?", "It wants to open \(u.absoluteString.prefix(200))\n\nIt will see what you see there, signed in as you, and can move around that site. Before it presses or types anything, Yeti asks again.", ["Allow", "Don’t Allow"])
        t = make(u, loan: Loan(host))
      } else if a["tab"] != nil {
        t = try find(a); if let o = loans[t.id], !(host == o.site || host.hasSuffix("." + o.site)) { throw Oops("That tab is the user’s, lent for \(o.site) only. Leave out tab to open \(host) in your own.") }
        try await ready(t); t.go(u)
      } else { if tabs.count >= 20 { throw Oops("You have 20 tabs open. Close some first.") }; t = make(u, loan: nil) }
      note("opened \(host)"); try await ready(t)
      let after = Links.host(t.url); if let o = loans[t.id], !(after == o.site || after.hasSuffix("." + o.site)) { throw Oops("\(host) sent the tab on to \(after), which the user did not lend. They may need to sign in: use ask_user.") }
      return Reply(text: try await page(t, limit: 6000))
    case "read":
      let t = try find(a); try await ready(t)
      switch a["as"] as? String ?? "page" {
      case "links": let l = try await js(t, "return yeti.links()") as? [String] ?? [], f = a["find"] as? String; return Reply(text: title(t) + "\n" + String(l.filter { f == nil || $0.localizedCaseInsensitiveContains(f!) }.joined(separator: "\n").prefix(12000)))
      case "console":
        guard t.jar != nil else { throw Oops("The console is only kept in your own tabs.") }
        let l = try await t.web?.callAsyncJavaScript("return window[Symbol.for('yeti')]?.log||[]", contentWorld: .page) as? [String] ?? []; return Reply(text: title(t) + "\n" + (l.isEmpty ? "The console is empty." : l.joined(separator: "\n")))
      case let k: return Reply(text: try await page(t, from: (a["from"] as? NSNumber)?.intValue ?? 0, only: k == "controls", ref: a["ref"], find: a["find"] as? String))
      }
    case "act": return Reply(text: try await act(a))
    case "look":
      let t = try find(a); try await ready(t); guard let w = t.web else { throw Oops("The page is not open.") }
      let c = WKSnapshotConfiguration()
      if let p = try place(a["ref"], t) { guard p.frame == nil, let b = try await js(t, "return yeti.box(n)", ["n": p.n]) as? [Double] else { throw Oops("That element cannot be pictured: leave out ref.") }; c.rect = NSRect(x: b[0] - 8, y: b[1] - 8, width: b[2] + 16, height: b[3] + 16).intersection(w.bounds) }
      if c.rect.isNull || c.rect.width < 2 || c.rect.height < 2 { c.rect = w.bounds }
      c.snapshotWidth = NSNumber(value: min(1100, Double(c.rect.width)))
      let i: NSImage? = await within(10) { done in w.takeSnapshot(with: c) { i, _ in done(i) } }
      try allowed(t); guard let d = i?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else { throw Oops("The page could not be pictured.") }
      return Reply(text: title(t), image: d)
    case "wait":
      let t = try find(a), text = a["text"] as? String ?? "", gone = a["gone"] as? Bool ?? false, end = Date().addingTimeInterval(min(50, (a["seconds"] as? NSNumber)?.doubleValue ?? 10)); try await ready(t)
      while true {
        let has = try await lines(t).contains { $0.localizedCaseInsensitiveContains(text) }
        if has != gone { return Reply(text: try await page(t, limit: 3000, find: gone ? nil : text)) }
        if Date() > end { throw Oops("“\(text)” is still \(gone ? "there" : "missing").") }
        if stopped { throw Oops("The user stopped you.") }
        try? await Task.sleep(for: .seconds(0.3))
      }
    case "run":
      let t = try find(a); guard t.jar != nil else { throw Oops("Scripts run only in your own tabs, never in one the user lent.") }
      try await ready(t); note("ran a script on \(t.host)")
      let w = t.web!, code = a["js"] as? String ?? ""
      let r: Result<Any, Error>? = await within(40) { done in w.callAsyncJavaScript("const r=await(async()=>{\(code)\n})();return r===undefined?'undefined':typeof r=='string'?r:JSON.stringify(r)??String(r)", arguments: [:], in: nil, in: .page) { done($0) } }
      switch r { case .success(let v)?: return Reply(text: String("\(v)".prefix(12000)) + said(t)); case .failure(let e)?: throw Oops((e as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? e.localizedDescription); case nil: throw Oops("The script did not finish in 40 s.") }
    case "ask_user":
      let t = try find(a, asking: true), what = String((a["what"] as? String ?? "").prefix(140)), k = "ask \(t.id)"; try await ready(t)
      if answers[k] == nil, asking.insert(k).inserted { app.select(t); t.handed = true; if !NSApp.isActive { NSApp.requestUserAttention(.criticalRequest) }; note("needs you"); app.plea.show("\(name): \(what)") { [weak self, weak t] in t?.handed = false; self?.asking.remove(k); self?.answers[k] = 0 } }
      for _ in 0..<500 where answers[k] == nil && !stopped { try? await Task.sleep(for: .seconds(0.1)) }
      guard answers.removeValue(forKey: k) != nil else { throw Oops("The user is not done yet. Make the same call again to go on waiting.") }
      return Reply(text: "The user says it is done.\n" + (try await page(try find(["tab": number(t)]))))
    case "close":
      let t = try find(a), n = number(t)
      if loans[t.id] != nil { loans[t.id] = nil; app.join(t, nil); return Reply(text: "Tab \(n) is the user’s again.") }
      app.close(t, undoable: false); return Reply(text: "Closed tab \(n).")
    default: throw Oops("No such tool.")
    }
  }

  // MARK: acting

  private static let keys: [String: (String, UInt16)] = ["enter": ("\r", 36), "return": ("\r", 36), "tab": ("\t", 48), "escape": ("\u{1b}", 53), "backspace": ("\u{7f}", 51), "delete": ("\u{F728}", 117), "space": (" ", 49),
    "arrowup": ("\u{F700}", 126), "arrowdown": ("\u{F701}", 125), "arrowleft": ("\u{F702}", 123), "arrowright": ("\u{F703}", 124), "home": ("\u{F729}", 115), "end": ("\u{F72B}", 119), "pageup": ("\u{F72C}", 116), "pagedown": ("\u{F72D}", 121)]

  private func act(_ a: [String: Any]) async throws -> String {
    let t = try find(a), steps = (a["steps"] as? [[String: Any]] ?? []).prefix(20), typed = t.typed
    if steps.isEmpty { throw Oops("No steps.") }
    try await ready(t); try await ask(for: Array(steps), t)
    let before = try await lines(t), from = t.url, had = Set(tabs.map(\.id)); var done: [String] = []
    defer { t.typed = typed && t.jar == nil } // what an agent typed is no reason to keep a page awake
    for (i, s) in steps.enumerated() {
      do {
        _ = try find(["tab": number(t)]) // a step may have led somewhere else
        done.append(try await step(s, t))
      } catch { throw Oops((done.isEmpty ? "" : "Done: \(done.joined(separator: "; ")). ") + "Step \(i + 1) failed: \(error.localizedDescription)" + said(t)) }
      try? await Task.sleep(for: .seconds(0.08)); try await loaded(t, 15)
    }
    note(done.joined(separator: ", then ") + " on \(t.host)")
    _ = try find(["tab": number(t)])
    for x in tabs where !had.contains(x.id) { t.said.append("A new tab opened: \(title(x))") }
    if t.url?.host() != from?.host() || t.url?.path != from?.path { return "\(done.joined(separator: "; ")). Now at " + (try await page(t, limit: 6000)) }
    var old = Dictionary(before.map { ($0, 1) }, uniquingKeysWith: +), fresh: [String] = []
    for l in try await lines(t) { if let n = old[l], n > 0 { old[l] = n - 1 } else { fresh.append(l) } }
    let lost = old.values.reduce(0, +)
    return done.joined(separator: "; ") + ". " + (fresh.isEmpty && lost == 0 ? "Nothing visible changed." : "Changed" + (lost > 0 ? " (\(lost) lines gone)" : "") + ":\n" + String(fresh.joined(separator: "\n").prefix(5000))) + said(t)
  }
  /// In a tab the person lent, they see what is about to happen, in the page's own words.
  private func ask(for steps: [[String: Any]], _ t: Tab) async throws {
    guard let o = loans[t.id], !o.acts else { return }
    var words: [String] = []
    for s in steps {
      let d = s["do"] as? String ?? "", all = s["text"] as? String ?? "", text = all.count > 160 ? "\(all.prefix(160))…” (\(all.count) characters) “" : all; if d == "scroll" || d == "hover" { continue }
      let p = try place(s["ref"], t); var label = ""
      if let p { label = try await js(t, "const e=yeti.get(n);return e?yeti.name(e)||yeti.role(e)||'':''", ["n": p.n], in: p.frame) as? String ?? "" }
      words.append(d == "type" ? "type “\(text)” into “\(label)”" : d == "press" ? "press \(text)" : d == "tool" ? "use the site’s “\(text)”" : "press “\(label)”")
    }
    if words.isEmpty { return }
    let what = words.joined(separator: ", then ")
    if try await permit("act \(t.id) \(steps)", "Let \(name) do this on \(o.site)?", "Signed in as you, it wants to \(what).", ["Allow Once", "Allow in This Tab", "Don’t Allow"]) == 1 { o.acts = true }
  }
  private func step(_ s: [String: Any], _ t: Tab) async throws -> String {
    guard let w = t.web else { throw Oops("the page is gone") }
    let d = s["do"] as? String ?? "", text = s["text"] as? String ?? "", p = try place(s["ref"], t)
    switch d {
    case "click", "hover":
      guard let p else { throw Oops("\(d) needs a ref") }
      let r = try await js(t, "return yeti.aim(n)", ["n": p.n], in: p.frame) as? [String: Any] ?? [:]; if let no = r["no"] as? String { throw Oops(no) }
      let label = "“\(r["name"] as? String ?? "")”"
      if let f = p.frame { // where a frame sits is not told to us, so inside one the page's own click is used
        _ = try await js(t, "const e=yeti.get(n);for(const k of \(d == "hover" ? "['pointerover','mouseover','mousemove']" : "['pointerdown','mousedown','pointerup','mouseup']"))e.dispatchEvent(new (k[0]=='p'?PointerEvent:MouseEvent)(k,{bubbles:true,composed:true,cancelable:true}));\(d == "hover" ? "" : "e.click()")", ["n": p.n], in: f)
      } else {
        let at = NSPoint(x: (r["x"] as? Double ?? 0) * w.pageZoom, y: (r["y"] as? Double ?? 0) * w.pageZoom)
        Stage.shared.point(name, at, in: t)
        func e(_ k: NSEvent.EventType) -> NSEvent? { NSEvent.mouseEvent(with: k, location: w.convert(at, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: k == .mouseMoved ? 0 : 1, pressure: k == .leftMouseDown ? 1 : 0) }
        if let m = e(.mouseMoved) { w.mouseMoved(with: m) }
        if d == "click", let x = e(.leftMouseDown), let y = e(.leftMouseUp) { try? await Task.sleep(for: .seconds(0.03)); w.mouseDown(with: x); w.mouseUp(with: y) }
      }
      return d == "click" ? "clicked \(label)" : "pointed at \(label)"
    case "type":
      guard let p else { throw Oops("type needs a ref") }
      let no = try await js(t, "return yeti.fill(n,text,false)", ["n": p.n, "text": text], in: p.frame) as? String ?? ""; if !no.isEmpty { throw Oops(no) }
      let k = try await js(t, "const e=yeti.get(n);return [yeti.name(e),yeti.secret(e)?'1':'']", ["n": p.n], in: p.frame) as? [String] ?? ["", ""]
      return (k[1].isEmpty ? "typed “\(text.prefix(40))”" : "filled") + " into “\(k[0])”"
    case "press":
      if let p { _ = try await js(t, "yeti.get(n)?.focus()", ["n": p.n], in: p.frame) }
      guard let k = Self.keys[text.lowercased()] ?? (text.count == 1 ? (text, 0) : nil) else { throw Oops("no key “\(text)”. Shortcuts are not available") }
      // Keys go to the page itself, never through the app, so none of Yeti's own shortcuts can be reached.
      if w.window === Stage.shared.window { w.window?.makeFirstResponder(w) }
      for e in [NSEvent.EventType.keyDown, .keyUp] { if let e = NSEvent.keyEvent(with: e, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.window?.windowNumber ?? 0, context: nil, characters: k.0, charactersIgnoringModifiers: k.0, isARepeat: false, keyCode: k.1) { e.type == .keyDown ? w.keyDown(with: e) : w.keyUp(with: e) } }
      return "pressed \(text)"
    case "scroll": _ = try await js(t, "yeti.scroll(n,by)", ["n": p.map { $0.n as Any } ?? NSNull(), "by": text.lowercased() == "up" ? -1 : 1], in: p?.frame); return "scrolled \(text.lowercased() == "up" ? "up" : "down")"
    case "tool":
      guard t.jar != nil else { throw Oops("a site’s tools work only in your own tabs") }
      let r = try await w.callAsyncJavaScript("return await window[Symbol.for('yeti')].call(name,args)", arguments: ["name": text, "args": s["args"] as? [String: Any] ?? [:]], contentWorld: .page); t.said.append("\(text) answered: \(String("\(r ?? "")".prefix(6000)))"); return "used \(text)"
    default: throw Oops("no step called “\(d)”")
    }
  }

  func stop() { stopped = true; loans = [:]; if let group { group.agent = nil; app.members(group).forEach { $0.handed = false } }; app.plea.isHidden = true; app.sidebar.refresh() }
}

/// Where a page works while the person looks at something else: a window off the edge of the screen that WebKit takes for a visible one.
final class Stage {
  static let shared = Stage()
  private(set) var window: NSWindow?
  private var rest: DispatchWorkItem?, held: [ObjectIdentifier: (tab: Tab, until: Date)] = [:]
  private func seen(_ w: WKWebView, _ always: Bool) { if w.responds(to: Selector(("_setWindowOcclusionDetectionEnabled:"))) { w.setValue(!always, forKey: "windowOcclusionDetectionEnabled") } }
  func hold(_ t: Tab) {
    guard let w = t.web else { return }
    if held[ObjectIdentifier(w)] == nil { seen(w, true) }
    held[ObjectIdentifier(w)] = (t, Date().addingTimeInterval(30))
    if w.superview == nil {
      if window == nil {
        let n = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1280, height: 860), styleMask: .borderless, backing: .buffered, defer: false)
        n.isReleasedWhenClosed = false; n.isExcludedFromWindowsMenu = true; n.ignoresMouseEvents = true; n.hasShadow = false; n.collectionBehavior = [.stationary, .ignoresCycle, .canJoinAllSpaces]; n.setAccessibilityElement(false); window = n
      }
      w.frame = window!.contentView!.bounds; window!.contentView!.addSubview(w); window!.orderBack(nil)
    }
    if rest == nil { tidy() }
  }
  /// Half a minute without use and the page is hidden again, free to be slowed down and to sleep.
  private func tidy() {
    let i = DispatchWorkItem { [self] in
      rest = nil
      for (k, h) in held where h.until < Date() { held[k] = nil; if let w = h.tab.web { seen(w, false); if w.window === window { w.removeFromSuperview() } } }
      if held.isEmpty { window?.close(); window = nil } else { tidy() }
    }
    rest = i; DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: i)
  }
  /// When the person is watching, they see where the agent presses.
  func point(_ name: String, _ p: NSPoint, in t: Tab) {
    guard let w = t.web, w.window !== window, w.window != nil else { return }
    let v = Mark(name, at: p); w.addSubview(v)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { NSAnimationContext.runAnimationGroup({ $0.duration = Look.still ? 0 : 0.25; v.animator().alphaValue = 0 }, completionHandler: { v.removeFromSuperview() }) }
  }
  private final class Mark: NSView {
    let name: String
    init(_ n: String, at p: NSPoint) { name = n; let wide = (n as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium)]).width; super.init(frame: NSRect(x: p.x - 5, y: p.y - 5, width: wide + 34, height: 24)) }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func draw(_ d: NSRect) {
      Look.accent.setFill(); NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: 10, height: 10)).fill()
      let r = NSRect(x: 12, y: 4, width: bounds.width - 12, height: 20); NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
      Look.text(name, .systemFont(ofSize: 11, weight: .medium), Look.page, in: r.insetBy(dx: 8, dy: 0))
    }
  }
}
