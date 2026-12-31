import AppKit
import WebKit

/// Blocks ads and trackers with the lists people keep for that (EasyList and EasyPrivacy, plus one for the Mac's language).
/// They are public files, fetched every four days. Turning them into WebKit's rules takes 600 MB for two seconds, so another
/// process does it, and its memory leaves with it. Pages only ever share the finished, compiled file.
final class Blocker {
  static let shared = Blocker()
  private(set) var lists: [WKContentRuleList] = [], full = false
  private var waiting: [() -> Void] = [], asked = false, working: Process?
  private var dir: URL { browser.store.dir.appending(path: "Blocker") }

  /// Pages wait for this, so the first page is protected too. If nothing can be built, browse without it.
  func ready(_ go: @escaping () -> Void) {
    if !lists.isEmpty { return go() }
    waiting.append(go); if asked { return }; asked = true
    Task {
      lists = await compiled() ?? []; full = !lists.isEmpty
      if lists.isEmpty, let l = await short() { lists = [l] }
      asked = false; let w = waiting; waiting = []; w.forEach { $0() }
      if lists.isEmpty { NSLog("Yeti: blocker unavailable") }
      DispatchQueue.main.asyncAfter(deadline: .now() + (full ? 60 : 5)) { self.refresh() }
    }
  }
  private func short() async -> WKContentRuleList? {
    let s = WKContentRuleListStore.default()!
    if let l = try? await s.contentRuleList(forIdentifier: Short.version) { return l }
    return try? await s.compileContentRuleList(forIdentifier: Short.version, encodedContentRuleList: Short.json)
  }
  /// The newest finished folder. A new macOS may refuse old files: then they are made again.
  private func compiled() async -> [WKContentRuleList]? {
    guard let f = finished.last, let s = WKContentRuleListStore(url: f) else { return nil }
    var out: [WKContentRuleList] = []
    for n in ["requests", "elements"] { guard let l = try? await s.contentRuleList(forIdentifier: n) else { try? FileManager.default.removeItem(at: f); return nil }; out.append(l) }
    return out
  }
  private var finished: [URL] { ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter { Int($0.lastPathComponent) != nil }.sorted { $0.lastPathComponent < $1.lastPathComponent } }
  var made: Date? { finished.last.flatMap { Int($0.lastPathComponent) }.map { Date(timeIntervalSince1970: Double($0)) } }

  func refresh(force: Bool = false, _ done: @escaping (Bool) -> Void = { _ in }) {
    if working != nil || !force && made.map({ $0.timeIntervalSinceNow > -4 * 86400 }) == true { return done(false) }
    let p = Process(), out = dir.appending(path: String(Int(Date().timeIntervalSince1970)))
    p.executableURL = Bundle.main.executableURL; p.arguments = ["--filters", dir.path, out.lastPathComponent] + Self.sources(Locale.preferredLanguages)
    p.qualityOfService = .utility; p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice
    p.terminationHandler = { p in let ok = p.terminationStatus == 0; DispatchQueue.main.async { self.working = nil; if ok { Task { done(await self.adopt()) } } else { done(false) } } }
    do { try p.run(); working = p } catch { done(false) }
  }
  /// The new rules reach each page the next time it goes somewhere.
  private func adopt() async -> Bool {
    guard let l = await compiled() else { return false }
    lists = l; full = true
    finished.dropLast().forEach { try? FileManager.default.removeItem(at: $0) }
    return true
  }

  static func sources(_ languages: [String]) -> [String] {
    if let s = ProcessInfo.processInfo.environment["YETI_FILTERS"] { return s.split(separator: " ").map(String.init) }
    let own = ["pt": "easylistportuguese", "es": "easylistspanish", "de": "easylistgermany", "fr": "liste_fr", "it": "easylistitaly", "nl": "easylistdutch", "pl": "easylistpolish", "he": "israellist", "zh": "easylistchina", "ar": "liste_ar"]
    let more = Set(languages.prefix(3).compactMap { own[String($0.prefix(2))] }).sorted()
    return (["easylist", "easyprivacy"] + more).map { "https://easylist-downloads.adblockplus.org/\($0).txt" }
  }

  /// `Yeti --filters <folder> <name> <address…>`: the other process. The folder gets its name only when everything in it is done.
  static func build(_ a: [String]) -> Never {
    guard a.count > 2 else { exit(2) }
    let dir = URL(fileURLWithPath: a[0]), work = dir.appending(path: "new"), fm = FileManager.default
    Task {
      do {
        var f = Filters(), net = URLSessionConfiguration.ephemeral; net.httpCookieStorage = nil; net.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0"]; let s = URLSession(configuration: net)
        for (i, u) in a.dropFirst(2).enumerated() {
          let r = try? await s.data(from: URL(string: u)!)
          guard let r, (r.1 as? HTTPURLResponse)?.statusCode == 200, let t = String(data: r.0, encoding: .utf8) else { if i == 0 { exit(3) }; continue } // without the main list there is no point
          f.add(t)
        }
        try? fm.removeItem(at: work); try fm.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard f.taken > 0, let store = WKContentRuleListStore(url: work) else { exit(4) }
        for (n, j) in f.json() { _ = try await store.compileContentRuleList(forIdentifier: n, encodedContentRuleList: j) }
        try fm.moveItem(at: work, to: dir.appending(path: a[1])); exit(0)
      } catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(5) }
    }
    RunLoop.main.run(); exit(0)
  }
}

/// Third-party requests to the best known tracking and ad hosts: what protects the first minute, before the full lists arrive.
enum Short {
  static let hosts = """
  doubleclick.net googlesyndication.com googleadservices.com google-analytics.com googletagmanager.com googletagservices.com adservice.google.com
  facebook.com/tr ads-twitter.com analytics.twitter.com bat.bing.com clarity.ms ads.linkedin.com px.ads.linkedin.com snap.licdn.com analytics.tiktok.com
  amazon-adsystem.com adnxs.com criteo.com criteo.net taboola.com outbrain.com pubmatic.com rubiconproject.com openx.net casalemedia.com
  adsrvr.org adform.net smartadserver.com sharethrough.com teads.tv 3lift.com bidswitch.net lijit.com sovrn.com media.net moatads.com
  scorecardresearch.com quantserve.com chartbeat.com chartbeat.net hotjar.com fullstory.com mouseflow.com crazyegg.com mixpanel.com amplitude.com segment.io segment.com
  demdex.net omtrdc.net everesttech.net bluekai.com krxd.net rlcdn.com agkn.com tapad.com mathtag.com turn.com zedo.com yieldmo.com gumgum.com indexww.com
  adsafeprotected.com doubleverify.com serving-sys.com id5-sync.com liadm.com permutive.com zemanta.com revcontent.com mgid.com adroll.com
  """.split(whereSeparator: \.isWhitespace).map(String.init)

  static var json: String {
    let rules: [[String: Any]] = hosts.map {
      let p = $0.replacingOccurrences(of: ".", with: "\\.")
      return ["trigger": ["url-filter": "^https?://([^/]+\\.)?\(p)[/:?]", "load-type": ["third-party"]], "action": ["type": "block"]]
    }
    return String(decoding: try! JSONSerialization.data(withJSONObject: rules), as: UTF8.self)
  }
  static var version: String { "yeti-\(hosts.count)-1" }
}
