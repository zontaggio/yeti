import AppKit
import SQLite3

/// Brings tabs, bookmarks and history from another browser. It only reads, from copies, and only when asked.
/// Passwords and cookies stay where they are: each browser locks its own.
enum Import {
  struct Source { var name: String, detail: String, history: URL?, bookmarks: URL?, arc: URL? }
  struct Haul { var pins: [Bookmark] = [], groups: [(name: String, tabs: [Bookmark])] = [], loose: [Bookmark] = [], bookmarks: [Bookmark] = [], visits: [Visit] = [] }

  /// Browsers found on this Mac, one entry per profile.
  static func sources(in support: URL = .applicationSupportDirectory) -> [Source] {
    let known = [("Arc", "Arc/User Data"), ("Dia", "Dia/User Data"), ("Chrome", "Google/Chrome"), ("Brave", "BraveSoftware/Brave-Browser"), ("Edge", "Microsoft Edge"), ("Vivaldi", "Vivaldi"), ("Opera", "com.operasoftware.Opera"), ("Helium", "net.imput.helium"), ("Chromium", "Chromium")]
    let fm = FileManager.default
    return known.flatMap { name, path -> [Source] in
      let root = support.appending(path: path), side = support.appending(path: "Arc/StorableSidebar.json"), arc = name == "Arc" && fm.fileExists(atPath: side.path) ? side : nil
      let state = (try? JSONSerialization.jsonObject(with: Data(contentsOf: root.appending(path: "Local State")))) as? [String: Any]
      let names = ((state?["profile"] as? [String: Any])?["info_cache"] as? [String: [String: Any]]) ?? [:]
      let dirs = [root] + ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent == "Default" || $0.lastPathComponent.hasPrefix("Profile ") }.sorted { $0.lastPathComponent < $1.lastPathComponent }
      let l = dirs.compactMap { d -> Source? in
        let h = d.appending(path: "History"), b = d.appending(path: "Bookmarks"), hasH = fm.fileExists(atPath: h.path), hasB = fm.fileExists(atPath: b.path)
        return hasH || hasB ? Source(name: name, detail: names[d.lastPathComponent]?["name"] as? String ?? "", history: hasH ? h : nil, bookmarks: hasB ? b : nil, arc: d == root.appending(path: "Default") ? arc : nil) : nil
      }
      return l.isEmpty && arc != nil ? [Source(name: name, detail: "", history: nil, bookmarks: nil, arc: arc)] : l
    }
  }
  static func read(_ s: Source) throws -> Haul {
    var h = Haul()
    if let a = s.arc { h = try arc(Data(contentsOf: a)) }
    if let b = s.bookmarks { h.bookmarks = try chrome(Data(contentsOf: b)) }
    if let v = s.history { h.visits = try visits(v) }
    return h
  }
  struct Oops: LocalizedError { var errorDescription: String?; init(_ s: String) { errorDescription = s } }
  private static func web(_ s: Any?, _ title: String?) -> Bookmark? {
    guard let s = s as? String, let u = URL(string: s), ["http", "https"].contains(u.scheme?.lowercased()), u.host() != nil else { return nil }
    return Bookmark(url: u, title: title ?? "")
  }

  // MARK: Arc

  /// Arc keeps its sidebar in one file, as lists that alternate an id and the thing itself.
  static func arc(_ d: Data) throws -> Haul {
    typealias O = [String: Any]
    guard let root = try JSONSerialization.jsonObject(with: d) as? O, let boxes = (root["sidebar"] as? O)?["containers"] as? [O],
      let box = boxes.first(where: { $0["spaces"] != nil && $0["items"] != nil }), let raw = box["items"] as? [Any], let spaces = box["spaces"] as? [Any] else { throw Oops("Arc’s sidebar file has a shape Yeti does not know.") }
    let items = Dictionary(raw.compactMap { $0 as? O }.compactMap { o in (o["id"] as? String).map { ($0, o) } }, uniquingKeysWith: { a, _ in a })
    var h = Haul()
    func tab(_ o: O) -> Bookmark? { guard let t = (o["data"] as? O)?["tab"] as? O else { return nil }; return web(t["savedURL"], (o["title"] as? String) ?? (t["savedTitle"] as? String)) }
    /// Direct tabs of a list go to `into`; each folder inside, however deep, becomes its own group.
    func walk(_ id: String, _ depth: Int = 0) -> [Bookmark] {
      guard depth < 20, let kids = items[id]?["childrenIds"] as? [String] else { return [] }
      return kids.flatMap { k -> [Bookmark] in
        guard let o = items[k] else { return [] }
        if let t = tab(o) { return [t] }
        let inside = walk(k, depth + 1)
        if ((o["data"] as? O)?["list"]) == nil { return inside } // a split view, not a folder
        if !inside.isEmpty { h.groups.append((o["title"] as? String ?? "Folder", inside)) }
        return []
      }
    }
    for id in (box["topAppsContainerIDs"] as? [Any] ?? []).compactMap({ $0 as? String }) { h.pins += walk(id) }
    for s in spaces.compactMap({ $0 as? O }) {
      let l = s["containerIDs"] as? [Any] ?? [], name = (s["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Space"
      func part(_ n: String) -> String? { l.firstIndex { $0 as? String == n }.flatMap { l.indices.contains($0 + 1) ? l[$0 + 1] as? String : nil } }
      let at = h.groups.count, direct = part("pinned").map { walk($0) } ?? []
      if !direct.isEmpty { h.groups.insert((name, direct), at: at) }
      h.loose += part("unpinned").map { walk($0) } ?? []
    }
    return h
  }

  // MARK: Chrome and its family

  static func chrome(_ d: Data) throws -> [Bookmark] {
    guard let roots = (try JSONSerialization.jsonObject(with: d) as? [String: Any])?["roots"] as? [String: Any] else { throw Oops("The bookmarks file has a shape Yeti does not know.") }
    func walk(_ o: Any?) -> [Bookmark] {
      guard let o = o as? [String: Any] else { return [] }
      if o["type"] as? String == "url" { return web(o["url"], o["name"] as? String).map { [$0] } ?? [] }
      return (o["children"] as? [Any] ?? []).flatMap(walk)
    }
    return ["bookmark_bar", "other", "synced"].flatMap { walk(roots[$0]) }
  }
  /// The browser may be open and holding its database, so a copy is read.
  static func visits(_ u: URL) throws -> [Visit] {
    let fm = FileManager.default, dir = fm.temporaryDirectory.appending(path: "yeti-import-" + UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]); defer { try? fm.removeItem(at: dir) }
    let copy = dir.appending(path: "History"); try fm.copyItem(at: u, to: copy)
    for x in ["-wal", "-journal"] { try? fm.copyItem(atPath: u.path + x, toPath: copy.path + x) }
    var db: OpaquePointer?, q: OpaquePointer?; defer { sqlite3_finalize(q); sqlite3_close(db) }
    guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
      sqlite3_prepare_v2(db, "SELECT url, title, visit_count, last_visit_time FROM urls WHERE hidden = 0 AND url LIKE 'http%' ORDER BY last_visit_time DESC LIMIT 4500", -1, &q, nil) == SQLITE_OK else { throw Oops("The history could not be read.") }
    var out: [Visit] = []
    while sqlite3_step(q) == SQLITE_ROW {
      guard let c = sqlite3_column_text(q, 0), let u = URL(string: String(cString: c)) else { continue }
      // Microseconds since 1601.
      out.append(Visit(url: u, title: sqlite3_column_text(q, 1).map { String(cString: $0) } ?? "", count: Int(sqlite3_column_int(q, 2)), last: Date(timeIntervalSince1970: Double(sqlite3_column_int64(q, 3)) / 1e6 - 11_644_473_600)))
    }
    return out
  }

  /// The HTML file every browser exports, Safari and Firefox included.
  static func html(_ s: String) -> [Bookmark] {
    let r = try! NSRegularExpression(pattern: "<A[^>]*?HREF=\"([^\"]+)\"[^>]*>(.*?)</A>", options: [.caseInsensitive, .dotMatchesLineSeparators]), n = s as NSString
    func plain(_ t: String) -> String { [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")].reduce(t) { $0.replacingOccurrences(of: $1.0, with: $1.1) } }
    return r.matches(in: s, range: NSRange(location: 0, length: n.length)).compactMap { web(plain(n.substring(with: $0.range(at: 1))), plain(n.substring(with: $0.range(at: 2)))) }
  }
}

extension Browser {
  @objc func importData() {
    if secret { return browser.importData() }
    let l = Import.sources(), q = NSAlert(), pick = NSPopUpButton(frame: NSRect(x: 0, y: 84, width: 280, height: 26))
    q.messageText = "Import from another browser"
    q.informativeText = "Tabs, folders and pins from Arc; bookmarks and history from all of them. Yeti only reads. Passwords do not come along: a password manager carries them better."
    for s in l { pick.addItem(withTitle: s.detail.isEmpty ? s.name : "\(s.name) – \(s.detail)") }; pick.addItem(withTitle: "Bookmarks file (HTML)…")
    let ticks = ["Tabs and folders", "Bookmarks", "History"].enumerated().map { i, t in let b = NSButton(checkboxWithTitle: t, target: nil, action: nil); b.state = .on; b.frame = NSRect(x: 2, y: 54 - i * 24, width: 270, height: 20); return b }
    let box = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 112)); ([pick] + ticks).forEach(box.addSubview); q.accessoryView = box
    q.addButton(withTitle: "Import"); q.addButton(withTitle: "Cancel")
    q.beginSheetModal(for: window) { [self] r in
      guard r == .alertFirstButtonReturn else { return }
      let i = pick.indexOfSelectedItem
      if i >= l.count { return DispatchQueue.main.async { self.importFile() } }
      do {
        var h = try Import.read(l[i])
        if ticks[0].state != .on { h.pins = []; h.groups = []; h.loose = [] }
        if ticks[1].state != .on { h.bookmarks = [] }
        if ticks[2].state != .on { h.visits = [] }
        take(h)
      } catch { sidebar.say("Import failed: \(error.localizedDescription)") }
    }
  }
  private func importFile() {
    let o = NSOpenPanel(); o.allowedContentTypes = [.html]; o.message = "A bookmarks file exported by Safari, Firefox or any other browser"
    o.beginSheetModal(for: window) { [self] r in if r == .OK, let u = o.url, let d = try? Data(contentsOf: u) { var h = Import.Haul(); h.bookmarks = Import.html(String(decoding: d, as: UTF8.self)); take(h) } }
  }
  /// Tabs arrive asleep: a hundred of them cost nothing until one is opened. Bringing the same things twice changes nothing.
  func take(_ h: Import.Haul) {
    var have = Set(tabs.compactMap { ($0.home ?? $0.url)?.absoluteString }); let before = tabs.count
    func make(_ b: Bookmark) -> Tab? {
      guard have.insert(b.url.absoluteString).inserted else { return nil }
      return Tab(self, url: b.url, title: b.title)
    }
    for b in h.pins { if let t = make(b) { t.home = b.url; tabs.append(t) } }
    for g in h.groups { let l = g.tabs.compactMap(make); if !l.isEmpty { tabs += l; group(l, name: g.name).open = false } }
    tabs += h.loose.compactMap(make)
    let marks = store.marks; store.mark(h.bookmarks); store.add(h.visits); changed()
    let n = [(tabs.count - before, "tab"), (store.marks - marks, "bookmark"), (h.visits.count, "visit")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
    sidebar.say(n.isEmpty ? "Nothing new to import" : "Imported " + n.joined(separator: ", "))
  }
}
