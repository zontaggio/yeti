import AppKit
import CryptoKit
import WebKit

/// Browser extensions, run by WebKit itself. Until the first one is installed nothing here is created.
final class Extensions: NSObject, WKWebExtensionControllerDelegate {
  /// What the person agreed to. An update that asks for more waits for a new yes.
  struct Record: Codable { var id: String, name: String, version: String, store: Bool, permissions: Set<String>, sites: Set<String>, checked = Date() }
  unowned let app: Browser
  private let dir: URL
  private(set) var controller: WKWebExtensionController?
  private(set) var list: [(record: Record, context: WKWebExtensionContext)] = []
  private var hosts: [NativeHost] = [], started = false, waiting: [() -> Void] = []
  static let scheme = "chrome-extension"

  init(_ a: Browser) { app = a; dir = a.store.dir.appending(path: "Extensions"); super.init() }

  // MARK: life

  private var saved: [Record] {
    let all = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
    return all.filter { $0.pathExtension == "json" }.compactMap { try? JSONDecoder().decode(Record.self, from: Data(contentsOf: $0)) }.sorted { $0.name < $1.name }
  }
  private func folder(_ id: String) -> URL { dir.appending(path: id) }
  private func write(_ r: Record) { try? JSONEncoder().encode(r).write(to: dir.appending(path: r.id + ".json"), options: .atomic) }

  /// None in a private window: they could keep what it promises to forget.
  var any: Bool { !app.secret && !saved.isEmpty }
  /// Pages wait for this, so extensions see the first page too.
  func ready(_ go: @escaping () -> Void) {
    if app.secret || started && waiting.isEmpty { return go() }
    waiting.append(go)
    if started { return }
    started = true
    Task {
      for r in saved { do { try await load(r) } catch { NSLog("Yeti: \(r.name) did not load: \(error.localizedDescription)") } }
      let w = waiting; waiting = []; w.forEach { $0() }
      app.sidebar.refresh()
      if !list.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in Task { await self?.update() } } }
    }
  }
  private func makeController() -> WKWebExtensionController {
    if let controller { return controller }
    WKWebExtension.MatchPattern.registerCustomURLScheme(Self.scheme)
    let k = WKWebExtensionController.Configuration(identifier: UUID(uuidString: "9E71B0D2-0B7E-4B5C-9F0E-7E7100000001")!)
    // Packages come from the Chrome store and choose their path by this name. Web pages still see Safari.
    k.webViewConfiguration.applicationNameForUserAgent = "Chrome/143.0.0.0 Safari/537.36"
    let c = WKWebExtensionController(configuration: k)
    c.delegate = self; controller = c
    return c
  }
  private func load(_ r: Record) async throws {
    let k = makeController() // first: it also makes the address below valid
    let e = try await WKWebExtension(resourceBaseURL: folder(r.id))
    let c = WKWebExtensionContext(for: e)
    // The same id and address as in Chrome: native apps and the extension's own server check them.
    c.uniqueIdentifier = r.id; c.baseURL = URL(string: "\(Self.scheme)://\(r.id)")!
    #if TESTS
    c.isInspectable = true
    #endif
    for p in r.permissions { c.setPermissionStatus(.grantedExplicitly, for: WKWebExtension.Permission(rawValue: p)) }
    for s in r.sites { if let m = try? WKWebExtension.MatchPattern(string: s) { c.setPermissionStatus(.grantedExplicitly, for: m) } }
    // As in Chrome, no extension touches the page extensions are installed from.
    if let m = try? WKWebExtension.MatchPattern(string: "*://chromewebstore.google.com/*") { c.setPermissionStatus(.deniedExplicitly, for: m) }
    try k.load(c)
    list.append((r, c)); list.sort { $0.record.name < $1.record.name }
    c.loadBackgroundContent { if let e = $0 { NSLog("Yeti: \(r.name): \(e.localizedDescription)") } }
  }
  private func unload(_ id: String) {
    guard let i = list.firstIndex(where: { $0.record.id == id }) else { return }
    hosts.filter { $0.owner == id }.forEach { $0.stop() }
    try? controller?.unload(list[i].context); list.remove(at: i)
  }
  func remove(_ id: String) {
    guard let x = list.first(where: { $0.record.id == id }) else { return }
    for t in app.tabs where t.url?.scheme == Self.scheme && t.url?.host() == id { app.close(t, undoable: false) }
    let k = controller
    k?.fetchDataRecord(ofTypes: WKWebExtensionController.allExtensionDataTypes, for: x.context) { d in if let d { k?.removeData(ofTypes: WKWebExtensionController.allExtensionDataTypes, from: [d]) {} } }
    unload(id)
    try? FileManager.default.removeItem(at: folder(id)); try? FileManager.default.removeItem(at: dir.appending(path: id + ".json"))
    app.sidebar.refresh(); app.sidebar.say("\(x.record.name) is gone")
  }

  // MARK: install

  /// The extension shown by a Chrome Web Store page.
  static func storeID(_ u: URL?) -> String? {
    guard let u, u.host() == "chromewebstore.google.com", u.path.hasPrefix("/detail/") else { return nil }
    return u.pathComponents.last { isID($0) }
  }
  static func isID(_ s: String) -> Bool { s.count == 32 && s.allSatisfy { ("a"..."p").contains($0) } }
  func has(_ id: String) -> Bool { list.contains { $0.record.id == id } }

  func addFromStore(_ id: String) {
    app.sidebar.say("Fetching the extension…")
    Task { do { try await add(try await fetch(id), id: id, store: true) } catch { fail(error) } }
  }
  #if TESTS
  func addFromStoreNow(_ id: String) async throws { try await add(try await fetch(id), id: id, store: true, ask: false) }
  #endif
  @objc func addFromFile() {
    let o = NSOpenPanel(); o.canChooseDirectories = true; o.message = "A folder with manifest.json, a .crx or a .zip"
    o.beginSheetModal(for: app.window) { [self] r in if r == .OK, let u = o.url { Task { do { try await addLocal(u) } catch { fail(error) } } } }
  }
  func addLocal(_ u: URL, ask: Bool = true) async throws {
    var isDir: ObjCBool = false; FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir)
    let work = try workDir()
    if isDir.boolValue { try FileManager.default.copyItem(at: u, to: work.appending(path: "x")); return try await add(work, id: Self.id(for: u.path), store: false, ask: ask) }
    let d = try Data(contentsOf: u)
    try await unpack(d, into: work)
    try await add(work, id: Self.crxID(d) ?? Self.id(for: u.lastPathComponent), store: false, ask: ask)
  }
  private func fail(_ e: Error) { app.sidebar.say("That didn’t work: \(e.localizedDescription)") }
  private struct Oops: LocalizedError { var errorDescription: String?; init(_ s: String) { errorDescription = s } }
  private func workDir() throws -> URL {
    let w = FileManager.default.temporaryDirectory.appending(path: "yeti-ext-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: w, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]); return w
  }
  private static func id(for s: String) -> String { letters(SHA256.hash(data: Data(s.utf8)).prefix(16)) }
  private static func letters(_ b: some Sequence<UInt8>) -> String { b.flatMap { [$0 >> 4, $0 & 15] }.map { String(UnicodeScalar(97 + $0)) }.joined() }
  /// The id sits in the signed part of a CRX3 header: field 10000, a message holding only those 16 bytes.
  static func crxID(_ d: Data) -> String? {
    guard let n = headerSize(d), let r = d[12..<n].range(of: Data([0x82, 0xF1, 0x04, 0x12, 0x0A, 0x10])), r.upperBound + 16 <= n else { return nil }
    return letters(d[r.upperBound..<r.upperBound + 16])
  }
  private static func headerSize(_ d: Data) -> Int? {
    guard d.count > 16, d.prefix(4) == Data("Cr24".utf8) else { return nil }
    let n = 12 + d[8..<12].enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
    return n < d.count ? n : nil
  }
  private func fetch(_ id: String) async throws -> URL {
    let u = URL(string: "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=143.0.0.0&acceptformat=crx2,crx3&x=id%3D\(id)%26uc")!
    let (d, r) = try await URLSession(configuration: .ephemeral).data(from: u)
    guard (r as? HTTPURLResponse)?.statusCode == 200, Self.crxID(d) == id else { throw Oops("the store did not deliver this extension") }
    let w = try workDir(); try await unpack(d, into: w); return w
  }
  private func unpack(_ d: Data, into w: URL) async throws {
    let zip = w.appending(path: "x.zip"); try d.suffix(from: Self.headerSize(d) ?? 0).write(to: zip)
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip"); p.arguments = ["-qo", zip.path, "-d", w.appending(path: "x").path]
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
      p.terminationHandler = { _ in c.resume() }
      do { try p.run() } catch { p.terminationHandler = nil; c.resume(throwing: error) }
    }
    if p.terminationStatus > 1 { throw Oops("the package is damaged") }
  }

  /// `work/x` holds the unpacked package. Everything is prepared aside and moved in only at the end.
  private func add(_ work: URL, id: String, store: Bool, ask: Bool = true) async throws {
    defer { try? FileManager.default.removeItem(at: work) }
    await withCheckedContinuation { c in ready { c.resume() } }
    let x = work.appending(path: "x")
    try Compat.prepare(x)
    let e = try await WKWebExtension(resourceBaseURL: x)
    var r = Record(id: id, name: e.displayName ?? "Extension", version: e.version ?? "", store: store, permissions: Set(e.requestedPermissions.map(\.rawValue)), sites: Set(e.allRequestedMatchPatterns.map(\.string)))
    let old = list.first { $0.record.id == id }?.record
    let more = old.map { !r.permissions.isSubset(of: $0.permissions) || !r.sites.isSubset(of: $0.sites) } ?? true
    if ask, more, await !agree(r, icon: e.icon(for: NSSize(width: 64, height: 64)), again: old != nil) { return }
    if let old { r.permissions.formUnion(old.permissions); r.sites.formUnion(old.sites) }
    unload(id)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    if FileManager.default.fileExists(atPath: folder(id).path) { _ = try FileManager.default.replaceItemAt(folder(id), withItemAt: x) } else { try FileManager.default.moveItem(at: x, to: folder(id)) }
    write(r)
    let first = controller == nil
    try await load(r)
    // A page gets its extensions when it is made, so pages older than the first extension are made again.
    if first { for t in app.tabs where t.awake { t.renew() } }
    app.sidebar.refresh(); app.pageChanged()
    if old == nil { app.sidebar.say("\(r.name) is ready") }
  }
  private func agree(_ r: Record, icon: NSImage?, again: Bool) async -> Bool {
    let q = NSAlert(); q.messageText = again ? "\(r.name) asks for more access" : "Add \(r.name) to Yeti?"
    q.informativeText = "It will be able to:\n" + Self.words(r.permissions, r.sites).map { "• " + $0 }.joined(separator: "\n"); q.icon = icon
    q.addButton(withTitle: again ? "Allow" : "Add to Yeti"); q.addButton(withTitle: again ? "Not now" : "Cancel")
    return await q.beginSheetModal(for: app.window) == .alertFirstButtonReturn
  }
  /// Permissions as consequences, strongest first.
  static func words(_ p: Set<String>, _ sites: Set<String>) -> [String] {
    var out: [String] = []
    let all = sites.contains { $0 == "<all_urls>" || $0.range(of: #"^(\*|https?)://\*/"#, options: .regularExpression) != nil }
    if all { out.append("read and change everything on every site, passwords included") } else if !sites.isEmpty {
      let h = Set(sites.compactMap { $0.components(separatedBy: "://").last?.split(separator: "/").first.map(String.init) }).sorted()
      out.append("read and change " + h.prefix(4).joined(separator: ", ") + (h.count > 4 ? " and \(h.count - 4) more" : ""))
    }
    let say = [("nativeMessaging", "talk to its app on your Mac"), ("tabs", "see the address of your tabs"), ("webNavigation", "follow your browsing"), ("cookies", "read and change cookies"), ("clipboardRead", "read what you copied"), ("declarativeNetRequest", "block requests made by pages"), ("declarativeNetRequestWithHostAccess", "block requests made by pages")]
    for (k, v) in say where p.contains(k) && !out.contains(v) { out.append(v) }
    return out.isEmpty ? ["nothing beyond showing in the sidebar"] : out
  }

  // MARK: updates

  /// Once a day, quietly. Only the store's own answer decides, and more access always asks first.
  func update() async {
    for (r, _) in list where r.store && Date().timeIntervalSince(r.checked) > 86400 {
      var n = r; n.checked = Date(); write(n)
      if let i = list.firstIndex(where: { $0.record.id == r.id }) { list[i].record = n }
      let u = URL(string: "https://clients2.google.com/service/update2/crx?response=updatecheck&prodversion=143.0.0.0&acceptformat=crx2,crx3&x=id%3D\(r.id)%26v%3D\(r.version)%26uc")!
      guard let (d, _) = try? await URLSession(configuration: .ephemeral).data(from: u), String(decoding: d, as: UTF8.self).contains("status=\"ok\""), let w = try? await fetch(r.id) else { continue }
      try? await add(w, id: r.id, store: true)
    }
  }

  // MARK: use

  func perform(_ c: WKWebExtensionContext) { c.performAction(for: app.current) }
  func key(_ e: NSEvent) -> Bool { list.contains { $0.context.performCommand(for: e) } }
  func pageMenu(_ t: Tab) -> [NSMenuItem] { list.flatMap { $0.context.menuItems(for: t) } }
  func icon(_ c: WKWebExtensionContext) -> NSImage? { c.action(for: app.current)?.icon(for: NSSize(width: 20, height: 20)) ?? c.webExtension.icon(for: NSSize(width: 20, height: 20)) }
  func name(of host: String?) -> String? { list.first { $0.record.id == host }?.record.name }
  /// An extension's own pages need its own setup.
  func configuration(for u: URL?) -> WKWebViewConfiguration? { u.flatMap { controller?.extensionContext(for: $0) }?.webViewConfiguration }
  func menu(_ c: WKWebExtensionContext) -> NSMenu {
    let m = NSMenu()
    for i in c.action(for: app.current)?.menuItems ?? [] { m.addItem(i) }
    if m.numberOfItems > 0 { m.addItem(.separator()) }
    if let u = c.optionsPageURL { m.addItem(Browser.ActionItem("Options") { [app] in app.open(u, opener: nil, background: false) }) }
    m.addItem(Browser.ActionItem("Remove \(c.webExtension.displayName ?? "")…") { [self] in
      let q = NSAlert(); q.messageText = "Remove \(c.webExtension.displayName ?? "the extension")?"; q.informativeText = "The data it kept in Yeti goes too."; q.addButton(withTitle: "Remove"); q.addButton(withTitle: "Cancel")
      q.beginSheetModal(for: app.window) { [self] in if $0 == .alertFirstButtonReturn { remove(c.uniqueIdentifier) } }
    })
    return m
  }

  // MARK: WebKit asks

  func webExtensionController(_ k: WKWebExtensionController, openWindowsFor c: WKWebExtensionContext) -> [any WKWebExtensionWindow] { [app] }
  func webExtensionController(_ k: WKWebExtensionController, focusedWindowFor c: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { app.window.isKeyWindow ? app : nil }
  func webExtensionController(_ k: WKWebExtensionController, openNewTabUsing n: WKWebExtension.TabConfiguration, for c: WKWebExtensionContext, completionHandler done: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void) {
    let t = app.open(n.url, opener: n.parentTab as? Tab, background: !n.shouldBeActive); if n.shouldBePinned { t.home = t.url; app.changed() }
    done(t, nil)
  }
  func webExtensionController(_ k: WKWebExtensionController, openNewWindowUsing n: WKWebExtension.WindowConfiguration, for c: WKWebExtensionContext, completionHandler done: @escaping ((any WKWebExtensionWindow)?, (any Error)?) -> Void) {
    n.tabURLs.forEach { app.open($0, opener: nil, background: false) }; done(app, nil) // one window; its tabs take their place
  }
  func webExtensionController(_ k: WKWebExtensionController, openOptionsPageFor c: WKWebExtensionContext, completionHandler done: @escaping ((any Error)?) -> Void) {
    if let u = c.optionsPageURL { app.open(u, opener: nil, background: false) }; done(nil)
  }
  func webExtensionController(_ k: WKWebExtensionController, didUpdate a: WKWebExtension.Action, forExtensionContext c: WKWebExtensionContext) { app.sidebar.refreshFoot() }
  func webExtensionController(_ k: WKWebExtensionController, presentActionPopup a: WKWebExtension.Action, for c: WKWebExtensionContext, completionHandler done: @escaping ((any Error)?) -> Void) {
    let (v, r) = app.sidebar.spot(c)
    a.popupPopover?.show(relativeTo: r, of: v, preferredEdge: .maxY); done(nil)
  }
  private func more(_ c: WKWebExtensionContext, _ p: Set<String>, _ sites: Set<String>, _ done: @escaping (Bool) -> Void) {
    guard let i = list.firstIndex(where: { $0.context === c }) else { return done(false) }
    var r = list[i].record
    if p.isSubset(of: r.permissions), sites.isSubset(of: r.sites) { return done(true) }
    var asked = r; asked.permissions = p; asked.sites = sites
    Task {
      let ok = await agree(asked, icon: c.webExtension.icon(for: NSSize(width: 64, height: 64)), again: true)
      if ok, let i = list.firstIndex(where: { $0.context === c }) { r = list[i].record; r.permissions.formUnion(p); r.sites.formUnion(sites); list[i].record = r; write(r) }
      done(ok)
    }
  }
  func webExtensionController(_ k: WKWebExtensionController, promptForPermissions p: Set<WKWebExtension.Permission>, in t: (any WKWebExtensionTab)?, for c: WKWebExtensionContext, completionHandler done: @escaping (Set<WKWebExtension.Permission>, Date?) -> Void) {
    more(c, Set(p.map(\.rawValue)), []) { done($0 ? p : [], nil) }
  }
  func webExtensionController(_ k: WKWebExtensionController, promptForPermissionMatchPatterns p: Set<WKWebExtension.MatchPattern>, in t: (any WKWebExtensionTab)?, for c: WKWebExtensionContext, completionHandler done: @escaping (Set<WKWebExtension.MatchPattern>, Date?) -> Void) {
    more(c, [], Set(p.map(\.string))) { done($0 ? p : [], nil) }
  }
  func webExtensionController(_ k: WKWebExtensionController, promptForPermissionToAccess u: Set<URL>, in t: (any WKWebExtensionTab)?, for c: WKWebExtensionContext, completionHandler done: @escaping (Set<URL>, Date?) -> Void) {
    more(c, [], Set(u.compactMap { x in x.host().map { "\(x.scheme ?? "https")://\($0)/*" } })) { done($0 ? u : [], nil) }
  }
  private var nativeDirs: [URL] {
    let home = URL.applicationSupportDirectory
    return [app.store.dir.appending(path: "NativeMessagingHosts"), home.appending(path: "Google/Chrome/NativeMessagingHosts"), home.appending(path: "Chromium/NativeMessagingHosts"), URL(fileURLWithPath: "/Library/Google/Chrome/NativeMessagingHosts"), URL(fileURLWithPath: "/Library/Application Support/Chromium/NativeMessagingHosts")]
  }
  private func host(_ name: String?, _ c: WKWebExtensionContext) throws -> NativeHost {
    guard let name, let h = NativeHost(name, extension: c.uniqueIdentifier, in: nativeDirs) else { throw Oops("Specified native messaging host not found.") }
    hosts.append(h); h.ended = { [weak self, weak h] in self?.hosts.removeAll { $0 === h } }
    return h
  }
  func webExtensionController(_ k: WKWebExtensionController, connectUsing p: WKWebExtension.MessagePort, for c: WKWebExtensionContext, completionHandler done: @escaping ((any Error)?) -> Void) {
    do {
      let h = try host(p.applicationIdentifier, c), gone = h.ended
      h.heard = { p.sendMessage($0) { _ in } }
      h.ended = { gone(); if !p.isDisconnected { p.disconnect() } }
      p.messageHandler = { m, _ in if let m { h.send(m) } }
      p.disconnectHandler = { _ in h.stop() }
      try h.start(); done(nil)
    } catch { done(error) }
  }
  func webExtensionController(_ k: WKWebExtensionController, sendMessage m: Any, toApplicationWithIdentifier name: String?, for c: WKWebExtensionContext, replyHandler done: @escaping (Any?, (any Error)?) -> Void) {
    do {
      let h = try host(name, c), gone = h.ended; var open = true
      h.heard = { if open { open = false; done($0, nil) }; h.stop() }
      h.ended = { gone(); if open { open = false; done(nil, Oops("Native host has exited.")) } }
      try h.start(); h.send(m)
    } catch { done(nil, error) }
  }
}

/// A helper program of a Mac app (1Password has one) speaking Chrome's protocol: a length, then JSON, over its pipes.
final class NativeHost {
  let owner: String
  var heard: (Any) -> Void = { _ in }, ended: () -> Void = {}
  private let run = Process(), input = Pipe(), output = Pipe(), line = DispatchQueue(label: "yeti.native")
  private var buffer = Data(), over = false

  /// Only a program whose own manifest names this extension may be started.
  init?(_ name: String, extension id: String, in dirs: [URL]) {
    owner = id
    guard name.range(of: #"^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)*$"#, options: .regularExpression) != nil else { return nil }
    let origin = "chrome-extension://\(id)/"
    for d in dirs {
      guard let j = (try? Data(contentsOf: d.appending(path: name + ".json"))).flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any],
        j["name"] as? String == name, j["type"] as? String == "stdio", let path = j["path"] as? String, path.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: path),
        (j["allowed_origins"] as? [String])?.contains(origin) == true else { continue }
      run.executableURL = URL(fileURLWithPath: path); run.arguments = [origin]
      return
    }
    return nil
  }
  func start() throws {
    run.standardInput = input; run.standardOutput = output; run.standardError = FileHandle.nullDevice
    _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) // a helper that quits must not take the browser along
    output.fileHandleForReading.readabilityHandler = { [weak self] f in
      let d = f.availableData
      DispatchQueue.main.async { MainActor.assumeIsolated { d.isEmpty ? self?.stop() : self?.read(d) } }
    }
    try run.run()
  }
  private func read(_ d: Data) {
    buffer.append(d)
    while buffer.count >= 4 {
      let n = buffer.prefix(4).enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
      if n > 64 << 20 { return stop() }
      guard buffer.count >= 4 + n else { return }
      let m = try? JSONSerialization.jsonObject(with: buffer.dropFirst(4).prefix(n), options: .fragmentsAllowed)
      buffer = Data(buffer.dropFirst(4 + n))
      if let m { heard(m) }
    }
  }
  func send(_ m: Any) {
    guard !over, let d = try? JSONSerialization.data(withJSONObject: m, options: .fragmentsAllowed) else { return }
    var n = UInt32(d.count).littleEndian; let all = withUnsafeBytes(of: &n) { Data($0) } + d, f = input.fileHandleForWriting
    line.async { try? f.write(contentsOf: all) }
  }
  func stop() {
    if over { return }
    over = true; output.fileHandleForReading.readabilityHandler = nil
    let f = input.fileHandleForWriting; line.async { try? f.close() }
    if run.isRunning { run.terminate() }
    ended()
  }
}

/// Packages are written for Chrome. This adds one small script, first in line, with the parts of chrome.* that WebKit lacks.
enum Compat {
  static func prepare(_ x: URL) throws {
    let fm = FileManager.default, file = x.appending(path: "manifest.json")
    // A link inside a package could point at any file on the Mac.
    let all = (fm.enumerator(at: x, includingPropertiesForKeys: [.isSymbolicLinkKey])?.allObjects as? [URL]) ?? []
    for f in all where (try? f.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { try fm.removeItem(at: f) }
    var raw = try Data(contentsOf: file); if raw.prefix(3) == Data([0xEF, 0xBB, 0xBF]) { raw = raw.dropFirst(3) }
    guard var m = try JSONSerialization.jsonObject(with: raw, options: .json5Allowed) as? [String: Any] else { return }
    try Data(shim.utf8).write(to: x.appending(path: "yeti-shim.js"))
    if var b = m["background"] as? [String: Any], let old = b["service_worker"] as? String, !old.hasSuffix("yeti-bg.js") {
      let clean = String(old.drop { $0 == "/" }), path = "/" + clean, near = ((clean as NSString).deletingLastPathComponent as NSString).appendingPathComponent("yeti-bg.js") // beside the original: icons are found from there
      let q = String(decoding: try JSONSerialization.data(withJSONObject: path, options: [.fragmentsAllowed, .withoutEscapingSlashes]), as: UTF8.self)
      try Data((b["type"] as? String == "module" ? "import \"/yeti-shim.js\";import \(q);" : "importScripts(\"/yeti-shim.js\",\(q));").utf8).write(to: x.appending(path: near))
      b["service_worker"] = near; m["background"] = b
      try JSONSerialization.data(withJSONObject: m).write(to: file)
    }
    let tag = "<script src=\"/yeti-shim.js\"></script>"
    for f in all where ["html", "htm"].contains(f.pathExtension.lowercased()) {
      guard var s = try? String(contentsOf: f, encoding: .utf8), !s.contains(tag) else { continue }
      if let r = s.range(of: "<head[^>]*>", options: [.regularExpression, .caseInsensitive]) { s.insert(contentsOf: tag, at: r.upperBound) } else { s = tag + s }
      try Data(s.utf8).write(to: f)
    }
  }
  static let shim = #"""
// Yeti: the parts of chrome.* that WebKit does not have. They answer "nothing", so an extension that only looks at them still runs.
(()=>{
  const c=globalThis.chrome,mark=Symbol.for('yeti');if(!c||globalThis[mark])return;
  const ev=()=>({addListener(){},removeListener(){},hasListener:()=>false,hasListeners:()=>false});
  const no=v=>(...a)=>{const f=a[a.length-1];if(typeof f==='function'){queueMicrotask(()=>f(v));return}return Promise.resolve(v)};
  const evs=(...n)=>Object.fromEntries(n.map(k=>[k,ev()]));
  const pref=()=>({get:no({value:false,levelOfControl:'not_controllable'}),set:no(),clear:no(),onChange:ev()});
  const gaps={
    notifications:{create:no(''),update:no(false),clear:no(true),getAll:no({}),getPermissionLevel:no('denied'),...evs('onClicked','onClosed','onButtonClicked','onPermissionLevelChanged','onShowSettings')},
    idle:{queryState:no('active'),setDetectionInterval(){},getAutoLockDelay:no(0),onStateChanged:ev(),IdleState:{ACTIVE:'active',IDLE:'idle',LOCKED:'locked'}},
    management:{getSelf:no({id:c.runtime.id,enabled:true,installType:'normal',type:'extension'}),getAll:no([]),get:no(),...evs('onInstalled','onUninstalled','onEnabled','onDisabled')},
    privacy:{services:{passwordSavingEnabled:pref(),autofillEnabled:pref(),autofillAddressEnabled:pref(),autofillCreditCardEnabled:pref()},network:{},websites:{}},
    downloads:{download:no(),search:no([]),...evs('onCreated','onChanged','onErased','onDeterminingFilename')},
    storage:{managed:{get:no({}),getBytesInUse:no(0),set:no(),remove:no(),clear:no(),onChanged:ev()}},
    webRequest:{handlerBehaviorChanged:no(),...evs('onAuthRequired')},
    scripting:{ExecutionWorld:{ISOLATED:'ISOLATED',MAIN:'MAIN'}},
    action:{getUserSettings:no({isOnToolbar:true})},commands:{update:no(),reset:no()},
    webNavigation:evs('onCreatedNavigationTarget','onReferenceFragmentUpdated','onHistoryStateUpdated','onTabReplaced'),
    runtime:{setUninstallURL:no(),requestUpdateCheck:no({status:'no_update'}),getContexts:no([]),...evs('onSuspend','onSuspendCanceled','onUpdateAvailable','onRestartRequired')},
  };
  // WebKit makes these objects again when nobody holds them, and what was added would go with them.
  const held=globalThis[mark]=[];
  for(const k in gaps){const o=c[k];if(o===undefined){c[k]=gaps[k];held.push(c[k]);continue}
    held.push(o);for(const m in gaps[k])if(o[m]===undefined)try{o[m]=gaps[k][m]}catch{}}
})();
"""#
}
