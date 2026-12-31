import AppKit

/// The other side of `Yeti mcp` and `Yeti do`: the same program, started by an agent instead of by a person. It shows nothing;
/// it carries requests from the agent to the open browser through a socket only this user can reach. No port, no Node, no extension.
nonisolated enum Bridge {
  static var socket: String { ((ProcessInfo.processInfo.environment["YETI_HOME"].map { URL(fileURLWithPath: $0) } ?? URL.applicationSupportDirectory.appending(path: "Yeti")).appending(path: "agent.sock")).path }

  // MARK: the line to the browser

  final class Line: @unchecked Sendable {
    private let fd: Int32, lock = NSLock(); private var waiting: [Int: DispatchSemaphore] = [:], answers: [Int: [String: Any]] = [:], next = 0, buffer = Data(); private(set) var dead = false
    private let welcome = DispatchSemaphore(value: 0); private var greeting: [String: Any]?
    init?(_ path: String, name: String, lasting: Bool) {
      fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0); guard let r = unixConnect(fd, path), r == 0 else { Darwin.close(fd); return nil }
      var on: Int32 = 1; setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
      send(["hello": ["name": name, "lasting": lasting]])
      Thread.detachNewThread { [self] in
        var b = [UInt8](repeating: 0, count: 65536)
        while case let n = Darwin.read(fd, &b, b.count), n > 0 { buffer.append(contentsOf: b[0..<n]); while let i = buffer.firstIndex(of: 10) { let l = buffer[buffer.startIndex..<i]; buffer.removeSubrange(buffer.startIndex...i); take(l) } }
        lock.lock(); dead = true; let w = waiting.values; waiting = [:]; lock.unlock(); w.forEach { $0.signal() }; welcome.signal()
      }
    }
    private func take(_ d: Data) {
      guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
      if let h = o["hello"] as? [String: Any] { lock.lock(); greeting = h; lock.unlock(); welcome.signal(); return }
      guard let id = o["id"] as? Int else { return }
      lock.lock(); answers[id] = o; let w = waiting.removeValue(forKey: id); lock.unlock(); w?.signal()
    }
    private func send(_ o: [String: Any]) {
      guard var d = try? JSONSerialization.data(withJSONObject: o) else { return }; d.append(10)
      lock.lock(); defer { lock.unlock() }; _ = writeAll(fd, d)
    }
    /// nil once let in, or why not.
    func allowed(_ seconds: Double) -> String? {
      if welcome.wait(timeout: .now() + seconds) == .timedOut { return "The user has not answered yet. Ask them to look at Yeti, then call again." }
      welcome.signal(); lock.lock(); defer { lock.unlock() }
      return greeting?["ok"] as? Bool == true && !dead ? nil : greeting?["why"] as? String ?? "The user stopped this connection in Yeti."
    }
    func call(_ tool: String, _ args: [String: Any]) -> [String: Any] {
      let s = DispatchSemaphore(value: 0); lock.lock(); next += 1; let id = next; if dead { lock.unlock(); return gone }; waiting[id] = s; lock.unlock()
      send(["id": id, "tool": tool, "args": args]); s.wait()
      lock.lock(); defer { lock.unlock() }; return answers.removeValue(forKey: id) ?? gone
    }
    private let gone: [String: Any] = ["error": true, "text": "The user stopped this connection in Yeti, or closed it. Ask before trying again."]
  }
  private static let gate = NSLock(); nonisolated(unsafe) private static var line: Line?
  /// Opens Yeti when it is closed, and waits for the person's yes.
  private static func ask(_ tool: String, _ args: [String: Any], as name: String, lasting: Bool) -> [String: Any] {
    gate.lock()
    if line?.dead == true { line = nil } // stopped, or Yeti was closed: knock again, and the person is asked again
    if line == nil {
      line = Line(socket, name: name, lasting: lasting)
      if line == nil {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-g", Bundle.main.bundlePath]; if ProcessInfo.processInfo.environment["YETI_HOME"] == nil { try? p.run(); p.waitUntilExit() }
        for _ in 0..<40 where line == nil { usleep(200_000); line = Line(socket, name: name, lasting: lasting) }
      }
    }
    let l = line; gate.unlock()
    guard let l else { return ["error": true, "text": "Yeti is not taking agents. The user can allow it in Yeti's menu bar: Agents, Let agents connect."] }
    if let no = l.allowed(50) { return ["error": true, "text": no] }
    return l.call(tool, args)
  }

  // MARK: Model Context Protocol, over standard input and output

  private static let modern = "2026-07-28", older = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
  static func mcp() -> Never {
    setbuf(stdout, nil); let out = NSLock(), work = DispatchQueue(label: "yeti.mcp", attributes: .concurrent), group = DispatchGroup(); var client = "An agent", cancelled = Set<String>()
    func send(_ o: [String: Any]) { guard var d = try? JSONSerialization.data(withJSONObject: o, options: .withoutEscapingSlashes) else { return }; d.append(10); out.lock(); _ = writeAll(1, d); out.unlock() }
    let me: [String: Any] = ["name": "yeti", "title": "Yeti", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"]
    func answer(_ id: Any, _ r: [String: Any]) { var r = r; r["resultType"] = "complete"; r["_meta"] = ["io.modelcontextprotocol/serverInfo": me]; send(["jsonrpc": "2.0", "id": id, "result": r]) }
    func fail(_ id: Any, _ code: Int, _ m: String, _ data: [String: Any]? = nil) { var e: [String: Any] = ["code": code, "message": m]; e["data"] = data; send(["jsonrpc": "2.0", "id": id, "error": e]) }
    while let l = readLine(strippingNewline: true) {
      guard let m = try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? [String: Any] else { if !l.isEmpty { fail(NSNull(), -32700, "Not JSON") }; continue }
      let method = m["method"] as? String ?? "", p = m["params"] as? [String: Any] ?? [:], meta = p["_meta"] as? [String: Any] ?? [:]
      guard let id = m["id"], !(id is NSNull) else { if method == "notifications/cancelled", let r = p["requestId"] { out.lock(); cancelled.insert("\(r)"); out.unlock() }; continue }
      if let i = (p["clientInfo"] ?? meta["io.modelcontextprotocol/clientInfo"]) as? [String: Any], let n = (i["title"] ?? i["name"]) as? String { client = n }
      if let v = meta["io.modelcontextprotocol/protocolVersion"] as? String, v != modern { fail(id, -32022, "Unsupported protocol version", ["supported": [modern] + older, "requested": v]); continue }
      switch method {
      case "initialize": let v = p["protocolVersion"] as? String ?? ""; answer(id, ["protocolVersion": older.contains(v) ? v : older[0], "capabilities": ["tools": [:] as [String: Any]], "serverInfo": me, "instructions": AgentTools.about])
      case "server/discover": answer(id, ["supportedVersions": [modern] + older, "capabilities": ["tools": [:] as [String: Any]], "instructions": AgentTools.about, "ttlMs": 3_600_000, "cacheScope": "public"])
      case "ping": answer(id, [:])
      case "tools/list": answer(id, ["tools": AgentTools.list, "ttlMs": 3_600_000, "cacheScope": "public"])
      case "tools/call":
        guard let t = p["name"] as? String, AgentTools.list.contains(where: { $0["name"] as? String == t }) else { fail(id, -32602, "No such tool"); continue }
        let args = p["arguments"] as? [String: Any] ?? [:], name = client
        work.async(group: group) {
          let r = ask(t, args, as: name, lasting: false)
          out.lock(); let no = cancelled.remove("\(id)") != nil; out.unlock(); if no { return }
          var c: [[String: Any]] = []; if let i = r["image"] as? String { c.append(["type": "image", "data": i, "mimeType": "image/jpeg"]) }; if let s = r["text"] as? String { c.append(["type": "text", "text": s]) }
          answer(id, ["content": c, "isError": r["error"] as? Bool ?? false])
        }
      default: fail(id, -32601, "Method not found")
      }
    }
    exit(0) // the agent left, and so does its line
  }

  // MARK: from a shell

  static func command(_ a: [String]) -> Never {
    guard let t = a.first, let def = AgentTools.list.first(where: { $0["name"] as? String == t }) else {
      print("Yeti do <tool> [value] [name=value …]     for scripts and agents without MCP\n")
      for d in AgentTools.list { let p = ((d["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])?.keys.sorted().joined(separator: ", ") ?? ""; print("  \(d["name"]!)  \(p.isEmpty ? "" : "(\(p))")\n      \(d["description"]!)") }
      print("\n  Yeti do open news.ycombinator.com\n  Yeti do act '[{\"do\":\"click\",\"ref\":\"12\"}]' tab=1\n\nEach prints its answer; look prints the path of a picture."); exit(a.isEmpty ? 0 : 2)
    }
    let props = (def["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]] ?? [:]; var args: [String: Any] = [:]
    for w in a.dropFirst() {
      var k = AgentTools.main[t] ?? "", v = w
      if let e = w.firstIndex(of: "="), props[String(w[..<e])] != nil { k = String(w[..<e]); v = String(w[w.index(after: e)...]) }
      switch props[k]?["type"] as? String { case "integer": args[k] = Int(v); case "boolean": args[k] = v != "false"; case "array": args[k] = try? JSONSerialization.jsonObject(with: Data(v.utf8)); default: args[k] = v }
    }
    let r = ask(t, args, as: ProcessInfo.processInfo.environment["YETI_AGENT"] ?? "Command line", lasting: true), bad = r["error"] as? Bool == true
    if let i = (r["image"] as? String).flatMap({ Data(base64Encoded: $0) }) { let u = FileManager.default.temporaryDirectory.appending(path: "yeti-\(UUID().uuidString.prefix(8)).jpg"); try? i.write(to: u); print(u.path) }
    if let s = r["text"] as? String { if bad { FileHandle.standardError.write(Data((s + "\n").utf8)) } else { print(s) } }
    exit(bad ? 1 : 0)
  }
}

nonisolated func unixAddress<T>(_ path: String, _ f: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T? {
  var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX); let b = Array(path.utf8); guard b.count < MemoryLayout.size(ofValue: a.sun_path) else { return nil }
  withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: b) }
  return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { f($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
}
nonisolated func unixConnect(_ fd: Int32, _ path: String) -> Int32? { unixAddress(path) { connect(fd, $0, $1) } }
nonisolated func writeAll(_ fd: Int32, _ d: Data) -> Bool { d.withUnsafeBytes { p in var i = 0; while i < d.count { let n = write(fd, p.baseAddress! + i, d.count - i); if n <= 0 { if errno == EINTR { continue }; return false }; i += n }; return true } }
