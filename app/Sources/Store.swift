import AppKit

struct SavedTab: Codable {
  var id: UUID, title: String, url: URL?, home: URL?, stashed: Bool, seen: Date, state: Data?, group: UUID? = nil
}
struct SavedGroup: Codable { var id: UUID, name: String, hue: Int, open: Bool }
struct Session: Codable {
  var tabs: [SavedTab] = [], current: UUID?, sidebarWidth: Double = 244, frame: String?, groups: [SavedGroup]?
}
struct Visit: Codable { var url: URL, title: String, count: Int, last: Date }
struct Bookmark: Codable, Equatable { var url: URL, title: String }

/// Small JSON files in Application Support. Nothing leaves the Mac.
final class Store {
  let dir: URL, pictures: URL, icons: URL
  private(set) var history: [String: Visit] = [:]
  private var historyLoaded = false, historyDirty = false
  private var pending: DispatchWorkItem?
  /// Set for a private window, which reads what the other one knows and writes nothing of its own.
  private let open: Store?
  var keeps: Bool { open == nil }

  init(beside o: Store) { open = o; dir = o.dir; pictures = o.pictures; icons = o.icons }
  init() {
    open = nil
    let base = ProcessInfo.processInfo.environment["YETI_HOME"].map { URL(fileURLWithPath: $0) }
      ?? URL.applicationSupportDirectory.appending(path: "Yeti")
    dir = base; pictures = base.appending(path: "Sleeping"); icons = base.appending(path: "Icons")
    for d in [dir, pictures, icons] {
      try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
  }
  func loadSession() -> Session {
    guard let d = try? Data(contentsOf: dir.appending(path: "session.json")) else { return Session() }
    if let s = try? JSONDecoder().decode(Session.self, from: d) { return s }
    // Never overwrite a session we failed to read: put it aside so it can be recovered.
    try? FileManager.default.moveItem(at: dir.appending(path: "session.json"), to: dir.appending(path: "session-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
    return Session()
  }
  func save(_ make: @escaping () -> Session, now: Bool = false) {
    guard keeps else { return }
    pending?.cancel()
    let w = DispatchWorkItem { [self] in
      if let d = try? JSONEncoder().encode(make()) { try? d.write(to: dir.appending(path: "session.json"), options: .atomic) }
      if historyDirty, let d = try? JSONEncoder().encode(Array(history.values)) {
        try? d.write(to: dir.appending(path: "history.json"), options: .atomic); historyDirty = false
      }
    }
    pending = w
    if now { w.perform() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: w) }
  }
  private func loadHistory() {
    if historyLoaded { return }
    historyLoaded = true
    if let d = try? Data(contentsOf: dir.appending(path: "history.json")), let v = try? JSONDecoder().decode([Visit].self, from: d) {
      history = Dictionary(v.map { ($0.url.absoluteString, $0) }, uniquingKeysWith: { a, _ in a })
    }
  }
  func visit(_ url: URL, _ title: String) {
    guard keeps, url.scheme?.hasPrefix("http") == true else { return }
    loadHistory(); historyDirty = true
    let k = url.absoluteString
    var v = history[k] ?? Visit(url: url, title: title, count: 0, last: Date())
    v.count += 1; v.last = Date(); if !title.isEmpty { v.title = title }
    history[k] = v
    if history.count > 5000 { for old in history.values.sorted(by: { $0.last < $1.last }).prefix(500) { history[old.url.absoluteString] = nil } }
  }
  func retitle(_ url: URL, _ title: String) {
    if keeps, !title.isEmpty, history[url.absoluteString] != nil { history[url.absoluteString]!.title = title; historyDirty = true }
  }
  /// Visits brought from another browser. What is already here stays newer.
  func add(_ l: [Visit]) {
    loadHistory(); historyDirty = true
    for v in l { let k = v.url.absoluteString; if var o = history[k] { o.count += v.count; o.last = max(o.last, v.last); history[k] = o } else { history[k] = v } }
    if history.count > 5000 { history = Dictionary(uniqueKeysWithValues: history.sorted { $0.value.last > $1.value.last }.prefix(5000).map { ($0.key, $0.value) }) }
  }
  func clearHistory() { loadHistory(); history = [:]; historyDirty = true }
  func search(_ words: [String], limit: Int, latest: Bool = false) -> [Visit] {
    if let open { return open.search(words, limit: limit, latest: latest) }
    loadHistory()
    let now = Date()
    func score(_ v: Visit) -> Double { Double(min(v.count, 20)) - now.timeIntervalSince(v.last) / 86400 }
    return history.values.filter { v in
      let t = (v.title + " " + v.url.absoluteString).lowercased(); return words.allSatisfy { t.contains($0) }
    }.sorted { latest ? $0.last > $1.last : score($0) > score($1) }.prefix(limit).map { $0 }
  }

  // Bookmarks: a list the box searches. No folders to keep tidy.
  private(set) lazy var bookmarks: [Bookmark] = (try? JSONDecoder().decode([Bookmark].self, from: Data(contentsOf: dir.appending(path: "bookmarks.json")))) ?? []
  var marks: Int { bookmarks.count }
  func marked(_ u: URL?) -> Bool { open?.marked(u) ?? bookmarks.contains { $0.url == u } }
  func mark(_ l: [Bookmark]) {
    if let open { return open.mark(l) }
    var seen = Set(bookmarks.map(\.url)); bookmarks += l.filter { seen.insert($0.url).inserted }; writeMarks()
  }
  func unmark(_ u: URL) { if let open { return open.unmark(u) }; bookmarks.removeAll { $0.url == u }; writeMarks() }
  private func writeMarks() { try? JSONEncoder().encode(bookmarks).write(to: dir.appending(path: "bookmarks.json"), options: .atomic) }
  func bookmarks(_ words: [String], limit: Int) -> [Bookmark] {
    if let open { return open.bookmarks(words, limit: limit) }
    return Array(bookmarks.reversed().lazy.filter { b in let t = (b.title + " " + b.url.absoluteString).lowercased(); return words.allSatisfy { t.contains($0) } }.prefix(limit))
  }

  // Site icons: 32 px PNG by host.
  private var iconCache: [String: NSImage] = [:], iconAsked: Set<String> = []
  private lazy var net: URLSession = { let c = URLSessionConfiguration.ephemeral; c.httpCookieStorage = nil; c.urlCache = nil; c.timeoutIntervalForRequest = 10; return URLSession(configuration: c, delegate: nil, delegateQueue: .main) }()
  private func iconFile(_ host: String) -> URL { icons.appending(path: host.replacingOccurrences(of: "/", with: "_") + ".png") }
  func clearIcons() {
    iconCache = [:]; iconAsked = []
    for f in (try? FileManager.default.contentsOfDirectory(at: icons, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "png" { try? FileManager.default.removeItem(at: f) }
  }
  func icon(_ host: String) -> NSImage? {
    if let i = iconCache[host] ?? open?.icon(host) { return i }
    if !keeps { return nil }
    guard !host.isEmpty, let i = NSImage(contentsOf: iconFile(host)) else { return nil }
    let shown = Self.legible(i); iconCache[host] = shown; return shown
  }
  /// A black mark on nothing disappears in the dark, so there it gets a light plate.
  static func legible(_ i: NSImage) -> NSImage {
    guard let r = i.representations.first as? NSBitmapImageRep, r.hasAlpha else { return i }
    var ink = 0, light = 0
    for y in 0..<r.pixelsHigh { for x in 0..<r.pixelsWide { if let c = r.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.5 { ink += 1; if max(c.redComponent, c.greenComponent, c.blueComponent) > 0.45 { light += 1 } } } }
    guard ink > 0, light * 10 < ink, ink * 100 < r.pixelsHigh * r.pixelsWide * 95 else { return i }
    return NSImage(size: NSSize(width: 16, height: 16), flipped: false) { b in
      let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      if dark { NSColor(white: 0.93, alpha: 1).setFill(); NSBezierPath(roundedRect: b, xRadius: 4, yRadius: 4).fill() }
      i.draw(in: dark ? b.insetBy(dx: 1.5, dy: 1.5) : b); return true
    }
  }
  func fetchIcon(_ url: URL, host: String, done: @escaping () -> Void) {
    if host.isEmpty || iconAsked.contains(host) { return }
    iconAsked.insert(host)
    net.dataTask(with: url) { [self] d, _, _ in
      guard let d, d.count < 1_000_000, let src = NSImage(data: d), src.isValid,
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
      NSGraphicsContext.current?.imageInterpolation = .high
      src.draw(in: NSRect(x: 0, y: 0, width: 32, height: 32))
      NSGraphicsContext.restoreGraphicsState()
      guard let png = rep.representation(using: .png, properties: [:]) else { return }
      if keeps { try? png.write(to: iconFile(host)) }
      DispatchQueue.main.async { self.iconCache[host] = NSImage(data: png).map(Self.legible); done() }
    }.resume()
  }
}
