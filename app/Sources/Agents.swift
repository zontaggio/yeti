import AppKit
import Darwin

/// The door agents come in by: a socket in Yeti's own folder, open only while the person wants it. Each one that knocks is asked about.
final class Agents {
  static let shared = Agents()
  private var app: Browser { browser }
  private(set) var list: [Agent] = []
  private var door: Int32 = -1, source: DispatchSourceRead?
  var on: Bool { get { UserDefaults.standard.bool(forKey: "agents") } set { UserDefaults.standard.set(newValue, forKey: "agents"); newValue ? start() : shut() } }

  func start() {
    guard on, door < 0 else { return }
    let path = Bridge.socket; unlink(path)
    let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0), old = umask(0o177); defer { umask(old) }
    guard fd >= 0, unixAddress(path, { bind(fd, $0, $1) }) == 0, listen(fd, 8) == 0 else { close(fd); NSLog("Yeti: agents cannot connect: \(String(cString: strerror(errno)))"); return }
    door = fd; let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
    s.setEventHandler { [weak self] in MainActor.assumeIsolated { let c = accept(fd, nil, nil); if c >= 0 { self?.greet(c) } } }
    s.resume(); source = s
  }
  func shut() { source?.cancel(); source = nil; if door >= 0 { close(door); door = -1; unlink(Bridge.socket) }; list.forEach(stop) }
  func stop(_ a: Agent) { barred[a.name + " · " + a.via] = Date(); a.stop(); list.removeAll { $0 === a }; lines.filter { $0.agent === a }.forEach { $0.end() } }

  // MARK: one connection

  private var lines: [Line] = []
  final class Line {
    let fd: Int32, via: String; var agent: Agent?; private let out = DispatchQueue(label: "yeti.agent.out"); nonisolated(unsafe) private var shut = false // touched only in out
    init(_ f: Int32, via v: String) { fd = f; via = v }
    func send(_ o: [String: Any]) { guard var d = try? JSONSerialization.data(withJSONObject: o) else { return }; d.append(10); let fd = fd; out.async { if !self.shut { _ = writeAll(fd, d) } } }
    func end() { let fd = fd; out.async { if !self.shut { shutdown(fd, SHUT_RDWR) } } }
    func close() { let fd = fd; out.async { self.shut = true; Darwin.close(fd) } }
  }
  private func greet(_ fd: Int32) {
    var u: uid_t = 0, g: gid_t = 0, on: Int32 = 1; setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
    guard getpeereid(fd, &u, &g) == 0, u == getuid(), lines.count < 16 else { close(fd); return } // only this user's programs
    let l = Line(fd, via: Self.program(fd)); lines.append(l)
    Thread.detachNewThread { [weak self] in
      var b = [UInt8](repeating: 0, count: 65536), all = Data()
      while case let n = read(fd, &b, b.count), n > 0, all.count < 4_000_000 {
        all.append(contentsOf: b[0..<n])
        while let i = all.firstIndex(of: 10) { let d = Data(all[all.startIndex..<i]); all.removeSubrange(all.startIndex...i); DispatchQueue.main.async { self?.take(d, l) } }
      }
      DispatchQueue.main.async { l.close(); self?.left(l) }
    }
  }
  private func left(_ l: Line) {
    lines.removeAll { $0 === l }
    guard let a = l.agent, !a.lasting, !lines.contains(where: { $0.agent === a }) else { return }
    a.stop(); list.removeAll { $0 === a } // its tabs stay, for the person to look at or close
  }
  private func take(_ d: Data, _ l: Line) {
    guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return l.end() }
    if let h = o["hello"] as? [String: Any], l.agent == nil {
      let name = String((h["name"] as? String ?? "An agent").filter { !$0.isNewline }.prefix(40)), lasting = h["lasting"] as? Bool ?? false
      Task { if let a = await admit(name, l.via, lasting) { l.agent = a; l.send(["hello": ["ok": true]]) } else { l.send(["hello": ["ok": false, "why": "The user did not let you in, or stopped you. Ask them before trying again."]]); try? await Task.sleep(for: .seconds(0.3)); l.end() } }
      return
    }
    guard let a = l.agent, let id = o["id"] as? Int, let tool = o["tool"] as? String else { return l.end() }
    Task {
      do { let r = try await a.call(tool, o["args"] as? [String: Any] ?? [:]); var m: [String: Any] = ["id": id, "text": r.text]; m["image"] = r.image?.base64EncodedString(); l.send(m) }
      catch { l.send(["id": id, "error": true, "text": error.localizedDescription]) }
    }
  }
  /// Who started the program on the other end: "Claude Code" may come from Terminal, or from something else that says so.
  private static func program(_ fd: Int32) -> String {
    var pid: pid_t = 0, n = socklen_t(4); guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &n) == 0 else { return "an unknown program" }
    var first = ""
    for _ in 0..<12 where pid > 1 {
      var i = proc_bsdinfo(); guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &i, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { break }
      pid = pid_t(i.pbi_ppid); var b = [CChar](repeating: 0, count: 4096); guard proc_pidpath(pid, &b, 4096) > 0 else { break }
      let p = String(cString: b); if let r = p.range(of: ".app/") { return URL(fileURLWithPath: String(p[..<r.lowerBound])).lastPathComponent }
      // …/claude/versions/2.1.0 is claude: a name that changes with every update could not be remembered.
      let name = p.split(separator: "/").last { $0.first?.isLetter == true && !["bin", "versions", "current", "MacOS"].contains($0) }.map(String.init) ?? p
      if first.isEmpty, !["sh", "zsh", "bash", "fish", "env", "login", "node", "npm", "npx"].contains(name) { first = name }
    }
    return first.isEmpty ? "a shell" : first
  }

  // MARK: letting in

  private var known: [String] { UserDefaults.standard.stringArray(forKey: "knownAgents") ?? [] }
  func forget() { UserDefaults.standard.removeObject(forKey: "knownAgents") }
  private var barred: [String: Date] = [:] // stopped or refused: not asked about again right away, and never let in unasked
  private var asking: [String: [CheckedContinuation<Bool, Never>]] = [:]
  private func admit(_ name: String, _ via: String, _ lasting: Bool) async -> Agent? {
    let key = name + " · " + via
    if lasting, let a = list.first(where: { $0.lasting && $0.name == name && $0.via == via }) { return a } // the next command of the same script
    guard on, barred[key].map({ $0.timeIntervalSinceNow < -30 }) ?? true else { return nil }
    if !known.contains(key) || barred[key] != nil {
      let yes = await withCheckedContinuation { c in
        if asking[key] != nil { asking[key]!.append(c); return }; asking[key] = [c]
        let q = NSAlert(); q.messageText = "Let “\(name)” use Yeti?"
        q.informativeText = "An AI agent started by \(via).\n\nIt gets a group of tabs of its own, with none of your sign-ins. Drag a tab into the group to lend it. Stop it at any time from the group."
        q.addButton(withTitle: "Allow"); q.addButton(withTitle: "Don’t Allow"); q.buttons[0].keyEquivalent = ""; q.buttons[1].keyEquivalent = "\u{1b}"; q.showsSuppressionButton = true; q.suppressionButton?.title = "Always allow it from \(via)"
        if !NSApp.isActive { NSApp.requestUserAttention(.criticalRequest) }
        q.beginSheetModal(for: app.window) { [self] r in
          let ok = r == .alertFirstButtonReturn; barred[key] = ok ? nil : Date(); if ok, !known.contains(key), q.suppressionButton?.state == .on { UserDefaults.standard.set(known + [key], forKey: "knownAgents") }
          let l = asking.removeValue(forKey: key) ?? []; l.forEach { $0.resume(returning: ok) }
        }
      }
      if !yes || !on { return nil }
    }
    if lasting, let a = list.first(where: { $0.lasting && $0.name == name && $0.via == via }) { return a }
    let a = Agent(app, name: name, via: via, lasting: lasting); list.append(a); app.sidebar.say("\(name) is here"); return a
  }

  // MARK: setting up

  private static var program: String { Bundle.main.executablePath ?? "" }
  static let setups: [(String, () -> String)] = [
    ("Claude Code", { "claude mcp add --scope user yeti -- \"\(program)\" mcp" }), ("Codex", { "codex mcp add yeti -- \"\(program)\" mcp" }),
    ("Other Apps (JSON)", { "{\n  \"mcpServers\": {\n    \"yeti\": { \"command\": \"\(program)\", \"args\": [\"mcp\"] }\n  }\n}" }), ("the Command Line", { "\"\(program)\" do open example.com" })]
  func fill(_ m: NSMenu) {
    m.removeAllItems()
    let s = Browser.ActionItem("Let agents connect") { self.on.toggle() }; s.state = on ? .on : .off; m.addItem(s); m.addItem(.separator())
    for (n, f) in Self.setups { m.addItem(Browser.ActionItem("Copy setup for \(n)") { [self] in NSPasteboard.general.clearContents(); NSPasteboard.general.setString(f(), forType: .string); if !on { on = true }; app.sidebar.say("Copied. Paste it in a terminal or settings file") }) }
    if !known.isEmpty { m.addItem(.separator()); m.addItem(Browser.ActionItem("Ask again about every agent") { self.forget() }) }
    if !list.isEmpty { m.addItem(.separator()); for a in list { m.addItem(Browser.ActionItem("Stop \(a.name)") { self.stop(a) }) } }
  }
}

/// What an agent needs from the person, at the foot of the page, until they say it is done.
final class Plea: NSView {
  private var text = "", done: (() -> Void)?
  var asker: () -> Void = {}
  override var isFlipped: Bool { true }
  func show(_ s: String, _ f: @escaping () -> Void) { text = s; done = f; isHidden = false; asker(); needsDisplay = true; NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [.announcement: s, .priority: NSAccessibilityPriorityLevel.high.rawValue]) }
  func size(_ wide: CGFloat) -> NSSize { NSSize(width: min(wide - 32, 150 + (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width), height: 44) }
  private var button: NSRect { NSRect(x: bounds.width - 78, y: 8, width: 70, height: 28) }
  override func draw(_ d: NSRect) {
    Look.ink.setFill(); NSBezierPath(roundedRect: bounds, xRadius: 22, yRadius: 22).fill()
    YetiView.draw(in: NSRect(x: 14, y: 11, width: 22, height: 22), Look.page, Look.accent)
    Look.text(text, .systemFont(ofSize: 13), Look.page, in: NSRect(x: 46, y: 0, width: bounds.width - 130, height: bounds.height))
    Look.accent.setFill(); NSBezierPath(roundedRect: button, xRadius: 14, yRadius: 14).fill()
    Look.text("Done", .systemFont(ofSize: 12, weight: .semibold), Look.page, in: button.insetBy(dx: 19, dy: 0))
  }
  override func mouseDown(with e: NSEvent) { if button.contains(convert(e.locationInWindow, from: nil)) { press() } }
  func press() { let f = done; done = nil; isHidden = true; f?() }
  override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
  override func isAccessibilityElement() -> Bool { !isHidden }
  override func accessibilityRole() -> NSAccessibility.Role? { .button }
  override func accessibilityLabel() -> String? { text + ". Done" }
  override func accessibilityPerformPress() -> Bool { press(); return true }
}
